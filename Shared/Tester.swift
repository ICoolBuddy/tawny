import AVFoundation
#if os(iOS)
import VideoToolbox
#else
import WatchKit
#endif

/// Plays every clip for two seconds and writes down what the system says about it and whether its clock ran.
/// It cannot see dropped frames: how smooth a clip looks is asked on `EyeTest`.
@MainActor
final class Tester: ObservableObject {
    let player = AVPlayer()
    @Published private(set) var current = ""
    @Published private(set) var isRunning = false

    func runAll() async {
        guard !isRunning else { return }
        isRunning = true
        Report.shared.add(system)
        for clip in Clip.all {
            current = clip.title
            Report.shared.add("\(clip.id): \(await check(clip))")
        }
        player.replaceCurrentItem(with: nil)
        Report.shared.add("all clips done")
        isRunning = false
    }

    private var system: String {
        #if os(iOS)
        let codecs: [(String, CMVideoCodecType)] = [("HEVC", kCMVideoCodecType_HEVC), ("AV1", kCMVideoCodecType_AV1), ("VP9", kCMVideoCodecType_VP9)]
        let hardware = codecs.map { "\($0.0) \(VTIsHardwareDecodeSupported($0.1) ? "yes" : "no")" }.joined(separator: ", ")
        return "\(ProcessInfo.processInfo.operatingSystemVersionString), decoded in hardware: \(hardware)"
        #else
        let screen = WKInterfaceDevice.current().screenBounds.size
        return "\(ProcessInfo.processInfo.operatingSystemVersionString), screen \(Int(screen.width)) x \(Int(screen.height)) points"
        #endif
    }

    private func check(_ clip: Clip) async -> String {
        guard let url = clip.url else { return "file missing" }
        let asset = AVURLAsset(url: url)
        var parts: [String] = []
        do {
            let (playable, tracks) = try await asset.load(.isPlayable, .tracks)
            parts.append(playable ? "playable" : "NOT playable")
            for track in tracks {
                let (plays, decodes) = try await track.load(.isPlayable, .isDecodable)
                let kind = track.mediaType == .video ? "picture" : "sound"
                parts.append("\(kind) \(plays ? "plays" : "no")/\(decodes ? "decodes" : "no")")
            }
        } catch {
            parts.append("load \(describe(error))")
        }
        parts.append(await play(AVPlayerItem(asset: asset)))
        #if os(iOS)
        parts.append(await Self.decodeAll(url))
        #endif
        return parts.joined(separator: ", ")
    }

    private func play(_ item: AVPlayerItem) async -> String {
        player.isMuted = true
        player.replaceCurrentItem(with: item)
        for _ in 0..<80 where item.status == .unknown { try? await Task.sleep(for: .milliseconds(100)) }
        guard item.status == .readyToPlay else {
            return item.error.map { "error \(describe($0))" } ?? "not ready after 8 s"
        }
        player.play()
        for _ in 0..<50 where player.currentTime().seconds <= 0 { try? await Task.sleep(for: .milliseconds(100)) }
        let from = player.currentTime().seconds, clock = Date.now
        try? await Task.sleep(for: .seconds(2))
        let ran = player.currentTime().seconds - from, took = Date.now.timeIntervalSince(clock)
        player.pause()
        let size = item.presentationSize
        return String(format: "ran %.2f of %.2f s, shown as %.0f x %.0f", ran, took, size.width, size.height)
            + (item.error.map { ", error \(describe($0))" } ?? "")
    }

    #if os(iOS)
    /// Reads every frame as fast as possible: what a conversion on the iPhone would start from.
    nonisolated private static func decodeAll(_ url: URL) async -> String {
        await Task.detached {
            do {
                let asset = AVURLAsset(url: url)
                guard let track = try await asset.loadTracks(withMediaType: .video).first else { return "reader: no picture" }
                let reader = try AVAssetReader(asset: asset)
                let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                ])
                guard reader.canAdd(output) else { return "reader: refused" }
                reader.add(output)
                let start = Date.now
                guard reader.startReading() else { return "reader: \(reader.error.map(describe) ?? "did not start")" }
                var frames = 0
                while let sample = output.copyNextSampleBuffer() {
                    if CMSampleBufferGetImageBuffer(sample) != nil { frames += 1 }
                }
                if let error = reader.error { return "reader: \(frames) frames, then \(describe(error))" }
                return String(format: "reader: %d frames, %.0f a second", frames, Double(frames) / max(Date.now.timeIntervalSince(start), 0.001))
            } catch {
                return "reader: \(describe(error))"
            }
        }.value
    }
    #endif
}
