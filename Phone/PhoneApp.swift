import SwiftUI
import TawnyKit
import VideoToolbox

@main
struct PhoneApp: App {
    @UIApplicationDelegateAdaptor private var delegate: Delegate

    init() {
        // The originals are VP9 for the most part; the system only shows that when asked for it.
        VTRegisterSupplementalVideoDecoderIfAvailable(kCMVideoCodecType_VP9)
        Prefs.start()
        Sound.shared.start()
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

    /// Upright everywhere; the video alone may turn (see `Orientation`).
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask { Orientation.allowed }
}

final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) { if let scene = scene as? UIWindowScene { Cover.shared.start(in: scene) } }
    func sceneWillResignActive(_ scene: UIScene) { Cover.shared.leaving(); Reel.shared.cover("away", true) }
    func sceneDidBecomeActive(_ scene: UIScene) {
        Cover.shared.returned()
        Reel.shared.cover("away", false)
        Courier.shared.isAway = false
        Library.shared.tryFailed()
        Sync.shared.connected()
        Task { await Session.shared.refresh() }
    }
    func sceneDidEnterBackground(_ scene: UIScene) {
        Cover.shared.left()
        Courier.shared.isAway = true
        Library.shared.writeNow()
        Sync.shared.sendNow()
        FeedModel.keep()
        Washes.shared.write()
        Library.shared.order()
        Store.shared.write()
        Log.keep()
    }
}

/// Where a tap leads.
enum Route: Hashable {
    case feed(Feed, String), post(Post), comments(Post), look, timelines, hidden, storage, following, saved, accounts, watch
}

/// The pushed pages of one tab.
@MainActor
final class Navigator: ObservableObject { @Published var path: [Route] = [] }

struct Root: View {
    @ObservedObject private var session = Session.shared
    @StateObject private var home = Navigator()
    @StateObject private var library = Navigator()
    @StateObject private var you = Navigator()
    @StateObject private var search = Navigator()
    @State private var tab = "home"
    /// Home was tapped while it was there already.
    @State private var again = 0
    /// The large view opened again from the small player above the tabs.
    @State private var opened: Opened?
    @State private var next: Route?
    @ObservedObject private var door = Door.shared
    @ObservedObject private var play = Playback.shared

    /// The tab that is open: where the post is pushed after the large view closes.
    private var active: Navigator {
        switch tab {
        case "library": return library
        case "you": return you
        case "search": return search
        default: return home
        }
    }

    var body: some View {
        if session.isReady {
            TabView(selection: Binding { tab } set: { if $0 == tab { again += 1 }; tab = $0 }) {
                Tab("Home", systemImage: "house.fill", value: "home") { Stack(navigator: home) { HomeView(again: again) } }
                Tab("Library", systemImage: "square.stack.fill", value: "library") { Stack(navigator: library) { LibraryView() } }
                Tab("You", systemImage: "person.fill", value: "you") { Stack(navigator: you) { YouView() } }
                Tab("Search", systemImage: "magnifyingglass", value: "search", role: .search) { Stack(navigator: search) { SearchView() } }
            }
            .tint(.amber)
            .tabBarMinimizeBehavior(.onScrollDown)
            // On iOS 27 the search tab is a normal tab and its field hides under the title until pulled down.
            // Tapping it starts a search at once, with the field in the tab bar where the thumb is.
            .tabViewSearchActivation(.searchTabSelection)
            .tabViewBottomAccessory(isEnabled: play.listens) { MiniPlayer { showPlayer() } }
            // Another account: nothing of the last one stays open.
            .id(session.name)
            .overlay(alignment: .top) { Notice() }
            .fullScreenCover(item: $opened, onDismiss: { if let next { self.next = nil; active.path.append(next) }; door.viewerClosed() }) { one in
                Viewer(one) { route in next = route; opened = nil }
            }
            // The small window was tapped: back into the app, to the large view.
            .onChange(of: play.returns) { showPicture() }
            .onChange(of: door.isOpen) { _, on in Reel.shared.cover("listen", on) }
            .onChange(of: session.name) { Reel.shared.clear() }
            .fullScreenCover(isPresented: $door.isOpen, onDismiss: { if door.wantsPicture { door.wantsPicture = false; showPicture() } }) { ListenPage() }
        } else { NavigationStack { SignInView(isFirst: true) }.tint(.amber) }
    }

    /// Back to what goes on in the small player.
    private func showPlayer() { if Playback.shared.listens { door.isOpen = true } else { showPicture() } }

    private func showPicture() {
        guard let post = Playback.shared.post else { return }
        let list = Playback.shared.list ?? FeedModel(feed: nil)
        opened = Opened(post: post, list: list)
    }
}

/// One tab with its own way back.
private struct Stack<Content: View>: View {
    @ObservedObject var navigator: Navigator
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
        case .watch: WatchPage()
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
