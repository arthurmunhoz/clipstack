import SwiftUI
import UIKit

/// The ClipStack keyboard: your history as a keyboard. Tap an item to type it into any app.
final class KeyboardViewController: UIInputViewController {
    private var host: UIHostingController<KeyboardView>?
    private let model = KeyboardModel()

    override func viewDidLoad() {
        super.viewDidLoad()
        model.actions = KeyboardActions(
            insert: { [weak self] in self?.textDocumentProxy.insertText($0) },
            deleteBackward: { [weak self] in self?.textDocumentProxy.deleteBackward() },
            nextKeyboard: { [weak self] in self?.advanceToNextInputMode() },
            returnKey: { [weak self] in self?.textDocumentProxy.insertText("\n") }
        )
        let host = UIHostingController(rootView: KeyboardView(model: model, controller: self))
        host.view.backgroundColor = .clear
        host.sizingOptions = []
        addChild(host)
        view.addSubview(host.view)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        let height = view.heightAnchor.constraint(equalToConstant: 290)
        height.priority = .defaultHigh
        height.isActive = true
        host.didMove(toParent: self)
        self.host = host
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        model.hasFullAccess = hasFullAccess
        model.showsGlobe = needsInputModeSwitchKey
        model.load()
    }

    /// Shows the system keyboard list on long-press of the globe key.
    func globeButtonAttach(_ button: UIButton) {
        button.addTarget(self, action: #selector(handleInputModeList(from:with:)), for: .allTouchEvents)
    }
}

struct KeyboardActions {
    var insert: (String) -> Void = { _ in }
    var deleteBackward: () -> Void = {}
    var nextKeyboard: () -> Void = {}
    var returnKey: () -> Void = {}
}

final class KeyboardModel: ObservableObject {
    @Published var hasFullAccess = false
    @Published var showsGlobe = true
    @Published var items: [ClipItem] = []
    @Published var folders: [Folder] = []
    @Published var tab: PanelTab = .all
    @Published var flash: String?
    var actions = KeyboardActions()

    var visible: [ClipItem] { Search.items(items, in: tab) }

    /// Reads the shared history. Without Full Access the App Group can't be opened, so we don't try.
    func load() {
        guard hasFullAccess else { return }
        let store = ClipStore.shared
        store.reload()
        items = store.items
        folders = store.folders
    }

    func choose(_ item: ClipItem) {
        UIDevice.current.playInputClick()
        if item.kind == .image {
            // Keyboards can only type text; put images on the clipboard to paste instead.
            Clipboard.copy(item)
            show("Image copied — paste it")
        } else if let text = ClipStore.shared.fullText(item.id) {
            actions.insert(text)
            ClipStore.shared.touch(item.id)
        }
    }

    func show(_ text: String) {
        withAnimation { flash = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { withAnimation { self.flash = nil } }
    }
}

struct KeyboardView: View {
    @ObservedObject var model: KeyboardModel
    weak var controller: KeyboardViewController?

    private let accent = Color(uiColor: .clipStack)

    var body: some View {
        VStack(spacing: 0) {
            if model.hasFullAccess {
                tabs
                list
            } else {
                fullAccessNeeded
            }
            bottomRow
        }
        .overlay(alignment: .top) {
            if let flash = model.flash {
                Text(flash)
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.top, 44)
                    .transition(.opacity)
            }
        }
    }

    private var tabs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                chip("Recent", .all)
                chip("Pinned", .pinned)
                ForEach(model.folders) { chip($0.name, .folder($0.id)) }
            }
            .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 6)
        }
        .noEdgeBlur()
    }

    private func chip(_ title: String, _ value: PanelTab) -> some View {
        let on = model.tab == value
        return Button { model.tab = value } label: {
            Text(title)
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, 11).padding(.vertical, 5)
                .foregroundStyle(on ? .white : .primary)
                .background(on ? accent : Color.primary.opacity(0.1), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var list: some View {
        ScrollView {
            LazyVStack(spacing: 6) {
                if model.visible.isEmpty {
                    Text(model.tab == .all ? "Nothing copied yet." : "No items here.")
                        .font(.footnote).foregroundStyle(.secondary).padding(.top, 40)
                }
                ForEach(model.visible.prefix(200)) { item in
                    Button { model.choose(item) } label: { KeyRow(item: item) }
                        .buttonStyle(KeyPressStyle())
                }
            }
            .padding(.horizontal, 8).padding(.top, 2).padding(.bottom, 6)
        }
        .noEdgeBlur()
    }

    private var fullAccessNeeded: some View {
        VStack(spacing: 10) {
            Image(systemName: "lock.shield").font(.title).foregroundStyle(Color(uiColor: .clipStackTint))
            Text("Turn on Full Access").font(.headline)
            Text("Settings → General → Keyboard → Keyboards → ClipStack → Allow Full Access. ClipStack needs it to read your history; it never records what you type.")
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var bottomRow: some View {
        HStack(spacing: 6) {
            if model.showsGlobe {
                GlobeKey(controller: controller)
                    .frame(width: 44, height: 42)
            }
            SystemKey(symbol: "space", label: "space") { model.actions.insert(" ") }
            RepeatKey(symbol: "delete.left") { model.actions.deleteBackward() }
                .frame(width: 54)
            SystemKey(symbol: "return", label: nil, dark: true) { model.actions.returnKey() }
                .frame(width: 70)
        }
        .frame(height: 42)
        .padding(.horizontal, 6).padding(.top, 2).padding(.bottom, 4)
    }
}

private struct KeyRow: View {
    let item: ClipItem
    var body: some View {
        HStack(spacing: 10) {
            if item.kind == .image, let img = ImageCache.shared.thumbnail(item) {
                Image(uiImage: img).resizable().scaledToFill()
                    .frame(width: 34, height: 34).clipShape(RoundedRectangle(cornerRadius: 6))
            } else {
                Image(systemName: SourceStyle.symbol(for: item))
                    .font(.footnote).foregroundStyle(Color(uiColor: .clipStackTint)).frame(width: 20)
            }
            VStack(alignment: .leading, spacing: 1) {
                if let label = item.label {
                    HStack(spacing: 5) {
                        Circle().frame(width: 5, height: 5)
                        Text(label).font(.footnote.weight(.semibold)).lineLimit(1)
                    }
                    .foregroundStyle(Color(uiColor: .clipStackTint))
                }
                Text(item.kind == .image ? item.title : item.snippet.trimmingCharacters(in: .whitespacesAndNewlines))
                    .font(.callout).lineLimit(item.label == nil ? 2 : 1).truncationMode(.middle)
                    .multilineTextAlignment(.leading)
                    .foregroundStyle(.primary)
            }
            Spacer(minLength: 0)
            if item.pinned { Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.orange) }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Key colors matching the system keyboard in light and dark mode.
enum KeyColor {
    static let light = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(white: 1, alpha: 0.28) : .white })
    static let dark = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(white: 1, alpha: 0.13) : UIColor(red: 0.67, green: 0.69, blue: 0.73, alpha: 1) })
    static let pressed = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(white: 1, alpha: 0.45) : UIColor(white: 0.82, alpha: 1) })
}

private struct KeyPressStyle: ButtonStyle {
    var dark = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? KeyColor.pressed : (dark ? KeyColor.dark : KeyColor.light),
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .shadow(color: .black.opacity(0.25), radius: 0, y: 1)
    }
}

extension View {
    /// iOS 26 blurs content near scroll view edges, which smears short scroll views like ours.
    @ViewBuilder func noEdgeBlur() -> some View {
        if #available(iOS 26.0, *) {
            self.scrollEdgeEffectHidden(true, for: .all)
        } else {
            self
        }
    }
}

private struct SystemKey: View {
    let symbol: String
    let label: String?
    var dark = false
    let action: () -> Void
    var body: some View {
        Button(action: { UIDevice.current.playInputClick(); action() }) {
            Group {
                if let label { Text(label).font(.callout) } else { Image(systemName: symbol) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(.primary)
        }
        .buttonStyle(KeyPressStyle(dark: dark))
    }
}

/// Delete key: deletes once on touch, then repeats while held.
private struct RepeatKey: View {
    let symbol: String
    let action: () -> Void
    @State private var timer: Timer?
    @State private var pressed = false

    var body: some View {
        Image(systemName: symbol)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(pressed ? KeyColor.light : KeyColor.dark,
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .shadow(color: .black.opacity(0.25), radius: 0, y: 1)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    guard !pressed else { return }
                    pressed = true
                    UIDevice.current.playInputClick()
                    action()
                    timer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: false) { _ in
                        timer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { _ in action() }
                    }
                }
                .onEnded { _ in
                    pressed = false
                    timer?.invalidate()
                    timer = nil
                })
    }
}

/// The globe key. A UIKit button so long-press shows the system keyboard list.
private struct GlobeKey: UIViewRepresentable {
    weak var controller: KeyboardViewController?

    func makeUIView(context: Context) -> UIButton {
        var config = UIButton.Configuration.filled()
        config.image = UIImage(systemName: "globe")
        config.baseBackgroundColor = .systemGray3
        config.baseForegroundColor = .label
        config.background.cornerRadius = 8
        let button = UIButton(configuration: config)
        controller?.globeButtonAttach(button)
        return button
    }

    func updateUIView(_ uiView: UIButton, context: Context) {}
}

extension KeyboardViewController: UIInputViewAudioFeedback {
    var enableInputClicksWhenVisible: Bool { true }
}
