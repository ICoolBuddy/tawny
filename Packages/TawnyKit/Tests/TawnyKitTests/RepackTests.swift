import Foundation
import XCTest
@testable import TawnyKit

/// Needs the clips: TAWNY_CLIPS=<folder>. With TAWNY_OUT the results stay there, for a comparison frame by frame with ffmpeg.
final class RepackTests: XCTestCase {
    private var clips: URL!
    private var out: URL!

    override func setUpWithError() throws {
        guard let path = ProcessInfo.processInfo.environment["TAWNY_CLIPS"] else { throw XCTSkip("no clips") }
        clips = URL(fileURLWithPath: path)
        out = ProcessInfo.processInfo.environment["TAWNY_OUT"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    }

    func testVP9KeepsEverySample() throws {
        let webm = clips.appendingPathComponent("vp9-1080p30-opus-webm.webm"), mp4 = out.appendingPathComponent("vp9.mp4")
        try Repack.mp4(fromWebM: webm, to: mp4)
        let before = try XCTUnwrap(WebMReader(webm).video), after = try MP4Reader(mp4).video
        XCTAssertEqual(after.samples.count, 120)
        XCTAssertEqual(before.samples.map(\.size), after.samples.map(\.size))
        XCTAssertEqual(before.samples.map(\.isKey), after.samples.map(\.isKey))
        XCTAssertEqual(before.entry, after.entry)
        XCTAssertEqual([after.width, after.height], [1920, 1080])
        XCTAssertEqual(after.seconds, 4, accuracy: 0.05)
        let a = try Bytes(contentsOf: webm), b = try Bytes(contentsOf: mp4)
        for (x, y) in zip(before.samples, after.samples) {
            XCTAssertEqual(try a.slice(x.offset..<(x.offset + x.size)), try b.slice(y.offset..<(y.offset + y.size)))
        }
    }

    func testOriginalSoundUnderTheSitePicture() throws {
        let mp4 = clips.appendingPathComponent("h264-1080p30-aac.mp4"), webm = clips.appendingPathComponent("vp9-1080p30-opus-webm.webm")
        let result = out.appendingPathComponent("h264-opus.mp4")
        try Repack.mp4(pictureOf: mp4, soundOf: webm, to: result)
        let before = try MP4Reader(mp4).video, after = try MP4Reader(result).video
        XCTAssertEqual(before.entry, after.entry)
        XCTAssertEqual(before.samples.map { [$0.size, $0.duration, $0.shift] }, after.samples.map { [$0.size, $0.duration, $0.shift] })
        XCTAssertEqual(before.skip, after.skip)
    }

    /// The way by the iPhone: original to MP4, its sound alone, and that under the site's picture. The same as straight from the WebM, byte for byte.
    func testTheSoundAloneIsTheSame() throws {
        let mp4 = clips.appendingPathComponent("h264-1080p30-aac.mp4"), webm = clips.appendingPathComponent("vp9-1080p30-opus-webm.webm")
        let whole = out.appendingPathComponent("whole.mp4"), sound = out.appendingPathComponent("sound.mp4"), a = out.appendingPathComponent("a.mp4"), b = out.appendingPathComponent("b.mp4")
        try Repack.mp4(fromWebM: webm, to: whole)
        try Repack.sound(of: whole, to: sound)
        try Repack.mp4(pictureOf: mp4, soundOf: webm, to: a)
        try Repack.mp4(pictureOf: mp4, soundOf: sound, to: b)
        XCTAssertLessThan(try Data(contentsOf: sound).count * 5, try Data(contentsOf: whole).count)
        let one = try MP4Reader(a, sound: true).video, two = try MP4Reader(b, sound: true).video, x = try Bytes(contentsOf: a), y = try Bytes(contentsOf: b)
        XCTAssertGreaterThan(one.samples.count, 100)
        XCTAssertEqual(one.samples.map { [$0.size, $0.duration] }, two.samples.map { [$0.size, $0.duration] })
        XCTAssertEqual(one.entry, two.entry)
        XCTAssertEqual([one.skip, one.timescale], [two.skip, two.timescale])
        for (p, q) in zip(one.samples, two.samples) { XCTAssertEqual(try x.slice(p.offset..<(p.offset + p.size)), try y.slice(q.offset..<(q.offset + q.size))) }
    }

    func testFramesOutOfOrderSurvive() throws {
        // H.264 with B-frames: shown in another order than decoded.
        let track = try MP4Reader(clips.appendingPathComponent("h264-1440p30-opus.mp4")).video
        XCTAssertTrue(track.samples.contains { $0.shift != 0 })
    }

    func testSoundLongerThanThePictureIsRefused() throws {
        let long = clips.appendingPathComponent("long-h264-opus.mp4")
        XCTAssertThrowsError(try Repack.mp4(fromWebM: long, to: out.appendingPathComponent("x.mp4")))
    }

    func testDamagedFilesThrow() throws {
        let whole = try Data(contentsOf: clips.appendingPathComponent("vp9-1080p30-opus-webm.webm"))
        let file = out.appendingPathComponent("cut.webm")
        for length in [0, 3, 40, 200, 1000, whole.count / 2, whole.count - 1] {
            try whole.prefix(length).write(to: file)
            XCTAssertThrowsError(try WebMReader(file), "\(length) bytes")
        }
    }

    /// Changed bytes where the structure is: any answer is fine, but no crash, and it has to come soon. The same changes every time.
    func testChangedBytesNeverCrashOrHang() throws {
        var state: UInt64 = 0x9E3779B97F4A7C15
        func random(_ limit: Int) -> Int {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            return Int(state % UInt64(limit))
        }
        func find(_ mark: [UInt8], in data: Data) -> [Int] {
            var found: [Int] = [], from = data.startIndex
            while let range = data.range(of: Data(mark), in: from..<data.endIndex) { found.append(range.lowerBound); from = range.upperBound }
            return found
        }
        let url = clips.appendingPathComponent("x"), start = Date()
        let webm = try Data(contentsOf: clips.appendingPathComponent("vp9-1080p30-opus-webm.webm"))
        let clusters = find([0x1F, 0x43, 0xB6, 0x75], in: webm)
        XCTAssertFalse(clusters.isEmpty)
        var good = 0
        for _ in 0..<600 {
            var bad = webm
            for _ in 0..<(1 + random(3)) {
                let at = random(2) == 0 ? random(400) : clusters[random(clusters.count)] + random(40)
                bad[at] = random(3) == 0 ? 0xFF : UInt8(random(256))
            }
            if let reader = try? WebMReader(url, bytes: Bytes(bad)), reader.video != nil, reader.audio != nil { good += 1 }
        }
        XCTAssertGreaterThan(good, 30, "hardly any got past the first check, so nothing was tested")
        XCTAssertLessThan(good, 600)

        let mp4 = try Data(contentsOf: clips.appendingPathComponent("h264-1080p30-aac.mp4"))
        let tables = ["stsc", "stsz", "stts", "ctts", "stss", "stco", "elst", "mdhd", "tkhd", "stsd"].flatMap { find(Array($0.utf8), in: mp4) }
        good = 0
        for _ in 0..<600 {
            var bad = mp4
            for _ in 0..<(1 + random(3)) { bad[tables[random(tables.count)] + 4 + random(28)] = random(3) == 0 ? 0xFF : UInt8(random(256)) }
            if (try? MP4Reader(url, bytes: Bytes(bad))) != nil { good += 1 }
        }
        XCTAssertGreaterThan(good, 30)
        XCTAssertLessThan(good, 600)
        // The one that hung: a chunk said to hold four billion frames.
        var bad = mp4
        for at in find(Array("stsc".utf8), in: mp4) { bad.replaceSubrange((at + 16)..<(at + 20), with: [0xFF, 0xFF, 0xFF, 0xFF]) }
        _ = try? MP4Reader(url, bytes: Bytes(bad))
        XCTAssertLessThan(Date().timeIntervalSince(start), 60)
    }

    /// Pairs of <name>.webm and <name>.mp4 in TAWNY_REAL.
    func testRealPairs() throws {
        guard let path = ProcessInfo.processInfo.environment["TAWNY_REAL"] else { throw XCTSkip("no real files") }
        let files = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: path), includingPropertiesForKeys: nil)
        for webm in files where webm.pathExtension == "webm" {
            let name = webm.deletingPathExtension()
            let start = Date()
            try Repack.mp4(fromWebM: webm, to: out.appendingPathComponent(name.lastPathComponent + "-moved.mp4"))
            try Repack.mp4(pictureOf: name.appendingPathExtension("mp4"), soundOf: webm, to: out.appendingPathComponent(name.lastPathComponent + "-sound.mp4"))
            print("REAL \(name.lastPathComponent) \(Date().timeIntervalSince(start)) s")
        }
    }

    func testOpusLengths() {
        XCTAssertEqual(Codecs.opusDuration(Data([0xFC])), 960)          // CELT 20 ms, one frame
        XCTAssertEqual(Codecs.opusDuration(Data([0x18])), 2880)         // SILK 60 ms
        XCTAssertEqual(Codecs.opusDuration(Data([0xE3, 0x04])), 4 * 120) // 2.5 ms, four frames
        XCTAssertEqual(Codecs.opusDuration(Data()), 0)
    }

    func testVP9Levels() {
        XCTAssertEqual(Codecs.level(width: 1920, height: 1080, rate: 30), 40)
        XCTAssertEqual(Codecs.level(width: 1920, height: 1080, rate: 60), 41)
        XCTAssertEqual(Codecs.level(width: 3840, height: 2160, rate: 30), 50)
    }
}
