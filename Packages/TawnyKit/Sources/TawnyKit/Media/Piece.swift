import Foundation

/// A part of a file that the system loads while the app is suspended. Its file name says all there is to know about it, so nothing has to be remembered over a relaunch.
public struct Piece: Hashable, Sendable {
    /// The name of the finished file.
    public let file: String
    public let offset: Int64
    public let length: Int64
    /// The whole file.
    public let total: Int64

    public var end: Int64 { offset + length }
    public var fileName: String { "piece-\(offset)-\(length)-\(total)-\(file)" }
    public func covers(_ place: Int64) -> Bool { offset <= place && place < end }

    public init(file: String, offset: Int64, length: Int64, total: Int64) {
        self.file = file; self.offset = offset; self.length = length; self.total = total
    }

    public init?(fileName: String) {
        let parts = fileName.split(separator: "-", maxSplits: 4, omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 5, parts[0] == "piece", !parts[4].isEmpty, let offset = Int64(parts[1]), let length = Int64(parts[2]), let total = Int64(parts[3]),
              offset >= 0, length > 0, total > 0, offset < total, length <= total - offset else { return nil }
        self.init(file: parts[4], offset: offset, length: length, total: total)
    }

    /// What nobody has or is loading yet, from `start` to the end, in pieces of at most `size`.
    public static func missing(of file: String, from start: Int64, total: Int64, have: [Piece], size: Int64) -> [Piece] {
        guard size > 0 else { return [] }
        let have = have.filter { $0.file == file && $0.total == total }
        var result: [Piece] = []
        var at = start
        while at < total {
            if let there = have.filter({ $0.covers(at) }).max(by: { $0.end < $1.end }) { at = there.end; continue }
            let end = min(have.map(\.offset).filter { $0 > at }.min() ?? total, at + size)
            result.append(Piece(file: file, offset: at, length: end - at, total: total))
            at = end
        }
        return result
    }
}

/// `bytes 0-99/1234`
public struct ContentRange: Equatable, Sendable {
    public let start: Int64
    public let count: Int64
    public let total: Int64

    public init(start: Int64, count: Int64, total: Int64) { self.start = start; self.count = count; self.total = total }

    public init?(_ header: String?) {
        guard let header, header.hasPrefix("bytes ") else { return nil }
        let parts = header.dropFirst(6).split(whereSeparator: { $0 == "-" || $0 == "/" }).map { Int64($0) }
        guard parts.count == 3, let start = parts[0], let end = parts[1], let total = parts[2], start <= end, end < total else { return nil }
        self.init(start: start, count: end - start + 1, total: total)
    }

    /// Which part of the file `got` bytes are, after `asked`; nil when that is not certain. After a pause the system goes on where it was: the answer then names only the rest, though everything is here.
    public func held(asked: Range<Int64>, got: Int64) -> Range<Int64>? {
        guard got > 0 else { return nil }
        let end = start + count
        if got == count { return start..<end }
        if start > asked.lowerBound, end == min(asked.upperBound, total), got == end - asked.lowerBound { return asked.lowerBound..<end }
        // Cut short: what is here is right.
        if start == asked.lowerBound, got < count { return start..<(start + got) }
        return nil
    }
}
