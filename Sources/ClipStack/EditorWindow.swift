import AppKit
import SwiftUI

/// Simple editor for changing a text item before (optionally) pasting it.
enum EditorWindow {
    private static var window: NSWindow?

    static func show(text: String, onSave: @escaping (_ text: String, _ pasteNow: Bool) -> Void) {
        window?.close()
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 380),
                         styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        w.title = "Edit Item"
        w.isReleasedWhenClosed = false
        w.level = .floating
        w.contentView = NSHostingView(rootView: EditorView(text: text, finish: { result, pasteNow in
            w.close()
            if let result { onSave(result, pasteNow) }
        }))
        w.center()
        window = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }
}

private struct EditorView: View {
    @State var text: String
    let finish: (_ text: String?, _ pasteNow: Bool) -> Void

    var body: some View {
        VStack(spacing: 10) {
            TextEditor(text: $text)
                .font(.system(size: 13, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
            HStack {
                Text("\(text.count) characters").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { finish(nil, false) }
                    .keyboardShortcut(.cancelAction)
                Button("Save") { finish(text, false) }
                    .keyboardShortcut("s")
                Button("Save & Paste") { finish(text, true) }
                    .keyboardShortcut(.return, modifiers: .command)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(14)
        .frame(minWidth: 420, minHeight: 260)
    }
}
