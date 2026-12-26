import Foundation

/// Finds the picture or the sound of an ordinary MP4, to put it into a new file unchanged.
struct MP4Reader {
    /// The picture, or the sound when that was asked for.
    let video: MediaTrack

    private struct Found { let type: String; let body: Range<Int>; let start: Int }

    init(_ url: URL, bytes: Bytes? = nil, sound: Bool = false) throws {
        let file = try bytes ?? Bytes(contentsOf: url)

        func boxes(_ range: Range<Int>) throws -> [Found] {
            var at = range.lowerBound, result: [Found] = []
            while at + 8 <= range.upperBound {
                var size = try file.int(at, 4), header = 8
                if size == 1 { size = try file.int(at + 8, 8); header = 16 }
                if size == 0 { size = range.upperBound - at }
                guard size >= header, size <= range.upperBound - at else { throw MediaError.unreadable("file is not complete") }
                result.append(Found(type: String(decoding: try file.slice((at + 4)..<(at + 8)), as: UTF8.self), body: (at + header)..<(at + size), start: at))
                at += size
            }
            return result
        }
        func child(_ path: [String], of range: Range<Int>) throws -> Range<Int>? {
            var range = range
            for type in path {
                guard let next = try boxes(range).first(where: { $0.type == type }) else { return nil }
                range = next.body
            }
            return range
        }
        /// The rows of a table box, after `head` bytes and the count.
        func rows(_ box: Range<Int>, head: Int = 4, width: Int) throws -> (count: Int, start: Int) {
            let count = try file.int(box.lowerBound + head, 4), start = box.lowerBound + head + 4
            guard count <= (box.upperBound - start) / max(width, 1) else { throw MediaError.unreadable("bad table") }
            return (count, start)
        }

        let top = try boxes(0..<file.count)
        guard let moov = top.first(where: { $0.type == "moov" })?.body else { throw MediaError.unreadable("not an MP4 file") }
        guard !top.contains(where: { $0.type == "moof" }) else { throw MediaError.unsupported("fragmented MP4") }
        let mvhd = try child(["mvhd"], of: moov)
        let movieScale = try mvhd.map { try file.int($0.lowerBound + (try file.int($0.lowerBound, 1) == 1 ? 20 : 12), 4) } ?? 1000

        for trak in try boxes(moov) where trak.type == "trak" {
            guard let mdia = try child(["mdia"], of: trak.body), let hdlr = try child(["hdlr"], of: mdia),
                  try file.slice((hdlr.lowerBound + 8)..<(hdlr.lowerBound + 12)) == Data((sound ? "soun" : "vide").utf8) else { continue }
            guard let mdhd = try child(["mdhd"], of: mdia), let tkhd = try child(["tkhd"], of: trak.body), let stbl = try child(["minf", "stbl"], of: mdia),
                  let stsd = try child(["stsd"], of: stbl), let stts = try child(["stts"], of: stbl), let stsz = try child(["stsz"], of: stbl),
                  let stsc = try child(["stsc"], of: stbl) else { throw MediaError.unreadable("no index") }
            let timescale = try file.int(mdhd.lowerBound + (try file.int(mdhd.lowerBound, 1) == 1 ? 20 : 12), 4)
            guard timescale > 0, try file.int(stsd.lowerBound + 4, 4) == 1, let entry = try boxes((stsd.lowerBound + 8)..<stsd.upperBound).first else {
                throw MediaError.unsupported("several formats")
            }

            let fixed = try file.int(stsz.lowerBound + 4, 4)
            let sizes = try rows(stsz, head: 8, width: fixed == 0 ? 4 : 0)
            guard sizes.count > 0, sizes.count < 5_000_000 else { throw MediaError.unreadable("no picture") }
            var samples: [MediaTrack.Sample] = try (0..<sizes.count).map {
                .init(offset: 0, size: fixed == 0 ? try file.int(sizes.start + 4 * $0, 4) : fixed, duration: 0)
            }

            /// Runs of equal values, one after the other over all samples.
            func spread(_ box: Range<Int>, _ set: (inout MediaTrack.Sample, Int) throws -> Void) throws {
                let table = try rows(box, width: 8)
                var at = 0
                for row in 0..<table.count {
                    let count = try file.int(table.start + 8 * row, 4), value = try file.int(table.start + 8 * row + 4, 4)
                    guard count <= samples.count - at else { throw MediaError.unreadable("bad table") }
                    for i in at..<(at + count) { try set(&samples[i], value) }
                    at += count
                }
            }
            try spread(stts) { $0.duration = $1 }
            if let ctts = try child(["ctts"], of: stbl) { try spread(ctts) { $0.shift = Int(Int32(truncatingIfNeeded: $1)) } }
            if let stss = try child(["stss"], of: stbl) {
                for i in samples.indices { samples[i].isKey = false }
                let table = try rows(stss, width: 4)
                for row in 0..<table.count {
                    let index = try file.int(table.start + 4 * row, 4) - 1
                    if samples.indices.contains(index) { samples[index].isKey = true }
                }
            }

            let co64 = try child(["co64"], of: stbl)
            guard let offsets = try co64 ?? child(["stco"], of: stbl) else { throw MediaError.unreadable("no index") }
            let width = co64 == nil ? 4 : 8
            let chunks = try rows(offsets, width: width), groups = try rows(stsc, width: 12)
            var sample = 0
            for group in 0..<groups.count {
                let first = try file.int(groups.start + 12 * group, 4), each = try file.int(groups.start + 12 * group + 4, 4)
                let next = group + 1 < groups.count ? try file.int(groups.start + 12 * (group + 1), 4) : chunks.count + 1
                guard first >= 1, next >= first, next <= chunks.count + 1 else { throw MediaError.unreadable("bad index") }
                for chunk in first..<next {
                    var offset = try file.int(chunks.start + width * (chunk - 1), width)
                    guard offset <= file.count else { throw MediaError.unreadable("file is not complete") }
                    // A damaged number here can be in the billions.
                    for _ in 0..<min(each, samples.count - sample) {
                        samples[sample].offset = offset
                        offset += samples[sample].size
                        guard offset <= file.count else { throw MediaError.unreadable("file is not complete") }
                        sample += 1
                    }
                }
            }
            guard sample == samples.count else { throw MediaError.unreadable("bad index") }

            let isLong = try file.int(tkhd.lowerBound, 1) == 1
            let matrix = tkhd.lowerBound + (isLong ? 52 : 40)
            var track = MediaTrack(kind: sound ? .audio : .video, source: url, entry: try file.slice(entry.start..<entry.body.upperBound), timescale: timescale, samples: samples,
                                   width: try file.int(matrix + 36, 2), height: try file.int(matrix + 40, 2), matrix: try file.slice(matrix..<(matrix + 36)))
            if let elst = try child(["edts", "elst"], of: trak.body) {
                let isLong = try file.int(elst.lowerBound, 1) == 1, size = isLong ? 8 : 4
                let table = try rows(elst, width: 2 * size + 4)
                for row in 0..<table.count {
                    let at = table.start + row * (2 * size + 4)
                    let start = isLong ? Int(Int64(bitPattern: try file.uint(at + size, 8))) : Int(Int32(truncatingIfNeeded: try file.int(at + size, 4)))
                    if start >= 0 { track.skip = start; break }
                    track.delay += Double(try file.int(at, size)) / Double(max(1, movieScale))
                }
            }
            video = track
            return
        }
        throw MediaError.unreadable(sound ? "no sound" : "no picture")
    }
}
