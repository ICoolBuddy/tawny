import AVKit
import SwiftUI
import TawnyKit
import UIKit

/// The video itself: the player draws into this view's own layer, so the controls are ours.
struct VideoSurface: UIViewRepresentable {
    let player: AVPlayer
    var fills = false
    /// Whether there is a picture to see.
    var ready: @MainActor (Bool) -> Void = { _ in }
    var attach: @MainActor (AVPlayerLayer) -> Void = { _ in }

    final class Surface: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var stage: AVPlayerLayer { layer as! AVPlayerLayer }
        var watch: NSKeyValueObservation?
    }

    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        view.backgroundColor = .clear
        view.stage.player = player
        view.stage.videoGravity = fills ? .resizeAspectFill : .resizeAspect
        view.isUserInteractionEnabled = false
        let ready = ready
        view.watch = view.stage.observe(\.isReadyForDisplay, options: [.initial, .new]) { stage, _ in
            let shows = stage.isReadyForDisplay
            Task { @MainActor in ready(shows) }
        }
        attach(view.stage)
        if !fills {
            // Opened out of a list the layer is sometimes not taken up by the player while the view still grows: once more, then.
            Task { @MainActor [weak view] in
                for _ in 0..<6 {
                    try? await Task.sleep(for: .milliseconds(350))
                    guard let view, let player = view.stage.player else { return }
                    if view.stage.isReadyForDisplay { return }
                    if player.currentItem?.status == .readyToPlay { view.stage.player = nil; view.stage.player = player }
                }
            }
        }
        return view
    }

    func updateUIView(_ view: Surface, context: Context) {
        if view.stage.player !== player { view.stage.player = player }
    }

    /// The layer lets go of the player: two layers on one player can freeze it.
    static func dismantleUIView(_ view: Surface, coordinator: ()) {
        view.watch?.invalidate()
        // The small window of the system may still need the large one.
        if view.stage.videoGravity == .resizeAspectFill { view.stage.player = nil }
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
    @State private var drag: Scrub?
    @StateObject private var glance = Glance()

    init(play: Playback) {
        self.play = play
        _time = ObservedObject(wrappedValue: play.time)
    }

    var body: some View {
        let total = max(time.length, 0.001)
        let shown = drag.map { $0.place * max(time.length, 0) } ?? time.position
        let left = max(0, time.length - shown)
        HStack(spacing: 10) {
            Text(clock(shown)).frame(minWidth: 38, alignment: .leading)
            GeometryReader { space in
                let width = max(1, space.size.width), high: CGFloat = drag == nil ? 6 : 14
                let played = CGFloat(min(1, max(0, shown / total))), here = CGFloat(min(1, max(0, time.buffered)))
                ZStack(alignment: .leading) {
                    Color.white.opacity(0.22)
                    Color.white.opacity(0.28).frame(width: width * here)
                    Color.amber.frame(width: width * played)
                }
                .frame(height: high).clipShape(Capsule()).frame(maxHeight: .infinity)
                .animation(.easeOut(duration: 0.15), value: drag == nil)
                .contentShape(Rectangle())
                .highPriorityGesture(DragGesture(minimumDistance: 0).onChanged { value in
                    // A tap or the first touch goes there; from then on it is moved.
                    if drag == nil { drag = Scrub(place: value.startLocation.x / width, x: value.startLocation.x) }
                    drag?.moved(to: value.location.x, up: -value.location.y, width: width)
                    if !play.isScrubbing { play.isScrubbing = true }
                    if let drag, time.length >= 5 { glance.show(play.player.currentItem?.asset, at: drag.place * time.length) }
                }.onEnded { _ in
                    if let drag { play.seek(to: drag.place * time.length) }
                    drag = nil
                    glance.clear()
                    play.isScrubbing = false
                })
                .overlay(alignment: .bottomLeading) {
                    if let drag, time.length >= 5 {
                        VStack(spacing: 6) {
                            if let picture = glance.picture { Image(decorative: picture, scale: 1).resizable().scaledToFit().frame(maxWidth: 176, maxHeight: 200).clipShape(RoundedRectangle(cornerRadius: 12)).shadow(radius: 10) }
                            Text(clock(shown)).font(.title3.weight(.bold).monospacedDigit()).foregroundStyle(Color.words).shadow(radius: 4)
                        }
                        .frame(width: 176, alignment: .bottom).offset(x: min(width - 176, max(0, width * drag.place - 88)), y: -46).allowsHitTesting(false)
                    }
                }
            }
            Text(left > 0.5 ? "-" + clock(left) : clock(time.length)).frame(minWidth: 44, alignment: .trailing)
        }
        .font(.footnote.weight(.semibold).monospacedDigit()).foregroundStyle(Color.words)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Timeline")
        .accessibilityValue("\(clock(time.position)) of \(clock(time.length))")
        .accessibilityAdjustableAction { direction in
            switch direction { case .increment: play.skip(10); case .decrement: play.skip(-10); @unknown default: break }
        }
        .accessibilityIdentifier("video.timeline")
    }
}

/// Small pictures out of the video while one looks for a place. Rough ones: whole frames stand some seconds apart, and exact ones take too long.
@MainActor
private final class Glance: ObservableObject {
    @Published private(set) var picture: CGImage?
    private var maker: AVAssetImageGenerator?
    private var wanted: Double?
    private var working: Task<Void, Never>?

    func show(_ asset: AVAsset?, at second: Double) {
        guard let asset else { return }
        if maker?.asset !== asset {
            let new = AVAssetImageGenerator(asset: asset)
            new.maximumSize = CGSize(width: 352, height: 352)
            new.appliesPreferredTrackTransform = true
            new.requestedTimeToleranceBefore = CMTime(seconds: 1, preferredTimescale: 600)
            new.requestedTimeToleranceAfter = CMTime(seconds: 1, preferredTimescale: 600)
            maker = new
        }
        wanted = second
        guard working == nil else { return }
        // One at a time, always the last one asked for.
        working = Task {
            while let next = wanted, let maker, !Task.isCancelled {
                wanted = nil
                if let made = try? await maker.image(at: CMTime(seconds: next, preferredTimescale: 600)).image, !Task.isCancelled { picture = made }
            }
            working = nil
        }
    }

    func clear() {
        wanted = nil
        working?.cancel()
        working = nil
        maker = nil
        picture = nil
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
                Button { play.toggle() } label: {
                    Image(systemName: play.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 18, weight: .bold)).foregroundStyle(Color.words).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.safe)
                .accessibilityLabel(play.isPlaying ? "Pause" : "Play")
                .accessibilityIdentifier("mini.toggle")
                Button { play.step(1) } label: {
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
