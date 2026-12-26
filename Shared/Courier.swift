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
        // The feed needs the connection, too.
        configuration.httpMaximumConnectionsPerHost = 2
        configuration.sessionSendsLaunchEvents = true
        // The files are public: nothing of the login goes along.
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpAdditionalHeaders = ["User-Agent": Site.agent]
        return URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }()

    /// Not on screen with the wrist up. Also right after a start in the background.
    var isAway = true
    private var isOrdering = false
    private var next: [Job]?
    private var eventsEnded = false
    private var watched: [String: (piece: Piece, received: Int64, since: Date)] = [:]

    /// Asks the system for everything that is missing. Best while the app is on screen: what is asked for in the background waits until the system finds it convenient, often until the Watch charges
    /// (`isDiscretionary` in Apple's documentation); what was asked for on screen goes on at once, also after the app is left.
    func order(_ jobs: [Job]) {
        guard !jobs.isEmpty else { return }
        guard !isOrdering else { next = jobs; return }
        isOrdering = true
        let finished = DispatchSemaphore(value: 0)
        ProcessInfo.processInfo.performExpiringActivity(withReason: "Downloads go on") { expired in
            // Called a second time, on another thread, when the time is up early.
            if expired { finished.signal() } else { _ = finished.wait(timeout: .now() + 10) }
        }
        Task {
            var have = Self.pieces() + (await running()).map(\.piece), count = 0
            for job in jobs {
                let new = Piece.missing(of: job.file, from: job.done, total: job.total, have: have, size: max(Self.pieceBytes, (job.total - job.done) / Self.mostPieces + 1))
                for piece in new {
                    var request = URLRequest(url: job.url)
                    request.setValue("bytes=\(piece.offset)-\(piece.end - 1)", forHTTPHeaderField: "Range")
                    let task = session.downloadTask(with: request)
                    task.taskDescription = piece.fileName
                    task.countOfBytesClientExpectsToReceive = piece.length
                    task.resume()
                }
                have += new
                count += new.count
            }
            if count > 0 { Log.add("system: \(count) pieces asked for, \(isAway ? "away" : "on screen")") }
            isOrdering = false
            finished.signal()
            if let next { self.next = nil; order(next) }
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

    /// Everything the system has been asked for, and what of it has come.
    func loading() async -> [(piece: Piece, received: Int64)] { await running().map { ($0.piece, $0.task.countOfBytesReceived) } }

    /// What the system is loading of the file while it gets on with the piece at `place`; nil when the app should load there by itself. The system's loads are left alone: begun again in the background they would have to wait.
    func progress(of file: String, at place: Int64, total: Int64) async -> [(piece: Piece, received: Int64)]? {
        let all = await running().filter { $0.piece.file == file }
        for old in all where old.piece.total != total || old.piece.end <= place { old.task.cancel() }
        guard let now = all.first(where: { $0.piece.total == total && $0.piece.covers(place) }) else { return nil }
        let received = now.task.countOfBytesReceived
        if watched[file]?.piece != now.piece || watched[file]?.received != received { watched[file] = (now.piece, received, Date()) }
        let quiet = watched[file].map { Date().timeIntervalSince($0.since) } ?? 0
        guard quiet < (received > 0 ? 15 : 5) else { return nil }
        return all.filter { $0.piece.total == total }.map { ($0.piece, $0.task.countOfBytesReceived) }
    }

    /// Where the system's pieces of the file begin, arrived or on their way.
    func begun(_ file: String, total: Int64) async -> [Int64] {
        (Self.pieces() + (await running()).map(\.piece)).filter { $0.file == file && $0.total == total }.map(\.offset)
    }

    /// `id` is the number every file name of a post begins with.
    func cancel(_ id: String) {
        Task { for (task, piece) in await running() where piece.file.hasPrefix(id + "-") { task.cancel() } }
    }

    /// The session has to exist to hear of finished pieces.
    func wake() async {
        _ = session
        // watchOS ends the app when this takes longer than 15 seconds, its start included (crash reports of 2026-12-26). What is not put together by then waits as a file.
        for _ in 0..<20 where !eventsEnded { try? await Task.sleep(for: .milliseconds(200)) }
        eventsEnded = false
        await Library.shared.finishArrived()
    }

    /// When a piece really came: the only way to know whether the system loads while nobody looks.
    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        guard let last = metrics.transactionMetrics.last, let start = last.requestStartDate, let end = last.responseEndDate else { return }
        let asked = metrics.taskInterval.start, bytes = task.countOfBytesReceived
        Task { @MainActor in
            func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .standard) }
            Log.add("system: \(bytes / 1_000_000) MB, asked \(time(asked)), loaded \(time(start)) to \(time(end))\(self.isAway ? ", away" : "")")
        }
    }

    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) { Task { @MainActor in self.eventsEnded = true } }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let piece = downloadTask.taskDescription.flatMap({ Piece(fileName: $0) }) else { return }
        let answer = downloadTask.response as? HTTPURLResponse
        let size = ((try? FileManager.default.attributesOfItem(atPath: location.path))?[.size] as? NSNumber)?.int64Value ?? 0
        let range = ContentRange(answer?.value(forHTTPHeaderField: "Content-Range"))
        // The system pauses and goes on by itself: what counts is which bytes are here, not what the last answer was about.
        guard answer?.statusCode == 206, let range, range.total == piece.total, let held = range.held(asked: piece.offset..<piece.end, got: size) else {
            let what = range.map { "\($0.start)+\($0.count)/\($0.total)" } ?? "no range"
            Task { @MainActor in Log.add("background: piece refused, status \(answer?.statusCode ?? 0), \(what), \(size) bytes for \(piece.offset)+\(piece.length)/\(piece.total)") }
            return
        }
        // Now: the system deletes the file when this returns.
        let target = Self.folder.appending(path: Piece(file: piece.file, offset: held.lowerBound, length: held.upperBound - held.lowerBound, total: piece.total).fileName)
        try? FileManager.default.removeItem(at: target)
        try? FileManager.default.moveItem(at: location, to: target)
        let isRest = range.start != held.lowerBound
        Task { @MainActor in Log.add("background: piece arrived\(isRest ? ", in parts" : "")") }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error = error as NSError?, error.code != NSURLErrorCancelled else { return }
        Task { @MainActor in Log.add("background: \(error.domain) \(error.code)") }
    }
}
