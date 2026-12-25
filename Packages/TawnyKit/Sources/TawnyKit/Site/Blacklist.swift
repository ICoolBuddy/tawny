import Foundation

/// The account's own blacklist. A post is hidden when all words of any line fit it.
public struct Blacklist: Sendable, Equatable {
    private struct Line: Sendable, Equatable { var all: [String] = [], none: [String] = [], any: [String] = [] }
    private var lines: [Line] = []

    public init(_ text: String) {
        for raw in text.lowercased().split(whereSeparator: \.isNewline) {
            var line = Line()
            for word in raw.split(whereSeparator: \.isWhitespace) {
                if word.hasPrefix("#") { break }
                if word.hasPrefix("-"), word.count > 1 { line.none.append(String(word.dropFirst())) }
                else if word.hasPrefix("~"), word.count > 1 { line.any.append(String(word.dropFirst())) }
                else { line.all.append(String(word)) }
            }
            if line != Line() { lines.append(line) }
        }
    }

    public var isEmpty: Bool { lines.isEmpty }

    public func hides(_ post: Post) -> Bool {
        guard !lines.isEmpty else { return false }
        let tags = post.allTags
        return lines.contains { line in
            line.all.allSatisfy { fits($0, post, tags) } && !line.none.contains { fits($0, post, tags) }
                && (line.any.isEmpty || line.any.contains { fits($0, post, tags) })
        }
    }

    private func fits(_ word: String, _ post: Post, _ tags: Set<String>) -> Bool {
        if tags.contains(word) { return true }
        if let colon = word.firstIndex(of: ":") {
            let value = String(word[word.index(after: colon)...])
            switch word[..<colon] {
            case "rating": return value.hasPrefix(post.rating.rawValue)
            case "id": return compare(post.id, value)
            case "score": return compare(post.score, value)
            case "favcount": return compare(post.favourites, value)
            case "width": return compare(post.original.width, value)
            case "height": return compare(post.original.height, value)
            case "type": return post.ext == value
            case "userid", "uploaderid": return post.uploader == Int(value)
            case "user", "uploader": return value.hasPrefix("!") && post.uploader == Int(value.dropFirst())
            case "pool": return Int(value).map(post.pools.contains) ?? false
            default: return false
            }
        }
        if word.contains("*") {
            let parts = word.split(separator: "*", omittingEmptySubsequences: false).map(String.init)
            return tags.contains { Self.fits(parts, $0) }
        }
        return false
    }

    /// `>5`, `>=5`, `<5`, `<=5`, `5..10`, `5..`, `..5`, `5`
    private func compare(_ number: Int, _ text: String) -> Bool {
        if let dots = text.range(of: "..") {
            let low = text[..<dots.lowerBound], high = text[dots.upperBound...]
            return (low.isEmpty || Int(low).map { number >= $0 } ?? false) && (high.isEmpty || Int(high).map { number <= $0 } ?? false)
        }
        for (sign, test) in [(">=", { $0 >= $1 }), ("<=", { $0 <= $1 }), (">", { $0 > $1 }), ("<", { $0 < $1 })] as [(String, (Int, Int) -> Bool)] where text.hasPrefix(sign) {
            return Int(text.dropFirst(sign.count)).map { test(number, $0) } ?? false
        }
        return Int(text) == number
    }

    private static func fits(_ parts: [String], _ tag: String) -> Bool {
        guard tag.hasPrefix(parts[0]) else { return false }
        var rest = tag.dropFirst(parts[0].count)
        for part in parts.dropFirst().dropLast() where !part.isEmpty {
            guard let found = rest.range(of: part) else { return false }
            rest = rest[found.upperBound...]
        }
        return rest.hasSuffix(parts.last ?? "")
    }
}
