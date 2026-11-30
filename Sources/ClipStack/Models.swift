import AppKit

enum ClipKind: Int {
    case text = 0, richText = 1, image = 2, files = 3

    var symbol: String {
        switch self {
        case .text: return "text.alignleft"
        case .richText: return "textformat"
        case .image: return "photo"
        case .files: return "doc"
        }
    }

    var label: String {
        switch self {
        case .text: return "Text"
        case .richText: return "Rich text"
        case .image: return "Image"
        case .files: return "Files"
        }
    }

    var hasText: Bool { self != .image }
}

struct ClipItem: Identifiable, Equatable {
    let id: Int64
    var kind: ClipKind
    var title: String
    /// Lowercased, truncated text used for searching (includes source app name).
    var searchKey: String
    var lineCount: Int
    var sourceBundle: String?
    var sourceName: String?
    var created: Date
    var lastUsed: Date
    var useCount: Int
    var pinned: Bool
    var folderID: Int64?
    var size: Int
}

struct Folder: Identifiable, Equatable, Hashable {
    let id: Int64
    var name: String
}

struct PasteboardRep {
    let type: String
    let data: Data
}

/// All representations of one NSPasteboardItem.
typealias PasteboardItemReps = [PasteboardRep]

/// Something read off the clipboard, ready to be stored.
struct Capture {
    var kind: ClipKind
    var text: String?
    var title: String
    var hash: String
    var reps: [PasteboardItemReps]
    var thumb: Data?
    var size: Int
    var sourceBundle: String?
    var sourceName: String?
}

enum PanelTab: Hashable {
    case all, pinned, folder(Int64)
}
