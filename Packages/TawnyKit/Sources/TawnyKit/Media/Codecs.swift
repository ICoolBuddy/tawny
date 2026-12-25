import Foundation

/// How VP9, AV1 and Opus are described in an MP4.
enum Codecs {
    static func visualEntry(_ type: String, width: Int, height: Int, _ setup: Data) -> Data {
        Box.make(type, Data(count: 6), Box.u16(1), Data(count: 16), Box.u16(width), Box.u16(height), Box.u32(0x480000), Box.u32(0x480000),
                 Data(count: 4), Box.u16(1), Data(count: 32), Box.u16(0x18), Box.u16(0xFFFF), setup)
    }

    /// WebM has no VP9 header of its own: profile, depth and colours are read from the first frame.
    static func vpcC(frame: Data, width: Int, height: Int, rate: Double, colour: (Int, Int, Int), isFullRange: Bool) throws -> Data {
        var bits = Bits(frame)
        guard try bits.read(2) == 2 else { throw MediaError.unreadable("not a VP9 frame") }
        let low = try bits.read(1), high = try bits.read(1)
        let profile = high << 1 | low
        if profile == 3 { _ = try bits.read(1) }
        guard try bits.read(1) == 0, try bits.read(1) == 0 else { throw MediaError.unsupported("VP9 without a key frame first") }
        _ = try bits.read(2)
        guard try bits.read(24) == 0x498342 else { throw MediaError.unreadable("not a VP9 key frame") }
        let depth = profile >= 2 ? (try bits.read(1) == 1 ? 12 : 10) : 8
        let space = try bits.read(3)
        var full = isFullRange, chroma = 1
        if space != 7 {
            full = try bits.read(1) == 1 || full
            if profile == 1 || profile == 3 {
                let x = try bits.read(1), y = try bits.read(1)
                chroma = x == 1 ? (y == 1 ? 1 : 2) : 3
            }
        } else {
            full = true
            chroma = 3
        }
        // Without colours in the file, the frame knows the most common ones.
        let known: [Int: (Int, Int, Int)] = [1: (6, 6, 6), 2: (1, 1, 1), 3: (6, 6, 6), 4: (7, 7, 7), 5: (9, 14, 9), 7: (1, 13, 0)]
        let c = colour == (2, 2, 2) ? known[space] ?? colour : colour
        return Box.full("vpcC", version: 1, Data([UInt8(profile), level(width: width, height: height, rate: rate),
            UInt8(depth << 4 | chroma << 1 | (full ? 1 : 0)), UInt8(truncatingIfNeeded: c.0), UInt8(truncatingIfNeeded: c.1), UInt8(truncatingIfNeeded: c.2), 0, 0]))
    }

    /// The smallest VP9 level that holds this size and speed.
    static func level(width: Int, height: Int, rate: Double) -> UInt8 {
        let levels: [(UInt8, Int, Double)] = [(10, 36864, 829440), (11, 73728, 2764800), (20, 122880, 4608000), (21, 245760, 9216000), (30, 552960, 20736000),
            (31, 983040, 36864000), (40, 2228224, 83558400), (41, 2228224, 160432128), (50, 8912896, 311951360), (51, 8912896, 588251136),
            (52, 8912896, 1176502272), (60, 35651584, 1176502272), (61, 35651584, 2353004544), (62, 35651584, 4706009088)]
        let size = width * height
        return levels.first { size <= $0.1 && Double(size) * rate <= $0.2 }?.0 ?? 62
    }

    static func opusEntry(_ head: Data) throws -> (entry: Data, preSkip: Int) {
        let h = [UInt8](head)
        guard h.count >= 19, h.starts(with: Array("OpusHead".utf8)) else { throw MediaError.unreadable("no Opus header") }
        let channels = h[9], preSkip = Int(h[10]) | Int(h[11]) << 8
        // The same fields as in the WebM, with the bytes of each number turned around.
        var setup = Data([0, channels, h[11], h[10], h[15], h[14], h[13], h[12], h[17], h[16], h[18]])
        if h[18] != 0 {
            guard h.count >= 21 + Int(channels) else { throw MediaError.unreadable("bad Opus header") }
            setup += Data(h[19..<(21 + Int(channels))])
        }
        let entry = Box.make("Opus", Data(count: 6), Box.u16(1), Data(count: 8), Box.u16(Int(channels)), Box.u16(16), Data(count: 4), Box.u32(48000 << 16),
                             Box.make("dOps", setup))
        return (entry, preSkip)
    }

    /// The length of an Opus packet at 48 kHz, from its first two bytes.
    static func opusDuration(_ packet: Data) -> Int {
        let p = [UInt8](packet)
        guard let first = p.first else { return 0 }
        let config = Int(first >> 3)
        let frame = config < 12 ? [480, 960, 1920, 2880][config & 3] : config < 16 ? [480, 960][config & 1] : [120, 240, 480, 960][config & 3]
        switch first & 3 {
        case 0: return frame
        case 1, 2: return 2 * frame
        default: return p.count > 1 ? Int(p[1] & 63) * frame : 0
        }
    }

    private struct Bits {
        let bytes: [UInt8]
        var at = 0
        init(_ data: Data) { bytes = [UInt8](data) }

        mutating func read(_ count: Int) throws -> Int {
            var value = 0
            for _ in 0..<count {
                guard at < bytes.count * 8 else { throw MediaError.unreadable("frame too short") }
                value = value << 1 | Int(bytes[at / 8] >> UInt8(7 - at % 8) & 1)
                at += 1
            }
            return value
        }
    }
}
