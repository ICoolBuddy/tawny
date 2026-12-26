import SwiftUI
import TawnyKit

/// A playlist that plays. The player asks it what comes next; the place is kept in the library.
@MainActor
final class PlayContext: ObservableObject {
    @Published var queue: PlayQueue { didSet { keepOrder(oldValue) } }
    let name: String
    /// Nil: one that fills itself, or everything; it has no place to be kept.
    let id: Int?
    private var second: Double?

    private init(_ queue: PlayQueue, _ name: String, _ id: Int?, at second: Double?) {
        self.queue = queue
        self.name = name
        self.id = id
        self.second = second
    }

    private static func playable(_ posts: [Int]) -> [Int] { Library.shared.entries(posts).filter { $0.post.kind == .video && $0.file != nil }.map(\.id) }

    /// Goes on where it was left, or begins with `first`.
    static func of(_ list: Shelf.Playlist, first: Int? = nil, shuffles: Bool? = nil) -> PlayContext? {
        let goesOn = first == nil && shuffles == nil
        guard let queue = PlayQueue(playable(list.posts), first: first ?? (goesOn ? list.post : nil), again: list.again, shuffles: shuffles ?? list.shuffles) else { return nil }
        let context = PlayContext(queue, list.name, list.id, at: goesOn && list.post == queue.current ? list.second : nil)
        Library.shared.used(playlist: list.id)
        context.keep(at: context.second ?? 0)
        return context
    }

    static func of(_ posts: [Int], _ name: String, first: Int? = nil, shuffles: Bool = false) -> PlayContext? {
        PlayQueue(playable(posts), first: first, shuffles: shuffles).map { PlayContext($0, name, nil, at: nil) }
    }

    /// Where the first video begins; only that one.
    func takeSecond() -> Double? { defer { second = nil }; return second }

    /// Played to the end without repeating: next time it begins at the top.
    private(set) var isOver = false
    func finish() {
        isOver = true
        if let id { Library.shared.change(playlist: id) { $0.post = nil; $0.second = 0 } }
    }

    func keep(at second: Double) {
        // Leaving the player tells its place once more; after the end there is none.
        if isOver { if second == 0 { isOver = false } else { return } }
        guard let id else { return }
        let now = queue.current
        Library.shared.change(playlist: id) { $0.post = now; $0.second = second }
        GoOn.set(GoOn(kind: .playlist, id: id))
    }

    private func keepOrder(_ old: PlayQueue) {
        guard let id, old.again != queue.again || old.shuffles != queue.shuffles else { return }
        let again = queue.again, shuffles = queue.shuffles
        Library.shared.change(playlist: id) { $0.again = again; $0.shuffles = shuffles }
    }

    var posts: [Post] { Library.shared.posts(queue.order) }
    var place: String { "\(queue.at + 1) of \(queue.order.count)" }
}

extension Opened {
    @MainActor init?(_ play: PlayContext?, listens: Bool = false) {
        guard let play, let post = Library.shared.shelf.items[play.queue.current]?.post else { return nil }
        self.init(post: post, list: Library.shared.list, listens: listens, play: play)
    }
}

extension Shelf.Playlist {
    /// "3 of 12, 38 min left" or "8 videos, 21 min"
    @MainActor var summary: String {
        let videos = Library.shared.posts(posts), all = videos.reduce(0) { $0 + ($1.duration ?? 0) }
        guard !videos.isEmpty else { return "Empty" }
        if let post, let at = posts.firstIndex(of: post), !shuffles, at > 0 || second > 5 {
            let left = videos.dropFirst(at).reduce(0) { $0 + ($1.duration ?? 0) } - second
            return "\(at + 1) of \(videos.count), \(span(max(0, left))) left"
        }
        return "\(videos.count) \(videos.count == 1 ? "video" : "videos"), \(span(all))"
    }
}

/// The first three videos in the shape of the mark.
struct Cover: View {
    let posts: [Post]
    var size: CGFloat = 52

    var body: some View {
        let gap: CGFloat = 2, left = size * 0.56, corner = size * 0.28
        HStack(spacing: gap) {
            piece(0).frame(width: left, height: size).clipShape(UnevenRoundedRectangle(topLeadingRadius: corner, bottomLeadingRadius: corner, bottomTrailingRadius: 3, topTrailingRadius: 3))
            VStack(spacing: gap) {
                piece(1).frame(width: size - left - gap, height: (size - gap) * 0.45).clipShape(UnevenRoundedRectangle(topLeadingRadius: 3, bottomLeadingRadius: 3, bottomTrailingRadius: 3, topTrailingRadius: corner))
                piece(2).frame(width: size - left - gap, height: (size - gap) * 0.55).clipShape(UnevenRoundedRectangle(topLeadingRadius: 3, bottomLeadingRadius: 3, bottomTrailingRadius: corner, topTrailingRadius: 3))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    @ViewBuilder private func piece(_ at: Int) -> some View {
        if posts.indices.contains(at) { Color.clear.overlay { SavedPicture(post: posts[at], pixels: 130) } } else { Color.paneHigh }
    }
}

/// The picture of something saved: from the Watch, without a connection.
struct SavedPicture: View {
    let post: Post
    var pixels = 240
    var body: some View { PostPicture(post: post, url: Library.shared.poster(for: post), pixels: pixels) }
}

// MARK: All playlists

struct PlaylistsView: View {
    @ObservedObject private var library = Library.shared
    @State private var opened: Opened?
    @State private var makes = false

    var body: some View {
        let lists = library.shelf.playlists, smart = SmartList.all(of: library.shelf), videos = library.shelf.newest.filter { $0.post.kind == .video && $0.file != nil }.map(\.id)
        PanePage {
            HStack(spacing: 2) {
                Button { makes = true } label: { wide("New", "plus", .ink).pane(.left, Color.amber) }.accessibilityIdentifier("playlists.new")
                Button { opened = Opened(PlayContext.of(videos, "Everything saved", shuffles: true)) } label: { wide("Shuffle", "shuffle", .words).pane(.right) }.disabled(videos.isEmpty)
            }
            .buttonStyle(.safe)
            .padding(.bottom, 4)
            if lists.isEmpty {
                Text(videos.isEmpty ? "Save a video first: open its post and tap the arrow." : "Make one from your saved videos. A name comes by itself.").font(.footnote).foregroundStyle(Color.wordsSecond).multilineTextAlignment(.center).padding(10)
            }
            ForEach(spots("list", lists.map(\.id))) { spot in
                let at = spot.at
                NavigationLink(value: Route.playlist(lists[at].id)) { row(lists[at], Outer.row(at, of: lists.count)) }.accessibilityIdentifier("playlist.\(lists[at].id)")
            }
            if !smart.isEmpty {
                SectionName("Fill themselves")
                ForEach(spots("smart", smart.map(\.name))) { spot in
                    let at = spot.at
                    NavigationLink(value: Route.smart(smart[at].name, smart[at].posts)) {
                        let posts = library.posts(smart[at].posts)
                        HStack(spacing: 9) {
                            Cover(posts: posts)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(smart[at].name).font(.headline).lineLimit(1).minimumScaleFactor(0.8)
                                Text("\(videoCount(posts.count)), \(span(posts.reduce(0) { $0 + ($1.duration ?? 0) }))").font(.footnote).foregroundStyle(Color.wordsSecond).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(Color.words).padding(5).frame(maxWidth: .infinity, alignment: .leading)
                        .pane(Outer.row(at, of: smart.count))
                    }
                    .accessibilityIdentifier("smart.\(at)")
                }
            }
        }
        .buttonStyle(.safe)
        .screenTitle("Playlists")
        .viewer($opened)
        .sheet(isPresented: $makes) { PickVideos().privacyCover() }
    }

    private func wide(_ text: String, _ image: String, _ color: Color) -> some View {
        HStack(spacing: 6) { Image(systemName: image); Text(text).lineLimit(1).minimumScaleFactor(0.7) }.font(.body.weight(.semibold)).foregroundStyle(color).padding(.horizontal, 6).frame(maxWidth: .infinity, minHeight: 44)
    }

    private func row(_ list: Shelf.Playlist, _ outer: Outer) -> some View {
        let posts = library.posts(list.posts)
        return HStack(spacing: 9) {
            Cover(posts: posts)
            VStack(alignment: .leading, spacing: 2) {
                Text(list.name).font(.headline).lineLimit(1).minimumScaleFactor(0.8)
                Text(list.summary).font(.footnote).foregroundStyle(Color.wordsSecond).lineLimit(1).minimumScaleFactor(0.8)
                if let post = list.post, let at = list.posts.firstIndex(of: post), !list.shuffles { Parts(lengths: posts.map { max(1, $0.duration ?? 1) }, at: at, part: min(1, list.second / max(1, posts.indices.contains(at) ? posts[at].duration ?? 1 : 1))) }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(Color.words).padding(5).padding(.trailing, 6).frame(maxWidth: .infinity, alignment: .leading)
        .pane(outer)
    }
}

// MARK: One playlist

struct PlaylistView: View {
    let id: Int
    @ObservedObject private var library = Library.shared
    @Environment(\.dismiss) private var dismiss
    @State private var opened: Opened?
    /// The one that was picked up to be put somewhere else.
    @State private var lifted: Int?
    @State private var orders = false
    @State private var picks = false
    @State private var names = false
    @State private var asks = false

    var body: some View {
        if let list = library.shelf.playlist(id) { page(list) } else { Color.clear }
    }

    private func page(_ list: Shelf.Playlist) -> some View {
        let entries = library.entries(list.posts)
        return PanePage {
            PlaylistHead(name: list.name, posts: entries.map(\.post))
            HStack(spacing: 2) {
                let goesOn = list.post != nil && !list.shuffles && (list.second > 5 || list.post != list.posts.first)
                Button { opened = Opened(PlayContext.of(list)) } label: { PlayLabel(title: goesOn ? "Go on" : "Play", detail: goesOn ? place(list) : nil).pane(.bottomLeft, Color.amber) }.accessibilityIdentifier("playlist.play")
                Button { opened = Opened(PlayContext.of(list, shuffles: true)) } label: { PaneLabel(image: "shuffle", text: "Shuffle").pane(.bottomRight) }.frame(width: 64).accessibilityIdentifier("playlist.shuffle")
            }
            .disabled(entries.allSatisfy { $0.file == nil })
            ListenRow(entries: entries) { opened = Opened(PlayContext.of(list), listens: true) }
            if orders { Text(lifted == nil ? "Tap a video to pick it up" : "Tap where it goes").font(.footnote.weight(.semibold)).foregroundStyle(Color.amber).frame(height: 26) }
            ForEach(spots("video", entries.map(\.id))) { spot in
                let at = spot.at
                let entry = entries[at]
                Button { tap(entry.id, list) } label: { VideoRow(entry: entry, isOn: list.post == entry.id, outer: Outer.row(at, of: entries.count), shows: orders ? "line.3.horizontal" : nil) }
                    .overlay { if lifted == entry.id { Outer.row(at, of: entries.count).shape().stroke(Color.amber, lineWidth: 2) } }
                    .scaleEffect(lifted == entry.id ? 1.03 : 1)
                    .zIndex(lifted == entry.id ? 1 : 0)
                    .accessibilityIdentifier("video.\(entry.id)")
                    .accessibilityAction(named: "Move up") { move(entry.id, at - 1) }
                    .accessibilityAction(named: "Move down") { move(entry.id, at + 1) }
                    .accessibilityAction(named: "Remove") { remove(entry.id) }
            }
            if orders, let lifted {
                HStack(spacing: 2) {
                    Button { move(lifted, entries.count - 1); self.lifted = nil } label: { PaneLabel(image: "arrow.down.to.line", text: "To the end").pane(.left) }
                    Button { remove(lifted); self.lifted = nil } label: { PaneLabel(image: "minus.circle", text: "Take out", color: .down).pane(.right) }.accessibilityIdentifier("playlist.takeOut")
                }
                .padding(.top, 4)
            }
            VStack(spacing: 2) {
                HStack(spacing: 2) {
                    Button { picks = true } label: { PaneLabel(image: "plus", text: "Add", color: .amber).pane(.topLeft) }.accessibilityIdentifier("playlist.add")
                    Button { withAnimation(.snappy(duration: 0.2)) { orders.toggle(); lifted = nil } } label: { PaneLabel(image: orders ? "checkmark" : "arrow.up.arrow.down", text: orders ? "Done" : "Change", color: .amber).pane(.topRight) }.disabled(entries.isEmpty).accessibilityIdentifier("playlist.order")
                }
                HStack(spacing: 2) {
                    Button { names = true } label: { PaneLabel(image: "pencil", text: "Name", color: .amber).pane(.bottomLeft) }.accessibilityIdentifier("playlist.name")
                    Button { asks = true } label: { PaneLabel(image: "trash", text: "Delete", color: .down).pane(.bottomRight) }
                }
            }
            .padding(.top, 8)
        }
        .buttonStyle(.safe)
        .animation(.snappy(duration: 0.25), value: list.posts)
        .animation(.snappy(duration: 0.2), value: lifted)
        .screenTitle("Playlist")
        .viewer($opened)
        .sheet(isPresented: $picks) { PickVideos(playlist: id).privacyCover() }
        .sheet(isPresented: $names) { NamePlaylist(id: id).privacyCover() }
        .confirmationDialog("Delete “\(list.name)”? Videos that are only in here go with it.", isPresented: $asks, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { dismiss(); library.removePlaylist(id) }
        }
    }

    private func place(_ list: Shelf.Playlist) -> String {
        let at = list.post.flatMap { list.posts.firstIndex(of: $0) } ?? 0
        return "\(at + 1) of \(list.posts.count) at \(clock(list.second))"
    }

    private func tap(_ post: Int, _ list: Shelf.Playlist) {
        guard orders else { opened = Opened(PlayContext.of(list, first: post)); return }
        if let lifted {
            if lifted != post, let to = list.posts.firstIndex(of: post) { move(lifted, to) }
            self.lifted = nil
        } else { lifted = post; Haptics.play(.start) }
    }

    private func move(_ post: Int, _ to: Int) {
        library.change(playlist: id) { list in
            guard let from = list.posts.firstIndex(of: post), list.posts.indices.contains(to) else { return }
            list.posts.remove(at: from)
            list.posts.insert(post, at: to)
        }
        Haptics.play(.stop)
    }

    private func remove(_ post: Int) { library.change(playlist: id) { $0.posts.removeAll { $0 == post } } }
}

struct PlaylistHead: View {
    let name: String
    let posts: [Post]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<4, id: \.self) { at in
                if posts.indices.contains(at) { Color.clear.overlay { SavedPicture(post: posts[at], pixels: 150) }.clipped() } else { Color.pane }
            }
        }
        .frame(height: 64)
        .overlay { LinearGradient(colors: [.black.opacity(0.15), .black.opacity(0.8)], startPoint: .top, endPoint: .bottom) }
        .overlay(alignment: .bottomLeading) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(name).font(.headline).lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                Text(posts.isEmpty ? "Empty" : "\(posts.count), \(span(posts.reduce(0) { $0 + ($1.duration ?? 0) }))").font(.footnote.weight(.medium)).fixedSize()
            }
            .foregroundStyle(Color.words).padding(.horizontal, 10).padding(.bottom, 7)
        }
        .clipShape(Outer.top.shape())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// The same list without the pictures.
struct ListenRow: View {
    let entries: [Library.Entry]
    let start: () -> Void
    var body: some View {
        Button(action: start) { RowLabel(image: "headphones", title: "Listen", height: 40).pane() }
            .disabled(!entries.contains { $0.file != nil && $0.post.hasSound })
            .accessibilityIdentifier("playlist.listen")
            .padding(.top, 2).padding(.bottom, 4)
    }
}

struct PlayLabel: View {
    let title: String
    var detail: String?
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "play.fill").font(.system(size: 16, weight: .bold))
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.headline)
                if let detail { Text(detail).font(.footnote.weight(.medium)).foregroundStyle(Color.inkSecond).lineLimit(1).minimumScaleFactor(0.8) }
            }
        }
        .foregroundStyle(Color.ink).padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 48)
    }
}

struct VideoRow: View {
    let entry: Library.Entry
    var isOn = false
    var outer = Outer.all
    var shows: String?
    /// Something lies over its end, a tick.
    var leavesRoom = false

    var body: some View {
        HStack(spacing: 8) {
            Color.clear.frame(width: leavesRoom ? 46 : 56, height: 40).overlay { SavedPicture(post: entry.post, pixels: 130) }.clipShape(RoundedRectangle(cornerRadius: 8)).opacity(entry.file == nil ? 0.4 : 1)
            VStack(alignment: .leading, spacing: 0) {
                Text(entry.post.artists.first.map(readable) ?? "Unknown artist").font(.body.weight(.semibold)).foregroundStyle(isOn ? Color.amber : .words).lineLimit(1).minimumScaleFactor(0.8)
                Text(entry.problem ?? (entry.file == nil ? "Loading" : clock(entry.post.duration ?? 0))).font(.footnote.monospacedDigit()).foregroundStyle(entry.problem == nil ? Color.wordsSecond : .warn).lineLimit(1)
            }
            Spacer(minLength: 0)
            if let shows { Image(systemName: shows).font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.wordsThird) }
        }
        .padding(4).padding(.trailing, leavesRoom ? 34 : 6)
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
        .pane(outer)
    }
}

/// One that fills itself.
struct SmartView: View {
    let name: String
    let posts: [Int]
    @ObservedObject private var library = Library.shared
    @State private var opened: Opened?
    @State private var kept = false

    var body: some View {
        let entries = library.entries(posts)
        PanePage {
            PlaylistHead(name: name, posts: entries.map(\.post))
            HStack(spacing: 2) {
                Button { opened = Opened(PlayContext.of(posts, name)) } label: { PlayLabel(title: "Play").pane(.bottomLeft, Color.amber) }.accessibilityIdentifier("playlist.play")
                Button { opened = Opened(PlayContext.of(posts, name, shuffles: true)) } label: { PaneLabel(image: "shuffle", text: "Shuffle").pane(.bottomRight) }.frame(width: 64)
            }
            .padding(.bottom, 4)
            ListenRow(entries: entries) { opened = Opened(PlayContext.of(posts, name), listens: true) }
            ForEach(spots("video", entries.map(\.id))) { spot in
                let at = spot.at
                Button { opened = Opened(PlayContext.of(posts, name, first: entries[at].id)) } label: { VideoRow(entry: entries[at], outer: Outer.row(at, of: entries.count)) }
            }
            Button { kept = true; library.makePlaylist(name, entries.map(\.post)); Haptics.play(.success) } label: { RowLabel(image: kept ? "checkmark" : "text.badge.plus", title: kept ? "Kept" : "Keep as my own").pane() }.disabled(kept).padding(.top, 6)
        }
        .buttonStyle(.safe)
        .screenTitle("Playlist")
        .viewer($opened)
    }
}

// MARK: Making and filling

/// The saved videos, to be ticked in the order they shall play.
struct PickVideos: View {
    /// Nil: a new one is made.
    var playlist: Int?
    @ObservedObject private var library = Library.shared
    @Environment(\.dismiss) private var dismiss
    @State private var picked: [Int] = []

    var body: some View {
        let there = Set(playlist.flatMap { library.shelf.playlist($0)?.posts } ?? [])
        let videos = library.shelf.newest.filter { $0.post.kind == .video && !there.contains($0.id) }
        NavigationStack {
            PanePage {
                if videos.isEmpty { Text(there.isEmpty ? "No saved videos yet. Open a post and tap the arrow." : "All your saved videos are in it.").font(.footnote).foregroundStyle(Color.wordsSecond).multilineTextAlignment(.center).padding(10) }
                ForEach(spots("video", videos.map(\.id))) { spot in
                    let at = spot.at
                    let id = videos[at].id, number = picked.firstIndex(of: id)
                    Button { if let number { picked.remove(at: number) } else { picked.append(id) }; Haptics.play(.click) } label: {
                        VideoRow(entry: videos[at], outer: Outer.row(at, of: videos.count), leavesRoom: true)
                            .overlay(alignment: .trailing) { Tick(number: number.map { $0 + 1 }).padding(.trailing, 8) }
                    }
                    .buttonStyle(.safe)
                    .accessibilityAddTraits(number == nil ? [] : .isSelected)
                    .accessibilityIdentifier("pick.\(id)")
                }
            }
            .screenTitle(picked.isEmpty ? "Choose" : "\(picked.count) chosen")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { done() } label: { Image(systemName: "checkmark") }.tint(.amber).disabled(picked.isEmpty).accessibilityLabel("Done").accessibilityIdentifier("pick.done")
                }
            }
        }
    }

    private func done() {
        let posts = library.posts(picked)
        if let playlist { library.add(posts, to: playlist) } else { library.makePlaylist(playlistNames(for: posts, taken: library.shelf.playlists.map(\.name), at: Date()).first ?? "Playlist", posts) }
        Haptics.play(.success)
        dismiss()
    }
}

struct Tick: View {
    /// Nil: not ticked. 0: ticked without a number.
    let number: Int?
    var body: some View {
        RoundedRectangle(cornerRadius: 7).fill(number == nil ? .black.opacity(0.4) : Color.amber)
            .overlay { if number == nil { RoundedRectangle(cornerRadius: 7).stroke(Color.wordsThird, lineWidth: 1.5) } else if let number, number > 0 { Text("\(number)").font(.footnote.weight(.bold)).foregroundStyle(Color.ink) } else { Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Color.ink) } }
            .frame(width: 24, height: 24)
            .animation(.easeOut(duration: 0.12), value: number)
    }
}

/// The lists, ticked at once. What is not saved yet is saved with it.
struct AddToPlaylist: View {
    let posts: [Post]
    @ObservedObject private var library = Library.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let ids = posts.map(\.id), lists = library.shelf.playlists, name = playlistNames(for: posts, taken: lists.map(\.name), at: Date()).first ?? "Playlist"
        NavigationStack {
            PanePage {
                Button { library.makePlaylist(name, posts); Haptics.play(.success); dismiss() } label: { RowLabel(image: "plus", title: "New playlist", detail: "“\(name)”").pane(lists.isEmpty ? .all : .top) }.accessibilityIdentifier("add.new")
                ForEach(spots("list", lists.map(\.id))) { spot in
                    let at = spot.at
                    let list = lists[at], isIn = ids.allSatisfy(list.posts.contains)
                    Button {
                        if isIn { library.change(playlist: list.id) { $0.posts.removeAll(where: ids.contains) } } else { library.add(posts, to: list.id) }
                        Haptics.play(.click)
                    } label: {
                        HStack(spacing: 9) {
                            Cover(posts: library.posts(list.posts), size: 42)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(list.name).font(.body.weight(.semibold)).foregroundStyle(Color.words).lineLimit(1).minimumScaleFactor(0.8)
                                Text(videoCount(list.posts.count)).font(.footnote).foregroundStyle(Color.wordsSecond)
                            }
                            Spacer(minLength: 0)
                            Tick(number: isIn ? 0 : nil)
                        }
                        .padding(4).padding(.trailing, 6).frame(maxWidth: .infinity, alignment: .leading)
                        .pane(at == lists.count - 1 ? .bottom : [])
                    }
                    .accessibilityAddTraits(isIn ? .isSelected : [])
                    .accessibilityIdentifier("add.\(list.id)")
                }
                if let missing { Text(missing).font(.footnote).foregroundStyle(Color.wordsSecond).multilineTextAlignment(.center).padding(8) }
            }
            .buttonStyle(.safe)
            .screenTitle("Add to")
        }
    }

    private var missing: String? {
        let batch = Batch(posts, saved: Set(library.shelf.items.keys), originalSound: Prefs.isOn(Prefs.originalSound))
        return batch.posts.isEmpty ? nil : "Also saves the \(batch.posts.count == 1 ? "video" : "\(batch.posts.count) videos"), \(megabytes(batch.load))"
    }
}

/// Names to tap; saying one is the last way, not the first.
struct NamePlaylist: View {
    let id: Int
    @ObservedObject private var library = Library.shared
    @Environment(\.dismiss) private var dismiss
    @State private var from = 0

    var body: some View {
        let list = library.shelf.playlist(id)
        let all = playlistNames(for: library.posts(list?.posts ?? []), taken: library.shelf.playlists.map(\.name), at: Date())
        let shown = (0..<min(3, all.count)).map { all[(from + $0) % all.count] }
        NavigationStack {
            PanePage {
                ForEach(spots("name", shown)) { spot in
                    let at = spot.at
                    Button { rename(shown[at]) } label: { RowLabel(title: shown[at]).pane(Outer.row(at, of: shown.count)) }.accessibilityIdentifier("name.\(at)")
                }
                HStack(spacing: 2) {
                    Button { from += 3 } label: { PaneLabel(image: "arrow.clockwise", text: "Others").pane(.left) }
                    TextFieldLink(prompt: Text("Name")) { PaneLabel(image: "mic", text: "Say it").pane(.right) } onSubmit: { text in
                        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !name.isEmpty { rename(name) }
                    }
                }
                .padding(.top, 4)
            }
            .buttonStyle(.safe)
            .screenTitle("Name")
        }
    }

    private func rename(_ name: String) { library.change(playlist: id) { $0.name = name }; Haptics.play(.success); dismiss() }
}

// MARK: Go on

/// What was played or read last, for the menu.
struct GoOn: Codable, Equatable {
    enum Kind: String, Codable { case playlist, comic }
    var kind: Kind
    var id: Int

    @MainActor static func set(_ new: GoOn) { if get() != new { Own.set("goOn", Session.shared.id, try? JSONEncoder().encode(new)) } }
    @MainActor static func get() -> GoOn? { Own.data("goOn", Session.shared.id).flatMap { try? JSONDecoder().decode(GoOn.self, from: $0) } }
}
