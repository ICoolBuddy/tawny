import Foundation

public enum MediaError: Error, Equatable {
    /// Not a file this understands, or a damaged one.
    case unreadable(String)
    /// Understood, but the system cannot play it: the caller takes another version of the video.
    case unsupported(String)
    /// The sound does not belong to this picture.
    case mismatch
}

/// One picture or sound track: where its samples are in the source file, and how an MP4 describes them.
struct MediaTrack {
    enum Kind { case video, audio }

    struct Sample {
        var offset: Int
        var size: Int
        /// In the track's timescale.
        var duration: Int
        /// Shown this much later than decoded.
        var shift = 0
        var isKey = true
    }

    var kind: Kind
    var source: URL
    /// The complete sample entry box (`avc1`, `vp09`, `Opus` ...).
    var entry: Data
    var timescale: Int
    var samples: [Sample]
    var width = 0
    var height = 0
    /// The 36 bytes that rotate the picture, from an MP4.
    var matrix: Data?
    /// Nothing is played for this long at first, in seconds.
    var delay = 0.0
    /// The first part that is decoded and not played, in the track's timescale.
    var skip = 0

    var length: Int { samples.reduce(0) { $0 + $1.duration } }
    var seconds: Double { delay + Double(max(0, length - skip)) / Double(max(1, timescale)) }
}

/// Reads numbers from a (mapped) file; anything outside it is an error, never a crash.
struct Bytes {
    let data: Data
    var count: Int { data.count }

    init(_ data: Data) { self.data = data }
    init(contentsOf url: URL) throws { data = try Data(contentsOf: url, options: .mappedIfSafe) }

    func uint(_ at: Int, _ size: Int) throws -> UInt64 {
        guard at >= 0, size >= 0, size <= 8, at <= count - size else { throw MediaError.unreadable("ends too early") }
        var value: UInt64 = 0
        for i in 0..<size { value = value << 8 | UInt64(data[data.startIndex + at + i]) }
        return value
    }

    func int(_ at: Int, _ size: Int) throws -> Int {
        guard let value = Int(exactly: try uint(at, size)) else { throw MediaError.unreadable("number too large") }
        return value
    }

    func slice(_ range: Range<Int>) throws -> Data {
        guard range.lowerBound >= 0, range.upperBound <= count else { throw MediaError.unreadable("ends too early") }
        return data.subdata(in: (data.startIndex + range.lowerBound)..<(data.startIndex + range.upperBound))
    }
}
