import XCTest
@testable import TawnyKit

final class HandoverTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private func time(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }
    private func post(_ id: Int, heart: Bool = false) -> Post {
        Post(id: id, createdAt: nil, ext: "png", size: 1000, duration: nil, original: .init(url: URL(string: "https://example.org/\(id).png"), width: 10, height: 10), preview: nil, sample: nil, originalVideo: nil, mp4s: [],
             rating: .safe, tags: [:], score: 0, favourites: 0, isFavourite: heart, vote: 0, comments: 0, isDeleted: false, description: "", sources: [], pools: [], children: [], hasSample: true)
    }
    private func again<T: Codable>(_ value: T) throws -> T { try JSONDecoder().decode(T.self, from: JSONEncoder().encode(value)) }

    func testWhatIsWantedArrives() throws {
        var list = Handover(), inbox = Inbox(), shelf = Shelf()
        list.want([post(3, heart: true), post(1)], at: start)
        XCTAssertEqual(list.wishes[3]?.post.isFavourite, false)
        XCTAssertEqual(WatchState(3, list, nil, isDelivered: false), .queued)
        XCTAssertEqual(WatchState(3, list, nil, isDelivered: true), .sent)
        XCTAssertTrue(inbox.read(try again(list), into: &shelf, at: time(5)))
        XCTAssertEqual(shelf.alone, [3, 1])
        XCTAssertEqual(shelf.waiting.map(\.id), [3, 1])
        // Twice does no harm.
        XCTAssertFalse(inbox.read(list, into: &shelf, at: time(6)))
        shelf.change(3) { $0.file = "3.png"; $0.stage = .done }
        let report = try again(inbox.report(shelf, progress: [1: 0.624], free: 5000, at: time(9)))
        XCTAssertEqual(report.states, [3: .here, 1: .loading(0.62)])
        XCTAssertEqual(WatchState(3, list, report, isDelivered: true), .here)
        XCTAssertEqual(WatchState(1, list, report, isDelivered: true), .loading(0.62))
        XCTAssertEqual(WatchState(7, list, report, isDelivered: true), .none)
        // Another wish: what is known of the others stays.
        list.want([post(7)], at: time(20))
        XCTAssertEqual(WatchState(3, list, report, isDelivered: false), .here)
        XCTAssertEqual(WatchState(7, list, report, isDelivered: false), .queued)
    }

    func testTakenBackOnTheIPhone() {
        var list = Handover(), inbox = Inbox(), shelf = Shelf()
        // 2 was saved on the Watch before.
        shelf.save([post(2)], at: start)
        list.want([post(1), post(2)], at: time(1))
        inbox.read(list, into: &shelf, at: time(2))
        XCTAssertEqual(Set(shelf.items.keys), [1, 2])
        list.drop([1, 2, 9], at: time(3))
        inbox.read(list, into: &shelf, at: time(4))
        XCTAssertEqual(Set(shelf.items.keys), [2])
        XCTAssertEqual(inbox.report(shelf, progress: [:], free: 0, at: time(5)).own, [2])
    }

    func testAPlaylistOnTheWatchKeepsIt() {
        var list = Handover(), inbox = Inbox(), shelf = Shelf()
        list.want([post(1)], at: start)
        inbox.read(list, into: &shelf, at: time(1))
        _ = shelf.makePlaylist("Mine", [post(1)], at: time(2))
        list.drop([1], at: time(3))
        inbox.read(list, into: &shelf, at: time(4))
        XCTAssertNotNil(shelf.items[1])
    }

    func testRemovedOnTheWatchStaysAway() throws {
        var list = Handover(), inbox = Inbox(), shelf = Shelf()
        list.want([post(1), post(2)], at: start)
        inbox.read(list, into: &shelf, at: time(1))
        shelf.erase([1])
        inbox.notice(shelf, at: time(2))
        XCTAssertEqual(WatchState(1, list, inbox.report(shelf, progress: [:], free: 0, at: time(2)), isDelivered: true), .removed)
        list.want([post(3)], at: time(3))
        inbox = try again(inbox)
        inbox.read(list, into: &shelf, at: time(4))
        XCTAssertEqual(Set(shelf.items.keys), [2, 3])
        // Asked for again on the iPhone: it comes.
        list.want([post(1)], at: time(5))
        inbox.read(list, into: &shelf, at: time(6))
        XCTAssertEqual(Set(shelf.items.keys), [1, 2, 3])
    }

    func testAnIPhoneSetUpAnewClearsNothing() {
        var list = Handover(), inbox = Inbox(), shelf = Shelf()
        list.want([post(1), post(2)], at: start)
        inbox.read(list, into: &shelf, at: time(1))
        var other = Handover()
        other.want([post(5)], at: time(100))
        XCTAssertGreaterThan(other.revision, list.revision)
        XCTAssertTrue(inbox.read(other, into: &shelf, at: time(101)))
        XCTAssertEqual(Set(shelf.items.keys), [1, 2, 5])
    }

    func testTheSoundComesFromTheIPhone() throws {
        var list = Handover(), inbox = Inbox(), shelf = Shelf()
        let now = Date()
        list.want([post(1), post(2)], sounds: [1], at: now)
        inbox.read(try again(list), into: &shelf, at: now)
        // The pictures of both, and the sound of the other one.
        XCTAssertEqual(shelf.waiting.map(\.id), [1, 2])
        for id in [1, 2] { shelf.change(id) { $0.stage = .sound; $0.file = "\(id).mp4" } }
        shelf = try again(shelf)
        XCTAssertEqual(shelf.waiting.map(\.id), [2])
        let report = try again(inbox.report(shelf, progress: [:], free: 0, at: now))
        XCTAssertEqual(report.needs, [1])
        XCTAssertEqual(report.states[1], .here)
        // It never came: loaded as before.
        shelf.change(1) { $0.soundBy = now.addingTimeInterval(-1) }
        XCTAssertEqual(shelf.waiting.map(\.id), [1, 2])
    }

    func testWhatCannotBeLoaded() throws {
        var list = Handover(), inbox = Inbox(), shelf = Shelf()
        list.want([post(1), post(2)], at: start)
        inbox.read(list, into: &shelf, at: time(1))
        shelf.change(1) { $0.problem = "The Watch is full" }
        let report = try again(inbox.report(shelf, progress: [:], free: 0, at: time(2)))
        XCTAssertEqual(WatchState(1, list, report, isDelivered: true), .failed("The Watch is full"))
        XCTAssertEqual(WatchState(2, list, report, isDelivered: true), .waiting)
        // A thousand posts: far below what the system takes.
        for id in 10..<1010 { shelf.save([post(id)], at: time(3)) }
        XCTAssertLessThan(try JSONEncoder().encode(inbox.report(shelf, progress: [:], free: 0, at: time(4))).count, 30_000)
    }
}
