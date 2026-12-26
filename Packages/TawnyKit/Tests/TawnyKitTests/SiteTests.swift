import Foundation
import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import TawnyKit

/// Answers in the site's shape, with made-up content.
private let onePost = """
{"id":100,"created_at":"2026-12-24T13:30:34.633-05:00","files":{"meta":{"md5":"0","ext":"webm","size":16000000,"duration":69.2,"has_sample":true},
"original":{"width":3840,"height":2160,"url":"https://example.org/a.webm"},"preview":{"width":455,"height":256,"jpg":"https://example.org/p.jpg","webp":"https://example.org/p.webp"},
"sample":{"width":1511,"height":850,"jpg":"https://example.org/s.jpg","webp":"https://example.org/s.webp"},
"video":{"has":true,"original":{"fps":30,"codec":"vp9","size":16000000,"width":3840,"height":2160,"url":"https://example.org/a.webm"},
"variants":{"mp4":{"codec":"avc1.4D401E","fps":30,"size":6000000,"width":1920,"height":1080,"url":"https://example.org/a_alt.mp4"}},
"samples":{"480p":{"codec":"avc1.4D401E","size":300,"width":854,"height":480,"url":"https://example.org/a_480p.mp4"},"720p":{"codec":"avc1.4D401E","size":400,"width":1280,"height":720,"url":"https://example.org/a_720p.mp4"}}}},
"uploader_id":7,"stats":{"score":{"up":23,"down":-1,"total":22},"fav_count":13,"is_favorited":true,"vote":1,"comment_count":2},"flags":{"deleted":false},
"relationships":{"parent_id":null,"children":[5]},"pools":[9],"rating":"s","sources":[],"description":"","tags":{"artist":["someone","sound_warning"],"general":["blue_sky","tree"],"meta":["sound"],"lore":[]}}
"""
private let picturePost = """
{"id":99,"created_at":"2026-12-24T13:30:34-05:00","files":{"meta":{"ext":"png","size":10,"duration":null,"has_sample":false},"original":{"width":10,"height":20,"url":null},
"preview":{"width":1,"height":2,"jpg":null},"sample":{},"video":{}},"rating":"q","tags":{"artist":[],"general":["tree"]}}
"""

private final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var all: [URLRequest] = []
    private var answers: [(String, Int)]
    init(_ answers: [(String, Int)]) { self.answers = answers }
    var requests: [URLRequest] { lock.withLock { all } }
    func take(_ request: URLRequest) -> (Data, Int) {
        lock.withLock {
            all.append(request)
            let answer = answers.count > 1 ? answers.removeFirst() : answers[0]
            return (Data(answer.0.utf8), answer.1)
        }
    }
}

final class SiteTests: XCTestCase {
    private func site(_ answers: (String, Int)..., login: Login? = Login(name: " me ", key: "k")) -> (Site, Recorder) {
        let recorder = Recorder(answers)
        return (Site(login: login, pace: Pace(gap: 0)) { recorder.take($0) }, recorder)
    }

    func testReadsAVideoPost() async throws {
        let (site, recorder) = site(("[\(onePost),\(picturePost)]", 200))
        let (posts, next) = try await site.posts(.subscriptions)
        let post = try XCTUnwrap(posts.first)
        XCTAssertEqual(posts.count, 2)
        XCTAssertEqual(post.kind, .video)
        XCTAssertTrue(post.hasSound && post.isFavourite && post.isAvailable)
        XCTAssertEqual(post.artists, ["someone"])
        XCTAssertEqual(post.mp4s.map(\.height), [1080, 720, 480])
        XCTAssertEqual(post.stream(shortSide: 720)?.height, 720)
        XCTAssertEqual(post.stream(shortSide: 100)?.height, 480)
        XCTAssertEqual(post.originalVideo?.height, 2160)
        XCTAssertNotNil(post.createdAt)
        XCTAssertFalse(posts[1].isAvailable)
        XCTAssertNotNil(posts[1].createdAt)
        XCTAssertEqual(next, .before(99))
        let request = try XCTUnwrap(recorder.requests.first)
        XCTAssertEqual(request.url?.absoluteString, "https://e621.net/posts.json?mode=extended&limit=40&tags=search:subscriptions")
        XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "Tawny/0.4 (personal viewer)")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Basic bWU6aw==")
    }

    func testPostSurvivesStorage() async throws {
        let (site, _) = site(("[\(onePost)]", 200))
        let post = try await site.posts(.hot).posts[0]
        XCTAssertEqual(try JSONDecoder().decode(Post.self, from: JSONEncoder().encode(post)), post)
    }

    func testPlusInATagIsNotASpace() async throws {
        let (site, recorder) = site(("[]", 200))
        let next = try await site.posts(.search("a+b  c&d")).next
        XCTAssertNil(next)
        XCTAssertTrue(recorder.requests[0].url!.absoluteString.hasSuffix("tags=a%2Bb%20c%26d"))
    }

    func testPages() {
        XCTAssertEqual(Feed.newest.page(after: nil, received: [5, 3, 4], limit: 3), .before(3))
        XCTAssertEqual(Feed.search("tree order:score").page(after: nil, received: [5], limit: 40), .number(2))
        XCTAssertEqual(Feed.favourites.page(after: .number(4), received: [5], limit: 40), .number(5))
        XCTAssertNil(Feed.favourites.page(after: .number(4), received: [], limit: 40))
        XCTAssertNil(Feed.popular(.day).page(after: nil, received: [5], limit: 40))
        XCTAssertNil(Feed.hot.page(after: .number(750), received: [5], limit: 40))
    }

    func testChangesAreSentAsTheSiteWants() async throws {
        let (site, recorder) = site(("{}", 200))
        try await site.setFavourite(true, post: 5)
        try await site.setFavourite(false, post: 5)
        try await site.vote(-1, post: 5)
        try await site.vote(0, post: 5)
        _ = try await site.follow("a+b", true, known: [:])
        let sent = recorder.requests.map { "\($0.httpMethod!) \($0.url!.path)\($0.url!.query.map { "?" + $0 } ?? "") \(String(decoding: $0.httpBody ?? Data(), as: UTF8.self))" }
        XCTAssertEqual(sent, ["POST /favorites.json post_id=5", "DELETE /favorites/5.json ", "POST /posts/5/votes.json?score=-1&no_unvote=true ", "DELETE /posts/5/votes.json ",
                              "POST /tag_subscriptions.json tag_name=a%2Bb", "GET /tag_subscriptions.json "])
    }

    func testFollowing() async throws {
        let (new, asked) = site(("{\"added\":[{\"id\":7,\"tag_name\":\"a\"}],\"skipped\":[]}", 200))
        let after = try await new.follow("a", true, known: ["b": 1])
        XCTAssertEqual(after, ["a": 7, "b": 1])
        XCTAssertEqual(asked.requests.count, 1)
        // "200", but it was not done.
        let (full, _) = site(("{\"added\":[],\"skipped\":[{\"name\":\"a\",\"reason\":\"over the limit of 500\"}]}", 200))
        do { _ = try await full.follow("a", true, known: [:]); XCTFail("followed") } catch { XCTAssertEqual(error as? SiteError, .refused("Not followed: over the limit of 500.")) }
        // Followed on another device already: that is what was wanted, and its number is asked for.
        let (twice, _) = site(("{\"added\":[],\"skipped\":[{\"name\":\"a\",\"reason\":\"already subscribed\"}]}", 200), ("[{\"id\":9,\"tag_name\":\"a\"}]", 200))
        let known = try await twice.follow("a", true, known: [:])
        XCTAssertEqual(known, ["a": 9])
    }

    func testStopFollowing() async throws {
        let (plain, asked) = site(("", 204))
        let after = try await plain.follow("a", false, known: ["a": 7, "b": 1])
        XCTAssertEqual(after, ["b": 1])
        XCTAssertEqual(asked.requests.map { "\($0.httpMethod!) \($0.url!.path)" }, ["DELETE /tag_subscriptions/7.json"])
        // Stopped already, by a second tap or on the other device: no error.
        let (gone, _) = site(("", 404), ("[{\"id\":1,\"tag_name\":\"b\"}]", 200))
        let left = try await gone.follow("a", false, known: ["a": 7, "b": 1])
        XCTAssertEqual(left, ["b": 1])
        // Stopped and followed again elsewhere: it has a new number, and that one goes.
        let (moved, tried) = site(("", 404), ("[{\"id\":12,\"tag_name\":\"a\"}]", 200), ("", 204))
        let none = try await moved.follow("a", false, known: ["a": 7])
        XCTAssertEqual(none, [:])
        XCTAssertEqual(tried.requests.last?.url?.path, "/tag_subscriptions/12.json")
        // A real refusal is told.
        let (no, _) = site(("{\"reason\":\"Access Denied\"}", 403))
        do { _ = try await no.follow("a", false, known: ["a": 7]); XCTFail("stopped") } catch { XCTAssertEqual(error as? SiteError, .refused("Access Denied")) }
    }

    func testOriginalsTheIPhoneCanShow() async throws {
        let (site, _) = site(("[\(onePost)]", 200))
        var post = try await site.posts(.newest).posts[0]
        XCTAssertTrue(post.hasPlayableOriginal)
        post.originalVideo?.codec = "av01.0.00M.08"
        XCTAssertTrue(post.hasPlayableOriginal)
        post.originalVideo?.codec = "vp8"
        XCTAssertFalse(post.hasPlayableOriginal)
        post.originalVideo = nil
        XCTAssertFalse(post.hasPlayableOriginal)
    }

    func testSavingASearch() async throws {
        XCTAssertEqual(Feed.search(" red_fox  sound ").savable, "red_fox sound")
        XCTAssertEqual(Feed.search("a order:score").savable, "a order:score")
        for text in ["", "red_*", "search:12", "-search:12 a", "id:5", "parent:7", "a order:random", String(repeating: "a", count: 501)] { XCTAssertNil(Feed.search(text).savable, text) }
        XCTAssertNil(Feed.hot.savable)
        let (site, recorder) = site(("{\"id\":9,\"query\":\"red_fox sound\",\"is_tracked\":true}", 200))
        let saved = try await site.save(search: "red_fox sound")
        XCTAssertEqual(saved.id, 9)
        try await site.remove(savedSearch: 9)
        XCTAssertEqual(recorder.requests.map(\.httpMethod), ["POST", "DELETE"])
        XCTAssertEqual(recorder.requests.map { $0.url?.path }, ["/saved_searches.json", "/saved_searches/9.json"])
        XCTAssertEqual(recorder.requests[0].httpBody.map { String(decoding: $0, as: UTF8.self).removingPercentEncoding }, "saved_search[query]=red_fox sound&saved_search[is_tracked]=true")
        // No room for counting: saved without, and a second refusal is told.
        let (full, asked) = self.site(("{\"message\":\"Too many\"}", 422))
        do { _ = try await full.save(search: "a"); XCTFail("saved") } catch { XCTAssertEqual(error as? SiteError, .refused("Too many")) }
        XCTAssertEqual(asked.requests.count, 2)
    }

    func testNothingIsChangedWithoutALogin() async {
        let (site, recorder) = site(("{}", 200), login: nil)
        do { try await site.setFavourite(true, post: 5); XCTFail("sent") } catch { XCTAssertEqual(error as? SiteError, .login) }
        XCTAssertTrue(recorder.requests.isEmpty)
    }

    func testErrors() async {
        for (body, status, expected) in [("", 401, SiteError.login), ("{\"message\":\"Too many tags\"}", 422, .refused("Too many tags")), ("{\"reason\":\"Access Denied\"}", 403, .refused("Access Denied")),
                                         ("", 404, .notFound), ("<html>", 520, .down(520)), ("<html>", 200, .format), ("[{\"id\":1}]", 200, .format)] {
            let (site, _) = site((body, status))
            do { _ = try await site.posts(.newest); XCTFail("\(status) passed") } catch { XCTAssertEqual(error as? SiteError, expected) }
        }
    }

    func testAWriteIsNeverRepeated() async {
        let (site, recorder) = site(("", 429))
        do { try await site.vote(1, post: 5); XCTFail("passed") } catch { XCTAssertEqual(error as? SiteError, .tooFast) }
        XCTAssertEqual(recorder.requests.count, 1)
    }

    func testEmptyListsInBothShapes() async throws {
        let (a, _) = site(("{\"comments\":[]}", 200)), (b, _) = site(("[]", 200))
        let first = try await a.comments(on: 1), second = try await b.comments(on: 1)
        XCTAssertEqual(first, [])
        XCTAssertEqual(second, [])
    }

    func testSuggestions() async throws {
        let (site, recorder) = site(("[{\"id\":1,\"name\":\"red_fox\",\"post_count\":5,\"category\":5,\"antecedent_name\":null}]", 200))
        let short = try await site.suggestions(for: "re"), found = try await site.suggestions(for: "red_f")
        XCTAssertEqual(short, [])
        XCTAssertEqual(found.map(\.name), ["red_fox"])
        XCTAssertEqual(recorder.requests.map { $0.url!.absoluteString }, ["https://e621.net/tags/autocomplete.json?search%5Bname_matches%5D=red_f"])
    }

    func testPools() async throws {
        let answer = #"[{"id":7,"name":"A_Long_Walk","post_ids":[3,1,2],"post_count":3,"is_active":true,"category":"series"}]"#
        let (site, recorder) = site((answer, 200), (answer, 200))
        let pools = try await site.pools(named: " long  walk ")
        XCTAssertEqual(pools.map(\.title), ["A Long Walk"])
        XCTAssertEqual(pools[0].post_ids, [3, 1, 2])
        _ = try await site.pools()
        XCTAssertEqual(recorder.requests.map { $0.url!.absoluteString },
                       ["https://e621.net/pools.json?limit=40&search%5Bcategory%5D=series&search%5Bname_matches%5D=%2Along_walk%2A", "https://e621.net/pools.json?limit=40&search%5Bcategory%5D=series"])
    }

    func testBatch() async throws {
        let (site, _) = site(("[\(onePost)]", 200))
        let video = try await site.posts(.hot).posts[0]
        XCTAssertEqual(video.kind, .video)
        let small = Int64(try XCTUnwrap(video.mp4s.first { $0.url != nil }).size), whole = Int64(video.size)
        var loud = video, picture = video, gone = video, bare = video
        loud.id = 1; loud.ext = "webm"; loud.tags["meta"] = ["sound"]
        picture.id = 2; picture.ext = "png"; picture.size = 5_000
        gone.id = 3; gone.original.url = nil
        bare.id = 4; bare.ext = "webm"; bare.mp4s = []
        let all = Batch([loud, picture, gone, bare], saved: [], originalSound: true)
        XCTAssertEqual(all.posts.map(\.id), [1, 2])
        XCTAssertEqual(all.keep, small + 5_000)
        XCTAssertEqual(all.load, small + whole + 5_000)
        XCTAssertEqual(Batch([loud, picture], saved: [], originalSound: false).load, small + 5_000)
        // The first two of the list, and one of them is here already: not the third instead.
        XCTAssertEqual(Batch([loud, picture, video], first: 2, saved: [1], originalSound: true).posts.map(\.id), [2])
        XCTAssertTrue(all.fits(free: 500_000_000 + all.keep + small + max(whole, 5_000)))
        XCTAssertFalse(all.fits(free: 500_000_000 + all.keep))
    }

    func testBookmarks() {
        func mark(_ id: Int, _ page: Int) -> Bookmark { Bookmark(id: id, title: "", post: 0, page: page, pages: 9) }
        let marks = [mark(1, 1), mark(2, 1)].with(mark(2, 5)).with(mark(3, 1), most: 2)
        XCTAssertEqual(marks, [mark(3, 1), mark(2, 5)])
    }

    func testPieces() {
        let first = Piece(file: "a-b.webm", offset: 10, length: 20, total: 100)
        XCTAssertEqual(Piece(fileName: first.fileName), first)
        for name in ["piece-10-20-100-", "piece-90-20-100-a", "piece-x-20-100-a", "part-a", "piece--1-20-100-a"] { XCTAssertNil(Piece(fileName: name), name) }
        XCTAssertEqual(Piece.missing(of: "a-b.webm", from: 0, total: 100, have: [first], size: 40).map { [$0.offset, $0.end] }, [[0, 10], [30, 70], [70, 100]])
        XCTAssertEqual(Piece.missing(of: "other", from: 90, total: 100, have: [first], size: 40).map { [$0.offset, $0.end] }, [[90, 100]])
        XCTAssertEqual(ContentRange("bytes 10-29/100"), ContentRange(start: 10, count: 20, total: 100))
        for text in [nil, "", "bytes */100", "bytes 30-10/100", "bytes 0-9/*"] { XCTAssertNil(ContentRange(text)) }
    }

    func testPaceKeepsItsDistance() async throws {
        let pace = Pace(gap: 0.1), start = Date()
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<5 { group.addTask { try await pace.turn() } }
            try await group.waitForAll()
        }
        XCTAssertGreaterThanOrEqual(Date().timeIntervalSince(start), 0.39)
    }

    func testTheKeyIsNeverPrinted() {
        let login = Login(name: "someone", key: "secret-key")
        var dumped = ""
        dump(login, to: &dumped)
        for text in ["\(login)", String(reflecting: login), "\(Optional(login) as Any)", dumped] { XCTAssertFalse(text.contains("secret") || text.contains("someone"), text) }
    }

    func testBlacklist() async throws {
        let (site, _) = site(("[\(onePost)]", 200))
        let post = try await site.posts(.hot).posts[0]
        for (text, hidden) in [("tree", true), ("TREE", true), ("tree blue_sky", true), ("tree -blue_sky", false), ("tree -red", true), ("red\ntree", true), ("tree red", false),
                               ("rating:s", true), ("rating:safe tree", true), ("rating:e", false), ("~red ~tree", true), ("~red ~green", false), ("score:<20", false), ("score:>=22", true),
                               ("score:20..30", true), ("favcount:..5", false), ("blue_*", true), ("*sky", true), ("b*_s*y", true), ("*_moon", false), ("id:100", true), ("# tree", false),
                               ("red # tree", false), ("type:webm", true), ("userid:7", true), ("pool:9", true), ("", false), ("-red", true)] {
            XCTAssertEqual(Blacklist(text).hides(post), hidden, "'\(text)'")
        }
    }

    /// Real answers, kept outside the repository: TAWNY_REAL=<folder with *.json>.
    func testRealAnswers() throws {
        guard let path = ProcessInfo.processInfo.environment["TAWNY_REAL"] else { throw XCTSkip("no real answers") }
        let site = Site(login: nil)
        for file in try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: path), includingPropertiesForKeys: nil) where file.pathExtension == "json" {
            let data = try Data(contentsOf: file)
            let sent = (try JSONSerialization.jsonObject(with: data) as? [Any])?.count
            let posts = try site.decodePosts(data)
            XCTAssertEqual(posts.count, sent)
            for post in posts {
                XCTAssertNotNil(post.createdAt)
                XCTAssertGreaterThan(post.original.width, 0)
                XCTAssertNotNil(post.preview?.url)
                if post.kind == .video { XCTAssertFalse(post.mp4s.isEmpty, "\(post.id) \(post.originalVideo?.codec ?? "")") }
            }
            print("REAL \(file.lastPathComponent): \(posts.count) posts, \(posts.filter { $0.kind == .video }.count) videos")
        }
    }
}
