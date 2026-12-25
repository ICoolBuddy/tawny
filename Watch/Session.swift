import Foundation
import TawnyKit
import WatchKit

enum Prefs {
    static let streamSide = "streamSide", atEnd = "atEnd", playsOn = "playsOn", originalSound = "originalSound"

    static func start() {
        UserDefaults.standard.register(defaults: [streamSide: 720, atEnd: "repeat", playsOn: true, originalSound: true])
    }
    static func isOn(_ key: String) -> Bool { UserDefaults.standard.bool(forKey: key) }
}

/// The account, and the one way to the site.
@MainActor
final class Session: ObservableObject {
    static let shared = Session()

    @Published private(set) var isReady = false
    @Published private(set) var name = ""
    @Published private(set) var blacklist: Blacklist
    /// Followed tags, with the numbers needed to stop following.
    @Published private(set) var follows: [String: Int]?
    @Published var notice: String?
    /// Signed out here by hand: then the login is not fetched from the iPhone again by itself.
    @Published var staysOut = UserDefaults.standard.bool(forKey: "staysOut") { didSet { UserDefaults.standard.set(staysOut, forKey: "staysOut") } }
    private(set) var site = Site(login: nil)
    private let pace = Pace()

    private init() {
        blacklist = Blacklist(UserDefaults.standard.string(forKey: "blacklist") ?? "")
        #if DEBUG
        if Demo.isOn {
            site = Site(login: Login(name: "demo", key: "demo"), pace: Pace(gap: 0), transport: Demo.transport)
            name = "demo"
            isReady = !UserDefaults.standard.bool(forKey: "TawnyDemoSignedOut")
            return
        }
        #endif
        if let login = Vault.read() { use(login) }
        Link.shared.loginChanged = { [weak self] there in
            guard let self else { return }
            if there { self.staysOut = false; Task { await self.askPhone() } } else { self.signOut() }
        }
    }

    private func use(_ login: Login) {
        site = Site(login: login, pace: pace)
        name = login.name
        isReady = true
    }

    /// Nil when it worked, otherwise what to do about it.
    @discardableResult
    func askPhone() async -> String? {
        switch await Link.shared.askForLogin() {
        case .login(let login):
            let other = isReady && login.name != name
            if other { signOut() }
            guard Vault.write(login) else { return "The Watch could not save the login." }
            use(login)
            await refresh()
            return nil
        case .signedOut: return "Sign in with Tawny on your iPhone."
        case .away: return "Open Tawny on your iPhone and keep it near."
        }
    }

    func signOut() {
        Vault.write(nil)
        site = Site(login: nil, pace: pace)
        name = ""
        follows = nil
        blacklist = Blacklist("")
        UserDefaults.standard.removeObject(forKey: "blacklist")
        FeedModel.forgetAll()
        Marks.shared.forget()
        Pictures.shared.clear()
        isReady = false
    }

    private var refreshed = Date.distantPast

    /// The blacklist is kept on the site, so it is read again now and then.
    func refresh() async {
        guard isReady, Date().timeIntervalSince(refreshed) > 3600 else { return }
        refreshed = Date()
        do {
            let text = try await site.account().blacklisted_tags ?? ""
            UserDefaults.standard.set(text, forKey: "blacklist")
            if Blacklist(text) != blacklist { blacklist = Blacklist(text) }
        } catch { refreshed = .distantPast }
    }

    func loadFollows() async {
        guard follows == nil else { return }
        if let list = try? await site.subscriptions() {
            follows = Dictionary(list.compactMap { entry in entry.tag_name.map { ($0, entry.id) } }, uniquingKeysWith: { first, _ in first })
        }
    }

    func toggleFollow(_ tag: String) async {
        guard let follows else { return }
        do {
            if let id = follows[tag] { try await site.unsubscribe(id) } else { try await site.subscribe(to: tag) }
            self.follows = nil
            await loadFollows()
            WKInterfaceDevice.current().play(.success)
        } catch {
            notice = explain(error)
            WKInterfaceDevice.current().play(.failure)
        }
    }
}

func explain(_ error: Error) -> String {
    switch error as? SiteError {
    case .login: "The site did not accept the login. Sign in again on the iPhone."
    case .refused(let reason): reason ?? "The site refused."
    case .notFound: "Not found."
    case .tooFast: "Too many requests. Wait a moment."
    case .down(let code): "The site has a problem (\(code))."
    case .format: "The site's answer has changed. Tawny needs an update."
    case nil: "No connection."
    }
}

/// Favourites and votes as they were tapped: shown at once, sent one after the other, taken back when the site says no.
@MainActor
final class Marks: ObservableObject {
    static let shared = Marks()
    @Published private var favourites: [Int: Bool] = [:]
    @Published private var votes: [Int: Int] = [:]
    private var last: Task<Void, Never>?

    func isFavourite(_ post: Post) -> Bool { favourites[post.id] ?? post.isFavourite }
    func vote(_ post: Post) -> Int { votes[post.id] ?? post.vote }

    func toggleFavourite(_ post: Post) {
        let old = isFavourite(post)
        favourites[post.id] = !old
        send { try await $0.setFavourite(!old, post: post.id) } undo: { self.favourites[post.id] = old }
    }

    func vote(_ value: Int, _ post: Post) {
        let old = vote(post), new = old == value ? 0 : value
        votes[post.id] = new
        send { try await $0.vote(new, post: post.id) } undo: { self.votes[post.id] = old }
    }

    func forget() { favourites = [:]; votes = [:] }

    private func send(_ change: @escaping (Site) async throws -> Void, undo: @escaping @MainActor () -> Void) {
        WKInterfaceDevice.current().play(.click)
        let before = last, site = Session.shared.site
        last = Task {
            await before?.value
            do { try await change(site) } catch {
                undo()
                Session.shared.notice = explain(error)
                WKInterfaceDevice.current().play(.failure)
            }
        }
    }
}
