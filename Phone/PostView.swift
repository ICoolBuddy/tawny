import SwiftUI
import TawnyKit

/// Everything about one post: the picture whole, who made it, what belongs to it, its tags. What one does with it stays at the bottom.
struct PostView: View {
    let post: Post
    @StateObject private var list = FeedModel(feed: nil)
    @ObservedObject private var session = Session.shared
    @State private var opened: Opened?
    @EnvironmentObject private var navigator: Navigator
    @State private var wash: Wash?
    @State private var artistPosts: Int?
    @State private var comment: TawnyKit.Comment?
    @State private var pool: Pool?
    @State private var allGeneral = false
    @State private var held: String?
    @AppStorage(Prefs.hasOpened) private var hasOpened = false
    @Namespace private var pictures

    /// In the site's order; artists stand on top of the page already.
    private static let kinds = [("contributor", "Contributors"), ("copyright", "Series"), ("character", "Characters"), ("species", "Species"), ("general", "Tags"), ("lore", "Lore"), ("meta", "About the file")]
    private var tint: Tint { Tint(wash ?? Washes.shared[post.id]) }

    var body: some View {
        ScrollView {
            VStack(spacing: 3) {
                Button { list.show([post]); opened = Opened(post: post, list: list) } label: {
                    // Whole. Very tall ones get a box as high as most of the screen.
                    WholePicture(post: post, url: Library.shared.poster(for: post), box: min(4, max(0.62, post.aspect)))
                        .overlay { if post.kind == .video { Image(systemName: "play.fill").font(.system(size: 26, weight: .bold)).foregroundStyle(Color.words).frame(width: 68, height: 68).background(.black.opacity(0.6), in: Circle()) } }
                        .contentShape(Rectangle()).matchedTransitionSource(id: post.id, in: pictures)
                }
                .accessibilityLabel(post.kind == .video ? "Play the video" : "Open the picture large").accessibilityIdentifier("post.picture")
                .padding(.bottom, 5)
                VStack(spacing: 3) {
                    ForEach(Array(post.artists.prefix(4)), id: \.self) { artist($0) }
                    around
                    MoreLike(post: post)
                    tags
                    SectionName("About")
                    if !post.description.isEmpty { Text(plain(post.description)).font(.subheadline).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16) }
                    Text(post.facts).font(.subheadline).foregroundStyle(Color.wordsSecond).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.top, 4)
                }
                .padding(.horizontal, 8)
            }
            .padding(.bottom, 30)
        }
        .foregroundStyle(Color.words)
        .background { LinearGradient(colors: [tint.left, .black], startPoint: .top, endPoint: .center).ignoresSafeArea() }
        .buttonStyle(.safe)
        .safeAreaBar(edge: .bottom) { PostActions(post: post) { navigator.path.append($0) } }
        .scrollEdgeEffectStyle(.hard, for: .vertical)
        .toolbar(.hidden, for: .tabBar)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Menu { PostMenu(post: post) { navigator.path.append($0) } } label: { Image(systemName: "ellipsis") } } }
        .screenTitle("")
        .accessibilityIdentifier("post")
        .viewer($opened, from: pictures)
        .onAppear { hasOpened = true; wash = Washes.shared[post.id] }
        .task { await load() }
        .confirmationDialog(held.map(readable) ?? "", isPresented: Binding { held != nil } set: { if !$0 { held = nil } }, titleVisibility: .visible) {
            if let held {
                if session.follows != nil { Button(session.isFollowed(held) ? "Stop following" : "Follow") { session.toggleFollow(held) } }
                Button("Hide on this iPhone", role: .destructive) { session.hide(held) }
            }
        }
    }

    /// One after the other, and what is not there is not missed.
    private func load() async {
        if await PostPicture.learn(post) { withAnimation(.easeOut(duration: 0.3)) { wash = Washes.shared[post.id] } }
        let site = session.site
        // What one came to read first.
        if comment == nil, post.comments > 0 { comment = (try? await site.comments(on: post.id))?.first }
        if Task.isCancelled { return }
        await session.loadFollows()
        if artistPosts == nil, let first = post.artists.first { artistPosts = try? await site.count(of: first) }
        if Task.isCancelled { return }
        if pool == nil, let first = post.pools.first { pool = try? await site.pool(first) }
    }

    private func artist(_ name: String) -> some View {
        let follows = session.isFollowed(name)
        return HStack(spacing: 3) {
            NavigationLink(value: Route.feed(.search(name), readable(name))) {
                HStack(spacing: 12) {
                    Capsule().fill(Color.category("artist")).frame(width: 5, height: 34)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(readable(name)).font(.title3.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                        if name == post.artists.first, let artistPosts { Text("\(artistPosts) posts").font(.subheadline).foregroundStyle(Color.words.opacity(0.74)) }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(Color.words.opacity(0.6))
                }
                .padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 62).pane(.left, tint.left)
            }
            .accessibilityIdentifier("artist.\(name)")
            Button { session.toggleFollow(name) } label: {
                PaneLabel(image: follows ? "bell.fill" : "bell", text: follows ? "Following" : "Follow", color: follows ? .amber : .words, second: .words.opacity(0.74), height: 62).frame(width: 84).pane(.right, tint.right)
            }
            .disabled(session.follows == nil).accessibilityIdentifier("bell.\(name)")
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var around: some View {
        VStack(spacing: 3) {
            if post.comments > 0 {
                NavigationLink(value: Route.comments(post)) { RowLabel(image: "bubble.left", title: post.comments == 1 ? "1 comment" : "\(post.comments) comments", detail: comment.map { "“\(plain($0.body))”" }, leads: true).pane() }.accessibilityIdentifier("comments")
            }
            ForEach(post.pools.prefix(3), id: \.self) { id in
                let page = pool.flatMap { pool in pool.id == id ? pool.post_ids.firstIndex(of: post.id).map { "Page \($0 + 1) of \(pool.post_ids.count)" } : nil }, title = pool.flatMap { $0.id == id ? $0.title : nil } ?? "Comic or series"
                NavigationLink(value: Route.feed(.pool(id), title)) { RowLabel(image: "book.closed", title: title, detail: page, leads: true).pane() }
            }
            if let parent = post.parent { NavigationLink(value: Route.feed(.search("id:\(parent)"), "Original")) { RowLabel(image: "arrow.turn.left.up", title: "Original", leads: true).pane() } }
            if !post.children.isEmpty { NavigationLink(value: Route.feed(.search("parent:\(post.id)"), "Versions")) { RowLabel(image: "square.on.square", title: "\(post.children.count) versions", leads: true).pane() } }
        }
        .padding(.top, 5)
    }

    @ViewBuilder private var tags: some View {
        ForEach(Self.kinds, id: \.0) { kind, title in
            if let all = post.tags[kind], !all.isEmpty {
                let few = kind == "general" && !allGeneral && all.count > 26
                SectionName(title)
                Flow(gap: 6) {
                    ForEach(few ? Array(all.prefix(24)) : all, id: \.self) { tag in
                        NavigationLink(value: Route.feed(.search(tag), readable(tag))) { TagChip(name: tag, kind: kind) }
                            .contextMenu {
                                if session.follows != nil { Button(session.isFollowed(tag) ? "Stop following" : "Follow", systemImage: "bell") { session.toggleFollow(tag) } }
                                Button("Hide on this iPhone", systemImage: "eye.slash", role: .destructive) { session.hide(tag) }
                            }
                    }
                    if few { Button { allGeneral = true } label: { Text("+ \(all.count - 24)").font(.subheadline.weight(.semibold)).foregroundStyle(Color.amber).padding(.horizontal, 14).frame(height: 38).background(Color.pane, in: RoundedRectangle(cornerRadius: 10)) } }
                }
                .padding(.horizontal, 8).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// More by the artist and similar posts, to be pushed along.
private struct MoreLike: View {
    let post: Post
    @State private var byArtist: [Post] = []
    @State private var alike: [Post] = []
    @State private var asked = false
    @State private var alikeFeed: Feed?

    var body: some View {
        VStack(spacing: 0) {
            if let artist = post.artists.first, !byArtist.isEmpty { row("More by \(readable(artist))", byArtist, .search(artist), readable(artist)) }
            if !alike.isEmpty, let alikeFeed { row("Similar", alike, alikeFeed, "Similar") }
        }
        .task {
            guard !asked else { return }
            try? await Task.sleep(for: .seconds(0.8))
            guard !Task.isCancelled else { return }
            asked = true
            let site = Session.shared.site, blacklist = Session.shared.blacklist
            func ask(_ feed: Feed) async -> [Post] { Array(((try? await site.posts(feed, page: nil, limit: 16))?.posts ?? []).filter { $0.id != post.id && $0.isAvailable && !blacklist.hides($0) }.prefix(12)) }
            if let artist = post.artists.first { byArtist = await ask(.search(artist)) }
            let ids = ((try? await site.similar(to: post.id)) ?? []).prefix(20).map(String.init)
            guard !ids.isEmpty, !Task.isCancelled else { return }
            alikeFeed = .search("id:\(ids.joined(separator: ","))")
            alike = await ask(alikeFeed!)
        }
    }

    private func row(_ title: String, _ posts: [Post], _ feed: Feed, _ name: String) -> some View {
        VStack(spacing: 0) {
            SectionName(title)
            ScrollView(.horizontal) {
                HStack(spacing: 3) {
                    ForEach(posts) { one in
                        NavigationLink(value: Route.post(one)) { Color.clear.frame(width: 112, height: 132).overlay { PostPicture(post: one, pixels: 420) }.cut((one.id == posts.first?.id ? Outer.left : []).shape()) }
                            .accessibilityLabel(one.kind == .video ? "Video" : "Picture")
                    }
                    NavigationLink(value: Route.feed(feed, name)) { Text("All").font(.body.weight(.semibold)).foregroundStyle(Color.amber).frame(width: 84, height: 132).pane(.right) }
                }
            }
            .scrollIndicators(.hidden).scrollClipDisabled()
        }
    }
}

struct CommentsView: View {
    let post: Post
    @State private var comments: [TawnyKit.Comment]?
    @State private var problem: String?

    var body: some View {
        PanePage {
            if let problem { Text(problem).padding(20) } else if comments == nil { WaitingRows(kind: .comment, count: min(6, max(1, post.comments))) }
            ForEach(comments ?? []) { comment in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 9) { Portrait(name: comment.creator_name ?? "?", size: 28); Text(comment.creator_name ?? "Someone").font(.subheadline.weight(.semibold)).foregroundStyle(Color.wordsSecond) }
                    Text(plain(comment.body)).font(.body).foregroundStyle(Color.words)
                }
                .padding(14).frame(maxWidth: .infinity, alignment: .leading).pane()
            }
        }
        .screenTitle("Comments")
        .task { do { comments = try await Session.shared.site.comments(on: post.id) } catch { if !Task.isCancelled { problem = explain(error) } } }
    }
}
