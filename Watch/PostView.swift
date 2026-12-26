import SwiftUI
import TawnyKit

/// Trial: what on this page takes the crown away from it. 1: without the strips of pictures. 2: strips that take no focus. 3: strips that do not scroll. 4: no colour behind the page. 5: a fixed row of three.
var crownWay: Int {
    #if DEBUG
    UserDefaults.standard.integer(forKey: "crownWay")
    #else
    0
    #endif
}

/// Everything about one post. What one does with it is on the first screen; the rest follows below.
struct PostView: View {
    let post: Post
    @StateObject private var list = FeedModel(feed: nil)
    @ObservedObject private var session = Session.shared
    @State private var opened: Opened?
    @State private var tint = Tint.plain
    @State private var artistPosts: Int?
    @State private var comment: TawnyKit.Comment?
    @State private var pool: Pool?
    @State private var allGeneral = false
    @State private var wholeText = false
    @State private var held: String?
    @AppStorage(Prefs.hasOpened) private var hasOpened = false
    @Namespace private var pictures

    /// In the site's order; artists stand on top of the page already.
    private static let kinds = [("contributor", "Contributors"), ("copyright", "Series"), ("character", "Characters"), ("species", "Species"), ("general", "Tags"), ("lore", "Lore"), ("meta", "About the file")]

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 4) {
                Button { list.show([post]); opened = Opened(post: post, list: list) } label: {
                    Color.clear.frame(height: 112)
                        .overlay(alignment: .top) { PostPicture(post: post, url: Library.shared.poster(for: post)).aspectRatio(max(0.4, post.aspect), contentMode: .fill).frame(maxWidth: .infinity, maxHeight: 112, alignment: .top).clipped() }
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: post.kind == .video ? "play.fill" : "arrow.up.left.and.arrow.down.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Color.words)
                                .frame(width: 26, height: 22).background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 7)).padding(6)
                        }
                        .clipShape(Outer.top.shape())
                        .contentShape(Rectangle())
                        .matchedTransitionSource(id: post.id, in: pictures)
                }
                .accessibilityLabel(post.kind == .video ? "Play the video" : "Open the picture large")
                .accessibilityIdentifier("card.\(post.id)")
                VStack(spacing: 2) {
                    ForEach(Array(post.artists.prefix(4)), id: \.self) { artist($0) }
                    VotePanes(post: post, outer: [])
                    ActionPanes(post: post)
                }
                around
                if crownWay != 1 { MoreLike(post: post) }
                tags
                about
            }
            .padding(.horizontal, 4).padding(.bottom, 12)
        }
        .buttonStyle(.safe)
        .accessibilityIdentifier("post")
        .screenTitle("Post")
        .containerBackground(LinearGradient(colors: [crownWay == 4 ? .black : tint.left, .black], startPoint: .top, endPoint: .bottom), for: .navigation)
        .viewer($opened, from: pictures)
        .onAppear { hasOpened = true; tint = Tint(Washes.shared[post.id]) }
        .task { await load() }
        .confirmationDialog(held.map(readable) ?? "", isPresented: Binding { held != nil } set: { if !$0 { held = nil } }, titleVisibility: .visible) {
            if let held {
                if session.follows != nil { Button(session.follows?[held] != nil ? "Stop following" : "Follow") { Task { await session.toggleFollow(held) } } }
                Button("Hide on this Watch", role: .destructive) { session.hide(held) }
            }
        }
    }

    /// One after the other, and what is not there is not missed.
    private func load() async {
        if await PostPicture.learn(post) { withAnimation(.easeOut(duration: 0.3)) { tint = Tint(Washes.shared[post.id]) } }
        let site = session.site
        await session.loadFollows()
        if artistPosts == nil, let first = post.artists.first { artistPosts = try? await site.count(of: first) }
        if Task.isCancelled { return }
        if pool == nil, let first = post.pools.first { pool = try? await site.pool(first) }
        if Task.isCancelled { return }
        if comment == nil, post.comments > 0 { comment = (try? await site.comments(on: post.id))?.first }
    }

    private func artist(_ name: String) -> some View {
        let follows = session.follows?[name] != nil
        return HStack(spacing: 2) {
            NavigationLink(value: Route.feed(.search(name), readable(name))) {
                HStack(spacing: 8) {
                    Capsule().fill(Color.category("artist")).frame(width: 4, height: 26)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(readable(name)).font(.headline).lineLimit(1).minimumScaleFactor(0.8)
                        if name == post.artists.first, let artistPosts { Text("\(artistPosts) posts").font(.footnote).foregroundStyle(Color.words.opacity(0.74)) }
                    }
                    Spacer(minLength: 0)
                }
                .foregroundStyle(Color.words)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: 44)
                .pane([], tint.left)
            }
            .accessibilityIdentifier("artist.\(name)")
            Button { Task { await session.toggleFollow(name) } } label: {
                Image(systemName: follows ? "bell.fill" : "bell").font(.system(size: 17, weight: .semibold)).foregroundStyle(follows ? Color.amber : .words)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 46).frame(minHeight: 44, maxHeight: .infinity)
                    .pane([], tint.right)
            }
            .disabled(session.follows == nil)
            .accessibilityLabel(follows ? "Stop following" : "Follow")
            .accessibilityIdentifier("bell.\(name)")
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Around it

    @ViewBuilder private var around: some View {
        VStack(spacing: 2) {
            if post.comments > 0 {
                NavigationLink(value: Route.comments(post)) {
                    RowLabel(image: "bubble.left", title: post.comments == 1 ? "1 comment" : "\(post.comments) comments", detail: comment.map { "“\(plain($0.body))”" }).pane()
                }
                .accessibilityIdentifier("comments")
            }
            ForEach(post.pools.prefix(3), id: \.self) { id in
                let page = pool.flatMap { pool in pool.id == id ? pool.post_ids.firstIndex(of: post.id).map { "Page \($0 + 1) of \(pool.post_ids.count)" } : nil }
                NavigationLink(value: Route.comic(id)) { RowLabel(image: "book.closed", title: pool.flatMap { $0.id == id ? $0.title : nil } ?? "Comic or series", detail: page).pane() }.accessibilityIdentifier("pool.\(id)")
            }
            if post.parent != nil || !post.children.isEmpty {
                HStack(spacing: 2) {
                    if let parent = post.parent { NavigationLink(value: Route.feed(.search("id:\(parent)"), "Original")) { PaneLabel(image: "arrow.turn.left.up", text: "Original").pane(post.children.isEmpty ? .all : .left) } }
                    if !post.children.isEmpty { NavigationLink(value: Route.feed(.search("parent:\(post.id)"), "Versions")) { PaneLabel(image: "square.on.square", text: "\(post.children.count) versions").pane(post.parent == nil ? .all : .right) } }
                }
            }
        }
        .padding(.top, 4)
    }

    // MARK: Tags

    @ViewBuilder private var tags: some View {
        ForEach(Self.kinds, id: \.0) { kind, title in
            if let all = post.tags[kind], !all.isEmpty {
                let few = kind == "general" && !allGeneral && all.count > 14
                SectionName(title)
                Flow {
                    ForEach(few ? Array(all.prefix(12)) : all, id: \.self) { tag in
                        NavigationLink(value: Route.feed(.search(tag), readable(tag))) { TagChip(name: tag, kind: kind) }
                            .simultaneousGesture(LongPressGesture(minimumDuration: 0.45).onEnded { _ in SwipeGuard.hold(); Haptics.play(.click); held = tag })
                    }
                    if few {
                        Button { allGeneral = true } label: { Text("+ \(all.count - 12)").font(.footnote.weight(.semibold)).foregroundStyle(Color.amber).padding(.horizontal, 11).frame(height: 36).background(Color.pane, in: RoundedRectangle(cornerRadius: 9)) }
                            .accessibilityLabel("Show all \(all.count) tags")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var about: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionName("About")
            if !post.description.isEmpty {
                Text(plain(post.description)).font(.footnote).lineLimit(wholeText ? nil : 4).onTapGesture { withAnimation { wholeText.toggle() } }
            }
            Text(facts).font(.footnote).foregroundStyle(Color.wordsSecond)
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var facts: String {
        var lines = [[["s": "Safe", "q": "Questionable", "e": "Explicit"][post.rating.rawValue] ?? "", post.ext.uppercased(), post.duration.map(clock) ?? ""],
                     ["\(post.original.width) × \(post.original.height)", megabytes(Int64(post.size))],
                     [post.uploaderName.map { "Uploaded by \($0)" } ?? "", post.createdAt?.formatted(date: .abbreviated, time: .omitted) ?? ""]]
        let hosts = Array(Set(post.sources.compactMap { URL(string: $0)?.host()?.replacingOccurrences(of: "www.", with: "") })).sorted().prefix(3)
        if !hosts.isEmpty { lines.append(["From \(hosts.joined(separator: ", "))"]) }
        return lines.map { $0.filter { !$0.isEmpty }.joined(separator: " · ") }.filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

struct TagChip: View {
    let name: String
    let kind: String

    var body: some View {
        let color = Color.category(kind)
        HStack(spacing: 6) {
            Capsule().fill(color).frame(width: 3.5, height: 16)
            Text(readable(name)).font(.footnote.weight(.semibold)).foregroundStyle(color.mix(with: .white, by: 0.22)).lineLimit(1)
        }
        .padding(.leading, 8).padding(.trailing, 10)
        .frame(height: 36)
        .background(color.opacity(0.17), in: RoundedRectangle(cornerRadius: 9))
        .contentShape(Rectangle().inset(by: -2))
        .accessibilityElement(children: .combine)
    }
}

/// Small pictures sideways: more by the artist, and posts like this one. Asked for only when it comes on screen.
private struct MoreLike: View {
    let post: Post
    @State private var byArtist: [Post] = []
    @State private var alike: [Post] = []
    @State private var alikeFeed: (Feed, String)?
    @State private var asked = false

    var body: some View {
        VStack(spacing: 4) {
            if let artist = post.artists.first, !byArtist.isEmpty { row("More by \(readable(artist))", byArtist, .search(artist), readable(artist)) }
            if !alike.isEmpty, let (feed, title) = alikeFeed { row(title, alike, feed, title) }
            // Something has to be there, or it would never come on screen.
            Color.clear.frame(height: 1)
        }
        .task {
            guard !asked else { return }
            // Votes and tags are looked at first; the site answers one question a second.
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            asked = true
            await load()
        }
    }

    private func load() async {
        let site = Session.shared.site, blacklist = Session.shared.blacklist
        func ask(_ feed: Feed) async -> [Post] {
            let answer = (try? await site.posts(feed, page: nil, limit: 14))?.posts ?? []
            return Array(answer.filter { $0.id != post.id && $0.isAvailable && !blacklist.hides($0) }.prefix(10))
        }
        if let artist = post.artists.first { byArtist = await ask(.search(artist)) }
        if Task.isCancelled { return }
        // The site knows similar posts for some; for the others, more of the one it shows.
        let ids = ((try? await site.similar(to: post.id)) ?? []).prefix(20).map(String.init)
        if !ids.isEmpty {
            let feed = Feed.search("id:\(ids.joined(separator: ","))")
            alikeFeed = (feed, "Similar")
            alike = await ask(feed)
        } else if let who = post.tags["character"]?.first {
            alikeFeed = (.search(who), "More with \(readable(who))")
            alike = await ask(.search(who))
        }
    }

    private func row(_ title: String, _ posts: [Post], _ feed: Feed, _ name: String) -> some View {
        VStack(spacing: 4) {
            SectionName(title)
            switch crownWay {
            case 2: strip(posts, feed, name).focusable(false)
            case 3: strip(posts, feed, name).scrollDisabled(true)
            case 5: HStack(spacing: 2) { few(Array(posts.prefix(3)), feed, name) }
            default: strip(posts, feed, name)
            }
        }
        .transition(.opacity)
    }

    private func strip(_ posts: [Post], _ feed: Feed, _ name: String) -> some View {
        ScrollView(.horizontal) { HStack(spacing: 2) { few(posts, feed, name, width: 62) } }.scrollIndicators(.hidden)
    }

    @ViewBuilder private func few(_ posts: [Post], _ feed: Feed, _ name: String, width: CGFloat? = nil) -> some View {
        ForEach(posts.indices, id: \.self) { at in
            NavigationLink(value: Route.post(posts[at])) {
                Color.clear.frame(width: width, height: 58).frame(maxWidth: width == nil ? .infinity : nil).overlay { PostPicture(post: posts[at], pixels: 150) }.clipShape((at == 0 ? Outer.left : []).shape())
            }
            .accessibilityLabel(posts[at].kind == .video ? "Video" : "Picture")
            .accessibilityIdentifier("more.\(posts[at].id)")
        }
        NavigationLink(value: Route.feed(feed, name)) { Text("All").font(.footnote.weight(.semibold)).foregroundStyle(Color.amber).frame(width: width == nil ? 44 : 52, height: 58).pane(.right) }
    }
}

struct CommentsView: View {
    let post: Post
    @State private var comments: [TawnyKit.Comment]?
    @State private var problem: String?

    var body: some View {
        PanePage {
            if let problem { Text(problem).font(.footnote).padding() } else if comments == nil { LoadingMark().padding(.top, 30) }
            ForEach(comments ?? []) { comment in
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Portrait(name: comment.creator_name ?? "?", size: 20)
                        Text(comment.creator_name ?? "Someone").font(.footnote.weight(.semibold)).foregroundStyle(Color.wordsSecond).lineLimit(1)
                        Spacer(minLength: 0)
                        if let score = comment.score, score != 0 { Text("\(score)").font(.footnote.monospacedDigit()).foregroundStyle(score > 0 ? Color.up : .down) }
                    }
                    Text(plain(comment.body)).font(.body)
                }
                .padding(.horizontal, 10).padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .pane()
            }
        }
        .screenTitle("Comments")
        .task {
            guard comments == nil else { return }
            do { comments = try await Session.shared.site.comments(on: post.id) } catch { problem = explain(error) }
        }
    }
}

/// The site's markup without its marks.
func plain(_ text: String) -> String {
    text.replacingOccurrences(of: #"\[quote\][\s\S]*?\[/quote\]"#, with: "", options: .regularExpression)
        .replacingOccurrences(of: #"\[/?[a-z]+(=[^\]]*)?\]"#, with: "", options: .regularExpression)
        .replacingOccurrences(of: #""([^"]+)":\S+"#, with: "$1", options: .regularExpression)
        .trimmingCharacters(in: .whitespacesAndNewlines)
}
