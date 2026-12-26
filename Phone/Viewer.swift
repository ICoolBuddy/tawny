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

/// Files that play must not be cleared away.
enum Player { @MainActor static var files: Set<String> = [] }

private struct ViewerCover: ViewModifier {
    @Binding var opened: Opened?
    let pictures: Namespace.ID?
    @EnvironmentObject private var navigator: Navigator
    @Environment(\.accessibilityReduceMotion) private var isCalm
    /// Opened when the cover is gone: a page cannot be pushed under it.
    @State private var next: Route?

    func body(content: Content) -> some View {
        content.fullScreenCover(item: $opened, onDismiss: { if let next { self.next = nil; navigator.path.append(next) } }) { one in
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
    @State private var at: Int?
    @State private var isBare = false
    @State private var isZoomed = false
    @Environment(\.dismiss) private var dismiss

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
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(list.posts) { post in
                        ViewerPage(post: post, isOn: post.id == at, isZoomed: $isZoomed) { withAnimation(.easeOut(duration: 0.2)) { isBare.toggle() } }.containerRelativeFrame([.horizontal, .vertical])
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging).scrollPosition(id: $at).scrollIndicators(.hidden).scrollDisabled(isZoomed)
            .ignoresSafeArea()
            // On the list only: around everything it would replace the names of the buttons.
            .accessibilityIdentifier("viewer")
        }
        .overlay(alignment: .top) { if !isBare { top } }
        .overlay(alignment: .bottom) { if !isBare { PostBar(post: post).padding(.horizontal, 8) } }
        .statusBarHidden(isBare)
        .persistentSystemOverlays(isBare ? .hidden : .automatic)
        .onChange(of: at) { _, now in
            guard let now, let place = list.posts.firstIndex(where: { $0.id == now }) else { return }
            list.lastOpened = now
            if place + 6 > list.posts.count { Task { await list.more() } }
            let next = list.posts.dropFirst(place + 1).prefix(2).compactMap { $0.still(webp: Pictures.readsWebp) }
            Task { await Loader.shared.plan(next.map { Want($0, .aheadLarge) }) }
        }
    }

    private var top: some View {
        HStack {
            Button { dismiss() } label: { round("xmark") }.accessibilityLabel("Close").accessibilityIdentifier("viewer.close")
            Spacer()
            Button { go(.post(post)) } label: {
                HStack(spacing: 6) { Text(post.artists.first.map(readable) ?? "Post").font(.subheadline.weight(.semibold)).lineLimit(1); Image(systemName: "chevron.right").font(.caption.weight(.bold)) }
                    .foregroundStyle(Color.words).padding(.horizontal, 16).frame(height: 44).glassEffect(.regular.interactive())
            }
            .accessibilityHint("Opens the post").accessibilityIdentifier("viewer.post")
            Spacer()
            Menu { PostMenu(post: post) } label: { round("ellipsis") }.accessibilityLabel("More")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 14)
    }

    private func round(_ image: String) -> some View { Image(systemName: image).font(.system(size: 17, weight: .semibold)).foregroundStyle(Color.words).frame(width: 44, height: 44).glassEffect(.regular.interactive(), in: Circle()).contentShape(Circle()) }
}

private struct ViewerPage: View {
    let post: Post
    let isOn: Bool
    @Binding var isZoomed: Bool
    let tap: () -> Void

    var body: some View {
        switch post.kind {
        case .video: VideoPage(post: post, isOn: isOn, tap: tap)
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
            let saved = Library.shared.file(for: post), still = saved ?? post.still(webp: Pictures.readsWebp) ?? post.original.url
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

/// A video that begins again at its end. Its own controls come with the player step.
private struct VideoPage: View {
    let post: Post
    let isOn: Bool
    let tap: () -> Void
    @State private var player: AVPlayer?
    @State private var file: String?
    @State private var ended: NSObjectProtocol?

    var body: some View {
        ZStack {
            PostPicture(post: post, url: Library.shared.poster(for: post), mode: .fit).aspectRatio(post.aspect, contentMode: .fit)
            if let player { VideoPlayer(player: player).aspectRatio(post.aspect, contentMode: .fit).accessibilityIdentifier("video.\(post.id)") }
        }
        .onChange(of: isOn, initial: true) { _, on in if on { begin() } else { stop() } }
        .onDisappear { stop() }
    }

    private func begin() {
        guard player == nil, let url = Library.shared.file(for: post) ?? post.stream(shortSide: 1080)?.url else { return }
        if url.isFileURL { file = url.lastPathComponent; Player.files.insert(url.lastPathComponent) }
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        let new = AVPlayer(url: url)
        ended = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: new.currentItem, queue: .main) { _ in new.seek(to: .zero); new.play() }
        new.play()
        player = new
    }

    private func stop() {
        player?.pause()
        player = nil
        if let ended { NotificationCenter.default.removeObserver(ended) }
        ended = nil
        if let file { Player.files.remove(file) }
        file = nil
    }
}

/// Votes, heart and save, always in the same place: below the post and below the large picture.
struct PostBar: View {
    let post: Post
    @ObservedObject private var marks = Marks.shared
    @State private var beats = 0

    var body: some View {
        let on = marks.isFavourite(post)
        HStack(spacing: 3) {
            VotePanes(post: post, outer: .left, height: 60).frame(maxWidth: .infinity)
            Button { if !on { beats += 1 }; marks.toggleFavourite(post) } label: {
                VStack(spacing: 2) { HeartBeat(isOn: on, beats: beats, size: 22); Text(short(marks.favourites(post))).numerals(12).foregroundStyle(on ? Color.heartWords : .wordsSecond) }
                    .frame(width: 66).frame(minHeight: 60).pane([], on ? Color.heartPane : .pane).animation(.easeOut(duration: 0.15), value: on)
            }
            .buttonStyle(.safe).accessibilityLabel("Favourite").accessibilityAddTraits(on ? .isSelected : []).accessibilityIdentifier("bar.favourite")
            SavePane(post: post, outer: .right).frame(width: 78)
        }
        .background(Color.black, in: Outer.all.shape(26))
    }
}
