import SwiftUI

struct PanelView: View {
    @ObservedObject var model: PanelModel
    let controller: PanelController
    @ObservedObject private var store = ClipStore.shared
    @ObservedObject private var queue = PasteQueue.shared

    var body: some View {
        VStack(spacing: 0) {
            header
            TabStrip(model: model, controller: controller, folders: store.folders)
            Divider()
            HStack(spacing: 0) {
                ItemList(model: model, controller: controller, folders: store.folders)
                    .frame(width: 360)
                Divider()
                PreviewPane(model: model)
            }
            Divider()
            footer
        }
        .background(VisualEffectBackground().ignoresSafeArea())
        .ignoresSafeArea()
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .font(.system(size: 15))
            SearchField(text: $model.query, model: model)
                .frame(height: 24)
            if queue.collecting || !queue.ids.isEmpty {
                Label("\(queue.ids.count) queued", systemImage: "list.number")
                    .font(.caption)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(Color.accentColor.opacity(0.18)))
                    .help("Paste queue: press \(Prefs.queueHotKey.display) to paste the next item")
            }
            if Prefs.paused {
                Label("Paused", systemImage: "pause.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 14)
        .padding(.bottom, 8)
    }

    private var footer: some View {
        HStack(spacing: 14) {
            hint("↩", "Paste")
            hint("⇧↩", "Plain")
            hint("⌘↩", "Copy")
            hint("⌘T", "Transform")
            hint("⌘P", "Pin")
            hint("⌘E", "Edit")
            hint("⌘L", "Label")
            hint("⌘K", "Queue")
            hint("⌘⌫", "Delete")
            hint("⇥", "Tabs")
            Spacer(minLength: 0)
            Text("\(model.results.count) items")
                .foregroundStyle(.tertiary)
        }
        .font(.system(size: 11))
        .lineLimit(1)
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
    }

    private func hint(_ key: String, _ label: String) -> some View {
        HStack(spacing: 3) {
            Text(key).fontWeight(.semibold).foregroundStyle(.secondary)
            Text(label).foregroundStyle(.tertiary)
        }
    }
}

// MARK: - Tabs

private struct TabStrip: View {
    @ObservedObject var model: PanelModel
    let controller: PanelController
    let folders: [Folder]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                tab("All", systemImage: "clock", .all)
                tab("Pinned", systemImage: "pin", .pinned)
                ForEach(folders) { folder in
                    tab(folder.name, systemImage: "folder", .folder(folder.id))
                        .contextMenu {
                            Button("Rename…") { controller.renameFolder(folder) }
                            Button("Delete Folder (keep items in history)", role: .destructive) {
                                controller.deleteFolder(folder)
                            }
                        }
                }
                Button { controller.moveToNewFolder(nil) } label: {
                    Image(systemName: "plus").frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help(Pro.canCreateFolders ? "New folder" : "New folder (Pro)")
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
        }
    }

    private func tab(_ title: String, systemImage: String, _ value: PanelTab) -> some View {
        let selected = model.tab == value
        return Button { model.tab = value } label: {
            Label(title, systemImage: systemImage)
                .font(.system(size: 12, weight: selected ? .semibold : .regular))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule().fill(selected ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.05)))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - List

private struct ItemList: View {
    @ObservedObject var model: PanelModel
    let controller: PanelController
    let folders: [Folder]
    @ObservedObject private var store = ClipStore.shared
    @ObservedObject private var pro = ProStore.shared

    var body: some View {
        if model.results.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: model.query.isEmpty ? "clipboard" : "magnifyingglass")
                    .font(.system(size: 28))
                    .foregroundStyle(.tertiary)
                Text(emptyMessage)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(model.results.enumerated()), id: \.element.id) { index, item in
                            ClipRow(item: item, index: index, selected: item.id == model.selectedID)
                                .id(item.id)
                                .onTapGesture(count: 2) { controller.use(item, mode: .normal) }
                                .simultaneousGesture(TapGesture().onEnded { model.selectedID = item.id })
                                .contextMenu { RowMenu(item: item, controller: controller, folders: folders) }
                        }
                        if model.tab == .all && !pro.isUnlocked && store.items.count >= Pro.freeLimit {
                            ProUpsellRow(hidden: Pro.hiddenCount(store.items))
                                .padding(.top, 6)
                        }
                    }
                    .padding(6)
                }
                .onChange(of: model.selectedID) { _, id in
                    if let id { proxy.scrollTo(id) }
                }
            }
        }
    }

    private var emptyMessage: String {
        if !model.query.isEmpty { return "No matches" }
        switch model.tab {
        case .all: return "Nothing copied yet.\nCopy something and it shows up here."
        case .pinned: return "No pinned items.\nPress ⌘P on an item to pin it."
        case .folder: return "This folder is empty.\nRight-click an item → Move to Folder."
        }
    }
}

private struct RowMenu: View {
    let item: ClipItem
    let controller: PanelController
    let folders: [Folder]

    var body: some View {
        Button("Paste") { controller.use(item, mode: .normal) }
        if item.kind.hasText {
            Button("Paste as Plain Text") { controller.use(item, mode: .plainText) }
        }
        Button("Copy (don't paste)") { controller.use(item, mode: .normal, paste: false) }
        if item.kind.hasText {
            Menu("Paste Transformed") {
                ForEach(Array(Transform.groups.enumerated()), id: \.offset) { i, group in
                    if i > 0 { Divider() }
                    ForEach(group) { t in
                        Button(t.rawValue) { controller.use(item, mode: .transformed(t)) }
                    }
                }
            }
            Button("Edit…") { controller.edit(item) }
        }
        Divider()
        Button(item.pinned ? "Unpin" : "Pin") { controller.togglePin(item) }
        Button(item.label == nil ? "Add Label…" : "Change Label…") { controller.editLabel(item) }
        if item.label != nil {
            Button("Remove Label") { controller.removeLabel(item) }
        }
        Menu("Move to Folder") {
            Button("None (history)") { controller.move(item, to: nil) }
            if !folders.isEmpty { Divider() }
            ForEach(folders) { f in
                Button(f.name) { controller.move(item, to: f.id) }
            }
            Divider()
            Button(Pro.canCreateFolders ? "New Folder…" : "New Folder… (Pro)") { controller.moveToNewFolder(item) }
        }
        Button("Add to Paste Queue") { controller.addToQueue(item) }
        Divider()
        Button("Delete", role: .destructive) { controller.delete(item) }
    }
}

/// A user label in front of the item: a small dot and the name, in the accent color.
struct LabelTag: View {
    let text: String
    var body: some View {
        HStack(spacing: 5) {
            Circle().frame(width: 5, height: 5)
            Text(text).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.tail)
        }
        .foregroundStyle(Color(red: 0.55, green: 0.45, blue: 1.0))
    }
}

private let relativeFormatter: RelativeDateTimeFormatter = {
    let f = RelativeDateTimeFormatter()
    f.unitsStyle = .abbreviated
    return f
}()

private struct ClipRow: View {
    let item: ClipItem
    let index: Int
    let selected: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            icon
            VStack(alignment: .leading, spacing: 3) {
                if item.kind == .image, let thumb = ThumbCache.shared.thumbnail(item) {
                    Image(nsImage: thumb)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 220, maxHeight: 54, alignment: .leading)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }
                if let label = item.label { LabelTag(text: label) }
                Text(item.title.isEmpty ? " " : item.title)
                    .font(.system(size: 13))
                    .foregroundStyle(item.label == nil ? .primary : .secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(meta)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if item.pinned {
                Image(systemName: "pin.fill").font(.system(size: 10)).foregroundStyle(.orange)
            }
            if item.folderID != nil {
                Image(systemName: "folder.fill").font(.system(size: 10)).foregroundStyle(.secondary)
            }
            if index < 9 {
                Text("⌘\(index + 1)")
                    .font(.system(size: 10.5, design: .rounded))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 7)
                .fill(selected ? Color.accentColor.opacity(0.28) : Color.clear)
        )
        .contentShape(Rectangle())
    }

    @ViewBuilder private var icon: some View {
        if item.isFromiPhone {
            Image(systemName: "iphone")
                .font(.system(size: 15))
                .frame(width: 20, height: 20)
                .foregroundStyle(.secondary)
        } else if let appIcon = ThumbCache.shared.appIcon(item.sourceBundle) {
            Image(nsImage: appIcon).resizable().frame(width: 20, height: 20)
        } else {
            Image(systemName: item.kind.symbol)
                .frame(width: 20, height: 20)
                .foregroundStyle(.secondary)
        }
    }

    private var meta: String {
        let age = Date().timeIntervalSince(item.lastUsed)
        var parts = [age < 10 ? "just now" : relativeFormatter.localizedString(for: item.lastUsed, relativeTo: Date())]
        if let s = item.sourceName { parts.append(s) }
        if item.kind == .text || item.kind == .richText, item.lineCount > 1 { parts.append("\(item.lineCount) lines") }
        if item.kind == .richText { parts.append("rich") }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Preview

private struct PreviewPane: View {
    @ObservedObject var model: PanelModel
    @ObservedObject private var store = ClipStore.shared

    var body: some View {
        if let item = model.selectedItem {
            VStack(alignment: .leading, spacing: 0) {
                ScrollView([.vertical]) {
                    content(item)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .padding(12)
                }
                Divider()
                details(item)
                    .padding(12)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder private func content(_ item: ClipItem) -> some View {
        switch item.kind {
        case .image:
            if let img = model.previewImage {
                Image(nsImage: img)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 320)
            }
        case .files:
            VStack(alignment: .leading, spacing: 6) {
                ForEach((model.previewText ?? "").components(separatedBy: "\n"), id: \.self) { path in
                    HStack(spacing: 6) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                            .resizable().frame(width: 18, height: 18)
                        Text(path).font(.system(size: 12)).textSelection(.enabled).lineLimit(2)
                    }
                }
            }
        default:
            Text(model.previewText ?? item.title)
                .font(.system(size: 12, design: .monospaced))
                .textSelection(.enabled)
        }
    }

    private func details(_ item: ClipItem) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 3) {
            if let l = item.label { row("Label", l) }
            row("Type", item.kind.label)
            if let s = item.sourceName { row("From", s) }
            row("Copied", item.created.formatted(date: .abbreviated, time: .shortened))
            row("Last used", item.lastUsed.formatted(date: .abbreviated, time: .shortened))
            row("Used", "\(item.useCount)×")
            row("Size", ByteCountFormatter.string(fromByteCount: Int64(item.size), countStyle: .file))
            if let f = item.folderID, let folder = store.folders.first(where: { $0.id == f }) {
                row("Folder", folder.name)
            }
        }
        .font(.system(size: 11))
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            Text(value).lineLimit(1)
        }
    }
}

// MARK: - Pro

/// Shown at the end of "All" once the free history is full.
private struct ProUpsellRow: View {
    let hidden: Int
    @ObservedObject private var pro = ProStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "lock.fill").foregroundStyle(Color.accentColor)
                Text(hidden > 0 ? "\(hidden) older item\(hidden == 1 ? "" : "s") hidden" : "Free history keeps your last \(Pro.freeLimit) items")
                    .font(.system(size: 12, weight: .semibold))
            }
            Text("Unlock unlimited history with Carbonpad Pro for just \(pro.price ?? "$3.99"). One-time purchase, no subscription.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button {
                    Task { await pro.purchase() }
                } label: {
                    Text(pro.busy ? "Opening App Store…" : "Unlock Pro").frame(minWidth: 90)
                }
                .buttonStyle(.borderedProminent)
                .disabled(pro.busy)
                Button("Restore Purchase") { Task { await pro.restore() } }
                    .buttonStyle(.link)
                    .font(.system(size: 11))
                    .disabled(pro.busy)
            }
            if let error = pro.lastError {
                Text(error).font(.system(size: 11)).foregroundStyle(.red)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor.opacity(0.35)))
    }
}
