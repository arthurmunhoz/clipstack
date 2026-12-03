import SwiftUI
import UIKit

struct ItemDetailView: View {
    let item: ClipItem
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var toast: ToastCenter

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    content
                    VStack(spacing: 0) {
                        if let l = item.label { row("Label", l) }
                        row("Type", item.kind.label)
                        row("From", item.sourceName ?? "Unknown", symbol: SourceStyle.symbol(for: item))
                        row("Copied", item.created.formatted(date: .abbreviated, time: .shortened))
                        row("Last used", SourceStyle.age(item.lastUsed))
                        row("Times used", "\(item.useCount)")
                        row("Size", ByteCountFormatter.string(fromByteCount: Int64(item.size), countStyle: .file))
                    }
                    .background(Color(uiColor: .secondarySystemGroupedBackground),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .padding()
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle(item.label ?? item.kind.label)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        if Clipboard.copy(item) { ClipboardWatch.markSeen(); toast.show("Copied"); dismiss() }
                    } label: { Label("Copy", systemImage: "doc.on.doc") }
                }
            }
        }
    }

    @ViewBuilder private var content: some View {
        if item.kind == .image, let img = ImageCache.shared.fullImage(item) {
            Image(uiImage: img).resizable().scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        } else {
            Text(ClipStore.shared.fullText(item.id) ?? item.title)
                .font(item.looksLikeCode ? .system(.callout, design: .monospaced) : .body)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
                .background(Color(uiColor: .secondarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private func row(_ label: String, _ value: String, symbol: String? = nil) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            if let symbol { Image(systemName: symbol).foregroundStyle(.secondary) }
            Text(value)
        }
        .font(.subheadline)
        .padding(.horizontal, 14).padding(.vertical, 11)
    }
}

struct EditTextView: View {
    let item: ClipItem
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var toast: ToastCenter
    @State private var text = ""

    var body: some View {
        NavigationStack {
            TextEditor(text: $text)
                .font(item.looksLikeCode ? .system(.body, design: .monospaced) : .body)
                .padding(.horizontal, 8)
                .navigationTitle("Edit")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            ClipStore.shared.updateText(item.id, text)
                            toast.show("Saved", symbol: "checkmark.circle.fill")
                            dismiss()
                        }
                        .disabled(text.isEmpty)
                    }
                }
        }
        .onAppear { text = ClipStore.shared.fullText(item.id) ?? "" }
    }
}
