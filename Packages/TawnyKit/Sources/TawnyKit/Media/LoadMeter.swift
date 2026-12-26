import Foundation

/// How much of a file is here, for the bar. The app and the system load parts of the same file; every byte counts once, and what was shown never goes back.
public struct LoadMeter: Sendable {
    private var file = ""
    private var best = 0.0

    public init() {}

    /// `done`: from the beginning without a gap. `finished`: pieces that lie ready. `running`: pieces on their way, with what has come of each.
    public mutating func part(of file: String, done: Int64, total: Int64, finished: [Piece] = [], running: [(piece: Piece, received: Int64)] = []) -> Double {
        if file != self.file { self.file = file; best = 0 }
        guard total > 0 else { return best }
        var spans = [(Int64(0), done)]
        spans += finished.filter { $0.file == file && $0.total == total }.map { ($0.offset, $0.end) }
        spans += running.filter { $0.piece.file == file && $0.piece.total == total }.map { ($0.piece.offset, $0.piece.offset + min($0.piece.length, max(0, $0.received))) }
        var here: Int64 = 0, end: Int64 = 0
        for (from, to) in spans.sorted(by: { $0.0 < $1.0 }) where to > end { here += to - max(from, end); end = to }
        best = max(best, min(1, Double(here) / Double(total)))
        return best
    }

    /// The file has to be loaded from its beginning again: that is the only way back.
    public mutating func restart() { best = 0 }
}
