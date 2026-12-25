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
        app.staticTexts["Downloads"].firstMatch.tap()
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
        for (name, number) in [("Search", 13), ("Popular", 14), ("Saved searches", 15), ("Followed tags", 16), ("Settings", 17)] {
            for _ in 0..<8 where !app.staticTexts[name].firstMatch.isHittable { XCUIDevice.shared.rotateDigitalCrown(delta: 0.3) }
            app.staticTexts[name].firstMatch.tap()
            sleep(2)
            shot("\(number) \(name.lowercased())")
            app.navigationBars.buttons.firstMatch.tap()
            wait("menu")
        }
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
