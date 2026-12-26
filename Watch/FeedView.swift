import SwiftUI
import TawnyKit

/// Pictures edge to edge, moved with the crown. A tap on one opens it large; the line below leads to the post.
struct FeedView: View {
    @ObservedObject var model: FeedModel
    @State private var opened: Opened?
    @State private var lookahead = Lookahead()
    @StateObject private var pull = Pull()

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(model.posts) { post in
                        Card(post: post, isComic: false) { opened = Opened(post: post, list: model) }
                    }
                    FeedEnd(model: model)
                }
                .scrollTargetLayout()
            }
            .onScrollTargetVisibilityChange(idType: Int.self, threshold: 0.05) { lookahead.see($0, in: model) }
            .onChange(of: model.posts.count) { lookahead.changed(model) }
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top < 60 } action: { _, top in model.isAtTop = top }
            .pullToRefresh(pull, isRefreshing: model.isRefreshing) { await model.refresh() }
            .overlay(alignment: .top) { PullSign(pull: pull, isRefreshing: model.isRefreshing && !model.posts.isEmpty) }
            .overlay(alignment: .top) {
                if let new = model.arrived {
                    Button("\(new.count) new", systemImage: "arrow.up") {
                        model.showArrived()
                        if let first = model.posts.first { reader.scrollTo(first.id, anchor: .top) }
                    }
                    .buttonStyle(.borderedProminent).controlSize(.mini).fixedSize()
                    .accessibilityIdentifier("arrived")
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(.snappy(duration: 0.25), value: model.arrived?.count)
        }
        .accessibilityIdentifier("feed")
        #if DEBUG
        .overlay(alignment: .bottom) { Text("\(model.refreshes)").font(.system(size: 6)).opacity(0.02).allowsHitTesting(false).accessibilityIdentifier("feed.refreshes") }
        #endif
        .task { await model.open() }
        .viewer($opened)
    }
}

/// How far the list is pulled, then that it loads.
struct PullSign: View {
    @ObservedObject var pull: Pull
    let isRefreshing: Bool

    var body: some View {
        ZStack {
            if isRefreshing { ProgressView().controlSize(.mini).accessibilityIdentifier("refreshing") } else if pull.progress > 0 {
                Circle().trim(from: 0, to: pull.progress).stroke(pull.isReady ? Color.accentColor : .secondary, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .scaleEffect(pull.isReady ? 1.15 : 1)
                    .animation(.snappy(duration: 0.15), value: pull.isReady)
            }
        }
        .frame(width: 20, height: 20)
        .padding(.top, 4)
        .allowsHitTesting(false)
    }
}

/// Something loads: a line that runs along.
struct LoadingLine: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { time in
            let part = time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.2) / 1.2
            Capsule().fill(.white.opacity(0.2)).frame(width: 80, height: 3)
                .overlay(alignment: .leading) { Capsule().fill(.white).frame(width: 26, height: 3).offset(x: -26 + 106 * part) }
                .clipShape(Capsule())
        }
        .accessibilityLabel("Loading")
    }
}

/// Below the last post: loading, what went wrong, or why there is nothing.
struct FeedEnd: View {
    @ObservedObject var model: FeedModel

    var body: some View {
        VStack(spacing: 8) {
            switch model.state {
            case .loading: ProgressView().accessibilityLabel("Loading")
            case .failed(let text):
                Text(text).font(.footnote).multilineTextAlignment(.center)
                Button("Try Again") { Task { await model.more() } }.buttonStyle(.bordered)
            case .idle:
                if model.posts.isEmpty { Text(empty).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center) }
                if model.hidden > 0, !model.hasMore { Text("\(model.hidden) hidden by your blacklist").font(.footnote).foregroundStyle(.secondary) }
                if model.feed != nil { Button("Refresh", systemImage: "arrow.clockwise") { Task { await model.refresh() } }.buttonStyle(.bordered) }
            }
        }
        .padding()
    }

    private var empty: String {
        switch model.feed {
        case .subscriptions: "Nothing here yet. Follow an artist or a tag to see new posts."
        case .favourites: "No favourites yet."
        default: "No posts found."
        }
    }
}

struct Card: View {
    let post: Post
    /// Pages of a comic are shown whole.
    let isComic: Bool
    let open: () -> Void
    @ObservedObject private var marks = Marks.shared

    /// The long side in pixels that fills the width. What is cut off at the top and bottom of very long ones still has to be drawn.
    static func pixels(_ post: Post) -> Int { Int(min(1800, 420 * max(1, 1 / max(0.05, post.aspect)))) }

    private var url: URL? {
        // A saved page is there without a connection.
        if isComic, post.kind != .video, let saved = Library.shared.file(for: post) { return saved }
        return post.still(webp: Pictures.readsWebp)
    }

    private var aspect: Double { isComic ? max(0.2, post.aspect) : min(2, max(0.7, post.aspect)) }

    var body: some View {
        VStack(spacing: 0) {
            Button(action: open) {
                Color(white: 0.12)
                    .aspectRatio(aspect, contentMode: .fit)
                    // Long pictures need more height for the same width.
                    .overlay { RemotePicture(url: url, small: post.small(webp: Pictures.readsWebp), pixels: Self.pixels(post)) }
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(alignment: .bottomTrailing) { badge }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(post.kind == .video ? "Video" : "Picture")
            .accessibilityIdentifier("card.\(post.id)")
            if !isComic { line }
        }
    }

    private var line: some View {
        HStack(spacing: 0) {
            NavigationLink(value: Route.post(post)) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(post.artists.first.map(readable) ?? "Unknown artist").font(.footnote).lineLimit(1)
                    Text("\(post.score) points").font(.caption2).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .accessibilityIdentifier("open.\(post.id)")
            Button { marks.toggleFavourite(post) } label: {
                Image(systemName: marks.isFavourite(post) ? "heart.fill" : "heart")
                    .foregroundStyle(marks.isFavourite(post) ? .pink : .secondary)
                    .frame(width: 48, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(marks.isFavourite(post) ? "Remove favourite" : "Favourite")
            .accessibilityIdentifier("heart.\(post.id)")
        }
        .buttonStyle(.plain)
        .padding(.leading, 8)
    }

    @ViewBuilder private var badge: some View {
        if post.kind != .picture {
            HStack(spacing: 3) {
                Image(systemName: post.kind == .gif ? "photo.stack" : post.hasSound ? "speaker.wave.2.fill" : "play.fill")
                if let seconds = post.duration { Text(clock(seconds)) }
            }
            .font(.caption2.monospacedDigit())
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(.black.opacity(0.65), in: Capsule())
            .padding(6)
        }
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
            .navigationTitle(title)
            .listOptions(model, tag: tag)
    }
}

func readable(_ tag: String) -> String { tag.replacingOccurrences(of: "_", with: " ") }

func clock(_ seconds: Double) -> String {
    let all = Int(seconds.rounded())
    return all >= 3600 ? String(format: "%d:%02d:%02d", all / 3600, all / 60 % 60, all % 60) : String(format: "%d:%02d", all / 60, all % 60)
}

func megabytes(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
