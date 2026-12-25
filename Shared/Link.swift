import Foundation
import TawnyKit
import WatchConnectivity

/// The connection between the two apps. The Watch asks for the login and gets it as a live answer: a stored message would leave the key in a file.
final class Link: NSObject, WCSessionDelegate {
    static let shared = Link()

    enum Answer { case login(Login), signedOut, away }

    /// The other app says that the login changed (true) or is gone (false).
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
    func askForLogin() async -> Answer {
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable else { return .away }
        return await withCheckedContinuation { continuation in
            session.sendMessage(["want": "login"], replyHandler: { answer in
                if let name = answer["name"] as? String, let key = answer["key"] as? String {
                    continuation.resume(returning: .login(Login(name: name, key: key)))
                } else {
                    continuation.resume(returning: .signedOut)
                }
            }, errorHandler: { _ in continuation.resume(returning: .away) })
        }
    }

    func send(log: String) { WCSession.default.transferUserInfo(["log": log]) }
    #else
    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        guard message["want"] as? String == "login", let login = Vault.read() else { return replyHandler([:]) }
        replyHandler(["name": login.name, "key": login.key])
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
