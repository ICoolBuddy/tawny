import Foundation

extension Post {
    /// For a list: a still picture as wide as the screen, never a whole GIF or a huge original for it.
    public func still(webp: Bool, for appetite: Appetite = .watch) -> URL? {
        let small = preview?.address(webp: webp)
        // Wide ones are large enough already, on the Watch.
        if let preview, preview.width >= appetite.enough, small != nil { return small }
        // Without a version for screens the site puts the original there: for a GIF that is up to 20 MB for one picture.
        if hasSample == false, kind == .gif || size > 1_500_000 { return small ?? sample?.address(webp: webp) }
        return sample?.address(webp: webp) ?? small ?? (kind == .picture ? original.url : nil)
    }

    /// There at once, and enough to see what it is.
    public func small(webp: Bool) -> URL? { preview?.address(webp: webp) }
}

extension Post.Picture {
    public func address(webp wanted: Bool) -> URL? { wanted ? webp ?? url : url }
}

/// How much a device loads before it is looked at. The Watch has little memory and a thin connection; the iPhone has neither.
public struct Appetite: Sendable {
    /// Width from which the preview of a post fills the screen.
    public var enough: Int
    /// Posts ahead: small and large pictures, when saving, on a fast connection, on another.
    var small: (Int, Int, Int), large: (Int, Int, Int)
    /// Behind, and large ones that come last.
    var behind: Int, largeBehind: Int, later: Int
    /// Posts a second from which nobody looks at them.
    public var flick: Double
    /// Bytes a second that count as fast.
    var fast: Double
    /// Posts left when the next page is asked for: fast, else.
    var left: (Int, Int)
    public var slots: Int, largeSlots: Int
    /// Drawn before they are seen: small, large.
    public var drawnSmall: Int, drawnLarge: Int

    public static let watch = Appetite(enough: 400, small: (3, 10, 6), large: (0, 3, 1), behind: 1, largeBehind: 0, later: 5, flick: 2, fast: 100_000, left: (12, 20), slots: 6, largeSlots: 3, drawnSmall: 3, drawnLarge: 2)
    public static let phone = Appetite(enough: .max, small: (6, 30, 15), large: (1, 8, 4), behind: 10, largeBehind: 3, later: 8, flick: 4, fast: 500_000, left: (40, 40), slots: 12, largeSlots: 6, drawnSmall: 10, drawnLarge: 5)
}

/// How the connection is. Unknown counts as slow: the Watch often goes through the iPhone's Bluetooth, and no app can see that.
public struct LinkState: Equatable, Sendable {
    public var bytesPerSecond: Double?
    /// Low Power Mode or Low Data Mode.
    public var isSaving: Bool
    public init(bytesPerSecond: Double? = nil, isSaving: Bool = false) { self.bytesPerSecond = bytesPerSecond; self.isSaving = isSaving }
    public func isFast(_ appetite: Appetite = .watch) -> Bool { !isSaving && (bytesPerSecond ?? 0) >= appetite.fast }
}

/// Learns the speed from what was really loaded, and forgets it after two minutes: people walk around.
public struct LinkMeter: Sendable {
    private var samples: [(at: Date, bytes: Int, seconds: Double)] = []
    public init() {}
    public mutating func add(bytes: Int, seconds: Double, at now: Date) {
        // Small files measure the waiting, not the speed.
        guard bytes >= 20_000, seconds > 0 else { return }
        samples.append((now, bytes, seconds))
        if samples.count > 12 { samples.removeFirst() }
    }
    public func speed(at now: Date) -> Double? {
        let recent = samples.filter { now.timeIntervalSince($0.at) < 120 }
        let seconds = recent.reduce(0) { $0 + $1.seconds }
        return seconds > 0 ? Double(recent.reduce(0) { $0 + $1.bytes }) / seconds : nil
    }
}

/// Which way and how fast a list moves, from the posts that are on screen.
public struct ScrollMeter: Sendable {
    public private(set) var visible: ClosedRange<Int>?
    public private(set) var isForward = true
    /// Posts a second.
    public private(set) var speed = 0.0
    private var last: (at: Date, index: Int)?
    public init() {}

    public mutating func see(_ indices: [Int], at now: Date) {
        guard let first = indices.min(), let end = indices.max() else { return }
        visible = first...end
        guard let before = last else { last = (now, first); return }
        guard first != before.index else { return }
        isForward = first > before.index
        // A list that has stood still starts slowly, however long it stood.
        speed = min(20, Double(abs(first - before.index)) / max(0.1, now.timeIntervalSince(before.at)))
        last = (now, first)
    }
    public mutating func rest() { speed = 0 }
}

public struct Want: Equatable, Sendable {
    public enum Rank: Int, Comparable, Sendable {
        case shownSmall, shownLarge, aheadSmall, aheadLarge, later
        public static func < (a: Rank, b: Rank) -> Bool { a.rawValue < b.rawValue }
    }
    public var url: URL
    public var rank: Rank
    public init(_ url: URL, _ rank: Rank) { self.url = url; self.rank = rank }
}

public enum LoadPlan {
    /// What to load before it is on screen, the most urgent first. The posts on screen ask for themselves.
    public static func ahead(_ posts: [Post], _ scroll: ScrollMeter, _ link: LinkState, webp: Bool, _ appetite: Appetite = .watch) -> [Want] {
        guard let visible = scroll.visible, !posts.isEmpty else { return [] }
        let flicks = scroll.speed > appetite.flick, isFast = link.isFast(appetite)
        let small = link.isSaving ? appetite.small.0 : isFast ? appetite.small.1 : appetite.small.2
        let large = flicks ? 0 : link.isSaving ? appetite.large.0 : isFast ? appetite.large.1 : appetite.large.2
        // While it flies, what comes first is over before it is loaded.
        let skip = flicks ? min(8, Int(scroll.speed)) : 0
        func at(_ distance: Int) -> Post? {
            let index = scroll.isForward ? visible.upperBound + distance : visible.lowerBound - distance
            return posts.indices.contains(index) ? posts[index] : nil
        }
        var wants: [Want] = [], seen: Set<URL> = []
        func want(_ url: URL?, _ rank: Want.Rank) { if let url, seen.insert(url).inserted { wants.append(Want(url, rank)) } }
        for distance in 1...small { want(at(distance + skip)?.small(webp: webp), .aheadSmall) }
        if large > 0 { for distance in 1...large { want(at(distance)?.still(webp: webp, for: appetite), .aheadLarge) } }
        // Turning round is common.
        if !link.isSaving {
            for distance in 0..<appetite.behind { want(at(-(visible.count + distance))?.small(webp: webp), .later) }
            if !flicks { for distance in 0..<appetite.largeBehind { want(at(-(visible.count + distance))?.still(webp: webp, for: appetite), .later) } }
        }
        if isFast, !flicks { for distance in (large + 1)...(large + appetite.later) { want(at(distance)?.still(webp: webp, for: appetite), .later) } }
        return wants
    }

    /// Time to ask the site for the next page.
    public static func needsMore(_ count: Int, _ scroll: ScrollMeter, _ link: LinkState, _ appetite: Appetite = .watch) -> Bool {
        guard let visible = scroll.visible else { return false }
        return count - 1 - visible.upperBound < max(link.isFast(appetite) ? appetite.left.0 : appetite.left.1, Int(scroll.speed * 4))
    }
}

/// The order of downloads. A small picture never waits for a large one, one address is loaded once, and what is on screen overtakes everything.
public struct LoadQueue: Sendable {
    private struct Job { var rank: Want.Rank, number: Int, isAsked: Bool, isPlanned: Bool }
    private var waiting: [URL: Job] = [:]
    private var running: [URL: Job] = [:]
    private var number = 0
    private let slots: Int, largeSlots: Int
    /// The site asked for less.
    public private(set) var restsUntil = Date.distantPast

    public init(slots: Int = 6, largeSlots: Int = 3) { self.slots = slots; self.largeSlots = largeSlots }

    /// Somebody waits for it.
    public mutating func ask(_ url: URL, _ rank: Want.Rank) {
        if var job = running[url] { job.isAsked = true; job.rank = min(job.rank, rank); running[url] = job; return }
        number += 1
        // The newest on screen is what the eye is on.
        waiting[url] = Job(rank: min(rank, waiting[url]?.rank ?? rank), number: -number, isAsked: true, isPlanned: waiting[url]?.isPlanned ?? false)
    }

    /// Nobody waits any more. Returns whether a running download may be stopped.
    public mutating func leave(_ url: URL) -> Bool {
        waiting[url]?.isAsked = false
        if let job = waiting[url], !job.isPlanned { waiting[url] = nil }
        guard var job = running[url] else { return false }
        job.isAsked = false
        running[url] = job
        return !job.isPlanned && Self.isLarge(job.rank)
    }

    /// Replaces what was to be loaded ahead. Returns the running large ones nobody needs now.
    public mutating func plan(_ wants: [Want]) -> [URL] {
        for (url, job) in waiting { if job.isAsked { waiting[url]?.isPlanned = false } else { waiting[url] = nil } }
        for url in running.keys { running[url]?.isPlanned = false }
        for (place, want) in wants.enumerated() {
            if running[want.url] != nil { running[want.url]?.isPlanned = true }
            else if waiting[want.url] != nil { waiting[want.url]?.isPlanned = true }
            else { waiting[want.url] = Job(rank: want.rank, number: place, isAsked: false, isPlanned: true) }
        }
        return running.filter { !$0.value.isAsked && !$0.value.isPlanned && Self.isLarge($0.value.rank) }.map(\.key)
    }

    /// What can begin now, if anything.
    public mutating func next(at now: Date = Date()) -> URL? {
        guard running.count < slots else { return nil }
        let large = running.values.filter { Self.isLarge($0.rank) }.count
        let best = waiting.filter { (large < largeSlots || !Self.isLarge($0.value.rank)) && ($0.value.isAsked || now >= restsUntil) }
            .min { ($0.value.rank, $0.value.number) < ($1.value.rank, $1.value.number) }
        guard let best else { return nil }
        waiting[best.key] = nil
        running[best.key] = best.value
        return best.key
    }

    public mutating func finished(_ url: URL) { running[url] = nil }
    public func isWanted(_ url: URL) -> Bool { [waiting[url], running[url]].contains { $0.map { $0.isAsked || $0.isPlanned } ?? false } }
    /// Too many requests: nothing is loaded ahead for a while.
    public mutating func rest(until date: Date) { restsUntil = max(restsUntil, date) }

    private static func isLarge(_ rank: Want.Rank) -> Bool { [.shownLarge, .aheadLarge, .later].contains(rank) }
}
