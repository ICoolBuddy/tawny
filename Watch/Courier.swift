import Foundation
import TawnyKit

/// Loads on while the app is suspended. The system does it whenever it sees fit; the app loads what is still missing itself, so a slow or refused piece costs nothing.
@MainActor
final class Courier: NSObject, URLSessionDownloadDelegate {
    static let shared = Courier()
    /// Small enough that little is lost with a broken one, at most forty of them for a file.
    private static let pieceBytes: Int64 = 16 * 1_048_576, mostPieces: Int64 = 40

    struct Job { let file: String, url: URL, done: Int64, total: Int64 }

    nonisolated static let folder: URL = {
        let url = URL.applicationSupportDirectory.appending(path: "Partial", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        // Half a file is nothing for a backup.
        var place = url, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? place.setResourceValues(values)
        return url
    }()

    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.background(withIdentifier: "tawny.library")
        configuration.isDiscretionary = false
        configuration.sessionSendsLaunchEvents = true
        // The files are public: nothing of the login goes along.
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpAdditionalHeaders = ["User-Agent": Site.agent]
        return URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }()

    /// Not on screen with the wrist up. Also right after a start in the background.
    var isAway = true
    private var handingOver = false
    private var eventsEnded = false
    private var watched: [String: (piece: Piece, received: Int64, since: Date)] = [:]

    func handOver(_ jobs: [Job]) {
        guard !jobs.isEmpty, !handingOver else { return }
        handingOver = true
        let finished = DispatchSemaphore(value: 0)
        ProcessInfo.processInfo.performExpiringActivity(withReason: "Downloads go on") { expired in
            // Called a second time, on another thread, when the time is up early.
            if expired { finished.signal() } else { _ = finished.wait(timeout: .now() + 10) }
        }
        Task {
            defer { handingOver = false; finished.signal() }
            var have = Self.pieces() + (await running()).map(\.piece)
            for job in jobs {
                let new = Piece.missing(of: job.file, from: job.done, total: job.total, have: have, size: max(Self.pieceBytes, (job.total - job.done) / Self.mostPieces + 1))
                // Only a look at the clock: the wrist is up again.
                guard isAway else { return }
                for piece in new {
                    var request = URLRequest(url: job.url)
                    request.setValue("bytes=\(piece.offset)-\(piece.end - 1)", forHTTPHeaderField: "Range")
                    let task = session.downloadTask(with: request)
                    task.taskDescription = piece.fileName
                    task.countOfBytesClientExpectsToReceive = piece.length
                    task.resume()
                }
                have += new
                if !new.isEmpty { Log.add("background: \(new.count) pieces handed over") }
            }
        }
    }

    private func running() async -> [(task: URLSessionTask, piece: Piece)] {
        await session.allTasks.compactMap { task in
            guard task.state == .running || task.state == .suspended, let piece = task.taskDescription.flatMap({ Piece(fileName: $0) }) else { return nil }
            return (task, piece)
        }
    }

    nonisolated static func pieces() -> [Piece] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).compactMap { Piece(fileName: $0) } }

    nonisolated static func piece(of file: String, at place: Int64, total: Int64) -> Piece? {
        pieces().filter { $0.file == file && $0.total == total && $0.covers(place) }.max { $0.end < $1.end }
    }

    /// What the system is loading of the file, when the piece at `place` is among it; nil when the app should load on by itself. A piece that has not begun or stands still is taken back while the app is on screen.
    func progress(of file: String, at place: Int64, total: Int64) async -> [(piece: Piece, received: Int64)]? {
        let all = await running().filter { $0.piece.file == file }
        for old in all where old.piece.total != total || old.piece.end <= place { old.task.cancel() }
        guard let now = all.first(where: { $0.piece.total == total && $0.piece.covers(place) }) else { return nil }
        let received = now.task.countOfBytesReceived
        if watched[file]?.piece != now.piece || watched[file]?.received != received { watched[file] = (now.piece, received, Date()) }
        let stands = watched[file].map { Date().timeIntervalSince($0.since) > 15 } ?? false
        if received > 0, !stands { return all.filter { $0.piece.total == total }.map { ($0.piece, $0.task.countOfBytesReceived) } }
        if !isAway { now.task.cancel() }
        return nil
    }

    /// `id` is the number every file name of a post begins with.
    func cancel(_ id: String) {
        Task { for (task, piece) in await running() where piece.file.hasPrefix(id + "-") { task.cancel() } }
    }

    /// The session has to exist to hear of finished pieces.
    func wake() async {
        _ = session
        for _ in 0..<40 where !eventsEnded { try? await Task.sleep(for: .milliseconds(200)) }
        eventsEnded = false
        await Library.shared.finishArrived()
    }

    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) { Task { @MainActor in self.eventsEnded = true } }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let piece = downloadTask.taskDescription.flatMap({ Piece(fileName: $0) }) else { return }
        let answer = downloadTask.response as? HTTPURLResponse
        let size = ((try? FileManager.default.attributesOfItem(atPath: location.path))?[.size] as? NSNumber)?.int64Value ?? 0
        // After a broken link the system may ask without our range; the file then has another length and is of no use.
        guard answer?.statusCode == 206, size == piece.length,
              ContentRange(answer?.value(forHTTPHeaderField: "Content-Range")) == ContentRange(start: piece.offset, count: piece.length, total: piece.total) else {
            Task { @MainActor in Log.add("background: piece refused, status \(answer?.statusCode ?? 0)") }
            return
        }
        // Now: the system deletes the file when this returns.
        let target = Self.folder.appending(path: piece.fileName)
        try? FileManager.default.removeItem(at: target)
        try? FileManager.default.moveItem(at: location, to: target)
        Task { @MainActor in Log.add("background: piece arrived") }
    }
}
