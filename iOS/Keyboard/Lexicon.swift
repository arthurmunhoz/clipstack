import Foundation

/// The word data shared by the Portuguese-first and English-first views (built once).
final class LexiconData: @unchecked Sendable {
    /// Lowercase spelling → frequency weight in each language (0 when not in that list).
    let raw: [String: (pt: Float, en: Float)]
    /// Spelling without accents → its spellings.
    let spellings: [String: [String]]
    /// Unaccented spellings, sorted, with the summed weight in each language view.
    let sortedWords: [String]
    let sortedPT: [Float], sortedEN: [Float]
    let firstPT: [Character: Double], firstEN: [Character: Double]
    /// Unaccented spellings grouped by length, as bytes (for the wrong-keys scan).
    let byLength: [Int: [(letters: [UInt8], word: String)]]
    /// Word pairs (hash of "a b", sorted) with P(b | a), per language.
    let pairsPT: (keys: [UInt64], probs: [Float])
    let pairsEN: (keys: [UInt64], probs: [Float])

    /// `pt`, `en`: words in frequency order, most common first. `*Pairs`: binary pair tables
    /// (built by scripts/wordpairs/build_pairs.py from word-pair counts).
    init(pt: [Substring], en: [Substring], ptPairs: Data?, enPairs: Data?) {
        var raw: [String: (pt: Float, en: Float)] = [:]
        for (r, w) in pt.enumerated() where raw[String(w)] == nil { raw[String(w)] = (Float(1.0 / Double(r + 20)), 0) }
        for (r, w) in en.enumerated() where !w.isEmpty {
            let k = String(w)
            if let e = raw[k] { if e.en == 0 { raw[k] = (e.pt, Float(1.0 / Double(r + 20))) } }
            else { raw[k] = (0, Float(1.0 / Double(r + 20))) }
        }
        raw[""] = nil
        self.raw = raw
        var spellings: [String: [String]] = [:]
        var sumPT: [String: Float] = [:], sumEN: [String: Float] = [:]
        for (w, v) in raw {
            let f = Lexicon.fold(w)
            spellings[f, default: []].append(w)
            sumPT[f, default: 0] += Lexicon.viewWeight(v, english: false)
            sumEN[f, default: 0] += Lexicon.viewWeight(v, english: true)
        }
        self.spellings = spellings
        sortedWords = spellings.keys.sorted()
        sortedPT = sortedWords.map { sumPT[$0] ?? 0 }
        sortedEN = sortedWords.map { sumEN[$0] ?? 0 }
        var fp: [Character: Double] = [:], fe: [Character: Double] = [:]
        for (i, w) in sortedWords.enumerated() {
            if let c = w.first { fp[c, default: 0] += Double(sortedPT[i]); fe[c, default: 0] += Double(sortedEN[i]) }
        }
        firstPT = fp
        firstEN = fe
        var lengths: [Int: [(letters: [UInt8], word: String)]] = [:]
        for w in sortedWords where w.utf8.allSatisfy({ $0 >= 97 && $0 <= 122 }) {
            lengths[w.utf8.count, default: []].append((Array(w.utf8), w))
        }
        byLength = lengths
        pairsPT = Self.pairs(ptPairs)
        pairsEN = Self.pairs(enPairs)
    }

    /// The binary pair table: UInt32 count, sorted UInt64 keys, Float32 probabilities (little-endian).
    private static func pairs(_ data: Data?) -> (keys: [UInt64], probs: [Float]) {
        guard let data, data.count >= 4 else { return ([], []) }
        return data.withUnsafeBytes { buf -> (keys: [UInt64], probs: [Float]) in
            let n = Int(UInt32(littleEndian: buf.loadUnaligned(as: UInt32.self)))
            guard data.count >= 4 + n * 12 else { return ([], []) }
            let keys = (0..<n).map { UInt64(littleEndian: buf.loadUnaligned(fromByteOffset: 4 + $0 * 8, as: UInt64.self)) }
            let probs = (0..<n).map { Float(bitPattern: UInt32(littleEndian: buf.loadUnaligned(fromByteOffset: 4 + n * 8 + $0 * 4, as: UInt32.self))) }
            return (keys, probs)
        }
    }
}

/// The bundled word lists (FrequencyWords, CC BY-SA 4.0) as a dictionary for autocorrect,
/// suggestions and next-letter odds, favoring one language (the other's words count less).
/// Immutable once built, so any thread may read it.
///
/// Autocorrect works like mobile keyboards do (noisy channel): candidates one or two edits away
/// are ranked by how common the word is times how likely the typo is — a neighboring key hit,
/// two letters swapped, a letter doubled or missed — and accents are restored from the most
/// common spelling.
final class Lexicon: @unchecked Sendable {
    let data: LexiconData
    let english: Bool
    private let pairKeys: [UInt64]
    private let pairProbs: [Float]
    private let firstLetter: [Character: Double]

    init(data: LexiconData, english: Bool) {
        self.data = data
        self.english = english
        (pairKeys, pairProbs) = english ? data.pairsEN : data.pairsPT
        firstLetter = english ? data.firstEN : data.firstPT
    }

    /// A word's weight in a view: its own language's rank, or the other's at 0.4.
    static func viewWeight(_ v: (pt: Float, en: Float), english: Bool) -> Float {
        english ? (v.en > 0 ? v.en : 0.4 * v.pt) : (v.pt > 0 ? v.pt : 0.4 * v.en)
    }

    /// Lowercase spelling → frequency weight in this view.
    private func weight(_ w: String) -> Double? { data.raw[w].map { Double(Self.viewWeight($0, english: english)) } }
    /// In this view's own language list.
    private func isPrimary(_ w: String) -> Bool { guard let v = data.raw[w] else { return false }; return english ? v.en > 0 : v.pt > 0 }
    /// The most common spelling of an unaccented word, and its weight.
    private func best(_ f: String) -> (word: String, weight: Double)? {
        var out: (word: String, weight: Double)?
        for w in data.spellings[f] ?? [] {
            let x = weight(w) ?? 0
            if x > out?.weight ?? 0 { out = (w, x) }
        }
        return out
    }
    private var sortedCount: Int { data.sortedWords.count }
    private func sortedWeight(_ i: Int) -> Double { Double(english ? data.sortedEN[i] : data.sortedPT[i]) }

    // MARK: Context

    /// How much likelier `word` is right after `previous` than on its own, as a log factor
    /// (0 when the pair was never seen). Feeds autocorrect, suggestions and swipe.
    func contextBonus(previous: String?, _ word: String) -> Double {
        guard let previous, !previous.isEmpty, !pairKeys.isEmpty else { return 0 }
        let key = Self.pairKey(Substring(previous.lowercased()), Substring(word.lowercased()))
        var lo = 0, hi = pairKeys.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if pairKeys[mid] < key { lo = mid + 1 } else { hi = mid }
        }
        guard lo < pairKeys.count, pairKeys[lo] == key else { return 0 }
        let alone = (weight(word.lowercased()) ?? 1.0 / 60000) / 8   // ≈ share of all words
        return min(6, log(1 + 1.5 * Double(pairProbs[lo]) / alone))
    }

    /// FNV-1a over "a b".
    static func pairKey(_ a: Substring, _ b: Substring) -> UInt64 {
        var h: UInt64 = 0xcbf29ce484222325
        for byte in a.utf8 { h = (h ^ UInt64(byte)) &* 0x100000001b3 }
        h = (h ^ 32) &* 0x100000001b3
        for byte in b.utf8 { h = (h ^ UInt64(byte)) &* 0x100000001b3 }
        return h
    }

    func isKnown(_ word: String) -> Bool { data.raw[word.lowercased()] != nil }

    /// Among the more common words (for splitting run-together words safely).
    func isCommon(_ word: String) -> Bool { (weight(word.lowercased()) ?? 0) >= 1.0 / 8000 }

    // MARK: Autocorrect

    /// Better spellings for `word`, most likely first (lowercase; the caller restores case).
    /// Empty when the word looks intended.
    /// `extra`: other real words to consider (e.g. the system spell checker's guesses), treated
    /// as rare unless the list knows them.
    /// `spatial`: for each typed letter, how likely each key was the one meant, from where the
    /// finger actually landed (makes the wrong-key odds exact instead of "any neighbor").
    func corrections(for word: String, previous: String? = nil, extra: [String] = [],
                     spatial: [[Character: Double]]? = nil, limit: Int = 3) -> [String] {
        let lower = word.lowercased()
        let f = Self.fold(lower)
        guard f.count >= 2 || Self.validBothWays.contains(lower), f.allSatisfy({ Self.letters.contains($0) }) else { return [] }
        var extras: [String: (word: String, weight: Double)] = [:]
        for e in extra where !e.contains(" ") {
            let l = e.lowercased()
            extras[Self.fold(l)] = (l, weight(l) ?? 1.0 / 60000)
        }

        if let known = weight(lower) {
            // A real word, but the accented spelling is far more common: nao → não, ta → tá.
            // Not for words that are right both ways (esta/está, e/é, pais/país…).
            if !Self.validBothWays.contains(lower), let b = best(f), b.word != lower, b.weight > known * 6 { return [b.word] }
            // Right both ways: let the previous word decide ("você esta" → "você está").
            if Self.validBothWays.contains(lower), let b = best(f), b.word != lower,
               contextBonus(previous: previous, b.word) - contextBonus(previous: previous, lower) >= 1.5 {
                return [b.word]
            }
            // A real word that doesn't fit after the previous one, when a key slip away is a word
            // that does ("muito vem" → "muito bem"): only with strong evidence from real sentences.
            if previous != nil, contextBonus(previous: previous, lower) == 0 {
                let mine = log(known)
                let fit = rank(edits(of: f, slipsOnly: true, taps: spatial?.map { $0 }), twoEdits: false, extras: [:], previous: previous)
                    .filter { contextBonus(previous: previous, $0.word) >= 2 && $0.score > mine + 2.5 }
                if let first = fit.first { return [first.word] }
            }
            // An English-only word where a much more common Portuguese word is a key slip away.
            if !isPrimary(lower) {
                let slips = rank(edits(of: f, slipsOnly: true, taps: spatial?.map { $0 }), twoEdits: f.count >= 4, extras: [:])
                    .filter { isPrimary($0.word) && $0.score > log(known) + log(3) }
                return Array(slips.prefix(1).map(\.word))
            }
            return []
        }
        // Unknown: accents only, then one or two edits away.
        var out: [(word: String, score: Double)] = []
        if let b = best(f) { out.append((b.word, log(b.weight) + 2 + contextBonus(previous: previous, b.word))) }
        if let e = extras[f] { out.append((e.word, log(e.weight) + 2 + contextBonus(previous: previous, e.word))) }
        out += wrongKeys(f, taps: spatial, previous: previous)
        out += rank(edits(of: f, slipsOnly: false, taps: spatial?.map { $0 }), twoEdits: f.count >= 4, extras: extras, previous: previous)
        var seen = Set<String>()
        return out.sorted { $0.score > $1.score }.map(\.word).filter { seen.insert($0).inserted }.prefix(limit).map { $0 }
    }

    /// Common words starting with `prefix`, most common first.
    func completions(for prefix: String, limit: Int = 3) -> [String] {
        let p = Self.fold(prefix.lowercased())
        guard !p.isEmpty else { return [] }
        var found: [(String, Double)] = []
        var i = lowerBound(p), scanned = 0
        while i < sortedCount, data.sortedWords[i].hasPrefix(p), scanned < 6000 {
            if data.sortedWords[i].count > p.count, let b = best(data.sortedWords[i]) { found.append((b.word, b.weight)) }
            i += 1
            scanned += 1
        }
        return found.sorted { $0.1 > $1.1 }.prefix(limit).map(\.0)
    }

    /// How likely each letter is to come next after `prefix` (unaccented, lowercase).
    func nextLetterOdds(after prefix: String) -> [Character: Double] {
        var counts: [Character: Double] = [:]
        if prefix.isEmpty {
            counts = firstLetter
        } else {
            var i = lowerBound(prefix)
            let n = prefix.count
            while i < sortedCount, data.sortedWords[i].hasPrefix(prefix) {
                let w = data.sortedWords[i]
                if w.count > n { counts[w[w.index(w.startIndex, offsetBy: n)], default: 0] += sortedWeight(i) }
                i += 1
            }
        }
        let total = counts.values.reduce(0, +)
        guard total > 0 else { return [:] }
        return counts.mapValues { $0 / total }
    }

    // MARK: Edits

    /// Words of the same length where every difference is a plausible wrong key — catches
    /// several slips in one word ("qcontwciso" → "acontecido"), which edit search can't.
    private func wrongKeys(_ f: String, taps: [[Character: Double]]?, previous: String?) -> [(word: String, score: Double)] {
        let typed = Array(f.utf8)
        guard typed.count >= 5, let pool = data.byLength[typed.count] else { return [] }
        let chars = Array(f)
        let useTaps = taps?.count == typed.count
        var out: [(word: String, score: Double)] = []
        for cand in pool {
            var p = 1.0
            var diffs = 0
            for i in 0..<typed.count where cand.letters[i] != typed[i] {
                diffs += 1
                let r = Character(UnicodeScalar(cand.letters[i]))
                if useTaps, let odds = taps?[i] {
                    p *= min(0.6, max(0.002, 0.5 * (odds[r] ?? 0) / max(odds[chars[i]] ?? 0, 1e-4)))
                } else {
                    p *= (Self.neighbors[chars[i]]?.contains(r) == true ? 0.35 : 0.005) * (i == 0 ? 0.4 : 1)
                }
                if p < 5e-4 || diffs > 3 { break }
            }
            guard diffs == 3, p >= 5e-4, let b = best(cand.word) else { continue }
            out.append((b.word, log(b.weight) + log(p) + contextBonus(previous: previous, b.word)))
        }
        return out
    }

    /// Per-letter key odds from the touches; nil for a letter that wasn't tapped.
    typealias Taps = [[Character: Double]?]

    private func rank(_ first: [(String, Double, Taps?)], twoEdits: Bool,
                      extras: [String: (word: String, weight: Double)], previous: String? = nil) -> [(word: String, score: Double)] {
        var scores: [String: Double] = [:]
        func consider(_ f: String, _ p: Double) {
            guard let b = best(f) ?? extras[f] else { return }
            let s = log(b.weight) + log(p) + contextBonus(previous: previous, b.word)
            if s > scores[b.word] ?? -.infinity { scores[b.word] = s }
        }
        for (s, p, _) in first { consider(s, p) }
        if twoEdits {
            for (s, p, taps) in first where p >= 0.05 {
                for (s2, p2, _) in edits(of: s, slipsOnly: true, taps: taps) { consider(s2, p * p2) }
            }
        }
        return scores.map { (word: $0.key, score: $0.value) }.sorted { $0.score > $1.score }
    }

    /// Strings one edit from `s`, each with how likely that typo is (and the touches realigned
    /// to it). `slipsOnly` keeps the common finger slips (neighbor key, swapped letters,
    /// doubled/missed double letter).
    private func edits(of s: String, slipsOnly: Bool, taps: Taps?) -> [(String, Double, Taps?)] {
        let c = Array(s)
        let taps = taps?.count == c.count ? taps : nil
        var out: [(String, Double, Taps?)] = []
        for i in 0..<c.count {
            // Extra letter typed (a doubled letter or a brushed neighbor is likelier).
            var d = c; d.remove(at: i)
            let doubled = (i > 0 && c[i - 1] == c[i]) || (i + 1 < c.count && c[i + 1] == c[i])
            let brushed = (i > 0 && Self.neighbors[c[i - 1]]?.contains(c[i]) == true)
                || (i + 1 < c.count && Self.neighbors[c[i + 1]]?.contains(c[i]) == true)
            if !slipsOnly || doubled || brushed {
                var t2 = taps; t2?.remove(at: i)
                out.append((String(d), doubled || brushed ? 0.15 : 0.06, t2))
            }
            // Two letters swapped (fast typing with two thumbs).
            if i + 1 < c.count, c[i] != c[i + 1] {
                var t = c; t.swapAt(i, i + 1)
                var t2 = taps; t2?.swapAt(i, i + 1)
                out.append((String(t), 0.25, t2))
            }
            // Wrong key. With the touch known, exactly how likely the other key was;
            // otherwise a neighbor is far likelier than anything else.
            for r in Self.letters where r != c[i] {
                var p: Double
                if let odds = taps?[i] {
                    p = min(0.6, max(0.002, 0.5 * (odds[r] ?? 0) / max(odds[c[i]] ?? 0, 1e-4)))
                    if slipsOnly && p < 0.05 { continue }
                } else {
                    let near = Self.neighbors[c[i]]?.contains(r) == true
                    if slipsOnly && !near { continue }
                    // The first letter is usually typed with more care.
                    p = (near ? 0.35 : 0.01) * (i == 0 ? 0.4 : 1)
                }
                var t = c; t[i] = r
                out.append((String(t), p, taps))
            }
        }
        // Missed letter (a missed double letter is the likeliest).
        for i in 0...c.count {
            for r in Self.letters {
                let doubles = (i > 0 && c[i - 1] == r) || (i < c.count && c[i] == r)
                if slipsOnly && !doubles { continue }
                var t = c; t.insert(r, at: i)
                var t2 = taps; t2?.insert(nil, at: i)
                out.append((String(t), doubles ? 0.15 : 0.04, t2))
            }
        }
        return out
    }

    private func lowerBound(_ p: String) -> Int {
        var lo = 0, hi = sortedCount
        while lo < hi {
            let mid = (lo + hi) / 2
            if data.sortedWords[mid] < p { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    static func fold(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
    }

    private static let letters = Array("abcdefghijklmnopqrstuvwxyz")

    /// Portuguese words that are correct with and without an accent (different meanings).
    private static let validBothWays: Set<String> = [
        "esta", "e", "a", "as", "pais", "por", "pelo", "pela", "para", "de", "se", "da", "do", "das",
        "nos", "vos", "so", "sabia", "pratica", "critica", "fabrica", "duvida", "valida", "publico",
        "secretaria", "analise", "musica", "medico", "numero", "pode", "tem", "vem", "ingles",
        "sera", "esse", "este", "fora", "dera", "ate", "magoa", "camara", "transito",
    ]

    /// Keys touching each key on a QWERTY layout (same row, and the rows above and below).
    private static let neighbors: [Character: Set<Character>] = {
        let rows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"].map(Array.init)
        let offset: [Double] = [0, 0.5, 1.5]
        var pos: [Character: (Double, Int)] = [:]
        for (r, row) in rows.enumerated() { for (i, ch) in row.enumerated() { pos[ch] = (Double(i) + offset[r], r) } }
        var out: [Character: Set<Character>] = [:]
        for (a, pa) in pos {
            out[a] = Set(pos.filter { b, pb in b != a && abs(pb.1 - pa.1) <= 1 && abs(pb.0 - pa.0) <= (pb.1 == pa.1 ? 1 : 0.75) }.map(\.key))
        }
        return out
    }()
}
