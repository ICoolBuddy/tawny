import AVKit
import SwiftUI
import TawnyKit
import WatchKit

struct Opened: Identifiable {
    let post: Post
    let list: FeedModel
    var listens = false
    var play: PlayContext?
    var id: Int { post.id }
}

extension View {
    /// With a namespace it grows out of the picture that was tapped.
    func viewer(_ opened: Binding<Opened?>, from pictures: Namespace.ID? = nil) -> some View { modifier(ViewerCover(opened: opened, pictures: pictures)) }
}

/// Trial: what leaves the crown alive on the page one comes to from the panel. 1: the panel is no sheet. 2: no panel at all. 3, 4: the page takes the crown again. 5: as it was, only closed.
var panelWay: Int {
    #if DEBUG
    UserDefaults.standard.integer(forKey: "panelWay")
    #else
    0
    #endif
}

private struct ViewerCover: ViewModifier {
    @Binding var opened: Opened?
    let pictures: Namespace.ID?
    @EnvironmentObject private var navigator: Navigator
    @Environment(\.accessibilityReduceMotion) private var isCalm
    /// Opened when the cover is gone: a page cannot be pushed under it.
    @State private var next: Route?

    func body(content: Content) -> some View {
        content.fullScreenCover(item: $opened, onDismiss: {
            guard let next else { return }
            self.next = nil
            navigator.path.append(next)
        }) { opened in
            if let pictures, !isCalm {
                Viewer(opened) { next = $0 }.navigationTransition(.zoom(sourceID: opened.post.id, in: pictures))
            } else { Viewer(opened) { next = $0 } }
        }
    }
}

/// One post on the whole screen. Sideways: the next and previous one of the list. Down: close. Up, or holding it: what can be done with it. Nothing of our own is drawn over it.
struct Viewer: View {
    @StateObject private var player: Player
    @Environment(\.dismiss) private var dismiss
    @State private var isZoomed = false
    @State private var isClosing = false
    @State private var showsPanel = false
    @State private var showsQueue = false
    /// Where to go when the panel has closed.
    @State private var chosen: Route?
    @State private var after: (() -> Void)?
    @State private var tells = false
    @AppStorage(Prefs.hasHeld) private var hasHeld = 0
    private let go: (Route) -> Void
    @GestureState private var drag = CGSize.zero

    init(_ opened: Opened, go: @escaping (Route) -> Void) {
        self.go = go
        _player = StateObject(wrappedValue: Player(opened.post, in: opened.list, listens: opened.listens, play: opened.play))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            page
                .id(player.post.id)
                .offset(isZoomed ? .zero : drag)
                .transition(.opacity)
        }
        .overlay(alignment: .bottom) {
            if tells {
                Text("Hold for votes and saving").font(.footnote.weight(.semibold)).foregroundStyle(Color.words).padding(.horizontal, 12).padding(.vertical, 6)
                    .background(.black.opacity(0.72), in: Capsule()).padding(.bottom, 8).transition(.opacity).allowsHitTesting(false)
            }
        }
        .simultaneousGesture(swipe)
        .simultaneousGesture(LongPressGesture(minimumDuration: 0.4).onEnded { _ in if !isZoomed, !player.listens { openPanel() } })
        .overlay {
            if showsPanel, panelWay == 1 {
                ZStack {
                    Color.black.opacity(0.72).ignoresSafeArea().onTapGesture { showsPanel = false }
                    panel { go($0); showsPanel = false; close() }.padding(.top, 34)
                }
                .transition(.opacity)
            }
        }
        .sheet(isPresented: Binding { showsPanel && panelWay != 1 } set: { showsPanel = $0 }, onDismiss: { if let chosen { go(chosen); self.chosen = nil; close() }; after?(); after = nil }) {
            panel { chosen = $0; showsPanel = false }
        }
        .sheet(isPresented: $showsQueue) { UpNext(player: player) }
        .task {
            // Twice, then never again.
            guard hasHeld < 2, !player.listens else { return }
            hasHeld += 1
            try? await Task.sleep(for: .seconds(0.8))
            withAnimation { tells = true }
            try? await Task.sleep(for: .seconds(3))
            withAnimation { tells = false }
        }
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

    /// What is chosen here happens when the panel is gone.
    private func panel(_ go: @escaping (Route) -> Void) -> some View {
        func then(_ work: @escaping () -> Void) { if panelWay == 1 { showsPanel = false; work() } else { after = work; showsPanel = false } }
        return ViewerPanel(post: player.post, go: go, listen: player.post.kind == .video && player.post.hasSound ? { then { player.toggleListening() } } : nil,
                           queue: player.play != nil ? { then { showsQueue = true } } : nil)
    }

    @ViewBuilder private var page: some View {
        switch player.post.kind {
        case .video: if !isClosing { if player.listens { ListenPage(player: player) { showsQueue = true } } else { VideoPage(player: player, sheets: showsPanel || showsQueue) } }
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
                if y > abs(x) * 1.2, y > 55 || (y > 25 && value.predictedEndTranslation.height > 140) { close() } else if y < -45, abs(y) > abs(x) * 1.2, !player.listens { openPanel() } else if abs(x) > abs(y) * 1.2, abs(x) > 40 { move(x < 0 ? 1 : -1) }
            }
    }

    private func move(_ by: Int) {
        guard player.canStep(by) else { return Haptics.play(.click) }
        withAnimation(.easeOut(duration: 0.15)) { player.step(by) }
    }

    private func openPanel() {
        guard !isClosing, !showsPanel else { return }
        if panelWay == 2 { go(.post(player.post)); return close() }
        hasHeld = 2
        tells = false
        Haptics.play(.click)
        showsPanel = true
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
    /// Something lies over it: afterwards the crown has to be taken again.
    let sheets: Bool
    @State private var place: String?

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
            VolumeLayer(player: player).id(sheets)
            if let place {
                Text(place).font(.footnote.weight(.semibold).monospacedDigit()).foregroundStyle(Color.words).padding(.horizontal, 10).padding(.vertical, 4).background(.black.opacity(0.65), in: Capsule())
                    .frame(maxHeight: .infinity, alignment: .top).padding(.top, 26).allowsHitTesting(false).transition(.opacity)
            }
            HandTap { player.toggle() }
            #if DEBUG
            // For the UI test: the picture is really moving.
            if !player.loading { Text("on").font(.system(size: 6)).opacity(0.02).allowsHitTesting(false).accessibilityIdentifier("video.on") }
            #endif
        }
        .task(id: player.post.id) { await tell() }
    }
}

extension VideoPage {
    /// Which one of the playlist this is, for a moment at every change.
    fileprivate func tell() async {
        guard let play = player.play else { return }
        withAnimation { place = play.place }
        try? await Task.sleep(for: .seconds(1.6))
        if !Task.isCancelled { withAnimation { place = nil } }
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

/// A video without its picture: whose it is, how far, what comes next, and the same controls the headphones have.
private struct ListenPage: View {
    @ObservedObject var player: Player
    let showQueue: () -> Void

    var body: some View {
        let tint = Tint(Washes.shared[player.post.id])
        ZStack {
            LinearGradient(colors: [tint.handle, .black], startPoint: .top, endPoint: .bottom).ignoresSafeArea().animation(.easeOut(duration: 0.4), value: player.post.id)
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                VStack(spacing: 6) {
                    HStack(spacing: 9) {
                        Button { player.toggleListening() } label: {
                            Color.clear.frame(width: 54, height: 54).overlay { SavedPicture(post: player.post, pixels: 130) }.clipShape(RoundedRectangle(cornerRadius: 12))
                                .overlay(alignment: .bottomTrailing) { Image(systemName: "eye").font(.system(size: 10, weight: .bold)).foregroundStyle(Color.words).frame(width: 20, height: 17).background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 5)).padding(3) }
                        }
                        .accessibilityLabel("Show the video").accessibilityIdentifier("listen.eye")
                        VStack(alignment: .leading, spacing: 1) {
                            Text(player.post.artists.first.map(readable) ?? "Unknown artist").font(.headline).lineLimit(1).minimumScaleFactor(0.8)
                            Text(player.play.map { "\($0.name), \($0.place)" } ?? "Listen").font(.footnote).foregroundStyle(Color.words.opacity(0.74)).lineLimit(2)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, 6)
                    if let text = player.failed {
                        Button { player.retry() } label: { RowLabel(image: "arrow.clockwise", title: text, color: .warn).pane() }
                    } else {
                        VStack(spacing: 2) {
                            progress
                            HStack {
                                Text(player.loading ? "Loading" : clock(player.position)).contentTransition(.identity)
                                Spacer()
                                if player.length > 0 { Text("-\(clock(max(0, player.length - player.position)))") }
                            }
                            .font(.footnote.monospacedDigit()).foregroundStyle(Color.words.opacity(0.74))
                        }
                        .padding(.horizontal, 8)
                    }
                    VStack(spacing: 2) {
                        HStack(spacing: 2) {
                            control("backward.fill", "Previous video", .topLeft) { player.step(-1) }
                            Button { player.toggle() } label: { Image(systemName: player.runs ? "pause.fill" : "play.fill").font(.system(size: 22, weight: .bold)).foregroundStyle(Color.ink).contentTransition(.symbolEffect(.replace)).frame(width: 78, height: 44).pane([], Color.amber) }
                                .accessibilityLabel(player.runs ? "Pause" : "Play").accessibilityIdentifier(player.runs ? "listen.Pause" : "listen.Play")
                            control("forward.fill", "Next video", .topRight) { player.step(1) }
                        }
                        ListenModes(player: player, showQueue: showQueue)
                    }
                }
                .foregroundStyle(Color.words)
                .padding(.horizontal, 4)
            }
            VolumeLayer(player: player)
            HandTap { player.toggle() }
            #if DEBUG
            // For the UI test: the sound is really running.
            if !player.loading { Text("on").font(.system(size: 6)).opacity(0.02).allowsHitTesting(false).accessibilityIdentifier("listen.on") }
            #endif
        }
        .buttonStyle(.safe)
    }

    private var progress: some View {
        let part = player.length > 0 ? player.position / player.length : 0
        return Group {
            if let play = player.play { Parts(lengths: play.posts.map { max(1, $0.duration ?? 1) }, at: play.queue.at, part: part, height: 7) } else { Parts(lengths: [1], at: 0, part: part, height: 7) }
        }
    }

    private func control(_ image: String, _ name: String, _ outer: Outer, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { Image(systemName: image).font(.system(size: 19, weight: .bold)).frame(maxWidth: .infinity, minHeight: 44).pane(outer, .white.opacity(0.12)) }
            .accessibilityLabel(name)
            .accessibilityIdentifier("listen.\(name)")
    }
}

/// Shuffle, repeat, falling asleep, what comes next. Amber means on.
private struct ListenModes: View {
    @ObservedObject var player: Player
    let showQueue: () -> Void

    var body: some View {
        HStack(spacing: 2) {
            if let play = player.play { QueueModes(play: play) }
            Button { player.nextSleep(); Haptics.play(.click) } label: { mode(asleep.0, asleep.1, player.sleep != .off).pane(player.play == nil ? .bottom : [], .white.opacity(0.12)) }
                .accessibilityLabel("Sleep timer").accessibilityValue(asleep.1 ?? (player.sleep == .off ? "Off" : "At the end of this video")).accessibilityIdentifier("listen.sleep")
            if player.play != nil {
                Button(action: showQueue) { mode("list.triangle", nil, false).pane(.bottomRight, .white.opacity(0.12)) }.accessibilityLabel("Up next").accessibilityIdentifier("listen.queue")
            }
        }
    }

    private var asleep: (String, String?) {
        switch player.sleep {
        case .off: ("moon", nil)
        case .minutes(let minutes, _): ("moon.fill", "\(minutes)")
        case .endOfVideo: ("moon.zzz.fill", nil)
        }
    }
}

private struct QueueModes: View {
    @ObservedObject var play: PlayContext
    var body: some View {
        Button { play.queue.shuffle(!play.queue.shuffles); Haptics.play(.click) } label: { mode("shuffle", nil, play.queue.shuffles).pane(.bottomLeft, .white.opacity(0.12)) }
            .accessibilityLabel("Shuffle").accessibilityAddTraits(play.queue.shuffles ? .isSelected : []).accessibilityIdentifier("listen.shuffle")
        Button { play.queue.again = play.queue.again == .all ? .one : play.queue.again == .one ? .off : .all; Haptics.play(.click) } label: { mode(play.queue.again == .one ? "repeat.1" : "repeat", nil, play.queue.again != .off).pane([], .white.opacity(0.12)) }
            .accessibilityLabel("Repeat").accessibilityValue(play.queue.again == .all ? "The list" : play.queue.again == .one ? "This video" : "Off").accessibilityIdentifier("listen.repeat")
    }
}

private func mode(_ image: String, _ text: String?, _ on: Bool) -> some View {
    HStack(spacing: 3) {
        Image(systemName: image)
        if let text { Text(text).font(.footnote.weight(.bold)) }
    }
    .font(.system(size: 16, weight: .semibold)).foregroundStyle(on ? Color.amber : .words).frame(maxWidth: .infinity, minHeight: 40)
}

private struct UpNext: View {
    @ObservedObject var player: Player
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            PanePage {
                if let play = player.play {
                    let entries = Library.shared.entries([play.queue.current] + play.queue.upcoming)
                    ForEach(spots("next", entries.map(\.id))) { spot in
                        let at = spot.at
                        Button { player.go(to: entries[at].id); dismiss() } label: { VideoRow(entry: entries[at], isOn: at == 0, outer: Outer.row(at, of: entries.count), shows: at == 0 ? "waveform" : nil) }
                            .accessibilityIdentifier("next.\(at)")
                    }
                }
            }
            .buttonStyle(.safe)
            .screenTitle("Up next")
        }
        .privacyCover()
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
