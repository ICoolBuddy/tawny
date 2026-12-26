import SwiftUI
import TawnyKit

/// One post under the other, each with its foot.
struct FeedView: View {
    @ObservedObject var model: FeedModel
    var again = 0
    /// What lies over the list. Lists beside each other do not learn it from the system.
    var covered: EdgeInsets?
    @State private var opened: Opened?
    @State private var lookahead = Lookahead()
    @Namespace private var pictures
    @AppStorage(Prefs.hasOpened) private var hasOpened = false

    var body: some View {
        let border = firstSeen
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 9) {
                    ForEach(model.posts) { post in
                        VStack(spacing: 9) {
                            if post.id == border { SeenLine() }
                            Card(post: post, says: !hasOpened && post.id == model.posts.first?.id ? "Tap to open" : nil, pictures: pictures) { opened = Opened(post: post, list: model) }
                        }
                    }
                    FeedEnd(model: model)
                }
                .scrollTargetLayout()
                .padding(.horizontal, 4)
            }
            .modifier(Covered(by: covered))
            .background(Color.black)
            .refreshable { await model.refresh() }
            .onScrollTargetVisibilityChange(idType: Int.self, threshold: 0.05) { lookahead.see($0, in: model) }
            .onChange(of: model.posts.count) { lookahead.changed(model) }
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

    private func toTop(_ reader: ScrollViewProxy) { if let first = model.posts.first { withAnimation { reader.scrollTo(first.id, anchor: .top) } } }

    /// The first post that was there at the visit before.
    private var firstSeen: Int? {
        guard let seen = model.seen, let at = model.posts.firstIndex(where: { $0.id <= seen }), at > 0 else { return nil }
        return model.posts[at].id
    }
}

private struct Covered: ViewModifier {
    let by: EdgeInsets?
    init(by: EdgeInsets?) { self.by = by }

    func body(content: Content) -> some View {
        if let by { content.contentMargins(.top, by.top, for: .scrollContent).contentMargins(.bottom, by.bottom, for: .scrollContent).ignoresSafeArea() } else { content }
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

struct Card: View {
    let post: Post
    /// Instead of the numbers, until a post was opened for the first time.
    var says: String?
    let pictures: Namespace.ID
    let open: () -> Void
    @EnvironmentObject private var navigator: Navigator
    @ObservedObject private var marks = Marks.shared
    @ObservedObject private var library = Library.shared
    @State private var wash: Wash?
    @State private var beats = 0
    @State private var asks = false
    @Environment(\.dynamicTypeSize) private var type

    /// The long side in pixels that fills the width.
    static func pixels(_ post: Post) -> Int { Int(min(2600, 1200 * max(1, 1 / max(0.05, post.aspect)))) }
    /// Width by height of the picture's place in a list: at most 1.35 times as high as wide.
    static func box(_ aspect: Double) -> CGFloat { CGFloat(min(3, max(Look.shared.choices.showsWhole ? 0.5 : 0.74, aspect))) }

    private var isCut: Bool { !Look.shared.choices.showsWhole && post.aspect < 0.6 }
    private var colours: Tint { Tint(wash ?? Washes.shared[post.id]) }

    var body: some View {
        VStack(spacing: 3) {
            Button(action: open) {
                Color.clear
                    .aspectRatio(Self.box(post.aspect), contentMode: .fit)
                    .overlay { if Look.shared.choices.showsWhole { WholePicture(post: post, box: Self.box(post.aspect)) } else { PostPicture(post: post) } }
                    .clipShape(Outer.top.shape())
                    .overlay(alignment: .bottomTrailing) { Badge(post: post, isSaved: false).padding(4) }
                    .overlay(alignment: .bottomLeading) { if isCut { Text("Long").numerals(12).foregroundStyle(Color.words).padding(.horizontal, 8).frame(minHeight: 22).background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 8)).padding(10) } }
                    .contentShape(Rectangle())
                    .matchedTransitionSource(id: post.id, in: pictures)
            }
            .accessibilityLabel([post.kind == .video ? "Video" : post.kind == .gif ? "Moving picture" : "Picture", post.artists.first.map { "by \(readable($0))" }].compactMap { $0 }.joined(separator: " "))
            .accessibilityIdentifier("card.\(post.id)")
            .contextMenu { PostMenu(post: post) } preview: { PostPicture(post: post, mode: .fit).aspectRatio(max(0.4, post.aspect), contentMode: .fit).frame(width: 360) }
            foot
        }
        .buttonStyle(.safe)
        .task(id: post.id) {
            wash = Washes.shared[post.id]
            if await PostPicture.learn(post) || wash == nil { withAnimation(.easeOut(duration: 0.2)) { wash = Washes.shared[post.id] } }
        }
    }

    private var foot: some View {
        HStack(spacing: 3) {
            if !type.isAccessibilitySize { heart.frame(width: 68) }
            NavigationLink(value: Route.post(post)) {
                HStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(post.artists.first.map(readable) ?? "Unknown artist").font(.headline).lineLimit(1)
                        if let says { Text(says).font(.subheadline.weight(.semibold)).foregroundStyle(Color.amber) } else if Look.shared.choices.showsNumbers { numbers }
                    }
                    .padding(.leading, 14)
                    Spacer(minLength: 6)
                    Image(systemName: "chevron.right").font(.system(size: 17, weight: .bold)).foregroundStyle(.white).frame(width: 38).frame(maxHeight: .infinity).background(colours.handle)
                }
                .foregroundStyle(Color.words)
                .frame(maxWidth: .infinity, minHeight: 60)
                .pane([], LinearGradient(colors: [colours.left, colours.right], startPoint: .leading, endPoint: .trailing))
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(post.artists.first.map(readable) ?? "Unknown artist"). Score \(marks.score(post)). \(post.comments) comments.")
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("open.\(post.id)")
            if !type.isAccessibilitySize { SavePane(post: post, plain: colours.right, outer: .bottomRight).frame(width: 74) }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var numbers: some View {
        let vote = marks.vote(post)
        return HStack(spacing: 10) {
            HStack(spacing: 3) { Image(systemName: vote < 0 ? "arrowtriangle.down.fill" : "arrowtriangle.up.fill").font(.system(size: 9)); Text(short(marks.score(post))) }.foregroundStyle(vote > 0 ? Color.up : vote < 0 ? .down : .words.opacity(0.74))
            if post.comments > 0 { HStack(spacing: 3) { Image(systemName: "bubble.left").font(.system(size: 11, weight: .semibold)); Text(short(post.comments)) } }
            if let date = post.createdAt { Text(age(of: date, at: Date())).opacity(0.8) }
        }
        .numerals(14, .medium).foregroundStyle(Color.words.opacity(0.74)).lineLimit(1)
    }

    private var heart: some View {
        let on = marks.isFavourite(post)
        return Button { if !on { beats += 1 }; marks.toggleFavourite(post) } label: {
            VStack(spacing: 2) {
                HeartBeat(isOn: on, beats: beats, size: 22)
                Text(short(marks.favourites(post))).numerals(12).foregroundStyle(on ? Color.heartWords : .words.opacity(0.74)).contentTransition(.numericText())
            }
            .frame(maxWidth: .infinity, minHeight: 60, maxHeight: .infinity)
            .pane(.bottomLeft, on ? Color.heartPane : colours.left)
            .animation(.easeOut(duration: 0.15), value: on)
        }
        .accessibilityLabel(on ? "Remove favourite" : "Favourite")
        .accessibilityIdentifier("heart.\(post.id)")
    }
}

/// Save, how far it is, saved: always in the same place.
struct SavePane: View {
    let post: Post
    var plain = Color.pane
    var outer = Outer.right
    var height: CGFloat = 60
    @ObservedObject private var library = Library.shared
    @State private var asks = false

    var body: some View {
        Group {
            if let entry = library.entry(post) {
                if entry.problem != nil {
                    Button { library.tryAgain([post.id]) } label: { PaneLabel(image: "exclamationmark.arrow.circlepath", text: "Again", color: .warn, height: height).pane(outer, plain) }.accessibilityLabel("Try the download again")
                } else if entry.stage == .media {
                    let part = library.progress[post.id] ?? 0
                    Button { asks = true } label: {
                        PaneLabel(image: "arrow.down.to.line", text: "\(Int(part * 100)) %", color: .amber, second: .words, height: height)
                            .background(alignment: .bottom) { GeometryReader { space in Color.saving.frame(height: space.size.height * part).frame(maxHeight: .infinity, alignment: .bottom) } }
                            .pane(outer, plain).animation(.linear(duration: 0.3), value: part)
                    }
                    .accessibilityLabel("Loading, stop")
                } else { Button { asks = true } label: { PaneLabel(image: "checkmark", text: "Saved", color: .amber, second: .amber, height: height).pane(outer, plain) } }
            } else {
                Button { library.add(post); Haptics.play(.click) } label: { PaneLabel(image: "arrow.down.to.line", text: "Save", second: .words.opacity(0.74), height: height).pane(outer, plain) }
            }
        }
        .buttonStyle(.safe)
        .accessibilityIdentifier("save.\(post.id)")
        .confirmationDialog(library.entry(post)?.stage == .media ? "Stop loading this?" : "\(megabytes(library.entry(post)?.bytes ?? 0)) on the iPhone", isPresented: $asks, titleVisibility: .visible) {
            Button(library.entry(post)?.stage == .media ? "Stop" : "Remove", role: .destructive) { library.remove(post) }
        }
    }
}

/// What holding a picture offers, everywhere.
struct PostMenu: View {
    let post: Post
    @ObservedObject private var marks = Marks.shared
    @ObservedObject private var library = Library.shared

    var body: some View {
        ControlGroup {
            Button("Up", systemImage: marks.vote(post) == 1 ? "arrowshape.up.fill" : "arrowshape.up") { marks.vote(1, post) }
            Button("Favourite", systemImage: marks.isFavourite(post) ? "heart.fill" : "heart") { marks.toggleFavourite(post) }
            Button("Down", systemImage: marks.vote(post) == -1 ? "arrowshape.down.fill" : "arrowshape.down") { marks.vote(-1, post) }
        }
        if library.entry(post) == nil { Button("Save", systemImage: "arrow.down.to.line") { library.add(post) } }
        NavigationLink(value: Route.post(post)) { Label("Open post", systemImage: "text.below.photo") }
        if let artist = post.artists.first { NavigationLink(value: Route.feed(.search(artist), readable(artist))) { Label("More by \(readable(artist))", systemImage: "person.crop.square") } }
        Button("Copy link", systemImage: "link") { UIPasteboard.general.setItems([["public.url": URL(string: "https://e621.net/posts/\(post.id)") as Any]], options: [.localOnly: true]) }
    }
}
