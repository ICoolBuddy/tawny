/// Bars go while one scrolls down and come back on the way up.
public struct BarMotion: Equatable, Sendable {
    public private(set) var isHidden = false
    private var turned = 0.0, last = 0.0
    static let goes = 12.0, comes = 24.0

    public init() {}

    /// `offset`: how far the list was scrolled from its top. True when the bars have to change.
    public mutating func moved(to offset: Double) -> Bool {
        let down = offset > last
        // Where the direction changed: from there it counts.
        if isHidden ? down : !down { turned = offset }
        last = offset
        let hides = offset <= 0 ? false : isHidden ? turned - offset < Self.comes : offset - turned > Self.goes
        guard hides != isHidden else { return false }
        isHidden = hides
        turned = offset
        return true
    }

    /// Another list, or the way to the top.
    public mutating func show() { isHidden = false; turned = last }
}

/// Which post stands in which column of the wall: always in the shorter one, so new posts below never move the old ones.
public enum Wall {
    public static func columns(_ aspects: [Double], count: Int = 2, gap: Double = 0.01) -> [[Int]] {
        var columns = [[Int]](repeating: [], count: max(1, count)), heights = [Double](repeating: 0, count: max(1, count))
        for (at, aspect) in aspects.enumerated() {
            let place = heights.indices.min { heights[$0] < heights[$1] } ?? 0
            columns[place].append(at)
            heights[place] += 1 / tile(aspect) + gap
        }
        return columns
    }
    /// Width by height of a tile: very long and very wide ones are cut.
    public static func tile(_ aspect: Double) -> Double { min(1.8, max(0.56, aspect)) }
}
