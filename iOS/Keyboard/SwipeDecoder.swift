import UIKit

/// Turns a finger trace over the letter keys into words (swipe typing).
/// Compares the trace with the ideal path through each candidate word's keys, and weighs
/// how common the word is. Word lists: FrequencyWords (CC BY-SA 4.0), Portuguese first.
final class SwipeDecoder {
    struct Entry {
        let word: String
        let letters: [Character]   // folded (no accents), consecutive repeats removed
        let slots: [UInt8]         // `letters` as key slots (a–z = 0–25, anything else 26)
        let costPT: Double         // rarer words cost more; the other language's words more still
        let costEN: Double
    }

    /// Candidates by the slot of their first letter (Character-keyed lookups are slow in the hot loop).
    private var byFirst: [[Entry]] = []
    private static let otherSlot = 26

    /// a–z (either case) → 0–25; any other letter → 26, which no key has.
    @inline(__always) static func slot(_ ch: Character) -> Int {
        guard let a = ch.asciiValue else { return otherSlot }
        if a >= 97 && a <= 122 { return Int(a - 97) }
        if a >= 65 && a <= 90 { return Int(a - 65) }
        return otherSlot
    }
    /// The same word lists as dictionaries (autocorrect, suggestions, next-letter odds), one
    /// favoring Portuguese and one favoring English.
    private(set) var lexicon: Lexicon?
    private(set) var lexiconEN: Lexicon?
    func lexicon(english: Bool) -> Lexicon? { english ? lexiconEN : lexicon }
    /// Frequency rank of each word in each language (to tell which language is being typed).
    private var ptRank: [String: Int] = [:]
    private var enRank: [String: Int] = [:]
    private var loaded = false
    /// Tuning hook: (word, align, stray, length, frequency, total) for every candidate scored.
    var inspect: ((String, Double, Double, Double, Double, Double) -> Void)?
    private let samples = 64

    /// Loads the word lists off the main thread the first time the keyboard appears.
    var isLoaded: Bool { !byFirst.isEmpty }

    func preload() {
        guard !loaded else { return }
        loaded = true
        DispatchQueue.global(qos: .userInitiated).async {
            func load(_ name: String) -> [Substring] {
                guard let url = Bundle.main.url(forResource: name, withExtension: "txt"),
                      let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
                return text.split(separator: "\n")
            }
            func pairs(_ name: String) -> Data? {
                Bundle.main.url(forResource: name, withExtension: "bin").flatMap { try? Data(contentsOf: $0, options: .alwaysMapped) }
            }
            let pt = load("pt_BR"), en = load("en")
            var ptRank: [String: Int] = [:], enRank: [String: Int] = [:]
            for (r, w) in pt.enumerated() where ptRank[String(w)] == nil { ptRank[String(w)] = r }
            for (r, w) in en.enumerated() where enRank[String(w)] == nil { enRank[String(w)] = r }
            func cost(_ r: Int) -> Double { 0.45 * log10(Double(r) + 10) }
            var index = [[Entry]](repeating: [], count: Self.otherSlot + 1)
            var seen = Set<String>()
            for line in pt + en {
                let word = String(line)
                guard seen.insert(word).inserted else { continue }
                var letters: [Character] = []
                for ch in word.folding(options: .diacriticInsensitive, locale: nil) where ch.isLetter {
                    if letters.last != ch { letters.append(ch) }
                }
                guard let first = letters.first else { continue }
                let p = ptRank[word], e = enRank[word]
                let costPT = p.map(cost) ?? (cost(e ?? 40000) + 1.0)
                let costEN = e.map(cost) ?? (cost(p ?? 40000) + 1.0)
                index[Self.slot(first)].append(Entry(word: word, letters: letters, slots: letters.map { UInt8(Self.slot($0)) },
                                                     costPT: costPT, costEN: costEN))
            }
            for word in Self.learnedWords() where !seen.contains(word) {
                if let e = Self.entry(word, rankLike: 2000) { index[Int(e.slots[0])].append(e) }
            }
            let data = LexiconData(pt: pt, en: en, ptPairs: pairs("pt_pairs"), enPairs: pairs("en_pairs"))
            let lexicon = Lexicon(data: data, english: false)
            let lexiconEN = Lexicon(data: data, english: true)
            DispatchQueue.main.async {
                self.byFirst = index
                self.ptRank = ptRank
                self.enRank = enRank
                self.lexicon = lexicon
                self.lexiconEN = lexiconEN
            }
        }
    }

    /// Whether recent words (newest last) look like English rather than Portuguese.
    func looksEnglish(_ words: [String]) -> Bool {
        guard !ptRank.isEmpty else { return false }
        func level(_ r: Int?) -> Double { r.map { log10(Double($0) + 10) } ?? 5.5 }
        var score = 0.0
        for w in words.suffix(3) {
            let w = w.lowercased()
            guard ptRank[w] != nil || enRank[w] != nil else { continue }
            score += max(-2, min(2, level(ptRank[w]) - level(enRank[w])))
        }
        return score > 1.5
    }

    // MARK: Personal dictionary

    private static let learnedKey = "learnedWords"
    private static let useKey = "wordUse"
    /// How often the user picked or typed each word; frequent ones win close calls.
    private var use: [String: Int] = UserDefaults.standard.dictionary(forKey: useKey) as? [String: Int] ?? [:]

    /// Counts a word the user chose (picking a swipe alternative counts more than typing it).
    func noteUse(_ word: String, weight: Int = 1) {
        let w = word.lowercased()
        use[w, default: 0] += weight
        if use.count > 5000, let rare = use.min(by: { $0.value < $1.value })?.key { use[rare] = nil }
        UserDefaults.standard.set(use, forKey: Self.useKey)
    }

    static func learnedWords() -> [String] { UserDefaults.standard.stringArray(forKey: learnedKey) ?? [] }

    private static func entry(_ word: String, rankLike rank: Int) -> Entry? {
        var letters: [Character] = []
        for ch in word.folding(options: .diacriticInsensitive, locale: nil) where ch.isLetter {
            if letters.last != ch { letters.append(ch) }
        }
        guard !letters.isEmpty else { return nil }
        let cost = 0.45 * log10(Double(rank) + 10)
        return Entry(word: word, letters: letters, slots: letters.map { UInt8(slot($0)) }, costPT: cost, costEN: cost)
    }

    /// Remembers a word the user typed (kept across launches, newest 3000).
    func addLearned(_ word: String) {
        var list = Self.learnedWords()
        guard !list.contains(word) else { return }
        list.append(word)
        UserDefaults.standard.set(Array(list.suffix(3000)), forKey: Self.learnedKey)
        if let e = Self.entry(word, rankLike: 2000), !byFirst.isEmpty { byFirst[Int(e.slots[0])].append(e) }
    }

    /// Best words for a trace, best first. `centers` maps each letter key to its center;
    /// `unit` is the key width (distances are measured in keys).
    ///
    /// Each candidate's letters are aligned, in order, to the closest points along the trace
    /// (fast swipes cut corners and drift, so being off is penalized, not ruled out), and the
    /// trace is checked against the word's ideal path so detours count against it too.
    func decode(_ trace: [CGPoint], centers: [Character: CGPoint], unit: CGFloat, previous: String? = nil,
                english: Bool = false, limit: Int = 4) -> [String] {
        let lexicon = self.lexicon(english: english)
        guard trace.count >= 2, !byFirst.isEmpty else { return [] }
        let n = samples
        let path = resample(trace, n)
        let start = trace[0], end = trace[trace.count - 1]
        let reach = unit * 2.0
        let slots = Self.otherSlot + 1
        // Key centers by slot (nil: no such key on this layout).
        var center = [CGPoint?](repeating: nil, count: slots)
        for (ch, c) in centers where Self.slot(ch) < Self.otherSlot { center[Self.slot(ch)] = c }
        var firsts: [Int] = []
        var isLast = [Bool](repeating: false, count: slots)
        for s in 0..<Self.otherSlot {
            guard let c = center[s] else { continue }
            if dist(c, start) <= reach { firsts.append(s) }
            if dist(c, end) <= reach { isLast[s] = true }
        }
        let traceLength = length(trace)
        let stepUnits = Double(length(path) / CGFloat(n - 1) / unit)

        // Direction of travel arriving at each sample. Fast strokes stop short of the key they
        // aim for, so a letter further along that direction counts as closer than it looks.
        let dirs: [CGVector] = (0..<n).map { j in
            let a = path[max(0, j - 3)], b = path[j]
            let len = dist(a, b)
            return len > unit * 0.2 ? CGVector(dx: (b.x - a.x) / len, dy: (b.y - a.y) / len) : .zero
        }

        // Distance (in keys) from every letter to every trace sample, with a growing penalty
        // past about half a key. One flat table: row `s * n + j`.
        var cost = [Double](repeating: .infinity, count: slots * n)
        var nearest = [Double](repeating: .infinity, count: slots)
        var nearTail = [Double](repeating: .infinity, count: slots)
        let tailStart = n * 6 / 10
        for s in 0..<Self.otherSlot {
            guard let c = center[s] else { continue }
            var best = Double.infinity
            var tailBest = Double.infinity
            for j in 0..<n {
                let vx = c.x - path[j].x, vy = c.y - path[j].y
                let along = vx * dirs[j].dx + vy * dirs[j].dy
                var d: CGFloat
                if along > 0 {
                    // Split into the overshoot (along the motion, discounted) and the sideways part.
                    let side = hypot(vx - along * dirs[j].dx, vy - along * dirs[j].dy)
                    d = hypot(along * 0.45, side)
                } else {
                    d = hypot(vx, vy)
                }
                let k = Double(d / unit)
                best = min(best, k)
                if j >= tailStart { tailBest = min(tailBest, Double(dist(c, path[j]) / unit)) }
                cost[s * n + j] = k + 1.5 * pow(max(0, k - 0.6), 2)
            }
            nearest[s] = best
            nearTail[s] = tailBest
        }

        var scored: [(String, Double)] = []
        var top: [Double] = []   // the best `limit` scores so far
        // The most the context bonus can take off a score (contextBonus is capped at 6).
        let maxContext = previous == nil ? 0.0 : 0.2 * 6
        var row = [Double](repeating: 0, count: n)
        var ideal: [CGPoint] = []
        cost.withUnsafeBufferPointer { cost in
        row.withUnsafeMutableBufferPointer { row in
        for f in firsts {
            for e in byFirst[f] {
                // The last letter is near where the finger lifted, or the trace passed it near the
                // end and ran on (overshooting the last key is common).
                let sl = e.slots
                let last = Int(sl[sl.count - 1])
                guard isLast[last] || nearTail[last] <= 0.9 else { continue }
                // Every letter has a key the trace came near (infinity: no such key).
                var ok = true
                for x in sl where nearest[Int(x)] > 1.8 { ok = false; break }
                guard ok else { continue }
                ideal.removeAll(keepingCapacity: true)
                for x in sl { ideal.append(center[Int(x)]!) }
                let idealLength = length(ideal)
                if idealLength > 0, traceLength / idealLength > 3.5 || idealLength / max(traceLength, 1) > 2.2 { continue }

                // Monotonic alignment of the letters, in order, to the trace. The first letter is
                // near the start and the last near the end; trace left over before the first or
                // after the last letter (a sloppy start, running past the last key) costs a little.
                // Cheap parts of the score first. Context and the personal bonus can only lower it
                // (by at most `maxBonus`) and stray only raises it, so a word whose floor is already
                // worse than the current `limit`-th best can't make the list: skip the costly parts.
                let ratio = idealLength > 0 ? Double(traceLength / idealLength) : 1
                let lengthPenalty = abs(log(max(ratio, 0.01))) * 0.8
                let freq = english ? e.costEN : e.costPT
                let personal = min(1.5, 0.4 * log2(1 + Double(use[e.word] ?? 0)), max(0, freq - 0.6))
                let floorBase = lengthPenalty + freq - personal - maxContext
                let cutoff = top.count == limit ? top[limit - 1] : .infinity
                if floorBase > cutoff { continue }

                let L = sl.count
                var align: Double
                if L == 1 {
                    let o = Int(sl[0]) * n
                    align = (cost[o] + cost[o + n - 1]) / 2
                } else {
                    let o0 = Int(sl[0]) * n
                    for j in 0..<n { row[j] = j <= n / 5 ? cost[o0 + j] + Double(j) * stepUnits * 0.5 : .infinity }
                    // Costs only add up, so the row's minimum bounds the final alignment from below.
                    let give = min(2.5, (cutoff - floorBase) / 1.3) * Double(L)
                    var dead = false
                    for i in 1..<L {
                        let o = Int(sl[i]) * n
                        var best = Double.infinity
                        var rowMin = Double.infinity
                        for j in 0..<n {
                            best = min(best, row[j])
                            row[j] = best + cost[o + j]
                            rowMin = min(rowMin, row[j])
                        }
                        if rowMin >= give { dead = true; break }
                    }
                    if dead { continue }
                    var end = Double.infinity
                    for j in tailStart..<n { end = min(end, row[j] + Double(n - 1 - j) * stepUnits * 0.3) }
                    align = end / Double(L)
                }
                guard align < 2.5, floorBase + align * 1.3 <= cutoff else { continue }

                // Detours: how far the trace strays from the word's path.
                var stray = 0.0
                for p in path { stray += Double(distToPolyline(p, ideal) / unit) }
                stray /= Double(n)

                // Too short or too long a trace for this word (e.g. "três" for "testes"): lengthPenalty.
                // Words that often follow the previous one are likelier (from real sentences).
                let context = 0.2 * (lexicon?.contextBonus(previous: previous, e.word) ?? 0)
                // Words this user keeps choosing win close calls (personal, above). Very common words
                // ("que") don't need it, and must not drown out rarer words the user also uses.
                let score = align * 1.3 + stray + lengthPenalty + freq - context - personal
                inspect?(e.word, align, stray, lengthPenalty, freq, score)
                scored.append((e.word, score))
                if score < cutoff {
                    // Keep the best `limit` scores, sorted (each entry is a different word).
                    let at = top.firstIndex { score < $0 } ?? top.count
                    top.insert(score, at: at)
                    if top.count > limit { top.removeLast() }
                }
            }
        }
        }
        }
        scored.sort { $0.1 < $1.1 }
        var out: [String] = []
        for (w, _) in scored where !out.contains(w) {
            out.append(w)
            if out.count == limit { break }
        }
        return out
    }

    private func distToPolyline(_ p: CGPoint, _ pts: [CGPoint]) -> CGFloat {
        guard pts.count > 1 else { return dist(p, pts[0]) }
        var best = CGFloat.greatestFiniteMagnitude
        for (a, b) in zip(pts, pts.dropFirst()) {
            let dx = b.x - a.x, dy = b.y - a.y
            let len2 = dx * dx + dy * dy
            let t = len2 > 0 ? max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2)) : 0
            best = min(best, hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy)))
        }
        return best
    }

    // MARK: Geometry

    private func dist(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

    private func length(_ pts: [CGPoint]) -> CGFloat {
        zip(pts, pts.dropFirst()).reduce(0) { $0 + dist($1.0, $1.1) }
    }

    private func minDist(_ p: CGPoint, _ pts: [CGPoint]) -> CGFloat {
        pts.reduce(.greatestFiniteMagnitude) { min($0, dist(p, $1)) }
    }

    /// `n` points spaced evenly along the polyline.
    private func resample(_ pts: [CGPoint], _ n: Int) -> [CGPoint] {
        let total = length(pts)
        guard total > 0 else { return Array(repeating: pts[0], count: n) }
        let step = total / CGFloat(n - 1)
        var out = [pts[0]]
        var acc: CGFloat = 0
        var prev = pts[0]
        var i = 1
        while i < pts.count {
            let cur = pts[i]
            let d = dist(prev, cur)
            if acc + d >= step, d > 0 {
                let t = (step - acc) / d
                let q = CGPoint(x: prev.x + t * (cur.x - prev.x), y: prev.y + t * (cur.y - prev.y))
                out.append(q)
                prev = q
                acc = 0
            } else {
                acc += d
                prev = cur
                i += 1
            }
        }
        while out.count < n { out.append(pts[pts.count - 1]) }
        return Array(out.prefix(n))
    }
}
