import AppKit
import Combine

/// State for the history popup: search, tabs, selection and preview.
final class PanelModel: ObservableObject {
    @Published var query = "" {
        didSet { if query != oldValue { selectedID = nil; refilter() } }
    }
    @Published var tab: PanelTab = .all {
        didSet { if tab != oldValue { selectedID = nil; refilter() } }
    }
    @Published private(set) var results: [ClipItem] = []
    @Published var selectedID: Int64? {
        didSet { if selectedID != oldValue { loadPreview() } }
    }
    @Published private(set) var previewText: String?
    @Published private(set) var previewImage: NSImage?

    weak var searchField: NSTextField?
    private var cancellables: Set<AnyCancellable> = []
    private let store = ClipStore.shared

    init() {
        store.$items
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refilter() }
            .store(in: &cancellables)
        store.$folders
            .receive(on: DispatchQueue.main)
            .sink { [weak self] folders in
                guard let self else { return }
                if case .folder(let id) = self.tab, !folders.contains(where: { $0.id == id }) { self.tab = .all }
            }
            .store(in: &cancellables)
    }

    var selectedItem: ClipItem? {
        guard let id = selectedID else { return nil }
        return results.first { $0.id == id }
    }

    var selectedIndex: Int? {
        guard let id = selectedID else { return nil }
        return results.firstIndex { $0.id == id }
    }

    var tabs: [PanelTab] { [.all, .pinned] + store.folders.map { .folder($0.id) } }

    func reset() {
        query = ""
        searchField?.stringValue = ""
        tab = .all
        selectedID = nil
        refilter()
    }

    func move(_ delta: Int) {
        guard !results.isEmpty else { return }
        let current = selectedIndex ?? -1
        let next = min(max(current + delta, 0), results.count - 1)
        selectedID = results[next].id
    }

    func selectFirst() { selectedID = results.first?.id }
    func selectLast() { selectedID = results.last?.id }

    func cycleTab(_ delta: Int) {
        let all = tabs
        guard let i = all.firstIndex(of: tab) else { tab = .all; return }
        tab = all[(i + delta + all.count) % all.count]
    }

    func refilter() {
        let all = store.items
        let base: [ClipItem]
        switch tab {
        case .all: base = all
        case .pinned: base = all.filter(\.pinned)
        case .folder(let f): base = all.filter { $0.folderID == f }
        }
        results = Search.filter(base, query)
        if selectedID == nil || !results.contains(where: { $0.id == selectedID }) {
            selectedID = results.first?.id
        } else {
            loadPreview()
        }
    }

    private func loadPreview() {
        previewText = nil
        previewImage = nil
        guard let item = selectedItem else { return }
        switch item.kind {
        case .image:
            let reps = store.reps(for: item.id)
            let imageTypes = [NSPasteboard.PasteboardType.png.rawValue, NSPasteboard.PasteboardType.tiff.rawValue]
            if let rep = reps.first?.first(where: { imageTypes.contains($0.type) }) {
                previewImage = NSImage(data: rep.data)
            }
            if previewImage == nil { previewImage = ThumbCache.shared.thumbnail(item.id) }
        default:
            if let text = store.fullText(item.id) {
                previewText = text.count > 20_000 ? String(text.prefix(20_000)) + "\n…" : text
            }
        }
    }
}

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
