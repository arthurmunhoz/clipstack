import AppKit
import Carbon.HIToolbox

enum PasteMode {
    case normal, plainText, transformed(Transform)
}

/// Writes items back to the clipboard and sends ⌘V to the app the user was working in.
enum Paster {
    static var hasAccessibility: Bool { AXIsProcessTrusted() }

    static func requestAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    static func write(_ reps: [PasteboardItemReps]) {
        let pb = NSPasteboard.general
        pb.clearContents()
        let items: [NSPasteboardItem] = reps.map { itemReps in
            let item = NSPasteboardItem()
            for rep in itemReps {
                item.setData(rep.data, forType: NSPasteboard.PasteboardType(rep.type))
            }
            return item
        }
        pb.writeObjects(items)
        ClipboardMonitor.shared.ignoreCurrentContents()
    }

    static func write(text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        ClipboardMonitor.shared.ignoreCurrentContents()
    }

    /// Puts `item` on the clipboard and optionally pastes it into `target`.
    static func use(_ item: ClipItem, mode: PasteMode, target: NSRunningApplication?, paste: Bool = Prefs.pasteDirectly) {
        let store = ClipStore.shared
        switch mode {
        case .normal:
            let reps = store.reps(for: item.id)
            guard !reps.isEmpty else { NSSound.beep(); return }
            write(reps)
            store.touch(item.id)
        case .plainText:
            guard let text = store.fullText(item.id) else {
                use(item, mode: .normal, target: target, paste: paste)
                return
            }
            write(text: text)
            store.touch(item.id)
        case .transformed(let transform):
            guard let text = store.fullText(item.id), let out = transform.apply(text) else {
                NSSound.beep()
                return
            }
            write(text: out)
            store.add(ClipboardMonitor.textCapture(out, sourceBundle: item.sourceBundle, sourceName: item.sourceName))
        }
        if paste { pasteIntoFrontApp(target) }
    }

    static func pasteIntoFrontApp(_ target: NSRunningApplication?) {
        guard hasAccessibility else {
            // The item is already on the clipboard; explain instead of re-prompting every time.
            Toast.show("Copied — press ⌘V to paste",
                       detail: "Turn on ClipStack in Accessibility settings to paste automatically. Click here.") {
                openAccessibilitySettings()
            }
            return
        }
        var delay = 0.05
        if let target, target.processIdentifier != NSRunningApplication.current.processIdentifier,
           NSWorkspace.shared.frontmostApplication?.processIdentifier != target.processIdentifier {
            target.activate()
            delay = 0.2
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { pressCommandV() }
    }

    private static func pressCommandV() {
        let source = CGEventSource(stateID: .combinedSessionState)
        let key = CGKeyCode(kVK_ANSI_V)
        let down = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cgAnnotatedSessionEventTap)
        up?.post(tap: .cgAnnotatedSessionEventTap)
    }
}
