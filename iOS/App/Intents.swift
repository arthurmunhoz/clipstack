import AppIntents
import UIKit

/// Copies the most recent ClipStack item (from any device) to the iPhone clipboard.
struct CopyLatestClipIntent: AppIntent {
    static let title: LocalizedStringResource = "Copy Latest Clip"
    static let description = IntentDescription("Puts the newest item in your ClipStack history on the clipboard, including ones synced from your other devices.")

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        CloudSync.shared.start()
        await CloudSync.shared.syncNow()
        ClipStore.shared.reload()
        guard let item = ClipStore.shared.items.first, Clipboard.copy(item) else {
            return .result(value: "", dialog: "Your ClipStack history is empty.")
        }
        ClipboardWatch.markSeen()
        return .result(value: ClipStore.shared.fullText(item.id) ?? item.title, dialog: "Copied “\(item.title)”")
    }
}

/// Adds text to ClipStack (and so to the Mac).
struct AddClipIntent: AppIntent {
    static let title: LocalizedStringResource = "Add to ClipStack"
    static let description = IntentDescription("Saves text to your ClipStack history and syncs it to your other devices.")

    @Parameter(title: "Text", inputOptions: String.IntentInputOptions(multiline: true))
    var text: String

    static var parameterSummary: some ParameterSummary { Summary("Add \(\.$text) to ClipStack") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await Self.save(Clipboard.capture(text: text))
        return .result(dialog: "Saved to ClipStack")
    }

    @MainActor
    static func save(_ capture: Capture) async throws {
        guard let id = ClipStore.shared.add(capture), let item = ClipStore.shared.item(id) else {
            throw IntentError.couldNotSave
        }
        if CloudSync.isEnabled { _ = await CloudSync.shared.uploadNow(itemUUID: item.uuid) }
    }
}

/// Saves whatever is on the iPhone clipboard. Good for Back Tap or a Shortcuts automation.
struct SaveClipboardIntent: AppIntent {
    static let title: LocalizedStringResource = "Save Clipboard to ClipStack"
    static let description = IntentDescription("Saves the current clipboard (text, link or image) to ClipStack and syncs it to your other devices.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let pb = UIPasteboard.general
        let capture: Capture?
        if pb.hasImages, let image = pb.image, let data = image.pngData() {
            capture = Clipboard.capture(imageData: data)
        } else if pb.hasURLs, let url = pb.url {
            capture = Clipboard.capture(text: url.absoluteString)
        } else if let s = pb.string, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            capture = Clipboard.capture(text: s)
        } else {
            capture = nil
        }
        guard let capture else { return .result(dialog: "The clipboard is empty.") }
        try await AddClipIntent.save(capture)
        ClipboardWatch.markSeen()
        return .result(dialog: "Saved to ClipStack")
    }
}

enum IntentError: Error, CustomLocalizedStringResourceConvertible {
    case couldNotSave
    var localizedStringResource: LocalizedStringResource { "ClipStack couldn't save that." }
}

struct ClipStackShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: SaveClipboardIntent(),
                    phrases: ["Save clipboard to \(.applicationName)", "Save to \(.applicationName)"],
                    shortTitle: "Save Clipboard", systemImageName: "doc.on.clipboard")
        AppShortcut(intent: CopyLatestClipIntent(),
                    phrases: ["Copy latest from \(.applicationName)", "Paste my latest clip with \(.applicationName)"],
                    shortTitle: "Copy Latest", systemImageName: "arrow.down.doc")
        AppShortcut(intent: AddClipIntent(),
                    phrases: ["Add to \(.applicationName)"],
                    shortTitle: "Add Text", systemImageName: "plus.square.on.square")
    }
}
