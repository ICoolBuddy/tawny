import SwiftUI
import TawnyKit

/// Pictures edge to edge, moved with the crown. A tap on one opens it large; the foot below leads to the post.
struct FeedView: View {
    @ObservedObject var model: FeedModel
    @State private var opened: Opened?
    @State private var lookahead = Lookahead()
    @StateObject private var pull = Pull()
    @Namespace private var pictures
    @AppStorage(Prefs.hasOpened) private var hasOpened = false

    var body: some View {
        // Once, not for every card.
        let border = firstSeen
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(model.posts) { post in
                        VStack(spacing: 8) {
                            if post.id == border { SeenLine() }
                            Card(post: post, says: !hasOpened && post.id == model.posts.first?.id ? "Tap to open" : nil, pictures: pictures) { opened = Opened(post: post, list: model) }
                        }
                    }
                    FeedEnd(model: model) { if let first = model.posts.first { withAnimation { reader.scrollTo(first.id, anchor: .top) } } }
                }
                .scrollTargetLayout()
                .padding(.horizontal, 2)
            }
            .onScrollTargetVisibilityChange(idType: Int.self, threshold: 0.05) { lookahead.see($0, in: model) }
            .onChange(of: model.posts.count) { lookahead.changed(model) }
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top < 60 } action: { _, top in model.isAtTop = top }
            .pullToRefresh(pull, isRefreshing: model.isRefreshing) { await model.refresh() }
            .overlay(alignment: .top) { PullSign(pull: pull) }
            .onChange(of: model.toTop) { if let first = model.posts.first { reader.scrollTo(first.id, anchor: .top) } }
            .task {
                if let start = model.takeStart() {
                    // The list has to know its posts before it can go to one.
                    try? await Task.sleep(for: .milliseconds(60))
                    reader.scrollTo(start, anchor: .top)
                }
                await model.open()
            }
            .onChange(of: opened?.id) { before, now in
                // Moved on in the large view: go on there.
                if before != nil, now == nil, let last = model.lastOpened, last != before { reader.scrollTo(last, anchor: .top) }
            }
        }
        .accessibilityIdentifier("feed")
        #if DEBUG
        .overlay(alignment: .bottom) { Text("\(model.refreshes)").font(.system(size: 6)).opacity(0.02).allowsHitTesting(false).accessibilityIdentifier("feed.refreshes") }
        #endif
        .viewer($opened, from: pictures)
    }

    /// The first post that was there at the visit before.
    private var firstSeen: Int? {
        guard let seen = model.seen, let at = model.posts.firstIndex(where: { $0.id <= seen }), at > 0 else { return nil }
        return model.posts[at].id
    }
}

private struct SeenLine: View {
    var body: some View {
        HStack(spacing: 8) {
            Capsule().frame(height: 1.5)
            Text("Seen up to here").font(.footnote.weight(.semibold)).fixedSize()
            Capsule().frame(height: 1.5)
        }
        .foregroundStyle(Color.amber)
        .padding(.horizontal, 8)
        .frame(height: 26)
        .accessibilityIdentifier("seen")
    }
}

/// The mark lights up pane by pane in the gap the pull opens.
struct PullSign: View {
    @ObservedObject var pull: Pull

    var body: some View {
        Mark(size: 28, lit: pull.progress)
            .scaleEffect(pull.isReady ? 1.12 : 1)
            .opacity(min(1, pull.progress * 3))
            .animation(.easeOut(duration: 0.12), value: pull.progress)
            .animation(.snappy(duration: 0.15), value: pull.isReady)
            .padding(.top, 3)
            .allowsHitTesting(false)
    }
}

/// Below the last post: more to come, what went wrong, or why there is nothing.
struct FeedEnd: View {
    @ObservedObject var model: FeedModel
    var toTop: (() -> Void)?

    var body: some View {
        VStack(spacing: 6) {
            switch model.state {
            case .loading:
                if model.posts.isEmpty { WaitingPosts(feed: model.feed, only: model.only) } else { LoadingMark(size: 24).padding(.vertical, 16) }
            case .failed(let text):
                Image(systemName: model.isOffline ? "wifi.slash" : "exclamationmark.triangle").font(.title3.weight(.semibold)).foregroundStyle(Color.warn).padding(.top, 8)
                Text(text).font(.footnote).multilineTextAlignment(.center).padding(.bottom, 4)
                HStack(spacing: 2) {
                    Button { Task { await model.more() } } label: { PaneLabel(image: "arrow.clockwise", text: "Try Again").pane(.left) }.accessibilityIdentifier("again")
                    NavigationLink(value: Route.library) { PaneLabel(image: "arrow.down.to.line", text: "Downloads", color: .ink, second: .inkSecond).pane(.right, Color.amber) }
                }
                .buttonStyle(.safe)
            case .idle:
                if model.posts.isEmpty { nothing } else if !model.hasMore, model.feed != nil {
                    Mark(size: 26, opacity: 0.8).padding(.top, 10)
                    Text("You have seen it all").font(.body.weight(.semibold))
                    Text(count).font(.footnote).foregroundStyle(Color.wordsSecond).multilineTextAlignment(.center)
                    HStack(spacing: 2) {
                        if let toTop { Button(action: toTop) { PaneLabel(image: "arrow.up.to.line", text: "To the top").pane(.left) } }
                        Button { Task { await model.refresh() } } label: { PaneLabel(image: "arrow.clockwise", text: "Refresh").pane(toTop == nil ? .all : .right) }
                    }
                    .buttonStyle(.safe)
                }
            }
        }
        .padding(.horizontal, 2).padding(.bottom, 12)
    }

    private var count: String {
        let all = "\(model.posts.count) \(model.posts.count == 1 ? "post" : "posts")"
        return model.hidden > 0 ? "\(all), \(model.hidden) hidden by your blacklist" : all
    }

    @ViewBuilder private var nothing: some View {
        let (image, title, detail) = why
        Image(systemName: image).font(.title2.weight(.semibold)).foregroundStyle(Color.amber).padding(.top, 14)
        Text(title).font(.body.weight(.semibold)).multilineTextAlignment(.center)
        if let detail { Text(detail).font(.footnote).foregroundStyle(Color.wordsSecond).multilineTextAlignment(.center).padding(.horizontal, 8) }
        if model.only != .all {
            Button { model.show(only: .all) } label: { RowLabel(image: "line.3.horizontal.decrease", title: "Show everything").pane() }.buttonStyle(.safe).padding(.top, 6)
        } else if model.feed == .subscriptions {
            NavigationLink(value: Route.search) { RowLabel(image: "magnifyingglass", title: "Find a tag").pane() }.buttonStyle(.safe).padding(.top, 6)
        } else if model.feed != nil {
            Button { Task { await model.refresh() } } label: { RowLabel(image: "arrow.clockwise", title: "Refresh").pane() }.buttonStyle(.safe).padding(.top, 6)
        }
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
    @ObservedObject private var marks = Marks.shared
    @ObservedObject private var library = Library.shared
    @State private var wash: Wash?
    @State private var beats = 0
    @Environment(\.accessibilityReduceMotion) private var isCalm
    @Environment(\.dynamicTypeSize) private var type

    /// The long side in pixels that fills the width. What is cut off at the top and bottom of very long ones still has to be drawn.
    static func pixels(_ post: Post) -> Int { Int(min(1800, 420 * max(1, 1 / max(0.05, post.aspect)))) }

    /// Width by height of the picture's place in a list.
    static func box(_ aspect: Double) -> CGFloat { CGFloat(min(Look.shared.choices.showsWhole ? 4 : 2, max(0.7, aspect))) }

    var body: some View {
        VStack(spacing: 2) {
            Button(action: open) {
                Color.clear
                    .aspectRatio(Self.box(post.aspect), contentMode: .fit)
                    .overlay { if Look.shared.choices.showsWhole { WholePicture(post: post, box: Self.box(post.aspect)) } else { PostPicture(post: post) } }
                    .clipShape(Outer.top.shape())
                    .overlay(alignment: .bottomTrailing) { Badge(post: post, isSaved: library.entry(post)?.file != nil) }
                    .contentShape(Rectangle())
                    .matchedTransitionSource(id: post.id, in: pictures)
            }
            .accessibilityLabel(label)
            .accessibilityIdentifier("card.\(post.id)")
            foot
        }
        .buttonStyle(.safe)
        .scrollTransition(.interactive, axis: .vertical) { [isCalm] view, phase in
            view.scaleEffect(isCalm || phase.isIdentity ? 1 : 0.95).opacity(isCalm || phase.isIdentity ? 1 : 0.7)
        }
        .task(id: post.id) {
            wash = Washes.shared[post.id]
            if await PostPicture.learn(post) || wash == nil { withAnimation(.easeOut(duration: 0.2)) { wash = Washes.shared[post.id] } }
        }
    }

    private var colours: Tint { Tint(wash ?? Washes.shared[post.id]) }

    private var foot: some View {
        HStack(spacing: 2) {
            if !type.isAccessibilitySize { heart.frame(width: 50) }
            NavigationLink(value: Route.post(post)) {
                HStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(post.artists.first.map(readable) ?? "Unknown artist").font(.headline).lineLimit(1).minimumScaleFactor(0.9)
                        if let says { Text(says).font(.footnote.weight(.semibold)).foregroundStyle(Color.amber).lineLimit(1) } else if Look.shared.choices.showsNumbers { numbers }
                    }
                    .padding(.leading, 10)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right").font(.system(size: 16, weight: .bold)).foregroundStyle(.white).frame(width: 30).frame(maxHeight: .infinity).background(colours.handle)
                }
                .foregroundStyle(Color.words)
                .frame(maxWidth: .infinity, minHeight: 48)
                .pane(type.isAccessibilitySize ? .bottom : .bottomRight, LinearGradient(colors: [colours.left, colours.right], startPoint: .leading, endPoint: .trailing))
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(post.artists.first.map(readable) ?? "Unknown artist"). Score \(marks.score(post)). \(post.comments) comments.")
            .accessibilityHint("Opens the post")
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("open.\(post.id)")
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var numbers: some View {
        let vote = marks.vote(post)
        return HStack(spacing: 7) {
            HStack(spacing: 2) {
                Image(systemName: vote < 0 ? "arrowtriangle.down.fill" : "arrowtriangle.up.fill").font(.system(size: 7))
                Text(short(marks.score(post)))
            }
            .foregroundStyle(vote > 0 ? Color.up : vote < 0 ? .down : .words.opacity(0.74))
            if post.comments > 0 {
                HStack(spacing: 2) { Image(systemName: "bubble.left").font(.system(size: 9, weight: .semibold)); Text(short(post.comments)) }
            }
            if let date = post.createdAt { Text(age(of: date, at: Date())).opacity(0.8) }
        }
        .numerals(12, .medium)
        .foregroundStyle(Color.words.opacity(0.74))
        .lineLimit(1)
    }

    private var heart: some View {
        let on = marks.isFavourite(post)
        return Button { if !on { beats += 1 }; marks.toggleFavourite(post) } label: {
            VStack(spacing: 1) {
                HeartBeat(isOn: on, beats: beats)
                Text(short(marks.favourites(post))).numerals(11).foregroundStyle(on ? Color.heartWords : .words.opacity(0.74)).contentTransition(.numericText())
            }
            .frame(maxWidth: .infinity, minHeight: 48, maxHeight: .infinity)
            .pane(.bottomLeft, on ? Color.heartPane : colours.left)
            .animation(.easeOut(duration: 0.15), value: on)
        }
        .accessibilityLabel(on ? "Remove favourite" : "Favourite")
        .accessibilityIdentifier("heart.\(post.id)")
    }

    private var label: String {
        let what = post.kind == .video ? "Video" : post.kind == .gif ? "Moving picture" : "Picture"
        return [what, post.duration.map(span), post.artists.first.map { "by \(readable($0))" }].compactMap { $0 }.joined(separator: ", ")
    }
}

/// A list that was opened from somewhere.
struct FeedPage: View {
    let feed: Feed
    let title: String
    @StateObject private var model: FeedModel

    init(feed: Feed, title: String) {
        self.feed = feed
        self.title = title
        _model = StateObject(wrappedValue: .of(feed))
    }

    /// A single tag can be followed.
    private var tag: String? {
        guard case .search(let text) = feed, !text.contains(" "), !text.contains(":"), !text.contains("*"), !text.hasPrefix("-") else { return nil }
        return text
    }

    var body: some View {
        FeedView(model: model)
            .navigationTitle { TitleWords(names: [title], model: model) }
            .listOptions(model, title: title, tag: tag)
    }
}

/// The line under the clock: where one is and what is beside it, and what the list has to say.
struct TitleWords: View {
    let names: [String]
    @ObservedObject var model: FeedModel
    /// A tap on it shows all pages.
    var opens = false
    @State private var isSlow = false

    var body: some View {
        HStack(spacing: 8) {
            if isSlow {
                LoadingMark(size: 11)
                Text("Loading").foregroundStyle(Color.amber)
            } else if let new = model.arrived {
                Text("\(new.count) new \(Image(systemName: "arrow.up.to.line"))").foregroundStyle(Color.amber)
                ForEach(names.dropFirst().prefix(1), id: \.self) { Text($0).opacity(0.5) }
            } else if model.isOffline {
                Text("\(Image(systemName: "wifi.slash")) Offline").foregroundStyle(Color.warn)
            } else {
                ForEach(names.indices, id: \.self) { at in
                    HStack(spacing: 3) { Text(names[at]); if at == 0, opens { PageSign() } }.opacity(at == 0 ? 1 : 0.5)
                }
            }
        }
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(Color.words)
        .lineLimit(1)
        .fixedSize()
        .task(id: model.state == .loading) {
            guard model.state == .loading else { isSlow = false; return }
            // A quick answer is not worth a word.
            try? await Task.sleep(for: .seconds(0.4))
            if !Task.isCancelled { isSlow = true }
        }
    }
}

/// Beside the name of a page of the main screen: a tap there leads anywhere.
struct PageSign: View {
    var body: some View { Image(systemName: "chevron.down").font(.system(size: 8, weight: .heavy)).foregroundStyle(Color.amber).accessibilityHidden(true) }
}

