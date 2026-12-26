import XCTest
@testable import TawnyKit

final class FeedStageTests: XCTestCase {
    /// Between the bars: 100 to 770, the eye at about 400.
    private func winner(_ places: [(Int, Double, Double)], now: Int? = nil) -> Int? {
        FeedStage.winner(places.map { .init(id: $0.0, top: $0.1, bottom: $0.2) }, top: 100, bottom: 770, now: now)
    }

    func testTheOneNearestToTheEyePlays() {
        XCTAssertNil(winner([]))
        XCTAssertEqual(winner([(1, 120, 340), (2, 420, 640)]), 2)
        XCTAssertEqual(winner([(1, 250, 470), (2, 560, 780)]), 1)
        // Less than 60 % of it is there.
        XCTAssertNil(winner([(1, 650, 870)]))
        XCTAssertNil(winner([(1, -60, 160)]))
        // Taller than the room: it fills it, that is enough.
        XCTAssertEqual(winner([(1, -300, 900)]), 1)
    }

    func testItDoesNotFlickerBetweenTwo() {
        // The other one is a little nearer: the one that plays goes on.
        XCTAssertEqual(winner([(1, 180, 400), (2, 420, 640)], now: 1), 1)
        // Much nearer: it takes over.
        XCTAssertEqual(winner([(1, 100, 260), (2, 300, 520)], now: 1), 2)
        // On its way out: it goes on until under 40 %, unless another one is ready.
        XCTAssertEqual(winner([(1, 0, 200)], now: 1), 1)
        XCTAssertNil(winner([(1, -30, 170)], now: 1))
        XCTAssertEqual(winner([(1, 0, 200), (2, 500, 700)], now: 1), 2)
        // It is not there any more.
        XCTAssertNil(winner([], now: 1))
    }

    func testWhatIsMadeReady() {
        func post(_ id: Int, _ ext: String) -> Post {
            Post(id: id, createdAt: nil, ext: ext, size: 1, duration: nil, original: .init(url: nil, width: 1, height: 1), preview: nil, sample: nil, originalVideo: nil, mp4s: [], rating: .safe, tags: [:], score: 0,
                 favourites: 0, isFavourite: false, vote: 0, comments: 0, isDeleted: false, description: "", sources: [], pools: [], children: [], hasSample: true)
        }
        let posts = [post(9, "webm"), post(8, "png"), post(7, "webm"), post(6, "png"), post(5, "webm")]
        XCTAssertEqual(FeedStage.next(after: 7, in: posts, forward: true)?.id, 5)
        XCTAssertEqual(FeedStage.next(after: 7, in: posts, forward: false)?.id, 9)
        XCTAssertNil(FeedStage.next(after: 5, in: posts, forward: true))
        XCTAssertNil(FeedStage.next(after: 9, in: posts, forward: true, within: 1))
        XCTAssertNil(FeedStage.next(after: 1, in: posts, forward: true))
    }

    func testWhenNothingPlaysByItself() {
        XCTAssertTrue(Autoplay.always.allows(.init(isMobile: true)))
        XCTAssertFalse(Autoplay.wifi.allows(.init(isMobile: true)))
        XCTAssertTrue(Autoplay.wifi.allows(.init()))
        XCTAssertFalse(Autoplay.never.allows(.init()))
        for state in [Autoplay.State(systemAllows: false), .init(isCalm: true), .init(savesPower: true), .init(savesData: true), .init(isHot: true)] { XCTAssertFalse(Autoplay.always.allows(state)) }
    }
}

final class BarMotionTests: XCTestCase {
    func testBarsGoAndComeBack() {
        var bars = BarMotion()
        XCTAssertFalse(bars.moved(to: 8))
        XCTAssertTrue(bars.moved(to: 20))
        XCTAssertTrue(bars.isHidden)
        XCTAssertFalse(bars.moved(to: 400))
        // A little up is not enough, and down again starts anew.
        XCTAssertFalse(bars.moved(to: 380))
        XCTAssertFalse(bars.moved(to: 390))
        XCTAssertFalse(bars.moved(to: 370))
        XCTAssertTrue(bars.moved(to: 360))
        XCTAssertFalse(bars.isHidden)
    }

    func testAtTheTopTheyAreThere() {
        var bars = BarMotion()
        XCTAssertTrue(bars.moved(to: 20))
        XCTAssertTrue(bars.moved(to: 0))
        XCTAssertFalse(bars.isHidden)
        // Pulled down to refresh.
        XCTAssertFalse(bars.moved(to: -90))
        XCTAssertFalse(bars.moved(to: 0))
        XCTAssertFalse(bars.isHidden)
    }

    func testTheWall() {
        XCTAssertEqual(Wall.columns([1, 0.5, 1, 1]), [[0, 2], [1, 3]])
        let before = Wall.columns([1, 0.7, 1.5]), after = Wall.columns([1, 0.7, 1.5, 0.6, 1])
        for column in 0..<2 { XCTAssertEqual(Array(after[column].prefix(before[column].count)), before[column]) }
        XCTAssertEqual(Wall.columns([]), [[], []])
        XCTAssertEqual(Wall.tile(0.1), 0.56)
    }
}
