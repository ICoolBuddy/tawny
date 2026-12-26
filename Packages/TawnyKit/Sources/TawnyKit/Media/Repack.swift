import Foundation

/// Moves picture and sound between files without encoding anything again.
public enum Repack {
    /// A WebM with VP9 or AV1, and Opus or no sound, as an MP4 for the iPhone. The Watch shows no VP9 or AV1.
    public static func mp4(fromWebM webm: URL, to output: URL) throws {
        let reader = try WebMReader(webm)
        guard let video = reader.video else { throw MediaError.unreadable("no picture") }
        try MP4Writer([video] + (reader.audio.map { [$0] } ?? [])).write(to: output)
    }

    /// The picture of an MP4 with the original sound of the WebM it was made from. The sound may have been moved into an MP4 already.
    public static func mp4(pictureOf mp4: URL, soundOf other: URL, to output: URL) throws {
        let video = try MP4Reader(mp4).video
        guard let audio = try isWebM(other) ? WebMReader(other, soundOnly: true).audio : MP4Reader(other, sound: true).video else { throw MediaError.unreadable("no sound") }
        guard audio.seconds <= video.seconds + 2 else { throw MediaError.mismatch }
        try MP4Writer([video, audio]).write(to: output)
    }

    /// Only the sound of a video, unchanged: about a megabyte a minute, for the other device.
    public static func sound(of mp4: URL, to output: URL) throws { try MP4Writer([MP4Reader(mp4, sound: true).video]).write(to: output) }

    private static func isWebM(_ file: URL) throws -> Bool {
        let bytes = try Bytes(contentsOf: file)
        return try bytes.count >= 4 && bytes.uint(0, 4) == 0x1A45DFA3
    }
}
