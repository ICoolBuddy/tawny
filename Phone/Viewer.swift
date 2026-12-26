import AVKit
import SwiftUI
import TawnyKit

struct Opened: Identifiable {
    let post: Post
    let list: FeedModel
    var id: Int { post.id }
}

extension View {
    /// With a namespace it grows out of the picture that was tapped, and goes back into it when it is pulled down.
    func viewer(_ opened: Binding<Opened?>, from pictures: Namespace.ID? = nil) -> some View { modifier(ViewerCover(opened: opened, pictures: pictures)) }
}

private struct ViewerCover: ViewModifier {
    @Binding var opened: Opened?
    let pictures: Namespace.ID?
    @EnvironmentObject private var navigator: Navigator
    @Environment(\.accessibilityReduceMotion) private var isCalm
    /// Opened when the cover is gone: a page cannot be pushed under it.
    @State private var next: Route?

    func body(content: Content) -> some View {
        content.fullScreenCover(item: $opened, onDismiss: { if let next { self.next = nil; navigator.path.append(next) }; Door.shared.viewerClosed() }) { one in
            if let pictures, !isCalm {
                Viewer(one) { next = $0; opened = nil }.navigationTransition(.zoom(sourceID: one.post.id, in: pictures))
            } else { Viewer(one) { next = $0; opened = nil } }
        }
    }
}

/// One post on the whole screen. Sideways: the next one of the list. Down: close. Two fingers or two taps: closer. A tap: nothing but the picture.
struct Viewer: View {
    let opened: Opened
    let go: (Route) -> Void
    @ObservedObject private var list: FeedModel
    @ObservedObject private var play = Playback.shared
    @ObservedObject private var sound = Sound.shared
    @State private var at: Int?
    @State private var isBare = false
    /// The controls went by themselves, not by a tap: the next post begins with them again.
    @State private var wentAlone = false
    @State private var touches = 0
    @State private var hasMenu = false
    @Environment(\.accessibilityVoiceOverEnabled) private var speaks
    @State private var isZoomed = false
    @State private var isMoving = false
    @State private var stand = Stand(x: 0, width: 0)
    @State private var straightening: Task<Void, Never>?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var height

    private var isWide: Bool { height == .compact }

    init(_ opened: Opened, go: @escaping (Route) -> Void) {
        self.opened = opened
        self.go = go
        list = opened.list
        _at = State(initialValue: opened.post.id)
    }

    private var post: Post { list.posts.first { $0.id == at } ?? opened.post }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            ScrollViewReader { pages in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(list.posts) { post in
                        ViewerPage(post: post, isOn: post.id == at, isZoomed: $isZoomed, list: list) { hasMenu = false; wentAlone = false; withAnimation(.easeOut(duration: 0.2)) { isBare.toggle() } }.containerRelativeFrame([.horizontal, .vertical])
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging).scrollPosition(id: $at).scrollIndicators(.hidden).scrollDisabled(isZoomed)
            // Growing out of the list it sometimes ends at the first post, under the name of the right one.
            .onScrollPhaseChange { _, now in isMoving = now != .idle; if !isMoving { straighten(pages) } }
            .onScrollGeometryChange(for: Stand.self) { Stand(x: $0.contentOffset.x, width: $0.containerSize.width) } action: { _, now in stand = now; straighten(pages) }
            .ignoresSafeArea()
            // On the list only: around everything it would replace the names of the buttons.
            .accessibilityIdentifier("viewer")
            }
        }
        .overlay { if !isBare, post.kind == .video { middle.transition(.opacity) } }
        .overlay(alignment: .top) { if !isBare { top.simultaneousGesture(TapGesture().onEnded { touches += 1 }).transition(.opacity) } }
        .overlay(alignment: .bottom) { if !isBare { bottom.simultaneousGesture(TapGesture().onEnded { touches += 1 }).transition(.opacity) } }
        .task(id: Calm(post: post.id, isBare: isBare, goes: play.isPlaying && !play.isLoading, touches: touches, waits: play.isScrubbing || hasMenu)) { await vanish() }
        .statusBarHidden(isBare)
        .persistentSystemOverlays(isBare ? .hidden : .automatic)
        .onAppear { play.shown(); orient() }
        .onChange(of: post.id) { _, _ in
            orient()
            hasMenu = false
            if wentAlone { wentAlone = false; withAnimation(.easeOut(duration: 0.2)) { isBare = false } }
        }
        .onChange(of: at) { _, now in
            guard let now, let place = list.posts.firstIndex(where: { $0.id == now }) else { return }
            list.lastOpened = now
            if place + 6 > list.posts.count { Task { await list.more() } }
            let next = list.posts.dropFirst(place + 1).prefix(2).compactMap { $0.still(webp: Pictures.readsWebp, for: Device.appetite) }
            Task { await Loader.shared.plan(next.map { Want($0, .aheadLarge) }) }
        }
        // Another video began by itself: the end of this one, or the headphones.
        .onChange(of: play.post?.id) { _, now in
            guard let now, now != at, play.list === list, list.posts.contains(where: { $0.id == now }) else { return }
            withAnimation(.snappy) { at = now }
        }
        .onDisappear { closed() }
    }

    private struct Stand: Equatable { let x: CGFloat, width: CGFloat }

    /// Nobody drags it, and it stands at another post than the one it names: there, without a movement.
    private func straighten(_ pages: ScrollViewProxy) {
        straightening?.cancel()
        guard !isMoving else { return }
        straightening = Task {
            // A finger or an animation that is about to begin says so first.
            try? await Task.sleep(for: .milliseconds(60))
            guard !Task.isCancelled, !isMoving, stand.width > 0, let at, let place = list.posts.firstIndex(where: { $0.id == at }), abs(stand.x - CGFloat(place) * stand.width) > 1 else { return }
            Log.add("viewer: put right")
            pages.scrollTo(at, anchor: .leading)
        }
    }

    /// Anything in here that changes starts the time anew.
    private struct Calm: Equatable { let post: Int, isBare: Bool, goes: Bool, touches: Int, waits: Bool }

    /// While a video plays and nobody touches anything, its controls go after three seconds. A tap brings them back.
    private func vanish() async {
        guard post.kind == .video, !isBare, play.isPlaying, !play.isLoading, play.failed == nil, !play.isScrubbing, !hasMenu, !speaks else { return }
        #if DEBUG
        // The tests are slower than that; one of them asks for it.
        if Demo.isOn, !UserDefaults.standard.bool(forKey: "TawnyDemoVanish") { return }
        #endif
        try? await Task.sleep(for: .seconds(3))
        guard !Task.isCancelled else { return }
        wentAlone = true
        withAnimation(.easeOut(duration: 0.35)) { isBare = true }
    }

    /// In the middle, where both thumbs reach.
    @ViewBuilder private var middle: some View {
        if play.post?.id == post.id, play.failed == nil {
            HStack(spacing: 40) {
                skip("gobackward.10", "Back 10 seconds", -10)
                Button { play.toggle(); touches += 1 } label: {
                    Image(systemName: play.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 30, weight: .bold)).contentTransition(.symbolEffect(.replace)).foregroundStyle(Color.words)
                        .frame(width: 72, height: 72).glassEffect(.regular.interactive(), in: Circle()).contentShape(Circle())
                }
                .accessibilityLabel(play.isPlaying ? "Pause" : "Play").accessibilityIdentifier("video.toggle")
                skip("goforward.10", "Forward 10 seconds", 10)
            }
            .buttonStyle(.plain)
        }
    }

    private func skip(_ image: String, _ label: String, _ by: Double) -> some View {
        Button { play.skip(by); touches += 1 } label: {
            Image(systemName: image).font(.system(size: 20, weight: .semibold)).foregroundStyle(Color.words).frame(width: 52, height: 52).glassEffect(.regular.interactive(), in: Circle()).contentShape(Circle())
        }
        .accessibilityLabel(label)
    }

    /// The foot of the post as in the lists, then the time. Sideways only the time: there is no room to spare.
    private var bottom: some View {
        VStack(spacing: 0) {
            if !isWide {
                PostHead(post: post, follows: true) { go($0) }
                PostActions(post: post, menu: { hasMenu = $0; if !$0 { touches += 1 } }, listen: { play.listen(to: list, first: post); Door.shared.waits = true; dismiss() }) { go($0) }
            }
            if post.kind == .video { Timeline(play: play).frame(height: 44).padding(.horizontal, 16) }
        }
        .padding(.top, 30).padding(.bottom, 4)
        .background { LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .top, endPoint: .center).ignoresSafeArea().allowsHitTesting(false) }
    }

    private var top: some View {
        HStack(spacing: 4) {
            Button { dismiss() } label: { icon("xmark").glassEffect(.regular.interactive(), in: Circle()) }.accessibilityLabel("Close").accessibilityIdentifier("viewer.close")
            Spacer(minLength: 2)
            if post.kind == .video {
                HStack(spacing: 0) {
                    if post.hasSound {
                        Button { sound.isOn.toggle() } label: { icon(sound.isOn ? "speaker.wave.2.fill" : "speaker.slash.fill").contentTransition(.symbolEffect(.replace)) }.accessibilityLabel(sound.isOn ? "Sound off" : "Sound on").accessibilityIdentifier("video.mute")
                    }
                    RoutePicker().frame(width: 44, height: 44).accessibilityLabel("AirPlay").accessibilityIdentifier("video.airplay")
                    if play.canPiP { Button { play.togglePiP() } label: { icon("pip.enter") }.accessibilityLabel("Picture in Picture").accessibilityIdentifier("video.pip") }
                    Button { Orientation.turn(isWide ? .portrait : .landscapeRight, then: .allButUpsideDown) } label: { icon(isWide ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") }
                        .accessibilityLabel(isWide ? "Portrait" : "Wide view").accessibilityIdentifier("video.rotate")
                }
                .padding(.horizontal, 4).glassEffect(.regular.interactive(), in: Capsule())
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 14).padding(.top, 4)
    }

    private func icon(_ image: String) -> some View { Image(systemName: image).font(.system(size: 17, weight: .semibold)).foregroundStyle(Color.words).frame(width: 44, height: 44).contentShape(Rectangle()) }

    /// Only the video is ever sideways; every other page turns the phone upright again.
    private func orient() {
        if post.kind == .video { Orientation.allowed = .allButUpsideDown }
        else if Orientation.allowed != .portrait { Orientation.turn(.portrait) }
    }

    /// The video stops with its picture. Sound without a picture is what "Sound only" is for.
    private func closed() {
        play.closed()
        if Orientation.allowed != .portrait { Orientation.turn(.portrait) }
    }
}

private struct ViewerPage: View {
    let post: Post
    let isOn: Bool
    @Binding var isZoomed: Bool
    let list: FeedModel
    let tap: () -> Void

    var body: some View {
        switch post.kind {
        case .video: VideoPage(post: post, isOn: isOn, list: list, tap: tap)
        case .gif: if let url = Library.shared.file(for: post) ?? post.original.url { MovingPicture(url: url, small: post.small(webp: Pictures.readsWebp)).onTapGesture(perform: tap) }
        default: ZoomPicture(post: post, isZoomed: $isZoomed, tap: tap).accessibilityElement().accessibilityLabel("Picture").accessibilityIdentifier("photo.\(post.id)")
        }
    }
}

/// The system's own zooming: two fingers, two taps, throwing it around.
private struct ZoomPicture: UIViewRepresentable {
    let post: Post
    @Binding var isZoomed: Bool
    let tap: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> Zoomer {
        let view = Zoomer()
        view.delegate = context.coordinator
        view.addSubview(view.picture)
        let double = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.double(_:))), single = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.single))
        double.numberOfTapsRequired = 2
        single.require(toFail: double)
        view.addGestureRecognizer(double)
        view.addGestureRecognizer(single)
        context.coordinator.load(post, into: view)
        return view
    }

    func updateUIView(_ view: Zoomer, context: Context) { context.coordinator.parent = self }
    static func dismantleUIView(_ view: Zoomer, coordinator: Coordinator) { coordinator.loading?.cancel() }

    /// Keeps the picture in the middle, whole, at any size of the screen.
    final class Zoomer: UIScrollView {
        let picture = UIImageView()
        private var laidOut = CGSize.zero

        init() {
            super.init(frame: .zero)
            maximumZoomScale = 6
            showsVerticalScrollIndicator = false; showsHorizontalScrollIndicator = false
            contentInsetAdjustmentBehavior = .never
            picture.contentMode = .scaleAspectFit
        }
        required init?(coder: NSCoder) { fatalError() }

        func fit(_ aspect: CGFloat) {
            guard bounds.width > 0, bounds.height > 0, zoomScale == 1 else { return }
            let width = min(bounds.width, bounds.height * aspect)
            picture.frame = CGRect(x: 0, y: 0, width: width, height: width / aspect)
            contentSize = picture.frame.size
            middle()
        }
        func middle() {
            let x = max(0, (bounds.width - contentSize.width) / 2), y = max(0, (bounds.height - contentSize.height) / 2)
            contentInset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
        }
        var aspect: CGFloat = 1
        override func layoutSubviews() {
            super.layoutSubviews()
            if bounds.size != laidOut { laidOut = bounds.size; if zoomScale != 1 { zoomScale = 1 }; fit(aspect) }
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIScrollViewDelegate {
        var parent: ZoomPicture
        var loading: Task<Void, Never>?
        private var sharp = false
        init(_ parent: ZoomPicture) { self.parent = parent }

        func load(_ post: Post, into view: Zoomer) {
            view.aspect = CGFloat(min(20, max(0.05, post.aspect)))
            let saved = Library.shared.file(for: post), still = saved ?? post.still(webp: Pictures.readsWebp, for: Device.appetite) ?? post.original.url
            view.picture.image = still.flatMap { Pictures.shared.cached($0, Card.pixels(post)) } ?? post.small(webp: Pictures.readsWebp).flatMap { Pictures.shared.cached($0, Pictures.smallPixels) }
            loading = Task {
                if view.picture.image == nil, let small = post.small(webp: Pictures.readsWebp), let image = try? await Pictures.shared.image(small, Pictures.smallPixels, .shownSmall), view.picture.image == nil { view.picture.image = image }
                if let still, let image = try? await Pictures.shared.image(still, Card.pixels(post)), !Task.isCancelled { view.picture.image = image }
            }
        }

        func viewForZooming(in view: UIScrollView) -> UIView? { (view as? Zoomer)?.picture }
        func scrollViewDidZoom(_ view: UIScrollView) {
            (view as? Zoomer)?.middle()
            let zoomed = view.zoomScale > 1.02
            if parent.isZoomed != zoomed { parent.isZoomed = zoomed }
            if zoomed, !sharp, let view = view as? Zoomer { sharp = true; sharpen(view) }
        }

        /// Closer than the sample is good for: now the original, as large as its memory allows.
        private func sharpen(_ view: Zoomer) {
            let post = parent.post
            guard let url = Library.shared.file(for: post) ?? post.original.url else { return }
            let width = Double(max(1, post.original.width)), height = Double(max(1, post.original.height)), pixels = Int(max(width, height) * min(1, (24_000_000 / (width * height)).squareRoot()))
            Task { if let image = try? await Pictures.shared.image(url, pixels) { view.picture.image = image } }
        }

        @objc func double(_ tap: UITapGestureRecognizer) {
            guard let view = tap.view as? Zoomer else { return }
            if view.zoomScale > 1.02 { return view.setZoomScale(1, animated: true) }
            let place = tap.location(in: view.picture), size = CGSize(width: view.bounds.width / 2.5, height: view.bounds.height / 2.5)
            view.zoom(to: CGRect(x: place.x - size.width / 2, y: place.y - size.height / 2, width: size.width, height: size.height), animated: true)
        }
        @objc func single() { parent.tap() }
    }
}

/// The video of one page. A tap leaves only the picture; two taps on either side jump ten seconds.
private struct VideoPage: View {
    let post: Post
    let isOn: Bool
    let list: FeedModel
    let tap: () -> Void
    @ObservedObject private var play = Playback.shared
    @State private var shown: Skip?
    @State private var turns = 0
    @State private var jumps = Jumps()
    @State private var isSeen = false
    @State private var isFast = false
    @GestureState private var isHeld = false

    private struct Skip: Equatable { let by: Int, id: Int }

    var body: some View {
        ZStack {
            PostPicture(post: post, url: Library.shared.poster(for: post), mode: .fit).aspectRatio(max(0.2, post.aspect), contentMode: .fit)
            if play.post?.id == post.id {
                VideoSurface(player: play.player, ready: { isSeen = $0 }, attach: { play.attach($0) })
                    .aspectRatio(max(0.2, post.aspect), contentMode: .fit)
                    .accessibilityElement().accessibilityLabel("Video").accessibilityValue(isSeen ? "Shown" : "Not yet").accessibilityIdentifier("video.\(post.id)")
                if play.isLoading { ProgressView().tint(.white).accessibilityLabel("Loading the video").offset(y: 70) }
            }
        }
        .overlay { HStack(spacing: 0) { half(-10); half(10) }.ignoresSafeArea() }
        .overlay {
            if let failed = play.failed, play.post?.id == post.id {
                VStack(spacing: 8) {
                    Text(failed).font(.subheadline.weight(.semibold)).foregroundStyle(Color.words)
                    Button("Try Again") { play.retry() }.font(.subheadline.weight(.bold)).foregroundStyle(Color.ink).padding(.horizontal, 16).frame(height: 38).background(Color.amber, in: Capsule())
                }
                .padding(16).background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
        .overlay(alignment: .top) {
            if isFast { Label("2×", systemImage: "forward.fill").font(.subheadline.weight(.bold)).foregroundStyle(Color.words).padding(.horizontal, 14).frame(height: 34).background(.black.opacity(0.6), in: Capsule()).padding(.top, 120).allowsHitTesting(false) }
        }
        .onChange(of: isHeld) { _, held in
            let on = held && play.isPlaying && play.post?.id == post.id
            guard on != isFast else { return }
            isFast = on
            play.hurry(on)
            if on { Haptics.play(.tick) }
        }
        .onAppear { if isOn { play.open(post, in: list) } }
        .onChange(of: isOn) { _, on in
            if on { play.open(post, in: list) } else { play.leave(post) }
        }
        .task(id: shown?.id) {
            guard shown != nil else { return }
            var time = 900
            #if DEBUG
            // The UI test looks about once a second and would miss it.
            if Demo.isOn { time = 4000 }
            #endif
            try? await Task.sleep(for: .milliseconds(time))
            if !Task.isCancelled { shown = nil }
        }
    }

    private func half(_ by: Int) -> some View {
        Color.clear.contentShape(Rectangle())
            .gesture(LongPressGesture(minimumDuration: 0.4).sequenced(before: DragGesture(minimumDistance: 0)).updating($isHeld) { value, held, _ in if case .second(true, _) = value { held = true } })
            .simultaneousGesture(TapGesture(count: 2).exclusively(before: TapGesture(count: 1)).onEnded { value in
                switch value {
                case .first(_): jump(by)
                case .second(_): tap()
                }
            })
            .overlay {
                if let shown, (shown.by > 0) == (by > 0) {
                    Text(shown.by > 0 ? "+\(shown.by) s" : "−\(-shown.by) s").font(.headline.weight(.bold)).foregroundStyle(Color.words)
                        .padding(.horizontal, 14).padding(.vertical, 7).background(.black.opacity(0.65), in: Capsule()).allowsHitTesting(false)
                }
            }
    }

    private func jump(_ by: Int) {
        turns += 1
        shown = Skip(by: jumps.add(by, at: Date().timeIntervalSinceReferenceDate), id: turns)
        play.skip(Double(by))
    }
}
