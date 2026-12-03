import SwiftUI
import UIKit

/// Share → ClipStack: saves the shared text, link or image and uploads it to iCloud right away,
/// so it shows up on the Mac within seconds.
final class ShareViewController: UIViewController {
    private let model = ShareModel()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        let host = UIHostingController(rootView: ShareCard(model: model))
        host.view.backgroundColor = .clear
        addChild(host)
        view.addSubview(host.view)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.didMove(toParent: self)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        Task { await save() }
    }

    @MainActor
    private func save() async {
        let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
        guard let capture = await Clipboard.capture(from: providers),
              let id = ClipStore.shared.add(capture),
              let item = ClipStore.shared.item(id) else {
            model.state = .failed
            try? await Task.sleep(for: .seconds(1.4))
            extensionContext?.completeRequest(returningItems: nil)
            return
        }
        model.title = item.kind == .image ? item.title : item.snippet
        model.state = .saving
        let uploaded = CloudSync.isEnabled ? await CloudSync.shared.uploadNow(itemUUID: item.uuid) : false
        model.state = .saved(synced: uploaded)
        try? await Task.sleep(for: .seconds(1.1))
        extensionContext?.completeRequest(returningItems: nil)
    }
}

final class ShareModel: ObservableObject {
    enum State: Equatable { case reading, saving, saved(synced: Bool), failed }
    @Published var state: State = .reading
    @Published var title = ""
}

struct ShareCard: View {
    @ObservedObject var model: ShareModel

    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                switch model.state {
                case .reading, .saving:
                    ProgressView().controlSize(.large)
                case .saved:
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 44))
                        .foregroundStyle(Color(uiColor: .clipStack))
                        .transition(.scale.combined(with: .opacity))
                case .failed:
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 40)).foregroundStyle(.orange)
                }
            }
            .frame(height: 48)
            Text(headline).font(.headline)
            if !model.title.isEmpty {
                Text(model.title).font(.footnote).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.center)
            }
        }
        .padding(24)
        .frame(width: 280)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .shadow(color: .black.opacity(0.2), radius: 24, y: 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.spring(duration: 0.35), value: model.state)
    }

    private var headline: String {
        switch model.state {
        case .reading: return "Saving…"
        case .saving: return "Sending to your Mac…"
        case .saved(let synced): return synced ? "Saved — on your Mac too" : "Saved to ClipStack"
        case .failed: return "Nothing ClipStack can save"
        }
    }
}
