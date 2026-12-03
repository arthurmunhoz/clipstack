import UIKit

/// A regular ABC keyboard, so ClipStack works as a keyboard even without Full Access
/// (App Store guideline 4.4.1). Plain UIKit with one touch handler for the whole view,
/// so typing is as immediate as the system keyboard. Hold a vowel, c or n and slide to an accent.
final class TypingKeyboardView: UIView {
    struct Actions {
        var insert: (String) -> Void = { _ in }
        var deleteBackward: () -> Void = {}
        var contextBefore: () -> String? = { nil }
        var showClips: () -> Void = {}
        /// Globe key touches go to the system (tap: next keyboard, hold: keyboard list).
        var globe: (UIView, UIEvent?) -> Void = { _, _ in }
    }

    enum Layer { case letters, numbers, symbols }
    enum Shift { case off, once, lock }
    enum Kind: Equatable {
        case char(String), shift, delete, layerSwitch, symbolSwitch, globe, emoji, clips, space, ret
    }

    final class Key {
        let kind: Kind
        let cap = KeyCap()
        var frame: CGRect = .zero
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
    private(set) var shift: Shift = .off

    private var keys: [Key] = []
    private let topBar = UIStackView()
    private let haptic = UIImpactFeedbackGenerator(style: .light)
    private let topBarHeight: CGFloat = 46

    // Touch state
    private var active: [UITouch: Key] = [:]
    private var deleteTimer: Timer?
    private var accentTimer: Timer?
    private var accentPopup: AccentPopup?
    private var accentTouch: UITouch?
    private var lastShiftTap = Date.distantPast

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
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
        let rows: [[String]]
        switch keyLayer {
        case .letters: rows = Self.letterRows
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

    override func layoutSubviews() {
        super.layoutSubviews()
        // iPhone system keyboard proportions: 3pt sides, 6pt between keys, 11pt between rows.
        let pad: CGFloat = 3, gap: CGFloat = 6, rowGap: CGFloat = 11
        let w = bounds.width
        // Inset from the sides and top so the pills follow the keyboard's rounded corners.
        // 8pt above the chips, the same as between the chips and the keys (top = topBarHeight + 4).
        topBar.frame = CGRect(x: 16, y: 8, width: w - 32, height: topBarHeight - 12)
        let top = topBarHeight + 4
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
    func setRecent(_ items: [(title: String, thumb: UIImage?, text: () -> String?)]) {
        topBar.arrangedSubviews.forEach { $0.removeFromSuperview() }
        var clipsConfig = Self.barConfig(symbol: "list.clipboard.fill", title: nil, tint: true)
        clipsConfig.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
        clipsConfig.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4)
        let clips = UIButton(configuration: clipsConfig)
        clips.addAction(UIAction { [weak self] _ in self?.actions.showClips() }, for: .touchUpInside)
        clips.widthAnchor.constraint(equalToConstant: 44).isActive = true
        topBar.addArrangedSubview(clips)
        if items.isEmpty {
            let hint = UILabel()
            hint.text = hasFullAccess ? "Copy something to see it here" : "Allow Full Access to see your ClipStack history"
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
                self.updateAutoShift()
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

    private func key(at p: CGPoint) -> Key? {
        guard emojiPanel == nil, p.y >= topBarHeight - 2 else { return nil }
        // Nearest key, so the gaps between keys still count.
        return keys.min { dist($0.frame, p) < dist($1.frame, p) }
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
        for t in touches {
            guard let key = key(at: t.location(in: self)) else { continue }
            // Fast typing: a new touch commits the previous character right away.
            for (other, k) in active where other !== t {
                if case .char = k.kind, accentTouch == nil { commit(k); release(other) }
            }
            active[t] = key
            key.cap.isPressed = true
            feedback()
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
            guard let current = active[t], case .char = current.kind,
                  let now = key(at: t.location(in: self)), now !== current, case .char = now.kind else { continue }
            // Sliding to a neighboring key types that one instead.
            accentTimer?.invalidate()
            current.cap.isPressed = false
            now.cap.isPressed = true
            active[t] = now
            if case .char(let s) = now.kind, keyLayer == .letters, Self.accents[s] != nil {
                accentTimer = Timer.scheduledTimer(withTimeInterval: 0.38, repeats: false) { [weak self] _ in
                    self?.openAccents(for: now, touch: t)
                }
            }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            if t === accentTouch, let popup = accentPopup {
                if let choice = popup.selected { type(display(choice)) }
                closeAccents()
                release(t)
                continue
            }
            if let key = active[t] {
                if key.kind == .globe { actions.globe(self, event) }
                commit(key)
            }
            release(t)
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            if t === accentTouch { closeAccents() }
            release(t)
        }
    }

    private func release(_ t: UITouch) {
        if let key = active[t] {
            key.cap.isPressed = false
            if key.kind == .delete { deleteTimer?.invalidate(); deleteTimer = nil }
        }
        accentTimer?.invalidate()
        active[t] = nil
    }

    /// Runs a key on touch-up (characters, space, return, modifiers).
    private func commit(_ key: Key) {
        switch key.kind {
        case .char(let s): type(display(s))
        case .space: typeSpace()
        case .ret: actions.insert("\n"); updateAutoShift()
        case .shift: tapShift()
        case .layerSwitch: setLayer(keyLayer == .letters ? .numbers : .letters); updateAutoShift()
        case .symbolSwitch: setLayer(keyLayer == .numbers ? .symbols : .numbers)
        case .clips: actions.showClips()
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
        actions.insert(s)
        if shift == .once { shift = .off; refreshCaps() }
        if keyLayer != .letters, s == "'" { setLayer(.letters) }
        updateAutoShift()
    }

    /// Space; a double space after a word becomes ". " like the system keyboard.
    private func typeSpace() {
        let before = actions.contextBefore() ?? ""
        if before.hasSuffix(" "), let prev = before.dropLast().last, prev.isLetter || prev.isNumber {
            actions.deleteBackward()
            actions.insert(". ")
        } else {
            actions.insert(" ")
        }
        if keyLayer != .letters { setLayer(.letters) }
        updateAutoShift()
    }

    private func deleteOnce() {
        actions.deleteBackward()
        updateAutoShift()
    }

    private func tapShift() {
        let now = Date()
        shift = now.timeIntervalSince(lastShiftTap) < 0.3 ? .lock : (shift == .off ? .once : .off)
        lastShiftTap = now
        refreshCaps()
    }

    /// Capitalizes the first letter of a sentence.
    func updateAutoShift() {
        guard shift != .lock, keyLayer == .letters else { return }
        let before = actions.contextBefore() ?? ""
        let trimmed = before.trimmingCharacters(in: .whitespaces)
        let start = before.isEmpty || before.hasSuffix("\n")
            || (before.hasSuffix(" ") && [".", "!", "?"].contains(trimmed.last.map(String.init) ?? ""))
        let new: Shift = start ? .once : .off
        if new != shift { shift = new; refreshCaps() }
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
        addSubview(panel)
        emojiPanel = panel
        keys.forEach { $0.cap.isHidden = true }
        topBar.isHidden = true
    }

    private func hideEmoji() {
        keys.forEach { $0.cap.isHidden = false }
        topBar.isHidden = false
        emojiPanel?.removeFromSuperview()
        emojiPanel = nil
        updateAutoShift()
    }

    func reset() {
        hideEmoji()
        keyLayer = .letters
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
