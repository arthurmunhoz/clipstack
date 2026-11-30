<div align="center">

<img src="docs/icon.png" width="128" height="128" alt="ClipStack icon">

# ClipStack

**A fast, native clipboard manager for macOS.**<br>
Every copy is saved and searchable, and pastes straight back into the app you're using.

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-000000?logo=apple&logoColor=white)
![Swift](https://img.shields.io/badge/Swift-5.10%2B-F05138?logo=swift&logoColor=white)
![SwiftUI + AppKit](https://img.shields.io/badge/UI-SwiftUI%20%2B%20AppKit-0A84FF)
![No dependencies](https://img.shields.io/badge/dependencies-none-34C759)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/popup-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/popup-light.png">
  <img src="docs/popup-light.png" width="820" alt="ClipStack history popup: searchable list of copied items with a preview pane">
</picture>

</div>

---

## Highlights

|  |  |
| --- | --- |
| ⚡️ **Instant** | Native Swift app with no Electron and no dependencies. It starts immediately and uses very little memory. |
| 🔎 **Search everything** | Type to filter by text or by the app you copied from. If nothing matches, it falls back to fuzzy matching. |
| 🎯 **Pastes where you were** | Choose an item and it is pasted into the app you were using. Your focus never leaves that app. |
| 🖼 **Exact copies** | Text, rich text, images and files are stored with every clipboard format, so they paste back exactly as copied. |
| 📌 **Pins & folders** | Keep snippets you use often. Pinned items and folder items are never removed by the history limit. |
| 🪄 **Transforms** | Paste as plain text, change case, format or minify JSON, URL/Base64 encode or decode, sort or de-duplicate lines… |
| 🧾 **Paste queue** | Copy several things, then paste them one after another with a single shortcut. |
| 🔒 **Private by default** | Passwords from password managers are never recorded. You can exclude whole apps. Everything stays on your Mac. |

## Installation

**Requirements:** macOS 14 Sonoma or later and the Xcode command line tools (`xcode-select --install`).

```bash
git clone https://github.com/arthurmunhoz/clipstack.git
cd clipstack
./scripts/make-signing-cert.sh   # one time: local signing certificate (see below)
./build.sh --install             # builds, installs to /Applications and launches
```

The first time you open it, enable ClipStack in **System Settings → Privacy & Security → Accessibility**.
ClipStack uses that permission only to press ⌘V for you after you choose an item. Without it, items are still copied and you paste them yourself.

<details>
<summary><b>Why a signing certificate?</b></summary>

<br>

macOS ties the Accessibility permission to an app's code signature. An unsigned (ad hoc) build gets a new signature every time it's rebuilt, so the permission would have to be granted again after every build.
`scripts/make-signing-cert.sh` creates a self-signed **"ClipStack Local Signing"** certificate in your login keychain. `build.sh` uses it automatically, so rebuilds keep the permission.
The certificate never leaves your Mac. To use a different identity, set `CLIPSTACK_SIGN_IDENTITY`.

</details>

To update after pulling changes, run `./build.sh --install` again.

## Usage

- **Click the menu bar icon** to open your history. **Right-click** it to pause recording, use the paste queue, open Settings or quit.
- Press **⌃⌘V** anywhere to open the history at your mouse pointer. You can change this shortcut in Settings.
- Start typing to search, use **↑ ↓** to move through the list, and press **↩** to paste.

### Keyboard shortcuts

| Keys | Action |
| --- | --- |
| <kbd>↩</kbd> or double-click | Paste |
| <kbd>⇧</kbd> <kbd>↩</kbd> | Paste as plain text |
| <kbd>⌘</kbd> <kbd>↩</kbd> | Copy only, without pasting |
| <kbd>⌘</kbd> <kbd>1</kbd> … <kbd>9</kbd> | Paste one of the first nine items |
| <kbd>⌘</kbd> <kbd>T</kbd> | Paste transformed… |
| <kbd>⌘</kbd> <kbd>P</kbd> | Pin or unpin |
| <kbd>⌘</kbd> <kbd>E</kbd> | Edit the text before pasting |
| <kbd>⌘</kbd> <kbd>K</kbd> | Add to the paste queue |
| <kbd>⌘</kbd> <kbd>⌫</kbd> | Delete |
| <kbd>⇥</kbd> / <kbd>⇧</kbd> <kbd>⇥</kbd> | Next or previous tab (All, Pinned, folders) |
| <kbd>esc</kbd> | Clear the search, or close |

Right-click any item for the same actions plus **Move to Folder**.

### Transforms

| Text | Lines | Data |
| --- | --- | --- |
| Trim whitespace | Join lines | Format JSON |
| UPPERCASE / lowercase | Sort lines | Minify JSON |
| Title Case | Remove duplicate lines | URL encode / decode |
| camelCase / snake_case / kebab-case | | Base64 encode / decode |
| | | Strip HTML tags |

The transformed result is pasted and also saved to your history.

### Paste queue

1. Right-click the menu bar icon and choose **Collect Copies into Paste Queue**.
2. Copy the items you need, in order.
3. Press **⌃⌥⌘V** to paste the next item. Press it again for the one after.

You can also add any history item to the queue with <kbd>⌘</kbd> <kbd>K</kbd>.

## Settings

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/settings-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/settings-light.png">
  <img src="docs/settings-light.png" width="420" align="right" alt="ClipStack settings window">
</picture>

- **Shortcuts:** set your own key combinations for opening the history and for the paste queue.
- **Paste immediately:** turn it off if you want ClipStack to only copy the item.
- **Popup position:** at the mouse pointer or in the center of the screen.
- **History size:** 200 to 10,000 items. Pinned and folder items don't count toward it.
- **Launch at login.**
- **Privacy:** skip password-manager copies and exclude specific apps. Keychain Access and Passwords are excluded by default.
- **Data:** see how many items are stored, open the data folder, or clear the history.

<br clear="right">

## Privacy

- Everything is stored locally in `~/Library/Application Support/ClipStack/`. ClipStack makes no network requests.
- Copies marked private by password managers (the [nspasteboard.org](http://nspasteboard.org) types such as `org.nspasteboard.ConcealedType`) are never recorded.
- Apps on the exclusion list are ignored completely. You can also pause recording from the menu bar.

## How it works

```mermaid
flowchart LR
    PB[(macOS clipboard)] -- "polled every 0.35 s<br>(changeCount)" --> M[ClipboardMonitor]
    M -- "skip private items<br>and excluded apps" --> S[(ClipStore<br>SQLite)]
    S --> P[Popup<br>search · tabs · preview]
    P -- "item chosen" --> W[Paster]
    W -- "write all formats" --> PB
    W -- "⌘V via CGEvent" --> F[App you were using]
```

- **Watching:** macOS has no clipboard-changed notification, so ClipStack checks `NSPasteboard.changeCount` a few times per second. It costs almost no CPU.
- **Storing:** each copy is saved with every format the source app provided. Identical copies move to the top instead of being stored twice.
- **Pasting:** the popup is a *non-activating* panel. It receives your typing without taking focus from your app, so the final ⌘V lands where you were.
- **Hotkeys:** registered with Carbon's `RegisterEventHotKey`, which needs no extra permission.

## Project structure

```
Sources/ClipStack/
├── AppDelegate.swift         menu bar icon, menus, startup
├── ClipboardMonitor.swift    clipboard polling, privacy filtering, captures
├── ClipStore.swift           SQLite storage, dedupe, trimming, folders
├── Database.swift            tiny SQLite wrapper
├── Paster.swift              writes back to the clipboard and sends ⌘V
├── HotKey.swift              global hotkeys
├── PanelController.swift     popup window, keyboard handling, item actions
├── PanelModel.swift          search, tabs, selection, preview
├── PanelView.swift           popup UI (SwiftUI)
├── Transforms.swift          text transforms
├── PasteQueue.swift          paste queue
├── SettingsView.swift        settings window
├── EditorWindow.swift        item editor
└── Toast.swift               small on-screen notices
scripts/
├── make-signing-cert.sh      creates the local signing certificate
├── make-icon.swift           generates the app icon
└── render-screenshots.sh     regenerates the README screenshots from sample data
```

## Automation

ClipStack listens for a few distributed notifications, which you can post from scripts or the Shortcuts app:

| Notification | Object | Effect |
| --- | --- | --- |
| `local.clipstack.show` | none | Opens the history popup |
| `local.clipstack.launchAtLogin` | `"on"` / `"off"` | Turns launch at login on or off |
| `local.clipstack.snapshot` | file path | Saves an image of the popup as a PNG |

```bash
osascript -l JavaScript -e 'ObjC.import("Foundation"); $.NSDistributedNotificationCenter.defaultCenter.postNotificationNameObjectUserInfoDeliverImmediately("local.clipstack.show", $(), $(), true)'
```

## Development

```bash
swift build                          # debug build
./build.sh                           # release .app in ./build
./build.sh --install                 # install to /Applications and relaunch
./scripts/render-screenshots.sh      # regenerate docs/*.png (uses sample data, never your history)
```

**Troubleshooting**

- *It asks for Accessibility every time.* Remove ClipStack from the Accessibility list with **−**, add `/Applications/ClipStack.app` again with **+**, and make sure you build with the signing certificate.
- *The hotkey doesn't work.* Another app may already use that shortcut. Settings shows a warning when ClipStack can't register it. Pick a different shortcut.
