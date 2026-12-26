import Foundation
import TawnyKit

enum Prefs {
    static let streamSide = "streamSide", atEnd = "atEnd", playsOn = "playsOn", originalSound = "originalSound", cacheSize = "cacheSize", haptics = "haptics", hasOpened = "hasOpened", hasHeld = "hasHeld"

    /// What seen posts may take until something else is chosen.
    #if os(iOS)
    static let firstCacheSize = 5_000_000_000
    #else
    static let firstCacheSize = 500_000_000
    #endif

    static func start() {
        UserDefaults.standard.register(defaults: [streamSide: 720, atEnd: "repeat", playsOn: true, originalSound: true, cacheSize: firstCacheSize, haptics: true])
    }
    static func isOn(_ key: String) -> Bool { UserDefaults.standard.bool(forKey: key) }
}

/// The accounts, which one is on, and the one way to the site.
@MainActor
final class Session: ObservableObject {
    static let shared = Session()

    @Published private(set) var isReady = false
    /// As the site writes them.
    @Published private(set) var names: [String] = []
    @Published private(set) var name = ""
    /// What the site says about the account; kept for the next start.
    @Published private(set) var account: Account?
    @Published private(set) var blacklist = Blacklist("")
    /// Followed tags, with the numbers needed to stop following.
    @Published private(set) var follows: [String: Int]? { didSet { if let follows, !id.isEmpty { Own.set("follows", id, try? JSONEncoder().encode(follows)) } } }
    /// Read from the site since the start, not only remembered.
    private var followsAreFresh = false
    private var followTaps = 0
    /// The searches kept on the site, with their numbers.
    @Published private(set) var searches: [String: Int]?
    /// What was tapped and is on its way to the site.
    @Published private var followWishes: [String: Wish<Bool>] = [:]
    @Published private var saveWishes: [String: Wish<Bool>] = [:]
    private var lastWrite: Task<Void, Never>?
    @Published var notice: String?
    /// Signed out here by hand: then the logins are not fetched from the iPhone again by themselves.
    @Published var staysOut = UserDefaults.standard.bool(forKey: "staysOut") { didSet { UserDefaults.standard.set(staysOut, forKey: "staysOut") } }
    private(set) var site = Site(login: nil)
    /// Rises when another account is turned on. What was asked before that is not used any more.
    private(set) var round = 0
    private var book = AccountBook()
    private let pace = Pace()
    private var refreshed = Date.distantPast
    /// The Keychain could not be read: nobody has signed out.
    private var isLocked = false
    /// The iPhone has other logins, and could not be asked yet.
    private var hasToAsk = UserDefaults.standard.bool(forKey: "hasToAsk") { didSet { UserDefaults.standard.set(hasToAsk, forKey: "hasToAsk") } }

    var id: String { name.lowercased() }

    private init() {
        #if DEBUG
        if Demo.isOn {
            book = AccountBook([Login(name: "demo", key: "demo")] + (UserDefaults.standard.bool(forKey: "TawnyDemoSecondAccount") ? [Login(name: "second_demo", key: "demo")] : []), active: "demo")
            if !UserDefaults.standard.bool(forKey: "TawnyDemoSignedOut") { turnOn() }
            return
        }
        #endif
        open()
        #if os(watchOS)
        Link.shared.loginChanged = { [weak self] there in
            guard let self else { return }
            if there { self.staysOut = false; self.hasToAsk = true; Task { await self.askPhone() } } else { self.signOut() }
        }
        #endif
    }

    private func open() {
        switch Vault.read() {
        case .book(let saved): isLocked = false; book = saved; turnOn()
        case .nothing: isLocked = false
        case .locked: isLocked = true
        }
    }

    // MARK: Accounts

    /// Everything that belongs to an account changes in one go.
    private func turnOn() {
        guard let login = book.current else { return }
        round += 1
        #if DEBUG
        site = Demo.isOn ? Site(login: login, pace: Pace(gap: 0), transport: Demo.transport) : Site(login: login, pace: pace)
        #else
        site = Site(login: login, pace: pace)
        #endif
        name = login.name
        names = book.logins.map(\.name)
        followsAreFresh = false
        follows = Own.data("follows", login.id).flatMap { try? JSONDecoder().decode([String: Int].self, from: $0) }
        searches = nil
        followWishes = [:]
        saveWishes = [:]
        notice = nil
        refreshed = .distantPast
        Own.adopt(login.id)
        blacklist = Blacklist([Own.string("blacklist", login.id) ?? "", Own.string("hidden", login.id) ?? ""].joined(separator: "\n"))
        account = Own.data("account", login.id).flatMap { try? JSONDecoder().decode(Account.self, from: $0) }
        // This also runs while `Session.shared` is being made: nothing in here may ask for it.
        Lists.shared.load(login.id)
        FeedModel.accountChanged(keeping: book.logins.map(\.id))
        Comics.shared.load(login.id)
        Marks.shared.forget()
        isReady = true
    }

    func turnOn(_ name: String) {
        guard name.lowercased() != id, names.contains(name) else { return }
        book.select(name)
        #if DEBUG
        if !Demo.isOn { Vault.write(book) }
        #else
        Vault.write(book)
        #endif
        Library.shared.forgetMarks()
        turnOn()
        Task { await refresh() }
    }

    #if os(watchOS)
    /// Nil when it worked, otherwise what to do about it.
    @discardableResult
    func askPhone() async -> String? {
        // The logins may be here already, behind a Watch that was locked.
        if isLocked { open(); if isReady { return nil } }
        switch await Link.shared.askForAccounts() {
        case .accounts(let there):
            let before = book.current, had = book.logins.map(\.id)
            book.take(there)
            guard Vault.write(book) else { return "The Watch could not save the login." }
            hasToAsk = false
            for gone in had where !book.logins.contains(where: { $0.id == gone }) { Own.erase(gone) }
            if book.current?.id != before?.id {
                if before != nil { Library.shared.forgetMarks() }
                turnOn()
            } else {
                names = book.logins.map(\.name)
                // The same person with a new key: nothing on screen has to go.
                if book.current != before { site.login = book.current; refreshed = .distantPast }
            }
            await refresh()
            return nil
        case .signedOut:
            hasToAsk = false
            return "Sign in with Tawny on your iPhone."
        case .away: return "Open Tawny on your iPhone and keep it near."
        }
    }
    #else
    /// The iPhone is where accounts are added; the Watch takes them from here.
    func add(_ login: Login) -> Bool {
        var new = book
        new.add(login)
        guard Vault.write(new) else { return false }
        let isOther = book.current?.id != login.id
        book = new
        if isOther, isReady { Library.shared.forgetMarks() }
        turnOn()
        Task { await refresh() }
        Link.shared.tellWatch(signedIn: true)
        return true
    }

    func remove(_ name: String) {
        var new = book
        new.remove(name.lowercased())
        guard Vault.write(new) else { notice = "The Keychain refused."; return }
        Own.erase(name.lowercased())
        Link.shared.tellWatch(signedIn: !new.isEmpty)
        if new.isEmpty { return signOut() }
        let isOther = new.current?.id != book.current?.id
        book = new
        if isOther { Library.shared.forgetMarks(); turnOn() } else { names = book.logins.map(\.name) }
    }
    #endif

    /// All accounts, on this Watch. Downloads stay.
    func signOut() {
        for login in book.logins { Own.erase(login.id) }
        book = AccountBook()
        Vault.write(book)
        round += 1
        site = Site(login: nil, pace: pace)
        name = ""
        names = []
        account = nil
        follows = nil
        searches = nil
        followWishes = [:]
        saveWishes = [:]
        blacklist = Blacklist("")
        Lists.shared.load("")
        FeedModel.accountChanged(keeping: [])
        Comics.shared.load("")
        Marks.shared.forget()
        Library.shared.forgetMarks()
        Pictures.shared.clear()
        isReady = false
    }

    // MARK: Hidden on this Watch

    /// Tags left out here, besides the site's own blacklist. Nothing of this goes to the site.
    var hiddenTags: [String] { (Own.string("hidden", id) ?? "").split(separator: "\n").map(String.init) }

    func hide(_ tag: String) { setHidden(hiddenTags.filter { $0 != tag } + [tag]) }
    func show(_ tag: String) { setHidden(hiddenTags.filter { $0 != tag }) }

    private func setHidden(_ tags: [String]) {
        Own.set("hidden", id, tags.joined(separator: "\n"))
        applyBlacklist(Own.string("blacklist", id) ?? "", id)
    }

    private func applyBlacklist(_ text: String, _ id: String) {
        let new = Blacklist([text, Own.string("hidden", id) ?? ""].joined(separator: "\n"))
        guard new != blacklist else { return }
        blacklist = new
        FeedModel.blacklistChanged(new)
    }

    // MARK: What the site knows about the account

    /// The app is in front. The blacklist is kept on the site, so it is read again now and then.
    func refresh() async {
        if isLocked { open() }
        #if os(watchOS)
        if hasToAsk, !staysOut { await askPhone() }
        #endif
        guard isReady, Date().timeIntervalSince(refreshed) > 3600 else { return }
        refreshed = Date()
        let this = round, id = id
        do {
            let new = try await site.account()
            guard this == round else { return }
            account = new
            Own.set("account", id, try? JSONEncoder().encode(new))
            let text = new.blacklisted_tags ?? ""
            Own.set("blacklist", id, text)
            applyBlacklist(text, id)
        } catch {
            guard this == round else { return }
            refreshed = .distantPast
            // Perhaps the iPhone has a newer key.
            if error as? SiteError == .login { hasToAsk = true }
        }
    }

    func loadFollows() async {
        guard !followsAreFresh else { return }
        let this = round, taps = followTaps
        // Something tapped meanwhile is newer than this answer; that brings its own list.
        if let list = try? await site.followed(), this == round, taps == followTaps { follows = list; followsAreFresh = true }
    }

    func loadSearches() async {
        guard searches == nil else { return }
        let this = round
        if let list = try? await site.savedSearches(), this == round {
            searches = Dictionary(list.compactMap { one in one.query.map { (Self.plain($0), one.id) } }, uniquingKeysWith: { first, _ in first })
        }
    }

    /// The same search, however it was typed.
    private static func plain(_ query: String) -> String { query.lowercased().split(whereSeparator: \.isWhitespace).sorted().joined(separator: " ") }
    func isSaved(_ query: String) -> Bool { saveWishes[Self.plain(query)]?.shown ?? (searches?[Self.plain(query)] != nil) }

    /// Writes to the account on the site: only ever called by a tap. Shown at once, sent behind it, taken back when the site says no.
    func toggleSaved(_ query: String) {
        guard searches != nil else { return }
        let name = Self.plain(query), new = !isSaved(query)
        saveWishes[name, default: Wish(!new)].want(new)
        let this = round
        write { site in
            if new {
                let id = try await site.save(search: query).id
                if this == self.round { self.searches?[name] = id }
            }
            else if let id = self.searches?[name] {
                // Removed on another device already: that is what was wanted.
                do { try await site.remove(savedSearch: id) } catch SiteError.notFound {}
                if this == self.round { self.searches?[name] = nil }
            }
        } answered: { self.saveWishes[name]?.answered(new, accepted: $0) }
    }

    func isFollowed(_ tag: String) -> Bool { followWishes[tag]?.shown ?? (follows?[tag] != nil) }
    /// As it is shown, with what was tapped just now.
    var followedTags: [String] { Set((follows ?? [:]).keys).union(followWishes.keys).filter(isFollowed).sorted() }

    func toggleFollow(_ tag: String) {
        guard follows != nil else { return }
        let new = !isFollowed(tag)
        followWishes[tag, default: Wish(!new)].want(new)
        followTaps += 1
        let this = round
        write { site in
            let now = try await site.follow(tag, new, known: self.follows ?? [:])
            if this == self.round { self.follows = now }
        } answered: { self.followWishes[tag]?.answered(new, accepted: $0) }
    }

    /// One after the other, in the order of the taps.
    private func write(_ change: @escaping @MainActor (Site) async throws -> Void, answered: @escaping @MainActor (Bool) -> Void) {
        let before = lastWrite, site = site, this = round
        lastWrite = Task {
            await before?.value
            guard this == round else { return }
            do {
                try await change(site)
                if this == round { answered(true) }
            } catch {
                guard this == round else { return }
                answered(false)
                notice = explain(error)
                Haptics.play(.takenBack)
            }
        }
    }
}

/// Small things kept for each account by itself: searches, comics, blacklist. They go with the account.
enum Own {
    private static let kinds = ["blacklist", "account", "recentSearches", "comics", "hidden", "goOn", "timelines", "shapes", "follows"]
    static func key(_ kind: String, _ account: String) -> String { "\(kind).\(account)" }
    static func string(_ kind: String, _ account: String) -> String? { UserDefaults.standard.string(forKey: key(kind, account)) }
    static func data(_ kind: String, _ account: String) -> Data? { UserDefaults.standard.data(forKey: key(kind, account)) }
    static func set(_ kind: String, _ account: String, _ value: Any?) { UserDefaults.standard.set(value, forKey: key(kind, account)) }

    /// Up to 0.3.0 there was one account and one of each: they belong to the first one that is turned on.
    static func adopt(_ account: String) {
        for kind in kinds {
            guard let old = UserDefaults.standard.object(forKey: kind) else { continue }
            if UserDefaults.standard.object(forKey: key(kind, account)) == nil { set(kind, account, old) }
            UserDefaults.standard.removeObject(forKey: kind)
        }
    }

    static func erase(_ account: String) { for kind in kinds { UserDefaults.standard.removeObject(forKey: key(kind, account)) } }
}

func explain(_ error: Error) -> String {
    switch error as? SiteError {
    case .login: "The site did not accept the login. Sign in again\(Device.isPhone ? "." : " on the iPhone.")"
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
    @Published private var favourites: [Int: Wish<Bool>] = [:]
    @Published private var votes: [Int: Wish<Int>] = [:]
    private var last: Task<Void, Never>?

    func isFavourite(_ post: Post) -> Bool { favourites[post.id]?.shown ?? post.isFavourite }
    func vote(_ post: Post) -> Int { votes[post.id]?.shown ?? post.vote }
    func favourites(_ post: Post) -> Int { max(0, post.favourites + (isFavourite(post) == post.isFavourite ? 0 : isFavourite(post) ? 1 : -1)) }
    /// With the own vote as it is shown.
    func score(_ post: Post) -> Int { post.score + vote(post) - post.vote }

    func toggleFavourite(_ post: Post) {
        let new = !isFavourite(post)
        favourites[post.id, default: Wish(post.isFavourite)].want(new)
        send { try await $0.setFavourite(new, post: post.id) } answered: { ok in
            self.favourites[post.id]?.answered(new, accepted: ok)
            if ok { Self.keep(post.id) { $0.favourites += new == $0.isFavourite ? 0 : new ? 1 : -1; $0.isFavourite = new } }
        }
    }

    func vote(_ value: Int, _ post: Post) {
        let new = vote(post) == value ? 0 : value
        votes[post.id, default: Wish(post.vote)].want(new)
        send { try await $0.vote(new, post: post.id) } answered: { ok in
            self.votes[post.id]?.answered(new, accepted: ok)
            if ok { Self.keep(post.id) { $0.score += new - $0.vote; $0.vote = new } }
        }
    }

    func forget() { favourites = [:]; votes = [:] }

    /// Read from the site just now: that counts, unless something newer was tapped.
    func know(_ post: Post) {
        if favourites[post.id].map({ $0.shown == $0.known }) ?? false { favourites[post.id] = nil }
        if votes[post.id].map({ $0.shown == $0.known }) ?? false { votes[post.id] = nil }
    }

    /// Lists and saved posts have it right from now on, also after a restart.
    private static func keep(_ id: Int, _ change: @escaping (inout Post) -> Void) {
        FeedModel.change(id, change)
        Library.shared.change(post: id, change)
    }

    private func send(_ change: @escaping (Site) async throws -> Void, answered: @escaping @MainActor (Bool) -> Void) {
        Haptics.play(.tick)
        let before = last, site = Session.shared.site, round = Session.shared.round
        last = Task {
            await before?.value
            do {
                try await change(site)
                if round == Session.shared.round { answered(true) }
            } catch {
                guard round == Session.shared.round else { return }
                answered(false)
                Session.shared.notice = explain(error)
                Haptics.play(.takenBack)
            }
        }
    }
}
