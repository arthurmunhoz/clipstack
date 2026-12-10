import AppKit
import Carbon.HIToolbox
import ServiceManagement
import SwiftUI

enum SettingsWindow {
    private static var window: NSWindow?

    /// Lays Settings out invisibly and writes it to a PNG (used for README screenshots).
    static func renderSnapshot(to url: URL, completion: @escaping () -> Void) {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 900),
                         styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: SettingsView())
        w.alphaValue = 0
        w.orderFrontRegardless()
        window = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            if let view = w.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: url)
            }
            completion()
        }
    }

    static func show() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 640),
                             styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            w.title = "ClipStack Settings"
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: SettingsView())
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

struct SettingsView: View {
    @AppStorage("historyLimit") private var historyLimit = 1000
    @AppStorage("ignoreConcealed") private var ignoreConcealed = true
    @AppStorage("pasteDirectly") private var pasteDirectly = true
    @AppStorage("panelPosition") private var panelPosition = "cursor"

    @State private var popupKey = Prefs.popupHotKey
    @State private var queueKey = Prefs.queueHotKey
    @State private var hotKeyWarning: String?
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?
    @State private var excluded = Prefs.excludedApps
    // Screenshot mode runs from the shell, where the permission check reflects the shell, not ClipStack.
    private static let snapshotMode = ProcessInfo.processInfo.environment["CLIPSTACK_SNAPSHOT_DIR"] != nil
    @State private var axTrusted = AXIsProcessTrusted() || SettingsView.snapshotMode
    @State private var confirmClear = false
    @ObservedObject private var store = ClipStore.shared
    @ObservedObject private var sync = CloudSync.shared
    @ObservedObject private var pro = ProStore.shared
    @State private var syncEnabled = CloudSync.isEnabled

    private let ticker = Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            Section {
                HStack {
                    Image(systemName: axTrusted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(axTrusted ? .green : .orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(axTrusted ? "Accessibility access granted" : "Accessibility access needed")
                        Text("Lets ClipStack press ⌘V for you after you pick an item.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !axTrusted {
                        Button("Grant…") {
                            Paster.requestAccessibility()
                            Paster.openAccessibilitySettings()
                        }
                    }
                }
            } header: { Text("Permissions") }

            Section {
                SyncOffer()
                if pro.canSync {
                Toggle("Sync history with iCloud", isOn: $syncEnabled)
                if syncEnabled {
                    HStack {
                        Image(systemName: syncIcon)
                            .foregroundStyle(sync.status == .upToDate ? .green : .secondary)
                        Text(sync.status.label)
                        if let last = sync.lastSync, sync.status == .upToDate {
                            Text("· \(last.formatted(date: .omitted, time: .shortened))")
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Sync Now") { Task { await CloudSync.shared.syncNow() } }
                    }
                }
                }
                if pro.canSync {
                Text("Your history syncs through your private iCloud with the ClipStack iPhone app. "
                     + "Passwords and excluded apps are never recorded, so they never leave this Mac.")
                    .font(.caption).foregroundStyle(.secondary)
                }
            } header: { Text("iCloud") }

            Section {
                LabeledContent("Open history") { HotKeyRecorder(hotKey: $popupKey) }
                LabeledContent("Paste next from queue") { HotKeyRecorder(hotKey: $queueKey) }
                if let hotKeyWarning {
                    Text(hotKeyWarning).font(.caption).foregroundStyle(.orange)
                }
                Text("Click the menu bar icon to open history. Right-click it for the menu.")
                    .font(.caption).foregroundStyle(.secondary)
            } header: { Text("Shortcuts") }

            Section {
                Toggle("Paste immediately after choosing an item", isOn: $pasteDirectly)
                Picker("Open hotkey popup at", selection: $panelPosition) {
                    Text("Mouse pointer").tag("cursor")
                    Text("Center of screen").tag("center")
                }
                Picker("Keep history of", selection: $historyLimit) {
                    ForEach([200, 500, 1000, 2000, 5000, 10000], id: \.self) { Text("\($0) items").tag($0) }
                }
                Toggle("Launch at login", isOn: $launchAtLogin)
                if let loginError {
                    Text(loginError).font(.caption).foregroundStyle(.orange)
                }
            } header: { Text("Behavior") }

            Section {
                Toggle("Skip passwords and other private copies", isOn: $ignoreConcealed)
                Text("Password managers mark copied passwords as private; ClipStack won't record them.")
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(excluded, id: \.self) { bundleID in
                    HStack {
                        if let icon = ThumbCache.shared.appIcon(bundleID) {
                            Image(nsImage: icon).resizable().frame(width: 18, height: 18)
                        }
                        Text(appName(bundleID))
                        Text(bundleID).font(.caption).foregroundStyle(.tertiary)
                        Spacer()
                        Button {
                            excluded.removeAll { $0 == bundleID }
                        } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                    }
                }
                HStack {
                    Menu("Add Running App") {
                        ForEach(runningApps(), id: \.bundleIdentifier) { app in
                            Button(app.localizedName ?? app.bundleIdentifier ?? "?") {
                                if let b = app.bundleIdentifier, !excluded.contains(b) { excluded.append(b) }
                            }
                        }
                    }
                    Button("Choose App…") { chooseApp() }
                }
            } header: { Text("Never record copies from") }

            Section {
                if pro.isUnlocked {
                    Label("ClipStack Pro is unlocked. Thank you!", systemImage: "checkmark.seal.fill")
                        .foregroundStyle(.green)
                } else {
                    Text("The free version shows your last \(Pro.freeLimit) items and syncs with your iPhone during a \(Pro.trialDays)-day trial. Pro unlocks unlimited history and iCloud sync on your Mac and iPhone for \(pro.price ?? "$3.99"), one time.")
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button(pro.busy ? "Opening App Store…" : "Unlock Pro") { Task { await pro.purchase() } }
                            .buttonStyle(.borderedProminent)
                            .disabled(pro.busy)
                        Spacer()
                        Button("Restore Purchase") { Task { await pro.restore() } }
                            .disabled(pro.busy)
                    }
                    if let error = pro.lastError {
                        Text(error).font(.caption).foregroundStyle(.red)
                    }
                }
            } header: { Text("ClipStack Pro") }

            Section {
                LabeledContent("Stored items", value: "\(store.items.count)")
                HStack {
                    Button("Show Data in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([store.dataDirectory])
                    }
                    Spacer()
                    Button("Clear History…", role: .destructive) { confirmClear = true }
                }
            } header: { Text("Data") } footer: {
                Text("Clearing keeps pinned items and items in folders.").font(.caption)
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 480, minHeight: 560)
        .onReceive(ticker) { _ in axTrusted = AXIsProcessTrusted() || SettingsView.snapshotMode }
        .onChange(of: popupKey) { _, new in
            Prefs.popupHotKey = new
            applyHotKeys()
        }
        .onChange(of: queueKey) { _, new in
            Prefs.queueHotKey = new
            applyHotKeys()
        }
        .onChange(of: historyLimit) { _, _ in store.applyHistoryLimit() }
        .onChange(of: syncEnabled) { _, on in CloudSync.shared.setEnabled(on) }
        .onChange(of: excluded) { _, new in Prefs.excludedApps = new }
        .onChange(of: launchAtLogin) { _, on in
            do {
                if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                loginError = nil
            } catch {
                loginError = "Couldn't change login item: \(error.localizedDescription)"
            }
        }
        .confirmationDialog("Clear clipboard history?", isPresented: $confirmClear) {
            Button("Clear History", role: .destructive) { store.clearHistory() }
        } message: {
            Text("Pinned items and items in folders are kept. This can't be undone.")
        }
    }

    private var syncIcon: String {
        switch sync.status {
        case .upToDate: return "checkmark.icloud.fill"
        case .syncing, .starting: return "arrow.triangle.2.circlepath.icloud"
        case .off: return "icloud.slash"
        case .locked: return "lock.icloud"
        default: return "exclamationmark.icloud"
        }
    }

    private func applyHotKeys() {
        let failed = AppDelegate.shared?.registerHotKeys() ?? []
        hotKeyWarning = failed.isEmpty ? nil : "Couldn't register \(failed.joined(separator: ", ")) — another app may be using it."
    }

    private func appName(_ bundleID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return bundleID }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    private func runningApps() -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != nil }
            .sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            if let b = Bundle(url: url)?.bundleIdentifier, !excluded.contains(b) { excluded.append(b) }
        }
    }
}

/// Click, then press the shortcut you want. Esc cancels.
struct HotKeyRecorder: View {
    @Binding var hotKey: HotKey
    @State private var recording = false
    @StateObject private var box = MonitorBox()

    var body: some View {
        Button(action: { recording ? stop() : start() }) {
            Text(recording ? "Press shortcut…" : hotKey.display)
                .frame(minWidth: 110)
                .foregroundStyle(recording ? Color.accentColor : Color.primary)
        }
    }

    private func start() {
        recording = true
        HotKeyCenter.shared.unregisterAll()
        box.monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if Int(event.keyCode) == kVK_Escape {
                stop()
            } else if let hk = HotKey(event: event) {
                hotKey = hk
                stop()
            } else {
                NSSound.beep()
            }
            return nil
        }
    }

    private func stop() {
        recording = false
        if let m = box.monitor { NSEvent.removeMonitor(m) }
        box.monitor = nil
        AppDelegate.shared?.registerHotKeys()
    }

    final class MonitorBox: ObservableObject {
        var monitor: Any?
    }
}
