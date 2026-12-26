import XCTest
@testable import TawnyKit

final class QueueTests: XCTestCase {
    /// Always the same "chance".
    private struct Dice: RandomNumberGenerator {
        var state: UInt64 = 7
        mutating func next() -> UInt64 { state = state &* 6364136223846793005 &+ 1442695040888963407; return state }
    }

    func testInOrder() {
        XCTAssertNil(PlayQueue([]))
        var queue = PlayQueue([1, 2, 3], first: 2)!
        XCTAssertEqual(queue.current, 2)
        XCTAssertEqual(queue.upcoming, [3])
        XCTAssertEqual(queue.ended(), 3)
        XCTAssertEqual(queue.ended(), 1)
        XCTAssertEqual(queue.previous(), 3)
        queue.again = .one
        XCTAssertEqual(queue.ended(), 3)
        XCTAssertEqual(queue.next(), 1)
        queue.again = .off
        queue.go(to: 3)
        XCTAssertNil(queue.ended())
        XCTAssertEqual(queue.current, 3)
        // The button still goes on.
        XCTAssertEqual(queue.next(), 1)
        // Something that is not there any more: from the beginning.
        XCTAssertEqual(PlayQueue([4, 5], first: 9)?.current, 4)
    }

    func testShuffled() {
        var dice = Dice()
        let list = Array(1...20)
        var queue = PlayQueue(list, first: 5, shuffles: true, using: &dice)!
        XCTAssertEqual(queue.current, 5)
        XCTAssertNotEqual(queue.order, list)
        var heard = [queue.current]
        for _ in 1..<20 { heard.append(queue.ended()!) }
        XCTAssertEqual(Set(heard), Set(list), "one came twice before all were heard")
        XCTAssertEqual(queue.previous(), heard[18])
        queue.next()
        for _ in 0..<50 { let last = queue.current; if queue.ended() == last { XCTFail("the same one twice in a row") } }
        let now = queue.current
        queue.shuffle(false)
        XCTAssertEqual(queue.order, list)
        XCTAssertEqual(queue.current, now)
        queue.shuffle(true, using: &dice)
        XCTAssertEqual(queue.current, now)
        XCTAssertEqual(queue.upcoming.count, 19)
        var one = PlayQueue([8], shuffles: true)!
        XCTAssertEqual(one.ended(), 8)
    }

    func testChangedWhileItPlays() {
        var queue = PlayQueue([1, 2, 3, 4, 5], first: 2)!
        queue.move(5, before: 3)
        XCTAssertEqual(queue.upcoming, [5, 3, 4])
        queue.move(5, before: nil)
        XCTAssertEqual(queue.upcoming, [3, 4, 5])
        // What is over or on stays where it is.
        queue.move(1, before: 4)
        queue.move(4, before: 1)
        XCTAssertEqual(queue.order, [1, 2, 4, 3, 5])
        XCTAssertTrue(queue.change(to: [1, 3, 4, 6]))
        XCTAssertEqual(queue.current, 4)
        XCTAssertEqual(queue.upcoming, [6])
        XCTAssertFalse(queue.change(to: []))
        var dice = Dice()
        var mixed = PlayQueue([1, 2, 3], first: 1, shuffles: true, using: &dice)!
        XCTAssertTrue(mixed.change(to: [1, 2, 3, 4]))
        XCTAssertEqual(mixed.current, 1)
        XCTAssertEqual(mixed.upcoming.last, 4)
    }
}
