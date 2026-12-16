import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct HistoryView: View {
    @ObservedObject private var store = ClipStore.shared
    @ObservedObject private var sync = CloudSync.shared
    @EnvironmentObject private var toast: ToastCenter
    @Environment(\.scenePhase) private var scenePhase

    @State private var query = ""
    @State private var tab: PanelTab = .all
    @State private var showSettings = false
    @State private var detail: ClipItem?
    @State private var editing: ClipItem?
    @State private var newFolderFor: ClipItem?
    @State private var labelFor: ClipItem?
    @State private var labelText = ""
    @State private var labelAfterPin = false
    @State private var clipboardChanged = false
    @State private var editMode: EditMode = .inactive
    /// Why the Pro prompt is showing (a free limit the user just hit); nil hides it.
    @State private var proPrompt: String?
    @ObservedObject private var pro = ProStore.shared

    /// The Pinned list can be arranged by dragging (not while searching).
    private var canReorder: Bool { tab == .pinned && query.isEmpty && visible.count > 1 }

    private var visible: [ClipItem] { Search.filter(Search.items(store.items, in: tab), query) }

    var body: some View {
        NavigationStack {
            List {
                if clipboardChanged && query.isEmpty {
                    ClipboardBanner(onSave: save, onDismiss: dismissBanner)
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                        .listRowSeparator(.hidden)
                }
                ForEach(visible) { item in
                    Button { copy(item) } label: { ClipRow(item: item) }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .leading) {
                            Button { togglePin(item) } label: {
                                Label(item.pinned ? "Unpin" : "Pin", systemImage: item.pinned ? "pin.slash" : "pin")
                            }.tint(.orange)
                            Button { askLabel(item) } label: {
                                Label("Label", systemImage: "tag")
                            }.tint(Color(uiColor: .clipStack))
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) { store.delete(item.id) } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                        .contextMenu { menu(for: item) } preview: { ClipPreview(item: item) }
                }
                .onMove(perform: canReorder ? movePinned : nil)
                if tab == .all && !pro.isUnlocked && store.items.count >= Pro.freeLimit {
                    ProUpsellRow(hidden: Pro.hiddenCount(store.items))
                        .listRowSeparator(.hidden)
                }
            }
            .environment(\.editMode, $editMode)
            .onChange(of: tab) { _, _ in editMode = .inactive }
            .listStyle(.plain)
            .overlay { emptyState }
            .safeAreaInset(edge: .top, spacing: 0) { TabStrip(tab: $tab, folders: store.folders) }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search history")
            .navigationTitle("Carbonpad")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showSettings = true } label: { SyncBadge(status: sync.status) }
                }
                if canReorder || editMode.isEditing {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(editMode.isEditing ? "Done" : "Reorder") {
                            withAnimation { editMode = editMode.isEditing ? .inactive : .active }
                        }
                        .fontWeight(editMode.isEditing ? .semibold : .regular)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    PasteButton(supportedContentTypes: [.image, .url, .plainText]) { providers in
                        Task { await save(providers) }
                    }
                    .labelStyle(.iconOnly)
                    .buttonBorderShape(.circle)
                    .tint(Color(uiColor: .clipStack))
                }
            }
            .refreshable { await sync.syncNow() }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .sheet(item: $detail) { ItemDetailView(item: $0) }
            .sheet(item: $editing) { EditTextView(item: $0) }
            .alert("New Folder", isPresented: Binding(get: { newFolderFor != nil }, set: { if !$0 { newFolderFor = nil } }),
                   actions: { NewFolderAlert(item: newFolderFor) }, message: { Text("The item will be moved into it.") })
            .alert(labelAfterPin ? "Pinned. Add a label?" : (labelFor?.label == nil ? "Add Label" : "Change Label"),
                   isPresented: Binding(get: { labelFor != nil }, set: { if !$0 { labelFor = nil } })) {
                TextField("e.g. AWS staging key", text: $labelText)
                    .textInputAutocapitalization(.sentences)
                Button(labelAfterPin ? "Skip" : "Cancel", role: .cancel) {}
                Button("Save") { if let item = labelFor { store.setLabel(item.id, labelText) } }
            } message: {
                Text("Name it so you know what it is later. Labels sync to your Mac and are searchable.")
            }
            .alert("Unlock Pro", isPresented: Binding(get: { proPrompt != nil }, set: { if !$0 { proPrompt = nil } })) {
                Button(pro.busy ? "Opening App Store…" : "Unlock Pro for \(pro.price ?? "$3.99")") { Task { await pro.purchase() } }
                Button("Not Now", role: .cancel) {}
            } message: {
                Text((proPrompt ?? "") + " One-time purchase, works on your iPhone and Mac.")
            }
            .overlay(alignment: .bottom) {
                if let m = toast.message { ToastView(message: m).padding(.bottom, 24) }
            }
        }
        .onAppear(perform: checkClipboard)
        .onChange(of: scenePhase) { _, phase in if phase == .active { checkClipboard() } }
        .onReceive(NotificationCenter.default.publisher(for: UIPasteboard.changedNotification)) { _ in checkClipboard() }
    }

    @ViewBuilder private var emptyState: some View {
        if visible.isEmpty {
            if !query.isEmpty {
                ContentUnavailableView.search(text: query)
            } else if store.items.isEmpty {
                ContentUnavailableView {
                    Label("Nothing here yet", systemImage: "list.clipboard")
                } description: {
                    Text("Things you copy on your Mac show up here. On the iPhone, tap Paste, share to Carbonpad, or use the Carbonpad keyboard.")
                }
            } else {
                ContentUnavailableView("No items", systemImage: tab == .pinned ? "pin" : "folder",
                                       description: Text(tab == .pinned ? "Swipe right on an item to pin it." : "Long-press an item to move it here."))
            }
        }
    }

    @ViewBuilder private func menu(for item: ClipItem) -> some View {
        Button { copy(item) } label: { Label("Copy", systemImage: "doc.on.doc") }
        if item.kind == .richText {
            Button { copy(item, plain: true) } label: { Label("Copy as Plain Text", systemImage: "textformat") }
        }
        if item.kind.hasText, item.kind != .files {
            Menu {
                ForEach(Array(Transform.groups.enumerated()), id: \.offset) { _, group in
                    Section {
                        ForEach(group) { t in Button(t.rawValue) { transform(item, t) } }
                    }
                }
            } label: { Label("Copy Transformed", systemImage: "wand.and.stars") }
            Button { editing = item } label: { Label("Edit", systemImage: "pencil") }
        }
        Button { detail = item } label: { Label("Show Details", systemImage: "info.circle") }
        if let text = store.fullText(item.id), item.kind != .image {
            ShareLink(item: text) { Label("Share", systemImage: "square.and.arrow.up") }
        } else if let image = ImageCache.shared.fullImage(item) {
            ShareLink(item: Image(uiImage: image), preview: SharePreview(item.title, image: Image(uiImage: image))) {
                Label("Share", systemImage: "square.and.arrow.up")
            }
        }
        Divider()
        Button { togglePin(item) } label: {
            Label(item.pinned ? "Unpin" : "Pin", systemImage: item.pinned ? "pin.slash" : "pin")
        }
        Button { askLabel(item) } label: {
            Label(item.label == nil ? "Add Label…" : "Change Label…", systemImage: "tag")
        }
        if item.label != nil {
            Button { store.setLabel(item.id, nil) } label: { Label("Remove Label", systemImage: "tag.slash") }
        }
        Menu {
            Button { store.setFolder(item.id, nil) } label: {
                if item.folderID == nil { Label("None", systemImage: "checkmark") } else { Text("None") }
            }
            ForEach(store.folders) { f in
                Button { store.setFolder(item.id, f.id) } label: {
                    if item.folderID == f.id { Label(f.name, systemImage: "checkmark") } else { Text(f.name) }
                }
            }
            Divider()
            Button { newFolder(for: item) } label: {
                Label("New Folder…", systemImage: Pro.canCreateFolders ? "folder.badge.plus" : "lock")
            }
        } label: { Label("Move to Folder", systemImage: "folder") }
        Divider()
        Button(role: .destructive) { store.delete(item.id) } label: { Label("Delete", systemImage: "trash") }
    }

    // MARK: Actions

    private func movePinned(from source: IndexSet, to destination: Int) {
        var order = visible
        order.move(fromOffsets: source, toOffset: destination)
        store.setPinnedOrder(order.map(\.id))
    }

    /// Pinning an unlabeled item offers to name it, since pinned things are kept to be found later.
    private func togglePin(_ item: ClipItem) {
        if !item.pinned && !Pro.canPin(pinnedCount: store.items.filter(\.pinned).count) {
            proPrompt = "The free version keeps \(Pro.freePins) pinned items. Pro lets you pin as many as you want."
            return
        }
        store.setPinned(item.id, !item.pinned)
        if !item.pinned && item.label == nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { askLabel(item, afterPin: true) }
        }
    }

    private func newFolder(for item: ClipItem) {
        if Pro.canCreateFolders { newFolderFor = item; return }
        proPrompt = "Folders are part of Pro: sort your items into as many folders as you like. Free keeps \(Pro.freePins) pinned items."
    }

    private func askLabel(_ item: ClipItem, afterPin: Bool = false) {
        labelText = item.label ?? ""
        labelAfterPin = afterPin
        labelFor = item
    }

    private func copy(_ item: ClipItem, plain: Bool = false) {
        if Clipboard.copy(item, plainText: plain) {
            ClipboardWatch.markSeen()
            clipboardChanged = false
            toast.show(plain ? "Copied as plain text" : "Copied")
        }
    }

    private func transform(_ item: ClipItem, _ t: Transform) {
        guard let text = store.fullText(item.id), let result = t.apply(text) else {
            toast.show("Couldn't \(t.rawValue.lowercased())", symbol: "exclamationmark.triangle.fill")
            return
        }
        Clipboard.copy(text: result)
        ClipboardWatch.markSeen()
        store.add(Clipboard.capture(text: result))
        toast.show("Copied")
    }

    private func save(_ providers: [NSItemProvider]) async {
        guard let capture = await Clipboard.capture(from: providers) else {
            toast.show("Nothing to save", symbol: "exclamationmark.triangle.fill")
            return
        }
        store.add(capture)
        ClipboardWatch.markSeen()
        clipboardChanged = false
        tab = .all
        toast.show("Saved", symbol: "tray.and.arrow.down.fill")
    }

    private func dismissBanner() {
        ClipboardWatch.markSeen()
        withAnimation { clipboardChanged = false }
    }

    private func checkClipboard() {
        withAnimation { clipboardChanged = ClipboardWatch.hasNewContent }
    }
}

/// Notices new clipboard content without reading it (reading would show the paste prompt).
enum ClipboardWatch {
    private static let key = "lastSeenChangeCount"

    static var hasNewContent: Bool {
        let pb = UIPasteboard.general
        guard pb.changeCount != SharedDefaults.store.integer(forKey: key) else { return false }
        return pb.hasStrings || pb.hasImages || pb.hasURLs
    }

    static func markSeen() {
        SharedDefaults.store.set(UIPasteboard.general.changeCount, forKey: key)
    }
}

// MARK: - Pieces

struct ClipboardBanner: View {
    let onSave: ([NSItemProvider]) async -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "doc.on.clipboard.fill")
                .font(.title2)
                .foregroundStyle(Color(uiColor: .clipStackTint))
            VStack(alignment: .leading, spacing: 2) {
                Text("New on your clipboard").font(.subheadline.weight(.semibold))
                Text("Save it to Carbonpad and your Mac.").font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            PasteButton(supportedContentTypes: [.image, .url, .plainText]) { providers in
                Task { await onSave(providers) }
            }
            .labelStyle(.titleOnly)
            .buttonBorderShape(.capsule)
            .tint(Color(uiColor: .clipStack))
            Button(action: onDismiss) {
                Image(systemName: "xmark").font(.caption.weight(.bold)).foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .background(Color(uiColor: .clipStack).opacity(0.1), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

struct TabStrip: View {
    @Binding var tab: PanelTab
    let folders: [Folder]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("All", symbol: "clock", .all)
                chip("Pinned", symbol: "pin.fill", .pinned)
                ForEach(folders) { f in chip(f.name, symbol: "folder.fill", .folder(f.id)) }
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
        }
        .background(.bar)
    }

    private func chip(_ title: String, symbol: String, _ value: PanelTab) -> some View {
        let selected = tab == value
        return Button {
            withAnimation(.snappy) { tab = value }
        } label: {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 12).padding(.vertical, 6)
                .foregroundStyle(selected ? .white : .primary)
                .background(selected ? Color(uiColor: .clipStack) : Color(uiColor: .secondarySystemFill), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

struct ClipRow: View {
    let item: ClipItem

    var body: some View {
        HStack(spacing: 12) {
            leading
            VStack(alignment: .leading, spacing: 3) {
                if let label = item.label {
                    HStack(spacing: 6) {
                        Circle().frame(width: 6, height: 6)
                        Text(label).font(.subheadline.weight(.semibold)).lineLimit(1)
                    }
                    .foregroundStyle(Color(uiColor: .clipStackTint))
                }
                Text(item.kind == .image ? item.title : item.preview)
                    .font(item.looksLikeCode ? .system(.subheadline, design: .monospaced) : .subheadline)
                    .lineLimit(item.label == nil ? 3 : 2)
                    .foregroundStyle(.primary)
                HStack(spacing: 4) {
                    Image(systemName: SourceStyle.symbol(for: item))
                    Text(SourceStyle.meta(item))
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            Spacer(minLength: 0)
            if item.pinned {
                Image(systemName: "pin.fill").font(.caption).foregroundStyle(.orange)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    @ViewBuilder private var leading: some View {
        if item.kind == .image, let img = ImageCache.shared.thumbnail(item) {
            Image(uiImage: img).resizable().scaledToFill()
                .frame(width: 52, height: 52)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        } else {
            Image(systemName: item.kind.symbol)
                .font(.body)
                .foregroundStyle(Color(uiColor: .clipStackTint))
                .frame(width: 36, height: 36)
                .background(Color(uiColor: .clipStack).opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }
}

struct ClipPreview: View {
    let item: ClipItem
    var body: some View {
        Group {
            if item.kind == .image, let img = ImageCache.shared.fullImage(item) {
                Image(uiImage: img).resizable().scaledToFit()
            } else {
                Text(ClipStore.shared.fullText(item.id).map { String($0.prefix(4000)) } ?? item.title)
                    .font(item.looksLikeCode ? .system(.footnote, design: .monospaced) : .body)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding()
            }
        }
        .frame(width: 340)
        .frame(maxHeight: 460)
    }
}

struct SyncBadge: View {
    let status: CloudSync.Status
    var body: some View {
        Image(systemName: symbol)
            .symbolEffect(.pulse, isActive: status == .syncing || status == .starting)
            .foregroundStyle(status == .upToDate ? Color(uiColor: .clipStack) : .secondary)
            .accessibilityLabel("Settings — \(status.label)")
    }
    private var symbol: String {
        switch status {
        case .upToDate: return "checkmark.icloud"
        case .syncing, .starting: return "arrow.triangle.2.circlepath.icloud"
        case .off: return "icloud.slash"
        default: return "exclamationmark.icloud"
        }
    }
}

struct NewFolderAlert: View {
    let item: ClipItem?
    @State private var name = ""
    var body: some View {
        TextField("Name", text: $name)
        Button("Cancel", role: .cancel) {}
        Button("Create") {
            let trimmed = name.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, let item, let id = ClipStore.shared.createFolder(trimmed) else { return }
            ClipStore.shared.setFolder(item.id, id)
        }
    }
}

extension ClipItem {
    /// Up to three lines of the item's text, whitespace-collapsed per line.
    var preview: String {
        let lines = snippet.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.prefix(3)
        return lines.isEmpty ? title : lines.joined(separator: "\n")
    }

    var looksLikeCode: Bool {
        guard kind == .text else { return false }
        let t = snippet
        return t.contains("{") && t.contains("}") || t.contains("&&") || t.hasPrefix("$ ") || t.contains("();")
    }
}

/// Shown at the end of "All" once the free history is full.
private struct ProUpsellRow: View {
    let hidden: Int
    @ObservedObject private var pro = ProStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(hidden > 0 ? "\(hidden) older item\(hidden == 1 ? "" : "s") hidden" : "Free history keeps your last \(Pro.freeLimit) items",
                  systemImage: "lock.fill")
                .font(.subheadline.weight(.semibold))
            Text("Unlock unlimited history with Carbonpad Pro for just \(pro.price ?? "$3.99"). One-time purchase, no subscription.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            HStack {
                Button(pro.busy ? "Opening App Store…" : "Unlock Pro") { Task { await pro.purchase() } }
                    .buttonStyle(.borderedProminent)
                    .disabled(pro.busy)
                Spacer()
                Button("Restore") { Task { await pro.restore() } }
                    .font(.footnote)
                    .disabled(pro.busy)
            }
            if let error = pro.lastError {
                Text(error).font(.caption).foregroundStyle(.red)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.accentColor.opacity(0.10)))
        .buttonStyle(.borderless)
    }
}
