import Combine
import SwiftUI
import UIKit

/// The ClipStack keyboard: your history as a keyboard. Tap an item to type it into any app.
final class KeyboardViewController: UIInputViewController {
    /// The keyboard's height; the emoji search adds a row while it's open.
    private var heightConstraint: NSLayoutConstraint?
    private var host: UIHostingController<KeyboardView>?
    private let typing = TypingKeyboardView()
    private let model = KeyboardModel()
    private var modeObserver: AnyCancellable?

    /// A UIInputView that opts in to the system keyboard click sound.
    final class ClickInputView: UIInputView, UIInputViewAudioFeedback {
        var enableInputClicksWhenVisible: Bool { true }
    }

    override func loadView() {
        let v = ClickInputView(frame: CGRect(x: 0, y: 0, width: 320, height: 290), inputViewStyle: .keyboard)
        v.allowsSelfSizing = true
        inputView = v
        view = v
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        TestLog.purgeIfRelease()
        model.actions = KeyboardActions(
            insert: { [weak self] in self?.textDocumentProxy.insertText($0) },
            deleteBackward: { [weak self] in self?.textDocumentProxy.deleteBackward() },
            nextKeyboard: { [weak self] in self?.advanceToNextInputMode() },
            returnKey: { [weak self] in self?.textDocumentProxy.insertText("\n") },
            contextBefore: { [weak self] in self?.textDocumentProxy.documentContextBeforeInput }
        )
        typing.actions = TypingKeyboardView.Actions(
            insert: { [weak self] in self?.textDocumentProxy.insertText($0) },
            deleteBackward: { [weak self] in self?.textDocumentProxy.deleteBackward() },
            contextBefore: { [weak self] in self?.textDocumentProxy.documentContextBeforeInput },
            contextAfter: { [weak self] in self?.textDocumentProxy.documentContextAfterInput },
            allowsAutocorrect: { [weak self] in
                guard let p = self?.textDocumentProxy else { return false }
                if p.autocorrectionType == .no || p.isSecureTextEntry == true { return false }
                switch p.keyboardType {
                case .URL, .emailAddress, .webSearch, .twitter, .numberPad, .phonePad, .decimalPad, .asciiCapableNumberPad: return false
                default: return true
                }
            },
            showClips: { [weak self] in self?.model.mode = .clips; self?.pullFromCloud() },
            moveCursor: { [weak self] in self?.textDocumentProxy.adjustTextPosition(byCharacterOffset: $0) },
            globe: { [weak self] view, event in
                guard let self, let event else { return }
                self.handleInputModeList(from: view, with: event)
            },
            setExtraHeight: { [weak self] extra in self?.heightConstraint?.constant = 262 + extra }
        )

        let host = UIHostingController(rootView: KeyboardView(model: model, controller: self))
        host.view.backgroundColor = .clear
        host.sizingOptions = []
        addChild(host)
        for sub in [host.view!, typing] {
            view.addSubview(sub)
            sub.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                sub.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                sub.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                sub.topAnchor.constraint(equalTo: view.topAnchor),
                sub.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            ])
        }
        let height = view.heightAnchor.constraint(equalToConstant: 262)
        height.priority = .defaultHigh
        height.isActive = true
        heightConstraint = height
        host.didMove(toParent: self)
        self.host = host

        // dropFirst: the initial value isn't a user choice and mustn't overwrite the saved mode.
        modeObserver = model.$mode.dropFirst().receive(on: RunLoop.main).sink { [weak self] mode in self?.show(mode) }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // The system edge gestures hold back touches near the screen edges (A, Q, P, L…) until the
        // finger lifts, which makes those keys feel slow or drop. Let them through right away.
        stopDelayingTouches()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        stopDelayingTouches()
    }

    /// System recognizers above the keyboard hold a touch back until they decide it isn't theirs,
    /// so a quick tap-and-drag (swipe typing) or a fast tap arrives late or not at all.
    private func stopDelayingTouches() {
        var v: UIView? = view
        while let cur = v {
            for g in cur.gestureRecognizers ?? [] { g.delaysTouchesBegan = false }
            v = cur.superview
        }
        for g in view.window?.gestureRecognizers ?? [] { g.delaysTouchesBegan = false }
    }

    /// Items copied on the Mac reach the app only when iOS wakes it; fetch them here so the
    /// history is current without opening ClipStack.
    private func pullFromCloud() {
        guard hasFullAccess else { return }
        Task { @MainActor [weak self] in
            guard await CloudSync.shared.pullRecent(), let self else { return }
            self.model.load()
            self.refreshRecent()
        }
    }

    /// The three newest items shown above the letters.
    private func refreshRecent() {
        typing.setRecent(model.items.prefix(3).map { item in
            (title: item.label ?? (item.kind == .image ? "Image" : item.snippet
                .trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: .newlines).first ?? item.title),
             thumb: item.kind == .image ? ImageCache.shared.thumbnail(item) : nil,
             text: { [weak self] in
                 guard item.kind != .image else {
                     // Keyboards can only type text, so images go on the clipboard to paste.
                     Clipboard.copy(item)
                     ClipStore.shared.touch(item.id)
                     self?.typing.showToast("Image copied — hold the text field and tap Paste")
                     return nil
                 }
                 ClipStore.shared.touch(item.id)
                 return ClipStore.shared.fullText(item.id)
             })
        })
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        model.hasFullAccess = hasFullAccess
        model.showsGlobe = needsInputModeSwitchKey
        typing.hasFullAccess = hasFullAccess
        typing.showsGlobe = needsInputModeSwitchKey
        typing.setField(fieldKind)
        model.load()
        refreshRecent()
        pullFromCloud()
        typing.reset()
        // The user's text replacements (Settings → General → Keyboard → Text Replacement).
        requestSupplementaryLexicon { [weak self] lexicon in
            var map: [String: String] = [:]
            for e in lexicon.entries where e.userInput.lowercased() != e.documentText.lowercased() {
                map[e.userInput.lowercased()] = e.documentText
            }
            self?.typing.setReplacements(map)
        }
        // Reopen in the mode last used (letters or history). Without Full Access only typing works.
        let saved = UserDefaults.standard.string(forKey: "keyboardMode").flatMap(KeyboardModel.Mode.init) ?? .clips
        // Number fields always open on the number pad.
        model.mode = hasFullAccess && !isNumberField ? saved : .typing
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        // Moving to another field (e.g. a code or phone field) can change the keyboard type.
        typing.setField(fieldKind)
        if isNumberField, model.mode != .typing { model.mode = .typing }
        typing.afterEdit()
    }

    private var fieldKind: TypingKeyboardView.Field {
        switch textDocumentProxy.keyboardType {
        case .numberPad, .asciiCapableNumberPad: return .numberPad
        case .decimalPad: return .decimalPad
        case .phonePad: return .phonePad
        case .numbersAndPunctuation: return .numbers
        default: return .text
        }
    }

    private var isNumberField: Bool {
        [.numberPad, .decimalPad, .phonePad].contains(fieldKind)
    }

    private func show(_ mode: KeyboardModel.Mode) {
        // A number field forcing the pad isn't the user's choice: don't remember it.
        if hasFullAccess, !isNumberField { UserDefaults.standard.set(mode.rawValue, forKey: "keyboardMode") }
        typing.isHidden = mode != .typing
        host?.view.isHidden = mode == .typing
        if mode == .typing { typing.updateAutoShift() }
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
    var contextBefore: () -> String? = { nil }
}

final class KeyboardModel: ObservableObject {
    @Published var hasFullAccess = false
    @Published var showsGlobe = true
    @Published var items: [ClipItem] = []
    @Published var folders: [Folder] = []
    @Published var tab: PanelTab = .all
    @Published var flash: String?
    var actions = KeyboardActions()

    enum Mode: String { case clips, typing }
    @Published var mode: Mode = .clips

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

    @State private var scrolledFromTop = false
    @State private var moreBelow = false

    private var list: some View {
        GeometryReader { viewport in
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
                .background(GeometryReader { content in
                    Color.clear.preference(key: ScrollMetrics.self,
                                           value: [content.frame(in: .named("clips")).minY, content.size.height])
                })
            }
            .coordinateSpace(name: "clips")
            .noEdgeBlur()
            .onPreferenceChange(ScrollMetrics.self) { m in
                guard m.count == 2 else { return }
                let top = m[0] < -1
                let below = m[0] + m[1] > viewport.size.height + 1
                if top != scrolledFromTop { withAnimation(.easeOut(duration: 0.15)) { scrolledFromTop = top } }
                if below != moreBelow { withAnimation(.easeOut(duration: 0.15)) { moreBelow = below } }
            }
            // Soft fade at an edge only when there's more to scroll that way.
            .mask(EdgeFade(top: scrolledFromTop, bottom: moreBelow))
        }
        .padding(.bottom, 8)
    }

    private var fullAccessNeeded: some View {
        VStack(spacing: 10) {
            Image(systemName: "lock.shield").font(.title).foregroundStyle(Color(uiColor: .clipStackTint))
            Text("Turn on Full Access").font(.headline)
            Text("Settings → General → Keyboard → Keyboards → Carbonpad → Allow Full Access. Carbonpad needs it to read your history; it never records what you type.")
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Text("You can still type with the ABC key.").font(.caption).foregroundStyle(.secondary)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var bottomRow: some View {
        HStack(spacing: 6) {
            SystemKey(symbol: "keyboard", label: "ABC", dark: true) { model.mode = .typing }
                .frame(width: 54)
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

struct KeyPressStyle: ButtonStyle {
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
struct GlobeKey: UIViewRepresentable {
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


private struct ScrollMetrics: PreferenceKey {
    static let defaultValue: [CGFloat] = []
    static func reduce(value: inout [CGFloat], nextValue: () -> [CGFloat]) {
        let next = nextValue()
        if !next.isEmpty { value = next }
    }
}

/// Mask that fades the list out over a short band at the top and/or bottom.
private struct EdgeFade: View {
    let top: Bool
    let bottom: Bool
    private let band: CGFloat = 26

    var body: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.black.opacity(top ? 0.1 : 1), .black], startPoint: .top, endPoint: .bottom)
                .frame(height: band)
            Color.black
            LinearGradient(colors: [.black, .black.opacity(bottom ? 0.1 : 1)], startPoint: .top, endPoint: .bottom)
                .frame(height: band)
        }
    }
}
