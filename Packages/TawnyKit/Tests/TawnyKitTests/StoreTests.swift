import XCTest
@testable import TawnyKit

final class StoreTests: XCTestCase {
    /// Written by 0.3.0 itself, with made-up posts. What is on the owner's Watch looks like this: it has to stay readable for ever.
    private let from030 = #"""
[{"file":"5-best.mp4","hasOriginalSound":false,"post":{"favourites":13,"pools":[9],"preview":{"height":256,"url":"https:\/\/example.org\/p.jpg","width":455},"sample":{"url":"https:\/\/example.org\/s.jpg","width":1511,"height":850},"createdAt":819829834.6329999,"size":16000000,"tags":{"meta":["sound"],"artist":["someone","sound_warning"],"lore":[],"general":["blue_sky","tree"]},"vote":1,"uploader":7,"isFavourite":true,"ext":"webm","sources":[],"rating":"s","children":[5],"comments":2,"score":22,"isDeleted":false,"originalVideo":{"size":16000000,"codec":"vp9","url":"https:\/\/example.org\/a.webm","width":3840,"height":2160},"original":{"height":2160,"url":"https:\/\/example.org\/a.webm","width":3840},"id":5,"duration":69.2,"description":"","mp4s":[{"size":6000000,"codec":"avc1.4D401E","url":"https:\/\/example.org\/a_alt.mp4","width":1920,"height":1080},{"size":400,"codec":"avc1.4D401E","url":"https:\/\/example.org\/a_720p.mp4","width":1280,"height":720},{"size":300,"codec":"avc1.4D401E","url":"https:\/\/example.org\/a_480p.mp4","width":854,"height":480}]},"added":799999995,"stage":"done","bytes":1000},{"post":{"favourites":13,"pools":[9],"preview":{"url":"https:\/\/example.org\/p.jpg","height":256,"width":455},"sample":{"height":850,"width":1511,"url":"https:\/\/example.org\/s.jpg"},"createdAt":819829834.6329999,"size":16000000,"tags":{"meta":["sound"],"general":["blue_sky","tree"],"artist":["someone","sound_warning"],"lore":[]},"vote":1,"uploader":7,"isFavourite":true,"ext":"webm","sources":[],"rating":"s","children":[5],"comments":2,"score":22,"isDeleted":false,"originalVideo":{"height":2160,"width":3840,"size":16000000,"codec":"vp9","url":"https:\/\/example.org\/a.webm"},"original":{"url":"https:\/\/example.org\/a.webm","height":2160,"width":3840},"id":4,"duration":69.2,"description":"","mp4s":[{"height":1080,"width":1920,"size":6000000,"codec":"avc1.4D401E","url":"https:\/\/example.org\/a_alt.mp4"},{"height":720,"width":1280,"size":400,"codec":"avc1.4D401E","url":"https:\/\/example.org\/a_720p.mp4"},{"height":480,"width":854,"size":300,"codec":"avc1.4D401E","url":"https:\/\/example.org\/a_480p.mp4"}]},"added":799999996,"bytes":1000,"hasOriginalSound":false,"page":{"of":2,"number":2,"alone":true,"title":"A Walk","comic":7},"file":"4-site.mp4","stage":"sound"},{"hasOriginalSound":false,"page":{"alone":false,"of":2,"comic":7,"title":"A Walk","number":1},"post":{"description":"","mp4s":[{"url":"https:\/\/example.org\/a_alt.mp4","codec":"avc1.4D401E","height":1080,"width":1920,"size":6000000},{"url":"https:\/\/example.org\/a_720p.mp4","codec":"avc1.4D401E","height":720,"width":1280,"size":400},{"url":"https:\/\/example.org\/a_480p.mp4","codec":"avc1.4D401E","height":480,"width":854,"size":300}],"id":3,"vote":1,"originalVideo":{"url":"https:\/\/example.org\/a.webm","codec":"vp9","height":2160,"width":3840,"size":16000000},"tags":{"artist":["someone","sound_warning"],"lore":[],"meta":["sound"],"general":["blue_sky","tree"]},"isFavourite":true,"isDeleted":false,"pools":[9],"uploader":7,"original":{"width":3840,"url":"https:\/\/example.org\/a.webm","height":2160},"size":16000000,"createdAt":819829834.6329999,"score":22,"sources":[],"duration":69.2,"ext":"webm","children":[5],"sample":{"url":"https:\/\/example.org\/s.jpg","height":850,"width":1511},"favourites":13,"comments":2,"rating":"s","preview":{"width":455,"url":"https:\/\/example.org\/p.jpg","height":256}},"added":799999997,"stage":"media","bytes":1000}]
"""#

    private func post(_ id: Int, _ ext: String = "png") throws -> Post {
        var post = try JSONDecoder().decode(Shelf.self, from: Data(from030.utf8)).items[5]!.post
        post.id = id
        post.ext = ext
        return post
    }

    func testReadsWhatOlderVersionsSaved() throws {
        let shelf = try JSONDecoder().decode(Shelf.self, from: Data(from030.utf8))
        XCTAssertTrue(shelf.isWhole)
        XCTAssertEqual(shelf.items.count, 3)
        XCTAssertEqual(shelf.items[5]?.file, "5-best.mp4")
        XCTAssertEqual(shelf.items[4]?.stage, .sound)
        XCTAssertEqual(shelf.items[5]?.post.artists, ["someone"])
        XCTAssertEqual(shelf.alone, [5, 4])
        XCTAssertEqual(shelf.comics, [Shelf.Comic(id: 7, title: "A Walk", posts: [3, 4])])
        XCTAssertEqual(try JSONDecoder().decode(Shelf.self, from: JSONEncoder().encode(shelf)), shelf)
    }

    func testOneDamagedEntryTakesNothingElseAlong() throws {
        var list = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(from030.utf8)) as? [[String: Any]])
        list[1]["post"] = ["id": "?"]
        list[0]["new_in_the_future"] = [1]
        let shelf = try JSONDecoder().decode(Shelf.self, from: JSONSerialization.data(withJSONObject: list))
        XCTAssertEqual(Set(shelf.items.keys), [5, 3])
        XCTAssertFalse(shelf.isWhole)
        // The same for the present form, also when a whole list of it is unreadable.
        var box = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(JSONDecoder().decode(Shelf.self, from: Data(from030.utf8)))) as? [String: Any])
        box["comics"] = "?"
        let again = try JSONDecoder().decode(Shelf.self, from: JSONSerialization.data(withJSONObject: box))
        XCTAssertEqual(again.items.count, 3)
        XCTAssertEqual(Set(again.alone), [5, 4, 3])
        XCTAssertThrowsError(try JSONDecoder().decode(Shelf.self, from: Data("{}".utf8)))
    }

    func testAFileGoesWithTheLastThatNeedsIt() throws {
        var shelf = Shelf()
        let now = Date(timeIntervalSinceReferenceDate: 0)
        shelf.save([try post(1), try post(2)], at: now)
        shelf.save(comic: 7, "A", [try post(2), try post(3)], at: now)
        shelf.save(comic: 8, "B", [try post(3), try post(4)], at: now)
        let list = shelf.makePlaylist("Evening", [try post(1), try post(5)], at: now)
        XCTAssertEqual(shelf.alone, [1, 2])
        XCTAssertEqual(shelf.comics.map(\.posts), [[3, 4], [2, 3]])
        shelf.remove(comic: 7)
        XCTAssertEqual(Set(shelf.items.keys), [1, 2, 3, 4, 5])
        shelf.remove([1, 2])
        XCTAssertEqual(Set(shelf.items.keys), [1, 3, 4, 5])
        shelf.removePlaylist(list)
        XCTAssertEqual(Set(shelf.items.keys), [3, 4])
        shelf.erase([3])
        XCTAssertEqual(shelf.comics.map(\.posts), [[4]])
    }

    func testPlaylists() throws {
        var shelf = Shelf()
        let now = Date(timeIntervalSinceReferenceDate: 0)
        let a = shelf.makePlaylist("A", [try post(1), try post(2), try post(1), try post(3)], at: now), b = shelf.makePlaylist("B", at: now)
        XCTAssertNotEqual(a, b)
        XCTAssertEqual(shelf.playlist(a)?.posts, [1, 2, 3])
        shelf.change(playlist: a) { $0.posts = [3, 1, 99]; $0.post = 1; $0.second = 12; $0.name = "New" }
        XCTAssertEqual(shelf.playlist(a)?.posts, [3, 1])
        XCTAssertNil(shelf.items[2])
        shelf.used(playlist: a, at: now)
        XCTAssertEqual(shelf.playlists.map(\.id), [a, b])
        XCTAssertEqual(try JSONDecoder().decode(Shelf.self, from: JSONEncoder().encode(shelf)), shelf)
    }

    func testWhatIsLoadedFirst() throws {
        var shelf = Shelf()
        shelf.save([try post(1), try post(2)], at: Date(timeIntervalSinceReferenceDate: 0))
        shelf.save([try post(3)], at: Date(timeIntervalSinceReferenceDate: 9))
        shelf.change(1) { $0.stage = .sound }
        XCTAssertEqual(shelf.waiting.map(\.id), [2, 3, 1])
        shelf.change(2) { $0.problem = "gone" }
        XCTAssertEqual(shelf.pending?.id, 3)
    }

    func testAListKeepsItsPlaceWhenARefreshFails() throws {
        var list = FeedList()
        list.remember([try post(9), try post(8)])
        XCTAssertTrue(list.hasMore)
        // Nothing can be put under old posts.
        XCTAssertEqual(list.append([try post(20)], next: nil), 0)
        list.begin([try post(20), try post(19)], next: .before(19))
        XCTAssertEqual(list.append([try post(19), try post(18)], next: .before(18)), 1)
        XCTAssertEqual(list.posts.map(\.id), [20, 19, 18])
        XCTAssertEqual(list.countNew(in: [try post(22), try post(21), try post(20)]), 2)
        XCTAssertEqual(list.next, .before(18))
    }

    func testAnotherBlacklistAppliesAtOnce() throws {
        var list = FeedList()
        var video = try post(2, "webm")
        video.tags["general"] = ["rain"]
        var gone = try post(3)
        gone.original.url = nil
        list.begin([try post(1), video, gone], next: nil)
        XCTAssertEqual(list.posts.map(\.id), [1, 2])
        list.hide(by: Blacklist("rain"))
        XCTAssertEqual(list.posts.map(\.id), [1])
        XCTAssertEqual(list.hidden, 1)
        list.hide(by: Blacklist(""))
        XCTAssertEqual(list.posts.map(\.id), [1, 2])
        XCTAssertFalse(list.hasMore)
    }

    func testAWishThatFails() {
        // Two taps without a connection: the heart is empty again, as on the site.
        var heart = Wish(false)
        heart.want(true); heart.want(false)
        heart.answered(true, accepted: false)
        XCTAssertFalse(heart.shown)
        heart.answered(false, accepted: false)
        XCTAssertFalse(heart.shown)
        heart.want(true)
        heart.want(false)
        heart.answered(true, accepted: true)
        XCTAssertFalse(heart.shown)
        heart.answered(false, accepted: false)
        XCTAssertTrue(heart.shown)
    }
}
