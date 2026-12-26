import AVKit
import SwiftUI
import TawnyKit
import UIKit

/// The video itself: the player draws into this view's own layer, so the controls are ours.
struct VideoSurface: UIViewRepresentable {
    let player: AVPlayer
    let attach: @MainActor (AVPlayerLayer) -> Void

    final class Surface: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var stage: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        view.backgroundColor = .clear
        view.stage.player = player
        view.stage.videoGravity = .resizeAspect
        attach(view.stage)
        return view
    }

    func updateUIView(_ view: Surface, context: Context) {
        if view.stage.player !== player { view.stage.player = player }
        view.stage.videoGravity = .resizeAspect
    }
}

/// The system's AirPlay button, wearing the app's glass.
struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.prioritizesVideoDevices = true
        view.tintColor = .white
        return view
    }

    func updateUIView(_ view: AVRoutePickerView, context: Context) { view.prioritizesVideoDevices = true }
}

/// Elapsed and left, and the bar that is dragged to scrub. While a finger is on it, the time under the thumb is shown.
struct Timeline: View {
    let play: Playback
    @ObservedObject private var time: PlayTime
    @State private var drag: Double?

    init(play: Playback) {
        self.play = play
        _time = ObservedObject(wrappedValue: play.time)
    }

    var body: some View {
        let total = max(time.length, 0.001)
        let shown = drag.map { $0 * max(time.length, 0) } ?? time.position
        let left = max(0, time.length - shown)
        GeometryReader { space in
            let width = max(1, space.size.width)
            let played = CGFloat(min(1, max(0, shown / total)))
            let here = CGFloat(min(1, max(0, time.buffered)))
            VStack(spacing: 2) {
                HStack(spacing: 4) {
                    Text(clock(shown)).font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(Color.words)
                    Spacer(minLength: 0)
                    Text(left > 0.5 ? "-" + clock(left) : clock(time.length)).font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(Color.wordsSecond)
                }
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.18)).frame(height: 4)
                    Capsule().fill(Color.amber.opacity(0.45)).frame(width: width * here, height: 4)
                    Capsule().fill(Color.amber).frame(width: width * played, height: 4)
                    Circle().fill(Color.amber).frame(width: 9, height: 9).offset(x: min(width - 9, max(0, width * played - 4.5)))
                }
                .frame(height: 22)
                .contentShape(Rectangle())
                .highPriorityGesture(DragGesture(minimumDistance: 0).onChanged { value in
                    drag = Double(min(1, max(0, value.location.x / width)))
                    if !play.isScrubbing { play.isScrubbing = true }
                }.onEnded { _ in
                    if let target = drag { play.seek(to: target * time.length) }
                    drag = nil
                    play.isScrubbing = false
                })
            }
            .frame(width: width, height: space.size.height)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Timeline")
        .accessibilityValue("\(clock(time.position)) of \(clock(time.length))")
        .accessibilityAdjustableAction { direction in
            switch direction { case .increment: play.skip(10); case .decrement: play.skip(-10); @unknown default: break }
        }
        .accessibilityIdentifier("video.timeline")
    }
}

/// The button that turns the video to the wide view and back.
struct RotateButton: View {
    let size: CGFloat
    @Environment(\.verticalSizeClass) private var height
    private var isWide: Bool { height == .compact }

    var body: some View {
        Button { turn() } label: {
            Image(systemName: isWide ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right").font(.system(size: 17, weight: .bold))
                .foregroundStyle(Color.words).frame(width: size, height: 48).pane(.all, Color.paneHigh, corner: 16)
        }
        .buttonStyle(.safe)
        .accessibilityLabel(isWide ? "Portrait" : "Wide view")
        .accessibilityIdentifier("video.rotate")
    }

    private func turn() {
        Orientation.turn(isWide ? .portrait : .landscapeRight, then: .allButUpsideDown)
        Haptics.play(.click)
    }
}

/// The play and pause pane, the same in either way up.
struct PlayButton: View {
    @ObservedObject var play: Playback
    var width: CGFloat = 72

    var body: some View {
        Button { play.toggle(); Haptics.play(.click) } label: {
            Image(systemName: play.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 21, weight: .bold)).foregroundStyle(Color.ink)
                .frame(width: width, height: 48).pane(.all, Color.amber, corner: 16)
        }
        .buttonStyle(.safe)
        .accessibilityLabel(play.isPlaying ? "Pause" : "Play")
        .accessibilityIdentifier("video.toggle")
    }
}

struct MuteButton: View {
    let post: Post
    @ObservedObject var play: Playback
    var width: CGFloat = 48

    var body: some View {
        let off = play.isMuted || !post.hasSound
        Button { play.isMuted.toggle(); Haptics.play(.click) } label: {
            Image(systemName: off ? "speaker.slash.fill" : "speaker.wave.2.fill").font(.system(size: 18, weight: .semibold))
                .foregroundStyle(off ? Color.wordsThird : Color.words).frame(width: width, height: 48).pane(.all, Color.paneHigh, corner: 16)
        }
        .buttonStyle(.safe)
        .disabled(!post.hasSound)
        .accessibilityLabel(post.hasSound ? (play.isMuted ? "Unmute" : "Mute") : "No sound")
        .accessibilityIdentifier("video.mute")
    }
}

/// The row just above the bar, where the thumb already is: play, timeline, sound, turn.
struct VideoControls: View {
    let post: Post
    @ObservedObject var play: Playback

    var body: some View {
        HStack(spacing: 3) {
            PlayButton(play: play)
            Timeline(play: play).padding(.horizontal, 10).frame(maxWidth: .infinity).frame(height: 48).pane(.all, Color.paneHigh, corner: 16)
            MuteButton(post: post, play: play)
            RotateButton(size: 48)
        }
    }
}

/// In the wide view: both skips, play, the timeline, the sound and the way back upright.
struct WideBar: View {
    let post: Post
    @ObservedObject var play: Playback

    var body: some View {
        HStack(spacing: 3) {
            skip("gobackward.10", "Back 10 seconds", -10)
            PlayButton(play: play, width: 60)
            skip("goforward.10", "Forward 10 seconds", 10)
            Timeline(play: play).padding(.horizontal, 10).frame(maxWidth: .infinity).frame(height: 48).pane(.all, Color.paneHigh, corner: 16)
            MuteButton(post: post, play: play, width: 44)
            RotateButton(size: 44)
        }
    }

    private func skip(_ image: String, _ label: String, _ by: Double) -> some View {
        Button { play.skip(by); Haptics.play(.click) } label: {
            Image(systemName: image).font(.system(size: 18, weight: .semibold)).foregroundStyle(Color.words).frame(width: 42, height: 48).pane(.all, Color.paneHigh, corner: 16)
        }
        .buttonStyle(.safe)
        .accessibilityLabel(label)
    }
}

/// Above the tabs while a video goes on without its picture: tap for the picture, pause or take the next.
struct MiniPlayer: View {
    @ObservedObject private var play = Playback.shared
    let open: () -> Void

    var body: some View {
        if let post = play.post {
            HStack(spacing: 6) {
                Button(action: open) {
                    HStack(spacing: 10) {
                        PostPicture(post: post, url: Library.shared.poster(for: post), pixels: 200)
                            .frame(width: 42, height: 42).clipShape(RoundedRectangle(cornerRadius: 10))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(post.artists.first.map(readable) ?? "Video").font(.subheadline.weight(.semibold)).foregroundStyle(Color.words).lineLimit(1)
                            Text(play.failed ?? (play.listens ? "Sound only" : play.isPlaying ? "Playing" : "Paused")).font(.caption).foregroundStyle(Color.wordsSecond).lineLimit(1)
                        }
                        Spacer(minLength: 4)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.safe)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Video by \(post.artists.first.map(readable) ?? "Unknown artist")")
                .accessibilityIdentifier("mini.player")
                Button { play.toggle(); Haptics.play(.click) } label: {
                    Image(systemName: play.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 18, weight: .bold)).foregroundStyle(Color.words).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.safe)
                .accessibilityLabel(play.isPlaying ? "Pause" : "Play")
                .accessibilityIdentifier("mini.toggle")
                Button { play.step(1); Haptics.play(.click) } label: {
                    Image(systemName: "forward.end.fill").font(.system(size: 16, weight: .bold)).foregroundStyle(Color.words).frame(width: 40, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.safe)
                .accessibilityLabel("Next video")
                .accessibilityIdentifier("mini.next")
            }
            .padding(.horizontal, 12)
            .frame(height: 52)
        }
    }
}
