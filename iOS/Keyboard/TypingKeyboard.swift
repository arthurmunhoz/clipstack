import UIKit

/// A regular ABC keyboard, so ClipStack works as a keyboard even without Full Access
/// (App Store guideline 4.4.1). Plain UIKit with one touch handler for the whole view,
/// so typing is as immediate as the system keyboard. Hold a vowel, c or n and slide to an accent.
final class TypingKeyboardView: UIView {
    struct Actions {
        var insert: (String) -> Void = { _ in }
        var deleteBackward: () -> Void = {}
        var contextBefore: () -> String? = { nil }
        var contextAfter: () -> String? = { nil }
        /// False in URL, email, password and other fields that ask for no autocorrect.
        var allowsAutocorrect: () -> Bool = { true }
        var showClips: () -> Void = {}
        /// Moves the cursor by this many characters (negative: left).
        var moveCursor: (Int) -> Void = { _ in }
        /// Globe key touches go to the system (tap: next keyboard, hold: keyboard list).
        var globe: (UIView, UIEvent?) -> Void = { _, _ in }
        /// Grows the keyboard by this much (the emoji search's results row), 0 to restore.
        var setExtraHeight: (CGFloat) -> Void = { _ in }
    }

    enum Layer { case letters, numbers, symbols, pad }
    /// What the text field asks for (its keyboardType): number fields get a phone-style pad.
    enum Field: Equatable { case text, numbers, numberPad, decimalPad, phonePad }
    enum Shift { case off, once, lock }
    enum Kind: Equatable {
        case char(String), shift, delete, layerSwitch, symbolSwitch, globe, emoji, clips, space, ret
    }

    final class Key {
        let kind: Kind
        let cap = KeyCap()
        var frame: CGRect = .zero
        /// Where the latest touch on this key landed (autocorrect uses it).
        var lastTouch: CGPoint = .zero
        init(_ kind: Kind) { self.kind = kind }
    }

    static let accents: [String: [String]] = [
        "a": ["a", "á", "à", "â", "ã", "ä"], "e": ["e", "é", "ê", "è", "ë"], "i": ["i", "í", "î", "ì", "ï"],
        "o": ["o", "ó", "ô", "õ", "ò", "ö"], "u": ["u", "ú", "ü", "ù", "û"], "c": ["c", "ç"], "n": ["n", "ñ"],
    ]
    private static let letterRows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"].map { $0.map(String.init) }
    private static let numberRows = [Array("1234567890").map(String.init),
                                     ["-", "/", ":", ";", "(", ")", "$", "&", "@", "\""],
                                     [".", ",", "?", "!", "'"]]
    private static let symbolRows = [["[", "]", "{", "}", "#", "%", "^", "*", "+", "="],
                                     ["_", "\\", "|", "~", "<", ">", "€", "£", "¥", "•"],
                                     [".", ",", "?", "!", "'"]]

    var actions = Actions()
    var showsGlobe = true { didSet { rebuild() } }
    var hasFullAccess = false
    private(set) var keyLayer: Layer = .letters
    private(set) var field: Field = .text

    /// Called when the field changes; switches to the pad (or back to letters) as needed.
    func setField(_ f: Field) {
        guard f != field else { return }
        field = f
        setLayer(initialLayer)
        updateAutoShift()
    }

    private var initialLayer: Layer {
        switch field {
        case .text: return .letters
        case .numbers: return .numbers
        case .numberPad, .decimalPad, .phonePad: return .pad
        }
    }
    private(set) var shift: Shift = .off

    private var keys: [Key] = []
    private let topBar = UIStackView()
    private let haptic = UIImpactFeedbackGenerator(style: .light)
    private let topBarHeight: CGFloat = 46

    // Touch state
    private var active: [UITouch: Key] = [:]
    private var deleteTimer: Timer?
    private var accentTimer: Timer?
    // Hold the space bar (or slide along it) to move the cursor, like the system keyboard.
    private var cursorTimer: Timer?
    private var cursorTouch: UITouch?
    private var cursorX: CGFloat = 0
    private var cursorY: CGFloat = 0
    /// The user deleted a swiped word; the next typed word is the one they meant.
    private var retypingSwipe = false
    /// While moving up and down: the horizontal spot to keep (so lines don't drift sideways),
    /// and the text around the cursor as it should be after the last move (the app's copy can lag).
    private var goalX: CGFloat?
    private var expected: (seen: [Character], before: [Character], after: [Character])?
    private var spaceStartX: CGFloat = 0
    private let cursorTick = UISelectionFeedbackGenerator()
    private var accentPopup: AccentPopup?
    private var accentTouch: UITouch?

    // Swipe typing
    private let decoder = SwipeDecoder()
    private var swipeTouch: UITouch?
    private var swiping = false
    private var swipePoints: [CGPoint] = []
    private var swipeStart: TimeInterval = 0
    private let trail = CAShapeLayer()
    /// The last swiped word and the other candidates, shown in the bar to swap it.
    private var lastSwipe: (word: String, alternatives: [String])?
    private var lastShiftTap = Date.distantPast

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        // Keyboard extensions don't get touches on fully transparent pixels, so the gaps between
        // keys would be dead. A nearly invisible fill makes every point of the keyboard touchable.
        backgroundColor = UIColor(white: 0.5, alpha: 0.011)
        topBar.axis = .horizontal
        topBar.spacing = 8
        topBar.alignment = .fill
        addSubview(topBar)
        rebuild()
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: Layout

    func setLayer(_ l: Layer) {
        keyLayer = l
        rebuild()
    }

    private func rebuild() {
        keys.forEach { $0.cap.removeFromSuperview() }
        if keyLayer == .pad { return rebuildPad() }
        let rows: [[String]]
        switch keyLayer {
        case .letters, .pad: rows = Self.letterRows
        case .numbers: rows = Self.numberRows
        case .symbols: rows = Self.symbolRows
        }
        var k: [Key] = []
        k += rows[0].map { Key(.char($0)) }
        k += rows[1].map { Key(.char($0)) }
        k.append(Key(keyLayer == .letters ? .shift : .symbolSwitch))
        k += rows[2].map { Key(.char($0)) }
        k.append(Key(.delete))
        k.append(Key(.layerSwitch))
        if showsGlobe { k.append(Key(.globe)) }
        k.append(Key(.emoji))
        k.append(Key(.space))
        k.append(Key(.ret))
        keys = k
        for key in keys {
            key.cap.isUserInteractionEnabled = false
            addSubview(key.cap)
        }
        refreshCaps()
        setNeedsLayout()
    }

    /// Phone-style pad: 1–9, then (extra) 0 delete. The extra key is the decimal separator,
    /// "+" for phone numbers, or the globe (number-only fields, when the system needs one).
    private func rebuildPad() {
        var k = (1...9).map { Key(.char(String($0))) }
        switch field {
        case .decimalPad: k.append(Key(.char(Locale.current.decimalSeparator ?? ",")))
        case .phonePad: k.append(Key(.char("+")))
        default: k.append(Key(showsGlobe ? .globe : .layerSwitch))
        }
        k.append(Key(.char("0")))
        k.append(Key(.delete))
        keys = k
        for key in keys {
            key.cap.isUserInteractionEnabled = false
            addSubview(key.cap)
        }
        refreshCaps()
        setNeedsLayout()
    }

    private func layoutPad(top: CGFloat) {
        let pad: CGFloat = 6, gap: CGFloat = 6, rowGap: CGFloat = 7
        let w = (bounds.width - 2 * pad - 2 * gap) / 3
        let h = (bounds.height - top - 4 - 3 * rowGap) / 4
        for (i, key) in keys.enumerated() {
            let r = i / 3, c = i % 3
            key.frame = CGRect(x: pad + CGFloat(c) * (w + gap), y: top + CGFloat(r) * (h + rowGap), width: w, height: h)
            key.cap.frame = key.frame
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // iPhone system keyboard proportions: 3pt sides, 6pt between keys, 11pt between rows.
        let pad: CGFloat = 3, gap: CGFloat = 6, rowGap: CGFloat = 11
        let w = bounds.width
        // Inset from the sides and top so the pills follow the keyboard's rounded corners.
        // 8pt above the chips, the same as between the chips and the keys (top = topBarHeight + 4).
        // While searching emoji, the results row sits above the search field (like Apple's).
        let extra: CGFloat = emojiQuery != nil ? Self.searchRowHeight : 0
        emojiResults.frame = CGRect(x: 8, y: 4, width: w - 16, height: Self.searchRowHeight - 4)
        topBar.frame = CGRect(x: 16, y: 8 + extra, width: w - 32, height: topBarHeight - 12)
        let top = topBarHeight + 4 + extra
        if keyLayer == .pad { return layoutPad(top: top) }
        let rowH = min(44, (bounds.height - top - 4 - 3 * rowGap) / 4)
        let unit = (w - 2 * pad - 9 * gap) / 10
        func y(_ r: Int) -> CGFloat { top + CGFloat(r) * (rowH + rowGap) }

        var i = 0
        // Row 1: ten keys
        for c in 0..<10 { keys[i].frame = CGRect(x: pad + CGFloat(c) * (unit + gap), y: y(0), width: unit, height: rowH); i += 1 }
        // Row 2: ten (numbers/symbols) or nine centered (letters)
        let r2 = keyLayer == .letters ? 9 : 10
        let inset = keyLayer == .letters ? (unit + gap) / 2 : 0
        for c in 0..<r2 { keys[i].frame = CGRect(x: pad + inset + CGFloat(c) * (unit + gap), y: y(1), width: unit, height: rowH); i += 1 }
        // Row 3: modifier, chars, delete
        let modW = unit * 1.35
        keys[i].frame = CGRect(x: pad, y: y(2), width: modW, height: rowH); i += 1
        let charCount = keyLayer == .letters ? 7 : 5
        let charW = keyLayer == .letters ? unit : unit * 1.35
        let middle = CGFloat(charCount) * charW + CGFloat(charCount - 1) * gap
        var x = (w - middle) / 2
        for _ in 0..<charCount { keys[i].frame = CGRect(x: x, y: y(2), width: charW, height: rowH); x += charW + gap; i += 1 }
        keys[i].frame = CGRect(x: w - pad - modW, y: y(2), width: modW, height: rowH); i += 1
        // Row 4: 123, (globe), clips, space, return
        let smallW = unit * 1.25, retW = unit * 2.5
        x = pad
        while i < keys.count {
            let key = keys[i]
            let width: CGFloat
            switch key.kind {
            case .space: width = w - pad - retW - gap - x
            case .ret: width = retW
            default: width = smallW
            }
            key.frame = CGRect(x: x, y: y(3), width: width, height: rowH)
            x += width + gap
            i += 1
        }
        for key in keys { key.cap.frame = key.frame }
    }

    // MARK: Caps

    private func refreshCaps() {
        for key in keys {
            switch key.kind {
            case .char(let s): key.cap.configure(text: display(s), style: .light, big: true)
            case .shift:
                key.cap.configure(symbol: shift == .lock ? "capslock.fill" : (shift == .once ? "shift.fill" : "shift"),
                                  style: shift == .off ? .dark : .highlighted)
            case .symbolSwitch: key.cap.configure(text: keyLayer == .numbers ? "#+=" : "123", style: .dark)
            case .delete: key.cap.configure(symbol: "delete.left", style: .dark)
            case .layerSwitch: key.cap.configure(text: keyLayer == .letters ? "123" : "ABC", style: .dark)
            case .globe: key.cap.configure(symbol: "globe", style: .dark)
            case .emoji: key.cap.configure(symbol: "face.smiling", style: .dark)
            case .clips: key.cap.configure(symbol: "list.clipboard", style: .dark)
            case .space: key.cap.configure(text: "space", style: .light)
            case .ret: key.cap.configure(symbol: "return", style: .dark)
            }
        }
    }

    private func display(_ s: String) -> String {
        keyLayer == .letters && shift != .off ? s.uppercased() : s
    }

    // MARK: Recent clips bar

    /// Shows up to three recent items above the keys (tap to type one).
    typealias RecentItem = (title: String, thumb: UIImage?, text: () -> String?)
    private var recentItems: [RecentItem] = []
    /// Spell checking is slow (tens of ms), so it runs off the main thread: touches never wait for it.
    /// The suggester is only touched on `suggestQueue`.
    private let suggester = WordSuggester()
    private let suggestQueue = DispatchQueue(label: "clipstack.suggest", qos: .userInitiated)
    private let latestRequest = RequestCounter()
    private var suggestions: [String] = []
    /// The word `suggestions` and `pendingCorrection` were computed for.
    private var suggestedWord = ""
    private var pendingCorrection: String?
    /// Odds of each letter coming next in the word being typed (weights ambiguous taps).
    private var nextLetterOdds: [Character: Double] = [:]
    private weak var sentLexicon: Lexicon?
    /// Typing in English right now (recent words look English).
    private var english = false
    /// Where each letter of the word being typed was tapped (nil entries: not tapped).
    private var wordTaps: [CGPoint] = []

    func setReplacements(_ map: [String: String]) {
        suggestQueue.async { [suggester] in suggester.replacements = map }
    }
    private var shownSuggestions: [String]?
    /// The last autocorrection, offered in the bar so it can be undone.
    private var lastCorrection: (original: String, corrected: String)?

    func setRecent(_ items: [RecentItem]) {
        recentItems = items
        shownSuggestions = nil
        renderTopBar()
    }

    /// The bar shows suggestions while a word is being typed, otherwise the recent items.
    private func renderTopBar() {
        if emojiQuery != nil { return renderEmojiSearchBar() }
        let word = currentWord()
        var items: [String] = []
        var revert: String?
        if !word.isEmpty, actions.allowsAutocorrect() || lastSwipe != nil {
            items = suggestedWord == word ? suggestions : []
        } else if word.isEmpty, let lc = lastCorrection, (actions.contextBefore() ?? "").hasSuffix(lc.corrected + " ") {
            revert = lc.original
        }
        // Like Apple: an emoji for the word (or the word autocorrect will make).
        var emoji: String?
        if !word.isEmpty, actions.allowsAutocorrect() || lastSwipe != nil {
            let target = (lastSwipe == nil && suggestedWord == word ? pendingCorrection : nil) ?? word
            emoji = EmojiWords.shared.emoji(for: target, english: english)
        }
        let key = revert.map { ["↩︎" + $0] } ?? (word.isEmpty ? [] : ["\u{1}" + word, "\u{2}" + (emoji ?? "")] + items)
        if key == shownSuggestions { return }
        shownSuggestions = key
        if let revert { return showSuggestionBar(literal: nil, items: [], revert: revert) }
        if word.isEmpty { return showRecentBar() }
        showSuggestionBar(literal: word, items: items, revert: nil, emoji: emoji)
    }

    private func showSuggestionBar(literal: String?, items: [String], revert: String?, emoji: String? = nil) {
        topBar.arrangedSubviews.forEach { $0.removeFromSuperview() }
        topBar.distribution = .fillEqually
        if let revert {
            let b = UIButton(configuration: Self.suggestionConfig("“\(revert)”", bold: false))
            b.addAction(UIAction { [weak self] _ in self?.undoCorrection() }, for: .touchUpInside)
            topBar.addArrangedSubview(b)
            topBar.addArrangedSubview(UIView())
            topBar.addArrangedSubview(UIView())
            return
        }
        guard let literal else { return }
        let correction = (lastSwipe == nil && suggestedWord == literal) ? pendingCorrection : nil
        // Like Apple: the word as typed (quoted) when it would be corrected, then the suggestions,
        // with the one autocorrect will use in bold.
        var slots: [(text: String, title: String, bold: Bool, keep: Bool)] = []
        if correction != nil { slots.append((literal, "“\(literal)”", false, true)) }
        for s in items { slots.append((s, s, s == correction, false)) }
        if slots.isEmpty { slots.append((literal, literal, false, true)) }
        for slot in slots.prefix(emoji == nil ? 3 : 2) {
            let b = UIButton(configuration: Self.suggestionConfig(slot.title, bold: slot.bold))
            b.addAction(UIAction { [weak self] _ in self?.pick(slot.text, keep: slot.keep) }, for: .touchUpInside)
            topBar.addArrangedSubview(b)
        }
        if let emoji {
            while topBar.arrangedSubviews.count < 2 { topBar.addArrangedSubview(UIView()) }
            var c = Self.suggestionConfig(emoji, bold: false)
            c.attributedTitle?.font = .systemFont(ofSize: 24)
            let b = UIButton(configuration: c)
            b.addAction(UIAction { [weak self] _ in self?.pickEmoji(emoji) }, for: .touchUpInside)
            topBar.addArrangedSubview(b)
        }
        while topBar.arrangedSubviews.count < 3 { topBar.addArrangedSubview(UIView()) }
    }

    private static func suggestionConfig(_ title: String, bold: Bool) -> UIButton.Configuration {
        var c = UIButton.Configuration.plain()
        var t = AttributedString(title)
        t.font = .systemFont(ofSize: 16, weight: bold ? .semibold : .regular)
        c.attributedTitle = t
        c.titleLineBreakMode = .byTruncatingMiddle
        c.baseForegroundColor = .label
        c.cornerStyle = .capsule
        c.background.backgroundColor = bold
            ? UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.16) : UIColor(white: 0, alpha: 0.08) }
            : .clear
        c.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 8)
        return c
    }

    /// Replaces the word being typed with a suggestion and adds a space.
    private func pick(_ text: String, keep: Bool) {
        feedback()
        let word = currentWord()
        TestLog.write("pick \(word) -> \(text) swipe=\(lastSwipe != nil)")
        if keep {
            remember(word)
        } else {
            if lastSwipe != nil { decoder.noteUse(text, weight: 3) }
            for _ in 0..<word.count { actions.deleteBackward() }
            actions.insert(text)
        }
        actions.insert(" ")
        lastCorrection = nil
        lastSwipe = nil
        if shift == .once { shift = .off; refreshCaps() }
        afterEdit()
    }

    /// Replaces the word being typed with its emoji (no space, like the system keyboard).
    private func pickEmoji(_ emoji: String) {
        feedback()
        let word = currentWord()
        TestLog.write("emoji \(word) -> \(emoji)")
        for _ in 0..<word.count { actions.deleteBackward() }
        actions.insert(emoji)
        EmojiPanelView.noteRecent(emoji)
        lastCorrection = nil
        lastSwipe = nil
        if shift == .once { shift = .off; refreshCaps() }
        afterEdit()
    }

    private func undoCorrection() {
        guard let lc = lastCorrection else { return }
        TestLog.write("undo \(lc.corrected) -> \(lc.original)")
        feedback()
        for _ in 0..<(lc.corrected.count + 1) { actions.deleteBackward() }
        actions.insert(lc.original + " ")
        remember(lc.original)
        lastCorrection = nil
        afterEdit()
    }

    /// The letters right before the cursor (the word being typed).
    private func currentWord() -> String {
        let before = actions.contextBefore() ?? ""
        var word = ""
        for ch in before.reversed() {
            guard ch.isLetter || ch == "'" || ch == "-" else { break }
            word.insert(ch, at: word.startIndex)
        }
        return word.trimmingCharacters(in: CharacterSet(charactersIn: "'-"))
    }

    /// The word before the one being typed, in the same sentence (for context), lowercase.
    /// For a swipe (`startingNewWord`), the word right before the cursor is the previous one.
    /// The last few finished words, oldest first (not the one being typed).
    private func recentWords(startingNewWord: Bool = false, count: Int = 3) -> [String] {
        var before = Substring((actions.contextBefore() ?? "").suffix(120))
        if !startingNewWord {
            while let c = before.last, c.isLetter || c == "'" || c == "-" { before = before.dropLast() }
        }
        return before.split { !$0.isLetter }.suffix(count).map { $0.lowercased() }
    }

    private func previousWord(startingNewWord: Bool = false) -> String? {
        var before = Substring(actions.contextBefore() ?? "")
        // Skip the word in progress, then the spaces before it.
        if !startingNewWord {
            while let c = before.last, c.isLetter || c == "'" || c == "-" { before = before.dropLast() }
            guard before.last == " " else { return nil }
        }
        while before.last == " " { before = before.dropLast() }
        var word = ""
        while let c = before.last, c.isLetter { word.insert(c, at: word.startIndex); before = before.dropLast() }
        return word.isEmpty ? nil : word.lowercased()
    }

    /// Fixes the word just finished (before a space or punctuation), if autocorrect applies.
    private func autocorrectCurrentWord() {
        guard actions.allowsAutocorrect() else { return }
        let word = currentWord()
        guard !word.isEmpty else { lastCorrection = nil; return }
        // Usually already computed in the background while the word was typed.
        let spatial = tapOdds(for: word)
        let previous = previousWord()
        let fixed = suggestedWord == word ? pendingCorrection : suggestQueue.sync { [suggester] in suggester.correction(for: word, previous: previous, spatial: spatial) }
        TestLog.write("word \(word) prev=\(previous ?? "-") fix=\(fixed ?? "-")")
        // A word typed right after deleting a swipe is what the swipe should have been.
        if lastSwipe == nil { decoder.noteUse(fixed ?? word, weight: retypingSwipe ? 3 : 1) }
        retypingSwipe = false
        guard let fixed, fixed != word else {
            lastCorrection = nil
            // A real word the list doesn't have ("acentuações"): learn it, so swiping finds it too.
            if word.count >= 3 {
                suggestQueue.async { [weak self, suggester] in
                    guard suggester.lexicon?.isKnown(word) == false, suggester.isKnown(word) else { return }
                    DispatchQueue.main.async { self?.remember(word) }
                }
            }
            return
        }
        for _ in 0..<word.count { actions.deleteBackward() }
        actions.insert(fixed)
        lastCorrection = (word, fixed)
    }

    /// Adds a word to the personal dictionary (autocorrect leaves it alone, swiping finds it).
    private func remember(_ word: String) {
        let w = word.lowercased()
        suggestQueue.async { [suggester] in suggester.learn(w) }
        decoder.addLearned(w)
    }

    /// For each tapped letter of `word`, how likely each letter key was the one meant, from
    /// where the finger landed (the same touch model as `key(at:)`, without the word odds).
    private func tapOdds(for word: String) -> [[Character: Double]]? {
        guard !word.isEmpty, wordTaps.count == word.count, keyLayer == .letters, let first = keys.first else { return nil }
        let sx = (first.frame.width + 6) * 0.3, sy = (first.frame.height + 11) * 0.3
        let rowTops = Array(Set(keys.map { $0.frame.minY })).sorted()
        return wordTaps.map { p in
            var odds: [Character: Double] = [:]
            for k in keys {
                guard case .char(let s) = k.kind, let ch = s.first, ch.isLetter else { continue }
                let row = rowTops.firstIndex(of: k.frame.minY) ?? 0
                let shift: CGFloat = [0, 0.038, 0.088, 0.088][min(row, 3)] * k.frame.height
                let dx = (p.x - k.frame.midX) / sx, dy = (p.y - k.frame.midY - shift) / sy
                let v = exp(-0.5 * Double(dx * dx + dy * dy))
                if v > 1e-6 { odds[ch] = v }
            }
            let total = odds.values.reduce(0, +)
            return total > 0 ? odds.mapValues { $0 / total } : [:]
        }
    }

    /// Refreshes shift and the suggestion bar after any edit.
    func afterEdit() {
        updateAutoShift()
        let word = currentWord()
        if let ls = lastSwipe, ls.word != word { lastSwipe = nil }
        // Portuguese or English, from the last few words; the dictionary follows.
        english = decoder.looksEnglish(recentWords())
        if let lexicon = decoder.lexicon(english: english), lexicon !== sentLexicon {
            sentLexicon = lexicon
            suggestQueue.async { [suggester] in suggester.lexicon = lexicon }
        }
        // Taps belong to the letters typed since the word started; deleting drops them.
        if word.isEmpty { wordTaps = [] } else if wordTaps.count > word.count { wordTaps.removeLast(wordTaps.count - word.count) }
        nextLetterOdds = decoder.lexicon(english: english)?.nextLetterOdds(after: Lexicon.fold(word.lowercased())) ?? [:]
        let spatial = tapOdds(for: word)
        let previous = previousWord()
        let id = latestRequest.next()
        if let ls = lastSwipe {
            suggestions = Array(ls.alternatives.prefix(3))
            suggestedWord = word
            pendingCorrection = nil
        } else if word.isEmpty || !actions.allowsAutocorrect() {
            suggestions = []
            suggestedWord = word
            pendingCorrection = nil
        } else {
            // The bar updates when the results arrive; requests overtaken by newer keystrokes are skipped.
            suggestQueue.async { [weak self, suggester, latestRequest] in
                guard latestRequest.isLatest(id) else { return }
                let items = suggester.suggestions(for: word, previous: previous, spatial: spatial)
                let fix = suggester.correction(for: word, previous: previous, spatial: spatial)
                DispatchQueue.main.async {
                    guard let self, latestRequest.isLatest(id) else { return }
                    self.suggestions = items
                    self.suggestedWord = word
                    self.pendingCorrection = fix
                    self.renderTopBar()
                }
            }
            if suggestedWord != word, shownSuggestions?.isEmpty == false { return }
        }
        renderTopBar()
    }

    private func showRecentBar() {
        let items = recentItems
        topBar.arrangedSubviews.forEach { $0.removeFromSuperview() }
        topBar.distribution = .fill
        var clipsConfig = Self.barConfig(symbol: "list.clipboard.fill", title: nil, tint: true)
        clipsConfig.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
        clipsConfig.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4)
        let clips = UIButton(configuration: clipsConfig)
        clips.addAction(UIAction { [weak self] _ in self?.actions.showClips() }, for: .touchUpInside)
        clips.widthAnchor.constraint(equalToConstant: 44).isActive = true
        topBar.addArrangedSubview(clips)
        if items.isEmpty {
            let hint = UILabel()
            hint.text = hasFullAccess ? "Copy something to see it here" : "Allow Full Access to see your Carbonpad history"
            hint.font = .preferredFont(forTextStyle: .footnote)
            hint.textColor = .secondaryLabel
            topBar.addArrangedSubview(hint)
            return
        }
        for item in items.prefix(3) {
            var config = Self.barConfig(symbol: nil, title: item.title, tint: false)
            if let thumb = item.thumb {
                config.image = Self.roundedThumb(thumb, size: 22)
                config.imagePadding = 6
            }
            let b = UIButton(configuration: config)
            b.addAction(UIAction { [weak self] _ in
                guard let self, let text = item.text() else { return }
                self.feedback()
                self.actions.insert(text)
                self.afterEdit()
            }, for: .touchUpInside)
            topBar.addArrangedSubview(b)
        }
        topBar.distribution = .fill
        if topBar.arrangedSubviews.count > 1 {
            for v in topBar.arrangedSubviews.dropFirst() {
                v.widthAnchor.constraint(equalTo: topBar.arrangedSubviews[1].widthAnchor).isActive = true
            }
        }
    }

    private static func roundedThumb(_ image: UIImage, size: CGFloat) -> UIImage {
        let rect = CGRect(x: 0, y: 0, width: size, height: size)
        return UIGraphicsImageRenderer(size: rect.size).image { _ in
            UIBezierPath(roundedRect: rect, cornerRadius: 5).addClip()
            let scale = max(size / image.size.width, size / image.size.height)
            let w = image.size.width * scale, h = image.size.height * scale
            image.draw(in: CGRect(x: (size - w) / 2, y: (size - h) / 2, width: w, height: h))
        }.withRenderingMode(.alwaysOriginal)
    }

    /// A short notice over the keys (e.g. "Image copied").
    func showToast(_ text: String) {
        let label = PaddedLabel()
        label.text = text
        label.font = .systemFont(ofSize: 14, weight: .semibold)
        label.textAlignment = .center
        label.textColor = .label
        label.backgroundColor = UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.25, alpha: 0.97) : UIColor(white: 1, alpha: 0.97) }
        label.layer.cornerRadius = 16
        label.layer.cornerCurve = .continuous
        label.clipsToBounds = true
        label.numberOfLines = 2
        let size = label.sizeThatFits(CGSize(width: bounds.width - 40, height: 80))
        label.frame = CGRect(x: (bounds.width - size.width) / 2, y: topBarHeight + 14, width: size.width, height: size.height)
        label.alpha = 0
        addSubview(label)
        UIView.animate(withDuration: 0.15) { label.alpha = 1 }
        UIView.animate(withDuration: 0.25, delay: 2.2, options: []) { label.alpha = 0 } completion: { _ in label.removeFromSuperview() }
    }

    private static func barConfig(symbol: String?, title: String?, tint: Bool) -> UIButton.Configuration {
        var c = UIButton.Configuration.plain()
        if let symbol { c.image = UIImage(systemName: symbol) }
        if let title {
            var t = AttributedString(title)
            t.font = .preferredFont(forTextStyle: .footnote)
            c.attributedTitle = t
            c.titleLineBreakMode = .byTruncatingTail
        }
        c.baseForegroundColor = tint ? .clipStackTint : .label
        c.background.backgroundColor = UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.1) : UIColor(white: 0, alpha: 0.06) }
        c.cornerStyle = .capsule
        c.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12)
        return c
    }

    // MARK: Touches

    /// Which key a touch at `p` means. Like the Android keyboard (LatinIME) and published
    /// studies: every point belongs to some key; each letter key has a Gaussian touch model
    /// (people hit lower rows a little below center), weighed by how likely that letter is to
    /// come next in a real word; the middle of every key is anchored so it always types itself.
    private func key(at p: CGPoint) -> Key? {
        guard emojiPanel == nil, p.y >= topBar.frame.maxY, let first = keys.first else { return nil }
        let gap: CGFloat = 6, rowGap: CGFloat = 11
        // Function keys own their rectangle plus half the gap around it.
        for k in keys {
            if case .char = k.kind { continue }
            if k.frame.insetBy(dx: -gap / 2, dy: -rowGap / 2).contains(p) { return k }
        }
        // Anchors: the middle of a letter key always types that letter.
        for k in keys {
            guard case .char = k.kind else { continue }
            if abs(p.x - k.frame.midX) < k.frame.width * 0.3, abs(p.y - k.frame.midY) < k.frame.height * 0.35 { return k }
        }
        let rowTops = Array(Set(keys.map { $0.frame.minY })).sorted()
        let sx = (first.frame.width + gap) * 0.3, sy = (first.frame.height + rowGap) * 0.3
        let usePrior = keyLayer == .letters && !nextLetterOdds.isEmpty
        var best: Key?
        var bestScore = -CGFloat.greatestFiniteMagnitude
        for k in keys {
            guard case .char(let s) = k.kind else { continue }
            let row = rowTops.firstIndex(of: k.frame.minY) ?? 0
            let shift: CGFloat = [0, 0.038, 0.088, 0.088][min(row, 3)] * k.frame.height
            let dx = (p.x - k.frame.midX) / sx, dy = (p.y - k.frame.midY - shift) / sy
            var score = -0.5 * (dx * dx + dy * dy)
            if usePrior, let ch = s.first {
                score += CGFloat(log(max(nextLetterOdds[ch] ?? 0, 0.01)))
            }
            if score > bestScore { bestScore = score; best = k }
        }
        return best ?? keys.min { dist($0.frame, p) < dist($1.frame, p) }
    }

    private func dist(_ r: CGRect, _ p: CGPoint) -> CGFloat {
        let dx = max(r.minX - p.x, 0, p.x - r.maxX), dy = max(r.minY - p.y, 0, p.y - r.maxY)
        return dx * dx + dy * dy * 1.5
    }

    private func feedback() {
        if hasFullAccess { haptic.impactOccurred(intensity: 0.7); haptic.prepare() }
        UIDevice.current.playInputClick()
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        // Touches the system took away without telling us must not block swipes or later taps.
        // (An ended touch still listed here is a real tap whose end arrives in this same event:
        // it's typed below, so only cancelled ones are dropped.)
        // A touch that ended but isn't part of this event lost its end: drop it too.
        let current = event?.allTouches ?? []
        func lost(_ t: UITouch) -> Bool { t.phase == .cancelled || (t.phase == .ended && !current.contains(t)) }
        for (other, k) in active where lost(other) {
            k.cap.isPressed = false
            active[other] = nil
        }
        if let st = swipeTouch, lost(st) { swipeTouch = nil; swiping = false; endTrail() }
        for t in touches {
            let p = t.location(in: self)
            // Fast typing: a new touch commits the previous character first (so the next-letter
            // odds for this touch already include it).
            for (other, k) in active where other !== t {
                if case .char = k.kind, accentTouch == nil, !swiping {
                    if other === swipeTouch { swipeTouch = nil }
                    commit(k); release(other)
                }
            }
            guard let key = key(at: p) else { continue }
            key.lastTouch = p
            active[t] = key
            key.cap.isPressed = true
            feedback()
            // A swipe can start from a letter when no other letter is held (a held shift or a
            // lingering space doesn't block it).
            let otherLetters = active.filter { $0.key !== t && { if case .char = $0.value.kind { return true } else { return false } }($0) }
            if case .char = key.kind, keyLayer == .letters, emojiQuery == nil, otherLetters.isEmpty, swipeTouch == nil || swipeTouch?.phase == .ended {
                swipeTouch = t
                swiping = false
                swipePoints = [t.location(in: self)]
                swipeStart = t.timestamp
            }
            switch key.kind {
            case .delete:
                deleteOnce()
                deleteTimer?.invalidate()
                deleteTimer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: false) { [weak self] _ in
                    self?.deleteTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { _ in self?.deleteOnce() }
                }
            case .char(let s) where keyLayer == .letters && Self.accents[s] != nil:
                accentTimer?.invalidate()
                accentTimer = Timer.scheduledTimer(withTimeInterval: 0.38, repeats: false) { [weak self] _ in
                    self?.openAccents(for: key, touch: t)
                }
            case .space:
                spaceStartX = p.x
                cursorTimer?.invalidate()
                cursorTimer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: false) { [weak self] _ in
                    self?.startCursorMode(t)
                }
            case .globe:
                actions.globe(self, event)
            default: break
            }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            if t === accentTouch, let popup = accentPopup {
                popup.select(at: t.location(in: popup))
                continue
            }
            if t === cursorTouch {
                moveCursor(to: t.location(in: self))
                continue
            }
            if let key = active[t], key.kind == .space, abs(t.location(in: self).x - spaceStartX) > 14 {
                // Sliding along the space bar moves the cursor right away.
                startCursorMode(t)
                cursorX = spaceStartX
                moveCursor(to: t.location(in: self))
                continue
            }
            if t === swipeTouch {
                let p = t.location(in: self)
                // All the samples since the last event (120 Hz+), so quick corners aren't lost.
                let samples = event?.coalescedTouches(for: t)?.map { $0.location(in: self) } ?? [p]
                swipePoints.append(contentsOf: samples.isEmpty ? [p] : samples)
                let unit = keys.first?.frame.width ?? 30
                if !swiping, let s0 = swipePoints.first, hypot(p.x - s0.x, p.y - s0.y) > unit * 1.0 {
                    // Moved across keys: this is a swipe, not a tap.
                    swiping = true
                    accentTimer?.invalidate()
                    active[t]?.cap.isPressed = false
                    startTrail()
                }
                if swiping { updateTrail(); continue }
            }
            // The key is decided where the finger lands; small rolls before lifting don't change it.
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            if t === cursorTouch {
                endCursorMode()
                release(t)
                continue
            }
            if t === accentTouch, let popup = accentPopup {
                if let choice = popup.selected { type(display(choice)) }
                closeAccents()
                release(t)
                continue
            }
            if t === swipeTouch {
                swipeTouch = nil
                if swiping {
                    swiping = false
                    // A quick, short slide is a sloppy tap: type the key it started on.
                    let quickTap = t.timestamp - swipeStart < 0.22 && pathLength() < (keys.first?.frame.width ?? 30) * 1.8
                    if quickTap || !finishSwipe(), let key = active[t] {
                        endTrail()
                        swipePoints = []
                        commit(key)
                    }
                    release(t)
                    continue
                }
            }
            if let key = active[t] {
                if key.kind == .globe { actions.globe(self, event) }
                commit(key)
            }
            release(t)
        }
    }

    /// The system can cancel touches (edge gestures, a pan it thinks is its own). A cancelled
    /// swipe is still decoded; a cancelled tap types nothing.
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            if t === cursorTouch { endCursorMode() }
            if t === accentTouch {
                closeAccents()
                release(t)
                continue
            }
            if t === swipeTouch && swiping { continue }
            if t === swipeTouch { swipeTouch = nil }
            release(t)   // a cancelled tap types nothing (the system took the gesture)
        }
        touchesEnded(touches.filter { $0 === swipeTouch && swiping }, with: event)
    }

    // MARK: Cursor

    private func startCursorMode(_ t: UITouch) {
        guard cursorTouch == nil, active[t]?.kind == .space else { return }
        cursorTimer?.invalidate()
        cursorTimer = nil
        cursorTouch = t
        cursorX = t.location(in: self).x
        cursorY = t.location(in: self).y
        goalX = nil
        expected = nil
        lastSwipe = nil
        lastCorrection = nil
        cursorTick.prepare()
        cursorTick.selectionChanged()
        // Blank keys while the keyboard acts as a trackpad.
        UIView.animate(withDuration: 0.15) { self.keys.forEach { $0.cap.alpha = 0.25 } }
    }

    /// One character per ~9 points sideways; one line per ~36 points up or down.
    private func moveCursor(to p: CGPoint) {
        let step: CGFloat = 9, lineStep: CGFloat = 36
        // One line per event: the text around the cursor is only up to date after each move.
        if abs(p.y - cursorY) >= lineStep {
            let down = p.y > cursorY
            cursorY += down ? lineStep : -lineStep
            cursorX = p.x            // sideways drift while moving up/down doesn't count
            moveLine(down: down)
            return
        }
        var moved = 0
        while p.x - cursorX >= step { cursorX += step; moved += 1 }
        while cursorX - p.x >= step { cursorX -= step; moved -= 1 }
        guard moved != 0 else { return }
        // Sliding sideways: a little up/down wobble on the way doesn't change lines.
        cursorY += (p.y - cursorY) * 0.6
        goalX = nil
        expected = nil
        actions.moveCursor(moved)
        cursorTick.selectionChanged()
    }

    /// To about the same spot on the line above or below. Keyboards can't see how the app
    /// lays out text, so lines are rebuilt here: words wrapped at about the screen width in the
    /// system font, and the cursor lands where the text is about as wide as it was.
    private func moveLine(down: Bool) {
        var before = Array(actions.contextBefore() ?? ""), after = Array(actions.contextAfter() ?? "")
        let whole = before + after
        // The app hasn't caught up with the last move yet: use where the cursor should be.
        if let e = expected, e.seen == before + ["\u{0}"] + after { before = e.before; after = e.after }
        else if let e = expected, e.before + e.after != whole { goalX = nil }
        let (offset, x) = TextLines.offset(before: before, after: after, down: down, width: bounds.width - 46, goal: goalX)
        goalX = x
        guard offset != 0 else { return }
        let split = min(max(0, before.count + offset), whole.count)
        expected = (before + ["\u{0}"] + after, Array(whole[..<split]), Array(whole[split...]))
        actions.moveCursor(offset)
        cursorTick.selectionChanged()
    }

    private func endCursorMode() {
        cursorTouch = nil
        UIView.animate(withDuration: 0.15) { self.keys.forEach { $0.cap.alpha = 1 } }
        wordTaps = []
        afterEdit()
    }

    private func release(_ t: UITouch) {
        if let key = active[t] {
            key.cap.isPressed = false
            if key.kind == .delete { deleteTimer?.invalidate(); deleteTimer = nil }
            if key.kind == .space { cursorTimer?.invalidate(); cursorTimer = nil }
        }
        accentTimer?.invalidate()
        active[t] = nil
        // Nothing held: no key may stay lit (the system sometimes drops a touch's end).
        if active.isEmpty { keys.forEach { $0.cap.isPressed = false } }
    }

    /// Runs a key on touch-up (characters, space, return, modifiers).
    private func commit(_ key: Key) {
        switch key.kind {
        case .char(let s) where keyLayer == .pad:
            actions.insert(s)
            afterEdit()
        case .char(let s):
            if s.count == 1, s.first?.isLetter == true {
                if lastSwipe != nil { wordTaps = [] }
                wordTaps.append(key.lastTouch)
                TestLog.write("tap \(s) \(Int(key.lastTouch.x)),\(Int(key.lastTouch.y))")
            } else {
                wordTaps = []
            }
            type(display(s))
        case .space: typeSpace()
        case .ret where emojiQuery != nil: endEmojiSearch(backToPanel: false)
        case .ret: actions.insert("\n"); lastCorrection = nil; afterEdit()
        case .shift: tapShift()
        case .layerSwitch: setLayer(keyLayer == .letters ? .numbers : .letters); updateAutoShift()
        case .symbolSwitch: setLayer(keyLayer == .numbers ? .symbols : .numbers)
        case .clips: actions.showClips()
        case .emoji where emojiQuery != nil: endEmojiSearch(backToPanel: true)
        case .emoji: showEmoji()
        case .delete, .globe: break
        }
    }

    // MARK: Accents

    private func openAccents(for key: Key, touch: UITouch) {
        guard case .char(let s) = key.kind, let options = Self.accents[s] else { return }
        feedback()
        let popup = AccentPopup(options: options.map(display))
        let cell: CGFloat = max(key.frame.width, 34)
        let width = cell * CGFloat(options.count) + 8
        var x = key.frame.minX - 4
        x = min(max(4, x), bounds.width - width - 4)
        // Above the key; the recent-items bar leaves room for the top row.
        let height: CGFloat = 48
        popup.frame = CGRect(x: x, y: max(0, key.frame.minY - height - 4), width: width, height: height)
        addSubview(popup)
        popup.select(at: touch.location(in: popup))
        accentPopup = popup
        accentTouch = touch
    }

    private func closeAccents() {
        accentPopup?.removeFromSuperview()
        accentPopup = nil
        accentTouch = nil
    }

    // MARK: Typing

    private func type(_ s: String) {
        if emojiQuery != nil { return typeEmojiQuery(s) }
        if [".", ",", "?", "!", ";", ":"].contains(s), lastSwipe == nil { autocorrectCurrentWord() }
        // Like Gboard: tapping a letter right after a swiped word starts a new word.
        if lastSwipe != nil, s.first?.isLetter == true { actions.insert(" ") }
        keepSwipe()
        lastSwipe = nil
        actions.insert(s)
        if shift == .once { shift = .off; refreshCaps() }
        if keyLayer != .letters, s == "'" { setLayer(.letters) }
        afterEdit()
    }

    /// Space; a double space after a word becomes ". " like the system keyboard.
    private func typeSpace() {
        if let q = emojiQuery {
            if !q.isEmpty, !q.hasSuffix(" ") { typeEmojiQuery(" ") }
            return
        }
        let before = actions.contextBefore() ?? ""
        if before.hasSuffix(" "), let prev = before.dropLast().last, prev.isLetter || prev.isNumber {
            actions.deleteBackward()
            actions.insert(". ")
            lastCorrection = nil
        } else {
            if lastSwipe == nil { autocorrectCurrentWord() }
            actions.insert(" ")
        }
        keepSwipe()
        lastSwipe = nil
        if keyLayer != .letters { setLayer(.letters) }
        afterEdit()
    }

    /// The swiped word was kept (the user moved on without changing it): count it as used.
    private func keepSwipe() {
        guard let ls = lastSwipe, !ls.word.isEmpty else { return }
        let before = actions.contextBefore() ?? ""
        if before.hasSuffix(ls.word) || before.hasSuffix(ls.word + " ") { decoder.noteUse(ls.word) }
    }

    private func deleteOnce() {
        if let q = emojiQuery {
            if !q.isEmpty { emojiQuery = String(q.dropLast()); renderEmojiSearchBar() }
            return
        }
        if let ls = lastSwipe, currentWord() == ls.word {
            TestLog.write("unswipe \(ls.word)")
            retypingSwipe = true
            for _ in 0..<ls.word.count { actions.deleteBackward() }
            lastSwipe = nil
            lastCorrection = nil
            afterEdit()
            return
        }
        TestLog.write("delete word=\(currentWord()) last=\((actions.contextBefore() ?? "").suffix(1))")
        actions.deleteBackward()
        lastCorrection = nil
        afterEdit()
    }

    private func tapShift() {
        let now = Date()
        shift = now.timeIntervalSince(lastShiftTap) < 0.3 ? .lock : (shift == .off ? .once : .off)
        lastShiftTap = now
        refreshCaps()
    }

    /// Capitalizes the first letter of a sentence.
    func updateAutoShift() {
        guard shift != .lock, keyLayer == .letters, emojiQuery == nil else { return }
        let before = actions.contextBefore() ?? ""
        let trimmed = before.trimmingCharacters(in: .whitespaces)
        let start = before.isEmpty || before.hasSuffix("\n")
            || (before.hasSuffix(" ") && [".", "!", "?"].contains(trimmed.last.map(String.init) ?? ""))
        let new: Shift = start ? .once : .off
        if new != shift { shift = new; refreshCaps() }
    }

    // MARK: Swipe typing

    private func startTrail() {
        trail.removeAllAnimations()
        trail.fillColor = nil
        trail.strokeColor = UIColor.clipStack.withAlphaComponent(0.65).cgColor
        trail.lineWidth = 7
        trail.lineCap = .round
        trail.lineJoin = .round
        trail.opacity = 1
        trail.zPosition = 100   // above the keys, which are re-added on layout changes
        if trail.superlayer == nil { layer.addSublayer(trail) }
        updateTrail()
    }

    private func updateTrail() {
        let path = UIBezierPath()
        // The trail shows the last part of the gesture, like the system keyboard.
        let pts = swipePoints.suffix(60)
        guard let first = pts.first else { return }
        path.move(to: first)
        pts.dropFirst().forEach { path.addLine(to: $0) }
        trail.path = path.cgPath
    }

    private func endTrail() {
        CATransaction.begin()
        // Only if no new swipe started while this one faded (it would erase the new trail).
        CATransaction.setCompletionBlock { [weak self] in
            guard let self, !self.swiping else { return }
            self.trail.removeFromSuperlayer()
        }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        fade.duration = 0.2
        trail.add(fade, forKey: "fade")
        trail.opacity = 0
        CATransaction.commit()
    }

    private func pathLength() -> CGFloat {
        zip(swipePoints, swipePoints.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
    }

    /// Types the swiped word; false when nothing matched.
    @discardableResult
    private func finishSwipe() -> Bool {
        endTrail()
        keepSwipe()
        retypingSwipe = false
        var centers: [Character: CGPoint] = [:]
        for k in keys {
            if case .char(let s) = k.kind, s.count == 1, let c = s.first, c.isLetter {
                centers[c] = CGPoint(x: k.frame.midX, y: k.frame.midY)
            }
        }
        let unit = keys.first?.frame.width ?? 30
        let prevWord = previousWord(startingNewWord: true)
        let words = decoder.decode(swipePoints, centers: centers, unit: unit, previous: prevWord,
                                   english: decoder.looksEnglish(recentWords(startingNewWord: true)))
        TestLog.centers(centers)
        TestLog.write("trace unit=\(Int(unit)) prev=\(prevWord ?? "-") out=\(words.joined(separator: "|")) " + swipePoints.map { "\(Int($0.x)),\(Int($0.y))" }.joined(separator: " "))
        swipePoints = []
        guard var word = words.first else { return false }
        feedback()
        // A space before the word unless we're at the start or after a space.
        let before = actions.contextBefore() ?? ""
        if let last = before.last, !last.isWhitespace, !"([{\"'“‘".contains(last) { actions.insert(" ") }
        let cap: (String) -> String = { [shift] w in
            shift == .lock ? w.uppercased() : (shift == .once ? w.prefix(1).uppercased() + w.dropFirst() : w)
        }
        word = cap(word)
        actions.insert(word)
        lastCorrection = nil
        lastSwipe = (word, words.dropFirst().map(cap))
        if shift == .once { shift = .off; refreshCaps() }
        afterEdit()
        return true
    }

    // MARK: Emoji

    private var emojiPanel: EmojiPanelView?

    private func showEmoji() {
        // Takes the whole keyboard, top bar included (Apple puts its emoji search there).
        let panel = EmojiPanelView(frame: bounds)
        panel.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        panel.onEmoji = { [weak self] e in
            self?.feedback()
            self?.actions.insert(e)
        }
        panel.onDelete = { [weak self] in self?.feedback(); self?.deleteOnce() }
        panel.onABC = { [weak self] in self?.feedback(); self?.hideEmoji() }
        panel.onSearch = { [weak self] in self?.feedback(); self?.startEmojiSearch() }
        addSubview(panel)
        emojiPanel = panel
        keys.forEach { $0.cap.isHidden = true }
        topBar.isHidden = true
    }

    // MARK: Emoji search
    // A keyboard can't host a working text field, so while searching the letter keys type the
    // query (shown in the top bar) instead of into the app, like Apple's emoji search.

    /// The emoji search text while searching; nil when not searching.
    private var emojiQuery: String?

    private func startEmojiSearch() {
        hideEmoji()
        emojiQuery = ""
        if keyLayer != .letters { setLayer(.letters) }
        if shift != .off { shift = .off; refreshCaps() }
        nextLetterOdds = [:]
        actions.setExtraHeight(Self.searchRowHeight)
        renderEmojiSearchBar()
    }

    private func endEmojiSearch(backToPanel: Bool) {
        feedback()
        emojiQuery = nil
        shownSuggestions = nil
        emojiResults.isHidden = true
        actions.setExtraHeight(0)
        setNeedsLayout()
        if backToPanel { showEmoji() } else { afterEdit() }
    }

    private func typeEmojiQuery(_ s: String) {
        emojiQuery = (emojiQuery ?? "") + s.lowercased()
        if shift == .once { shift = .off; refreshCaps() }
        if keyLayer != .letters, s == " " { setLayer(.letters) }
        renderEmojiSearchBar()
    }

    private static let searchRowHeight: CGFloat = 48
    /// The matching emoji, in a row above the search field while searching.
    private lazy var emojiResults: UIScrollView = {
        let v = UIScrollView()
        v.showsHorizontalScrollIndicator = false
        v.alwaysBounceHorizontal = true
        v.isHidden = true
        addSubview(v)
        return v
    }()
    private let searchCursor = UIView()

    /// Row 1: the matches (recent emoji before anything is typed). Row 2: [×] [🔍 query|].
    private func renderEmojiSearchBar() {
        guard let query = emojiQuery else { return }
        shownSuggestions = nil

        // Search field
        topBar.arrangedSubviews.forEach { $0.removeFromSuperview() }
        topBar.distribution = .fill
        let fieldBox = UIView()
        fieldBox.backgroundColor = UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.16) : .white }
        fieldBox.layer.cornerRadius = 17
        fieldBox.layer.cornerCurve = .continuous
        let glass = UIImageView(image: UIImage(systemName: "magnifyingglass", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .medium)))
        glass.tintColor = .secondaryLabel
        glass.setContentHuggingPriority(.required, for: .horizontal)
        let field = UILabel()
        field.font = .systemFont(ofSize: 16)
        field.lineBreakMode = .byTruncatingHead
        field.text = query.isEmpty ? "Search Emoji" : query
        field.textColor = query.isEmpty ? .secondaryLabel : .label
        searchCursor.backgroundColor = .tintColor
        searchCursor.layer.removeAllAnimations()
        let blink = CABasicAnimation(keyPath: "opacity")
        blink.fromValue = 1; blink.toValue = 0; blink.duration = 0.5
        blink.autoreverses = true; blink.repeatCount = .infinity
        blink.timingFunction = CAMediaTimingFunction(name: .easeIn)
        searchCursor.layer.add(blink, forKey: "blink")
        searchCursor.translatesAutoresizingMaskIntoConstraints = false
        // The cursor goes before the placeholder, after typed text.
        let row = UIStackView(arrangedSubviews: query.isEmpty ? [glass, searchCursor, field] : [glass, field, searchCursor])
        row.spacing = 4
        row.setCustomSpacing(6, after: glass)
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        fieldBox.addSubview(row)
        NSLayoutConstraint.activate([
            searchCursor.widthAnchor.constraint(equalToConstant: 2),
            searchCursor.heightAnchor.constraint(equalToConstant: 20),
            row.leadingAnchor.constraint(equalTo: fieldBox.leadingAnchor, constant: 10),
            row.trailingAnchor.constraint(lessThanOrEqualTo: fieldBox.trailingAnchor, constant: -10),
            row.centerYAnchor.constraint(equalTo: fieldBox.centerYAnchor),
        ])
        topBar.addArrangedSubview(fieldBox)

        var close = Self.barConfig(symbol: "xmark", title: nil, tint: false)
        close.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        close.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4)
        let closeButton = UIButton(configuration: close)
        closeButton.addAction(UIAction { [weak self] _ in self?.endEmojiSearch(backToPanel: true) }, for: .touchUpInside)
        closeButton.widthAnchor.constraint(equalToConstant: 34).isActive = true
        topBar.addArrangedSubview(closeButton)

        // Results
        let results = query.isEmpty
            ? (UserDefaults.standard.stringArray(forKey: "recentEmoji") ?? ["😂", "❤️", "👍", "🙏", "😊", "😍", "🔥", "😭"])
            : EmojiWords.shared.search(query, english: english)
        emojiResults.subviews.forEach { $0.removeFromSuperview() }
        let h = Self.searchRowHeight - 4
        var x: CGFloat = 0
        if results.isEmpty {
            let none = UILabel(frame: CGRect(x: 10, y: 0, width: 240, height: h))
            none.text = "No emoji found"
            none.font = .preferredFont(forTextStyle: .subheadline)
            none.textColor = .secondaryLabel
            emojiResults.addSubview(none)
        }
        for e in results {
            let b = UIButton(type: .system)
            b.setTitle(e, for: .normal)
            b.titleLabel?.font = .systemFont(ofSize: 30)
            b.frame = CGRect(x: x, y: 0, width: 44, height: h)
            b.addAction(UIAction { [weak self] _ in
                self?.feedback()
                self?.actions.insert(e)
                EmojiPanelView.noteRecent(e)
            }, for: .touchUpInside)
            emojiResults.addSubview(b)
            x += 44
        }
        emojiResults.contentSize = CGSize(width: x, height: h)
        emojiResults.contentOffset = .zero
        emojiResults.isHidden = false
        bringSubviewToFront(emojiResults)
        setNeedsLayout()
    }

    private func hideEmoji() {
        keys.forEach { $0.cap.isHidden = false }
        topBar.isHidden = false
        emojiPanel?.removeFromSuperview()
        emojiPanel = nil
        updateAutoShift()
    }

    func reset() {
        TouchLog.removeOldLog()
        decoder.preload()
        if emojiQuery != nil {
            emojiQuery = nil
            emojiResults.isHidden = true
            actions.setExtraHeight(0)
        }
        shownSuggestions = nil
        hideEmoji()
        keyLayer = initialLayer
        shift = .off
        closeAccents()
        rebuild()
        updateAutoShift()
        haptic.prepare()
    }
}

// MARK: - Views

final class KeyCap: UIView {
    enum Style { case light, dark, highlighted }
    private let label = UILabel()
    private let image = UIImageView()
    private var style: Style = .light

    var isPressed = false { didSet { if isPressed != oldValue { applyColors() } } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.cornerRadius = 9
        layer.cornerCurve = .continuous
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.3
        layer.shadowOffset = CGSize(width: 0, height: 1)
        layer.shadowRadius = 0
        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.6
        image.contentMode = .center
        image.preferredSymbolConfiguration = .init(pointSize: 18, weight: .regular)
        addSubview(label)
        addSubview(image)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = bounds.insetBy(dx: 2, dy: 0)
        image.frame = bounds
        // An explicit path keeps the key shadow off the slow offscreen render path.
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: 9).cgPath
    }

    func configure(text: String, style: Style, big: Bool = false) {
        label.text = text
        label.font = big ? .systemFont(ofSize: 23) : .systemFont(ofSize: 16)
        label.isHidden = false
        image.isHidden = true
        self.style = style
        applyColors()
    }

    func configure(symbol: String, style: Style) {
        image.image = UIImage(systemName: symbol)
        image.isHidden = false
        label.isHidden = true
        self.style = style
        applyColors()
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        applyColors()
    }

    private func applyColors() {
        let dark = traitCollection.userInterfaceStyle == .dark
        let light = dark ? UIColor(white: 1, alpha: 0.28) : .white
        let mod = dark ? UIColor(white: 1, alpha: 0.13) : UIColor(red: 0.67, green: 0.69, blue: 0.73, alpha: 1)
        let pressed = dark ? UIColor(white: 1, alpha: 0.45) : UIColor(white: 0.82, alpha: 1)
        switch style {
        case .light: backgroundColor = isPressed ? pressed : light
        case .dark: backgroundColor = isPressed ? light : mod
        case .highlighted: backgroundColor = .white
        }
        let fg: UIColor = style == .highlighted ? .black : .label
        label.textColor = fg
        image.tintColor = fg
    }
}

/// The accent picker shown while holding a letter. Slide to choose, lift to type.
final class AccentPopup: UIView {
    private let options: [String]
    private var labels: [UILabel] = []
    private(set) var selected: String?

    init(options: [String]) {
        self.options = options
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        layer.cornerRadius = 12
        layer.cornerCurve = .continuous
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.35
        layer.shadowRadius = 8
        layer.shadowOffset = CGSize(width: 0, height: 3)
        backgroundColor = UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.36, alpha: 1) : .white }
        for o in options {
            let l = UILabel()
            l.text = o
            l.font = .systemFont(ofSize: 24)
            l.textAlignment = .center
            l.layer.cornerRadius = 8
            l.layer.cornerCurve = .continuous
            l.clipsToBounds = true
            addSubview(l)
            labels.append(l)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let cell = (bounds.width - 8) / CGFloat(labels.count)
        for (i, l) in labels.enumerated() {
            l.frame = CGRect(x: 4 + CGFloat(i) * cell, y: 4, width: cell, height: bounds.height - 8)
        }
    }

    func select(at p: CGPoint) {
        layoutIfNeeded()
        let cell = (bounds.width - 8) / CGFloat(labels.count)
        let i = min(max(Int((p.x - 4) / cell), 0), labels.count - 1)
        let new = options[i]
        if new != selected {
            if selected != nil { UISelectionFeedbackGenerator().selectionChanged() }
            selected = new
        }
        for (j, l) in labels.enumerated() {
            l.backgroundColor = j == i ? .clipStack : .clear
            l.textColor = j == i ? .white : .label
        }
    }
}

private final class PaddedLabel: UILabel {
    private let insets = UIEdgeInsets(top: 9, left: 16, bottom: 9, right: 16)
    override func drawText(in rect: CGRect) { super.drawText(in: rect.inset(by: insets)) }
    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let s = super.sizeThatFits(CGSize(width: size.width - 32, height: size.height))
        return CGSize(width: s.width + 32, height: s.height + 18)
    }
}

/// Thread-safe "latest request" id, so stale background work is skipped.
final class RequestCounter: @unchecked Sendable {
    private var value = 0
    private let lock = NSLock()
    func next() -> Int { lock.lock(); defer { lock.unlock() }; value += 1; return value }
    func isLatest(_ id: Int) -> Bool { lock.lock(); defer { lock.unlock() }; return value == id }
}

/// Removes the debug touch log older builds wrote (it held typed text).
enum TouchLog {
    static func removeOldLog() {
        guard let dir = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.bluedevils.clipstack") else { return }
        try? FileManager.default.removeItem(at: dir.appendingPathComponent("Library/Caches/keyboard-touches.log"))
        try? FileManager.default.removeItem(at: dir.appendingPathComponent("keyboard-touches.log"))
    }
}

/// Estimated visual lines of the text around the cursor (word wrap, 17 pt system font).
enum TextLines {
    static var font = UIFont.systemFont(ofSize: 17)

    static func width(_ s: ArraySlice<Character>) -> CGFloat {
        (String(s) as NSString).size(withAttributes: [.font: font]).width
    }

    /// Start index of each visual line of a paragraph.
    static func rows(_ p: [Character], width maxW: CGFloat) -> [Int] {
        var starts = [0]
        var i = 0
        while i < p.count {
            // Next word and the spaces after it.
            var j = i
            while j < p.count, p[j] != " " { j += 1 }
            var k = j
            while k < p.count, p[k] == " " { k += 1 }
            let lineStart = starts.last!
            if i > lineStart, width(p[lineStart..<j]) > maxW { starts.append(i) }
            i = k
        }
        return starts
    }

    /// Characters to move the cursor for one line up or down.
    /// Characters to move, and the horizontal spot aimed at (`goal`, or the cursor's own).
    static func offset(before: [Character], after: [Character], down: Bool, width maxW: CGFloat, goal: CGFloat?) -> (Int, CGFloat) {
        let pStart = before.lastIndex(of: "\n").map { $0 + 1 } ?? 0
        let pEndAfter = after.firstIndex(of: "\n") ?? after.count
        let para = Array(before[pStart...]) + Array(after[..<pEndAfter])
        let col = before.count - pStart
        let starts = rows(para, width: maxW)
        let r = starts.lastIndex { $0 <= col } ?? 0
        let x = goal ?? width(para[starts[r]..<col])

        // The spot in a line (of `text`, from `a` up to `b`) closest to horizontal position x.
        func closest(_ text: [Character], _ a: Int, _ b: Int) -> Int {
            var best = a, bestD = CGFloat.infinity
            for idx in a...b {
                let d = abs(width(text[a..<idx]) - x)
                if d < bestD { best = idx; bestD = d } else if width(text[a..<idx]) > x { break }
            }
            return best
        }
        if down {
            if r + 1 < starts.count {
                let a = starts[r + 1], b = r + 2 < starts.count ? starts[r + 2] - 1 : para.count
                return (closest(para, a, b) - col, x)
            }
            guard pEndAfter < after.count else { return (para.count - col, x) }
            let next = Array(after[(pEndAfter + 1)...].prefix { $0 != "\n" })
            let nRows = rows(next, width: maxW)
            let b = nRows.count > 1 ? nRows[1] - 1 : next.count
            return ((para.count - col) + 1 + closest(next, 0, b), x)
        } else {
            if r > 0 {
                return (closest(para, starts[r - 1], starts[r] - 1) - col, x)
            }
            guard pStart > 0 else { return (-col, x) }
            let prevStart = before[..<(pStart - 1)].lastIndex(of: "\n").map { $0 + 1 } ?? 0
            let prev = Array(before[prevStart..<(pStart - 1)])
            let a = rows(prev, width: maxW).last ?? 0
            return (-(col + 1 + prev.count - closest(prev, a, prev.count)), x)
        }
    }
}

/// Temporary test log (taps, swipe traces, corrections) in the App Group, for tuning.
/// TODO: remove before release.
/// Typing log used while tuning swipe and autocorrect on the developer's own phone.
/// Debug builds only: App Store builds contain no logging code and delete any old log.
enum TestLog {
    #if DEBUG
    private static let queue = DispatchQueue(label: "testlog")
    private static var lastCenters = ""
    #endif
    static func write(_ line: @autoclosure () -> String) {
        #if DEBUG
        let line = line()
        let stamp = String(format: "%.3f", Date().timeIntervalSince1970)
        queue.async {
            guard let url = logURL else { return }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = Data((stamp + " " + line + "\n").utf8)
            if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(data); try? h.close() }
            else { try? data.write(to: url) }
        }
        #endif
    }
    static func centers(_ c: @autoclosure () -> [Character: CGPoint]) {
        #if DEBUG
        let s = c().sorted { $0.key < $1.key }.map { "\($0.key)=\(Int($0.value.x)),\(Int($0.value.y))" }.joined(separator: " ")
        if s != lastCenters { lastCenters = s; write("centers " + s) }
        #endif
    }
    /// Removes a log left by an earlier debug build.
    static func purgeIfRelease() {
        #if !DEBUG
        if let url = logURL { try? FileManager.default.removeItem(at: url) }
        #endif
    }
    private static var logURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.bluedevils.clipstack")?
            .appendingPathComponent("Library/Caches/keyboard-test.log")
    }
}
