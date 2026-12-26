import Foundation

/// Which video of a list plays by itself: one at a time, the one the eye is on.
public enum FeedStage {
    /// Where a video is on the screen, from the top.
    public struct Place: Equatable, Sendable {
        public var id: Int, top: Double, bottom: Double
        public init(id: Int, top: Double, bottom: Double) { self.id = id; self.top = top; self.bottom = bottom }
        var middle: Double { (top + bottom) / 2 }
    }

    /// From here on it may begin, and below this it stops: parts of the video, or of the room.
    static let begins = 0.6, stops = 0.4
    /// The eye rests a little above the middle.
    static let line = 0.45
    /// Another one takes over only when it is nearer by this much: nothing flickers between two.
    static let lead = 60.0

    /// `top` and `bottom` are the room between the bars. Nil: nothing plays.
    public static func winner(_ places: [Place], top: Double, bottom: Double, now: Int?) -> Int? {
        let room = bottom - top, eye = top + room * line
        guard room > 0 else { return nil }
        func share(_ place: Place) -> Double { Self.share(place, top, bottom) }
        func distance(_ place: Place) -> Double { abs(place.middle - eye) }
        let able = places.filter { share($0) >= begins }
        let best = able.min { distance($0) < distance($1) }
        guard let now, let playing = places.first(where: { $0.id == now }), share(playing) >= stops else { return best?.id }
        guard let best, best.id != now else { return now }
        return able.contains(playing) && distance(best) + lead > distance(playing) ? now : best.id
    }

    private static func share(_ place: Place, _ top: Double, _ bottom: Double) -> Double {
        let seen = max(0, min(place.bottom, bottom) - max(place.top, top)), height = place.bottom - place.top
        return height > 0 && bottom > top ? max(seen / height, seen / (bottom - top)) : 0
    }

    /// One that plays may go on, whatever comes next.
    public static func goesOn(_ place: Place, top: Double, bottom: Double) -> Bool { share(place, top, bottom) >= stops }

    /// The video to make ready: the next one in the direction of scrolling, if it is not far.
    public static func next(after id: Int, in posts: [Post], forward: Bool, within: Int = 6) -> Post? {
        guard let at = posts.firstIndex(where: { $0.id == id }) else { return nil }
        let ahead = forward ? Array(posts[(at + 1)...].prefix(within)) : posts[..<at].suffix(within).reversed()
        return ahead.first { $0.kind == .video }
    }
}

/// Whether videos begin by themselves.
public enum Autoplay: String, CaseIterable, Sendable {
    case always, wifi, never

    public struct State: Equatable, Sendable {
        /// The iPhone's own setting for it, Reduce Motion, Low Power Mode, Low Data Mode, too hot.
        public var systemAllows: Bool, isCalm: Bool, savesPower: Bool, savesData: Bool, isHot: Bool
        public var isMobile: Bool
        public init(systemAllows: Bool = true, isCalm: Bool = false, savesPower: Bool = false, savesData: Bool = false, isHot: Bool = false, isMobile: Bool = false) {
            self.systemAllows = systemAllows; self.isCalm = isCalm; self.savesPower = savesPower; self.savesData = savesData; self.isHot = isHot; self.isMobile = isMobile
        }
    }

    public func allows(_ state: State) -> Bool {
        guard state.systemAllows, !state.isCalm, !state.savesPower, !state.savesData, !state.isHot else { return false }
        return self == .always || self == .wifi && !state.isMobile
    }
}
