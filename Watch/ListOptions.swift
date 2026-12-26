import SwiftUI
import TawnyKit

extension View {
    /// What can be done with a whole list, behind the button at the top right.
    func listOptions(_ model: FeedModel?, title: String = "", tag: String? = nil, comic: (id: Int, title: String)? = nil) -> some View { modifier(ListOptions(model: model, title: title, tag: tag, comic: comic)) }
}

private struct ListOptions: ViewModifier {
    let model: FeedModel?
    let title: String
    let tag: String?
    let comic: (id: Int, title: String)?
    @State private var isOpen = false
    /// Opens only when the sheet is gone: two covers at once are refused.
    @State private var chosen: Opened?
    @State private var listens: Opened?

    func body(content: Content) -> some View {
        content
            .toolbar {
                if model != nil {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { isOpen = true } label: { Image(systemName: "ellipsis") }
                            .accessibilityLabel("More")
                            .accessibilityIdentifier("more")
                    }
                }
            }
            .sheet(isPresented: $isOpen, onDismiss: { listens = chosen; chosen = nil }) {
                if let model { OptionsView(model: model, title: title, tag: tag, comic: comic) { chosen = $0; isOpen = false }.privacyCover() }
            }
            .viewer($listens)
    }
}

private struct OptionsView: View {
    @ObservedObject var model: FeedModel
    let title: String
    let tag: String?
    let comic: (id: Int, title: String)?
    let listen: (Opened) -> Void
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var session = Session.shared
    @ObservedObject private var lists = Lists.shared
    @State private var batch: Batch?
    @State private var asks = false
    @State private var isBusy = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            PanePage {
                if isBusy { LoadingMark().padding(.vertical, 8) }
                if let message { Text(message).font(.footnote).multilineTextAlignment(.center).padding(6).accessibilityIdentifier("options.message") }
                if let new = model.arrived {
                    Button { model.showArrived(); dismiss() } label: { RowLabel(image: "arrow.up.to.line", title: "\(new.count) new posts").pane() }.padding(.bottom, 4)
                }
                if comic == nil {
                    HStack(spacing: 2) {
                        Button { run { await mix() } } label: { PaneLabel(image: "shuffle", text: "Shuffle", color: .amber, second: .words).pane(.left) }.accessibilityIdentifier("options.shuffle")
                        Button { run { await startListening() } } label: { PaneLabel(image: "headphones", text: "Listen", color: .amber, second: .words).pane(.right) }.accessibilityIdentifier("options.listen")
                    }
                }
                if let tag {
                    let follows = session.follows?[tag] != nil
                    Button { Task { await session.toggleFollow(tag) } } label: { RowLabel(image: follows ? "bell.fill" : "bell", title: follows ? "Following" : "Follow", detail: readable(tag)).pane() }.disabled(session.follows == nil).padding(.top, 4)
                }
                if let feed = model.feed, comic == nil {
                    let on = lists.timelines.contains(feed)
                    Button { lists.change { if on { $0.remove(feed.key) } else { $0.add(.init(feed, title)) } } } label: {
                        RowLabel(image: on ? "rectangle.stack.fill" : "rectangle.stack.badge.plus", title: on ? "On the main screen" : "Put on the main screen", detail: on ? "Tap to take it off" : lists.timelines.isFull ? "Eight lists are the most" : nil).pane()
                    }
                    .disabled(on ? lists.timelines.entries.count == 1 : lists.timelines.isFull)
                    .padding(.top, 4)
                    .accessibilityIdentifier("options.main")
                }
                if let query = model.feed?.savable { SaveSearch(query: query).padding(.top, 4) }
                if comic != nil {
                    save("The whole comic", nil, .all)
                } else {
                    SectionName("Save the first")
                    HStack(spacing: 2) { save("10", 10, .left); save("25", 25, []); save("50", 50, .right) }
                    SectionName("Show only")
                    Choice(options: [(Only.pictures, "Pictures"), (.video, "Video"), (.sound, "Sound")], value: Binding { model.only } set: { model.show(only: model.only == $0 ? .all : $0); dismiss() })
                }
            }
            .buttonStyle(.safe)
            .disabled(isBusy)
            .accessibilityIdentifier("options")
            .screenTitle(title)
        }
        .task { if tag != nil { await session.loadFollows() } }
        .confirmationDialog(question, isPresented: $asks, titleVisibility: .visible) {
            Button("Save") {
                if let comic { Library.shared.add(comic: comic.id, comic.title, model.posts) } else if let batch { Library.shared.add(batch.posts) }
                dismiss()
            }
            if comic == nil, let batch, batch.posts.contains(where: { $0.kind == .video }) {
                Button("Save as a playlist") {
                    let videos = batch.posts.filter { $0.kind == .video }
                    Library.shared.add(batch.posts)
                    Library.shared.makePlaylist(playlistNames(for: videos, taken: Library.shared.shelf.playlists.map(\.name), at: Date()).first ?? title, videos)
                    dismiss()
                }
            }
        }
    }

    private func save(_ title: String, _ count: Int?, _ outer: Outer) -> some View {
        Button { run { await prepare(count) } } label: {
            Group { if count == nil { RowLabel(image: "arrow.down.to.line", title: title) } else { Text(title).font(.headline.monospacedDigit()).foregroundStyle(Color.words).frame(maxWidth: .infinity, minHeight: 44) } }.pane(outer)
        }
        .accessibilityLabel(count == nil ? "Save the whole comic" : "Save the first \(title)")
        .accessibilityIdentifier("save.\(count ?? 0)")
    }

    /// The same list in no order; where the site has no such thing, what is loaded gets mixed.
    private func mix() async {
        let mixed: FeedModel
        if let feed = model.feed?.shuffled(for: session.name) {
            mixed = FeedModel(feed: feed)
            await mixed.open()
        } else {
            await model.open()
            mixed = FeedModel(feed: nil)
            mixed.show(model.posts)
            mixed.mix()
        }
        mixed.show(only: model.only)
        if let first = mixed.posts.first { listen(Opened(post: first, list: mixed)) } else { message = mixed.isOffline ? "No connection. Try again." : "Nothing to shuffle here." }
    }

    private var question: String {
        guard let batch else { return "" }
        return "Save \(batch.posts.count) \(batch.posts.count == 1 ? "post" : "posts")? \(megabytes(batch.load)) to load, \(megabytes(Library.free)) free."
    }

    private func run(_ work: @escaping () async -> Void) {
        guard !isBusy else { return }
        isBusy = true
        message = nil
        Task { await work(); isBusy = false }
    }

    /// The size is only known when the posts are.
    private func prepare(_ count: Int?) async {
        // No comic is longer; a wrong answer of the site must not load for ever.
        let wanted = count ?? 1500
        guard await model.load(until: { model.posts.count >= wanted }) else { message = "No connection. Try again."; return }
        let library = Library.shared
        let new = Batch(model.posts, first: count, saved: Set(library.shelf.items.keys), originalSound: Prefs.isOn(Prefs.originalSound))
        guard !new.posts.isEmpty else {
            // Pages that were saved one by one still become part of the comic.
            if let comic { library.add(comic: comic.id, comic.title, model.posts) } else { library.add(Array(model.posts.prefix(wanted))) }
            message = model.posts.isEmpty ? "Nothing to save here." : "All of these are saved already."
            return
        }
        guard new.fits(free: Library.free) else { message = "Not enough space: \(megabytes(new.load)) to load, \(megabytes(Library.free)) free."; return }
        batch = new
        asks = true
    }

    private func startListening() async {
        let found = { model.posts.first(where: \.hasSound) }
        let answered = await model.load(until: { found() != nil || model.posts.count > 400 })
        if let first = found() { listen(Opened(post: first, list: model, listens: true)) } else { message = answered ? "No videos with sound here." : "No connection. Try again." }
    }
}
