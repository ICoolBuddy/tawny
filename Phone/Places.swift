import SwiftUI
import TawnyKit

// MARK: Library

/// Everything saved on this iPhone.
struct LibraryView: View {
    @ObservedObject private var library = Library.shared
    @State private var kind = Only.all
    @State private var opened: Opened?
    @Namespace private var pictures

    var body: some View {
        let entries = library.shelf.newest.filter { kind.shows($0.post) }
        ScrollView {
            LazyVStack(spacing: 3) {
                if library.isEmpty { empty } else {
                    Choice(options: [(Only.all, "All"), (.pictures, "Pictures"), (.video, "Video")], value: $kind).padding(.bottom, 6)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 3), spacing: 3) {
                        ForEach(entries) { entry in
                            Button {
                                let list = FeedModel(feed: nil)
                                list.show(entries.filter { $0.file != nil }.map(\.post))
                                opened = Opened(post: entry.post, list: list)
                            } label: { tile(entry) }
                            .disabled(entry.file == nil)
                            .contextMenu { NavigationLink(value: Route.post(entry.post)) { Label("Open post", systemImage: "text.below.photo") }; Button("Remove", systemImage: "trash", role: .destructive) { library.remove(entry.post) } }
                            .accessibilityIdentifier("saved.\(entry.id)")
                        }
                    }
                    Text("\(library.shelf.items.count == 1 ? "1 post" : "\(library.shelf.items.count) posts"), \(megabytes(library.bytes))").font(.footnote).foregroundStyle(Color.wordsSecond).padding(.top, 14)
                }
            }
            .padding(.horizontal, 8).padding(.bottom, 30)
        }
        .background(Color.black).buttonStyle(.safe)
        .navigationTitle("Library")
        .viewer($opened, from: pictures)
    }

    private var empty: some View {
        VStack(spacing: 10) {
            Image(systemName: "arrow.down.to.line").font(.system(size: 40, weight: .semibold)).foregroundStyle(Color.amber)
            Text("Nothing saved yet").font(.title3.weight(.bold))
            Text("Tap Save below a post. It stays here, also without a connection.").foregroundStyle(Color.wordsSecond).multilineTextAlignment(.center)
        }
        .foregroundStyle(Color.words).padding(.top, 140).padding(.horizontal, 30)
    }

    private func tile(_ entry: Library.Entry) -> some View {
        let part = entry.file != nil ? 1 : library.progress[entry.id] ?? 0
        return Color.clear.aspectRatio(0.82, contentMode: .fit)
            .overlay { PostPicture(post: entry.post, url: library.poster(for: entry.post), pixels: 420).opacity(entry.file == nil ? 0.45 : 1) }
            .overlay(alignment: .bottom) { if entry.file == nil { GeometryReader { space in Color.amber.opacity(0.35).frame(height: space.size.height * part).frame(maxHeight: .infinity, alignment: .bottom) } } }
            .overlay(alignment: .bottomTrailing) { Badge(post: entry.post, isSaved: false) }
            .overlay { if let problem = entry.problem { Text(problem).font(.caption.weight(.semibold)).multilineTextAlignment(.center).foregroundStyle(Color.warn).padding(6) } }
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .matchedTransitionSource(id: entry.id, in: pictures)
    }
}

// MARK: Search

struct SearchView: View {
    @State private var text = ""
    @State private var tags: [String] = []
    @State private var without: [String] = []
    @State private var only = Only.all
    @State private var suggestions: [Suggestion] = []
    @State private var recent: [String] = []
    @EnvironmentObject private var navigator: Navigator

    private var asTag: String { text.lowercased().split(separator: " ").joined(separator: "_") }
    private var query: String { (tags + without.map { "-\($0)" } + [["pictures": "-type:webm -type:mp4", "video": "type:webm", "sound": "type:webm sound"][only.rawValue] ?? ""]).filter { !$0.isEmpty }.joined(separator: " ") }

    var body: some View {
        PanePage {
            if !tags.isEmpty || !without.isEmpty {
                Flow(gap: 6) { ForEach(tags, id: \.self) { chip($0, true) }; ForEach(without, id: \.self) { chip($0, false) } }.padding(.vertical, 8)
            }
            if text.isEmpty {
                if !query.isEmpty { Button { go() } label: { RowLabel(image: "arrow.right", title: "Show posts", color: .ink, words: .ink).pane(.all, Color.amber) }.accessibilityIdentifier("search.go") }
                SectionName("Only")
                Choice(options: [(Only.pictures, "Pictures"), (.video, "Video"), (.sound, "Sound")], value: Binding { only } set: { only = only == $0 ? .all : $0 })
                if tags.isEmpty, !recent.isEmpty {
                    SectionName("Recent")
                    ForEach(spots("recent", recent)) { spot in
                        let title = recent[spot.at].split(separator: " ").map { readable(String($0)) }.joined(separator: ", ")
                        NavigationLink(value: Route.feed(.search(recent[spot.at]), title)) { RowLabel(image: "clock.arrow.circlepath", title: title).pane(Outer.row(spot.at, of: recent.count)) }
                    }
                }
                SectionName("Look around")
                HStack(spacing: 3) { place("Today", "sun.max", .popular(.day), .topLeft); place("This week", "calendar.day.timeline.left", .popular(.week), []); place("This month", "calendar", .popular(.month), .topRight) }
                HStack(spacing: 3) { place("Newest", "clock", .newest, .bottomLeft); place("Hot", "flame", .hot, .bottomRight) }
            } else {
                ForEach(spots("suggestion", suggestions.map(\.name))) { spot in suggestion(suggestions[spot.at]).pane(Outer.row(spot.at, of: suggestions.count + 1)) }
                Button { add(asTag) } label: { RowLabel(image: "plus", title: readable(asTag), detail: "As typed").pane(suggestions.isEmpty ? .all : .bottom) }
            }
        }
        .buttonStyle(.safe)
        .navigationTitle("Search")
        .searchable(text: $text, prompt: "Tag")
        .textInputAutocapitalization(.never).autocorrectionDisabled()
        .onSubmit(of: .search) { if text.isEmpty { if !query.isEmpty { go() } } else { add(asTag); go() } }
        .onAppear { recent = (Own.string("recentSearches", Session.shared.id) ?? "").split(separator: "\n").map(String.init) }
        .task(id: text) {
            guard !text.isEmpty else { suggestions = []; return }
            try? await Task.sleep(for: .seconds(0.25))
            guard !Task.isCancelled, let all = try? await Session.shared.site.suggestions(for: asTag), !Task.isCancelled else { return }
            suggestions = Array(all.prefix(10))
        }
    }

    private func place(_ title: String, _ image: String, _ feed: Feed, _ outer: Outer) -> some View {
        NavigationLink(value: Route.feed(feed, title)) { PaneLabel(image: image, text: title, color: .amber, second: .words, height: 72).pane(outer) }
    }

    private func chip(_ tag: String, _ with: Bool) -> some View {
        Button { withAnimation(.snappy) { tags.removeAll { $0 == tag }; without.removeAll { $0 == tag } } } label: {
            HStack(spacing: 7) { if !with { Image(systemName: "minus").font(.caption.weight(.heavy)) }; Text(readable(tag)).lineLimit(1); Image(systemName: "xmark").font(.caption2.weight(.heavy)) }
                .font(.subheadline.weight(.semibold)).foregroundStyle(with ? Color.ink : .downInk).padding(.horizontal, 13).frame(minHeight: 40).background(with ? Color.amber : .down, in: RoundedRectangle(cornerRadius: 11))
        }
        .accessibilityLabel("Remove \(readable(tag))")
    }

    private func suggestion(_ one: Suggestion) -> some View {
        HStack(spacing: 0) {
            Button { add(one.name) } label: {
                HStack(spacing: 12) {
                    Capsule().fill(Color.category(one.kind)).frame(width: 5, height: 28)
                    Text(readable(one.name)).font(.body.weight(.semibold)).foregroundStyle(Color.words)
                    Spacer(minLength: 4)
                    if let count = one.post_count { Text(short(count)).font(.subheadline.monospacedDigit()).foregroundStyle(Color.wordsSecond) }
                }
                .padding(.leading, 14).frame(maxWidth: .infinity, minHeight: 54).contentShape(Rectangle())
            }
            Button { without.append(one.name); text = "" } label: { Image(systemName: "minus.circle").font(.system(size: 20, weight: .semibold)).foregroundStyle(Color.down).frame(width: 56, height: 54).contentShape(Rectangle()) }.accessibilityLabel("Without \(readable(one.name))")
        }
    }

    private func add(_ tag: String) { if !tag.isEmpty, !tags.contains(tag) { withAnimation(.snappy) { tags.append(tag) } }; text = ""; Haptics.play(.click) }

    private func go() {
        let words = (tags + without.map { "-\($0)" }).joined(separator: " ")
        if !words.isEmpty { Own.set("recentSearches", Session.shared.id, ([words] + recent.filter { $0 != words }).prefix(10).joined(separator: "\n")) }
        navigator.path.append(.feed(.search(query), tags.isEmpty ? only.word : tags.map(readable).joined(separator: ", ")))
    }
}

// MARK: You

struct YouView: View {
    @ObservedObject private var session = Session.shared
    @ObservedObject private var lists = Lists.shared
    @ObservedObject private var library = Library.shared
    @AppStorage(Prefs.haptics) private var haptics = true
    @State private var cached: Int64 = 0

    var body: some View {
        PanePage {
            HStack(spacing: 3) {
                NavigationLink(value: Route.accounts) {
                    HStack(spacing: 14) {
                        Portrait(name: session.name, size: 54)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(session.name).font(.title3.weight(.bold)).lineLimit(1).minimumScaleFactor(0.7)
                            Text([session.account?.favorite_count.map { "\(short($0)) favourites" }, session.follows.map { "\($0.count) followed" }].compactMap { $0 }.joined(separator: ", ")).font(.subheadline).foregroundStyle(Color.wordsSecond)
                        }
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(Color.words).padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 84).pane(.left)
                }
                .accessibilityIdentifier("account")
                if let other = session.names.first(where: { $0 != session.name }) {
                    Button { session.turnOn(other) } label: { Portrait(name: other, size: 40).frame(width: 76).frame(maxHeight: .infinity).pane(.right) }.accessibilityLabel("Switch to \(other)")
                } else { NavigationLink(value: Route.accounts) { Image(systemName: "plus").font(.title3.weight(.semibold)).foregroundStyle(Color.amber).frame(width: 76).frame(maxHeight: .infinity).pane(.right) }.accessibilityLabel("Add an account") }
            }
            .fixedSize(horizontal: false, vertical: true)
            SectionName("Yours")
            row("Favourites", "heart", .feed(.favourites, "Favourites"), .top)
            row("Upvoted", "arrowshape.up", .feed(.upvoted, "Upvoted"), [])
            row("Followed tags", "bell", .following, [])
            row("Saved searches", "bookmark", .saved, .bottom)
            SectionName("Tawny")
            row("Look", "paintpalette", .look, .top, detail: "Theme, text size, posts")
            row("Lists in Home", "rectangle.stack", .timelines, [], detail: lists.timelines.entries.map(\.title).joined(separator: ", "))
            row("Storage", "internaldrive", .storage, [], value: megabytes(library.bytes + cached))
            row("Hidden tags", "eye.slash", .hidden, .bottom, value: session.hiddenTags.isEmpty ? "None" : "\(session.hiddenTags.count)")
            Switch("Touch feedback", $haptics, .all).padding(.top, 12)
            Text(Link.shared.watchHasApp ? "The Watch takes its accounts from here." : "Tawny is not on the Watch yet.").font(.footnote).foregroundStyle(Color.wordsSecond).padding(.top, 14)
        }
        .buttonStyle(.safe)
        .navigationTitle("You")
        .onAppear { cached = Store.shared.bytes }
        .task { await session.loadFollows() }
    }

    private func row(_ title: String, _ image: String, _ route: Route, _ outer: Outer, detail: String? = nil, value: String? = nil) -> some View {
        NavigationLink(value: route) { RowLabel(image: image, title: title, detail: detail, value: value, leads: true).pane(outer) }.accessibilityIdentifier("you.\(title)")
    }
}

struct StorageView: View {
    @AppStorage(Prefs.cacheSize) private var limit = 500_000_000
    @ObservedObject private var library = Library.shared
    @State private var cached: Int64 = 0

    var body: some View {
        PanePage {
            SpaceBar(downloads: library.bytes, seen: cached).padding(.horizontal, 10).padding(.vertical, 14)
            RowLabel(image: "arrow.down.to.line", title: "Saved", value: megabytes(library.bytes)).pane(.top)
            RowLabel(image: "eye", title: "Seen posts", value: megabytes(cached), color: Look.shared.colours.mark[2]).pane([])
            RowLabel(image: "iphone", title: "Free", value: megabytes(Library.free), color: .wordsThird).pane(.bottom)
            SectionName("Keep seen posts, at most")
            Choice(options: Store.sizes.map { (Int($0), $0 >= 1_000_000_000 ? "\($0 / 1_000_000_000) GB" : "\($0 / 1_000_000) MB") }, value: $limit)
            Text("What you have not looked at for the longest time goes first. Saved posts are never touched.").font(.footnote).foregroundStyle(Color.wordsSecond).padding(14)
            Button { Pictures.shared.clear(); cached = 0; Haptics.play(.success) } label: { RowLabel(image: "trash", title: "Clear seen posts", color: .down).pane() }.disabled(cached == 0)
        }
        .buttonStyle(.safe).screenTitle("Storage")
        .onAppear { cached = Store.shared.bytes }
        .onChange(of: limit) { Store.shared.makeRoom(); cached = Store.shared.bytes }
    }
}

struct FollowingView: View {
    @ObservedObject private var session = Session.shared
    var body: some View {
        let tags = (session.follows ?? [:]).keys.sorted()
        PanePage {
            if session.follows == nil { WaitingRows(count: 8) } else if tags.isEmpty { Text("Open a post and tap the bell beside the artist.").foregroundStyle(Color.wordsSecond).padding(30) }
            ForEach(spots("tag", tags)) { spot in NavigationLink(value: Route.feed(.search(tags[spot.at]), readable(tags[spot.at]))) { RowLabel(title: readable(tags[spot.at]), leads: true).pane(Outer.row(spot.at, of: tags.count)) } }
        }
        .buttonStyle(.safe).screenTitle("Followed tags").task { await session.loadFollows() }
    }
}

struct SavedView: View {
    @State private var all: [(id: Int, name: String, new: Int)]?
    @State private var problem: String?
    var body: some View {
        PanePage {
            if let problem { Text(problem).padding(20) } else if let all {
                if all.isEmpty { Text("Searches you save appear here.").foregroundStyle(Color.wordsSecond).padding(30) }
                ForEach(spots("saved", all.map(\.id))) { spot in
                    let one = all[spot.at]
                    NavigationLink(value: Route.feed(.saved(one.id), one.name)) { RowLabel(image: "bookmark", title: one.name, value: one.new > 0 ? "\(one.new)" : nil, isNew: true, leads: true).pane(Outer.row(spot.at, of: all.count)) }
                }
            } else { WaitingRows(count: 5) }
        }
        .buttonStyle(.safe).screenTitle("Saved searches")
        .task {
            do { all = try await Session.shared.site.savedSearches().map { ($0.id, readable([$0.name, $0.query].compactMap { $0 }.first { !$0.isEmpty } ?? "Search"), $0.new_count ?? 0) } } catch { if !Task.isCancelled { problem = explain(error) } }
        }
    }
}

// MARK: Accounts

struct AccountsView: View {
    @ObservedObject private var session = Session.shared
    @State private var leaving: String?

    var body: some View {
        PanePage {
            ForEach(spots("account", session.names)) { spot in
                let name = session.names[spot.at]
                HStack(spacing: 0) {
                    Button { session.turnOn(name) } label: {
                        HStack(spacing: 14) { Portrait(name: name, size: 42); Text(name).font(.body.weight(.semibold)).foregroundStyle(Color.words); Spacer(); if name == session.name { Image(systemName: "checkmark").font(.body.weight(.bold)).foregroundStyle(Color.amber) } }
                            .padding(.leading, 14).frame(minHeight: 66).contentShape(Rectangle())
                    }
                    Button { leaving = name } label: { Image(systemName: "rectangle.portrait.and.arrow.right").font(.system(size: 18, weight: .semibold)).foregroundStyle(Color.down).frame(width: 60, height: 66).contentShape(Rectangle()) }.accessibilityLabel("Sign out \(name)")
                }
                .pane(Outer.row(spot.at, of: session.names.count))
            }
            NavigationLink { SignInView(isFirst: false) } label: { RowLabel(image: "plus", title: "Add an account").pane() }.padding(.top, 10)
        }
        .buttonStyle(.safe).screenTitle("Accounts")
        .confirmationDialog("Sign out \(leaving ?? "") on the iPhone and the Watch? Saved posts stay.", isPresented: Binding { leaving != nil } set: { if !$0 { leaving = nil } }, titleVisibility: .visible) {
            Button("Sign Out", role: .destructive) { if let leaving { session.remove(leaving) } }
        }
    }
}

/// What is being typed. It outlives the page: the API key is copied from Safari. Only in memory.
@MainActor
private final class Draft: ObservableObject {
    static let shared = Draft()
    @Published var name = ""
    @Published var key = ""
}

struct SignInView: View {
    let isFirst: Bool
    @ObservedObject private var draft = Draft.shared
    @State private var message: String?
    @State private var checking = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        PanePage {
            if isFirst {
                Mark(size: 76).padding(.top, 50)
                Text("Tawny").font(.largeTitle.weight(.bold)).foregroundStyle(Color.words).padding(.top, 14).padding(.bottom, 26)
            }
            field { TextField("User name", text: $draft.name).textContentType(.username) }.pane(.top)
            field { SecureField("API key", text: $draft.key) }.pane(.bottom)
            if let message { Text(message).font(.subheadline).foregroundStyle(Color.warn).padding(12) }
            Button { signIn() } label: { RowLabel(title: checking ? "Checking" : "Sign In", words: .ink).pane(.all, Color.amber) }.disabled(checking || draft.name.isEmpty || draft.key.isEmpty).opacity(draft.name.isEmpty || draft.key.isEmpty ? 0.5 : 1).padding(.top, 10)
            SwiftUI.Link(destination: URL(string: "https://e621.net/api_keys")!) { RowLabel(image: "key", title: "Open the API keys page").pane() }.padding(.top, 10)
            Text("The API key is not your password. On the site: My profile, Manage API Keys. It is kept in this iPhone's Keychain and on your Watch.").font(.footnote).foregroundStyle(Color.wordsSecond).padding(14)
        }
        .textInputAutocapitalization(.never).autocorrectionDisabled().buttonStyle(.safe)
        .screenTitle(isFirst ? "" : "Add an account")
    }

    private func field(@ViewBuilder _ content: () -> some View) -> some View { content().font(.body).foregroundStyle(Color.words).padding(.horizontal, 16).frame(minHeight: 58) }

    private func signIn() {
        let login = Login(name: draft.name, key: draft.key)
        checking = true
        message = nil
        Task {
            defer { checking = false }
            do {
                let account = try await Site(login: login).account()
                // With a wrong key the site may answer as for a visitor.
                guard account.id != nil else { throw SiteError.login }
                // As the site writes it.
                guard Session.shared.add(Login(name: account.name ?? login.name, key: login.key)) else { message = "The Keychain refused to save the login."; return }
                draft.name = ""; draft.key = ""
                if !isFirst { dismiss() }
            } catch SiteError.login { message = "The site does not accept this name and key." } catch SiteError.refused(let reason) { message = reason ?? "The site refused." } catch { message = "The site could not be reached. Try again." }
        }
    }
}
