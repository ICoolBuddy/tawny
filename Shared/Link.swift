import Foundation
import WatchConnectivity

/// The connection between the two apps: report lines go to the iPhone, a large file goes to the Watch.
final class Link: NSObject, ObservableObject, WCSessionDelegate {
    static let shared = Link()

    @MainActor @Published private(set) var transfer = ""
    /// Lines written before the session was ready.
    @MainActor private var waiting: [String] = []

    func start() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    @MainActor
    func send(_ line: String) {
        guard WCSession.default.activationState == .activated else {
            waiting.append(line)
            return
        }
        WCSession.default.transferUserInfo(["line": line])
    }

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        guard state == .activated else { return }
        Task { @MainActor in
            let lines = waiting
            waiting = []
            for line in lines { send(line) }
        }
    }

    func session(_ session: WCSession, didReceiveUserInfo info: [String: Any]) {
        guard let line = info["line"] as? String else { return }
        Task { @MainActor in Report.shared.append(line) }
    }

    /// The file is gone when this returns, so it is measured here.
    func session(_ session: WCSession, didReceive file: WCSessionFile) {
        let size = (try? file.fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        let sent = file.metadata?["sent"] as? Date ?? .now
        let seconds = Date.now.timeIntervalSince(sent)
        let line = String(format: "transfer: %.1f MB in %.0f s = %.2f MB/s", Double(size) / 1e6, seconds, Double(size) / 1e6 / max(seconds, 0.1))
        Task { @MainActor in Report.shared.add(line) }
    }

    func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        let result = error.map { "failed, \(describe($0))" } ?? "delivered"
        Task { @MainActor in
            transfer = result
            Report.shared.add("transfer: \(result)")
        }
    }

    #if os(iOS)
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }

    /// 50 MB that cannot be compressed on the way.
    @MainActor
    func sendTestFile() {
        let session = WCSession.default
        guard session.activationState == .activated, session.isWatchAppInstalled else {
            transfer = "The Watch app is not there yet"
            return
        }
        let url = URL.temporaryDirectory.appending(path: "transfer-test.bin")
        var data = Data(count: 50_000_000)
        data.withUnsafeMutableBytes { arc4random_buf($0.baseAddress!, $0.count) }
        do { try data.write(to: url) } catch {
            transfer = describe(error)
            return
        }
        let running = session.transferFile(url, metadata: ["sent": Date.now])
        Task { @MainActor in
            while running.isTransferring {
                transfer = "\(Int(running.progress.fractionCompleted * 100)) %"
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
    #endif
}

/// Domain and code, with the cause below it: that is what identifies a playback error.
func describe(_ error: Error) -> String {
    let error = error as NSError
    let cause = (error.userInfo[NSUnderlyingErrorKey] as? NSError).map { " < \($0.domain) \($0.code)" } ?? ""
    return "\(error.domain) \(error.code)\(cause)"
}
