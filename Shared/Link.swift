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

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {}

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
    #else
    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        guard message["want"] as? String == "login", case .book(let book) = Vault.read(), let current = book.current else { return replyHandler([:]) }
        // The last two are what a Watch app up to 0.3.0 reads.
        replyHandler(["accounts": book.logins.map { [$0.name, $0.key] }, "active": current.id, "name": current.name, "key": current.key])
    }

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
