import XCTest
@testable import TawnyKit

final class PickingTests: XCTestCase {
    private let order = [50, 40, 30, 20, 10, 5]

    func testSlidingChoosesEverythingBetweenAndGoingBackUndoesIt() {
        var picking = Picking()
        picking.toggle(5)
        picking.begin(at: 1, in: order)
        picking.slide(to: 3, in: order)
        XCTAssertEqual(picking.ids, [40, 30, 20, 5])
        picking.slide(to: 0, in: order)
        XCTAssertEqual(picking.ids, [50, 40, 5])
        picking.end()
        XCTAssertFalse(picking.isSliding)
        XCTAssertEqual(picking.ids, [50, 40, 5])
    }

    func testBeginningOnAChosenOneTakesBack() {
        var picking = Picking()
        order.forEach { picking.toggle($0) }
        picking.begin(at: 2, in: order)
        picking.slide(to: 99, in: order)
        XCTAssertEqual(picking.ids, [50, 40])
    }

    func testNothingHappensOutsideTheList() {
        var picking = Picking()
        picking.begin(at: 7, in: order)
        picking.slide(to: 2, in: order)
        XCTAssertTrue(picking.ids.isEmpty)
        picking.toggle(40); picking.toggle(20)
        picking.keep(only: [20])
        XCTAssertEqual(picking.ids, [20])
    }

    func testTheGridKnowsWhatLiesAtAPoint() {
        // Cells of 100 x 125 with gaps of 3.
        let grid = GridPlaces(columns: 3, gap: 3, aspect: 0.8)
        XCTAssertEqual(grid.place(x: 5, y: 5, width: 306, count: 9), 0)
        XCTAssertEqual(grid.place(x: 210, y: 130, width: 306, count: 9), 5)
        XCTAssertEqual(grid.place(x: 400, y: -20, width: 306, count: 9), 2)
        XCTAssertEqual(grid.place(x: 5, y: 900, width: 306, count: 7), 6)
        XCTAssertNil(grid.place(x: 5, y: 5, width: 306, count: 0))
    }
}
