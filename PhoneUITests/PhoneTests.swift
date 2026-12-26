import XCTest

/// Walks through the iPhone app on made-up posts. 200 is a picture, 199 a video, 198 a tall picture.
final class PhoneTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() { continueAfterFailure = false }

    private func launch(_ more: String...) {
        app = XCUIApplication()
        app.launchArguments = ["-TawnyDemo", "YES"] + more
        app.launch()
    }

    private func shot(_ name: String) {
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }

    private func thing(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }
    private func wait(_ id: String, _ seconds: Double = 15, line: UInt = #line) { XCTAssertTrue(thing(id).waitForExistence(timeout: seconds), "\(id) did not appear", line: line) }
    private func gone(_ id: String, line: UInt = #line) { XCTAssertTrue(thing(id).waitForNonExistence(timeout: 8), "\(id) is still there", line: line) }
    private func says(_ id: String, _ label: String, line: UInt = #line) {
        let met = expectation(for: NSPredicate(format: "label == %@", label), evaluatedWith: thing(id))
        let result = XCTWaiter().wait(for: [met], timeout: 10)
        XCTAssertEqual(result, .completed, "\(id) never said \(label)", line: line)
    }
    private func tab(_ name: String) {
        // After scrolling down only the tab that is on is left, small; a tap on it brings the others back.
        let wanted = app.tabBars.buttons[name].firstMatch
        for _ in 0..<4 where !(wanted.exists && wanted.isHittable) { app.tabBars.buttons.firstMatch.tap(); sleep(2) }
        wanted.tap()
    }
    private func back() { app.navigationBars.buttons.firstMatch.tap() }

    private func reach(_ id: String, line: UInt = #line) {
        for _ in 0..<10 where !(thing(id).exists && thing(id).isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(thing(id).isHittable, "\(id) cannot be reached", line: line)
    }

    func testHomeAndPictures() {
        launch()
        wait("card.200")
        sleep(2)
        shot("101 home")
        XCTAssertGreaterThanOrEqual(thing("card.200").frame.minY, thing("more").frame.maxY - 1, "the first post lies under the bar")
        XCTAssertLessThan(thing("card.200").frame.minY, thing("more").frame.maxY + 12, "a gap below the bar")
        XCTAssertEqual(thing("heart.200").label, "Remove favourite")
        thing("heart.200").tap()
        XCTAssertEqual(thing("heart.200").label, "Favourite")
        thing("card.200").tap()
        wait("viewer")
        sleep(1)
        shot("102 large")
        thing("photo.200").doubleTap()
        sleep(1)
        shot("103 closer")
        thing("photo.200").doubleTap()
        sleep(1)
        app.swipeLeft()
        wait("video.199")
        sleep(2)
        shot("104 video")
        thing("viewer.close").tap()
        gone("viewer")
        app.swipeLeft()
        sleep(2)
        shot("105 second list")
    }

    func testPost() {
        launch()
        wait("open.200")
        thing("open.200").tap()
        wait("post")
        sleep(3)
        shot("111 post")
        app.swipeUp()
        sleep(1)
        shot("112 post, further down")
        app.swipeUp()
        sleep(1)
        shot("113 post, tags")
        back()
        wait("card.200")
        reach("open.198")
        thing("open.198").tap()
        wait("post")
        sleep(2)
        shot("114 tall post")
    }

    func testVideo() {
        launch()
        wait("card.200")
        thing("card.200").tap()
        wait("viewer")
        app.swipeLeft()
        wait("video.199")
        wait("video.toggle")
        says("video.toggle", "Pause")
        sleep(1)
        shot("141 video")
        thing("video.toggle").tap()
        says("video.toggle", "Play")
        shot("142 video, paused")
        thing("video.toggle").tap()
        says("video.toggle", "Pause")
        // Two taps on the right side jump forward ten seconds.
        thing("video.199").coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.12)).doubleTap()
        XCTAssertTrue(app.staticTexts["+10 s"].waitForExistence(timeout: 3), "no sign of the jump")
        // The wide view, and back upright.
        thing("video.rotate").tap()
        says("video.rotate", "Portrait")
        sleep(1)
        shot("143 video, wide")
        thing("video.rotate").tap()
        says("video.rotate", "Wide view")
        sleep(1)
        // Closed: the video is over, nothing goes on above the tabs.
        thing("viewer.close").tap()
        gone("viewer")
        sleep(2)
        XCTAssertFalse(thing("mini.player").exists, "it goes on behind the list")
        shot("144 the list again")
    }

    /// Videos in the list: they begin by themselves, one switch for the sound, the same video large and back again.
    func testPlaysInTheList() {
        launch()
        wait("card.200")
        for _ in 0..<6 where thing("card.199").value as? String != "Playing" { app.swipeUp(velocity: .slow); sleep(3) }
        XCTAssertEqual(thing("card.199").value as? String, "Playing", "it does not begin by itself")
        shot("171 plays in the list")
        XCTAssertEqual(thing("sound.199").label, "Sound on")
        thing("sound.199").tap()
        says("sound.199", "Sound off")
        thing("card.199").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
        wait("viewer")
        says("video.toggle", "Pause")
        XCTAssertEqual(thing("video.mute").label, "Sound off", "the switch is not the same one")
        sleep(2)
        XCTAssertEqual(thing("video.199").value as? String, "Shown", "the large view shows only the still picture")
        shot("172 the same one large")
        XCTAssertEqual(thing("video.199").frame.midX, app.frame.midX, accuracy: 2, "another post stands where the video should be: \(thing("video.199").frame)")
        thing("viewer.close").tap()
        gone("viewer")
        sleep(3)
        XCTAssertEqual(thing("card.199").value as? String, "Playing", "it does not go on in the list")
        shot("173 back in the list")
        for _ in 0..<3 { app.swipeUp() }
        sleep(2)
        let card = thing("card.199")
        XCTAssertFalse(card.exists && card.value as? String == "Playing", "it goes on out of sight")
        shot("174 further down, without the bar")
    }

    func testWall() {
        launch()
        wait("card.200")
        thing("more").tap()
        XCTAssertTrue(app.buttons["Wall"].waitForExistence(timeout: 5), "no wall to choose")
        app.buttons["Wall"].tap()
        wait("tile.200")
        sleep(2)
        shot("181 the wall")
        thing("tile.200").tap()
        wait("viewer")
        thing("viewer.close").tap()
        gone("viewer")
        app.pinch(withScale: 2, velocity: 2)
        wait("card.200")
    }

    func testControlsVanish() {
        launch("-TawnyDemoVanish", "YES")
        wait("card.200")
        thing("card.200").tap()
        wait("viewer")
        sleep(5)
        XCTAssertTrue(thing("heart.200").exists, "a picture keeps its buttons")
        app.swipeLeft()
        wait("video.199")
        gone("video.toggle")
        sleep(1)
        shot("146 the controls have gone")
        thing("video.199").tap()
        wait("video.toggle", 5)
        gone("video.toggle")
        // The next post begins with them.
        app.swipeRight()
        wait("heart.200", 5)
    }

    func testFollowing() {
        // The site takes nine seconds for every change here.
        launch("-TawnyDemoSlowWrites", "YES")
        wait("open.200")
        thing("open.200").tap()
        wait("post")
        let bell = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'bell.'")).firstMatch
        XCTAssertTrue(bell.waitForExistence(timeout: 10), "no bell")
        for _ in 0..<10 where !bell.isEnabled { sleep(1) }
        let before = bell.label, start = Date()
        bell.tap()
        while bell.label == before, Date().timeIntervalSince(start) < 12 { usleep(200_000) }
        XCTAssertLessThan(Date().timeIntervalSince(start), 7, "the bell waits for the site")
        // At once back again, while the first change is still on its way: no error.
        bell.tap()
        let again = Date()
        while bell.label != before, Date().timeIntervalSince(again) < 7 { usleep(200_000) }
        XCTAssertEqual(bell.label, before)
        sleep(12)
        XCTAssertEqual(bell.label, before, "it did not stay")
        shot("115 followed and stopped")
    }

    func testListen() {
        launch()
        wait("card.200")
        thing("more").tap()
        XCTAssertTrue(app.buttons["Listen"].waitForExistence(timeout: 5), "no way to listen")
        app.buttons["Listen"].tap()
        wait("listen.toggle")
        says("listen.toggle", "Pause")
        sleep(1)
        shot("151 sound only")
        thing("listen.shuffle").tap()
        thing("listen.sleep").tap()
        says("listen.sleep", "Sleep timer, 10 min")
        thing("listen.toggle").tap()
        says("listen.toggle", "Play")
        shot("152 sound only, shuffled, paused")
        thing("listen.next").tap()
        says("listen.toggle", "Pause")
        thing("listen.close").tap()
        wait("mini.player")
        sleep(1)
        shot("153 small player, sound only")
        thing("mini.player").tap()
        wait("listen.eye")
        thing("listen.eye").tap()
        wait("viewer")
        says("video.toggle", "Pause")
        shot("154 the picture again")
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'more.'")).firstMatch.tap()
        XCTAssertTrue(app.buttons["Sound only"].waitForExistence(timeout: 5), "no way back to the sound")
        app.buttons["Sound only"].tap()
        wait("listen.toggle")
    }

    /// Three saved posts: another order, choosing by tapping and by sliding, removing two of them.
    func testLibrary() {
        launch()
        for id in ["save.200", "save.199", "save.198"] { wait("card.200"); reach(id); thing(id).tap() }
        tab("Library")
        wait("saved.200")
        wait("saved.198")
        sleep(2)
        shot("161 library")
        // Where one was; a second tap leads to the top.
        tab("Home")
        sleep(1)
        tab("Home")
        sleep(2)
        reach("save.199")
        let saved = thing("save.199")
        for _ in 0..<20 where saved.label != "Saved" { sleep(1) }
        saved.tap()
        // The simulator has no decoder for VP9: the check has to notice that and take the site's copy. The iPhone keeps the original.
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'copy (no'")).firstMatch.waitForExistence(timeout: 5), "it says: \(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'on the iPhone'")).firstMatch.label)")
        shot("164 which copy")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
        tab("Library")
        thing("library.choose").tap()
        wait("library.remove")
        XCTAssertFalse(thing("library.remove").isEnabled, "nothing is chosen yet")
        let tiles = ["saved.200", "saved.199", "saved.198"].map(thing).sorted { $0.frame.minX < $1.frame.minX }
        func chosen(_ wanted: [Bool], _ problem: String) {
            for _ in 0..<8 where tiles.map(\.isSelected) != wanted { sleep(1) }
            XCTAssertEqual(tiles.map(\.isSelected), wanted, problem)
        }
        tiles[0].tap()
        chosen([true, false, false], "a tap does not choose this one alone")
        tiles[0].tap()
        chosen([false, false, false], "a second tap does not take back")
        func middle(_ tile: XCUIElement) -> XCUICoordinate { tile.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)) }
        middle(tiles[0]).press(forDuration: 0.05, thenDragTo: middle(tiles[1]))
        chosen([true, true, false], "sliding chose something else")
        XCTAssertTrue(app.navigationBars["2 chosen"].exists, "the title does not count")
        shot("162 two chosen")
        let left = tiles[2].identifier, away = tiles[0].identifier
        thing("library.remove").tap()
        XCTAssertTrue(app.buttons["Remove"].firstMatch.waitForExistence(timeout: 5), "it does not ask")
        sleep(1)
        shot("163 asks before removing")
        app.buttons["Remove"].firstMatch.tap()
        gone(away)
        wait(left)
    }

    /// Two of three saved posts go to a Watch that is played by the demo; then one is taken off again.
    func testToTheWatch() {
        launch()
        for id in ["save.200", "save.198"] { wait("card.200"); reach(id); thing(id).tap() }
        tab("Library")
        wait("saved.198")
        thing("library.choose").tap()
        wait("library.toWatch")
        thing("saved.200").tap()
        sleep(1)
        thing("library.toWatch").tap()
        wait("library.watch")
        sleep(2)
        shot("191 the library and the Watch")
        thing("library.watch").tap()
        wait("sent.200")
        XCTAssertFalse(thing("sent.198").exists, "more was sent than chosen")
        thing("watch.sendAll").tap()
        XCTAssertTrue(app.buttons["Send"].firstMatch.waitForExistence(timeout: 5), "it does not ask")
        app.buttons["Send"].firstMatch.tap()
        wait("sent.198")
        sleep(2)
        shot("192 on their way")
        for _ in 0..<12 where !thing("sent.198").label.contains("On the Watch") { sleep(1) }
        XCTAssertTrue(thing("sent.198").label.contains("On the Watch"), thing("sent.198").label)
        shot("193 on the Watch")
        thing("sent.remove.200").tap()
        gone("sent.200")
        wait("sent.198")
    }

    func testOtherTabs() {
        launch()
        wait("save.200")
        thing("save.200").tap()
        tab("Library")
        wait("saved.200")
        sleep(2)
        shot("121 library")
        thing("saved.200").tap()
        wait("viewer")
        thing("viewer.close").tap()
        gone("viewer")
        tab("You")
        wait("account")
        sleep(1)
        shot("122 you")
        thing("you.Look").tap()
        sleep(1)
        shot("123 look")
        back()
        wait("account")
        thing("you.Lists in Home").tap()
        sleep(1)
        shot("124 lists in home")
        back()
        tab("Search")
        sleep(1)
        shot("125 search")
        app.searchFields.firstMatch.tap()
        app.searchFields.firstMatch.typeText("wolf")
        sleep(2)
        shot("126 suggestions")
    }

    func testSignedOut() {
        launch("-TawnyDemoSignedOut", "YES")
        XCTAssertTrue(app.textFields["User name"].waitForExistence(timeout: 15))
        shot("131 signed out")
    }
}
