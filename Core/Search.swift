import Foundation

enum Search {
    /// Every space-separated word must appear (any order). If nothing matches, falls back to fuzzy matching.
    static func filter(_ items: [ClipItem], _ rawQuery: String) -> [ClipItem] {
        let q = rawQuery.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return items }
        let tokens = q.split(separator: " ").map(String.init)
        let exact = items.filter { item in tokens.allSatisfy { item.searchKey.contains($0) } }
        if !exact.isEmpty { return exact }
        let needle = Array(q.filter { $0 != " " })
        return items
            .compactMap { item in fuzzyScore(item.searchKey, needle).map { (item, $0) } }
            .sorted { $0.1 > $1.1 }
            .map(\.0)
    }

    /// Items for a tab (All / Pinned / a folder).
    static func items(_ all: [ClipItem], in tab: PanelTab) -> [ClipItem] {
        switch tab {
        case .all: return Pro.visible(all)
        case .pinned:
            // Arranged order first; pins that were never placed keep most-recent-first below them.
            return all.filter(\.pinned).enumerated().sorted { a, b in
                switch (a.element.pinOrder, b.element.pinOrder) {
                case let (x?, y?): return x != y ? x < y : a.offset < b.offset
                case (_?, nil): return true
                case (nil, _?): return false
                case (nil, nil): return a.offset < b.offset
                }
            }.map(\.element)
        case .folder(let f): return all.filter { $0.folderID == f }
        }
    }

    private static func fuzzyScore(_ hay: String, _ needle: [Character]) -> Int? {
        guard !needle.isEmpty else { return 0 }
        var score = 0, ni = 0, i = 0, last = -2
        for ch in hay.prefix(1500) {
            if ch == needle[ni] {
                score += (i == last + 1) ? 4 : 1
                if i == 0 { score += 2 }
                last = i
                ni += 1
                if ni == needle.count { return score * 100 / (i + 10) }
            }
            i += 1
        }
        return nil
    }
}
