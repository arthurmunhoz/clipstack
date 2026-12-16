import SwiftUI
import UIKit

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = ClipStore.shared
    @ObservedObject private var sync = CloudSync.shared
    @ObservedObject private var pro = ProStore.shared
    @AppStorage("historyLimit", store: SharedDefaults.store) private var historyLimit = 1000
    @State private var syncEnabled = CloudSync.isEnabled
    @State private var confirmClear = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle(isOn: $syncEnabled) { Label("Sync with iCloud", systemImage: "icloud") }
                    if syncEnabled {
                        HStack {
                            SyncBadge(status: sync.status)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(sync.status.label)
                                if let last = sync.lastSync {
                                    Text("Last synced \(SourceStyle.age(last))").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Button("Sync Now") { Task { await sync.syncNow() } }
                                .buttonStyle(.bordered)
                        }
                    }
                } header: { Text("iCloud") } footer: {
                    Text("Your history syncs through your private iCloud with Carbonpad on your Mac, in both directions. Only you can see it.")
                }

                Section {
                    if pro.isUnlocked {
                        Label("Carbonpad Pro is unlocked. Thank you!", systemImage: "checkmark.seal.fill")
                            .foregroundStyle(.green)
                    } else {
                        Text("The free version keeps your last \(Pro.freeLimit) items and \(Pro.freePins) pinned items. Pro unlocks unlimited history, unlimited pins and folders on your iPhone and Mac for \(pro.price ?? "$3.99"), one time. No subscription.")
                            .font(.subheadline)
                        Button(pro.busy ? "Opening App Store…" : "Unlock Pro") { Task { await pro.purchase() } }
                            .disabled(pro.busy)
                        Button("Restore Purchase") { Task { await pro.restore() } }
                            .disabled(pro.busy)
                    }
                } header: { Text("Carbonpad Pro") }

                Section {
                    Step(n: 1, text: "Open **Settings → General → Keyboard → Keyboards**.")
                    Step(n: 2, text: "Tap **Add New Keyboard…** and choose **Carbonpad**.")
                    Step(n: 3, text: "Tap **Carbonpad** and turn on **Allow Full Access**, so it can read your history.")
                    Step(n: 4, text: "In any app, hold 🌐 and pick Carbonpad. Tap an item to type it.")
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    } label: { Label("Open Settings", systemImage: "gear") }
                } header: { Text("Carbonpad keyboard") } footer: {
                    Text("Full Access is only used to read your Carbonpad history on this iPhone. The keyboard never records what you type.")
                }

                Section {
                    Label("Tap **Paste** in Carbonpad to save what you copied.", systemImage: "doc.on.clipboard")
                    Label("In any app, **Share → Carbonpad** saves text, links and images.", systemImage: "square.and.arrow.up")
                    Label("Shortcuts: **Save Clipboard to Carbonpad** can run from Back Tap or an automation.", systemImage: "square.2.layers.3d")
                } header: { Text("Saving on iPhone") } footer: {
                    Text("iOS doesn't let apps watch the clipboard in the background, so on the iPhone you choose what to save.")
                }
                .font(.subheadline)

                Section {
                    Picker("Keep history of", selection: $historyLimit) {
                        ForEach([200, 500, 1000, 2000, 5000], id: \.self) { Text("\($0) items").tag($0) }
                    }
                    LabeledContent("Stored items", value: "\(store.items.count)")
                    Button("Clear History…", role: .destructive) { confirmClear = true }
                } header: { Text("History") } footer: {
                    Text("Pinned items and items in folders are always kept. Clearing also removes the items from your Mac.")
                }

                Section {
                    LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")
                } footer: {
                    VStack(spacing: 6) {
                        Text("Carbonpad · Blue Devils")
                        Text("Keyboard word lists: FrequencyWords by Hermit Dave (CC BY-SA 4.0); word pairs from Tatoeba (CC BY 2.0 FR); emoji keywords from Unicode CLDR (Unicode License v3)")
                            .font(.caption2)
                    }
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity).padding(.top, 8)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onChange(of: syncEnabled) { _, on in sync.setEnabled(on) }
            .onChange(of: historyLimit) { _, _ in store.applyHistoryLimit() }
            .confirmationDialog("Clear clipboard history?", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("Clear History", role: .destructive) { store.clearHistory() }
            } message: {
                Text("Pinned items and items in folders are kept. This also clears it on your Mac and can't be undone.")
            }
        }
    }
}

private struct Step: View {
    let n: Int
    let text: LocalizedStringKey
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(n)")
                .font(.caption.weight(.bold)).foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(Color(uiColor: .clipStack), in: Circle())
            Text(text).font(.subheadline)
        }
    }
}
