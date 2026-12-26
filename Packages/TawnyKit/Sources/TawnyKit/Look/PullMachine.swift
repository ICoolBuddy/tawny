import Foundation

/// Decides when a movement at the top of a list is a pull to refresh. watchOS has no such thing and reports finger and crown alike, so they are told apart by what they can do:
/// one crown turn stretches a list by about 27 points, a finger goes further. A finger counts by where it is and refreshes when it lets go. The crown's small stretches add up, also
/// over several turns, and refresh when the turn ends. Coasting to the top is never a pull. The numbers and rules were measured in Perch on the same Watch.
public struct PullMachine: Sendable {
    public enum Phase: Sendable { case moving, coasting, still }

    /// What the view has to do now.
    public struct Effects: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        /// Far enough: a tap on the wrist.
        public static let click = Effects(rawValue: 1)
        public static let refresh = Effects(rawValue: 2)
        /// Call `forget` in `patience` seconds, or not after all.
        public static let startClock = Effects(rawValue: 4)
        public static let stopClock = Effects(rawValue: 8)
    }

    /// Points of a whole pull, for the finger and for the crown.
    public static let whole = 36.0
    /// Right at the end a tremble would open and close it, with a tap each time.
    static let reopens = 0.85
    /// Beyond what the crown can do.
    static let onlyFinger = 40.0
    /// The stretched list is back within this time; no hand is that quick.
    static let springTime = 0.35
    /// Running into the top is not a pull: the list has to have been there for a moment.
    static let arrivalPause = 0.4
    /// Let go too early: what was pulled is forgotten after this.
    public static let patience = 2.0

    /// 0 to 1, to be drawn.
    public private(set) var progress = 0.0
    /// Letting go now refreshes.
    public private(set) var isReady = false

    private var last = 0.0
    private var crown = 0.0
    private var isMoving = false
    private var isCoasting = false
    private var isFinger = false
    private var peak = 0.0
    private var peakAt = -Double.infinity
    private var sprungAt: Double?
    /// It has refreshed: the list springing back is no new pull.
    private var isSpent = false
    private var beganAtTop = false
    private var isBelow = false
    private var arrivedAt = -Double.infinity
    private var isRefreshing = false

    public init() {}

    /// The list has moved: `stretch` is how far it is pulled below its top, negative when scrolled down.
    public mutating func moved(to stretch: Double, at now: Double) -> Effects {
        // The list dips a little below the top as it springs back. Only a real scroll counts as leaving.
        if stretch < -80 { isBelow = true; beganAtTop = false }
        if isBelow, stretch >= -4 { isBelow = false; arrivedAt = now }
        if isSpent {
            if stretch <= 0 { isSpent = false; last = 0 }
            return []
        }
        if isCoasting { last = stretch; return [] }

        var effects: Effects = []
        if isMoving, stretch > Self.onlyFinger, !isFinger {
            isFinger = true
            crown = 0
            effects.insert(.stopClock)
        }
        if isMoving, isFinger {
            last = stretch
            if !isRefreshing { effects.formUnion(show(max(0, stretch) / Self.whole)) }
            return effects
        }
        if stretch > 0 {
            let step = stretch - last
            // Without a phase only small steps count: tens of points at once are a fling whose phase has not arrived.
            if step > 0, !isRefreshing, isMoving ? beganAtTop : step <= 8 {
                // Sprung back between two clicks of one turn: what was gained before still counts.
                if let sprungAt, sprungAt - peakAt < Self.springTime { crown = max(crown, peak) }
                crown += step
                peak = crown
                peakAt = now
                sprungAt = nil
                if !isMoving { effects.insert(.startClock) }
            }
        } else if stretch < -80 { crown = 0 }
        // Turned back takes it off again, but only during a turn: the list springs back by itself after one.
        if isMoving, stretch < last, crown > 0, !isRefreshing {
            crown = max(0, crown + stretch - last)
            if stretch <= 2, sprungAt == nil { sprungAt = now }
        }
        last = stretch
        guard !isRefreshing else { return effects }
        if !isMoving, crown < Self.whole { progress = 0; return effects }
        if isMoving, !beganAtTop, crown == 0 {
            // Perhaps a finger, perhaps the crown running into the top: shown, but it does not refresh yet.
            progress = min(1, max(0, stretch - 20) / 20)
            return effects
        }
        effects.formUnion(show(crown / Self.whole))
        if isReady, !isMoving { effects.formUnion(fire()) }
        return effects
    }

    public mutating func changed(to phase: Phase, at now: Double) -> Effects {
        var effects: Effects = []
        let begins = phase == .moving && !isMoving
        if begins {
            beganAtTop = !isBelow && last >= -20 && now - arrivedAt > Self.arrivalPause
            isFinger = false
            peak = crown
            sprungAt = nil
        }
        if phase == .moving { effects.insert(.stopClock) } else if crown > 0 { effects.insert(.startClock) }
        if phase != .moving, isMoving, !isFinger, crown < peak, last > -4, let sprungAt, sprungAt - peakAt < Self.springTime {
            // It ended at the top quicker than a hand turns: that was the list springing back.
            crown = peak
            isReady = crown >= Self.whole
        }
        if phase != .moving { crown = min(crown, Self.whole) }
        isMoving = phase == .moving
        if phase != .moving, isReady { effects.formUnion(fire()) }
        isCoasting = phase == .coasting
        if isCoasting {
            isReady = false
            if beganAtTop, !isFinger, !isSpent {
                // What the crown has gathered waits for its next turn.
                progress = min(1, crown / Self.whole)
                if crown > 0 { effects.insert(.startClock) }
            } else if !isSpent {
                crown = 0
                progress = 0
            }
        }
        return effects
    }

    /// The list began or ended a refresh, whoever asked for it.
    public mutating func refreshing(_ on: Bool) -> Effects {
        isRefreshing = on
        crown = 0
        isReady = false
        progress = 0
        // `last` stays: from zero the list springing back would look like a new pull.
        isSpent = on && last > 0
        return .stopClock
    }

    /// The time is up.
    public mutating func forget() {
        guard !isRefreshing, !isSpent, !isMoving else { return }
        crown = 0
        progress = 0
    }

    private mutating func show(_ value: Double) -> Effects {
        let before = isReady
        if value >= 1 { isReady = true } else if value < Self.reopens { isReady = false }
        progress = isReady ? 1 : min(1, max(0, value))
        return isReady && !before ? .click : []
    }

    private mutating func fire() -> Effects {
        guard !isRefreshing, !isSpent else { return [] }
        isSpent = last > 0
        crown = 0
        last = 0
        isReady = false
        progress = 0
        return [.refresh, .stopClock]
    }
}
