import Foundation
import TawnyKit
import WatchConnectivity

/// The connection between the two apps. The Watch asks for the logins and gets them as a live answer: a stored message would leave the keys in a file.
final class Link: NSObject, WCSessionDelegate {
    static let shared = Link()

    enum Answer { case accounts(AccountBook), signedOut, away }

    /// The other app says that the logins changed (true) or are all gone (false).
    @MainActor var loginChanged: ((Bool) -> Void)?

    func start() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) { Task { @MainActor in Sync.shared.connected() } }
    func sessionReachabilityDidChange(_ session: WCSession) { if session.isReachable { Task { @MainActor in Sync.shared.connected() } } }

    private static let list = "saves", report = "report", sound = "sound"

    func session(_ session: WCSession, didReceiveUserInfo info: [String: Any]) {
        if let there = info["login"] as? Bool { Task { @MainActor in self.loginChanged?(there) } }
        #if os(iOS)
        if let log = info["log"] as? String {
            try? Data(log.utf8).write(to: URL.documentsDirectory.appending(path: "watch-log.txt"), options: .atomic)
        }
        #endif
    }

    #if os(watchOS)
    /// This starts the iPhone app in the background when it is not running.
    func askForAccounts() async -> Answer {
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable else { return .away }
        return await withCheckedContinuation { continuation in
            session.sendMessage(["want": "login"], replyHandler: { answer in
                let logins = ((answer["accounts"] as? [[String]]) ?? []).filter { $0.count == 2 }.map { Login(name: $0[0], key: $0[1]) }
                continuation.resume(returning: logins.isEmpty ? .signedOut : .accounts(AccountBook(logins, active: answer["active"] as? String)))
            }, errorHandler: { _ in continuation.resume(returning: .away) })
        }
    }

    func send(log: String) { WCSession.default.transferUserInfo(["log": log]) }

    /// The file is only there until this returns.
    func session(_ session: WCSession, didReceive file: WCSessionFile) {
        if file.metadata?["kind"] as? String == Self.sound, let id = file.metadata?["id"] as? Int {
            let target = Library.sentSound(id)
            try? FileManager.default.removeItem(at: target)
            guard (try? FileManager.default.moveItem(at: file.fileURL, to: target)) != nil else { return }
            Task { @MainActor in Library.shared.soundCame(id) }
            return
        }
        guard file.metadata?["kind"] as? String == Self.list, let data = try? Data(contentsOf: file.fileURL) else { return }
        Task { @MainActor in Sync.shared.read(data) }
    }

    /// What the system still has to hand over before the app may sleep again.
    var hasMore: Bool { WCSession.default.hasContentPending || WCSession.default.activationState != .activated }

    /// Only the last one counts, so the system keeps only that.
    func send(report: Data) {
        guard WCSession.default.activationState == .activated else { return }
        do { try WCSession.default.updateApplicationContext([Self.report: report]) } catch { let code = (error as NSError).code; Task { @MainActor in Log.add("report not sent: \(code)") } }
    }

    /// The iPhone is near: does it have a newer list than this?
    func ask(for revision: Int) { if WCSession.default.isReachable { WCSession.default.sendMessage(["have": revision], replyHandler: nil, errorHandler: { _ in }) } }
    #else
    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        guard message["want"] as? String == "login", case .book(let book) = Vault.read(), let current = book.current else { return replyHandler([:]) }
        // The last two are what a Watch app up to 0.3.0 reads.
        replyHandler(["accounts": book.logins.map { [$0.name, $0.key] }, "active": current.id, "name": current.name, "key": current.key])
    }

    func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        if let data = context[Self.report] as? Data { Task { @MainActor in Sync.shared.heard(data) } }
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        if let revision = message["have"] as? Int { Task { @MainActor in Sync.shared.asked(revision) } }
    }

    /// The sound of one video. False when it is on its way already, or when there is nobody to send it to.
    func send(sound: URL, _ id: Int) -> Bool {
        guard watchHasApp, !isSending(sound: id) else { return false }
        WCSession.default.transferFile(sound, metadata: ["kind": Self.sound, "id": id])
        return true
    }
    func isSending(sound id: Int) -> Bool { WCSession.default.outstandingFileTransfers.contains { $0.file.metadata?["kind"] as? String == Self.sound && $0.file.metadata?["id"] as? Int == id } }

    func session(_ session: WCSession, didFinish transfer: WCSessionFileTransfer, error: Error?) {
        if transfer.file.metadata?["kind"] as? String == Self.sound { try? FileManager.default.removeItem(at: transfer.file.fileURL) }
        guard let revision = transfer.file.metadata?["revision"] as? Int else { return }
        let code = (error as NSError?)?.code
        Task { @MainActor in Sync.shared.handedOver(revision, problem: code) }
    }

    /// Everything that is wanted. An older list that has not left yet is of no use any more. False: there is no Watch with Tawny.
    func send(list: URL, _ revision: Int) -> Bool {
        guard watchHasApp else { return false }
        for old in WCSession.default.outstandingFileTransfers where old.file.metadata?["kind"] as? String == Self.list { old.cancel() }
        WCSession.default.transferFile(list, metadata: ["kind": Self.list, "revision": revision])
        return true
    }
    var isSending: Bool { WCSession.default.outstandingFileTransfers.contains { $0.file.metadata?["kind"] as? String == Self.list } }

    /// The last report may have come while the app was not running.
    var lastReport: Data? { WCSession.default.activationState == .activated ? WCSession.default.receivedApplicationContext[Self.report] as? Data : nil }

    /// Only that something changed; the Watch then asks.
    func tellWatch(signedIn: Bool) {
        guard WCSession.default.activationState == .activated else { return }
        WCSession.default.transferUserInfo(["login": signedIn])
    }

    var watchHasApp: Bool { WCSession.default.activationState == .activated && WCSession.default.isWatchAppInstalled }

    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }
    #endif
}
