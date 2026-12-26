import SwiftUI
import TawnyKit

/// Who is on, what was going on, and where to go.
struct MenuView: View {
    @ObservedObject private var library = Library.shared
    @ObservedObject private var session = Session.shared
    @State private var opened: Opened?
    @State private var isMixing = false
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        PanePage {
            account
            goOn
            pair(NavigationLink(value: Route.library) { tile("Downloads", "arrow.down.to.line", library.isEmpty ? nil : library.shelf.alone.count, .topLeft) }.accessibilityIdentifier("menu.Downloads"),
                 NavigationLink(value: Route.playlists) { tile("Playlists", "play.square.stack", library.shelf.playlists.isEmpty ? nil : library.shelf.playlists.count, .topRight) }.accessibilityIdentifier("menu.Playlists"))
                .padding(.top, 4)
            pair(NavigationLink(value: Route.comics) { tile("Comics", "book.closed", library.shelf.comics.isEmpty ? nil : library.shelf.comics.count, .bottomLeft) }.accessibilityIdentifier("menu.Comics"),
                 Button { mix() } label: { tile("Shuffle", "shuffle", nil, .bottomRight) }.disabled(isMixing).accessibilityIdentifier("menu.Shuffle"))
            SectionName("Look around")
            pair(NavigationLink(value: Route.popular) { tile("Popular", "flame", nil, .topLeft) }.accessibilityIdentifier("menu.Popular"),
                 NavigationLink(value: Route.feed(.newest, "Newest")) { tile("Newest", "clock", nil, .topRight) }.accessibilityIdentifier("menu.Newest"))
            link("Saved searches", "bookmark", .saved, [])
            link("Followed tags", "bell", .following, .bottom, session.follows.map { "\($0.count)" })
            SectionName("Yours")
            pair(NavigationLink(value: Route.feed(.favourites, "Favourites")) { tile("Favourites", "heart", nil, .topLeft) }.accessibilityIdentifier("menu.Favourites"),
                 NavigationLink(value: Route.feed(.upvoted, "Upvoted")) { tile("Upvoted", "arrowshape.up", nil, .topRight) }.accessibilityIdentifier("menu.Upvoted"))
            link("Settings", "gearshape", .settings, .bottom)
        }
        .buttonStyle(.safe)
        .accessibilityIdentifier("menu")
        .viewer($opened)
    }

    // MARK: Account

    private var account: some View {
        let other = session.names.first { $0 != session.name }
        return HStack(spacing: 2) {
            NavigationLink(value: Route.accounts) {
                HStack(spacing: 8) {
                    Portrait(name: session.name)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(session.name).font(.headline).lineLimit(1).minimumScaleFactor(0.7)
                        HStack(spacing: 7) {
                            if let count = session.account?.favorite_count { small("heart", short(count)) }
                            if let count = session.follows?.count { small("bell", "\(count)") }
                        }
                    }
                    Spacer(minLength: 0)
                }
                .foregroundStyle(Color.words)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: 52)
                .pane(.left)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("account")
            if let other {
                Button { session.turnOn(other) } label: {
                    Portrait(name: other, size: 28)
                        .overlay(alignment: .bottomTrailing) { Image(systemName: "arrow.left.arrow.right").font(.system(size: 8, weight: .heavy)).foregroundStyle(Color.words).frame(width: 16, height: 16).background(.black, in: Circle()).offset(x: 6, y: 5) }
                        .frame(width: 48).frame(minHeight: 52, maxHeight: .infinity)
                        .pane(.right)
                }
                .accessibilityLabel("Switch to \(other)")
                .accessibilityIdentifier("account.other")
            } else {
                NavigationLink(value: Route.accounts) { Image(systemName: "plus").font(.system(size: 17, weight: .semibold)).foregroundStyle(Color.amber).frame(width: 48).frame(minHeight: 52, maxHeight: .infinity).pane(.right) }
                    .accessibilityLabel("Add an account")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .task { await session.loadFollows() }
    }

    private func small(_ image: String, _ text: String) -> some View {
        HStack(spacing: 3) { Image(systemName: image).font(.system(size: 10, weight: .semibold)); Text(text) }.font(.footnote.monospacedDigit()).foregroundStyle(Color.wordsSecond)
    }

    // MARK: Go on

    @ViewBuilder private var goOn: some View {
        if let last = GoOn.get() {
            switch last.kind {
            case .playlist:
                if let list = library.shelf.playlist(last.id), let id = list.post, let at = list.posts.firstIndex(of: id), let post = library.shelf.items[id]?.post {
                    Button { opened = Opened(PlayContext.of(list)) } label: {
                        goOnRow(list.name, "Go on, \(at + 1) of \(list.posts.count)", post: post, url: nil) {
                            Parts(lengths: library.posts(list.posts).map { max(1, $0.duration ?? 1) }, at: at, part: min(1, list.second / max(1, post.duration ?? 1)), height: 4)
                        }
                    }
                    .accessibilityIdentifier("menu.goOn")
                }
            case .comic:
                if let mark = Comics.shared.mark(last.id), mark.page < mark.pages {
                    NavigationLink(value: Route.comic(mark.id)) {
                        goOnRow(mark.title, "Go on, page \(mark.page) of \(mark.pages)", post: nil, url: mark.picture) { Parts(lengths: [1], at: 0, part: Double(mark.page) / Double(max(1, mark.pages)), height: 4) }
                    }
                    .accessibilityIdentifier("menu.goOn")
                }
            }
        }
    }

    private func goOnRow(_ title: String, _ detail: String, post: Post?, url: URL?, @ViewBuilder _ bar: () -> some View) -> some View {
        HStack(spacing: 8) {
            Color.paneHigh.frame(width: 50, height: 52).overlay { if let post { SavedPicture(post: post, pixels: 130) } else { RemotePicture(url: url, pixels: 130) } }.clipShape(Outer.left.shape())
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                Text(detail).font(.footnote).foregroundStyle(Color.wordsSecond).lineLimit(1).minimumScaleFactor(0.8)
                bar()
            }
            Image(systemName: "play.fill").font(.system(size: 17, weight: .bold)).foregroundStyle(Color.amber).padding(.trailing, 10)
        }
        .foregroundStyle(Color.words)
        .frame(maxWidth: .infinity, alignment: .leading)
        .pane()
        .padding(.top, 2)
        .accessibilityElement(children: .combine)
    }

    // MARK: Panes

    @ViewBuilder private func pair(_ left: some View, _ right: some View) -> some View {
        if type.isAccessibilitySize { VStack(spacing: 2) { left; right } } else { HStack(spacing: 2) { left; right } }
    }

    private func tile(_ title: String, _ image: String, _ count: Int?, _ outer: Outer) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Image(systemName: image).font(.system(size: 16, weight: .semibold)).foregroundStyle(Color.amber).frame(height: 19)
                Spacer(minLength: 0)
                if let count { Text("\(count)").font(.footnote.monospacedDigit()).foregroundStyle(Color.wordsSecond) }
            }
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.words).lineLimit(1).minimumScaleFactor(0.75)
        }
        .padding(.horizontal, 11).padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
        .pane(outer)
    }

    private func link(_ title: String, _ image: String, _ route: Route, _ outer: Outer, _ value: String? = nil) -> some View {
        NavigationLink(value: route) { RowLabel(image: image, title: title, value: value).pane(outer) }.accessibilityIdentifier("menu.\(title)")
    }

    /// Anything of the favourites, in no order.
    private func mix() {
        guard let feed = Feed.favourites.shuffled(for: session.name) else { return }
        isMixing = true
        Task {
            defer { isMixing = false }
            let model = FeedModel(feed: feed)
            await model.open()
            if let first = model.posts.first { opened = Opened(post: first, list: model) } else { session.notice = model.isOffline ? "No connection." : "No favourites to shuffle yet." }
        }
    }
}

struct PopularView: View {
    var body: some View {
        PanePage {
            ForEach(Feed.Scale.allCases.indices, id: \.self) { at in
                let scale = Feed.Scale.allCases[at], title = ["day": "Today", "week": "This week", "month": "This month"][scale.rawValue] ?? ""
                NavigationLink(value: Route.feed(.popular(scale), title)) { RowLabel(image: ["sun.max", "calendar.day.timeline.left", "calendar"][at % 3], title: title, height: 52).pane(Outer.row(at, of: Feed.Scale.allCases.count)) }
            }
        }
        .buttonStyle(.safe)
        .screenTitle("Popular")
    }
}

/// Loads something once and shows it as a block of rows.
private struct Loaded<Item: Identifiable, Row: View>: View {
    let title: String
    let empty: String
    let load: () async throws -> [Item]
    @ViewBuilder let row: (Item, Outer) -> Row
    @State private var items: [Item]?
    @State private var problem: String?
    @State private var attempt = 0

    var body: some View {
        PanePage {
            if let problem {
                Text(problem).font(.footnote).multilineTextAlignment(.center).padding(10)
                Button { attempt += 1 } label: { RowLabel(image: "arrow.clockwise", title: "Try Again").pane() }
            } else if let items {
                if items.isEmpty { Text(empty).font(.footnote).foregroundStyle(Color.wordsSecond).multilineTextAlignment(.center).padding(10) }
                ForEach(spots("item", items.map(\.id))) { row(items[$0.at], Outer.row($0.at, of: items.count)) }
            } else { LoadingMark().padding(.top, 30) }
        }
        .buttonStyle(.safe)
        .screenTitle(title)
        .task(id: attempt) { problem = nil; do { items = try await load() } catch { if !Task.isCancelled { problem = explain(error) } } }
    }
}

struct SavedView: View {
    var body: some View {
        Loaded(title: "Saved", empty: "Searches you save on the site appear here.", load: { try await Session.shared.site.savedSearches() }) { search, outer in
            let name = [search.name, search.query].compactMap { $0 }.first { !$0.isEmpty } ?? "Search"
            NavigationLink(value: Route.feed(.saved(search.id), readable(name))) { RowLabel(title: readable(name), value: (search.new_count ?? 0) > 0 ? "\(search.new_count ?? 0)" : nil, isNew: true).pane(outer) }
        }
    }
}

struct FollowingView: View {
    var body: some View {
        Loaded(title: "Followed", empty: "Open a post and tap the bell beside the artist.", load: { try await Session.shared.site.subscriptions() }) { entry, outer in
            let tag = entry.tag_name ?? ""
            NavigationLink(value: Route.feed(.search(tag), readable(tag))) { RowLabel(title: readable(tag)).pane(outer) }
        }
    }
}

// MARK: Search

struct SearchView: View {
    @State private var recent: [String] = []
    /// What is searched so far; every spoken or tapped tag is added.
    @State private var tags: [String] = []
    @State private var text = ""
    @State private var only = Only.all
    @State private var suggestions: [Suggestion] = []

    /// Spoken words are most likely one tag.
    private var asTag: String { text.lowercased().split(separator: " ").joined(separator: "_") }
    private var query: String { (tags + [["pictures": "-type:webm -type:mp4", "video": "type:webm", "sound": "type:webm sound"][only.rawValue] ?? ""]).filter { !$0.isEmpty }.joined(separator: " ") }

    var body: some View {
        PanePage {
            HStack(spacing: 2) {
                TextFieldLink(prompt: Text("Tag")) {
                    RowLabel(image: tags.isEmpty ? "magnifyingglass" : "plus", title: tags.isEmpty ? "Search" : "Another tag", height: 48).pane()
                } onSubmit: { text = $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .accessibilityIdentifier("search.field")
            }
            if !tags.isEmpty {
                Flow {
                    ForEach(tags, id: \.self) { tag in
                        Button { withAnimation(.snappy(duration: 0.2)) { tags.removeAll { $0 == tag } } } label: {
                            HStack(spacing: 5) { Text(readable(tag)).lineLimit(1); Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }.font(.footnote.weight(.semibold)).foregroundStyle(Color.ink)
                                .padding(.horizontal, 10).frame(height: 36).background(Color.amber, in: RoundedRectangle(cornerRadius: 9))
                        }
                        .accessibilityLabel("Remove \(readable(tag))")
                    }
                }
                .padding(.vertical, 4)
            }
            if !text.isEmpty {
                SectionName("Which one?")
                let own = !suggestions.contains { $0.name == asTag }
                ForEach(spots("suggestion", suggestions.map(\.name))) { spot in
                    let at = spot.at
                    Button { add(suggestions[at].name) } label: { suggestion(suggestions[at]).pane(Outer.row(at, of: suggestions.count + (own ? 1 : 0))) }.accessibilityIdentifier("suggestion.\(suggestions[at].name)")
                }
                if own { Button { add(asTag) } label: { RowLabel(title: readable(asTag), detail: "As it was said").pane(suggestions.isEmpty ? .all : .bottom) } }
            }
            if !tags.isEmpty || only != .all {
                NavigationLink(value: Route.feed(.search(query), tags.isEmpty ? only.word : tags.map(readable).joined(separator: ", "))) { RowLabel(image: "arrow.right", title: "Show posts", color: .ink, height: 48).foregroundStyle(Color.ink).pane(.all, Color.amber) }
                    .simultaneousGesture(TapGesture().onEnded { if !tags.isEmpty { remember(tags.joined(separator: " ")) } })
                    .accessibilityIdentifier("search.go")
                    .padding(.top, 4)
                if !tags.isEmpty, let query = Feed.search(query).savable { SaveSearch(query: query).padding(.top, 4) }
            }
            SectionName("Only")
            Choice(options: [(Only.pictures, "Pictures"), (.video, "Video"), (.sound, "Sound")], value: Binding { only } set: { only = only == $0 ? .all : $0 })
            if text.isEmpty, tags.isEmpty, !recent.isEmpty {
                SectionName("Recent")
                ForEach(spots("recent", recent)) { spot in
                    let at = spot.at
                    NavigationLink(value: Route.feed(.search(recent[at]), recent[at].split(separator: " ").map { readable(String($0)) }.joined(separator: ", "))) {
                        RowLabel(image: "clock.arrow.circlepath", title: recent[at].split(separator: " ").map { readable(String($0)) }.joined(separator: ", ")).pane(Outer.row(at, of: recent.count))
                    }
                }
            }
        }
        .buttonStyle(.safe)
        .screenTitle("Search")
        .onAppear { recent = (Own.string("recentSearches", Session.shared.id) ?? "").split(separator: "\n").map(String.init) }
        .task(id: text) {
            suggestions = []
            guard !text.isEmpty else { return }
            suggestions = Array(((try? await Session.shared.site.suggestions(for: asTag)) ?? []).prefix(8))
        }
    }

    private func suggestion(_ one: Suggestion) -> some View {
        HStack(spacing: 8) {
            Capsule().fill(Color.category(one.kind)).frame(width: 4, height: 22)
            Text(readable(one.name)).font(.body.weight(.semibold)).foregroundStyle(Color.words).lineLimit(2)
            Spacer(minLength: 2)
            if let count = one.post_count { Text(short(count)).font(.footnote.monospacedDigit()).foregroundStyle(Color.wordsSecond) }
        }
        .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    }

    private func add(_ tag: String) {
        withAnimation(.snappy(duration: 0.2)) {
            if !tags.contains(tag) { tags.append(tag) }
            text = ""
        }
        Haptics.play(.click)
    }

    /// Not shown at once: the list would move while it is left.
    private func remember(_ search: String) { Own.set("recentSearches", Session.shared.id, ([search] + recent.filter { $0 != search }).prefix(10).joined(separator: "\n")) }
}

/// Keeps a search in the account on the site; tapped again it goes, after a question.
struct SaveSearch: View {
    let query: String
    @ObservedObject private var session = Session.shared
    @State private var isBusy = false
    @State private var asks = false

    var body: some View {
        let saved = session.isSaved(query)
        Button { if saved { asks = true } else { toggle() } } label: {
            RowLabel(image: saved ? "bookmark.fill" : "bookmark", title: saved ? "Search saved" : "Save this search", detail: saved ? "In your account" : "To your account on the site").pane()
        }
        .buttonStyle(.safe)
        .disabled(isBusy || session.searches == nil)
        .accessibilityIdentifier(saved ? "search.saved" : "search.save")
        .task { await session.loadSearches() }
        .confirmationDialog("Remove it from the saved searches of your account?", isPresented: $asks, titleVisibility: .visible) { Button("Remove", role: .destructive) { toggle() } }
    }

    private func toggle() {
        guard !isBusy else { return }
        isBusy = true
        Task { await session.toggleSaved(query); isBusy = false }
    }
}

extension Only {
    var word: String { ["all": "Everything", "pictures": "Pictures", "video": "Video", "sound": "With sound"][rawValue] ?? "" }
}
