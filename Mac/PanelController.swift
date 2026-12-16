import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Owns the history popup: showing/positioning it, keyboard handling and item actions.
final class PanelController: NSObject {
    static let shared = PanelController()

    let model = PanelModel()
    private let panel = FloatingPanel()
    private var keyMonitor: Any?
    private var suppressAutoClose = false
    private var lastClosed = Date.distantPast
    /// The app that was in front when the popup opened; pastes go there.
    private(set) var targetApp: NSRunningApplication?

    var isVisible: Bool { panel.isVisible }

    private override init() {
        super.init()
        let host = NSHostingView(rootView: PanelView(model: model, controller: self))
        host.sizingOptions = []
        panel.contentView = host
        if let size = Prefs.panelSize { panel.setContentSize(size) }
        panel.onResignKey = { [weak self] in
            guard let self, !self.suppressAutoClose, self.panel.isVisible else { return }
            self.close()
        }
    }

    // MARK: Show / hide

    /// `anchor` is the menu bar icon's frame (screen coordinates) when opened from the icon.
    func toggle(anchor: NSRect? = nil) {
        if panel.isVisible {
            close()
        } else if Date().timeIntervalSince(lastClosed) > 0.3 {
            // (Clicking the icon while open first closes via resignKey; don't immediately reopen.)
            show(anchor: anchor)
        }
    }

    func show(anchor: NSRect? = nil) {
        let front = NSWorkspace.shared.frontmostApplication
        if front?.processIdentifier != NSRunningApplication.current.processIdentifier {
            targetApp = front
        }
        model.reset()
        position(anchor: anchor)
        panel.makeKeyAndOrderFront(nil)
        if let field = model.searchField { panel.makeFirstResponder(field) }
        installKeyMonitor()
    }

    func close() {
        guard panel.isVisible else { return }
        Prefs.panelSize = panel.contentView?.frame.size
        panel.orderOut(nil)
        lastClosed = Date()
        if let m = keyMonitor { NSEvent.removeMonitor(m) }
        keyMonitor = nil
    }

    func snapshot(to url: URL) {
        guard let view = panel.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    /// Lays the popup out invisibly and writes it to a PNG (used for README screenshots).
    func renderSnapshot(to url: URL, completion: @escaping () -> Void) {
        model.reset()
        panel.setContentSize(NSSize(width: 820, height: 500))
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            self.snapshot(to: url)
            completion()
        }
    }

    private func position(anchor: NSRect?) {
        let size = panel.frame.size
        let point: NSPoint
        if let anchor {
            point = NSPoint(x: anchor.midX - size.width / 2, y: anchor.minY - size.height - 4)
        } else if Prefs.panelPosition == "center" {
            let vf = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
            point = NSPoint(x: vf.midX - size.width / 2, y: vf.midY - size.height / 2 + vf.height * 0.1)
        } else {
            let mouse = NSEvent.mouseLocation
            point = NSPoint(x: mouse.x - 30, y: mouse.y - size.height + 20)
        }
        let ref = anchor.map { NSPoint(x: $0.midX, y: $0.midY) } ?? NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(ref, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
        let vf = screen.visibleFrame
        let x = min(max(point.x, vf.minX + 8), vf.maxX - size.width - 8)
        let y = min(max(point.y, vf.minY + 8), vf.maxY - size.height - 8)
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }

    // MARK: Keyboard

    private func installKeyMonitor() {
        if let m = keyMonitor { NSEvent.removeMonitor(m) }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.panel else { return event }
            return self.handleKey(event) ? nil : event
        }
    }

    /// Returns true when the key was handled.
    private func handleKey(_ e: NSEvent) -> Bool {
        let flags = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let cmd = flags.contains(.command)
        let shift = flags.contains(.shift)
        let opt = flags.contains(.option)

        switch Int(e.keyCode) {
        case kVK_DownArrow:
            cmd ? model.selectLast() : model.move(1); return true
        case kVK_UpArrow:
            cmd ? model.selectFirst() : model.move(-1); return true
        case kVK_PageDown: model.move(8); return true
        case kVK_PageUp: model.move(-8); return true
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if let item = model.selectedItem {
                if cmd { use(item, mode: .normal, paste: false) }
                else { use(item, mode: (shift || opt) ? .plainText : .normal) }
            }
            return true
        case kVK_Escape:
            if !model.query.isEmpty { model.query = "" } else { close() }
            return true
        case kVK_Tab:
            model.cycleTab(shift ? -1 : 1); return true
        case kVK_Delete where cmd, kVK_ForwardDelete where cmd:
            if let item = model.selectedItem { delete(item) }
            return true
        default:
            break
        }

        guard cmd, let ch = e.charactersIgnoringModifiers?.lowercased() else { return false }
        switch ch {
        case "1", "2", "3", "4", "5", "6", "7", "8", "9":
            let i = Int(ch)! - 1
            if i < model.results.count { use(model.results[i], mode: shift ? .plainText : .normal) }
        case "p": if let item = model.selectedItem { togglePin(item) }
        case "t": if let item = model.selectedItem { showTransformMenu(for: item) }
        case "e": if let item = model.selectedItem { edit(item) }
        case "l": if let item = model.selectedItem { editLabel(item) }
        case "k": if let item = model.selectedItem { addToQueue(item) }
        case "w": close()
        case ",": close(); SettingsWindow.show()
        // Standard text editing keys for the search field (accessory apps have no Edit menu bar).
        case "a": NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
        case "c": NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil)
        case "x": NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: nil)
        case "v": NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil)
        case "z": NSApp.sendAction(Selector(("undo:")), to: nil, from: nil)
        default: return false
        }
        return true
    }

    // MARK: Actions

    func use(_ item: ClipItem, mode: PasteMode, paste: Bool = Prefs.pasteDirectly) {
        close()
        Paster.use(item, mode: mode, target: targetApp, paste: paste)
    }

    func togglePin(_ item: ClipItem) {
        if !item.pinned && !Pro.canPin(pinnedCount: ClipStore.shared.items.filter(\.pinned).count) {
            offerPro("The free version keeps \(Pro.freePins) pinned items. Pro lets you pin as many as you want.")
            return
        }
        ClipStore.shared.setPinned(item.id, !item.pinned)
    }

    /// A free limit was hit: explain it and offer the one-time Pro purchase.
    func offerPro(_ reason: String) {
        // Always called from menu/key handlers on the main thread.
        let (pro, price) = MainActor.assumeIsolated { (ProStore.shared, ProStore.shared.price) }
        suppressAutoClose = true
        defer { suppressAutoClose = false }
        panel.orderOut(nil)
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Unlock Pro"
        alert.informativeText = reason + " One-time purchase, works on your Mac and iPhone."
        alert.addButton(withTitle: "Unlock Pro for \(price ?? "$3.99")")
        alert.addButton(withTitle: "Not Now")
        if alert.runModal() == .alertFirstButtonReturn {
            close()
            Task { await pro.purchase() }
        } else {
            panel.makeKeyAndOrderFront(nil)
            if let f = model.searchField { panel.makeFirstResponder(f) }
        }
    }

    /// Names an item ("AWS staging key") so you know what it is later. Labels are searchable.
    func editLabel(_ item: ClipItem) {
        guard let label = prompt(title: item.label == nil ? "Add Label" : "Change Label",
                                 message: "Name this item so you know what it is later. Labels are searchable.",
                                 initial: item.label ?? "") else { return }
        ClipStore.shared.setLabel(item.id, label)
    }

    func removeLabel(_ item: ClipItem) { ClipStore.shared.setLabel(item.id, nil) }

    func delete(_ item: ClipItem) {
        let index = model.selectedIndex
        ClipStore.shared.delete(item.id)
        if let index, !model.results.isEmpty {
            model.selectedID = model.results[min(index, model.results.count - 1)].id
        }
    }

    func addToQueue(_ item: ClipItem) { PasteQueue.shared.add(item.id) }

    func move(_ item: ClipItem, to folder: Int64?) { ClipStore.shared.setFolder(item.id, folder) }

    func moveToNewFolder(_ item: ClipItem?) {
        guard Pro.canCreateFolders else {
            offerPro("Folders are part of Pro: sort your items into as many folders as you like. Free keeps \(Pro.freePins) pinned items.")
            return
        }
        guard let name = prompt(title: "New Folder", message: "Folders keep items permanently.", initial: "") else { return }
        guard let id = ClipStore.shared.createFolder(name) else { return }
        if let item { ClipStore.shared.setFolder(item.id, id) }
        model.tab = .folder(id)
    }

    func renameFolder(_ folder: Folder) {
        guard let name = prompt(title: "Rename Folder", message: nil, initial: folder.name) else { return }
        ClipStore.shared.renameFolder(folder.id, name)
    }

    func deleteFolder(_ folder: Folder) {
        ClipStore.shared.deleteFolder(folder.id)
    }

    func edit(_ item: ClipItem) {
        guard item.kind.hasText, let text = ClipStore.shared.fullText(item.id) else { NSSound.beep(); return }
        let target = targetApp
        close()
        EditorWindow.show(text: text) { newText, pasteNow in
            ClipStore.shared.updateText(item.id, newText)
            if pasteNow, let updated = ClipStore.shared.item(item.id) {
                Paster.use(updated, mode: .normal, target: target, paste: true)
            }
        }
    }

    func showTransformMenu(for item: ClipItem) {
        guard item.kind.hasText, let view = panel.contentView else { NSSound.beep(); return }
        let menu = NSMenu()
        for (i, group) in Transform.groups.enumerated() {
            if i > 0 { menu.addItem(.separator()) }
            for t in group {
                menu.addItem(ClosureMenuItem(t.rawValue) { [weak self] in self?.use(item, mode: .transformed(t)) })
            }
        }
        let point = NSPoint(x: view.bounds.width * 0.3, y: view.bounds.height * 0.6)
        menu.popUp(positioning: nil, at: point, in: view)
    }

    /// Runs a small text prompt while keeping the panel from auto-closing.
    private func prompt(title: String, message: String?, initial: String) -> String? {
        suppressAutoClose = true
        defer { suppressAutoClose = false }
        panel.orderOut(nil)
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        if let message { alert.informativeText = message }
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = initial
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        let response = alert.runModal()
        panel.makeKeyAndOrderFront(nil)
        if let f = model.searchField { panel.makeFirstResponder(f) }
        guard response == .alertFirstButtonReturn else { return nil }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }
}

/// NSMenuItem that runs a closure.
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, key: String = "", modifiers: NSEvent.ModifierFlags = .command, _ handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: key)
        keyEquivalentModifierMask = modifiers
        target = self
    }

    required init(coder: NSCoder) { fatalError() }

    @objc private func run() { handler() }
}
