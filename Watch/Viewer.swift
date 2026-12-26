import AVKit
import SwiftUI
import TawnyKit
import WatchKit

struct Opened: Identifiable {
    let post: Post
    let list: FeedModel
    var listens = false
    var id: Int { post.id }
}

extension View {
    func viewer(_ opened: Binding<Opened?>) -> some View { fullScreenCover(item: opened) { Viewer($0) } }
}

/// One post on the whole screen. Sideways: the next and previous one of the list. Down: close. Nothing of our own is drawn over it.
struct Viewer: View {
    @StateObject private var player: Player
    @Environment(\.dismiss) private var dismiss
    @State private var isZoomed = false
    @State private var isClosing = false
    @GestureState private var drag = CGSize.zero

    init(_ opened: Opened) { _player = StateObject(wrappedValue: Player(opened.post, in: opened.list, listens: opened.listens)) }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            page
                .id(player.post.id)
                .offset(isZoomed ? .zero : drag)
                .transition(.opacity)
        }
        .simultaneousGesture(swipe)
        .toolbar(.hidden, for: .navigationBar)
        ._statusBarHidden(true)
        .onAppear { player.start() }
        .onDisappear { player.close() }
        .onChange(of: player.post.id) { isZoomed = false }
        .accessibilityAction(named: "Close") { close() }
        .accessibilityAction(named: "Next") { move(1) }
        .accessibilityAction(named: "Previous") { move(-1) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("viewer")
        .privacyCover()
    }

    @ViewBuilder private var page: some View {
        switch player.post.kind {
        case .video: if !isClosing { if player.listens { ListenPage(player: player) } else { VideoPage(player: player) } }
        case .gif:
            if let url = Library.shared.file(for: player.post) ?? player.post.original.url { MovingPicture(url: url, small: player.post.small(webp: Pictures.readsWebp)).ignoresSafeArea() }
            next
        default:
            PhotoPage(post: player.post, isZoomed: $isZoomed)
            next
        }
    }

    /// Tapping thumb and finger together shows the next picture. On a video it plays and pauses.
    private var next: some View { HandTap { move(1) } }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 15)
            .updating($drag) { value, state, _ in
                let x = value.translation.width, y = value.translation.height
                state = abs(x) > abs(y) ? CGSize(width: x, height: 0) : CGSize(width: 0, height: max(0, y))
            }
            .onEnded { value in
                guard !isZoomed else { return }
                let x = value.translation.width, y = value.translation.height
                if y > abs(x) * 1.2, y > 55 || (y > 25 && value.predictedEndTranslation.height > 140) { close() } else if abs(x) > abs(y) * 1.2, abs(x) > 40 { move(x < 0 ? 1 : -1) }
            }
    }

    private func move(_ by: Int) {
        guard player.canStep(by) else { return WKInterfaceDevice.current().play(.click) }
        withAnimation(.easeOut(duration: 0.15)) { player.step(by) }
    }

    private func close() {
        guard !isClosing else { return }
        // The player goes first: still there, it would hold the crown while the cover closes.
        isClosing = true
        dismiss()
    }
}

/// An invisible button that only answers the hand gesture.
private struct HandTap: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) { Color.clear }
            .buttonStyle(.plain)
            .frame(width: 1, height: 1)
            .opacity(0)
            .accessibilityHidden(true)
            .handGestureShortcut(.primaryAction)
    }
}

/// A tap zooms in where it lands, a second one further, a third one out. A drag moves the zoomed picture. No crown: holding it would stop the swipe that closes.
private struct PhotoPage: View {
    let post: Post
    @Binding var isZoomed: Bool
    @State private var zoom = 1.0
    @State private var offset = CGSize.zero
    @State private var start = CGSize.zero
    @State private var isSharp = false

    /// As many points as the Watch's memory allows, for reading small text.
    private var fullPixels: Int {
        let width = Double(max(1, post.original.width)), height = Double(max(1, post.original.height))
        return Int(max(width, height) * min(1, (4_000_000 / (width * height)).squareRoot()))
    }

    private var url: URL? {
        if let saved = Library.shared.file(for: post) { return saved }
        return isSharp ? post.original.url : post.still(webp: Pictures.readsWebp) ?? post.original.url
    }

    var body: some View {
        GeometryReader { space in
            RemotePicture(url: url, small: post.small(webp: Pictures.readsWebp), pixels: isSharp ? fullPixels : 1000, mode: .fit)
                .frame(width: space.size.width, height: space.size.height)
                .scaleEffect(zoom)
                .offset(offset)
                .contentShape(Rectangle())
                .gesture(pan(space.size), including: zoom > 1 ? .all : .subviews)
                .onTapGesture { zoom(at: $0, space.size) }
        }
        .ignoresSafeArea()
        .accessibilityLabel("Picture")
        .accessibilityAddTraits(.isImage)
        .accessibilityIdentifier("photo")
    }

    private func zoom(at point: CGPoint, _ size: CGSize) {
        let old = zoom, new = old < 1.5 ? 2.5 : old < 4 ? 6 : 1
        // The version for screens is enough for the first step, when the original is a long wait.
        if new > 4 || post.size <= 4_000_000 { isSharp = true }
        withAnimation(.easeOut(duration: 0.2)) {
            zoom = new
            // The tapped spot stays under the finger.
            let x = point.x - size.width / 2, y = point.y - size.height / 2
            offset = new == 1 ? .zero : limited(CGSize(width: x - (x - offset.width) * new / old, height: y - (y - offset.height) * new / old), size)
        }
        start = offset
        isZoomed = new > 1
    }

    private func pan(_ size: CGSize) -> some Gesture {
        DragGesture()
            .onChanged { offset = limited(CGSize(width: start.width + $0.translation.width, height: start.height + $0.translation.height), size) }
            .onEnded { _ in start = offset }
    }

    /// The picture always covers the screen as far as it can.
    private func limited(_ wanted: CGSize, _ size: CGSize) -> CGSize {
        let width = min(size.width, size.height * post.aspect), height = width / max(0.01, post.aspect)
        let x = max(0, (width * zoom - size.width) / 2), y = max(0, (height * zoom - size.height) / 2)
        return CGSize(width: min(x, max(-x, wanted.width)), height: min(y, max(-y, wanted.height)))
    }
}

/// The system's player with its own controls; the crown is the volume.
private struct VideoPage: View {
    @ObservedObject var player: Player

    var body: some View {
        ZStack {
            VideoPlayer(player: player.player).ignoresSafeArea()
            if player.loading {
                RemotePicture(url: Library.shared.poster(for: player.post) ?? player.post.still(webp: Pictures.readsWebp), small: player.post.small(webp: Pictures.readsWebp), pixels: 700, mode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.black)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }
            if let text = player.failed {
                Button { player.retry() } label: { Label(text, systemImage: "arrow.clockwise") }.fixedSize()
            } else if player.loading || player.stalled {
                bar(player.stalled ? 1 : max(0.04, player.buffered)).opacity(player.stalled ? 0.4 : 1)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 10)
                    .accessibilityLabel("Loading")
            }
            VolumeLayer(player: player)
            HandTap { player.toggle() }
            #if DEBUG
            // For the UI test: the picture is really moving.
            if !player.loading { Text("on").font(.system(size: 6)).opacity(0.02).allowsHitTesting(false).accessibilityIdentifier("video.on") }
            #endif
        }
    }
}

private func bar(_ value: Double, width: Double = 90) -> some View {
    Capsule().fill(.white.opacity(0.25))
        .frame(width: width, height: 3)
        .overlay(alignment: .leading) { Capsule().fill(.white).frame(width: width * min(1, max(0, value)), height: 3) }
}

/// The crown is the volume; how loud it is shows for a moment.
private struct VolumeLayer: View {
    @ObservedObject var player: Player
    @State private var volume: Float?

    var body: some View {
        ZStack {
            if let volume {
                HStack(spacing: 6) {
                    Image(systemName: volume < 0.01 ? "speaker.slash.fill" : "speaker.wave.2.fill").font(.caption2).frame(width: 18)
                    bar(Double(volume))
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(.black.opacity(0.65), in: Capsule())
                .frame(maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, 30)
                .allowsHitTesting(false)
            }
            VolumeCrown()
                .frame(width: 40, height: 40)
                .opacity(0.02)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .task(id: player.volume) {
            guard shownOnce else { shownOnce = true; return }
            volume = player.volume
            try? await Task.sleep(for: .seconds(0.9))
            if !Task.isCancelled { volume = nil }
        }
    }

    /// Not for the value it opens with.
    @State private var shownOnce = false
}

/// A video without its picture: whose it is, how far, and the same controls the headphones have.
private struct ListenPage: View {
    @ObservedObject var player: Player

    var body: some View {
        ZStack {
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                VStack(spacing: 8) {
                    Image(systemName: "headphones").font(.title2).foregroundStyle(.tint)
                    Text(player.post.artists.first.map(readable) ?? "Unknown artist").lineLimit(1)
                    if let text = player.failed {
                        Button { player.retry() } label: { Label(text, systemImage: "arrow.clockwise") }.fixedSize()
                    } else {
                        bar(player.length > 0 ? player.position / player.length : 0, width: 130)
                        Text(player.loading ? "Loading" : "\(clock(player.position)) of \(clock(player.length))").font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    HStack(spacing: 6) {
                        control("backward.fill", "Previous video") { player.step(-1) }
                        control(player.runs ? "pause.fill" : "play.fill", player.runs ? "Pause" : "Play") { player.toggle() }
                        control("forward.fill", "Next video") { player.step(1) }
                    }
                }
                .padding(.horizontal, 6)
            }
            VolumeLayer(player: player)
            HandTap { player.toggle() }
            #if DEBUG
            // For the UI test: the sound is really running.
            if !player.loading { Text("on").font(.system(size: 6)).opacity(0.02).allowsHitTesting(false).accessibilityIdentifier("listen.on") }
            #endif
        }
    }

    private func control(_ image: String, _ name: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: image).font(.title3).frame(maxWidth: .infinity, minHeight: 50)
                .background(Color(white: 0.16), in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityIdentifier("listen.\(name)")
    }
}

/// WatchKit's volume control; SwiftUI has none. It takes the crown while it is there.
private struct VolumeCrown: WKInterfaceObjectRepresentable {
    func makeWKInterfaceObject(context: Context) -> WKInterfaceVolumeControl { WKInterfaceVolumeControl(origin: .local) }

    final class Coordinator { var isFocused = false }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func updateWKInterfaceObject(_ control: WKInterfaceVolumeControl, context: Context) {
        // Asking again while the crown turns would fight it.
        guard !context.coordinator.isFocused else { return }
        context.coordinator.isFocused = true
        control.focus()
    }

    /// A focused control that is just removed leaves the crown pointing nowhere.
    static func dismantleWKInterfaceObject(_ control: WKInterfaceVolumeControl, coordinator: Coordinator) { control.resignFocus() }
}
