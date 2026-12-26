import SwiftUI
import TawnyKit

extension View {
    /// What can be done with a whole list, behind the button at the top right.
    func listOptions(_ model: FeedModel?, tag: String? = nil, comic: (id: Int, title: String)? = nil) -> some View { modifier(ListOptions(model: model, tag: tag, comic: comic)) }
}

private struct ListOptions: ViewModifier {
    let model: FeedModel?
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
                if let model { OptionsView(model: model, tag: tag, comic: comic) { chosen = $0; isOpen = false }.privacyCover() }
            }
            .viewer($listens)
    }
}

private struct OptionsView: View {
    @ObservedObject var model: FeedModel
    let tag: String?
    let comic: (id: Int, title: String)?
    let listen: (Opened) -> Void
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var session = Session.shared
    @State private var batch: Batch?
    @State private var asks = false
    @State private var isBusy = false
    @State private var message: String?

    var body: some View {
        List {
            if isBusy { ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear).accessibilityLabel("Loading") }
            if let message { Text(message).font(.footnote).accessibilityIdentifier("options.message") }
            if let tag {
                let follows = session.follows?[tag] != nil
                Button(follows ? "Stop following" : "Follow", systemImage: follows ? "bell.slash" : "bell") { Task { await session.toggleFollow(tag) } }.disabled(session.follows == nil)
            }
            if comic == nil { Button("Listen", systemImage: "headphones") { run { await startListening() } }.accessibilityIdentifier("options.listen") }
            Section("Save on the Watch") {
                if comic != nil { save("The whole comic", nil) } else { ForEach([10, 25, 50], id: \.self) { save("The first \($0)", $0) } }
            }
        }
        .disabled(isBusy)
        .accessibilityIdentifier("options")
        .task { if tag != nil { await session.loadFollows() } }
        .confirmationDialog(question, isPresented: $asks, titleVisibility: .visible) {
            Button("Save") {
                if let comic { Library.shared.add(comic: comic.id, comic.title, model.posts) } else if let batch { Library.shared.add(batch.posts) }
                dismiss()
            }
        }
    }

    private func save(_ title: String, _ count: Int?) -> some View {
        Button(title, systemImage: "arrow.down.to.line") { run { await prepare(count) } }.accessibilityIdentifier("save.\(count ?? 0)")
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
