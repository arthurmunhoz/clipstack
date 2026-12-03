import Foundation
import CryptoKit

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
    /// Stable id shared across devices (CloudKit record name is "clip-<uuid>").
    var uuid: String
    var kind: ClipKind
    var title: String
    /// Name the user gave the item, if any.
    var label: String?
    /// Lowercased, truncated text used for searching (includes source app name).
    var searchKey: String
    /// Start of the text (first 400 characters), for list previews.
    var snippet: String
    var lineCount: Int
    var sourceBundle: String?
    var sourceName: String?
    var created: Date
    var lastUsed: Date
    var useCount: Int
    var pinned: Bool
    var folderID: Int64?
    var size: Int
    /// Position in the Pinned list (smaller is higher).
    var pinOrder: Double? = nil

    var isFromiPhone: Bool { sourceBundle == ClipSource.iOSBundle }
}

struct Folder: Identifiable, Equatable, Hashable {
    let id: Int64
    var uuid: String
    var name: String
}

struct PasteboardRep: Codable, Equatable {
    let type: String
    let data: Data
}

/// All representations of one pasteboard item.
typealias PasteboardItemReps = [PasteboardRep]

/// Something read off a clipboard (or shared into the app), ready to be stored.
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

enum ClipSource {
    /// `sourceBundle` for items created on the iPhone.
    static let iOSBundle = "com.bluedevils.clipstack.ios"
}

enum PasteboardType {
    static let plainText = "public.utf8-plain-text"
    static let rtf = "public.rtf"
    static let html = "public.html"
    static let png = "public.png"
    static let jpeg = "public.jpeg"
    static let tiff = "public.tiff"
    static let fileURL = "public.file-url"
    static let url = "public.url"
}

extension Capture {
    /// A plain-text capture (also used for edited, transformed and shared text).
    static func plainText(_ s: String, sourceBundle: String?, sourceName: String?) -> Capture {
        let data = Data(s.utf8)
        return Capture(kind: .text, text: s, title: title(for: s),
                       hash: sha256Hex(Data("text:".utf8) + data),
                       reps: [[PasteboardRep(type: PasteboardType.plainText, data: data)]],
                       thumb: nil, size: data.count,
                       sourceBundle: sourceBundle, sourceName: sourceName)
    }

    /// An image capture. `pixelSize` goes into the title ("Image 1024 × 768").
    static func image(_ data: Data, type: String, pixelSize: CGSize, thumb: Data?,
                      sourceBundle: String?, sourceName: String?) -> Capture {
        Capture(kind: .image, text: nil,
                title: "Image \(Int(pixelSize.width)) × \(Int(pixelSize.height))",
                hash: sha256Hex(Data("image:".utf8) + data),
                reps: [[PasteboardRep(type: type, data: data)]],
                thumb: thumb, size: data.count,
                sourceBundle: sourceBundle, sourceName: sourceName)
    }

    /// First non-empty line, trimmed, as a one-line title.
    static func title(for s: String) -> String {
        let line = s.split(whereSeparator: \.isNewline)
            .first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? Substring(s)
        let t = line.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\t", with: " ")
        return String(t.prefix(300))
    }
}

enum PanelTab: Hashable {
    case all, pinned, folder(Int64)
}

func sha256Hex(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

/// Settings that every ClipStack process reads. On iOS they live in the App Group so the
/// keyboard, share extension and widget follow the app's settings.
enum SharedDefaults {
    #if os(iOS)
    static let store = UserDefaults(suiteName: "group.com.bluedevils.clipstack") ?? .standard
    #else
    static let store = UserDefaults.standard
    #endif
}
