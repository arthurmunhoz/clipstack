<div align="center">

<img src="docs/icon.png" width="128" height="128" alt="ClipStack icon">

# ClipStack

**A fast, native clipboard manager for macOS, with a companion iPhone app.**<br>
Every copy is saved and searchable, pastes straight back into the app you're using, and syncs between your Mac and iPhone through iCloud.

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-000000?logo=apple&logoColor=white)
![iOS 17+](https://img.shields.io/badge/iOS-17%2B-000000?logo=apple&logoColor=white)
![Swift](https://img.shields.io/badge/Swift-5.10%2B-F05138?logo=swift&logoColor=white)
![SwiftUI + AppKit](https://img.shields.io/badge/UI-SwiftUI%20%2B%20AppKit-0A84FF)
![iCloud sync](https://img.shields.io/badge/sync-CloudKit-5E5CE6?logo=icloud&logoColor=white)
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
| 📱 **On your iPhone too** | History syncs both ways through your private iCloud. Includes a ClipStack keyboard, a Share extension, widgets and Shortcuts. |
| 🔒 **Private by default** | Passwords from password managers are never recorded. You can exclude whole apps. Sync uses your own private iCloud database, with text encrypted end to end. |

## Installation

**Requirements:** macOS 14 Sonoma or later, Xcode 16 or later signed in to an Apple developer account, and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```bash
git clone https://github.com/arthurmunhoz/clipstack.git
cd clipstack
./build.sh --install             # builds the Mac app, installs it to /Applications and launches it
./build.sh --ios                 # builds the iPhone app and installs it on the connected iPhone
```

The Xcode project is generated from `project.yml`, so it isn't checked in. Signing is automatic with the team in `project.yml`. To build under your own account, change `DEVELOPMENT_TEAM` and the `com.bluedevils.clipstack` identifiers (app, App Group and iCloud container).

The first time you open the Mac app, enable ClipStack in **System Settings → Privacy & Security → Accessibility**.
ClipStack uses that permission only to press ⌘V for you after you choose an item. Without it, items are still copied and you paste them yourself.

To update after pulling changes, run `./build.sh --install` (and `./build.sh --ios`) again.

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

## iPhone

The iPhone app shows the same history as your Mac. Tap an item to copy it, swipe to pin or delete, and long-press for transforms, folders, editing and sharing.

iOS doesn't let apps watch the clipboard in the background, so on the iPhone you choose what to save:

- **Paste button:** when there's something new on your clipboard, ClipStack offers to save it. One tap, no permission prompt.
- **Share → ClipStack:** saves text, links and images from any app and sends them to your Mac right away.
- **Shortcuts:** *Save Clipboard to ClipStack*, *Copy Latest Clip* and *Add to ClipStack*. Put *Save Clipboard* on Back Tap (Settings → Accessibility → Touch → Back Tap) for a two-tap save.

**ClipStack keyboard.** Your history as a keyboard: tap an item to type it into any app. Add it in **Settings → General → Keyboard → Keyboards → Add New Keyboard…**, then turn on **Allow Full Access** (needed to read your history on the iPhone; the keyboard never records what you type).

**Widgets.** *Recent Clips* and *Pinned Clips*, in small, medium and large sizes. Tap a row to copy it.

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
- **iCloud:** turn sync on or off, see its status, or sync now.
- **Privacy:** skip password-manager copies and exclude specific apps. Keychain Access and Passwords are excluded by default.
- **Data:** see how many items are stored, open the data folder, or clear the history.

<br clear="right">

## Privacy

- History is stored locally in `~/Library/Application Support/ClipStack/` on the Mac and in the app's App Group on the iPhone.
- Sync uses the **private** CloudKit database of your own iCloud account. Nobody else, including the developer, can read it. Text, titles and thumbnails are stored as CloudKit encrypted fields. Turn sync off in Settings to keep everything on the device.
- Copies marked private by password managers (the [nspasteboard.org](http://nspasteboard.org) types such as `org.nspasteboard.ConcealedType`) are never recorded, so they never leave your Mac.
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
- **Sync:** `CKSyncEngine` keeps a `Clips` zone in your private database. Each item is a `Clip` record (all clipboard formats go in one asset, up to 20 MB) and each folder a `Folder` record. Rows changed locally are flagged and uploaded; deletions leave tombstones. The newest change wins, and identical copies made on both devices are merged. The extensions write to the shared database and the app uploads their changes; the Share extension also uploads right away.

## Project structure

```
project.yml                   XcodeGen project (Mac app, iPhone app, extensions)
Core/                         shared by every target
├── ClipStore.swift           SQLite storage, dedupe, trimming, folders, sync bookkeeping
├── CloudSync.swift           CloudKit sync (CKSyncEngine)
├── Database.swift            tiny SQLite wrapper
├── Models.swift              items, captures, folders
├── Search.swift              search and tab filtering
└── Transforms.swift          text transforms
Mac/
├── AppDelegate.swift         menu bar icon, menus, startup
├── ClipboardMonitor.swift    clipboard polling, privacy filtering, captures
├── Paster.swift              writes back to the clipboard and sends ⌘V
├── HotKey.swift              global hotkeys
├── PanelController.swift     popup window, keyboard handling, item actions
├── PanelModel.swift          tabs, selection, preview
├── PanelView.swift           popup UI (SwiftUI)
├── PasteQueue.swift          paste queue
├── SettingsView.swift        settings window
└── EditorWindow.swift …      item editor, toasts, thumbnails
iOS/
├── App/                      iPhone app: history, details, settings, App Intents
├── Shared/                   clipboard and image helpers used by the app and extensions
├── Keyboard/                 ClipStack keyboard
├── Share/                    Share extension
└── Widget/                   Recent and Pinned widgets
scripts/
├── make-icon.swift           generates the Mac app icon
├── make-ios-icon.swift       generates the iPhone app icon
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
xcodegen generate && open ClipStack.xcodeproj   # work in Xcode
./build.sh                           # release Mac app in ./build
./build.sh --install                 # install to /Applications and relaunch
./build.sh --ios                     # build and install on the connected iPhone (CLIPSTACK_DEVICE=<udid> to pick one)
./scripts/render-screenshots.sh      # regenerate docs/*.png (uses sample data, never your history)
```

**Troubleshooting**

- *It asks for Accessibility every time.* Remove ClipStack from the Accessibility list with **−**, add `/Applications/ClipStack.app` again with **+**. Builds are signed with your Apple Development certificate, so the permission survives rebuilds.
- *The hotkey doesn't work.* Another app may already use that shortcut. Settings shows a warning when ClipStack can't register it. Pick a different shortcut.
- *Nothing syncs.* Both devices must be signed in to the same iCloud account with iCloud Drive on. Check the status in Settings on each device and tap **Sync Now**. The Mac also checks for changes every minute.
- *The keyboard shows "Turn on Full Access".* Settings → General → Keyboard → Keyboards → ClipStack → Allow Full Access.
