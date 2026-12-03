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
        results = Search.filter(Search.items(store.items, in: tab), query)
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
            if previewImage == nil { previewImage = ThumbCache.shared.thumbnail(item) }
        default:
            if let text = store.fullText(item.id) {
                previewText = text.count > 20_000 ? String(text.prefix(20_000)) + "\n…" : text
            }
        }
    }
}
