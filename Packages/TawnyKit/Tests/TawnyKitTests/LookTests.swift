import XCTest
@testable import TawnyKit

final class LookTests: XCTestCase {
    private func post(_ id: Int, _ artist: String, seconds: Double, sound: Bool = true, favourite: Bool = false) -> Post {
        Post(id: id, ext: "webm", size: 1, original: Post.Picture(url: URL(string: "https://example.org/\(id)"), width: 4, height: 3), mp4s: [Post.Video(url: URL(string: "https://example.org/\(id).mp4"), width: 4, height: 3, size: 1, codec: "avc1")],
             rating: .safe, tags: ["artist": [artist], "character": ["red_robin"], "general": ["secret"], "meta": sound ? ["sound"] : []], score: 0, favourites: 0, isFavourite: favourite, vote: 0, comments: 0, isDeleted: false,
             description: "", sources: [], pools: [], children: []).with(duration: seconds)
    }

    func testWash() throws {
        func wash(_ left: [UInt8], _ right: [UInt8]) throws -> Wash { try XCTUnwrap(Wash(pixels: (0..<5).flatMap { _ in left + left + right + right })) }
        XCTAssertNil(Wash(pixels: [1, 2]))
        let two = try wash([200, 20, 20], [20, 20, 200])
        XCTAssertEqual(two.left.hue, 0, accuracy: 0.01)
        XCTAssertEqual(two.right.hue, 2 / 3, accuracy: 0.01)
        XCTAssertGreaterThan(two.left.strength, 0.8)
        XCTAssertTrue(try wash([90, 90, 90], [0, 0, 0]).left.isGrey)
        XCTAssertTrue(try wash([90, 90, 90], [0, 0, 0]).right.isGrey)
        // Two reds on both sides of zero are red, not the cyan between their numbers.
        let red = try XCTUnwrap(Wash(pixels: (0..<5).flatMap { _ in [200, 30, 0, 200, 0, 30, 9, 9, 9, 9, 9, 9] as [UInt8] }))
        XCTAssertLessThan(min(red.left.hue, 1 - red.left.hue), 0.01)
    }

    func testWords() {
        XCTAssertEqual([0, 986, 1000, 1186, 9949, 9950, 34_400, 1_200_000, -1500].map(short), ["0", "986", "1k", "1.2k", "9.9k", "10k", "34k", "1.2M", "-1.5k"])
        let now = Date(timeIntervalSinceReferenceDate: 1e8)
        XCTAssertEqual([10.0, 300, 7200, 259_200, 4_320_000, 69_120_000].map { age(of: now.addingTimeInterval(-$0), at: now) }, ["now", "5m", "2h", "3d", "7w", "2y"])
        XCTAssertEqual([45.0, 2280, 3600, 3900].map(span), ["45 s", "38 min", "1 h", "1 h 5 min"])
        XCTAssertEqual(portraitHue("Rowan"), portraitHue("rowan"))
        XCTAssertNotEqual(portraitHue("rowan"), portraitHue("moss"))
    }

    func testListsThatFillThemselves() {
        var shelf = Shelf()
        let now = Date(timeIntervalSinceReferenceDate: 0)
        XCTAssertEqual(SmartList.all(of: shelf), [])
        shelf.save((1...6).map { post($0, $0 < 6 ? "north_hill" : "other", seconds: Double($0 * 10), favourite: $0 == 2) }, at: now)
        // Not loaded yet: nothing to play.
        XCTAssertEqual(SmartList.all(of: shelf), [])
        for id in 1...6 { shelf.change(id) { $0.file = "f" } }
        let lists = SmartList.all(of: shelf)
        XCTAssertEqual(lists.map(\.name), ["Favourites", "Short loops", "Newest saved", "north hill"])
        XCTAssertEqual(lists.map(\.posts), [[2], [1, 2], [1, 2, 3, 4, 5, 6], [1, 2, 3, 4, 5]])
    }

    func testSavedTogetherHasAnOrder() {
        var shelf = Shelf()
        let now = Date(timeIntervalSinceReferenceDate: 0)
        shelf.save((1...40).map { post($0, "a", seconds: 5, favourite: false) }, at: now)
        shelf.save([post(0, "a", seconds: 5, favourite: false)], at: now.addingTimeInterval(1))
        XCTAssertEqual(shelf.newest.map(\.id), [0] + Array(1...40))
        XCTAssertEqual(shelf.newest.map(\.id), shelf.alone, "not the order of the downloads")
        for id in 1...40 { shelf.change(id) { $0.bytes = id > 38 ? 9 : 5 } }
        XCTAssertEqual(shelf.largest.map(\.id), (1...40).reversed())
    }

    func testNames() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        // A Friday.
        let night = Date(timeIntervalSince1970: 1_766_788_200)
        let names = playlistNames(for: [post(1, "north_hill", seconds: 1), post(2, "north_hill", seconds: 1), post(3, "x", seconds: 1)], taken: ["North Hill", "north hill 2"], at: night, calendar: calendar)
        XCTAssertEqual(Array(names.prefix(3)), ["north hill 3", "red robin", "Friday night"])
        XCTAssertFalse(names.contains { $0.contains("secret") })
        XCTAssertEqual(Set(names).count, names.count)
        XCTAssertEqual(playlistNames(for: [], taken: [], at: night, calendar: calendar).first, "Friday night")
    }

    func testOnlyAndShuffled() {
        var list = FeedList()
        list.begin([post(1, "a", seconds: 1), post(2, "a", seconds: 1, sound: false)], next: .number(2))
        list.show(only: .sound)
        XCTAssertEqual(list.posts.map(\.id), [1])
        XCTAssertEqual(list.append([post(3, "a", seconds: 1, sound: false)], next: nil), 0)
        XCTAssertEqual(list.hidden, 0)
        list.show(only: .pictures)
        XCTAssertTrue(list.posts.isEmpty)
        list.show(only: .all)
        XCTAssertEqual(list.posts.map(\.id), [1, 2, 3])
        list.mix(first: 3)
        XCTAssertEqual(list.posts.first?.id, 3)
        XCTAssertEqual(Set(list.posts.map(\.id)), [1, 2, 3])
        XCTAssertEqual(Feed.favourites.shuffled(for: "me"), .search("fav:me order:random"))
        XCTAssertNil(Feed.hot.shuffled(for: "me"))
        XCTAssertFalse(Feed.search("fav:me order:random").isByNumber)
    }
}

private extension Post {
    func with(duration: Double) -> Post { var new = self; new.duration = duration; return new }
}
