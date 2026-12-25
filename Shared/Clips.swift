import Foundation

/// A synthetic test clip from `scripts/make-clips.sh`.
struct Clip: Identifiable, Hashable {
    let id: String
    let ext: String
    let title: String

    init(_ id: String, _ title: String, ext: String = "mp4") {
        self.id = id
        self.title = title
        self.ext = ext
    }

    var url: URL? { Bundle.main.url(forResource: id, withExtension: ext) }

    static let all = [
        Clip("h264-1080p30-aac", "H.264 1080p, AAC"),
        Clip("h264-1080p30-opus", "H.264 1080p, Opus"),
        Clip("h264-1080p60-opus", "H.264 1080p60"),
        Clip("h264-1440p30-opus", "H.264 1440p"),
        Clip("hevc-1080p60-opus", "HEVC 1080p60"),
        Clip("hevc-1440p30-opus", "HEVC 1440p"),
        Clip("hevc-2160p30-opus", "HEVC 4K"),
        Clip("av1-1080p30-opus", "AV1 1080p"),
        Clip("vp9-1080p30-opus", "VP9 1080p"),
        Clip("vp9-1080p30-opus-webm", "VP9 1080p, WebM", ext: "webm"),
    ]

    static let long = Clip("long-h264-opus", "Sound test")
}
