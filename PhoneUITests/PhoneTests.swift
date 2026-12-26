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
    private func tab(_ name: String) { app.tabBars.buttons[name].firstMatch.tap() }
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
        XCTAssertGreaterThanOrEqual(thing("card.200").frame.minY, thing("more").frame.maxY, "the first post lies under the bar")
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
        thing("video.199").coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.5)).doubleTap()
        XCTAssertTrue(app.staticTexts["+10 s"].waitForExistence(timeout: 3), "no sign of the jump")
        // The wide view, and back upright.
        thing("video.rotate").tap()
        says("video.rotate", "Portrait")
        sleep(1)
        shot("143 video, wide")
        thing("video.rotate").tap()
        says("video.rotate", "Wide view")
        sleep(1)
        // Closing leaves the small player above the tabs; it opens the video again.
        thing("viewer.close").tap()
        gone("viewer")
        wait("mini.player")
        sleep(1)
        shot("144 small player")
        thing("mini.toggle").tap()
        says("mini.toggle", "Play")
        thing("mini.player").tap()
        wait("viewer")
        says("video.toggle", "Play")
        sleep(1)
        shot("145 video again")
        // Paused: closing takes the small player with it.
        thing("viewer.close").tap()
        gone("viewer")
        gone("mini.player")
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
