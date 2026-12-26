import SwiftUI
import TawnyKit
import WatchKit

@main
struct WatchApp: App {
    @WKApplicationDelegateAdaptor private var delegate: Delegate
    @Environment(\.scenePhase) private var phase

    init() {
        #if DEBUG
        // The first start of a test: as on a new Watch, whatever the test before it left.
        if Demo.isOn, UserDefaults.standard.bool(forKey: "TawnyDemoFresh"), let name = Bundle.main.bundleIdentifier {
            UserDefaults.standard.removePersistentDomain(forName: name)
            for folder in [Library.folder, Courier.folder] {
                for file in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] { try? FileManager.default.removeItem(at: file) }
            }
        }
        #endif
        Prefs.start()
        Link.shared.start()
    }

    var body: some Scene {
        WindowGroup { Root().privacyCover().modifier(OwnTextSize()) }
            .onChange(of: phase) { _, now in
                Courier.shared.isAway = now != .active
                switch now {
                case .active:
                    Library.shared.tryFailed()
                    Sync.shared.connected()
                    Task { await Session.shared.refresh() }
                case .background:
                    Library.shared.writeNow()
                    Sync.shared.tellNow()
                    FeedModel.keep()
                    Washes.shared.write()
                    Library.shared.order()
                    Store.shared.write()
                    Log.keep()
                // The wrist goes down: what is asked of the system now goes on at once, a moment later it would wait.
                case .inactive: Library.shared.order()
                default: break
                }
            }
    }
}

final class Delegate: NSObject, WKApplicationDelegate {
    func handle(_ backgroundTasks: Set<WKRefreshBackgroundTask>) {
        for task in backgroundTasks {
            guard task is WKURLSessionRefreshBackgroundTask || task is WKWatchConnectivityRefreshBackgroundTask else {
                task.setTaskCompletedWithSnapshot(false)
                continue
            }
            let transfer = task, isList = task is WKWatchConnectivityRefreshBackgroundTask
            Task { @MainActor in
                // Exactly one answer, whichever comes first: done, or the system calling time.
                var answered = false
                let answer = { if !answered { answered = true; transfer.setTaskCompletedWithSnapshot(false) } }
                transfer.expirationHandler = { Task { @MainActor in answer() } }
                if isList {
                    // A list from the iPhone: read it, ask the system for its files, tell the iPhone.
                    for _ in 0..<40 where Link.shared.hasMore { try? await Task.sleep(for: .milliseconds(200)) }
                    try? await Task.sleep(for: .seconds(2))
                } else { await Courier.shared.wake() }
                Library.shared.writeNow()
                Sync.shared.tellNow()
                Log.keep()
                answer()
            }
        }
    }
}

/// With the wrist down, and in the picture the system keeps for the app switcher, nothing of the content is shown. The sound goes on.
private struct PrivacyCover: ViewModifier {
    @Environment(\.isLuminanceReduced) private var isDimmed
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        content.overlay {
            if isDimmed || phase == .background || Self.isForced {
                ZStack {
                    Color.black
                    Mark(size: 40, opacity: 0.4)
                }
                .ignoresSafeArea()
                .accessibilityIdentifier("cover")
            }
        }
    }

    #if DEBUG
    static let isForced = UserDefaults.standard.bool(forKey: "TawnyDemoDimmed")
    #else
    static let isForced = false
    #endif
}

extension View {
    func privacyCover() -> some View { modifier(PrivacyCover()) }
}

enum Route: Hashable {
    case feed(Feed, String), comic(Int), comics, post(Post), comments(Post), popular, saved, following, search, library, settings, accounts, playlists, playlist(Int), smart(String, [Int]), storage, hidden, look, timelines
}

struct Root: View {
    /// The pages beside the lists. The menu is at both ends, so it is one swipe from the first list and one from the last.
    static let menu = "menu", end = "end"

    @ObservedObject private var session = Session.shared
    @ObservedObject private var lists = Lists.shared
    @State private var page = Root.start
    @StateObject private var navigator = Navigator()
    @State private var switched: String?
    @State private var showsPages = false
    /// Opened when the sheet is gone.
    @State private var next: Route?
    /// How long the new account is shown. Longer where a slow test has to see it.
    #if DEBUG
    private static let signs = Demo.isOn ? 4.0 : 1.1
    #else
    private static let signs = 1.1
    #endif

    private static var start: String {
        let all = Lists.shared.timelines.entries.map(\.id), last = UserDefaults.standard.string(forKey: "lastPage") ?? ""
        switch Look.shared.choices.start {
        case .menu: return menu
        case .last where last == menu || all.contains(last): return last
        default: return all[0]
        }
    }

    private var list: Timelines.Entry? { lists.timelines.entries.first { $0.id == page } }

    var body: some View {
        if session.isReady {
            NavigationStack(path: $navigator.path) {
                TabView(selection: $page) {
                    MenuView().tag(Self.menu)
                    ForEach(lists.timelines.entries) { FeedView(model: .of($0.feed)).tag($0.id) }
                    Group { if page == Self.end || page == lists.timelines.entries.last?.id { MenuView() } else { Color.clear } }.tag(Self.end)
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .navigationTitle { RootTitle(page: page, all: lists.timelines.entries) }
                .modifier(RootOptions(list: list))
                .navigationDestination(for: Route.self) { route in Page { screen(route) } }
            }
            .environmentObject(navigator)
            // Another account: nothing of the last one stays open.
            .id(session.name)
            .overlay(alignment: .topLeading) { if navigator.path.isEmpty { NameButton(model: list.map { .of($0.feed) }, title: list?.title ?? "Menu") { showsPages = true } } }
            .overlay(alignment: .bottom) { Notice() }
            .overlay { if let switched { SwitchSign(name: switched).transition(.opacity) } }
            .sheet(isPresented: $showsPages, onDismiss: { if let next { self.next = nil; navigator.path.append(next) } }) {
                PagesView(page: page, go: { jump(to: $0); showsPages = false }, edit: { next = .timelines; showsPages = false }).privacyCover()
            }
            .onChange(of: page) { _, now in
                if now == Self.end { closeTheRing() } else { UserDefaults.standard.set(now, forKey: "lastPage") }
            }
            .onAppear { if page != Self.menu, page != Self.end, list == nil { jump(to: lists.timelines.entries[0].id) } }
            .onChange(of: navigator.path.isEmpty) { _, isHome in if isHome, page == Self.end { closeTheRing() } }
            .onChange(of: lists.timelines) { _, new in if page != Self.menu, page != Self.end, !new.entries.contains(where: { $0.id == page }) { jump(to: new.entries[0].id) } }
            .onChange(of: session.name) { before, now in
                navigator.path = []
                guard !before.isEmpty, !now.isEmpty else { return }
                page = lists.timelines.entries[0].id
                switched = now
                Task {
                    try? await Task.sleep(for: .seconds(Self.signs))
                    withAnimation(.easeOut(duration: 0.2)) { switched = nil }
                }
            }
        } else { SignInView() }
    }

    /// Without a slide over everything in between.
    private func jump(to new: String) {
        var quiet = Transaction()
        quiet.disablesAnimations = true
        withTransaction(quiet) { page = new }
    }

    /// The menu behind the last list becomes the one before the first: from there the next swipe leads to the first list again.
    private func closeTheRing() {
        Task {
            try? await Task.sleep(for: .seconds(0.6))
            if page == Self.end, navigator.path.isEmpty { jump(to: Self.menu) }
        }
    }

    @ViewBuilder private func screen(_ route: Route) -> some View {
        switch route {
        case .feed(let feed, let title): FeedPage(feed: feed, title: title)
        case .comic(let id): ComicPage(id: id)
        case .comics: ComicsView()
        case .post(let post): PostView(post: post)
        case .comments(let post): CommentsView(post: post)
        case .popular: PopularView()
        case .saved: SavedView()
        case .following: FollowingView()
        case .search: SearchView()
        case .library: LibraryView()
        case .settings: SettingsView()
        case .accounts: AccountsView()
        case .playlists: PlaylistsView()
        case .playlist(let id): PlaylistView(id: id)
        case .smart(let name, let posts): SmartView(name: name, posts: posts)
        case .storage: StorageView()
        case .hidden: HiddenView()
        case .look: LookView()
        case .timelines: TimelinesView()
        }
    }
}

/// The page one is on, and what a swipe brings.
private struct RootTitle: View {
    let page: String
    let all: [Timelines.Entry]

    var body: some View {
        let at = all.firstIndex { $0.id == page }
        let titles: [String] = all.dropFirst(at ?? 0).map(\.title)
        let names: [String] = Array((at == nil ? ["Menu"] + titles : titles + ["Menu"]).prefix(3))
        Group {
            if let at { TitleWords(names: names, model: .of(all[at].feed), opens: true) } else {
                HStack(spacing: 8) {
                    ForEach(names.indices, id: \.self) { at in HStack(spacing: 3) { Text(names[at]); if at == 0 { PageSign() } }.opacity(at == 0 ? 1 : 0.5) }
                }
                .font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.words).lineLimit(1).fixedSize()
            }
        }
        .frame(width: 132, alignment: .leading)
        .mask { LinearGradient(stops: [.init(color: .black, location: 0.82), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing) }
        .id(page == Root.end ? Root.menu : page)
        .transition(.opacity)
    }
}

/// Search on the menu, "…" on the lists. One of them is always there, or the clock would jump to the other side.
private struct RootOptions: ViewModifier {
    /// Nil: the menu.
    let list: Timelines.Entry?
    func body(content: Content) -> some View {
        content
            .toolbar {
                if list == nil {
                    ToolbarItem(placement: .topBarTrailing) {
                        NavigationLink(value: Route.search) { Image(systemName: "magnifyingglass") }.accessibilityLabel("Search").accessibilityIdentifier("menu.Search")
                    }
                }
            }
            .listOptions(list.map { FeedModel.of($0.feed) }, title: list?.title ?? "")
    }
}

/// The title is only words; this makes it a button. "12 new" shows them, the name of a page leads to all pages.
private struct NameButton: View {
    /// Nil on the menu.
    let model: FeedModel?
    let title: String
    let open: () -> Void

    var body: some View { if let model { OfList(model: model, title: title, open: open) } else { Self.target("Menu", "pages.open", open) } }

    private struct OfList: View {
        @ObservedObject var model: FeedModel
        let title: String
        let open: () -> Void
        var body: some View {
            if let new = model.arrived { NameButton.target("Show \(new.count) new posts", "arrived") { model.showArrived() } } else { NameButton.target(title, "pages.open", open) }
        }
    }

    private static func target(_ label: String, _ id: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Color.white.opacity(0.001).frame(width: 130, height: 48).contentShape(Rectangle()) }
            .buttonStyle(.safe)
            .padding(.top, 14)
            .ignoresSafeArea()
            .accessibilityLabel(label)
            .accessibilityHint(id == "arrived" ? "" : "Shows all pages")
            .accessibilityIdentifier(id)
    }
}

/// One line about something that did not work, for a few seconds.
struct Notice: View {
    @ObservedObject private var session = Session.shared

    var body: some View {
        if let text = session.notice {
            Text(text).font(.footnote.weight(.medium)).foregroundStyle(Color.words).multilineTextAlignment(.center)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(Color.paneHigh, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .padding(.horizontal, 8)
                .onTapGesture { session.notice = nil }
                .task(id: text) {
                    try? await Task.sleep(for: .seconds(4))
                    if !Task.isCancelled { session.notice = nil }
                }
        }
    }
}

struct SignInView: View {
    @ObservedObject private var session = Session.shared
    @State private var message = "Looking for your iPhone"

    var body: some View {
        VStack(spacing: 10) {
            Mark(size: 46)
            if session.staysOut {
                Button("Sign In") { session.staysOut = false }
            } else { Text(message).multilineTextAlignment(.center) }
        }
        .padding()
        // Asks again and again while this is open, so that nothing has to be pressed.
        .task(id: session.staysOut) {
            while !Task.isCancelled, !session.staysOut {
                guard let problem = await Session.shared.askPhone() else { return }
                message = problem
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }
}
