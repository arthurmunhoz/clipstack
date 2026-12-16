import Foundation

/// Word → emoji lookup for the suggestion bar ("pizza" → 🍕), like the system keyboard.
/// Tables come from Unicode CLDR annotations (see Words/LICENSE.txt and scripts/emoji/).
final class EmojiWords {
    static let shared = EmojiWords()

    private var tables: [Bool: [String: [String]]] = [:]
    private let lock = NSLock()

    /// The best emoji for `word` in the given language, or nil. Also tries a plural "-s".
    func emoji(for word: String, english: Bool) -> String? {
        guard word.count >= 2 else { return nil }
        let table = self.table(english: english)
        let key = Lexicon.fold(word.lowercased())
        if let e = table[key]?.first { return e }
        if key.count > 3, key.hasSuffix("s"), let e = table[String(key.dropLast())]?.first { return e }
        return nil
    }

    /// Emoji whose words start with `query` ("cora" → ❤️ 😍 …), for the emoji search.
    /// Searches both languages, the current one first; exact words come before longer ones.
    func search(_ query: String, english: Bool, limit: Int = 60) -> [String] {
        let q = Lexicon.fold(query.lowercased().trimmingCharacters(in: .whitespaces))
        guard !q.isEmpty else { return [] }
        var out: [String] = []
        var seen = Set<String>()
        for lang in [english, !english] {
            let table = self.table(english: lang)
            let keys = table.keys.filter { $0.hasPrefix(q) }.sorted { ($0.count, $0) < ($1.count, $1) }
            for k in keys {
                for e in table[k] ?? [] where seen.insert(e).inserted {
                    out.append(e)
                    if out.count >= limit { return out }
                }
            }
        }
        return out
    }

    private func table(english: Bool) -> [String: [String]] {
        lock.lock(); defer { lock.unlock() }
        if let t = tables[english] { return t }
        var t: [String: [String]] = [:]
        if let url = Bundle.main.url(forResource: english ? "emoji_en" : "emoji_pt", withExtension: "txt"),
           let text = try? String(contentsOf: url, encoding: .utf8) {
            for line in text.split(separator: "\n") {
                let parts = line.split(separator: "\t", maxSplits: 1)
                let emoji = parts.count == 2 ? parts[1].split(separator: " ").map(String.init) : []
                guard !emoji.isEmpty else { continue }
                t[String(parts[0])] = emoji
            }
        }
        tables[english] = t
        return t
    }
}
