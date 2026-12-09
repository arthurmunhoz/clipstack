import UIKit

/// Word suggestions and autocorrect. The bundled word list (`Lexicon`) does the work; Apple's
/// spell checker vouches for real words missing from the list and adds rare candidates.
/// The user's own text replacements come first.
final class WordSuggester {
    private let checker = UITextChecker()
    private let primary: String
    private let secondary: String?
    /// Text replacements from Settings → General → Keyboard (shortcut → phrase).
    var replacements: [String: String] = [:]
    /// The bundled dictionary, once loaded. Until then the spell checker alone is used.
    var lexicon: Lexicon?
    /// Whether the system spell checker actually works here (it can be missing in extensions).
    private lazy var checkerWorks: Bool = {
        let junk = "xqzvbtkw"
        return checker.rangeOfMisspelledWord(in: junk, range: NSRange(location: 0, length: 8), startingAt: 0,
                                             wrap: false, language: primary).location != NSNotFound
    }()

    init() {
        let langs = UITextChecker.availableLanguages
        let pt = ["pt_BR", "pt", "pt_PT"].first { langs.contains($0) }
        let en = ["en_US", "en", "en_GB"].first { langs.contains($0) }
        primary = pt ?? en ?? "en_US"
        secondary = pt == nil ? nil : en
    }

    private var languages: [String] { [primary] + (secondary.map { [$0] } ?? []) }

    func isKnown(_ word: String) -> Bool {
        if lexicon?.isKnown(word) == true { return true }
        if UITextChecker.hasLearnedWord(word) || UITextChecker.hasLearnedWord(word.lowercased()) { return true }
        guard checkerWorks else { return false }
        let ns = word as NSString
        return languages.contains { lang in
            checker.rangeOfMisspelledWord(in: word, range: NSRange(location: 0, length: ns.length),
                                          startingAt: 0, wrap: false, language: lang).location == NSNotFound
        }
    }

    /// What autocorrect would change `word` into, or nil to leave it alone.
    /// Only for accent fixes and small typos, so it rarely surprises.
    func correction(for word: String, previous: String? = nil, spatial: [[Character: Double]]? = nil) -> String? {
        guard word.count >= 2 || (lexicon != nil && word.count == 1), word.rangeOfCharacter(from: .decimalDigits) == nil else { return nil }
        if let r = replacements[word.lowercased()] { return r }
        if let lex = lexicon {
            // Known words only get accent fixes (nao → não) or English-vs-Portuguese slips.
            if lex.isKnown(word) { return lex.corrections(for: word, previous: previous, spatial: spatial).first.map { matchCase($0, word) } }
            if isKnown(word) { return nil }
            // A single-word fix first; two words typed together only when nothing else fits.
            if let fix = lex.corrections(for: word, previous: previous, extra: checkerGuesses(word), spatial: spatial).first { return matchCase(fix, word) }
            return split(word)
        }
        guard !isKnown(word) else { return nil }
        if let split = split(word) { return split }
        let range = NSRange(location: 0, length: (word as NSString).length)
        for lang in languages {
            for g in checker.guesses(forWordRange: range, in: word, language: lang) ?? [] where !g.contains(" ") && !Self.isProperNoun(g, for: word) {
                if Self.fold(g) == Self.fold(word) { return matchCase(g, word) }          // voce → você
                let d = Self.distance(g.lowercased(), word.lowercased())
                if word.count >= 4, d <= (word.count >= 7 ? 2 : 1) { return matchCase(g, word) }
            }
        }
        return nil
    }

    /// Up to `limit` suggestions for the word being typed (corrections first, then completions).
    func suggestions(for word: String, previous: String? = nil, spatial: [[Character: Double]]? = nil, limit: Int = 3) -> [String] {
        guard !word.isEmpty else { return [] }
        var out: [String] = []
        func add(_ s: String) {
            let s = matchCase(s, word)
            if s != word, !out.contains(s) { out.append(s) }
        }
        if let r = replacements[word.lowercased()] { add(r) }
        if let lex = lexicon {
            if !isKnown(word) || lex.isKnown(word) {
                let extra = isKnown(word) ? [] : checkerGuesses(word)
                let fixes = lex.corrections(for: word, previous: previous, extra: extra, spatial: spatial, limit: 2)
                for c in fixes { add(c) }
                if fixes.isEmpty, !isKnown(word), let split = split(word) { add(split) }
            }
            for c in lex.completions(for: word, limit: 4) { add(c) }
            return Array(out.prefix(limit))
        }
        let range = NSRange(location: 0, length: (word as NSString).length)
        if !isKnown(word) {
            if let split = split(word) { add(split) }
            for lang in languages {
                for g in (checker.guesses(forWordRange: range, in: word, language: lang) ?? []).filter({ !$0.contains(" ") && !Self.isProperNoun($0, for: word) }).prefix(2) { add(g) }
            }
        }
        for lang in languages {
            for c in (checker.completions(forPartialWordRange: range, in: word, language: lang) ?? []).prefix(4) { add(c) }
        }
        return Array(out.prefix(limit))
    }

    /// The system spell checker's guesses (lowercase real words only), if it works here.
    private func checkerGuesses(_ word: String) -> [String] {
        guard checkerWorks else { return [] }
        let range = NSRange(location: 0, length: (word as NSString).length)
        return languages.flatMap { checker.guesses(forWordRange: range, in: word, language: $0) ?? [] }
            .filter { !$0.contains(" ") && !Self.isProperNoun($0, for: word) }
    }

    /// Two words typed together: a bottom-row letter hit instead of the space bar
    /// ("simbhein" → "sim hein") or the space missed entirely ("agorasim" → "agora sim").
    func split(_ word: String) -> String? {
        let chars = Array(word)
        guard chars.count >= 4 else { return nil }
        // Both halves must be words from the list (the system checker accepts fragments like
        // "ente" or "cia", which split real typos into nonsense).
        func ok(_ part: ArraySlice<Character>, oneLetter: Bool) -> Bool {
            let s = String(part)
            guard s.count >= 2 || (oneLetter && Self.oneLetterWords.contains(s.lowercased())) else { return false }
            return lexicon?.isCommon(s) ?? isKnown(s)
        }
        // A letter next to the space bar typed instead of it.
        for i in 1..<(chars.count - 1) where Self.besideSpace.contains(chars[i].lowercased()) {
            if ok(chars[..<i], oneLetter: true), ok(chars[(i + 1)...], oneLetter: true) { return String(chars[..<i]) + " " + String(chars[(i + 1)...]) }
        }
        // The space left out (only between two real, common words of 2+ letters).
        for i in 2..<(chars.count - 1) {
            if ok(chars[..<i], oneLetter: false), ok(chars[i...], oneLetter: false) { return String(chars[..<i]) + " " + String(chars[i...]) }
        }
        return nil
    }

    private static let besideSpace: Set<String> = ["c", "v", "b", "n", "m"]
    private static let oneLetterWords: Set<String> = ["a", "e", "o", "i"]

    /// Remembers a word the user kept, so it isn't corrected again.
    func learn(_ word: String) {
        if !isKnown(word) { UITextChecker.learnWord(word) }
    }

    /// "Ta", "NATO"… capitalized guesses for a word typed in lowercase are names or symbols.
    private static func isProperNoun(_ guess: String, for word: String) -> Bool {
        guess.dropFirst() != guess.dropFirst().lowercased() || (guess.first?.isUppercase == true && word.first?.isUppercase != true)
    }

    private func matchCase(_ s: String, _ like: String) -> String {
        guard let first = like.first else { return s }
        if like.count > 1, like == like.uppercased(), like != like.lowercased() { return s.uppercased() }
        return first.isUppercase ? s.prefix(1).uppercased() + s.dropFirst() : s
    }

    private static func fold(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
    }

    private static func distance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var prev = Array(0...b.count)
        for i in 1...a.count {
            var cur = [i] + Array(repeating: 0, count: b.count)
            for j in 1...b.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            prev = cur
        }
        return prev[b.count]
    }
}
