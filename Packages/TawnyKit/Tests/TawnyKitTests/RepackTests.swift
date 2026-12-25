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
        // Changed bytes in the first part, where the structure is: any answer is fine, a crash is not.
        var random = SystemRandomNumberGenerator()
        for _ in 0..<100 {
            var bad = whole.prefix(60_000)
            for _ in 0..<4 { bad[Int.random(in: 0..<400, using: &random)] = UInt8.random(in: 0...255, using: &random) }
            try bad.write(to: file)
            _ = try? WebMReader(file)
        }
        let mp4 = try Data(contentsOf: clips.appendingPathComponent("h264-1080p30-aac.mp4"))
        for _ in 0..<100 {
            var bad = mp4
            for _ in 0..<4 { bad[Int.random(in: 0..<4000, using: &random)] = UInt8.random(in: 0...255, using: &random) }
            try bad.write(to: file)
            _ = try? MP4Reader(file)
        }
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
