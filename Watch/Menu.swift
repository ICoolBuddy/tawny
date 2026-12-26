import SwiftUI
import TawnyKit

struct MenuView: View {
    @ObservedObject private var library = Library.shared

    var body: some View {
        List {
            item("Search", "magnifyingglass", .search)
            item("Downloads", "arrow.down.circle", .library, library.entries.isEmpty ? nil : "\(library.alone.count + library.comics.count)")
            item("Favourites", "heart", .feed(.favourites, "Favourites"))
            item("Comics", "book", .comics)
            item("Newest", "clock", .feed(.newest, "Newest"))
            item("Popular", "flame", .popular)
            item("Saved searches", "bookmark", .saved)
            item("Followed tags", "bell", .following)
            item("Upvoted", "hand.thumbsup", .feed(.upvoted, "Upvoted"))
            item("Settings", "gearshape", .settings)
        }
        .accessibilityIdentifier("menu")
    }

    private func item(_ title: String, _ image: String, _ route: Route, _ count: String? = nil) -> some View {
        NavigationLink(value: route) {
            HStack {
                Label(title, systemImage: image)
                if let count { Spacer(); Text(count).foregroundStyle(.secondary) }
            }
        }
    }
}

struct PopularView: View {
    var body: some View {
        List(Feed.Scale.allCases, id: \.self) { scale in
            let title = ["day": "Today", "week": "This week", "month": "This month"][scale.rawValue] ?? ""
            NavigationLink(title, value: Route.feed(.popular(scale), title))
        }
        .navigationTitle("Popular")
    }
}

/// Loads something once and shows it as a list.
private struct Loaded<Item: Identifiable, Row: View>: View {
    let title: String
    let empty: String
    let load: () async throws -> [Item]
    @ViewBuilder let row: (Item) -> Row
    @State private var items: [Item]?
    @State private var problem: String?

    var body: some View {
        List {
            if let problem { Text(problem).font(.footnote) } else if let items {
                if items.isEmpty { Text(empty).font(.footnote).foregroundStyle(.secondary) }
                ForEach(items) { row($0) }
            } else { ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear) }
        }
        .navigationTitle(title)
        .task { do { items = try await load(); problem = nil } catch { if !Task.isCancelled { problem = explain(error) } } }
    }
}

struct SavedView: View {
    var body: some View {
        Loaded(title: "Saved", empty: "Searches you save on the site appear here.", load: { try await Session.shared.site.savedSearches() }) { search in
            let name = [search.name, search.query].compactMap { $0 }.first { !$0.isEmpty } ?? "Search"
            NavigationLink(value: Route.feed(.saved(search.id), readable(name))) {
                HStack {
                    Text(readable(name)).lineLimit(2)
                    if let new = search.new_count, new > 0 { Spacer(); Text("\(new) new").foregroundStyle(.tint) }
                }
            }
        }
    }
}

struct FollowingView: View {
    var body: some View {
        Loaded(title: "Followed", empty: "Open a tag and tap the bell to follow it.", load: { try await Session.shared.site.subscriptions() }) { entry in
            let tag = entry.tag_name ?? ""
            NavigationLink(readable(tag), value: Route.feed(.search(tag), readable(tag)))
        }
    }
}

struct SearchView: View {
    @AppStorage("recentSearches") private var stored = ""
    @State private var text = ""
    @State private var suggestions: [Suggestion] = []

    private var recent: [String] { stored.split(separator: "\n").map(String.init) }
    /// Spoken words are most likely one tag.
    private var asTag: String { text.lowercased().split(separator: " ").joined(separator: "_") }

    var body: some View {
        List {
            TextFieldLink(prompt: Text("Tags")) { Label(text.isEmpty ? "Search" : text, systemImage: "magnifyingglass") } onSubmit: { text = $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            if text.isEmpty {
                if !recent.isEmpty { Section("Recent") { ForEach(recent, id: \.self) { link($0) } } }
            } else {
                Section {
                    ForEach(suggestions) { link($0.name, $0.post_count) }
                    if !suggestions.contains(where: { $0.name == asTag }) { link(asTag) }
                    if text.contains(" ") { link(text.lowercased()) }
                }
            }
        }
        .navigationTitle("Search")
        .task(id: text) {
            suggestions = []
            suggestions = (try? await Session.shared.site.suggestions(for: asTag)) ?? []
        }
    }

    private func link(_ search: String, _ count: Int? = nil) -> some View {
        NavigationLink(value: Route.feed(.search(search), readable(search))) {
            HStack {
                Text(search.contains(" ") ? search : readable(search)).lineLimit(2)
                if let count { Spacer(); Text(count.formatted(.number.notation(.compactName))).foregroundStyle(.secondary) }
            }
        }
        .simultaneousGesture(TapGesture().onEnded { remember(search) })
    }

    private func remember(_ search: String) { stored = ([search] + recent.filter { $0 != search }).prefix(10).joined(separator: "\n") }
}

struct LibraryView: View {
    @ObservedObject private var library = Library.shared
    @State private var opened: Opened?

    var body: some View {
        List {
            if library.entries.isEmpty { Text("Tap the arrow on a post to save it on the Watch.").font(.footnote).foregroundStyle(.secondary) }
            if library.isWaitingForNetwork { Label("Waiting for a connection", systemImage: "wifi.slash").font(.footnote) }
            if let first = library.list.posts.first(where: \.hasSound) {
                Button("Listen", systemImage: "headphones") { opened = Opened(post: first, list: library.list, listens: true) }.accessibilityIdentifier("library.listen")
            }
            ForEach(library.comics) { comic in
                NavigationLink(value: Route.comic(comic.id)) { row(comic) }
                    .swipeActions {
                        Button("Remove", systemImage: "trash", role: .destructive) { library.remove(comic) }
                        if comic.entries.contains(where: { $0.problem != nil }) { Button("Try Again", systemImage: "arrow.clockwise") { library.tryAgain(comic) } }
                    }
                    .accessibilityIdentifier("comic.\(comic.id)")
            }
            ForEach(library.alone) { entry in
                Button { opened = Opened(post: entry.post, list: library.list) } label: { row(entry) }
                    .swipeActions { Button("Remove", systemImage: "trash", role: .destructive) { library.remove(entry.post) } }
                    .accessibilityIdentifier("saved.\(entry.id)")
            }
            if !library.entries.isEmpty {
                Text("\(megabytes(library.bytes)) saved, \(megabytes(Library.free)) free").font(.footnote).foregroundStyle(.secondary).listRowBackground(Color.clear)
            }
        }
        .navigationTitle("Downloads")
        .viewer($opened)
    }

    private func picture(_ post: Post) -> some View {
        Color(white: 0.2).frame(width: 46, height: 46)
            .overlay { RemotePicture(url: library.poster(for: post) ?? post.preview?.url, pixels: 120) }
            .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func row(_ comic: Library.Comic) -> some View {
        let ready = comic.entries.filter { $0.stage != .media }.count, failed = comic.entries.contains { $0.problem != nil }
        return HStack(spacing: 8) {
            if let first = comic.posts.first { picture(first) }
            VStack(alignment: .leading, spacing: 2) {
                Text(comic.title).lineLimit(2)
                Text(ready < comic.entries.count ? "\(ready) of \(comic.entries.count) pages" : "\(ready) pages · \(megabytes(comic.bytes))")
                    .font(.caption2).foregroundStyle(failed ? .orange : Color.secondary)
                if ready < comic.entries.count, !failed { ProgressView(value: Double(ready), total: Double(comic.entries.count)).labelsHidden() }
            }
        }
    }

    private func row(_ entry: Library.Entry) -> some View {
        HStack(spacing: 8) {
            picture(entry.post)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.post.artists.first.map(readable) ?? "Unknown artist").lineLimit(1)
                Text(status(entry)).font(.caption2).foregroundStyle(entry.problem == nil ? Color.secondary : .orange).lineLimit(2)
                if let part = library.progress[entry.id] { ProgressView(value: part).labelsHidden() }
            }
        }
    }

    private func status(_ entry: Library.Entry) -> String {
        if let problem = entry.problem { return problem }
        switch entry.stage {
        case .media: return "Loading"
        case .sound: return "Ready, getting the original sound"
        case .done: return [entry.post.duration.map(clock), megabytes(entry.bytes)].compactMap { $0 }.joined(separator: " · ")
        }
    }
}

struct SettingsView: View {
    @AppStorage(Prefs.streamSide) private var streamSide = 720
    @AppStorage(Prefs.atEnd) private var atEnd = "repeat"
    @AppStorage(Prefs.playsOn) private var playsOn = true
    @AppStorage(Prefs.originalSound) private var originalSound = true
    @ObservedObject private var session = Session.shared
    @State private var asksToSignOut = false
    @State private var logSent = false

    var body: some View {
        List {
            Section("Videos") {
                Picker("Streaming quality", selection: $streamSide) {
                    Text("480p").tag(480)
                    Text("720p").tag(720)
                    Text("Best").tag(100_000)
                }
                Picker("At the end", selection: $atEnd) {
                    Text("Repeat").tag("repeat")
                    Text("Next video").tag("next")
                }
                Toggle("Play on with the wrist down", isOn: $playsOn)
            }
            Section {
                Toggle("Original sound", isOn: $originalSound)
            } header: { Text("Downloads") } footer: { Text("Always the best picture. The original sound needs a second, larger download.") }
            Section {
                Button("Clear loaded pictures") { Pictures.shared.clear() }
                Button(logSent ? "Sent" : "Send playback log to iPhone") { Link.shared.send(log: Log.text); logSent = true }.disabled(logSent)
            } footer: { Text("The log has times and button presses, nothing about the posts.") }
            Section {
                Button("Sign Out", role: .destructive) { asksToSignOut = true }
            } footer: { Text("Signed in as \(session.name)") }
        }
        .navigationTitle("Settings")
        .confirmationDialog("Sign out on this Watch? Downloads stay.", isPresented: $asksToSignOut, titleVisibility: .visible) {
            Button("Sign Out", role: .destructive) { session.staysOut = true; session.signOut() }
        }
    }
}
