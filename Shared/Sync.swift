import Foundation
import TawnyKit

/// Posts saved on the iPhone go to the Watch: the iPhone hands over a list, the Watch loads the files itself and tells how far it is.
/// The rules are in `Handover` and `Inbox`; here they are stored and sent.
@MainActor
final class Sync: ObservableObject {
    static let shared = Sync()

    private static let folder: URL = {
        let url = URL.applicationSupportDirectory.appending(path: "Sync", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()
    private static func load<T: Decodable>(_ name: String) -> T? { (try? Data(contentsOf: folder.appending(path: name))).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }
    @discardableResult
    private static func store(_ value: some Encodable, _ name: String) -> URL? {
        let url = folder.appending(path: name)
        do { try JSONEncoder().encode(value).write(to: url, options: .atomic); return url } catch { Log.add("sync: \(name) not written"); return nil }
    }

    #if os(iOS)
    @Published private(set) var list: Handover
    @Published private(set) var report: WatchReport?
    /// The last list the system has brought over.
    @Published private var delivered: Int
    private var sending: Task<Void, Never>?

    private init() {
        #if DEBUG
        // Each test begins with nothing on the Watch.
        if Demo.isOn, !UserDefaults.standard.bool(forKey: "TawnyDemoKeeps") { try? FileManager.default.removeItem(at: Self.folder.appending(path: "list.json")); try? FileManager.default.removeItem(at: Self.folder.appending(path: "report.json")) }
        #endif
        list = Self.load("list.json") ?? Handover()
        report = Self.load("report.json")
        delivered = UserDefaults.standard.integer(forKey: "syncDelivered")
    }

    // MARK: Asking

    var hasWatch: Bool {
        #if DEBUG
        if Demo.isOn { return true }
        #endif
        return Link.shared.watchHasApp
    }

    func state(_ id: Int) -> WatchState { WatchState(id, list, report, isDelivered: delivered >= list.revision) }

    /// In the order they were wished for, the newest first.
    var posts: [Post] { list.wishes.values.sorted { ($0.at, $0.post.id) > ($1.at, $1.post.id) }.map(\.post) }

    // MARK: Changing

    func send(_ posts: [Post]) {
        let sounds = Set(posts.filter(Library.shared.hasSound).map(\.id))
        change { $0.want(posts, sounds: sounds, at: Date()) }
    }
    func takeOff(_ ids: Set<Int>) { change { $0.drop(ids, at: Date()) } }

    private func change(_ work: (inout Handover) -> Void) {
        let before = list.revision
        work(&list)
        guard list.revision != before else { return }
        Self.store(list, "list.json")
        // Ten taps, one list.
        sending?.cancel()
        sending = Task { try? await Task.sleep(for: .seconds(1)); if !Task.isCancelled { handOver() } }
    }

    private func handOver() {
        #if DEBUG
        if Demo.isOn { return pretend() }
        #endif
        guard list.revision > 0, let file = Self.store(list, "list.json") else { return }
        // The system reads the file later, and by then there may be a newer list.
        let copy = Self.folder.appending(path: "sent-\(list.revision).json")
        for old in (try? FileManager.default.contentsOfDirectory(atPath: Self.folder.path)) ?? [] where old.hasPrefix("sent-") && old != copy.lastPathComponent { try? FileManager.default.removeItem(at: Self.folder.appending(path: old)) }
        if !FileManager.default.fileExists(atPath: copy.path) { try? FileManager.default.copyItem(at: file, to: copy) }
        if Link.shared.send(list: copy, list.revision) { Log.add("sync: \(list.wishes.count) posts handed over") }
    }

    /// The app leaves the screen: what waits for its second goes now.
    func sendNow() { if let sending, !sending.isCancelled { sending.cancel(); self.sending = nil; if delivered < list.revision { handOver() } } }

    // MARK: Hearing

    func connected() {
        // Whether there is a Watch with Tawny is known only now.
        objectWillChange.send()
        if let data = Link.shared.lastReport { heard(data) }
        if list.revision > max(delivered, report?.revision ?? 0), !Link.shared.isSending { handOver() }
    }

    func heard(_ data: Data) {
        guard let new = try? JSONDecoder().decode(WatchReport.self, from: data), new.at > report?.at ?? .distantPast else { return }
        report = new
        Self.store(new, "report.json")
        sendSounds()
    }

    private var sounding: Task<Void, Never>?
    private var sent: [Int: Date] = [:]
    /// The Watch waits for these: a megabyte a minute instead of the whole original. One after the other; what is not saved here yet comes when it is.
    func sendSounds() {
        #if DEBUG
        if Demo.isOn { return }
        #endif
        guard sounding == nil, let needs = report?.needs, !needs.isEmpty, Link.shared.watchHasApp else { return }
        sounding = Task {
            for id in needs.sorted() where Date().timeIntervalSince(sent[id] ?? .distantPast) > 1800 && !Link.shared.isSending(sound: id) {
                guard let file = await Library.shared.sound(of: id) else { continue }
                if Link.shared.send(sound: file, id) { sent[id] = Date(); Log.add("sync: sound sent") }
            }
            sounding = nil
        }
    }

    /// The Watch says which list it has read. Anything older: again, whatever the system said about the last one.
    func asked(_ revision: Int) { if revision < list.revision, !Link.shared.isSending { handOver() } }

    func handedOver(_ revision: Int, problem: Int?) {
        if let problem { return Log.add("sync: not handed over, \(problem)") }
        delivered = max(delivered, revision)
        UserDefaults.standard.set(delivered, forKey: "syncDelivered")
    }

    #if DEBUG
    /// The simulator has no Watch beside it: one that answers by itself.
    private var there = Shelf(), inbox = Inbox()
    private func pretend() {
        delivered = list.revision
        inbox.read(list, into: &there, at: Date())
        report = inbox.report(there, progress: Dictionary(there.waiting.map { ($0.id, 0.4) }, uniquingKeysWith: { a, _ in a }), free: 9_000_000_000, at: Date())
        Task {
            try? await Task.sleep(for: .seconds(4))
            for item in there.waiting { there.change(item.id) { $0.file = "x"; $0.stage = .done } }
            report = inbox.report(there, progress: [:], free: 8_900_000_000, at: Date())
        }
    }
    #endif

    #else

    private var inbox: Inbox
    private var telling: Task<Void, Never>?
    private var toldAt = Date.distantPast

    private init() { inbox = Self.load("inbox.json") ?? Inbox() }

    func came(_ id: Int) -> Bool { inbox.came[id] != nil }

    func connected() {
        Link.shared.ask(for: inbox.revision)
        tell()
    }

    func read(_ data: Data) {
        guard let list = try? JSONDecoder().decode(Handover.self, from: data) else { return Log.add("sync: list not readable") }
        var next = inbox
        guard Library.shared.take({ next.read(list, into: &$0, at: Date()) }) else { return }
        inbox = next
        Self.store(inbox, "inbox.json")
        Log.add("sync: list \(list.revision % 100_000), \(list.wishes.count) posts")
        tell()
    }

    /// The downloads changed. The iPhone hears of it, but not of every percent.
    func tell() {
        guard telling == nil else { return }
        let wait = max(1, 10 - Date().timeIntervalSince(toldAt))
        telling = Task {
            try? await Task.sleep(for: .seconds(wait))
            telling = nil
            tellNow()
        }
    }

    /// Also right before the app sleeps.
    func tellNow() {
        guard Library.shared.isReadable else { return }
        let before = inbox
        inbox.notice(Library.shared.shelf, at: Date())
        if inbox != before { Self.store(inbox, "inbox.json") }
        // Nothing ever came from an iPhone: it still may want to know what is here.
        toldAt = Date()
        if let data = try? JSONEncoder().encode(inbox.report(Library.shared.shelf, progress: Library.shared.progress, free: Library.free, at: Date())) { Link.shared.send(report: data) }
    }
    #endif
}
