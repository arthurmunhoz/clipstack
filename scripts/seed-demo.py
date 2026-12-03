"""Fills a ClipStack database with sample items for README screenshots.

Usage: python3 scripts/seed-demo.py <history.sqlite> <thumb.png> <image.png>
"""
import hashlib
import sqlite3
import sys
import time

db_path, thumb_path, image_path = sys.argv[1:4]
now = time.time()
db = sqlite3.connect(db_path)
db.execute("PRAGMA foreign_keys=ON")
db.execute("DELETE FROM items")
db.execute("DELETE FROM folders")
db.execute("INSERT INTO folders(id, uuid, name) VALUES (1, 'demo-folder-1', 'Snippets'), (2, 'demo-folder-2', 'Work')")

TEXT, RICH, IMAGE, FILES = 0, 1, 2, 3

code = '''func debounce(_ delay: TimeInterval, _ action: @escaping () -> Void) -> () -> Void {
    var work: DispatchWorkItem?
    return {
        work?.cancel()
        let item = DispatchWorkItem(block: action)
        work = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }
}'''

checklist = '''Release checklist
- Bump version to 2.4.0
- Update changelog
- Run UI tests on macOS 14 and 15
- Notarize and upload build
- Post release notes'''

items = [
    # (kind, text, title, bundle, app, seconds_ago, uses, pinned, folder)
    (TEXT, code, "func debounce(_ delay: TimeInterval, _ action: @escaping () -> Void) -> () -> Void {",
     "com.apple.dt.Xcode", "Xcode", 25, 1, 0, 1),
    (TEXT, "https://developer.apple.com/documentation/appkit/nspasteboard", None,
     "com.apple.Safari", "Safari", 3 * 60, 2, 0, None),
    (IMAGE, None, "Image 2560 × 1600", "com.apple.Preview", "Preview", 12 * 60, 1, 0, None),
    (TEXT, "brew update && brew upgrade && brew cleanup", None,
     "com.apple.Terminal", "Terminal", 26 * 60, 7, 1, None),
    (RICH, "Thanks for the quick turnaround — I'll review the draft first thing tomorrow and send notes by noon.", None,
     "com.apple.mail", "Mail", 60 * 60, 3, 1, None),
    (TEXT, '{"status": "ok", "items": 42, "next_page": "c2Vjb25k"}', None,
     "com.google.Chrome", "Google Chrome", 2 * 3600, 1, 0, None),
    (FILES, "/Users/demo/Documents/Q3 Roadmap.key", "Q3 Roadmap.key",
     "com.apple.finder", "Finder", 3 * 3600, 2, 0, None),
    (RICH, checklist, "Release checklist", "com.apple.Notes", "Notes", 5 * 3600, 4, 0, 2),
    (TEXT, "SELECT id, email FROM users WHERE created_at > now() - interval '7 days';", None,
     "com.apple.Terminal", "Terminal", 26 * 3600, 5, 0, 1),
    (TEXT, "Running 5 min late — start without me!", None,
     "com.apple.MobileSMS", "Messages", 2 * 86400, 1, 0, None),
]

thumb = open(thumb_path, "rb").read()
image = open(image_path, "rb").read()

for kind, text, title, bundle, app, ago, uses, pinned, folder in items:
    title = title or text.splitlines()[0]
    content = (text or "").encode() if kind != IMAGE else image
    h = hashlib.sha256(b"demo:" + content).hexdigest()
    ts = now - ago
    cur = db.execute(
        """INSERT INTO items(hash, kind, text, title, source_bundle, source_name, created, last_used,
                             use_count, pinned, folder_id, size, thumb, uuid, modified, dirty)
           VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,0)""",
        (h, kind, text, title, bundle, app, ts - 3600, ts, uses, pinned, folder, len(content),
         thumb if kind == IMAGE else None, "demo-" + h[:16], ts))
    item_id = cur.lastrowid
    rep_type = "public.png" if kind == IMAGE else "public.utf8-plain-text"
    db.execute("INSERT INTO reps(item_id, idx, type, data) VALUES (?, 0, ?, ?)", (item_id, rep_type, content))

db.commit()
print(f"Seeded {len(items)} items into {db_path}")
