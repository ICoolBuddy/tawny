import XCTest

/// Walks through the app on made-up posts. 200 is a picture, 199 a video, 198 a tall picture.
final class WatchTests: XCTestCase {
    private var app: XCUIApplication!

    private var isFirst = true

    override func setUp() { continueAfterFailure = false; isFirst = true }

    private func launch(_ more: String...) {
        app = XCUIApplication()
        app.launchArguments = ["-TawnyDemo", "YES"] + (isFirst ? ["-TawnyDemoFresh", "YES"] : []) + more
        isFirst = false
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
        let entry = thing("menu.\(name)")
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
        // The sound of the original is put under it a moment later; the question behind "Saved" tells.
        var hasSound = false
        for _ in 0..<8 where !hasSound {
            sleep(3)
            thing("action.Saved").tap()
            sleep(1)
            hasSound = app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'with the original sound'")).firstMatch.exists
            if hasSound { shot("8 post, what is saved") }
            let cancel = app.buttons["Cancel"].firstMatch
            if cancel.exists { cancel.tap() } else { app.navigationBars.buttons.firstMatch.tap() }
            sleep(1)
        }
        XCTAssertTrue(hasSound, "the original sound was not put in")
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
        for (name, number) in [("Search", 13), ("Playlists", 36), ("Popular", 14), ("Saved searches", 15), ("Followed tags", 16), ("Favourites", 30), ("Settings", 17)] {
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

    /// The first download takes long; the others show how far they are meanwhile, and are ready before it.
    func testDownloadsShowSideBySide() {
        launch("-TawnyDemoArrives", "YES")
        wait("card.200")
        thing("more").tap()
        reach("save.10")
        thing("save.10").tap()
        XCTAssertTrue(app.buttons["Save"].firstMatch.waitForExistence(timeout: 15), "it does not ask")
        app.buttons["Save"].firstMatch.tap()
        gone("options")
        wait("card.200")
        app.swipeRight()
        wait("menu")
        choose("Downloads")
        func tiles(_ text: String) -> Int { app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'saved.' AND label CONTAINS %@", text)).count }
        var most = 0
        for _ in 0..<12 where most < 3 { most = max(most, tiles("Loading, ")); usleep(400_000) }
        shot("24 several on their way")
        XCTAssertGreaterThanOrEqual(most, 3, "only the first one shows how far it is")
        var ready = 0
        for _ in 0..<40 where ready < 2 { ready = tiles(" MB") + tiles(" KB"); usleep(500_000) }
        shot("25 later ones are ready")
        XCTAssertGreaterThanOrEqual(ready, 2, "they wait for the first one")
        XCTAssertGreaterThanOrEqual(tiles("Loading"), 1, "the first one was ready too soon to tell")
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
        XCTAssertTrue(thing("mark.7").label.contains("page \(place)"), "the place is not kept: \(thing("mark.7").label)")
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
        for _ in 0..<40 where !thing("comic.7").label.contains("30 pages,") { sleep(1) }
        XCTAssertTrue(thing("comic.7").label.contains("30 pages,"), "not all pages were saved: \(thing("comic.7").label)")
        shot("29 saved comic")
    }

    /// Saves videos, makes a playlist of two, plays only its sound, puts it in another order.
    func testPlaylists() {
        launch()
        wait("card.200")
        thing("more").tap()
        reach("save.25")
        thing("save.25").tap()
        XCTAssertTrue(app.buttons["Save"].firstMatch.waitForExistence(timeout: 15), "it does not ask")
        app.buttons["Save"].firstMatch.tap()
        gone("options")
        app.swipeRight()
        wait("menu")
        choose("Playlists")
        wait("playlists.new")
        // The videos have to be here first.
        sleep(12)
        thing("playlists.new").tap()
        wait("pick.199")
        thing("pick.199").tap()
        reach("pick.196")
        thing("pick.196").tap()
        sleep(1)
        shot("40 choosing videos")
        thing("pick.done").tap()
        wait("playlist.1")
        sleep(1)
        shot("41 playlists")
        XCUIDevice.shared.rotateDigitalCrown(delta: 1)
        sleep(1)
        shot("42 playlists that fill themselves")
        XCUIDevice.shared.rotateDigitalCrown(delta: -2)
        thing("playlist.1").tap()
        wait("playlist.play")
        sleep(1)
        shot("43 a playlist")
        reach("playlist.order")
        thing("playlist.order").tap()
        reach("video.199")
        thing("video.199").tap()
        sleep(1)
        shot("44 picked up")
        reach("video.196")
        thing("video.196").tap()
        XCUIDevice.shared.rotateDigitalCrown(delta: -3)
        reach("video.196")
        XCTAssertLessThan(thing("video.196").frame.minY, thing("video.199").exists ? thing("video.199").frame.minY : 1000, "the order did not change")
        XCUIDevice.shared.rotateDigitalCrown(delta: -3)
        reach("playlist.play")
        thing("playlist.play").tap()
        wait("video.on", 25)
        app.swipeDown()
        gone("viewer")
        wait("playlist.play")
        shot("45 a playlist, left")
        // Only the sound, in the list of the videos that are here.
        app.navigationBars.buttons.firstMatch.tap()
        wait("playlist.1")
        sleep(1)
        shot("46 playlists, one begun")
        thing("playlist.1").tap()
        wait("playlist.listen")
        thing("playlist.listen").tap()
        wait("listen.on", 25)
        thing("listen.shuffle").tap()
        thing("listen.sleep").tap()
        sleep(1)
        shot("47 a playlist, sound only")
        thing("listen.queue").tap()
        wait("next.0")
        sleep(1)
        shot("48 up next")
    }

    /// What can be done from the large view, and the way from there to the post.
    func testPanel() {
        launch()
        wait("card.200")
        thing("card.200").tap()
        wait("photo")
        sleep(1)
        thing("photo").press(forDuration: 0.9)
        wait("panel")
        sleep(1)
        shot("50 held")
        thing("action.Vote up").tap()
        sleep(1)
        shot("51 held, voted")
        XCTAssertTrue(thing("action.Vote up").isSelected, "the vote does not show")
        reach("panel.open")
        thing("panel.open").tap()
        gone("viewer")
        wait("post")
        sleep(2)
        shot("52 post, voted")
        for number in 53...56 {
            XCUIDevice.shared.rotateDigitalCrown(delta: 1)
            sleep(1)
            shot("\(number) post, further down")
        }
    }

    /// The crown has to scroll a post, opened from the list and from the large view. A sideways scroll view on the page takes it away.
    func testCrownAfterPanel() {
        var told: [String] = []
        for isHeld in [false, true] {
            launch()
            wait("card.200")
            if isHeld {
                thing("card.200").tap()
                wait("photo")
                sleep(1)
                thing("photo").press(forDuration: 0.9)
                wait("panel")
                sleep(1)
                thing("panel.open").tap()
                gone("viewer")
            } else {
                reach("open.200")
                thing("open.200").tap()
            }
            wait("post")
            // Long enough for everything on the page to have come.
            sleep(5)
            let mark = thing("artist.north_hill")
            // Scrolled far away it does not exist any more, and asking for its frame would end the test.
            func place() -> CGFloat { mark.exists ? mark.frame.minY : -1000 }
            let before = place()
            XCUIDevice.shared.rotateDigitalCrown(delta: 0.5)
            sleep(1)
            told.append("\(isHeld ? "from the large view" : "from the list"): \(abs(place() - before) > 5)")
            if !isHeld {
                for number in 57...60 { shot("\(number) post, going down"); XCUIDevice.shared.rotateDigitalCrown(delta: 0.5); sleep(1) }
            }
            app.terminate()
        }
        XCTAssertFalse(told.contains { $0.contains("false") }, told.joined(separator: "; "))
    }

    /// The lists of the main screen are chosen in Settings; the menu is behind the last one, and one tap away from everywhere.
    func testTimelines() {
        launch()
        wait("card.200")
        thing("pages.open").tap()
        wait("pages.menu")
        sleep(1)
        shot("61 go to")
        thing("pages.menu").tap()
        gone("pages")
        wait("menu")
        choose("Settings")
        reach("settings.timelines")
        shot("62 settings")
        thing("settings.timelines").tap()
        wait("timeline.0")
        sleep(1)
        shot("63 timelines")
        thing("timeline.1").tap()
        reach("timeline.takeOut")
        shot("64 a list picked up")
        thing("timeline.takeOut").tap()
        gone("timeline.1")
        reach("add.newest")
        thing("add.newest").tap()
        XCUIDevice.shared.rotateDigitalCrown(delta: -4)
        reach("timeline.newest")
        sleep(1)
        shot("65 timelines, changed")
        app.navigationBars.buttons.firstMatch.tap()
        wait("settings.timelines")
        app.navigationBars.buttons.firstMatch.tap()
        wait("menu")
        for name in ["Following", "Favourites", "Newest"] {
            app.swipeLeft()
            sleep(2)
            XCTAssertEqual(thing("pages.open").label, name)
        }
        let before = thing("card.200").frame.minY
        XCUIDevice.shared.rotateDigitalCrown(delta: 0.3)
        XCTAssertLessThan(thing("card.200").frame.minY, before - 5, "the crown does not scroll an added list")
        app.swipeLeft()
        for number in 1...4 { shot("66 menu behind the last list \(number)") }
        sleep(1)
        XCTAssertEqual(thing("pages.open").label, "Menu")
        // The crown and everything on it work after the menu has changed places.
        choose("Settings")
        wait("settings.timelines")
        app.navigationBars.buttons.firstMatch.tap()
        wait("menu")
        app.swipeLeft()
        sleep(2)
        XCTAssertEqual(thing("pages.open").label, "Following", "the ring is not closed")
        shot("67 the first list again")
    }

    func testWhatStandsThereWhileLoading() {
        launch("-TawnyDemoSlow", "YES")
        wait("waiting")
        shot("70 a list, loading")
        wait("card.200", 40)
        app.swipeRight()
        wait("menu")
        choose("Saved searches")
        wait("waiting")
        shot("71 saved searches, loading")
        app.navigationBars.buttons.firstMatch.tap()
        wait("menu")
        choose("Comics")
        wait("waiting")
        shot("72 comics, loading")
        reach("comic.7")
        thing("comic.7").tap()
        wait("waiting")
        shot("73 a comic, loading")
    }

    func testLook() {
        launch()
        wait("card.200")
        // A tall picture on its page: all of it.
        reach("open.198")
        thing("open.198").tap()
        wait("post")
        sleep(2)
        shot("74 post, tall picture")
        app.navigationBars.buttons.firstMatch.tap()
        wait("feed")
        XCUIDevice.shared.rotateDigitalCrown(delta: -5)
        app.swipeRight()
        wait("menu")
        choose("Settings")
        reach("settings.look")
        thing("settings.look").tap()
        wait("look.text.0")
        sleep(1)
        shot("75 look")
        thing("look.text.2").tap()
        reach("look.theme.navy")
        thing("look.theme.navy").tap()
        sleep(1)
        shot("76 look, navy and large")
        XCTAssertTrue(thing("look.theme.navy").isSelected)
        let whole = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Whole pictures'")).firstMatch
        for _ in 0..<10 where !(whole.exists && whole.isHittable) { XCUIDevice.shared.rotateDigitalCrown(delta: 0.3) }
        whole.tap()
        sleep(1)
        shot("77 look, posts")
        app.terminate()
        launch("-TawnyDemoKeeps", "YES")
        wait("card.200")
        sleep(2)
        shot("78 timeline, navy and large")
        reach("card.198")
        sleep(1)
        shot("79 whole tall picture in a list")
        reach("open.198")
        thing("open.198").tap()
        wait("post")
        sleep(2)
        shot("80 post, navy and large")
    }

    func testThemes() {
        for (number, theme) in ["navy", "mint", "rose", "violet", "mono"].enumerated() {
            launch("-TawnyDemoTheme", theme)
            wait("card.200")
            app.swipeRight()
            wait("menu")
            sleep(1)
            shot("\(81 + number) theme \(theme)")
            app.terminate()
        }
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
        app.navigationBars.buttons.firstMatch.tap()
        wait("account.other")
        thing("account.other").tap()
        wait("switched", 5)
        shot("35 switched")
        gone("switched")
        wait("card.200")
        app.swipeRight()
        wait("account")
        XCTAssertTrue(thing("account").label.contains("second_demo"), "the other account is not on: \(thing("account").label)")
        sleep(1)
        shot("34 the other account")
    }

    /// A tag from a post, its list, and keeping that search. The site here is made up.
    func testSaveASearch() {
        launch()
        wait("card.200")
        reach("open.200")
        thing("open.200").tap()
        wait("post")
        reach("artist.north_hill")
        thing("artist.north_hill").tap()
        gone("post")
        wait("more")
        thing("more").tap()
        wait("options")
        reach("search.save")
        sleep(1)
        shot("39 list options of a tag")
        thing("search.save").tap()
        wait("search.saved")
        thing("search.saved").tap()
        XCTAssertTrue(app.buttons["Remove"].firstMatch.waitForExistence(timeout: 8), "it does not ask before removing")
        app.buttons["Remove"].firstMatch.tap()
        wait("search.save")
    }

    func testStorageAndMenu() {
        launch()
        wait("card.200")
        app.swipeRight()
        wait("menu")
        XCUIDevice.shared.rotateDigitalCrown(delta: 1)
        sleep(1)
        shot("37 menu, further down")
        choose("Settings")
        wait("settings.storage")
        thing("settings.storage").tap()
        wait("storage.clear")
        sleep(1)
        shot("38 storage")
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
