import Foundation

enum Transform: String, CaseIterable, Identifiable {
    case trim = "Trim Whitespace"
    case upper = "UPPERCASE"
    case lower = "lowercase"
    case titleCase = "Title Case"
    case camelCase = "camelCase"
    case snakeCase = "snake_case"
    case kebabCase = "kebab-case"
    case joinLines = "Join Lines"
    case sortLines = "Sort Lines"
    case uniqueLines = "Remove Duplicate Lines"
    case jsonPretty = "Format JSON"
    case jsonMinify = "Minify JSON"
    case urlEncode = "URL Encode"
    case urlDecode = "URL Decode"
    case base64Encode = "Base64 Encode"
    case base64Decode = "Base64 Decode"
    case stripHTML = "Strip HTML Tags"

    var id: String { rawValue }

    /// Groups shown as separated sections in menus.
    static let groups: [[Transform]] = [
        [.trim, .upper, .lower, .titleCase],
        [.camelCase, .snakeCase, .kebabCase],
        [.joinLines, .sortLines, .uniqueLines],
        [.jsonPretty, .jsonMinify],
        [.urlEncode, .urlDecode, .base64Encode, .base64Decode, .stripHTML],
    ]

    func apply(_ s: String) -> String? {
        switch self {
        case .trim:
            return s.trimmingCharacters(in: .whitespacesAndNewlines)
        case .upper:
            return s.uppercased()
        case .lower:
            return s.lowercased()
        case .titleCase:
            return s.capitalized
        case .camelCase:
            let w = Transform.words(s)
            guard let first = w.first else { return s }
            return first.lowercased() + w.dropFirst().map { $0.prefix(1).uppercased() + $0.dropFirst().lowercased() }.joined()
        case .snakeCase:
            return Transform.words(s).map { $0.lowercased() }.joined(separator: "_")
        case .kebabCase:
            return Transform.words(s).map { $0.lowercased() }.joined(separator: "-")
        case .joinLines:
            return s.split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .joined(separator: " ")
        case .sortLines:
            return s.components(separatedBy: .newlines)
                .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
                .joined(separator: "\n")
        case .uniqueLines:
            var seen = Set<String>()
            return s.components(separatedBy: .newlines).filter { seen.insert($0).inserted }.joined(separator: "\n")
        case .jsonPretty, .jsonMinify:
            guard let data = s.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { return nil }
            var opts: JSONSerialization.WritingOptions = [.fragmentsAllowed, .withoutEscapingSlashes]
            if self == .jsonPretty { opts.formUnion([.prettyPrinted, .sortedKeys]) }
            guard let out = try? JSONSerialization.data(withJSONObject: obj, options: opts) else { return nil }
            return String(data: out, encoding: .utf8)
        case .urlEncode:
            var allowed = CharacterSet.urlQueryAllowed
            allowed.remove(charactersIn: "&=+?/#")
            return s.addingPercentEncoding(withAllowedCharacters: allowed)
        case .urlDecode:
            return s.replacingOccurrences(of: "+", with: " ").removingPercentEncoding
        case .base64Encode:
            return Data(s.utf8).base64EncodedString()
        case .base64Decode:
            let cleaned = s.trimmingCharacters(in: .whitespacesAndNewlines)
            var padded = cleaned.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            while padded.count % 4 != 0 { padded += "=" }
            guard let data = Data(base64Encoded: padded) else { return nil }
            return String(data: data, encoding: .utf8)
        case .stripHTML:
            return s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        }
    }

    /// Splits on separators and camelCase boundaries.
    private static func words(_ s: String) -> [String] {
        var spaced = ""
        var prev: Character?
        for ch in s {
            if let p = prev, p.isLowercase || p.isNumber, ch.isUppercase { spaced.append(" ") }
            spaced.append(ch)
            prev = ch
        }
        return spaced.split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }
}
