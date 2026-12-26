import XCTest
@testable import TawnyKit

/// Movements as the Watch reports them, about 60 frames a second.
private struct Hand {
    var machine = PullMachine()
    var now = 100.0
    var seen: PullMachine.Effects = []
    var clicks = 0, refreshes = 0
    var at = 0.0

    private mutating func note(_ effects: PullMachine.Effects) {
        seen.formUnion(effects)
        if effects.contains(.click) { clicks += 1 }
        if effects.contains(.refresh) { refreshes += 1 }
    }
    mutating func phase(_ phase: PullMachine.Phase) { note(machine.changed(to: phase, at: now)) }
    mutating func move(_ stops: Double..., seconds: Double = 0.3) {
        for stop in stops {
            let from = at, frames = max(1, Int(seconds * 60))
            for frame in 1...frames {
                now += 1 / 60
                at = from + (stop - from) * Double(frame) / Double(frames)
                note(machine.moved(to: at, at: now))
            }
        }
    }
    mutating func rest(_ seconds: Double) { now += seconds }
    /// One turn of the crown at the top; the list springs back after it.
    mutating func turn(_ points: Double) {
        phase(.moving); move(points); phase(.coasting); move(0, seconds: 0.2); phase(.still)
    }
}

final class PullTests: XCTestCase {
    func testAFingerRefreshesWhenItLetsGo() {
        var hand = Hand()
        hand.phase(.moving)
        hand.move(60)
        XCTAssertEqual(hand.refreshes, 0)
        XCTAssertEqual(hand.machine.progress, 1)
        XCTAssertEqual(hand.clicks, 1)
        hand.phase(.coasting)
        XCTAssertEqual(hand.refreshes, 1)
        // The list springs back: no second one.
        _ = hand.machine.refreshing(true)
        hand.move(0); hand.phase(.still)
        _ = hand.machine.refreshing(false)
        hand.move(3, 0)
        XCTAssertEqual(hand.refreshes, 1)
        XCTAssertEqual(hand.machine.progress, 0)
    }

    func testAFingerCanThinkAgain() {
        var hand = Hand()
        hand.phase(.moving); hand.move(60, 12); hand.phase(.coasting); hand.move(0); hand.phase(.still)
        XCTAssertEqual(hand.refreshes, 0)
        XCTAssertEqual(hand.machine.progress, 0)
    }

    func testATrembleAtTheEndClicksOnce() {
        var hand = Hand()
        hand.phase(.moving); hand.move(60, 34, 37, 33, 38)
        XCTAssertEqual(hand.clicks, 1)
    }

    func testCrownTurnsAddUp() {
        var hand = Hand()
        hand.turn(20)
        XCTAssertEqual(hand.refreshes, 0)
        XCTAssertGreaterThan(hand.machine.progress, 0.4)
        XCTAssertTrue(hand.seen.contains(.startClock))
        hand.rest(0.3)
        hand.turn(20)
        XCTAssertEqual(hand.refreshes, 1)
        XCTAssertEqual(hand.clicks, 1)
    }

    func testHalfAPullIsForgotten() {
        var hand = Hand()
        hand.turn(20)
        hand.rest(PullMachine.patience)
        hand.machine.forget()
        XCTAssertEqual(hand.machine.progress, 0)
        hand.turn(20)
        XCTAssertEqual(hand.refreshes, 0)
    }

    func testTurningBackTakesItOff() {
        var hand = Hand()
        // Slowly, as a hand does it: not the list springing back.
        hand.phase(.moving); hand.move(26, seconds: 0.5); hand.move(4, seconds: 0.8); hand.phase(.still)
        hand.turn(20)
        XCTAssertEqual(hand.refreshes, 0)
    }

    func testRunningIntoTheTopDoesNotRefresh() {
        var hand = Hand()
        hand.at = -900
        hand.phase(.moving); hand.move(-900, 27, 0); hand.phase(.coasting); hand.phase(.still)
        XCTAssertEqual(hand.refreshes, 0)
        // Straight on, without a pause at the top.
        hand.phase(.moving); hand.move(27); hand.phase(.coasting); hand.move(0); hand.phase(.still)
        XCTAssertEqual(hand.refreshes, 0)
        // After a moment it is a pull.
        hand.rest(1)
        hand.turn(25); hand.rest(0.2); hand.turn(25)
        XCTAssertEqual(hand.refreshes, 1)
    }

    func testAFlickToTheTopDoesNotRefresh() {
        var hand = Hand()
        hand.at = -900
        hand.phase(.moving); hand.move(-600); hand.phase(.coasting); hand.move(55, 0); hand.phase(.still)
        XCTAssertEqual(hand.refreshes, 0)
        XCTAssertEqual(hand.machine.progress, 0)
    }

    func testAFingerFromFurtherDownCanPull() {
        var hand = Hand()
        hand.at = -100
        hand.phase(.moving); hand.move(-100, 70); hand.phase(.coasting)
        XCTAssertEqual(hand.refreshes, 1)
    }

    func testNothingStartsWhileItRefreshes() {
        var hand = Hand()
        _ = hand.machine.refreshing(true)
        hand.phase(.moving); hand.move(70); hand.phase(.coasting); hand.move(0); hand.phase(.still)
        XCTAssertEqual(hand.refreshes, 0)
        _ = hand.machine.refreshing(false)
        hand.rest(1)
        hand.phase(.moving); hand.move(70); hand.phase(.coasting)
        XCTAssertEqual(hand.refreshes, 1)
    }
}

final class AccountTests: XCTestCase {
    private let ann = Login(name: "Ann", key: "1"), bob = Login(name: "bob", key: "2")

    func testNobodyIsThereTwice() {
        var book = AccountBook([ann])
        book.add(Login(name: "ANN", key: "new"))
        XCTAssertEqual(book.logins.map(\.key), ["new"])
        XCTAssertEqual(book.current?.key, "new")
    }

    func testRemovingTheOneThatIsOn() {
        var book = AccountBook([ann, bob], active: "bob")
        XCTAssertEqual(book.current, bob)
        book.remove("bob")
        XCTAssertEqual(book.current, ann)
        book.remove("ann")
        XCTAssertNil(book.current)
        XCTAssertTrue(book.isEmpty)
    }

    func testTheWatchKeepsItsOwnChoice() {
        var watch = AccountBook([ann, bob], active: "bob")
        watch.take(AccountBook([ann, bob], active: "ann"))
        XCTAssertEqual(watch.active, "bob")
        watch.take(AccountBook([ann], active: "ann"))
        XCTAssertEqual(watch.active, "ann")
        var new = AccountBook()
        new.take(AccountBook([ann, bob], active: "bob"))
        XCTAssertEqual(new.active, "bob")
    }

    func testSavedAndReadAgain() throws {
        let book = AccountBook([ann, bob], active: "Bob")
        XCTAssertEqual(try JSONDecoder().decode(AccountBook.self, from: JSONEncoder().encode(book)), book)
        XCTAssertEqual(AccountBook([ann], active: "gone").active, "ann")
    }
}
