import XCTest
@testable import TawnyKit

final class CustomTests: XCTestCase {
    /// Seen by the owner on 0.4.0: back in the app while the system loads, the bar went up and down once a second.
    func testTheBarOnlyGoesUp() {
        var meter = LoadMeter()
        let mb: Int64 = 1_000_000, first = Piece(file: "a", offset: 10 * mb, length: 16 * mb, total: 100 * mb), second = Piece(file: "a", offset: 26 * mb, length: 16 * mb, total: 100 * mb)
        var shown: [Double] = []
        for second in 1...8 {
            // Each round first knows only the file, then also what the system has.
            shown.append(meter.part(of: "a", done: 10 * mb, total: 100 * mb))
            shown.append(meter.part(of: "a", done: 10 * mb, total: 100 * mb, running: [(first, Int64(second) * 2 * mb)]))
        }
        XCTAssertEqual(shown, shown.sorted())
        XCTAssertEqual(shown.last!, 0.26, accuracy: 0.001)
        // The second piece is ready before the first one is put in: it counts, and joining changes nothing.
        XCTAssertEqual(meter.part(of: "a", done: 10 * mb, total: 100 * mb, finished: [first, second]), 0.42, accuracy: 0.001)
        XCTAssertEqual(meter.part(of: "a", done: 26 * mb, total: 100 * mb, finished: [second]), 0.42, accuracy: 0.001)
        // A piece begins before the place where the app is: what is there twice counts once.
        var other = LoadMeter()
        XCTAssertEqual(other.part(of: "a", done: 14 * mb, total: 100 * mb, running: [(first, 6 * mb)]), 0.16, accuracy: 0.001)
        // Taken back from the system: the app has to catch up first.
        XCTAssertEqual(meter.part(of: "a", done: 30 * mb, total: 100 * mb), 0.42, accuracy: 0.001)
        // The next file of the post, and pieces of another file.
        XCTAssertEqual(meter.part(of: "b", done: 0, total: 50 * mb, finished: [second]), 0)
        meter.restart()
        XCTAssertEqual(meter.part(of: "b", done: 5 * mb, total: 50 * mb), 0.1, accuracy: 0.001)
    }

    func testTimelines() throws {
        var lists = Timelines.standard
        XCTAssertEqual(lists.entries.map(\.id), ["0", "1", "2"])
        XCTAssertFalse(lists.add(.init(.hot, "Hot again")))
        XCTAssertTrue(lists.add(.init(.search("red_fox"), "red fox")))
        lists.move(Feed.search("red_fox").key, to: 0)
        XCTAssertEqual(lists.entries.map(\.title), ["red fox", "Following", "Hot", "Favourites"])
        lists.move("0", to: 99)
        XCTAssertEqual(lists.entries.last?.title, "Following")
        for id in lists.entries.map(\.id) { lists.remove(id) }
        XCTAssertEqual(lists.entries.count, 1, "one list always stays")
        for number in 0..<20 { lists.add(.init(.saved(number), "\(number)")) }
        XCTAssertEqual(lists.entries.count, Timelines.most)
        XCTAssertTrue(lists.isFull)
        XCTAssertFalse(lists.add(.init(.newest, "Newest")))
        XCTAssertFalse(Timelines([.init(.pool(3), "A comic")]).contains(.pool(3)))
        XCTAssertEqual(Timelines([]).entries.count, 1)
    }

    func testTimelinesAreKept() throws {
        let all = Timelines([.init(.search("a b"), "a, b"), .init(.saved(7), "Mine"), .init(.popular(.week), "This week"), .init(.upvoted, "Upvoted")])
        XCTAssertEqual(try JSONDecoder().decode(Timelines.self, from: JSONEncoder().encode(all)), all)
        // One of a later version is left out, the others stay.
        let text = String(decoding: try JSONEncoder().encode(all), as: UTF8.self).replacingOccurrences(of: "upvoted", with: "somethingNew")
        XCTAssertEqual(try JSONDecoder().decode(Timelines.self, from: Data(text.utf8)).entries.count, 3)
    }

    func testKeys() {
        XCTAssertEqual(Feed.search("red_fox  Hills").key, Feed.search("red_fox hills").key)
        XCTAssertNotEqual(Feed.search("red_fox").key, Feed.search("red_wolf").key)
        // Written down: another value would lose the places after an update.
        XCTAssertEqual(Feed.search("a").key, "search-af63dc4c8601ec8c")
        XCTAssertEqual(Set(Feed.Scale.allCases.map { Feed.popular($0).key }).count, 3)
    }

    func testShapes() throws {
        var shapes = Shapes()
        XCTAssertEqual(shapes.expected(.hot), Shapes.pictures)
        XCTAssertTrue(shapes.expected(.search("hills type:webm")).allSatisfy(\.isVideo))
        XCTAssertTrue(shapes.expected(.hot, only: .video).allSatisfy(\.isVideo))
        shapes.learn(.hot, [])
        XCTAssertEqual(shapes.expected(.hot), Shapes.pictures)
        func post(_ id: Int, _ ext: String, _ width: Int, _ height: Int) -> Post { Post(id: id, ext: ext, size: 1, original: Post.Picture(url: nil, width: width, height: height), mp4s: [], rating: .safe, tags: [:], score: 0, favourites: 0, isFavourite: false, vote: 0,
                 comments: 0, isDeleted: false, description: "", sources: [], pools: [], children: [], hasSample: true) }
        shapes.learn(.hot, [post(1, "png", 300, 400), post(2, "webm", 1920, 1080), post(3, "png", 100, 5000), post(4, "png", 1, 1), post(5, "png", 9, 1)])
        XCTAssertEqual(shapes.expected(.hot).map(\.aspect), [0.75, 1.78, 0.2, 1])
        XCTAssertEqual(shapes.expected(.hot, only: .video), [.init(1.78, isVideo: true)])
        XCTAssertEqual(shapes.expected(.hot, only: .pictures).count, 3)
        XCTAssertEqual(try JSONDecoder().decode(Shapes.self, from: JSONEncoder().encode(shapes)), shapes)
        // The list looked at longest ago goes first.
        for number in 0..<59 { shapes.learn(.saved(number), [post(1, "png", 1, 2)]) }
        shapes.learn(.hot, [post(1, "png", 2, 1)])
        shapes.learn(.saved(60), [post(1, "png", 1, 2)])
        XCTAssertEqual(shapes.expected(.hot).map(\.aspect), [2])
        XCTAssertEqual(shapes.expected(.saved(0)), Shapes.pictures)
    }

    private func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        func light(_ hex: UInt32) -> Double {
            func part(_ shift: UInt32) -> Double { let c = Double(hex >> shift & 255) / 255; return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
            return 0.2126 * part(16) + 0.7152 * part(8) + 0.0722 * part(0)
        }
        let (x, y) = (light(a), light(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    func testEveryThemeCanBeRead() {
        for theme in Theme.allCases {
            let p = theme.palette
            for back in [p.pane, 0x000000] {
                XCTAssertGreaterThan(contrast(p.words, back), 10, "\(theme) words")
                XCTAssertGreaterThan(contrast(p.second, back), 6, "\(theme) second")
                XCTAssertGreaterThan(contrast(p.third, back), 4.5, "\(theme) third")
                XCTAssertGreaterThan(contrast(p.accent, back), 6, "\(theme) accent")
            }
            XCTAssertGreaterThan(contrast(p.ink, p.accent), 7, "\(theme) ink")
            XCTAssertGreaterThan(contrast(p.inkSecond, p.accent), 4.5, "\(theme) inkSecond")
            XCTAssertGreaterThan(contrast(p.words, p.paneHigh), 7, "\(theme) words on a high pane")
            XCTAssertEqual(p.mark.count, 3)
            XCTAssertEqual(p.blank.count, 2)
        }
    }

    func testChoicesSurviveUpdates() throws {
        var mine = LookChoices()
        mine.theme = .violet; mine.textSteps = 2; mine.start = .menu; mine.showsWhole = true
        XCTAssertEqual(try JSONDecoder().decode(LookChoices.self, from: JSONEncoder().encode(mine)), mine)
        let odd = try JSONDecoder().decode(LookChoices.self, from: Data(#"{"theme":"plaid","textSteps":90,"tintsPanes":false}"#.utf8))
        XCTAssertEqual(odd.theme, .amber)
        XCTAssertEqual(odd.textSteps, 4)
        XCTAssertFalse(odd.tintsPanes)
        XCTAssertTrue(odd.showsNumbers)
    }
}
