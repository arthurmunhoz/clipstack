import AppKit

/// Collect several copies, then paste them one after another with the queue hotkey.
final class PasteQueue: ObservableObject {
    static let shared = PasteQueue()

    @Published private(set) var ids: [Int64] = []
    @Published var collecting = false

    func add(_ id: Int64) { ids.append(id) }
    func clear() { ids.removeAll() }

    func pasteNext() {
        let store = ClipStore.shared
        while let id = ids.first {
            ids.removeFirst()
            if let item = store.item(id) {
                Paster.use(item, mode: .normal, target: NSWorkspace.shared.frontmostApplication, paste: true)
                return
            }
        }
        NSSound.beep()
    }
}
