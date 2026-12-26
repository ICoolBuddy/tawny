import SwiftUI
import TawnyKit

/// Posts from edge to edge, one under the other; or two columns of pictures alone. Two fingers together or apart change between them.
struct FeedView: View {
    @ObservedObject var model: FeedModel
    var again = 0
    /// Where the list begins on the screen, when something lies over its upper end.
    var top: CGFloat = 0
    /// How far it was scrolled.
    var scrolled: (Double) -> Void = { _ in }
    @AppStorage("feedIsWall") private var isWall = false
    @State private var opened: Opened?
    @State private var lookahead = Lookahead()
    @Namespace private var pictures
    @State private var place = Place()
    @AppStorage(Prefs.hasOpened) private var hasOpened = false
    @EnvironmentObject private var navigator: Navigator

    private struct Place: Equatable { var frame = CGRect.zero, inset: CGFloat = 0 }
    /// The pages of Home do not say reliably where they begin: it is measured.
    private var margin: CGFloat { top > 0 ? max(0, top - place.frame.minY - place.inset) : 0 }

    var body: some View {
        let border = firstSeen
        ScrollViewReader { reader in
            ScrollView {
                Group {
                    if isWall { wall } else {
                        LazyVStack(spacing: 14) {
                            ForEach(model.posts) { post in
                                VStack(spacing: 14) {
                                    if post.id == border { SeenLine() }
                                    Card(post: post, list: model, says: !hasOpened && post.id == model.posts.first?.id ? "Tap to open" : nil, pictures: pictures) { opened = Opened(post: post, list: model) }
                                }
                            }
                            FeedEnd(model: model)
                        }
                        .scrollTargetLayout()
                    }
                }
            }
            .contentMargins(.top, margin, for: .scrollContent)
            .simultaneousGesture(MagnifyGesture(minimumScaleDelta: 0.15).onEnded { value in
                if value.magnification < 0.85, !isWall { withAnimation(.snappy) { isWall = true } }
                if value.magnification > 1.15, isWall { withAnimation(.snappy) { isWall = false } }
            })
            .onGeometryChange(for: Place.self) { Place(frame: $0.frame(in: .global), inset: $0.safeAreaInsets.top) } action: { now in
                // Sideways it moves all the time while one changes lists.
                if place.frame.minY != now.frame.minY || place.inset != now.inset { place = now }
                let frame = now.frame, begin = max(top, frame.minY + now.inset)
                // Above the tabs.
                Reel.shared.room = CGRect(x: 0, y: begin, width: frame.width, height: max(0, min(frame.maxY, UIScreen.main.bounds.height - 84) - begin))
            }
            .background(Color.black)
            .refreshable { await model.refresh() }
            .onScrollTargetVisibilityChange(idType: Int.self, threshold: 0.05) { lookahead.see($0, in: model) }
            .onChange(of: model.posts.count) { lookahead.changed(model) }
            .onScrollGeometryChange(for: Double.self) { ($0.contentOffset.y + $0.contentInsets.top).rounded() } action: { _, now in scrolled(now) }
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top < 80 } action: { _, top in model.isAtTop = top }
            .onChange(of: model.toTop) { toTop(reader) }
            .onChange(of: again) { _, now in
                guard now > 0 else { return }
                if model.isAtTop { if model.arrived != nil { model.showArrived() } else { Task { await model.refresh() } } } else { toTop(reader) }
            }
            .task {
                if let start = model.takeStart() {
                    try? await Task.sleep(for: .milliseconds(60))
                    reader.scrollTo(start, anchor: .top)
                }
                await model.open()
            }
            .onChange(of: opened?.id) { before, now in
                // Moved on in the large view: go on there.
                if before != nil, now == nil, let last = model.lastOpened, last != before { reader.scrollTo(last, anchor: .center) }
            }
        }
        .accessibilityIdentifier("feed")
        .viewer($opened, from: pictures)
    }

    private var wall: some View {
        let posts = model.posts, columns = Wall.columns(posts.map(\.aspect))
        return VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 2) {
                ForEach(columns.indices, id: \.self) { column in
                    LazyVStack(spacing: 2) {
                        ForEach(columns[column].map { posts[$0] }) { post in
                            Button { opened = Opened(post: post, list: model) } label: {
                                Color.clear.aspectRatio(Wall.tile(post.aspect), contentMode: .fit)
                                    .overlay { PostPicture(post: post, pixels: 700) }.clipped()
                                    .overlay(alignment: .bottomTrailing) { Badge(post: post, isSaved: false) }
                                    .contentShape(Rectangle()).matchedTransitionSource(id: post.id, in: pictures)
                            }
                            .buttonStyle(.safe).accessibilityLabel(post.spoken).accessibilityIdentifier("tile.\(post.id)")
                            .contextMenu { PostMenu(post: post) { navigator.path.append($0) } } preview: { PostPicture(post: post, mode: .fit).aspectRatio(max(0.4, post.aspect), contentMode: .fit).frame(width: 360) }
                        }
                    }
                    .scrollTargetLayout()
                }
            }
            FeedEnd(model: model)
        }
    }

    private func toTop(_ reader: ScrollViewProxy) { if let first = model.posts.first { withAnimation { reader.scrollTo(first.id, anchor: .top) } } }

    /// The first post that was there at the visit before.
    private var firstSeen: Int? {
        guard let seen = model.seen, let at = model.posts.firstIndex(where: { $0.id <= seen }), at > 0 else { return nil }
        return model.posts[at].id
    }
}

private struct SeenLine: View {
    var body: some View {
        HStack(spacing: 10) { Capsule().frame(height: 2); Text("Seen up to here").font(.footnote.weight(.semibold)).fixedSize(); Capsule().frame(height: 2) }
            .foregroundStyle(Color.amber).padding(.horizontal, 14).frame(height: 32)
    }
}

/// Below the last post: more to come, what went wrong, or why there is nothing.
struct FeedEnd: View {
    @ObservedObject var model: FeedModel

    var body: some View {
        VStack(spacing: 8) {
            switch model.state {
            case .loading: if model.posts.isEmpty { WaitingPosts(feed: model.feed, only: model.only) } else { LoadingMark(size: 30).padding(.vertical, 24) }
            case .failed(let text):
                Image(systemName: model.isOffline ? "wifi.slash" : "exclamationmark.triangle").font(.largeTitle.weight(.semibold)).foregroundStyle(Color.warn).padding(.top, model.posts.isEmpty ? 120 : 20)
                Text(text).font(.body).multilineTextAlignment(.center).padding(.bottom, 8)
                Button { Task { await model.more() } } label: { RowLabel(image: "arrow.clockwise", title: "Try Again").pane() }.buttonStyle(.safe)
            case .idle:
                if model.posts.isEmpty { nothing } else if !model.hasMore, model.feed != nil {
                    Mark(size: 34, opacity: 0.8).padding(.top, 20)
                    Text("You have seen it all").font(.headline)
                    Text(model.hidden > 0 ? "\(model.posts.count) posts, \(model.hidden) hidden by your blacklist" : "\(model.posts.count) posts").font(.subheadline).foregroundStyle(Color.wordsSecond)
                }
            }
        }
        .foregroundStyle(Color.words)
        .padding(.horizontal, model.posts.isEmpty && model.state == .loading ? 0 : 12).padding(.bottom, 40)
    }

    @ViewBuilder private var nothing: some View {
        let (image, title, detail) = why
        Image(systemName: image).font(.system(size: 40, weight: .semibold)).foregroundStyle(Color.amber).padding(.top, 120).padding(.bottom, 6)
        Text(title).font(.title3.weight(.bold)).multilineTextAlignment(.center)
        if let detail { Text(detail).font(.body).foregroundStyle(Color.wordsSecond).multilineTextAlignment(.center) }
        if model.only != .all { Button { model.show(only: .all) } label: { RowLabel(image: "line.3.horizontal.decrease", title: "Show everything").pane() }.buttonStyle(.safe).padding(.top, 10) }
    }

    private var why: (String, String, String?) {
        if model.only != .all { return ("line.3.horizontal.decrease", "Nothing of this kind here", nil) }
        if model.hidden > 0 { return ("eye.slash", "All \(model.hidden) are on your blacklist", nil) }
        switch model.feed {
        case .subscriptions: return ("bell", "Follow someone first", "Open a post and tap the bell beside the artist.")
        case .favourites: return ("heart", "No favourites yet", "Tap the heart on a post.")
        default: return ("magnifyingglass", "No posts found", nil)
        }
    }
}

/// A post in a list: its picture as wide as the screen, whose it is, and what one does with it.
struct Card: View {
    let post: Post
    let list: FeedModel
    /// Until a post was opened for the first time.
    var says: String?
    let pictures: Namespace.ID
    let open: () -> Void
    @EnvironmentObject private var navigator: Navigator
    @ObservedObject private var reel = Reel.shared
    @State private var spot: Reel.Spot?
    /// The upload itself, once one rests at it: the site's copy is stretched on this screen.
    @State private var sharp: UIImage?

    /// The long side in pixels that fills the width.
    static func pixels(_ post: Post) -> Int { Int(min(2600, 1200 * max(1, 1 / max(0.05, post.aspect)))) }
    /// Width by height of the picture's place in a list: with its foot it fits between the bars. Its height never changes later.
    static func box(_ aspect: Double) -> CGFloat { CGFloat(min(2.45, max(Look.shared.choices.showsWhole ? 0.5 : 0.69, aspect))) }

    private var isCut: Bool { !Look.shared.choices.showsWhole && post.aspect < 0.69 }

    var body: some View {
        VStack(spacing: 8) {
            Button { if spot.map({ reel.playsByHand($0) }) != true { open() } } label: {
                // Taller ones are cut at the bottom, wider ones not at all.
                let aspect = CGFloat(min(20, max(0.05, post.aspect))), box = Self.box(post.aspect)
                Color.black.aspectRatio(box, contentMode: .fit)
                    .overlay(alignment: isCut ? .top : .center) {
                        PostPicture(post: post).overlay { if let sharp { Image(uiImage: sharp).resizable().transition(.opacity) } else if post.kind != .picture { Moving(post: post) } }
                            .aspectRatio(aspect, contentMode: isCut ? .fill : .fit)
                    }
                    .clipped()
                    .overlay { if post.kind != .picture, reel.playing != post.id, !reel.allows { play } }
                    .contentShape(Rectangle())
                    .matchedTransitionSource(id: post.id, in: pictures)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(post.spoken)
            .accessibilityValue(reel.playing == post.id ? "Playing" : "")
            .accessibilityIdentifier("card.\(post.id)")
            .contextMenu { PostMenu(post: post) { navigator.path.append($0) } } preview: { PostPicture(post: post, mode: .fit).aspectRatio(max(0.4, post.aspect), contentMode: .fit).frame(width: 360) }
            .overlay(alignment: .bottom) { MovingMarks(post: post) }
            .overlay(alignment: .bottom) {
                // A few lines less are no loss.
                if isCut, post.aspect < 0.64 { Button("Show all", action: open).font(.footnote.weight(.semibold)).foregroundStyle(Color.words).padding(.horizontal, 14).frame(height: 32).background(.black.opacity(0.6), in: Capsule()).padding(12).buttonStyle(.safe) }
            }
            .modifier(Watched(isOn: post.kind != .picture, spot: $spot, post: post, list: list))
            VStack(spacing: 0) {
                PostHead(post: post, says: says, follows: list.feed != .subscriptions) { navigator.path.append($0) }
                PostActions(post: post) { navigator.path.append($0) }
            }
        }
        .task(id: post.id) { _ = await PostPicture.learn(post) }
        .task(id: post.id) { await sharpen() }
    }

    /// On Wi-Fi, and not for the largest ones. Nine in ten are under 5 MB.
    private func sharpen() async {
        guard sharp == nil, post.kind == .picture, post.hasSample != false, let url = post.original.url, post.size < 5_000_000, post.original.width * post.original.height < 25_000_000, !Net.shared.isExpensive else { return }
        try? await Task.sleep(for: .milliseconds(600))
        guard !Task.isCancelled, Loader.shared.link.isFast(Device.appetite), let image = try? await Pictures.shared.image(url, Self.pixels(post), .later), !Task.isCancelled else { return }
        withAnimation(.easeOut(duration: 0.15)) { sharp = image }
    }

    private var play: some View {
        Image(systemName: "play.fill").font(.system(size: 22, weight: .bold)).foregroundStyle(Color.words).frame(width: 56, height: 56).background(.black.opacity(0.6), in: Circle()).accessibilityHidden(true)
    }

    /// Tells where the video stands.
    private struct Watched: ViewModifier {
        let isOn: Bool
        @Binding var spot: Reel.Spot?
        let post: Post
        let list: FeedModel

        func body(content: Content) -> some View {
            if isOn {
                content
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                        let mine = spot ?? Reel.Spot(post, list)
                        if spot == nil { spot = mine }
                        Reel.shared.moved(mine, to: frame)
                    }
                    .onAppear { if let spot, !spot.frame.isNull { Reel.shared.moved(spot, to: spot.frame) } }
                    .onDisappear { if let spot { Reel.shared.gone(spot) } }
            } else { content }
        }
    }
}

extension Post {
    /// For VoiceOver.
    var spoken: String {
        [kind == .video ? "Video" : kind == .gif ? "Moving picture" : "Picture", artists.first.map { "by \(readable($0))" }].compactMap { $0 }.joined(separator: " ")
    }
}

/// Whose it is and since when. Leads to all by them.
struct PostHead: View {
    let post: Post
    var says: String?
    /// With a way to follow, where one finds new artists.
    var follows = false
    let go: (Route) -> Void
    @ObservedObject private var session = Session.shared

    var body: some View {
        let artist = post.artists.first
        HStack(spacing: 8) {
            Button { if let artist { go(.feed(.search(artist), readable(artist))) } else { go(.post(post)) } } label: {
                HStack(spacing: 10) {
                    Portrait(name: artist ?? "?", size: 30)
                    Text(artist.map(readable) ?? "Unknown artist").font(.callout.weight(.semibold)).foregroundStyle(Color.words).lineLimit(1)
                    if let says { Text(says).font(.footnote.weight(.semibold)).foregroundStyle(Color.amber).lineLimit(1) } else if let date = post.createdAt { Text(age(of: date, at: Date())).font(.footnote.weight(.medium)).foregroundStyle(Color.wordsThird).fixedSize() }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 36).contentShape(Rectangle())
            }
            .accessibilityIdentifier("artist.\(post.id)")
            if follows, let artist, session.follows != nil {
                let on = session.isFollowed(artist)
                Button { session.toggleFollow(artist) } label: { Text(on ? "Following" : "Follow").font(.footnote.weight(.semibold)).foregroundStyle(on ? Color.wordsThird : .amber).padding(.horizontal, 6).frame(minHeight: 44).contentShape(Rectangle()) }
                    .padding(.vertical, -4).accessibilityIdentifier("follow.\(post.id)")
            }
        }
        .buttonStyle(.safe).padding(.horizontal, 14)
    }
}

/// Heart, votes, comments, save, more: one line, the same in the lists, below the large picture and on the page of a post.
struct PostActions: View {
    let post: Post
    /// While the menu is open.
    var menu: (Bool) -> Void = { _ in }
    /// Closes what lies over the pages, then only the sound goes on.
    var listen: (() -> Void)?
    let go: (Route) -> Void
    @ObservedObject private var marks = Marks.shared
    @State private var beats = 0
    @Environment(\.dynamicTypeSize) private var type

    init(post: Post, menu: @escaping (Bool) -> Void = { _ in }, listen: (() -> Void)? = nil, go: @escaping (Route) -> Void) {
        self.post = post
        self.menu = menu
        self.listen = listen
        self.go = go
    }

    var body: some View {
        Group {
            // Large text: two lines instead of words on top of each other.
            if type.isAccessibilitySize { VStack(spacing: 0) { HStack(spacing: 0) { heart; votes; Spacer(minLength: 0) }; HStack(spacing: 0) { comments; Spacer(minLength: 0); SaveButton(post: post); more } } }
            else { HStack(spacing: 0) { heart; votes; comments; Spacer(minLength: 0); SaveButton(post: post); more } }
        }
        .buttonStyle(.safe).padding(.horizontal, 4)
    }

    private func icon(_ name: String, _ color: Color = .words) -> some View { Image(systemName: name).font(.system(size: type.isAccessibilitySize ? 28 : 20, weight: .medium)).foregroundStyle(color) }
    private func number(_ value: Int, _ color: Color = .wordsSecond) -> some View { Text(short(value)).font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(color).contentTransition(.numericText(value: Double(value))).lineLimit(1).fixedSize() }

    private var heart: some View {
        let on = marks.isFavourite(post)
        return Button { if !on { beats += 1 }; marks.toggleFavourite(post) } label: {
            HStack(spacing: 7) { HeartBeat(isOn: on, beats: beats, size: type.isAccessibilitySize ? 28 : 20); number(marks.favourites(post), on ? .heartWords : .wordsSecond) }
                .padding(.horizontal, 10).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle()).animation(.easeOut(duration: 0.15), value: on)
        }
        .accessibilityLabel(on ? "Remove favourite" : "Favourite").accessibilityValue("\(marks.favourites(post))").accessibilityIdentifier("heart.\(post.id)")
    }

    private var votes: some View {
        let vote = marks.vote(post)
        return HStack(spacing: 0) {
            Button { marks.vote(1, post) } label: { icon(vote == 1 ? "arrowshape.up.fill" : "arrowshape.up", vote == 1 ? .up : .words).frame(width: 40, height: 44).contentShape(Rectangle()) }
                .accessibilityLabel("Vote up").accessibilityAddTraits(vote == 1 ? .isSelected : []).accessibilityIdentifier("up.\(post.id)")
            number(marks.score(post), vote > 0 ? .up : vote < 0 ? .down : .wordsSecond).accessibilityLabel("Score \(marks.score(post))")
            Button { marks.vote(-1, post) } label: { icon(vote == -1 ? "arrowshape.down.fill" : "arrowshape.down", vote == -1 ? .down : .words).frame(width: 40, height: 44).contentShape(Rectangle()) }
                .accessibilityLabel("Vote down").accessibilityAddTraits(vote == -1 ? .isSelected : []).accessibilityIdentifier("down.\(post.id)")
        }
        .animation(.easeOut(duration: 0.15), value: vote)
    }

    private var comments: some View {
        Button { go(.post(post)) } label: {
            HStack(spacing: 7) { icon("bubble.left"); if post.comments > 0 { number(post.comments) } }.padding(.horizontal, 10).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(post.comments == 1 ? "1 comment, open the post" : "\(post.comments) comments, open the post").accessibilityIdentifier("open.\(post.id)")
    }

    private var more: some View {
        Menu {
            Group {
                if let listen, Playback.canListen(to: post) { Button("Sound only", systemImage: "headphones", action: listen) }
                PostMenu(post: post, go: go)
            }
            .onAppear { menu(true) }.onDisappear { menu(false) }
        } label: { icon("ellipsis").frame(width: 44, height: 44).contentShape(Rectangle()) }
        .accessibilityLabel("More").accessibilityIdentifier("more.\(post.id)")
    }
}

/// Save, a ring while it loads, a tick when it is here.
struct SaveButton: View {
    let post: Post
    @ObservedObject private var library = Library.shared
    @State private var asks = false

    #if DEBUG
    private static var why: String { Demo.isOn ? Library.shared.lastProblem.map { " (\($0))" } ?? "" : "" }
    #else
    private static let why = ""
    #endif

    private var isLoading: Bool { library.entry(post)?.stage == .media }

    private var question: String {
        if isLoading { return "Stop loading this?" }
        return "\(megabytes(library.entry(post)?.bytes ?? 0)) on the iPhone\(post.kind != .video ? "" : library.entry(post)?.isOriginal == true ? ", the original" : ", the site's copy")\(Self.why)"
    }

    var body: some View {
        let entry = library.entry(post)
        Button { if entry == nil { library.add(post) } else if entry?.problem != nil { library.tryAgain([post.id]) } else { asks = true } } label: {
            Group {
                if entry == nil { image("arrow.down.to.line", .words) } else if entry?.problem != nil { image("exclamationmark.arrow.circlepath", .warn) } else if isLoading {
                    let part = library.progress[post.id] ?? 0
                    Circle().stroke(.white.opacity(0.2), lineWidth: 2.5).overlay { Circle().trim(from: 0, to: max(0.03, part)).stroke(Color.amber, style: .init(lineWidth: 2.5, lineCap: .round)).rotationEffect(.degrees(-90)) }
                        .overlay { RoundedRectangle(cornerRadius: 1.5).fill(Color.amber).frame(width: 7, height: 7) }
                        .frame(width: 22, height: 22).animation(.linear(duration: 0.3), value: part)
                } else { image("checkmark.circle.fill", .amber) }
            }
            .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.safe)
        .accessibilityLabel(entry == nil ? "Save" : entry?.problem != nil ? "Try the download again" : isLoading ? "Loading, stop" : "Saved")
        .accessibilityIdentifier("save.\(post.id)")
        .confirmationDialog(question, isPresented: $asks, titleVisibility: .visible) {
            Button(isLoading ? "Stop" : "Remove", role: .destructive) { library.remove(post) }
        }
    }

    private func image(_ name: String, _ color: Color) -> some View { Image(systemName: name).font(.system(size: 20, weight: .medium)).foregroundStyle(color) }
}

/// What holding a picture offers, everywhere.
struct PostMenu: View {
    let post: Post
    let go: (Route) -> Void
    @ObservedObject private var marks = Marks.shared
    @ObservedObject private var library = Library.shared
    @ObservedObject private var session = Session.shared
    @ObservedObject private var sync = Sync.shared

    var body: some View {
        ControlGroup {
            Button("Up", systemImage: marks.vote(post) == 1 ? "arrowshape.up.fill" : "arrowshape.up") { marks.vote(1, post) }
            Button("Favourite", systemImage: marks.isFavourite(post) ? "heart.fill" : "heart") { marks.toggleFavourite(post) }
            Button("Down", systemImage: marks.vote(post) == -1 ? "arrowshape.down.fill" : "arrowshape.down") { marks.vote(-1, post) }
        }
        if library.entry(post) == nil { Button("Save", systemImage: "arrow.down.to.line") { library.add(post) } }
        if sync.hasWatch, post.canBeSaved {
            switch sync.state(post.id) {
            case .none, .removed, .failed: Button("Send to the Watch", systemImage: "applewatch") { sync.send([post]) }
            default: if sync.list.wishes[post.id] != nil { Button("Take off the Watch", systemImage: "applewatch.slash") { sync.takeOff([post.id]) } }
            }
        }
        Button("Open post", systemImage: "text.below.photo") { go(.post(post)) }
        if let artist = post.artists.first {
            Button("More by \(readable(artist))", systemImage: "person.crop.square") { go(.feed(.search(artist), readable(artist))) }
            if session.follows != nil {
                let on = session.isFollowed(artist)
                Button(on ? "Stop following" : "Follow \(readable(artist))", systemImage: on ? "bell.slash" : "bell") { session.toggleFollow(artist) }
            }
        }
        if let first = post.pools.first { Button("Open the comic", systemImage: "book") { go(.feed(.pool(first), "Comic or series")) } }
        Button("Copy link", systemImage: "link") { UIPasteboard.general.setItems([["public.url": URL(string: "https://e621.net/posts/\(post.id)") as Any]], options: [.localOnly: true]) }
    }
}
