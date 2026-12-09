import Foundation

/// Word → emoji lookup for the suggestion bar ("pizza" → 🍕), like the system keyboard.
/// Tables come from Unicode CLDR annotations (see Words/LICENSE.txt and scripts/emoji/).
final class EmojiWords {
    static let shared = EmojiWords()

    private var tables: [Bool: [String: String]] = [:]
    private let lock = NSLock()

    /// The best emoji for `word` in the given language, or nil. Also tries a plural "-s".
    func emoji(for word: String, english: Bool) -> String? {
        guard word.count >= 2 else { return nil }
        let table = self.table(english: english)
        let key = Lexicon.fold(word.lowercased())
        if let e = table[key] { return e }
        if key.count > 3, key.hasSuffix("s"), let e = table[String(key.dropLast())] { return e }
        return nil
    }

    private func table(english: Bool) -> [String: String] {
        lock.lock(); defer { lock.unlock() }
        if let t = tables[english] { return t }
        var t: [String: String] = [:]
        if let url = Bundle.main.url(forResource: english ? "emoji_en" : "emoji_pt", withExtension: "txt"),
           let text = try? String(contentsOf: url, encoding: .utf8) {
            for line in text.split(separator: "\n") {
                let parts = line.split(separator: "\t", maxSplits: 1)
                guard parts.count == 2, let first = parts[1].split(separator: " ").first else { continue }
                t[String(parts[0])] = String(first)
            }
        }
        tables[english] = t
        return t
    }
}
