import XCTest

/// Walks through the app on made-up posts. 200 is a picture, 199 a video, 198 a tall picture.
final class WatchTests: XCTestCase {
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

    /// Turns the crown until this can be touched.
    private func reach(_ id: String, line: UInt = #line) {
        for _ in 0..<14 where !(thing(id).exists && thing(id).isHittable) { XCUIDevice.shared.rotateDigitalCrown(delta: 0.4) }
        XCTAssertTrue(thing(id).isHittable, "\(id) cannot be reached", line: line)
    }

    /// An entry of the menu, wherever it is.
    private func choose(_ name: String, line: UInt = #line) {
        let entry = app.staticTexts[name].firstMatch
        for _ in 0..<12 where !(entry.exists && entry.isHittable) { XCUIDevice.shared.rotateDigitalCrown(delta: 0.3) }
        XCTAssertTrue(entry.isHittable, "\(name) is not in the menu", line: line)
        entry.tap()
    }

    func testTimelineAndPictures() {
        launch()
        wait("card.200")
        sleep(1)
        shot("1 timeline")
        let before = thing("card.200").frame.minY
        XCUIDevice.shared.rotateDigitalCrown(delta: 0.3)
        XCTAssertLessThan(thing("card.200").frame.minY, before - 5, "the crown does not scroll")
        reach("heart.200")
        XCTAssertEqual(thing("heart.200").label, "Remove favourite")
        thing("heart.200").tap()
        XCTAssertEqual(thing("heart.200").label, "Favourite")
        XCUIDevice.shared.rotateDigitalCrown(delta: -2)
        thing("card.200").tap()
        wait("photo")
        sleep(1)
        shot("2 picture")
        thing("photo").tap()
        sleep(1)
        shot("3 picture, zoomed")
        thing("photo").tap()
        thing("photo").tap()
        sleep(1)
        app.swipeLeft()
        wait("video.on")
        app.swipeRight()
        wait("photo")
        app.swipeDown()
        gone("viewer")
        wait("card.200")
        XCUIDevice.shared.rotateDigitalCrown(delta: 1.5)
        sleep(1)
        shot("4 timeline, further down")
    }

    func testVideo() {
        launch()
        wait("card.200")
        reach("card.199")
        thing("card.199").tap()
        wait("video.on", 25)
        shot("5 video")
        // Longer than the clip: it has to begin again by itself.
        sleep(6)
        XCTAssertTrue(thing("video.on").exists)
        shot("6 video, second round")
        app.swipeDown()
        gone("viewer")
        let before = thing("card.199").frame.minY
        XCUIDevice.shared.rotateDigitalCrown(delta: 0.5)
        XCTAssertNotEqual(thing("card.199").frame.minY, before, "the crown is dead after a video")
    }

    func testPostAndDownload() {
        launch()
        wait("card.200")
        reach("open.199")
        thing("open.199").tap()
        wait("post")
        sleep(1)
        shot("7 post")
        reach("action.Download")
        thing("action.Download").tap()
        wait("action.Saved", 30)
        shot("8 post, saved")
        let sound = app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'Saved with the original sound'")).firstMatch
        XCTAssertTrue(sound.waitForExistence(timeout: 30), "the original sound was not put in")
        XCUIDevice.shared.rotateDigitalCrown(delta: 1.5)
        sleep(1)
        shot("9 post, tags")
        // It is still there after a restart, and plays from the Watch.
        app.terminate()
        launch()
        wait("card.200")
        app.swipeRight()
        wait("menu")
        sleep(1)
        shot("10 menu")
        choose("Downloads")
        wait("saved.199")
        sleep(1)
        shot("11 downloads")
        thing("saved.199").tap()
        wait("video.on", 25)
        shot("12 saved video")
    }

    func testOtherScreens() {
        launch()
        wait("card.200")
        app.swipeRight()
        wait("menu")
        for (name, number) in [("Search", 13), ("Favourites", 30), ("Popular", 14), ("Saved searches", 15), ("Followed tags", 16), ("Settings", 17)] {
            choose(name)
            sleep(2)
            shot("\(number) \(name.lowercased())")
            app.navigationBars.buttons.firstMatch.tap()
            wait("menu")
        }
    }

    /// Ten posts at once from a list, then only their sound.
    func testSaveAListAndListen() {
        launch()
        wait("card.200")
        thing("more").tap()
        wait("options.listen")
        sleep(1)
        shot("20 list options")
        reach("save.10")
        thing("save.10").tap()
        XCTAssertTrue(app.buttons["Save"].firstMatch.waitForExistence(timeout: 15), "it does not ask")
        sleep(1)
        shot("21 save ten posts")
        app.buttons["Save"].firstMatch.tap()
        gone("options")
        wait("card.200")
        app.swipeRight()
        wait("menu")
        choose("Downloads")
        wait("library.listen")
        reach("saved.199")
        sleep(1)
        shot("22 ten downloads")
        XCUIDevice.shared.rotateDigitalCrown(delta: -3)
        reach("library.listen")
        thing("library.listen").tap()
        wait("listen.on", 25)
        sleep(1)
        shot("23 listen")
        thing("listen.Next video").tap()
        wait("listen.on", 25)
        // Longer than the clip: the next one has to begin by itself.
        sleep(6)
        wait("listen.on", 25)
        thing("listen.Pause").tap()
        wait("listen.Play")
        app.swipeDown()
        gone("viewer")
        wait("library.listen")
    }

    /// The page the comic says it is on.
    @discardableResult
    private func waitForPage(line: UInt = #line, _ fits: (String) -> Bool) -> String {
        wait("comic.page", line: line)
        for _ in 0..<30 where !fits(thing("comic.page").label) { usleep(500_000) }
        let page = thing("comic.page").label
        XCTAssertTrue(fits(page), "the comic is at \(page)", line: line)
        return page
    }

    /// Saves a comic whole, reads on, and is there again after a restart.
    func testComic() {
        launch()
        wait("card.200")
        app.swipeRight()
        wait("menu")
        choose("Comics")
        wait("comic.7")
        sleep(1)
        shot("24 comics")
        thing("comic.7").tap()
        waitForPage { $0 == "1 of 30" }
        sleep(1)
        shot("25 comic")
        thing("more").tap()
        reach("save.0")
        thing("save.0").tap()
        XCTAssertTrue(app.buttons["Save"].firstMatch.waitForExistence(timeout: 15), "it does not ask")
        app.buttons["Save"].firstMatch.tap()
        gone("options")
        for _ in 0..<5 { XCUIDevice.shared.rotateDigitalCrown(delta: 1) }
        sleep(2)
        let place = waitForPage { $0 != "1 of 30" && $0.hasSuffix(" of 30") }
        shot("26 comic, further on")
        app.terminate()
        launch()
        wait("card.200")
        app.swipeRight()
        wait("menu")
        choose("Comics")
        wait("mark.7")
        sleep(1)
        shot("27 comics, continue")
        XCTAssertTrue(app.staticTexts["Page \(place)"].exists, "the place is not kept")
        thing("mark.7").tap()
        waitForPage { $0 == place }
        sleep(1)
        shot("28 comic, opened again")
        app.navigationBars.buttons.firstMatch.tap()
        wait("mark.7")
        app.navigationBars.buttons.firstMatch.tap()
        wait("menu")
        choose("Downloads")
        wait("comic.7")
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH '30 pages'")).firstMatch.waitForExistence(timeout: 40), "not all pages were saved")
        shot("29 saved comic")
    }

    /// From the middle of the screen, not only from its edge; a movement up and down stays scrolling.
    func testSwipeBack() {
        launch()
        wait("card.200")
        reach("open.199")
        thing("open.199").tap()
        wait("post")
        sleep(1)
        let screen = app.windows.firstMatch
        func drag(_ x: Double, _ y: Double, _ toX: Double, _ toY: Double) {
            screen.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).press(forDuration: 0.05, thenDragTo: screen.coordinate(withNormalizedOffset: CGVector(dx: toX, dy: toY)))
        }
        drag(0.5, 0.8, 0.55, 0.4)
        sleep(1)
        XCTAssertTrue(thing("post").exists, "scrolling went back")
        drag(0.4, 0.5, 0.95, 0.52)
        gone("post")
        wait("feed")
        shot("31 back in the list")
    }

    func testPullToRefresh() {
        launch()
        wait("card.200")
        sleep(2)
        let screen = app.windows.firstMatch, before = app.staticTexts["feed.refreshes"].firstMatch.label
        screen.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)).press(forDuration: 0.05, thenDragTo: screen.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)))
        sleep(2)
        XCTAssertNotEqual(app.staticTexts["feed.refreshes"].firstMatch.label, before, "pulling did not refresh")
        wait("card.200")
        shot("32 after a pull")
    }

    func testAccounts() {
        launch("-TawnyDemoSecondAccount", "YES")
        wait("card.200")
        app.swipeRight()
        wait("account")
        thing("account").tap()
        wait("account.second_demo")
        sleep(1)
        shot("33 accounts")
        thing("account.second_demo").tap()
        gone("account.second_demo")
        wait("account")
        XCTAssertTrue(app.staticTexts["second_demo"].firstMatch.waitForExistence(timeout: 10), "the other account is not on")
        shot("34 the other account")
    }

    func testNothingIsShownWithTheWristDown() {
        launch("-TawnyDemoDimmed", "YES")
        wait("cover")
        sleep(2)
        shot("18 wrist down")
    }

    func testSignedOut() {
        launch("-TawnyDemoSignedOut", "YES")
        XCTAssertTrue(app.staticTexts["Open Tawny on your iPhone and keep it near."].waitForExistence(timeout: 15))
        shot("19 sign in")
    }
}
