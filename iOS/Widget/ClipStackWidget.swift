import SwiftUI
import WidgetKit

struct ClipEntry: TimelineEntry {
    struct Row: Identifiable {
        let id: String
        let text: String
        let symbol: String
        let isImage: Bool
        let pinned: Bool
        let thumb: UIImage?
    }
    let date: Date
    let rows: [Row]
}

struct ClipProvider: TimelineProvider {
    let pinnedOnly: Bool

    func placeholder(in context: Context) -> ClipEntry {
        ClipEntry(date: .now, rows: [
            .init(id: "1", text: "https://developer.apple.com", symbol: "safari", isImage: false, pinned: false, thumb: nil),
            .init(id: "2", text: "Running 5 min late!", symbol: "iphone", isImage: false, pinned: false, thumb: nil),
            .init(id: "3", text: "brew update && brew upgrade", symbol: "terminal", isImage: false, pinned: true, thumb: nil),
        ])
    }

    func getSnapshot(in context: Context, completion: @escaping (ClipEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : entry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ClipEntry>) -> Void) {
        // The app reloads widgets after every change; the half-hour refresh catches syncs from the Mac.
        completion(Timeline(entries: [entry()], policy: .after(.now.addingTimeInterval(1800))))
    }

    private func entry() -> ClipEntry {
        let store = ClipStore.shared
        store.reload()
        let items = (pinnedOnly ? store.items.filter(\.pinned) : store.items).prefix(8)
        return ClipEntry(date: .now, rows: items.map { item in
            .init(id: item.uuid,
                  text: item.label ?? (item.kind == .image ? item.title
                      : item.snippet.split(whereSeparator: \.isNewline).first.map(String.init)?
                          .trimmingCharacters(in: .whitespaces) ?? item.title),
                  symbol: SourceStyle.symbol(for: item), isImage: item.kind == .image, pinned: item.pinned,
                  thumb: item.kind == .image ? ImageCache.shared.thumbnail(item) : nil)
        })
    }
}

struct ClipWidgetView: View {
    let entry: ClipEntry
    let title: String
    @Environment(\.widgetFamily) private var family

    private var limit: Int {
        switch family {
        case .systemSmall: return 3
        case .systemMedium: return 3
        default: return 7
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: family == .systemSmall ? 6 : 7) {
            HStack(spacing: 5) {
                Image(systemName: "list.clipboard.fill")
                Text(title)
                Spacer()
            }
            .font(.caption.weight(.bold))
            .foregroundStyle(Color(uiColor: .clipStack))

            if entry.rows.isEmpty {
                Spacer()
                Text(title == "Pinned" ? "Pin items in ClipStack to see them here." : "Nothing copied yet.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
            } else {
                ForEach(entry.rows.prefix(limit)) { row in
                    Link(destination: URL(string: "clipstack://copy/\(row.id)")!) { rowView(row) }
                }
                Spacer(minLength: 0)
            }
        }
        .containerBackground(for: .widget) { Color(uiColor: .systemBackground) }
    }

    private func rowView(_ row: ClipEntry.Row) -> some View {
        HStack(spacing: 7) {
            if let thumb = row.thumb, family != .systemSmall {
                Image(uiImage: thumb).resizable().scaledToFill()
                    .frame(width: 22, height: 22).clipShape(RoundedRectangle(cornerRadius: 4))
            } else {
                Image(systemName: row.symbol).font(.caption2).foregroundStyle(.secondary).frame(width: 14)
            }
            Text(row.text).font(.caption).lineLimit(family == .systemSmall ? 2 : 1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8).padding(.vertical, family == .systemSmall ? 4 : 6)
        .background(Color(uiColor: .secondarySystemFill), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

struct RecentClipsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "recent", provider: ClipProvider(pinnedOnly: false)) {
            ClipWidgetView(entry: $0, title: "Recent")
        }
        .configurationDisplayName("Recent Clips")
        .description("Your latest copies from iPhone and Mac. Tap one to copy it.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct PinnedClipsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "pinned", provider: ClipProvider(pinnedOnly: true)) {
            ClipWidgetView(entry: $0, title: "Pinned")
        }
        .configurationDisplayName("Pinned Clips")
        .description("Your pinned snippets, one tap away.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

@main
struct ClipStackWidgets: WidgetBundle {
    var body: some Widget {
        RecentClipsWidget()
        PinnedClipsWidget()
    }
}
