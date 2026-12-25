import Foundation

enum Box {
    static func u16(_ n: Int) -> Data { number(n, 2) }
    static func u32(_ n: Int) -> Data { number(n, 4) }
    static func u64(_ n: Int) -> Data { number(n, 8) }

    private static func number(_ n: Int, _ bytes: Int) -> Data {
        let value = UInt64(bitPattern: Int64(n))
        return Data((0..<bytes).map { UInt8(truncatingIfNeeded: value >> UInt64(8 * (bytes - 1 - $0))) })
    }

    static func make(_ type: String, _ parts: Data...) -> Data {
        var result = u32(8 + parts.reduce(0) { $0 + $1.count }) + Data(type.utf8)
        for part in parts { result += part }
        return result
    }

    static func full(_ type: String, version: Int = 0, flags: Int = 0, _ parts: Data...) -> Data {
        make(type, u32(version << 24 | flags), parts.reduce(into: Data()) { $0 += $1 })
    }

    /// A table of numbers, each four bytes.
    static func table(_ values: [Int]) -> Data {
        var data = Data(capacity: values.count * 4)
        for value in values {
            let v = UInt32(truncatingIfNeeded: value)
            data.append(contentsOf: [UInt8(v >> 24), UInt8(v >> 16 & 255), UInt8(v >> 8 & 255), UInt8(v & 255)])
        }
        return data
    }
}

/// Writes tracks into a new MP4 without touching a single sample. The index comes first, so the file also starts quickly.
struct MP4Writer {
    private struct Chunk {
        let track: Int, samples: Range<Int>, time: Double, size: Int
        var offset = 0
    }

    private let tracks: [MediaTrack]
    private var chunks: [Chunk] = []
    private let movieScale = 1000

    init(_ tracks: [MediaTrack]) {
        self.tracks = tracks
        // Picture and sound in turns of half a second.
        for (index, track) in tracks.enumerated() {
            var start = 0, time = 0, chunkTime = 0, size = 0
            for (i, sample) in track.samples.enumerated() {
                size += sample.size
                time += sample.duration
                if (time - chunkTime) * 2 >= track.timescale || i == track.samples.count - 1 {
                    chunks.append(Chunk(track: index, samples: start..<(i + 1), time: track.delay + Double(chunkTime) / Double(track.timescale), size: size))
                    start = i + 1
                    chunkTime = time
                    size = 0
                }
            }
        }
        chunks.sort { ($0.time, $0.track) < ($1.time, $1.track) }
    }

    func write(to url: URL) throws {
        let ftyp = Box.make("ftyp", Data("isom".utf8), Box.u32(512), Data("isomiso2mp41".utf8))
        let content = chunks.reduce(0) { $0 + $1.size }
        let isLong = content > Int(UInt32.max) - 256 * 1024 * 1024
        var placed = chunks
        // The index has the same size whatever the places in it are.
        var at = ftyp.count + index(placed, isLong: isLong).count + (isLong ? 16 : 8)
        for i in placed.indices {
            placed[i].offset = at
            at += placed[i].size
        }
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        let out = try FileHandle(forWritingTo: url)
        defer { try? out.close() }
        try out.write(contentsOf: ftyp + index(placed, isLong: isLong))
        try out.write(contentsOf: isLong ? Box.u32(1) + Data("mdat".utf8) + Box.u64(content + 16) : Box.u32(content + 8) + Data("mdat".utf8))
        let sources = try tracks.map { try Bytes(contentsOf: $0.source) }
        var buffer = Data()
        for chunk in placed {
            for sample in tracks[chunk.track].samples[chunk.samples] {
                buffer += try sources[chunk.track].slice(sample.offset..<(sample.offset + sample.size))
            }
            if buffer.count > 1 << 20 {
                try out.write(contentsOf: buffer)
                buffer.removeAll(keepingCapacity: true)
            }
        }
        try out.write(contentsOf: buffer)
    }

    // MARK: Index

    private func index(_ chunks: [Chunk], isLong: Bool) -> Data {
        let length = tracks.map { movieTime($0.seconds) }.max() ?? 0
        let mvhd = Box.full("mvhd", Box.u32(0), Box.u32(0), Box.u32(movieScale), Box.u32(length), Box.u32(0x10000), Box.u16(0x100), Data(count: 10),
                            Self.identity, Data(count: 24), Box.u32(tracks.count + 1))
        let traks = tracks.indices.map { track in trak(track, chunks.filter { $0.track == track }, isLong: isLong) }
        return Box.make("moov", ([mvhd] + traks).reduce(into: Data()) { $0 += $1 })
    }

    private func movieTime(_ seconds: Double) -> Int { Int((seconds * Double(movieScale)).rounded()) }

    private static let identity = Box.table([0x10000, 0, 0, 0, 0x10000, 0, 0, 0, 0x40000000])

    private func trak(_ index: Int, _ chunks: [Chunk], isLong: Bool) -> Data {
        let track = tracks[index], isVideo = track.kind == .video, samples = track.samples, length = track.length
        let tkhd = Box.full("tkhd", flags: 3, Box.u32(0), Box.u32(0), Box.u32(index + 1), Box.u32(0), Box.u32(movieTime(track.seconds)), Data(count: 8),
                            Box.u16(0), Box.u16(isVideo ? 0 : 1), Box.u16(isVideo ? 0 : 0x100), Box.u16(0), track.matrix ?? Self.identity,
                            Box.u32(track.width << 16), Box.u32(track.height << 16))
        var edits: [Data] = []
        if movieTime(track.delay) > 0 { edits.append(Box.u32(movieTime(track.delay)) + Box.u32(-1) + Box.u32(0x10000)) }
        edits.append(Box.u32(movieTime(track.seconds - track.delay)) + Box.u32(track.skip) + Box.u32(0x10000))
        let edts = Box.make("edts", Box.full("elst", Box.u32(edits.count), edits.reduce(into: Data()) { $0 += $1 }))
        let mdhd = Box.full("mdhd", version: 1, Box.u64(0), Box.u64(0), Box.u32(track.timescale), Box.u64(length), Box.u16(0x55C4), Box.u16(0))
        let hdlr = Box.full("hdlr", Box.u32(0), Data((isVideo ? "vide" : "soun").utf8), Data(count: 13))
        let header = isVideo ? Box.full("vmhd", flags: 1, Data(count: 8)) : Box.full("smhd", Data(count: 4))
        let dinf = Box.make("dinf", Box.full("dref", Box.u32(1), Box.full("url ", flags: 1)))

        var stbl = Box.full("stsd", Box.u32(1), track.entry)
        let times = runs(samples.map(\.duration))
        stbl += Box.full("stts", Box.u32(times.count / 2), Box.table(times))
        if samples.contains(where: { $0.shift != 0 }) {
            let shifts = runs(samples.map(\.shift))
            stbl += Box.full("ctts", version: samples.contains { $0.shift < 0 } ? 1 : 0, Box.u32(shifts.count / 2), Box.table(shifts))
        }
        if isVideo, samples.contains(where: { !$0.isKey }) {
            let keys = samples.indices.filter { samples[$0].isKey }.map { $0 + 1 }
            stbl += Box.full("stss", Box.u32(keys.count), Box.table(keys))
        }
        var groups: [Int] = []
        for (i, chunk) in chunks.enumerated() where i == 0 || chunk.samples.count != chunks[i - 1].samples.count { groups += [i + 1, chunk.samples.count, 1] }
        stbl += Box.full("stsc", Box.u32(groups.count / 3), Box.table(groups))
        stbl += Box.full("stsz", Box.u32(0), Box.u32(samples.count), Box.table(samples.map(\.size)))
        stbl += isLong ? Box.full("co64", Box.u32(chunks.count), chunks.reduce(into: Data()) { $0 += Box.u64($1.offset) })
            : Box.full("stco", Box.u32(chunks.count), Box.table(chunks.map(\.offset)))
        if !isVideo {
            // Opus needs 80 ms before a jump target to sound right.
            stbl += Box.full("sgpd", version: 1, Data("roll".utf8), Box.u32(2), Box.u32(1), Box.u16(-4))
            stbl += Box.full("sbgp", Data("roll".utf8), Box.u32(1), Box.u32(samples.count), Box.u32(1))
        }
        let minf = Box.make("minf", header, dinf, Box.make("stbl", stbl))
        return Box.make("trak", tkhd, edts, Box.make("mdia", mdhd, hdlr, minf))
    }

    /// Count and value of each run of equal numbers.
    private func runs(_ values: [Int]) -> [Int] {
        var result: [Int] = []
        for value in values {
            if let last = result.last, last == value { result[result.count - 2] += 1 } else { result += [1, value] }
        }
        return result
    }
}
