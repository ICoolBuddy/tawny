import SwiftUI
import TawnyKit

/// Where each comic was left.
@MainActor
final class Comics: ObservableObject {
    static let shared = Comics()
    @Published private(set) var marks: [Bookmark] = []
    private var account = ""

    /// Everybody has their own.
    func load(_ account: String) {
        self.account = account
        marks = Own.data("comics", account).flatMap { try? JSONDecoder().decode([Bookmark].self, from: $0) } ?? []
    }

    func mark(_ id: Int) -> Bookmark? { marks.first { $0.id == id } }

    func set(_ mark: Bookmark) { if marks.first != mark { store(marks.with(mark)) } }

    func forget(_ id: Int) { store(marks.filter { $0.id != id }) }

    private func store(_ new: [Bookmark]) {
        marks = new
        if !account.isEmpty { Own.set("comics", account, try? JSONEncoder().encode(new)) }
    }
}

struct ComicsView: View {
    @ObservedObject private var comics = Comics.shared
    @State private var text = ""
    @State private var pools: [Pool]?
    @State private var problem: String?

    var body: some View {
        List {
            TextFieldLink(prompt: Text("Name")) { Label(text.isEmpty ? "Find by name" : text, systemImage: "magnifyingglass") } onSubmit: { text = $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            if text.isEmpty, !comics.marks.isEmpty {
                Section("Continue") {
                    ForEach(comics.marks) { mark in
                        row(mark.id, mark.title, "Page \(mark.page) of \(mark.pages)")
                            .accessibilityIdentifier("mark.\(mark.id)")
                            .swipeActions { Button("Remove", systemImage: "trash", role: .destructive) { comics.forget(mark.id) } }
                    }
                }
            }
            Section(text.isEmpty ? "New pages" : "Found") {
                if let problem { Text(problem).font(.footnote) } else if let pools {
                    if pools.isEmpty { Text("No comic has this in its name.").font(.footnote).foregroundStyle(.secondary) }
                    ForEach(pools) { row($0.id, $0.title, "\($0.post_count ?? $0.post_ids.count) pages").accessibilityIdentifier("comic.\($0.id)") }
                } else { ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear) }
            }
        }
        .navigationTitle("Comics")
        .task(id: text) {
            pools = nil
            problem = nil
            do { pools = try await Session.shared.site.pools(named: text) } catch { if !Task.isCancelled { problem = explain(error) } }
        }
    }

    private func row(_ id: Int, _ title: String, _ detail: String) -> some View {
        NavigationLink(value: Route.comic(id)) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).lineLimit(2)
                Text(detail).font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}

/// A comic, whole pages under each other. It opens where it was left; saved pages need no connection.
struct ComicPage: View {
    let id: Int
    @StateObject private var model: FeedModel
    @State private var pool: Pool?
    @State private var opened: Opened?
    @State private var visible: Set<Int> = []
    /// Until then the first page is on screen, which is not where the reader is.
    @State private var isPlaced = false
    @State private var page = 0

    init(id: Int) {
        self.id = id
        _model = StateObject(wrappedValue: .of(.pool(id)))
    }

    private var title: String { pool?.title ?? Library.shared.comic(id)?.title ?? Comics.shared.mark(id)?.title ?? "Comic" }
    private var pages: Int { max(pool?.post_ids.count ?? Library.shared.comic(id)?.posts.count ?? Comics.shared.mark(id)?.pages ?? 0, model.posts.count) }

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(model.posts) { post in
                        Card(post: post, isComic: true) { opened = Opened(post: post, list: model) }
                            .onAppear { loadAhead(of: post) }
                    }
                    FeedEnd(model: model)
                }
                .scrollTargetLayout()
            }
            .onScrollTargetVisibilityChange(idType: Int.self, threshold: 0.1) { visible = Set($0); remember() }
            .task { await open(reader) }
            .onChange(of: opened?.id) { before, now in
                // Turned pages in the large view: go on there.
                if before != nil, now == nil, let last = model.lastOpened, last != before { reader.scrollTo(last, anchor: .top) }
            }
        }
        .accessibilityIdentifier("comic")
        #if DEBUG
        // For the UI test: the title bar cannot be read by name.
        .overlay(alignment: .bottom) { Text("\(page) of \(pages)").font(.system(size: 6)).opacity(0.02).allowsHitTesting(false).accessibilityIdentifier("comic.page") }
        #endif
        .navigationTitle(page > 0 ? "\(page) of \(pages)" : "Comic")
        .listOptions(model, comic: (id, title))
        .viewer($opened)
    }

    private func open(_ reader: ScrollViewProxy) async {
        if !isPlaced {
            let mark = Comics.shared.mark(id)
            await model.open()
            if let mark, mark.page > 1 {
                if !isLoaded(mark.post) { _ = await model.load(until: { isLoaded(mark.post) }) }
                if isLoaded(mark.post) {
                    // The list has to know the pages before it can go to one.
                    try? await Task.sleep(for: .milliseconds(100))
                    reader.scrollTo(mark.post, anchor: .top)
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
            guard !Task.isCancelled else { return }
            isPlaced = true
            remember()
        }
        if pool == nil {
            pool = try? await Session.shared.site.pool(id)
            remember()
        }
    }

    private func isLoaded(_ post: Int) -> Bool { model.posts.contains { $0.id == post } }

    private func remember() {
        guard isPlaced, let at = model.posts.firstIndex(where: { visible.contains($0.id) }) else { return }
        let post = model.posts[at]
        page = (pool?.post_ids.firstIndex(of: post.id) ?? at) + 1
        Comics.shared.set(Bookmark(id: id, title: title, post: post.id, page: page, pages: pages))
    }

    /// The next two pages are there before they are reached.
    private func loadAhead(of post: Post) {
        guard let at = model.posts.firstIndex(where: { $0.id == post.id }) else { return }
        if at + 6 > model.posts.count { Task { await model.more() } }
        let next = model.posts.dropFirst(at + 1).prefix(3).filter { Library.shared.file(for: $0) == nil }.compactMap { $0.still(webp: Pictures.readsWebp) }
        if !next.isEmpty { Task { await Loader.shared.plan(next.map { Want($0, .aheadLarge) }) } }
    }
}
