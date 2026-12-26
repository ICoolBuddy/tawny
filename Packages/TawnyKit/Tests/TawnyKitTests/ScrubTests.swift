import XCTest
@testable import TawnyKit

final class ScrubTests: XCTestCase {
    func testTheHigherTheFiner() {
        var scrub = Scrub(place: 0.5, x: 100)
        scrub.moved(to: 200, up: 0, width: 400)
        XCTAssertEqual(scrub.place, 0.75, accuracy: 0.001)
        scrub.moved(to: 100, up: 80, width: 400)
        XCTAssertEqual(scrub.place, 0.625, accuracy: 0.001)
        // Going up alone moves nothing.
        scrub.moved(to: 100, up: 300, width: 400)
        XCTAssertEqual(scrub.place, 0.625, accuracy: 0.001)
        scrub.moved(to: 900, up: 0, width: 400)
        XCTAssertEqual(scrub.place, 1)
    }

    func testTapsAddUp() {
        var jumps = Jumps()
        XCTAssertEqual(jumps.add(10, at: 100), 10)
        XCTAssertEqual(jumps.add(10, at: 100.5), 20)
        XCTAssertEqual(jumps.add(10, at: 101), 30)
        XCTAssertEqual(jumps.add(-10, at: 101.3), -10)
        XCTAssertEqual(jumps.add(-10, at: 105), -10)
    }
}
