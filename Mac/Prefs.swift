import Foundation

/// UserDefaults-backed settings. SwiftUI views use @AppStorage with the same keys.
enum Prefs {
    private static let d = UserDefaults.standard

    /// Settings from builds before the app id changed (local.clipstack.app → com.bluedevils.clipstack).
    static func migrateFromOldBundleID() {
        guard !d.bool(forKey: "migratedOldPrefs") else { return }
        d.set(true, forKey: "migratedOldPrefs")
        guard let old = UserDefaults(suiteName: "local.clipstack.app") else { return }
        for key in ["historyLimit", "ignoreConcealed", "pasteDirectly", "paused", "panelPosition", "excludedApps",
                    "didOnboard", "popupHotKey", "queueHotKey", "panelSize"] {
            if let value = old.object(forKey: key) { d.set(value, forKey: key) }
        }
    }

    static func registerDefaults() {
        d.register(defaults: [
            "historyLimit": 1000,
            "ignoreConcealed": true,
            "pasteDirectly": true,
            "paused": false,
            "panelPosition": "cursor",
            "excludedApps": ["com.apple.keychainaccess", "com.apple.Passwords"],
        ])
    }

    static var historyLimit: Int { d.integer(forKey: "historyLimit") }
    static var ignoreConcealed: Bool { d.bool(forKey: "ignoreConcealed") }
    static var pasteDirectly: Bool { d.bool(forKey: "pasteDirectly") }
    static var panelPosition: String { d.string(forKey: "panelPosition") ?? "cursor" }

    static var paused: Bool {
        get { d.bool(forKey: "paused") }
        set { d.set(newValue, forKey: "paused") }
    }

    static var excludedApps: [String] {
        get { d.stringArray(forKey: "excludedApps") ?? [] }
        set { d.set(newValue, forKey: "excludedApps") }
    }

    static var didOnboard: Bool {
        get { d.bool(forKey: "didOnboard") }
        set { d.set(newValue, forKey: "didOnboard") }
    }

    static var popupHotKey: HotKey {
        get { hotKey("popupHotKey") ?? .defaultPopup }
        set { setHotKey(newValue, "popupHotKey") }
    }

    static var queueHotKey: HotKey {
        get { hotKey("queueHotKey") ?? .defaultQueue }
        set { setHotKey(newValue, "queueHotKey") }
    }

    static var panelSize: NSSize? {
        get {
            guard let s = d.string(forKey: "panelSize") else { return nil }
            let size = NSSizeFromString(s)
            return size.width > 100 ? size : nil
        }
        set { d.set(newValue.map { NSStringFromSize($0) }, forKey: "panelSize") }
    }

    private static func hotKey(_ key: String) -> HotKey? {
        guard let data = d.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(HotKey.self, from: data)
    }

    private static func setHotKey(_ hk: HotKey, _ key: String) {
        d.set(try? JSONEncoder().encode(hk), forKey: key)
    }
}
