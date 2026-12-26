import SwiftUI
import TawnyKit

@main
struct PhoneApp: App {
    @UIApplicationDelegateAdaptor private var delegate: Delegate

    init() {
        Prefs.start()
        Link.shared.start()
    }

    var body: some Scene { WindowGroup { Root().modifier(OwnTextSize()).preferredColorScheme(.dark) } }
}

final class Delegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }

    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String, completionHandler: @escaping () -> Void) {
        Task { @MainActor in await Courier.shared.wake(); Log.keep(); completionHandler() }
    }
}

final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) { if let scene = scene as? UIWindowScene { Cover.shared.start(in: scene) } }
    func sceneWillResignActive(_ scene: UIScene) { Cover.shared.leaving() }
    func sceneDidBecomeActive(_ scene: UIScene) {
        Cover.shared.returned()
        Courier.shared.isAway = false
        Library.shared.goOn()
        Task { await Session.shared.refresh() }
    }
    func sceneDidEnterBackground(_ scene: UIScene) {
        Cover.shared.left()
        Courier.shared.isAway = true
        Library.shared.writeNow()
        FeedModel.keep()
        Washes.shared.write()
        Library.shared.order()
        Store.shared.write()
        Log.keep()
    }
}

/// Where a tap leads.
enum Route: Hashable {
    case feed(Feed, String), post(Post), comments(Post), look, timelines, hidden, storage, following, saved, accounts
}

/// The pushed pages of one tab.
@MainActor
final class Navigator: ObservableObject { @Published var path: [Route] = [] }

struct Root: View {
    @ObservedObject private var session = Session.shared
    @State private var tab = "home"
    /// Home was tapped while it was there already.
    @State private var again = 0

    var body: some View {
        if session.isReady {
            TabView(selection: Binding { tab } set: { if $0 == tab { again += 1 }; tab = $0 }) {
                Tab("Home", systemImage: "house.fill", value: "home") { Stack { HomeView(again: again) } }
                Tab("Library", systemImage: "square.stack.fill", value: "library") { Stack { LibraryView() } }
                Tab("You", systemImage: "person.fill", value: "you") { Stack { YouView() } }
                Tab("Search", systemImage: "magnifyingglass", value: "search", role: .search) { Stack { SearchView() } }
            }
            .tint(.amber)
            .tabBarMinimizeBehavior(.onScrollDown)
            // Another account: nothing of the last one stays open.
            .id(session.name)
            .overlay(alignment: .top) { Notice() }
        } else { NavigationStack { SignInView(isFirst: true) }.tint(.amber) }
    }
}

/// One tab with its own way back.
private struct Stack<Content: View>: View {
    @StateObject private var navigator = Navigator()
    @ViewBuilder let content: Content

    var body: some View {
        NavigationStack(path: $navigator.path) { content.navigationDestination(for: Route.self) { page($0) } }.environmentObject(navigator)
    }

    @ViewBuilder private func page(_ route: Route) -> some View {
        switch route {
        case .feed(let feed, let title): FeedPage(feed: feed, title: title)
        case .post(let post): PostView(post: post)
        case .comments(let post): CommentsView(post: post)
        case .look: LookView()
        case .timelines: TimelinesView()
        case .hidden: HiddenView()
        case .storage: StorageView()
        case .following: FollowingView()
        case .saved: SavedView()
        case .accounts: AccountsView()
        }
    }
}

/// One line about something that did not work, for a few seconds.
private struct Notice: View {
    @ObservedObject private var session = Session.shared
    var body: some View {
        if let text = session.notice {
            Text(text).font(.subheadline.weight(.medium)).foregroundStyle(Color.words).padding(.horizontal, 18).padding(.vertical, 12).glassEffect()
                .padding(.horizontal, 16).transition(.move(edge: .top).combined(with: .opacity)).onTapGesture { session.notice = nil }
                .task(id: text) { try? await Task.sleep(for: .seconds(4)); if !Task.isCancelled { withAnimation { session.notice = nil } } }
        }
    }
}
