import XCTest
@testable import TawnyKit

final class LoadTests: XCTestCase {
    private func post(_ id: Int, _ ext: String = "png", sample: Bool = true, width: Int = 256, size: Int = 900_000) -> Post {
        func picture(_ name: String, _ width: Int) -> Post.Picture {
            Post.Picture(url: URL(string: "https://example.org/\(name)\(id).jpg"), width: width, height: 300, webp: URL(string: "https://example.org/\(name)\(id).webp"))
        }
        return Post(id: id, ext: ext, size: size, original: Post.Picture(url: URL(string: "https://example.org/o\(id).\(ext)"), width: 3000, height: 2000), preview: picture("p", width), sample: picture("s", 850),
                    mp4s: [], rating: .safe, tags: [:], score: 0, favourites: 0, isFavourite: false, vote: 0, comments: 0, isDeleted: false, description: "", sources: [], pools: [], children: [], hasSample: sample)
    }
    private func names(_ wants: [Want], _ rank: Want.Rank) -> [String] { wants.filter { $0.rank == rank }.map { $0.url.deletingPathExtension().lastPathComponent } }
    private func at(_ second: Double) -> Date { Date(timeIntervalSinceReferenceDate: second) }
    private let fast = LinkState(bytesPerSecond: 500_000), slow = LinkState()

    func testNoListLoadsAWholeGIF() {
        XCTAssertEqual(post(1, "gif", sample: false).still(webp: false)?.lastPathComponent, "p1.jpg")
        XCTAssertEqual(post(1, sample: false, size: 9_000_000).still(webp: false)?.lastPathComponent, "p1.jpg")
        XCTAssertEqual(post(1, sample: false).still(webp: false)?.lastPathComponent, "s1.jpg")
        XCTAssertEqual(post(1).still(webp: true)?.lastPathComponent, "s1.webp")
        XCTAssertEqual(post(1, width: 455).still(webp: false)?.lastPathComponent, "p1.jpg")
    }

    func testAheadGoesWhereTheReaderGoes() {
        let posts = (0..<40).map { post($0) }
        var scroll = ScrollMeter()
        XCTAssertEqual(LoadPlan.ahead(posts, scroll, fast, webp: false), [])
        scroll.see([0, 1], at: at(0))
        let start = LoadPlan.ahead(posts, scroll, fast, webp: false)
        XCTAssertEqual(names(start, .aheadSmall), (2...11).map { "p\($0)" })
        XCTAssertEqual(names(start, .aheadLarge), ["s2", "s3", "s4"])
        XCTAssertEqual(start.first?.rank, .aheadSmall)
        XCTAssertEqual(names(LoadPlan.ahead(posts, scroll, slow, webp: false), .aheadSmall).count, 6)
        XCTAssertEqual(names(LoadPlan.ahead(posts, scroll, slow, webp: false), .aheadLarge), ["s2"])
        XCTAssertEqual(LoadPlan.ahead(posts, scroll, LinkState(bytesPerSecond: 500_000, isSaving: true), webp: false).map(\.rank), [.aheadSmall, .aheadSmall, .aheadSmall])
        scroll.see([20], at: at(60))
        scroll.see([19], at: at(63))
        XCTAssertFalse(scroll.isForward)
        XCTAssertEqual(names(LoadPlan.ahead(posts, scroll, fast, webp: false), .aheadLarge), ["s18", "s17", "s16"])
    }

    func testTheIPhoneLoadsMore() {
        let posts = (0..<100).map { post($0) }
        var scroll = ScrollMeter()
        scroll.see([40, 41], at: at(0))
        let quick = LinkState(bytesPerSecond: 3_000_000), wants = LoadPlan.ahead(posts, scroll, quick, webp: false, .phone)
        XCTAssertEqual(names(wants, .aheadSmall), (42...71).map { "p\($0)" })
        XCTAssertEqual(names(wants, .aheadLarge), (42...49).map { "s\($0)" })
        XCTAssertTrue(names(wants, .later).contains("p30"))
        // Two posts a second is reading there, not flying.
        scroll.see([43], at: at(1))
        XCTAssertEqual(names(LoadPlan.ahead(posts, scroll, quick, webp: false, .phone), .aheadLarge).count, 8)
        XCTAssertTrue(LoadPlan.needsMore(80, scroll, quick, .phone))
        XCTAssertFalse(LoadPlan.needsMore(100, scroll, quick, .phone))
    }

    func testAWidePreviewIsEnoughOnTheWatchOnly() {
        var wide = post(1)
        wide.preview?.width = 455
        XCTAssertEqual(wide.still(webp: false)?.lastPathComponent, wide.small(webp: false)?.lastPathComponent)
        XCTAssertEqual(wide.still(webp: false, for: .phone), wide.sample?.address(webp: false))
    }

    func testAFlickLoadsNothingLarge() {
        let posts = (0..<60).map { post($0) }
        var scroll = ScrollMeter()
        scroll.see([0], at: at(0))
        scroll.see([5], at: at(1))
        let wants = LoadPlan.ahead(posts, scroll, fast, webp: false)
        XCTAssertTrue(names(wants, .aheadLarge).isEmpty)
        XCTAssertEqual(names(wants, .aheadSmall).first, "p11")
        scroll.rest()
        XCTAssertEqual(names(LoadPlan.ahead(posts, scroll, fast, webp: false), .aheadLarge).count, 3)
        // At the end there is nothing ahead, and no crash.
        scroll.see([59], at: at(9))
        XCTAssertEqual(names(LoadPlan.ahead(posts, scroll, fast, webp: false), .aheadSmall), [])
    }

    func testWhenTheNextPageIsAskedFor() {
        var scroll = ScrollMeter()
        XCTAssertFalse(LoadPlan.needsMore(40, scroll, fast))
        scroll.see([10], at: at(0))
        XCTAssertFalse(LoadPlan.needsMore(40, scroll, fast))
        scroll.see([28], at: at(60))
        XCTAssertTrue(LoadPlan.needsMore(40, scroll, fast))
        scroll.see([20], at: at(120))
        XCTAssertFalse(LoadPlan.needsMore(40, scroll, fast))
        XCTAssertTrue(LoadPlan.needsMore(40, scroll, slow))
    }

    func testTheSpeedIsLearnedAndForgotten() {
        var meter = LinkMeter()
        XCTAssertNil(meter.speed(at: at(0)))
        meter.add(bytes: 5_000, seconds: 1, at: at(0))
        XCTAssertNil(meter.speed(at: at(0)))
        meter.add(bytes: 300_000, seconds: 1, at: at(0))
        meter.add(bytes: 100_000, seconds: 1, at: at(1))
        XCTAssertEqual(meter.speed(at: at(2)), 200_000)
        XCTAssertNil(meter.speed(at: at(300)))
    }

    private func url(_ name: String) -> URL { URL(string: "https://example.org/\(name)")! }

    func testSmallPicturesNeverWaitForLargeOnes() {
        var queue = LoadQueue(slots: 3, largeSlots: 2)
        for name in ["a", "b", "c"] { queue.ask(url(name), .shownLarge) }
        XCTAssertNotNil(queue.next())
        XCTAssertNotNil(queue.next())
        XCTAssertNil(queue.next())
        _ = queue.plan([Want(url("p"), .aheadSmall)])
        XCTAssertEqual(queue.next(), url("p"))
        queue.finished(url("p"))
        queue.ask(url("now"), .shownSmall)
        XCTAssertEqual(queue.next(), url("now"))
    }

    func testOneAddressIsLoadedOnce() {
        var queue = LoadQueue()
        _ = queue.plan([Want(url("a"), .aheadLarge), Want(url("b"), .aheadSmall)])
        queue.ask(url("a"), .shownLarge)
        XCTAssertEqual(queue.next(), url("a"))
        queue.ask(url("a"), .shownLarge)
        XCTAssertEqual(queue.next(), url("b"))
        XCTAssertNil(queue.next())
    }

    func testWhatIsScrolledPast() {
        var queue = LoadQueue()
        queue.ask(url("small"), .shownSmall)
        queue.ask(url("large"), .shownLarge)
        queue.ask(url("waiting"), .shownLarge)
        _ = queue.next(); _ = queue.next()
        // A small one is finished all the same, it is needed on the way back.
        XCTAssertFalse(queue.leave(url("small")))
        let running = queue.isWanted(url("large")) && !queue.isWanted(url("none"))
        XCTAssertTrue(running)
        XCTAssertEqual(queue.leave(url("waiting")), true)
        XCTAssertFalse(queue.leave(url("large")))
        XCTAssertNil(queue.next())
        // Planned and overtaken by another plan: the running large one can stop.
        _ = queue.plan([Want(url("x"), .aheadLarge)])
        XCTAssertEqual(queue.next(), url("x"))
        XCTAssertTrue(queue.plan([]).contains(url("x")))
    }

    func testARestIsOnlyForWhatNobodyWaitsFor() {
        var queue = LoadQueue()
        queue.rest(until: at(30))
        _ = queue.plan([Want(url("later"), .aheadSmall)])
        XCTAssertNil(queue.next(at: at(0)))
        queue.ask(url("now"), .shownSmall)
        XCTAssertEqual(queue.next(at: at(0)), url("now"))
        XCTAssertEqual(queue.next(at: at(31)), url("later"))
    }

    func testTheCacheDropsWhatWasNotUsed() throws {
        var index = CacheIndex()
        for n in 0..<10 { index.add("p\(n)", bytes: 100, pool: .pictures, at: at(Double(n))) }
        index.add("film", bytes: 500, pool: .motion, at: at(0))
        index.use("p0", at: at(99))
        let roomy: Int64 = 9_000_000_000
        XCTAssertEqual(index.evict(total: 3_400, free: roomy), [])
        // Pictures may have 900 of 3000; they go down to 810.
        XCTAssertEqual(index.evict(total: 3_000, free: roomy, pinned: ["p1"]), ["p2", "p3"])
        XCTAssertEqual(index.bytes(in: .pictures), 800)
        XCTAssertEqual(index.bytes, 1_300)
        XCTAssertEqual(try JSONDecoder().decode(CacheIndex.self, from: JSONEncoder().encode(index)), index)
        // The Watch is nearly full: only what is in use stays.
        XCTAssertEqual(Set(index.evict(total: 3_000, free: 0, pinned: ["film"])), Set(["p0", "p1", "p4", "p5", "p6", "p7", "p8", "p9"]))
        XCTAssertEqual(index.bytes, 500)
        index.add("film", bytes: 20, pool: .motion, at: at(1))
        XCTAssertEqual(index.bytes, 20)
    }
}
