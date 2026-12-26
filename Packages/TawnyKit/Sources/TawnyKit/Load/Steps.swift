import Foundation

/// How a file is loaded while somebody waits for it: several pieces at once, each about as large as what arrives in two seconds. Small ones spend their time asking, large ones lose much with a break.
public struct Steps: Sendable {
    static let least: Int64 = 512 * 1024, most: Int64 = 4 * 1_048_576
    private var size: Int64 = 1_048_576
    public init() {}

    /// The next pieces after `done`; without a known length one, to learn it. `taken` are the places where somebody else has begun already.
    public func next(done: Int64, total: Int64, count: Int, taken: [Int64] = []) -> [Range<Int64>] {
        guard total > 0 else { return [done..<(done + size)] }
        let end = min(total, taken.filter { $0 > done }.min() ?? total)
        return (0..<Int64(max(1, count))).compactMap { number in
            let start = done + number * size
            return start < end ? start..<min(end, start + size) : nil
        }
    }

    public mutating func loaded(_ bytes: Int64, in seconds: Double, count: Int) {
        guard bytes > 0, seconds > 0 else { return }
        let wanted = Int64(Double(bytes) / seconds * 2 / Double(max(1, count)))
        // Not from one end to the other for one lucky answer.
        size = min(Self.most, max(Self.least, min(size * 2, max(size / 2, wanted))))
    }

    public mutating func broke() { size = max(Self.least, size / 2) }
}
