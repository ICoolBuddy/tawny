import SwiftUI
import TawnyKit

/// Pictures edge to edge, moved with the crown. A tap on one opens it large; the line below leads to the post.
struct FeedView: View {
    @ObservedObject var model: FeedModel
    /// Pages of a comic are shown whole.
    var isComic = false
    @State private var opened: Opened?

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 6) {
                ForEach(model.posts) { post in
                    Card(post: post, isComic: isComic) { opened = Opened(post: post, list: model) }
                        .onAppear { if model.posts.suffix(6).first?.id == post.id { Task { await model.more() } } }
                }
                footer
            }
        }
        .accessibilityIdentifier("feed")
        .task { await model.open() }
        .viewer($opened)
    }

    @ViewBuilder private var footer: some View {
        VStack(spacing: 8) {
            switch model.state {
            case .loading: ProgressView().accessibilityLabel("Loading")
            case .failed(let text):
                Text(text).font(.footnote).multilineTextAlignment(.center)
                Button("Try Again") { Task { if model.posts.isEmpty { await model.refresh() } else { await model.more() } } }
            case .idle:
                if model.posts.isEmpty { Text(empty).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center) }
                if model.hidden > 0, !model.hasMore { Text("\(model.hidden) hidden by your blacklist").font(.footnote).foregroundStyle(.secondary) }
                if model.feed != nil { Button("Refresh", systemImage: "arrow.clockwise") { Task { await model.refresh() } } }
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
    let isComic: Bool
    let open: () -> Void
    @ObservedObject private var marks = Marks.shared

    private var aspect: Double { isComic ? max(0.2, post.aspect) : min(2, max(0.7, post.aspect)) }

    var body: some View {
        VStack(spacing: 0) {
            Button(action: open) {
                Color(white: 0.12)
                    .aspectRatio(aspect, contentMode: .fit)
                    // Long pictures need more height for the same width.
                    .overlay { RemotePicture(url: post.sample?.url ?? post.preview?.url ?? post.original.url, small: post.preview?.url, pixels: Int(min(1800, 420 * max(1, 1 / post.aspect)))) }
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
    @ObservedObject private var session = Session.shared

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

    private var isComic: Bool { if case .pool = feed { true } else { false } }

    var body: some View {
        FeedView(model: model, isComic: isComic)
            .navigationTitle(title)
            .toolbar {
                if let tag {
                    ToolbarItem(placement: .topBarTrailing) {
                        let follows = session.follows?[tag] != nil
                        Button { Task { await session.toggleFollow(tag) } } label: { Image(systemName: follows ? "bell.fill" : "bell") }
                            .disabled(session.follows == nil)
                            .accessibilityLabel(follows ? "Stop following" : "Follow")
                    }
                }
            }
            .task { if tag != nil { await session.loadFollows() } }
    }
}

func readable(_ tag: String) -> String { tag.replacingOccurrences(of: "_", with: " ") }

func clock(_ seconds: Double) -> String {
    let all = Int(seconds.rounded())
    return all >= 3600 ? String(format: "%d:%02d:%02d", all / 3600, all / 60 % 60, all % 60) : String(format: "%d:%02d", all / 60, all % 60)
}

func megabytes(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
