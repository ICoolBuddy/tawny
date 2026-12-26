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
    @State private var covers: [Int: Post] = [:]
    /// Pages that came since a comic was read last.
    @State private var newPages: [Int: Int] = [:]
    @State private var problem: String?
    @State private var held: Bookmark?

    var body: some View {
        PanePage {
            if text.isEmpty, let first = comics.marks.first {
                last(first)
                let others = Array(comics.marks.dropFirst().prefix(12))
                ForEach(spots("mark", others.map(\.id))) { spot in
                    let at = spot.at
                    let mark = others[at]
                    NavigationLink(value: Route.comic(mark.id)) {
                        row(mark.title, detail(mark), isNew: newPages[mark.id] != nil) { RemotePicture(url: mark.picture, pixels: 130) }.pane(at == others.count - 1 ? .bottom : [])
                    }
                    .simultaneousGesture(LongPressGesture(minimumDuration: 0.45).onEnded { _ in SwipeGuard.hold(); Haptics.play(.click); held = mark })
                    .accessibilityIdentifier("mark.\(mark.id)")
                }
            }
            TextFieldLink(prompt: Text("Name")) { RowLabel(image: "magnifyingglass", title: text.isEmpty ? "Find by name" : text, height: 48).pane() } onSubmit: { text = $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .padding(.top, 6)
            SectionName(text.isEmpty ? "New pages" : "Found")
            if let problem { Text(problem).font(.footnote).padding(8) } else if let pools {
                if pools.isEmpty { Text("No comic has this in its name.").font(.footnote).foregroundStyle(Color.wordsSecond).padding(8) }
                ForEach(spots("pool", pools.map(\.id))) { spot in
                    let at = spot.at
                    let pool = pools[at]
                    NavigationLink(value: Route.comic(pool.id)) {
                        row(pool.title, "\(pool.post_count ?? pool.post_ids.count) pages", isNew: false) { if let cover = covers[pool.id] { PostPicture(post: cover, pixels: 130) } }.pane(Outer.row(at, of: pools.count))
                    }
                    .accessibilityIdentifier("comic.\(pool.id)")
                }
            } else { LoadingMark().padding(.top, 16) }
        }
        .buttonStyle(.safe)
        .screenTitle("Comics")
        .task(id: text) { await load() }
        .confirmationDialog(held?.title ?? "", isPresented: Binding { held != nil } set: { if !$0 { held = nil } }, titleVisibility: .visible) {
            if let held { Button("Forget the place", role: .destructive) { comics.forget(held.id) } }
        }
    }

    private func load() async {
        pools = nil
        problem = nil
        let site = Session.shared.site
        do {
            let found = try await site.pools(named: text)
            pools = found
            if text.isEmpty, !comics.marks.isEmpty, let now = try? await site.pools(comics.marks.prefix(40).map(\.id)) {
                for pool in now { if let mark = comics.mark(pool.id), let count = pool.post_count, count > mark.pages { newPages[pool.id] = count - mark.pages } }
            }
            let firsts = found.compactMap(\.post_ids.first)
            guard !firsts.isEmpty, !Task.isCancelled else { return }
            // One question for all covers.
            let posts = (try? await site.posts(.search("id:\(firsts.map(String.init).joined(separator: ","))"), page: nil))?.posts ?? []
            for pool in found { if let post = posts.first(where: { $0.id == pool.post_ids.first && !Session.shared.blacklist.hides($0) }) { covers[pool.id] = post } }
        } catch { if !Task.isCancelled { problem = explain(error) } }
    }

    private func detail(_ mark: Bookmark) -> String { newPages[mark.id].map { "\($0) new \($0 == 1 ? "page" : "pages")" } ?? "Page \(mark.page) of \(mark.pages)" }

    /// The one read last: large, with how far it is.
    private func last(_ mark: Bookmark) -> some View {
        NavigationLink(value: Route.comic(mark.id)) {
            Color.paneHigh.frame(height: 102)
                .overlay { RemotePicture(url: mark.picture, pixels: 420) }
                .overlay { LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom) }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(mark.title).font(.headline).lineLimit(1).minimumScaleFactor(0.8)
                        Text(newPages[mark.id] != nil ? detail(mark) : "Go on at page \(mark.page) of \(mark.pages)").font(.footnote).foregroundStyle(newPages[mark.id] != nil ? Color.amber : .words)
                        Parts(lengths: [1], at: 0, part: Double(mark.page) / Double(max(1, mark.pages)), height: 4)
                    }
                    .foregroundStyle(Color.words).padding(.horizontal, 11).padding(.bottom, 9)
                }
                .clipShape((comics.marks.count > 1 ? Outer.top : .all).shape())
        }
        .simultaneousGesture(LongPressGesture(minimumDuration: 0.45).onEnded { _ in SwipeGuard.hold(); Haptics.play(.click); held = mark })
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("mark.\(mark.id)")
    }

    private func row(_ title: String, _ detail: String, isNew: Bool, @ViewBuilder _ picture: () -> some View) -> some View {
        HStack(spacing: 9) {
            Color.paneHigh.frame(width: 36, height: 44).overlay { picture() }.clipShape(RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.body.weight(.semibold)).foregroundStyle(Color.words).lineLimit(2).multilineTextAlignment(.leading).minimumScaleFactor(0.85)
                Text(detail).font(.footnote).foregroundStyle(isNew ? Color.amber : .wordsSecond)
            }
            Spacer(minLength: 0)
        }
        .padding(4).padding(.trailing, 6).frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
    }
}

/// A page as wide as the screen, whole.
struct PagePicture: View {
    let post: Post
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            Color.clear.aspectRatio(max(0.2, post.aspect), contentMode: .fit)
                .overlay { PostPicture(post: post, url: post.kind == .video ? nil : Library.shared.file(for: post)) }
                .clipShape(RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.safe)
        .accessibilityLabel(post.kind == .video ? "Video" : "Page")
        .accessibilityIdentifier("card.\(post.id)")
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
                LazyVStack(spacing: 2) {
                    ForEach(model.posts) { post in
                        PagePicture(post: post) { opened = Opened(post: post, list: model) }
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
        .screenTitle(page > 0 ? "\(page) of \(pages)" : "Comic")
        .listOptions(model, title: "Comic", comic: (id, title))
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
        Comics.shared.set(Bookmark(id: id, title: title, post: post.id, page: page, pages: pages, picture: post.still(webp: Pictures.readsWebp)))
        GoOn.set(GoOn(kind: .comic, id: id))
    }

    /// The next two pages are there before they are reached.
    private func loadAhead(of post: Post) {
        guard let at = model.posts.firstIndex(where: { $0.id == post.id }) else { return }
        if at + 6 > model.posts.count { Task { await model.more() } }
        let next = model.posts.dropFirst(at + 1).prefix(3).filter { Library.shared.file(for: $0) == nil }.compactMap { $0.still(webp: Pictures.readsWebp) }
        if !next.isEmpty { Task { await Loader.shared.plan(next.map { Want($0, .aheadLarge) }) } }
    }
}
