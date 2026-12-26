import Foundation

/// How a file is loaded while somebody waits for it: pieces about as large as what arrives in two seconds. Small ones spend their time asking, large ones lose much when the wrist goes down.
/// Several at once only where the connection has shown that it carries them: through the iPhone's Bluetooth none of three would be finished in time.
public struct Steps: Sendable {
    static let least: Int64 = 256 * 1024, most: Int64 = 4 * 1_048_576
    static let fast = 250_000.0
    private var size: Int64 = 512 * 1024
    /// Bytes a second, of the last round.
    private var speed = 0.0
    public init() {}

    /// The next pieces after `done`; without a known length one, to learn it. `taken` are the places where somebody else has begun already.
    public func next(done: Int64, total: Int64, count: Int, taken: [Int64] = []) -> [Range<Int64>] {
        guard total > 0 else { return [done..<(done + size)] }
        let end = min(total, taken.filter { $0 > done }.min() ?? total)
        return (0..<Int64(speed < Self.fast ? 1 : max(1, count))).compactMap { number in
            let start = done + number * size
            return start < end ? start..<min(end, start + size) : nil
        }
    }

    public mutating func loaded(_ bytes: Int64, in seconds: Double, count: Int) {
        guard bytes > 0, seconds > 0 else { return }
        speed = Double(bytes) / seconds
        let wanted = Int64(Double(bytes) / seconds * 2 / Double(max(1, count)))
        // Not from one end to the other for one lucky answer.
        size = min(Self.most, max(Self.least, min(size * 2, max(size / 2, wanted))))
    }

    /// After a break one at a time again, until it runs.
    public mutating func broke() { size = max(Self.least, size / 2); speed = 0 }
}
