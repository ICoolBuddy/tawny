import Foundation

/// Finds the VP9 or AV1 picture and the Opus sound in a WebM file.
struct WebMReader {
    var video: MediaTrack?
    var audio: MediaTrack?

    private enum ID {
        static let segment = 0x18538067, info = 0x1549A966, tracks = 0x1654AE6B, cluster = 0x1F43B675
        /// Seek head, cues, tags, chapters, attachments: with the ones above, what can follow a cluster of unknown length.
        static let others: Set = [0x114D9B74, 0x1C53BB6B, 0x1254C367, 0x1043A770, 0x1941A469]
    }

    private struct Entry {
        var number = 0, type = 0, codec = "", setup = Data()
        var defaultDuration = 0
        var width = 0, height = 0, shownWidth = 0, shownHeight = 0, shownUnit = 0
        var matrix = 2, transfer = 2, primaries = 2, range = 0
        var isEncoded = false
    }

    private struct Block {
        var offset: Int, size: Int
        /// In timestamp units.
        var time: Int
        var isKey: Bool
    }

    private let url: URL
    private let file: Bytes
    private var scale = 1_000_000
    private var duration = 0.0
    private var entries: [Entry] = []
    private var blocks: [Int: [Block]] = [:]

    init(_ url: URL, soundOnly: Bool = false, bytes: Bytes? = nil) throws {
        self.url = url
        file = try bytes ?? Bytes(contentsOf: url)
        guard file.count > 4, try file.int(0, 4) == 0x1A45DFA3 else { throw MediaError.unreadable("not a WebM file") }
        for element in try elements(0..<file.count) where element.id == ID.segment { try readSegment(element.range) }
        // One picture and one sound track; more do not occur in practice.
        if !soundOnly, let entry = entries.first(where: { $0.type == 1 }) { video = try videoTrack(entry) }
        if let entry = entries.first(where: { $0.type == 2 }) { audio = try audioTrack(entry) }
    }

    // MARK: Elements

    private func size(_ at: Int) throws -> (value: Int?, length: Int) {
        let first = try file.int(at, 1)
        guard first > 0 else { throw MediaError.unreadable("bad element size") }
        let length = first.bitWidth - first.leadingZeroBitCount
        let bytes = 9 - length
        let raw = try file.uint(at, bytes)
        let mask = UInt64(1) << UInt64(7 * bytes) - 1
        return (raw & mask == mask ? nil : Int(raw & mask), bytes)
    }

    private func id(_ at: Int) throws -> (value: Int, length: Int) {
        let first = try file.int(at, 1)
        guard first >= 0x10 else { throw MediaError.unreadable("bad element") }
        let bytes = 9 - (first.bitWidth - first.leadingZeroBitCount)
        return (try file.int(at, bytes), bytes)
    }

    private func elements(_ range: Range<Int>) throws -> [(id: Int, range: Range<Int>)] {
        var at = range.lowerBound
        var result: [(id: Int, range: Range<Int>)] = []
        while at < range.upperBound {
            let id = try id(at), size = try size(at + id.length)
            let start = at + id.length + size.length
            let end = try size.value.map { start + $0 } ?? unknownEnd(of: id.value, from: start, limit: range.upperBound)
            guard start <= end, end <= range.upperBound else { throw MediaError.unreadable("file is not complete") }
            result.append((id.value, start..<end))
            at = end
        }
        return result
    }

    private func unknownEnd(of parent: Int, from start: Int, limit: Int) throws -> Int {
        guard parent == ID.cluster else { return limit }
        var at = start
        while at < limit {
            let id = try id(at)
            if id.value == ID.cluster || id.value == ID.info || id.value == ID.tracks || ID.others.contains(id.value) { return at }
            let size = try size(at + id.length)
            guard let value = size.value else { throw MediaError.unreadable("unknown length inside a cluster") }
            at += id.length + size.length + value
        }
        return min(at, limit)
    }

    private func number(_ range: Range<Int>) throws -> Int { try file.int(range.lowerBound, range.count) }

    // MARK: Content

    private mutating func readSegment(_ range: Range<Int>) throws {
        var infos: [Range<Int>] = [], tracks: [Range<Int>] = [], clusters: [Range<Int>] = []
        for (id, range) in try elements(range) {
            switch id {
            case ID.info: infos.append(range)
            case ID.tracks: tracks.append(range)
            case ID.cluster: clusters.append(range)
            default: break
            }
        }
        for info in infos {
            for (id, range) in try elements(info) {
                if id == 0x2AD7B1 {
                    scale = try number(range)
                    guard (1...1_000_000_000).contains(scale) else { throw MediaError.unsupported("time scale") }
                }
                if id == 0x4489 {
                    let raw = try file.uint(range.lowerBound, range.count)
                    duration = range.count == 4 ? Double(Float(bitPattern: UInt32(raw))) : Double(bitPattern: raw)
                }
            }
        }
        for list in tracks {
            for (id, range) in try elements(list) where id == 0xAE { entries.append(try readEntry(range)) }
        }
        for cluster in clusters { try readCluster(cluster) }
    }

    private func readEntry(_ range: Range<Int>) throws -> Entry {
        var entry = Entry()
        for (id, range) in try elements(range) {
            switch id {
            case 0xD7: entry.number = try number(range)
            case 0x83: entry.type = try number(range)
            case 0x86: entry.codec = String(decoding: try file.slice(range), as: UTF8.self).trimmingCharacters(in: ["\0"])
            case 0x63A2: entry.setup = try file.slice(range)
            case 0x23E383: entry.defaultDuration = try number(range)
            case 0x6D80: entry.isEncoded = true
            case 0xE0:
                for (id, range) in try elements(range) {
                    switch id {
                    case 0xB0: entry.width = try number(range)
                    case 0xBA: entry.height = try number(range)
                    case 0x54B0: entry.shownWidth = try number(range)
                    case 0x54BA: entry.shownHeight = try number(range)
                    case 0x54B2: entry.shownUnit = try number(range)
                    case 0x55B0:
                        for (id, range) in try elements(range) {
                            switch id {
                            case 0x55B1: entry.matrix = try number(range)
                            case 0x55B9: entry.range = try number(range)
                            case 0x55BA: entry.transfer = try number(range)
                            case 0x55BB: entry.primaries = try number(range)
                            default: break
                            }
                        }
                    default: break
                    }
                }
            default: break
            }
        }
        return entry
    }

    private mutating func readCluster(_ range: Range<Int>) throws {
        var time = 0
        var found: [(Int, Block)] = []
        for (id, range) in try elements(range) {
            switch id {
            case 0xE7:
                time = try number(range)
                // Eleven days: anything later is damage, and would not fit the sums below.
                guard Double(time) * Double(scale) < 1e15 else { throw MediaError.unreadable("bad time") }
            case 0xA3: found += try readBlock(range, clusterTime: time, isKey: nil)
            case 0xA0:
                var block: Range<Int>?, refers = false
                for (id, range) in try elements(range) {
                    if id == 0xA1 { block = range }
                    if id == 0xFB { refers = true }
                }
                if let block { found += try readBlock(block, clusterTime: time, isKey: !refers) }
            default: break
            }
        }
        for (track, block) in found { blocks[track, default: []].append(block) }
    }

    /// A block can hold several frames ("lacing").
    private func readBlock(_ range: Range<Int>, clusterTime: Int, isKey: Bool?) throws -> [(Int, Block)] {
        let track = try size(range.lowerBound)
        var at = range.lowerBound + track.length
        let time = clusterTime + Int(Int16(bitPattern: UInt16(try file.int(at, 2))))
        let flags = try file.int(at + 2, 1)
        at += 3
        var sizes: [Int] = []
        let lacing = flags >> 1 & 3
        if lacing != 0 {
            let frames = try file.int(at, 1) + 1
            at += 1
            switch lacing {
            case 1:
                for _ in 1..<max(frames, 1) {
                    var size = 0, part = 255
                    while part == 255 { part = try file.int(at, 1); size += part; at += 1 }
                    sizes.append(size)
                }
            case 3 where frames > 1:
                let first = try size(at)
                at += first.length
                sizes.append(first.value ?? 0)
                for _ in 2..<max(frames, 2) {
                    let raw = try size(at)
                    at += raw.length
                    guard let value = raw.value, value <= 2 * file.count else { throw MediaError.unreadable("bad block") }
                    sizes.append(sizes.last! + value - ((1 << (7 * raw.length - 1)) - 1))
                }
            case 2: sizes = Array(repeating: (range.upperBound - at) / frames, count: frames - 1)
            default: break
            }
        }
        sizes.append(range.upperBound - at - sizes.reduce(0, +))
        var result: [(Int, Block)] = []
        for size in sizes {
            guard size >= 0, at + size <= range.upperBound else { throw MediaError.unreadable("bad block") }
            result.append((track.value ?? 0, Block(offset: at, size: size, time: time, isKey: isKey ?? (flags & 0x80 != 0))))
            at += size
        }
        return result
    }

    // MARK: Tracks

    private func videoTrack(_ entry: Entry) throws -> MediaTrack {
        guard !entry.isEncoded else { throw MediaError.unsupported("encoded track") }
        guard let blocks = blocks[entry.number], let first = blocks.first, entry.width > 0, entry.height > 0 else {
            throw MediaError.unreadable("no picture")
        }
        guard max(entry.width, entry.height, entry.shownWidth, entry.shownHeight) <= 65_535 else { throw MediaError.unsupported("size") }
        // Units of the file are kept: nothing is rounded.
        let timescale = 1_000_000_000 / scale
        guard timescale > 0, timescale <= Int(Int32.max) else { throw MediaError.unsupported("time scale") }
        let end = Int(duration.isFinite ? min(max(duration, 0), 1e12) : 0)
        let usual = max(1, entry.defaultDuration > 0 ? entry.defaultDuration / scale
            : (blocks.count > 1 ? (blocks.last!.time - first.time) / (blocks.count - 1) : timescale / 25))
        var samples: [MediaTrack.Sample] = []
        samples.reserveCapacity(blocks.count)
        for (i, block) in blocks.enumerated() {
            let length = i + 1 < blocks.count ? blocks[i + 1].time - block.time : (end > block.time && end - block.time < 4 * usual ? end - block.time : usual)
            guard length >= 0 else { throw MediaError.unsupported("frames out of order") }
            samples.append(.init(offset: block.offset, size: block.size, duration: length, isKey: block.isKey))
        }
        let setup: Data
        let type: String
        switch entry.codec {
        case "V_VP9":
            let rate = Double(blocks.count) * Double(timescale) / Double(max(1, samples.reduce(0) { $0 + $1.duration }))
            type = "vp09"
            setup = try Codecs.vpcC(frame: file.slice(first.offset..<(first.offset + min(first.size, 32))), width: entry.width, height: entry.height, rate: rate,
                                    colour: (entry.primaries, entry.transfer, entry.matrix), isFullRange: entry.range == 2)
        case "V_AV1":
            guard entry.setup.count >= 4 else { throw MediaError.unsupported("AV1 without its header") }
            type = "av01"
            setup = Box.make("av1C", entry.setup)
        default: throw MediaError.unsupported(entry.codec)
        }
        var aspect = Data()
        if entry.shownUnit == 0, entry.shownWidth > 0, entry.shownHeight > 0, entry.shownWidth * entry.height != entry.shownHeight * entry.width {
            aspect = Box.make("pasp", Box.u32(entry.shownWidth * entry.height), Box.u32(entry.shownHeight * entry.width))
        }
        var track = MediaTrack(kind: .video, source: url, entry: Codecs.visualEntry(type, width: entry.width, height: entry.height, setup + aspect),
                               timescale: timescale, samples: samples, width: entry.width, height: entry.height)
        track.delay = max(0, Double(first.time) / Double(timescale))
        return track
    }

    private func audioTrack(_ entry: Entry) throws -> MediaTrack {
        guard !entry.isEncoded else { throw MediaError.unsupported("encoded track") }
        guard entry.codec == "A_OPUS" else { throw MediaError.unsupported(entry.codec) }
        guard let blocks = blocks[entry.number], let first = blocks.first else { throw MediaError.unreadable("no sound") }
        let head = try Codecs.opusEntry(entry.setup)
        let start = first.time * scale / 1000 * 48 / 1000
        var samples: [MediaTrack.Sample] = []
        samples.reserveCapacity(blocks.count)
        var position = start
        for block in blocks {
            guard block.size > 0 else { continue }
            let due = block.time * scale / 1000 * 48 / 1000
            // A hole in the sound: the packet before it lasts longer, so that picture and sound stay together.
            // Frames in one block share a time, and times are rounded, so small steps mean nothing.
            if due - position > 2400, !samples.isEmpty {
                samples[samples.count - 1].duration += due - position
                position = due
            }
            let length = Codecs.opusDuration(try file.slice(block.offset..<(block.offset + min(2, block.size))))
            samples.append(.init(offset: block.offset, size: block.size, duration: length))
            position += length
        }
        var track = MediaTrack(kind: .audio, source: url, entry: head.entry, timescale: 48000, samples: samples)
        track.skip = head.preSkip
        track.delay = max(0, Double(start) / 48000)
        return track
    }
}
