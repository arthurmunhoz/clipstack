# ClipStack

A small, native clipboard manager for macOS (menu bar app), in the spirit of CopyQ.

## Install / update

```bash
./build.sh --install
```

Builds `build/ClipStack.app`, copies it to `/Applications` and launches it.
The first time, macOS asks for **Accessibility** access (System Settings → Privacy & Security → Accessibility).
ClipStack needs it only to press ⌘V for you after you choose an item.

> Builds are signed with a local self-signed certificate ("ClipStack Local Signing", created by
> `scripts/make-signing-cert.sh`) so macOS keeps the Accessibility permission across rebuilds.
> Without that certificate the build is signed ad hoc and the permission must be granted again after every rebuild.
> Set `CLIPSTACK_SIGN_IDENTITY` to use a different identity.
>
> If Accessibility is off, choosing an item still copies it and a note tells you to press ⌘V.

## Using it

- **Click the menu bar icon** to open the history. **Right-click** it for the menu (pause, paste queue, settings, quit).
- **⌃⌘V** opens the history from anywhere. You can change it in Settings.
- Type to search: every word must match (text or source app name). If nothing matches, it falls back to fuzzy matching.

| Key | Action |
| --- | --- |
| ↩ / double-click | Paste |
| ⇧↩ | Paste as plain text |
| ⌘↩ | Copy only (don't paste) |
| ⌘1…⌘9 | Paste item 1–9 |
| ⌘T | Paste transformed (case, JSON format/minify, URL/Base64, sort/dedupe lines…) |
| ⌘P | Pin / unpin |
| ⌘E | Edit text |
| ⌘K | Add to paste queue |
| ⌘⌫ | Delete |
| ⇥ / ⇧⇥ | Switch tabs (All, Pinned, folders) |
| Esc | Clear search / close |

Right-click an item for everything else, including **Move to Folder**. Pinned items and items in folders are never trimmed from history.

**Paste queue**: right-click the icon → *Collect Copies into Paste Queue*, copy several things, then press **⌃⌥⌘V** repeatedly to paste them in order.

**Privacy**: items that password managers mark as private (`org.nspasteboard.ConcealedType` and similar) are skipped. You can also exclude whole apps in Settings.

## Data

`~/Library/Application Support/ClipStack/history.sqlite` (SQLite). Every clipboard representation is stored, so rich text, images and files paste back exactly as they were copied.

## Scripting hooks

```bash
# open the history popup
osascript -l JavaScript -e 'ObjC.import("Foundation"); $.NSDistributedNotificationCenter.defaultCenter.postNotificationNameObjectUserInfoDeliverImmediately("local.clipstack.show", $(), $(), true)'
```

`local.clipstack.launchAtLogin` with `"on"` or `"off"` as the object does the same as the Settings toggle.
`local.clipstack.snapshot` with a file path as the object renders the popup to a PNG (used for development).

## Code map

| File | What it does |
| --- | --- |
| `ClipboardMonitor.swift` | Polls the pasteboard, filters private items, builds captures |
| `ClipStore.swift` | SQLite storage, dedupe, trimming, folders |
| `Paster.swift` | Writes back to the clipboard and sends ⌘V |
| `HotKey.swift` | Global hotkeys (Carbon) |
| `PanelController.swift` / `PanelView.swift` / `PanelModel.swift` | The popup |
| `SettingsView.swift`, `EditorWindow.swift`, `AppDelegate.swift` | Settings, editor, menu bar |
