/// Looking for a place in a video with the finger: across moves, and the higher the finger goes, the finer.
public struct Scrub: Equatable, Sendable {
    public private(set) var place: Double
    private var last: Double

    /// `place` from 0 to 1, `x` where the finger is.
    public init(place: Double, x: Double) { self.place = min(1, max(0, place)); last = x }

    /// `up`: how far the finger is above the bar.
    public static func speed(up: Double) -> Double { up < 60 ? 1 : up < 120 ? 0.5 : 0.25 }

    public mutating func moved(to x: Double, up: Double, width: Double) {
        guard width > 0 else { return }
        place = min(1, max(0, place + (x - last) / width * Self.speed(up: up)))
        last = x
    }
}

/// Two taps on one side jump; more of them within a moment add up.
public struct Jumps: Equatable, Sendable {
    public private(set) var total = 0
    private var last = 0.0
    public init() {}

    /// What the sign says after this one: 10, 20, 30, or anew for the other side.
    public mutating func add(_ by: Int, at time: Double) -> Int {
        total = time - last < 0.9 && (total > 0) == (by > 0) ? total + by : by
        last = time
        return total
    }
}
