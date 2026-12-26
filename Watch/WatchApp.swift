import SwiftUI
import TawnyKit
import WatchKit

@main
struct WatchApp: App {
    @WKApplicationDelegateAdaptor private var delegate: Delegate
    @Environment(\.scenePhase) private var phase

    init() {
        Prefs.start()
        Link.shared.start()
    }

    var body: some Scene {
        WindowGroup { Root().privacyCover() }
            .onChange(of: phase) { _, now in
                Courier.shared.isAway = now != .active
                switch now {
                case .active:
                    Library.shared.goOn()
                    Task { await Session.shared.refresh() }
                case .background:
                    Library.shared.writeNow()
                    Library.shared.handOver()
                    Store.shared.write()
                default: break
                }
            }
    }
}

final class Delegate: NSObject, WKApplicationDelegate {
    func handle(_ backgroundTasks: Set<WKRefreshBackgroundTask>) {
        for task in backgroundTasks {
            guard let transfer = task as? WKURLSessionRefreshBackgroundTask else {
                task.setTaskCompletedWithSnapshot(false)
                continue
            }
            Task { @MainActor in
                // Exactly one answer, whichever comes first: done, or the system calling time.
                var answered = false
                let answer = { if !answered { answered = true; transfer.setTaskCompletedWithSnapshot(false) } }
                transfer.expirationHandler = { Task { @MainActor in answer() } }
                await Courier.shared.wake()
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
                    Image(systemName: "pawprint.fill").font(.title).foregroundStyle(.gray.opacity(0.5))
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
    case feed(Feed, String), comic(Int), comics, post(Post), comments(Post), popular, saved, following, search, library, settings, accounts
}

struct Root: View {
    @ObservedObject private var session = Session.shared
    @State private var page = 1
    @StateObject private var navigator = Navigator()

    var body: some View {
        if session.isReady {
            NavigationStack(path: $navigator.path) {
                TabView(selection: $page) {
                    MenuView().tag(0)
                    ForEach(FeedModel.first.indices, id: \.self) { at in FeedView(model: .of(FeedModel.first[at])).tag(at + 1) }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .navigationTitle(["Tawny", "Following", "Hot", "Favourites"][page])
                .listOptions(page > 0 ? FeedModel.of(FeedModel.first[page - 1]) : nil)
                .navigationDestination(for: Route.self) { route in Page { screen(route) } }
            }
            .environmentObject(navigator)
            // Another account: nothing of the last one stays open.
            .id(session.name)
            .overlay(alignment: .bottom) { Notice() }
            .onChange(of: session.name) { navigator.path = [] }
        } else { SignInView() }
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
        }
    }
}

/// One line about something that did not work, for a few seconds.
struct Notice: View {
    @ObservedObject private var session = Session.shared

    var body: some View {
        if let text = session.notice {
            Text(text).font(.footnote).multilineTextAlignment(.center)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(Color(white: 0.18), in: RoundedRectangle(cornerRadius: 14))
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
            Image(systemName: "iphone.and.arrow.forward").font(.largeTitle).foregroundStyle(.tint)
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
