import AppKit
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private(set) static weak var shared: AppDelegate?

    private var statusItem: NSStatusItem!
    private let statusMenu = NSMenu()

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppDelegate.shared = self
        Prefs.migrateFromOldBundleID()
        Prefs.registerDefaults()
        if let dir = ProcessInfo.processInfo.environment["CLIPSTACK_SNAPSHOT_DIR"] {
            renderSnapshots(into: URL(fileURLWithPath: dir, isDirectory: true))
            return
        }
        installMainMenu()
        setUpStatusItem()

        ClipboardMonitor.shared.onCapture = { capture in
            if let id = ClipStore.shared.add(capture), PasteQueue.shared.collecting {
                PasteQueue.shared.add(id)
            }
        }
        ClipboardMonitor.shared.start()
        registerHotKeys()
        _ = PanelController.shared

        // iCloud sync with the iPhone app. Pushes wake the engine; the timer is a fallback.
        CloudSync.shared.start()
        ProStore.shared.start()
        NSApp.registerForRemoteNotifications()
        Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
            Task { await CloudSync.shared.syncNow() }
        }

        // Scripting hook: post "local.clipstack.show" (e.g. from Shortcuts or a script) to open the popup.
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("local.clipstack.show"),
                                                            object: nil, queue: .main) { _ in
            PanelController.shared.show()
        }
        // Dev hook: render the popup to a PNG at the path given as the notification object.
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("local.clipstack.snapshot"),
                                                            object: nil, queue: .main) { note in
            guard let path = note.object as? String else { return }
            PanelController.shared.snapshot(to: URL(fileURLWithPath: path))
        }
        // Scripting hook: "local.clipstack.launchAtLogin" with object "on" or "off" (same as the Settings toggle).
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("local.clipstack.launchAtLogin"),
                                                            object: nil, queue: .main) { note in
            let on = (note.object as? String) == "on"
            do {
                if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                NSLog("ClipStack launchAtLogin \(on ? "on" : "off") failed: \(error.localizedDescription)")
            }
            NSLog("ClipStack launchAtLogin status: \(SMAppService.mainApp.status.rawValue)")
        }

        if !Prefs.didOnboard {
            Prefs.didOnboard = true
            if !Paster.hasAccessibility { Paster.requestAccessibility() }
        }
    }

    /// Screenshot mode: renders the popup and Settings to PNGs, then quits. No clipboard monitoring,
    /// hotkeys or menu bar icon. Pair with CLIPSTACK_DATA_DIR so your real history is never shown.
    private func renderSnapshots(into dir: URL) {
        let appearance = ProcessInfo.processInfo.environment["CLIPSTACK_APPEARANCE"] ?? "dark"
        NSApp.appearance = NSAppearance(named: appearance == "light" ? .aqua : .darkAqua)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            PanelController.shared.renderSnapshot(to: dir.appendingPathComponent("popup-\(appearance).png")) {
                SettingsWindow.renderSnapshot(to: dir.appendingPathComponent("settings-\(appearance).png")) {
                    NSApp.terminate(nil)
                }
            }
        }
    }

    /// Registers both global hotkeys; returns the display names of any that failed.
    @discardableResult
    func registerHotKeys() -> [String] {
        var failed: [String] = []
        let popup = Prefs.popupHotKey
        if !HotKeyCenter.shared.register(1, popup, handler: { PanelController.shared.toggle() }) {
            failed.append(popup.display)
        }
        let queue = Prefs.queueHotKey
        if !HotKeyCenter.shared.register(2, queue, handler: { PasteQueue.shared.pasteNext() }) {
            failed.append(queue.display)
        }
        return failed
    }

    // MARK: Menu bar icon

    private func setUpStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        guard let button = statusItem.button else { return }
        let image = NSImage(systemSymbolName: "list.clipboard", accessibilityDescription: "ClipStack")
        image?.isTemplate = true
        button.image = image
        button.toolTip = "ClipStack — click for history, right-click for menu"
        button.target = self
        button.action = #selector(statusClicked(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        statusMenu.delegate = self
        updateStatusIcon()
    }

    @objc private func statusClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let wantsMenu = event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true
        if wantsMenu {
            PanelController.shared.close()
            statusItem.menu = statusMenu
            sender.performClick(nil)
            statusItem.menu = nil
        } else {
            let frame = sender.window.map { $0.convertToScreen(sender.convert(sender.bounds, to: nil)) }
            PanelController.shared.toggle(anchor: frame)
        }
    }

    private func updateStatusIcon() {
        statusItem.button?.appearsDisabled = Prefs.paused
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let store = ClipStore.shared
        let queue = PasteQueue.shared

        let open = ClosureMenuItem("Open History") { [weak self] in
            guard let button = self?.statusItem.button, let window = button.window else { return }
            PanelController.shared.show(anchor: window.convertToScreen(button.convert(button.bounds, to: nil)))
        }
        open.toolTip = Prefs.popupHotKey.display
        menu.addItem(open)

        let recent = store.items.prefix(10)
        if !recent.isEmpty {
            menu.addItem(.separator())
            let header = NSMenuItem(title: "Recent", action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)
            for item in recent {
                var title = item.title.isEmpty ? item.kind.label : item.title
                if title.count > 60 { title = String(title.prefix(60)) + "…" }
                let mi = ClosureMenuItem(title) {
                    Paster.use(item, mode: .normal, target: NSWorkspace.shared.frontmostApplication)
                }
                if let icon = ThumbCache.shared.appIcon(item.sourceBundle)?.copy() as? NSImage {
                    icon.size = NSSize(width: 16, height: 16)
                    mi.image = icon
                }
                menu.addItem(mi)
            }
        }

        menu.addItem(.separator())
        let pause = ClosureMenuItem(Prefs.paused ? "Resume Recording" : "Pause Recording") { [weak self] in
            Prefs.paused.toggle()
            self?.updateStatusIcon()
        }
        menu.addItem(pause)

        let collect = ClosureMenuItem("Collect Copies into Paste Queue") {
            queue.collecting.toggle()
        }
        collect.state = queue.collecting ? .on : .off
        menu.addItem(collect)
        if !queue.ids.isEmpty {
            menu.addItem(ClosureMenuItem("Paste Next from Queue (\(queue.ids.count) left) — \(Prefs.queueHotKey.display)") {
                queue.pasteNext()
            })
            menu.addItem(ClosureMenuItem("Clear Queue") { queue.clear() })
        }

        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem("Settings…", key: ",") { SettingsWindow.show() })
        menu.addItem(ClosureMenuItem("Quit ClipStack", key: "q") { NSApp.terminate(nil) })
    }

    // MARK: Main menu (only visible key equivalents for settings/editor windows)

    private func installMainMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(ClosureMenuItem("Settings…", key: ",") { SettingsWindow.show() })
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        appMenu.addItem(NSMenuItem(title: "Quit ClipStack", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z"))
        let redo = NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(redo)
        edit.addItem(.separator())
        edit.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        edit.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        edit.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        edit.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editItem.submenu = edit
        main.addItem(editItem)

        NSApp.mainMenu = main
    }
}
