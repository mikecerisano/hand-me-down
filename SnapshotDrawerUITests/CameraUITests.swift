import XCTest

/// Drives the real app in the simulator, with the stand-in camera.
@MainActor final class CameraUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func launch(hinge: String, library: String, camera: String = "pink-compact") -> XCUIApplication {
        let app = XCUIApplication()
        // A failed drag in a previous test must not silently substitute a different camera.
        app.launchArguments = ["-hinge", hinge, "-library", library, "-camera", camera, "-camerasShelved", "()", "-cameraOrder", "()"]
        app.launch()
        return app
    }

    /// Whether the cameras are out is remembered from one launch to the next, and so from one test to the next.
    private func showCameras(_ out: Bool, in app: XCUIApplication) {
        let button = app.buttons["drawer-cameras"], all = app.buttons["Show everything"]
        XCTAssertTrue(button.wait(for: \.isHittable, toEqual: true, timeout: 10))
        if all.exists != out { button.tap() }
        XCTAssertTrue(out ? all.waitForExistence(timeout: 5) : all.waitForNonExistence(timeout: 5))
    }

    /// Saves a screenshot for looking at by eye when TEST_RUNNER_SCREENSHOT_DIR is set; otherwise does nothing.
    private func saveScreenshot(named name: String, settleSeconds: UInt32 = 2) {
        guard let directory = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] else { return }
        sleep(settleSeconds) // let thumbnails finish rendering
        try? XCUIScreen.main.screenshot().pngRepresentation
            .write(to: URL(fileURLWithPath: directory).appending(path: "\(name).png"))
    }

    func testEveryCameraControlChangesTheScreen() {
        let app = launch(hinge: "closed", library: UUID().uuidString)
        XCTAssertTrue(app.staticTexts["101-0001"].waitForExistence(timeout: 15), "live view readouts appear")
        XCTAssertTrue(app.staticTexts["PIXIE P80"].exists, "the invented model name is printed on the body")

        app.buttons["Flash"].tap()
        XCTAssertTrue(app.images["Flash on"].waitForExistence(timeout: 3))

        XCTAssertEqual(app.buttons["Flash"].value as? String, "On")
        app.buttons["Flash"].tap()
        XCTAssertTrue(app.images["Flash on"].waitForNonExistence(timeout: 3))
        XCTAssertEqual(app.buttons["Flash"].value as? String, "Off")

        app.buttons["T"].tap()
        XCTAssertTrue(app.staticTexts["x1.5"].waitForExistence(timeout: 3))
        app.buttons["W"].tap()
        XCTAssertFalse(app.staticTexts["x1.5"].waitForExistence(timeout: 1))

        app.buttons["Shutter"].tap()
        XCTAssertTrue(app.staticTexts["101-0002"].waitForExistence(timeout: 15), "the counter moves on after a shot")

        // The countdown number is on the screen while the timer runs, and gone once it is cancelled.
        let countdown = app.staticTexts.matching(NSPredicate(format: "label IN %@", ["10", "9", "8", "7"]))
        app.buttons["Self-timer"].tap()
        XCTAssertTrue(countdown.firstMatch.waitForExistence(timeout: 3), "the timer starts counting")
        app.buttons["Self-timer"].tap()
        XCTAssertTrue(countdown.firstMatch.waitForNonExistence(timeout: 3), "pressing again cancels the timer")
        XCTAssertTrue(app.staticTexts["101-0002"].exists, "no picture was taken by the cancelled timer")

        for name in ["Framing lines", "Reset settings", "Date stamp", "Review last picture", "Screen readouts"] {
            XCTAssertTrue(app.buttons[name].firstMatch.exists, "\(name) button is present")
        }
    }

    func testVesperDateBackFollowsTheDateButton() {
        let app = launch(hinge: "closed", library: UUID().uuidString, camera: "superzoom")
        let display = app.descendants(matching: .any)["Film date display"].firstMatch
        XCTAssertTrue(display.waitForExistence(timeout: 15))
        let date = display.value as? String
        XCTAssertNotNil(date)
        XCTAssertNotEqual(date, "Off")
        app.buttons["Date stamp"].tap()
        XCTAssertEqual(display.value as? String, "Off")
        app.buttons["Date stamp"].tap()
        XCTAssertEqual(display.value as? String, date)
    }

    func testBloopCountsDownAndSavesOnePhoto() {
        let app = launch(hinge: "closed", library: UUID().uuidString, camera: "toy")
        let timer = app.buttons["Self-timer"]
        XCTAssertTrue(timer.waitForExistence(timeout: 15))
        timer.tap()
        XCTAssertTrue(app.staticTexts["3"].waitForExistence(timeout: 12))
        saveScreenshot(named: "bloop-countdown", settleSeconds: 0)
        let shutter = app.buttons["Shutter"]
        let saved = expectation(for: NSPredicate(format: "value == %@", "1 photo taken"), evaluatedWith: shutter)
        wait(for: [saved], timeout: 10)
    }

    func testFunSnapAdvancesByHandOrOnTheShutterPress() {
        let library = UUID().uuidString
        let app = launch(hinge: "closed", library: library, camera: "disposable")
        let shutter = app.buttons["Shutter"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 15))
        shutter.tap()
        XCTAssertTrue(app.staticTexts["26 exposures remaining"].waitForExistence(timeout: 8))
        shutter.tap()
        XCTAssertTrue(app.staticTexts["25 exposures remaining"].waitForExistence(timeout: 8))
        let wheel = app.buttons["Film wheel"]
        wheel.swipeLeft()
        shutter.tap()
        XCTAssertTrue(app.staticTexts["24 exposures remaining"].waitForExistence(timeout: 8))
        saveScreenshot(named: "funsnap-after-winding")
        app.terminate()
        let drawer = launch(hinge: "open", library: library)
        XCTAssertTrue(drawer.staticTexts["3 pictures"].waitForExistence(timeout: 10))
    }

    func testShotsAppearInTheScrapbookAndCanBeDeleted() {
        let library = UUID().uuidString
        var app = launch(hinge: "closed", library: library)
        XCTAssertTrue(app.staticTexts["101-0001"].waitForExistence(timeout: 15))
        for next in 2...4 {
            app.buttons["Shutter"].tap()
            XCTAssertTrue(app.staticTexts[String(format: "101-%04d", next)].waitForExistence(timeout: 15))
        }
        app.terminate()

        app = launch(hinge: "open", library: library)
        let photos = app.buttons.matching(identifier: "photo")
        XCTAssertTrue(photos.firstMatch.waitForExistence(timeout: 15), "opening shows the pictures")
        XCTAssertEqual(photos.count, 3)
        saveScreenshot(named: "scrapbook")

        photos.firstMatch.tap()
        XCTAssertTrue(app.buttons["Save to Photos"].waitForExistence(timeout: 5))
        // The viewer pages: swiping moves to the next photo without going back to the grid.
        app.swipeLeft()
        XCTAssertTrue(app.buttons["Save to Photos"].exists, "still in the viewer after swiping to the next photo")
        app.swipeLeft()
        app.swipeRight()
        XCTAssertTrue(app.buttons["Back to the drawer"].exists)
        // Looked up while the next print is still sliding in, the label was given to XCTest in the wrong place.
        sleep(1)
        app.buttons["Delete"].tap()
        // Deleting asks first, because the original goes too.
        XCTAssertTrue(app.buttons["Delete Print"].waitForExistence(timeout: 5))
        app.buttons["Delete Print"].tap()
        // The next print is held up in its place; the drawer comes back only when asked for.
        XCTAssertTrue(app.buttons["Delete Print"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Save to Photos"].waitForExistence(timeout: 5), "still in the viewer after deleting")
        app.buttons["Back to the drawer"].tap()
        XCTAssertTrue(app.buttons["Save to Photos"].waitForNonExistence(timeout: 5))
        XCTAssertEqual(photos.count, 2)
        app.terminate()

        app = launch(hinge: "open", library: library)
        XCTAssertTrue(photos.firstMatch.waitForExistence(timeout: 15))
        XCTAssertEqual(photos.count, 2, "the deletion survives a relaunch")
    }

    func testRemovingAStarInStarredClearsTheHiddenSelection() {
        let library = UUID().uuidString
        let camera = launch(hinge: "closed", library: library)
        XCTAssertTrue(camera.staticTexts["101-0001"].waitForExistence(timeout: 15))
        for next in ["101-0002", "101-0003"] {
            camera.buttons["Shutter"].tap()
            XCTAssertTrue(camera.staticTexts[next].waitForExistence(timeout: 15))
        }
        camera.terminate()
        let app = launch(hinge: "open", library: library)
        defer { app.terminate() }
        let photos = app.buttons.matching(identifier: "photo")
        XCTAssertTrue(photos.firstMatch.waitForExistence(timeout: 15))
        app.buttons["Select pictures"].tap()
        photos.firstMatch.tap()
        photos.element(boundBy: 1).tap()
        app.buttons["STAR"].tap()
        showCameras(true, in: app)
        let filter = app.buttons["STARRED 2"]
        XCTAssertTrue(filter.waitForExistence(timeout: 5))
        filter.tap()
        XCTAssertTrue(filter.wait(for: \.isSelected, toEqual: true, timeout: 5))
        photos.firstMatch.tap()
        app.buttons["UNSTAR"].tap()
        XCTAssertTrue(app.staticTexts["Tap or sweep to pick"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Delete the picked ones"].isEnabled)
        XCTAssertEqual(photos.count, 1)
    }

    private func oneNewPrint(in library: String) -> XCUIApplication {
        let camera = launch(hinge: "closed", library: library)
        XCTAssertTrue(camera.staticTexts["101-0001"].waitForExistence(timeout: 15))
        camera.buttons["Shutter"].tap()
        XCTAssertTrue(camera.staticTexts["101-0002"].waitForExistence(timeout: 15))
        camera.terminate()
        return launch(hinge: "open", library: library)
    }

    func testLoneVideoPlaysOnOpeningAndReplaysInPlace() {
        let library = UUID().uuidString
        let camera = launch(hinge: "closed", library: library)
        XCTAssertTrue(camera.staticTexts["101-0001"].waitForExistence(timeout: 15))
        camera.buttons["Shutter"].press(forDuration: 5)
        let counter = camera.staticTexts["101-0002"]
        XCTAssertTrue(counter.waitForExistence(timeout: 15))
        camera.buttons["Review last picture"].tap()
        XCTAssertTrue(counter.waitForNonExistence(timeout: 3))
        saveScreenshot(named: "camera-movie-playback", settleSeconds: 0)
        XCTAssertTrue(counter.waitForExistence(timeout: 10))
        camera.terminate()

        let app = launch(hinge: "open", library: library)
        let clip = app.descendants(matching: .any)["New video"].firstMatch
        let pause = app.buttons["Pause this video"]
        let play = app.buttons["Play this video"]
        XCTAssertTrue(pause.wait(for: \.isHittable, toEqual: true, timeout: 15))
        XCTAssertTrue(clip.exists)
        saveScreenshot(named: "video-on-open", settleSeconds: 0)
        // Reaching the end without a tap proves the player actually advanced.
        XCTAssertTrue(play.wait(for: \.isHittable, toEqual: true, timeout: 10))
        play.tap()
        XCTAssertTrue(pause.waitForExistence(timeout: 3))
        clip.tap()
        XCTAssertTrue(play.waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Delete this video"].isHittable)
        play.tap()
        XCTAssertTrue(pause.waitForExistence(timeout: 3))
        clip.swipeDown()
        XCTAssertTrue(clip.waitForNonExistence(timeout: 5))
        let saved = app.buttons.matching(identifier: "photo").firstMatch
        XCTAssertTrue(saved.wait(for: \.isHittable, toEqual: true, timeout: 5))
        saved.tap()
        XCTAssertTrue(app.buttons["Share video"].wait(for: \.isHittable, toEqual: true, timeout: 5))
        saveScreenshot(named: "movie-in-viewer", settleSeconds: 0)
        app.buttons["Caption"].tap()
        XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 5))
        app.buttons["Cancel"].tap()
        app.buttons["Back to the drawer"].tap()
        XCTAssertTrue(saved.wait(for: \.isHittable, toEqual: true, timeout: 5))
    }

    func testArrivalCanCancelDeletionAndGoStraightToEditing() {
        let app = oneNewPrint(in: UUID().uuidString)
        let remove = app.buttons["Delete this picture"]
        XCTAssertTrue(remove.wait(for: \.isHittable, toEqual: true, timeout: 15))
        saveScreenshot(named: "arrival-actions")
        remove.tap()
        XCTAssertTrue(app.buttons["Delete Print"].waitForExistence(timeout: 5))
        app.buttons["Cancel"].tap()
        app.buttons["Edit this picture"].tap()
        XCTAssertTrue(app.buttons["Done editing"].waitForExistence(timeout: 8))
        XCTAssertFalse(remove.exists)
    }

    /// An upright phone keeps the bench in tabs. Elsewhere everything is out at once and there is nothing to tap.
    private func bench(_ tab: String, in app: XCUIApplication) {
        let button = app.buttons["bench-\(tab)"]
        if button.waitForExistence(timeout: 1.5) { button.tap() }
    }

    func testAnEditCanBeUndoneAndRedone() {
        continueAfterFailure = false
        let app = oneNewPrint(in: UUID().uuidString)
        let edit = app.buttons["Edit this picture"]
        XCTAssertTrue(edit.wait(for: \.isHittable, toEqual: true, timeout: 15))
        edit.tap()
        let hide = app.buttons["Hide date stamp"], show = app.buttons["Show date stamp"]
        bench("paper", in: app)
        XCTAssertTrue(hide.wait(for: \.isHittable, toEqual: true, timeout: 8))
        saveScreenshot(named: "bench")
        XCTAssertFalse(app.buttons["Undo"].isEnabled)
        hide.tap()
        XCTAssertTrue(show.waitForExistence(timeout: 5))
        app.buttons["Undo"].tap()
        XCTAssertTrue(hide.waitForExistence(timeout: 5))
        app.buttons["Redo"].tap()
        XCTAssertTrue(show.waitForExistence(timeout: 5))
    }

    func testDoubleTapLooksCloserAndThePinchComesBack() { lookCloserAndPinchBack(innerScreen: false) }

    func testPinchComesBackOnTheInnerScreen() {
        let device = XCUIDevice.shared, before = device.orientation
        device.orientation = .landscapeLeft
        defer { device.orientation = before }
        lookCloserAndPinchBack(innerScreen: true)
    }

    private func lookCloserAndPinchBack(innerScreen: Bool) {
        continueAfterFailure = false
        let app = oneNewPrint(in: UUID().uuidString)
        let edit = app.buttons["Edit this picture"]
        XCTAssertTrue(edit.wait(for: \.isHittable, toEqual: true, timeout: 15))
        app.terminate()
        if innerScreen { app.launchArguments += ["-canvas", "YES"] }
        app.launch()
        let photo = app.buttons.matching(identifier: "photo").firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 15))
        photo.tap()
        XCTAssertTrue(edit.wait(for: \.isHittable, toEqual: true, timeout: 10))
        let whole = app.buttons["WHOLE PRINT"]
        let middle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.42))
        middle.doubleTap()
        XCTAssertTrue(whole.waitForExistence(timeout: 5))
        saveScreenshot(named: "looking-closer")
        // Drawn on a smaller simulator, the inner screen has black bars above and below, and a finger that comes
        // down there is outside the app. Both have to be on the picture.
        (innerScreen ? app.images["Picture"] : app).pinch(withScale: 0.3, velocity: -2)
        XCTAssertTrue(whole.waitForNonExistence(timeout: 6))
        XCTAssertTrue(edit.wait(for: \.isHittable, toEqual: true, timeout: 6), "the print is not left stuck")
    }

    func testADeletedPrintCanBePutBack() {
        continueAfterFailure = false
        let app = oneNewPrint(in: UUID().uuidString)
        let remove = app.buttons["Delete this picture"]
        XCTAssertTrue(remove.wait(for: \.isHittable, toEqual: true, timeout: 15))
        remove.tap()
        app.buttons["Delete Print"].tap()
        let back = app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'undo delete'")).firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        saveScreenshot(named: "put-back")
        back.tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'photo' OR label BEGINSWITH 'Photo taken'")).firstMatch.waitForExistence(timeout: 10))
    }

    func testTheCamerasAndTheLooksCanBePutAway() throws {
        guard let folder = ProcessInfo.processInfo.environment["BRING"] else { throw XCTSkip("no test photos") }
        let device = XCUIDevice.shared, orientation = device.orientation
        device.orientation = .landscapeLeft
        defer { device.orientation = orientation }
        let library = UUID().uuidString, app = XCUIApplication()
        app.launchArguments = ["-hinge", "open", "-library", library, "-bringIn", folder]
        app.launch()
        let count = try FileManager.default.contentsOfDirectory(atPath: folder).filter { $0.hasSuffix(".jpg") }.count
        XCTAssertTrue(app.staticTexts["\(count) pictures"].waitForExistence(timeout: 90))
        app.terminate()
        // Two in the bag: the bench offers those and the print's own, and nothing else.
        app.launchArguments = ["-hinge", "open", "-library", library, "-camera", "pink-compact",
                               "-camerasShelved", "(silver-brick,disposable,bw-rangefinder,flip-phone,handheld,camcorder,tough,superzoom,instant)", "-canvas", "YES"]
        app.launch()
        func keepPicture(_ name: String) {
            sleep(2)
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = name; shot.lifetime = .keepAlways; add(shot)
        }
        let cameras = app.buttons["drawer-cameras"], all = app.buttons["Show everything"]
        XCTAssertTrue(cameras.waitForExistence(timeout: 15))
        showCameras(false, in: app)
        let photo = app.buttons.matching(identifier: "photo").firstMatch
        XCTAssertTrue(photo.wait(for: \.isHittable, toEqual: true, timeout: 15))
        XCTAssertFalse(all.exists, "the cameras are away until asked for")
        keepPicture("rail-away")
        let before = photo.frame.minX
        cameras.tap()
        XCTAssertTrue(all.wait(for: \.isHittable, toEqual: true, timeout: 5))
        keepPicture("rail-out")
        XCTAssertGreaterThan(photo.frame.minX, before + 20, "the cameras push the prints over")
        cameras.tap()
        XCTAssertTrue(all.waitForNonExistence(timeout: 5))
        sleep(1)
        XCTAssertEqual(photo.frame.minX, before, accuracy: 2, "nothing of the cameras is left behind")
        photo.tap()
        app.buttons["Edit this picture"].tap()
        let looks = app.buttons["Print it as"], samples = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Look: '"))
        XCTAssertTrue(looks.wait(for: \.isHittable, toEqual: true, timeout: 8))
        keepPicture("looks-out")
        let offered = samples.allElementsBoundByIndex.map(\.label)
        XCTAssertTrue((1...4).contains(offered.count), "\(offered)")
        looks.tap()
        XCTAssertTrue(samples.firstMatch.waitForNonExistence(timeout: 5))
        keepPicture("looks-away")
        looks.tap()
        XCTAssertTrue(samples.firstMatch.waitForExistence(timeout: 5))
        app.buttons["Done editing"].tap()
        app.buttons["Back to the drawer"].tap()
        XCTAssertTrue(cameras.wait(for: \.isHittable, toEqual: true, timeout: 8))
        cameras.tap()
        XCTAssertTrue(all.wait(for: \.isHittable, toEqual: true, timeout: 5))
    }

    func testAnOpenDrawerTurnsWithThePhone() throws {
        // No simulator here can be unfolded or stood on its head, so the fourth way up is checked on a Duo.
        let device = XCUIDevice.shared, orientation = device.orientation
        defer { device.orientation = orientation }
        let app = launch(hinge: "open", library: UUID().uuidString)
        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 15))
        for (turn, tall) in [(UIDeviceOrientation.landscapeLeft, false), (.portrait, true), (.landscapeRight, false), (.portrait, true)] {
            device.orientation = turn
            let turned = expectation(for: NSPredicate { _, _ in (window.frame.height > window.frame.width) == tall }, evaluatedWith: nil)
            wait(for: [turned], timeout: 8)
        }
    }

    func testTheCamerasComingOutKeepThePlaceInALongDrawer() throws {
        guard let folder = ProcessInfo.processInfo.environment["BRING"] else { throw XCTSkip("no test photos") }
        let app = XCUIApplication()
        let library = UUID().uuidString
        app.launchArguments = ["-hinge", "open", "-library", library, "-bringIn", folder, "-printWidth", "220"]
        let device = XCUIDevice.shared, orientation = device.orientation
        device.orientation = .landscapeLeft
        defer { device.orientation = orientation }
        app.launch()
        let count = try FileManager.default.contentsOfDirectory(atPath: folder).filter { $0.hasSuffix(".jpg") }.count
        XCTAssertTrue(app.staticTexts["\(count) pictures"].waitForExistence(timeout: 90))
        func keepPicture(_ name: String) {
            sleep(2)
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = name; shot.lifetime = .keepAlways; add(shot)
        }
        // Opened again, or the last one brought in may be out on its own.
        app.terminate()
        app.launchArguments = ["-hinge", "open", "-library", library, "-printWidth", "220"]
        app.launch()
        sleep(3)
        showCameras(false, in: app)
        app.swipeUp(velocity: .slow); app.swipeUp(velocity: .slow)
        keepPicture("place-before")
        app.buttons["drawer-cameras"].tap()
        XCTAssertTrue(app.buttons["Show everything"].waitForExistence(timeout: 5))
        keepPicture("place-out")
        app.buttons["drawer-cameras"].tap()
        keepPicture("place-after")
    }

    func testUndoDeleteStaysTopRightAndGoesWhenAnotherPrintIsOpened() throws {
        guard let folder = ProcessInfo.processInfo.environment["BRING"] else { throw XCTSkip("no test photos") }
        continueAfterFailure = false
        let library = UUID().uuidString, app = XCUIApplication()
        app.launchArguments = ["-hinge", "open", "-library", library, "-bringIn", folder]
        app.launch()
        let count = try FileManager.default.contentsOfDirectory(atPath: folder).filter { $0.hasSuffix(".jpg") }.count
        XCTAssertTrue(app.staticTexts["\(count) pictures"].waitForExistence(timeout: 90))
        app.terminate()
        app.launchArguments = ["-hinge", "open", "-library", library]
        app.launch()
        let photo = app.buttons.matching(identifier: "photo").firstMatch
        XCTAssertTrue(photo.wait(for: \.isHittable, toEqual: true, timeout: 15))
        photo.tap()
        let undo = app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'undo delete'")).firstMatch
        let delete = app.buttons["Delete"], drawer = app.buttons["Back to the drawer"]
        func remove() {
            XCTAssertTrue(delete.wait(for: \.isHittable, toEqual: true, timeout: 10))
            delete.tap()
            app.buttons["Delete Print"].firstMatch.tap()
            XCTAssertTrue(undo.waitForExistence(timeout: 8))
        }
        func keepPicture(_ name: String) {
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = name; shot.lifetime = .keepAlways; add(shot)
        }
        func isTopRight() {
            let screen = app.windows.firstMatch.frame
            XCTAssertGreaterThan(undo.frame.midX, screen.midX)
            XCTAssertLessThan(undo.frame.maxY, screen.minY + screen.height * 0.3)
        }
        // Over the next print, clear of DELETE.
        remove()
        keepPicture("undo-viewer")
        isTopRight()
        XCTAssertFalse(undo.frame.intersects(delete.frame), "\(undo.frame) lies on \(delete.frame)")
        undo.tap()
        XCTAssertTrue(undo.waitForNonExistence(timeout: 8))
        // In the drawer, and gone once another print is opened.
        remove()
        drawer.tap()
        XCTAssertTrue(photo.wait(for: \.isHittable, toEqual: true, timeout: 4))
        keepPicture("undo-drawer")
        // In the bar, before everything that stays: with a wide screen's long row that can be left of the middle.
        let select = app.buttons["Select pictures"]
        XCTAssertLessThan(undo.frame.maxX, select.frame.minX)
        let photos = app.buttons["Print pictures from Photos"]
        if photos.exists { XCTAssertLessThan(undo.frame.maxX, photos.frame.minX + 1) }
        XCTAssertEqual(undo.frame.midY, select.frame.midY, accuracy: 6, "beside SELECT")
        XCTAssertFalse(undo.frame.intersects(select.frame))
        photo.tap()
        XCTAssertTrue(undo.waitForNonExistence(timeout: 2))
    }

    func testCaptionCannotBeSharedBeforeItIsSaved() {
        continueAfterFailure = false
        let app = oneNewPrint(in: UUID().uuidString)
        let edit = app.buttons["Edit this picture"]
        XCTAssertTrue(edit.wait(for: \.isHittable, toEqual: true, timeout: 15))
        edit.tap()
        let closeBench = app.buttons["Done editing"]
        XCTAssertTrue(closeBench.wait(for: \.isHittable, toEqual: true, timeout: 8))
        // The label glides across as the bench comes out. Press it once it lies still.
        Thread.sleep(forTimeInterval: 1)
        closeBench.tap()
        let share = app.buttons.matching(NSPredicate(format: "label IN %@", ["Share", "Share print"])).firstMatch
        let caption = app.buttons["Caption"]
        // An upright screen has no room for SHARE beside the bench, so it comes back once that is away.
        XCTAssertTrue(share.waitForExistence(timeout: 10))
        XCTAssertTrue(share.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        caption.tap()
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 6))
        field.typeText("Snow day")
        XCTAssertFalse(share.exists)
        app.buttons["Finish writing"].tap()
        XCTAssertTrue(share.wait(for: \.isEnabled, toEqual: true, timeout: 8))
        XCTAssertEqual(caption.value as? String, "Snow day")
        app.terminate()
        app.launch()
        let photo = app.buttons.matching(identifier: "photo").firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 15))
        photo.tap()
        XCTAssertTrue(caption.waitForExistence(timeout: 8))
        XCTAssertEqual(caption.value as? String, "Snow day")
    }

    func testTwistAndCaptionVisibilitySurviveReopening() {
        let app = oneNewPrint(in: UUID().uuidString)
        let edit = app.buttons["Edit this picture"]
        XCTAssertTrue(edit.wait(for: \.isHittable, toEqual: true, timeout: 15))
        edit.tap()
        let hide = app.buttons["Hide caption"], show = app.buttons["Show caption"]
        XCTAssertTrue(hide.wait(for: \.isHittable, toEqual: true, timeout: 8))
        hide.tap()
        XCTAssertTrue(show.waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["Caption"].exists)
        let photo = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Photo taken' AND value BEGINSWITH 'Rotation'")).firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 8))
        XCTAssertEqual(photo.value as? String, "Rotation 0°")
        XCTAssertLessThan(photo.frame.width, app.frame.width)
        XCTAssertLessThan(photo.frame.height, app.frame.height)
        photo.rotate(.pi / 2, withVelocity: 2)
        let rotated = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'Rotation 90°'"), object: photo)
        wait(for: [rotated], timeout: 8)
        let date = app.buttons["Hide date stamp"]
        bench("paper", in: app)
        XCTAssertTrue(date.wait(for: \.isHittable, toEqual: true, timeout: 8))
        date.tap()
        XCTAssertTrue(app.buttons["Show date stamp"].waitForExistence(timeout: 4))
        saveScreenshot(named: "turned-print")
        app.terminate()
        app.launch()
        let first = app.buttons.matching(identifier: "photo").firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 15))
        first.tap()
        XCTAssertTrue(show.wait(for: \.isHittable, toEqual: true, timeout: 8))
        show.tap()
        XCTAssertTrue(app.buttons["Caption"].waitForExistence(timeout: 4))
        edit.tap()
        XCTAssertTrue(photo.waitForExistence(timeout: 8))
        XCTAssertEqual(photo.value as? String, "Rotation 90°")
        let restoreDate = app.buttons["Show date stamp"]
        bench("paper", in: app)
        XCTAssertTrue(restoreDate.wait(for: \.isHittable, toEqual: true, timeout: 8))
        restoreDate.tap()
        XCTAssertTrue(date.waitForExistence(timeout: 4))
        saveScreenshot(named: "caption-restored")
    }

    func testShadowAndHighlightRulersAdjustIndependently() {
        let app = oneNewPrint(in: UUID().uuidString)
        let edit = app.buttons["Edit this picture"]
        XCTAssertTrue(edit.wait(for: \.isHittable, toEqual: true, timeout: 15))
        edit.tap()
        let shadows = app.descendants(matching: .any)["Shadows"].firstMatch
        let highlights = app.descendants(matching: .any)["Highlights"].firstMatch
        bench("light", in: app)
        XCTAssertTrue(shadows.wait(for: \.isHittable, toEqual: true, timeout: 10))
        func slide(_ ruler: XCUIElement, from: CGFloat, to: CGFloat) {
            let a = ruler.coordinate(withNormalizedOffset: CGVector(dx: from, dy: 0.78))
            let b = ruler.coordinate(withNormalizedOffset: CGVector(dx: to, dy: 0.78))
            a.press(forDuration: 0.15, thenDragTo: b)
        }
        slide(shadows, from: 0.8, to: 0.32)
        XCTAssertTrue((shadows.value as? String)?.contains("lighter") == true)
        XCTAssertEqual(highlights.value as? String, "As taken")
        slide(highlights, from: 0.26, to: 0.68)
        XCTAssertTrue((highlights.value as? String)?.contains("softer") == true)
        XCTAssertTrue((shadows.value as? String)?.contains("lighter") == true)
        saveScreenshot(named: "light-rulers")
        shadows.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.78)).doubleTap()
        XCTAssertEqual(shadows.value as? String, "As taken")
        XCTAssertTrue((highlights.value as? String)?.contains("softer") == true)
    }

    func testWideReprintCanShowTheWholeOriginalAndReturnToCameraFraming() {
        let library = UUID().uuidString
        let camera = launch(hinge: "closed", library: library)
        XCTAssertTrue(camera.staticTexts["101-0001"].waitForExistence(timeout: 15))
        camera.buttons["Shutter"].tap()
        XCTAssertTrue(camera.staticTexts["101-0002"].waitForExistence(timeout: 15))
        camera.terminate()
        let app = XCUIApplication()
        app.launchArguments = ["-hinge", "open", "-library", library, "-camera", "pink-compact", "-cameraPacks", "all"]
        app.launch()
        let edit = app.buttons["Edit this picture"]
        XCTAssertTrue(edit.wait(for: \.isHittable, toEqual: true, timeout: 15))
        edit.tap()
        let wide = app.buttons["Look: Marquee X"]
        XCTAssertTrue(wide.waitForExistence(timeout: 8))
        wide.tap()
        bench("shape", in: app)
        let full = app.buttons["Full frame"]
        XCTAssertTrue(full.waitForExistence(timeout: 10))
        full.tap()
        XCTAssertTrue(full.wait(for: \.isSelected, toEqual: true, timeout: 8))
        saveScreenshot(named: "marquee-full")
        let gate = app.buttons["Shape: Camera"]
        gate.tap()
        XCTAssertTrue(gate.wait(for: \.isSelected, toEqual: true, timeout: 8))
        XCTAssertFalse(full.isSelected)
        saveScreenshot(named: "marquee-camera")
    }

    func testArrivalDeletionSurvivesReopening() {
        let library = UUID().uuidString
        let app = oneNewPrint(in: library)
        let remove = app.buttons["Delete this picture"]
        XCTAssertTrue(remove.wait(for: \.isHittable, toEqual: true, timeout: 15))
        remove.tap()
        app.buttons["Delete Print"].tap()
        let empty = app.staticTexts["Nothing here yet. Close the phone and take a picture."]
        XCTAssertTrue(empty.waitForExistence(timeout: 5))
        XCTAssertFalse(remove.exists)
        app.terminate()
        app.launch()
        XCTAssertTrue(empty.waitForExistence(timeout: 12))
    }

    func testSingleShotThroughTheRegularPhoneDrawerButton() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-library", UUID().uuidString, "-camera", "pink-compact"]
        app.launch()
        let size = app.frame.size
        // The Duo cover and iPad are both much squarer than a regular iPhone.
        guard max(size.width, size.height) > 1.7 * min(size.width, size.height) else {
            throw XCTSkip("Requires a regular iPhone")
        }
        XCTAssertTrue(app.staticTexts["101-0001"].waitForExistence(timeout: 15))
        app.buttons["Shutter"].tap()
        XCTAssertTrue(app.staticTexts["101-0002"].waitForExistence(timeout: 15))
        let drawer = app.buttons["Open the drawer"]
        XCTAssertTrue(app.frame.contains(drawer.frame))
        XCTAssertTrue(drawer.isHittable)
        saveScreenshot(named: "regular-phone-camera")
        drawer.tap()
        let edit = app.buttons["Edit this picture"]
        XCTAssertTrue(edit.wait(for: \.isHittable, toEqual: true, timeout: 15))
        XCTAssertTrue(app.buttons["Delete this picture"].isHittable)
        saveScreenshot(named: "regular-phone-arrival")
        edit.tap()
        XCTAssertTrue(app.buttons["Done editing"].waitForExistence(timeout: 8))
    }

    func testInstantArrivalFitsTheOpenDuoAndCanGoInTheDrawer() throws {
        guard let folder = ProcessInfo.processInfo.environment["BRING"],
              FileManager.default.fileExists(atPath: folder + "/instant.jpg") else { throw XCTSkip("no instant fixture") }
        let app = XCUIApplication()
        app.launchArguments = ["-hinge", "open", "-canvas", "YES", "-library", UUID().uuidString,
                               "-bringIn", folder, "-arrive", "instant"]
        app.launch()
        let drawer = app.buttons["Put it in the drawer"]
        XCTAssertTrue(drawer.wait(for: \.isHittable, toEqual: true, timeout: 60))
        saveScreenshot(named: "instant-open-duo")
        XCTAssertTrue(app.buttons["Edit this picture"].isHittable)
        XCTAssertTrue(app.buttons["Delete this picture"].isHittable)
        let print = app.descendants(matching: .any)["New photo"]
        XCTAssertTrue(print.exists)
        XCTAssertLessThan(print.frame.maxY, drawer.frame.minY)
        drawer.tap()
        XCTAssertTrue(drawer.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons.matching(identifier: "photo").firstMatch.waitForExistence(timeout: 5))
    }

    func testSelectionSavesOriginalsAndStillOffersFinishedPrints() throws {
        guard let folder = ProcessInfo.processInfo.environment["BRING"] else { throw XCTSkip("no test photos") }
        let app = XCUIApplication()
        app.launchArguments = ["-hinge", "open", "-library", UUID().uuidString, "-bringIn", folder, "-selectFirst", "2"]
        app.launch()
        let originals = app.buttons["Save unfiltered photos to Photos"]
        XCTAssertTrue(originals.wait(for: \.isHittable, toEqual: true, timeout: 60))
        saveScreenshot(named: "selection-originals")
        originals.tap()
        XCTAssertTrue(app.staticTexts["Saved 2 unfiltered JPEGs to Photos."].waitForExistence(timeout: 45))
        XCTAssertFalse(originals.isEnabled)
        let prints = app.buttons["Save the picked ones to Photos"]
        XCTAssertTrue(prints.isEnabled)
        prints.tap()
        XCTAssertTrue(app.staticTexts["Saved 2 to Photos."].waitForExistence(timeout: 45))
        XCTAssertFalse(originals.isEnabled)
        XCTAssertFalse(prints.isEnabled)
    }

    func testEmptyScrapbookSaysWhatToDo() {
        let app = launch(hinge: "open", library: UUID().uuidString)
        XCTAssertTrue(app.staticTexts["Nothing here yet. Close the phone and take a picture."].waitForExistence(timeout: 15))
    }

    func testEarlyCameraChangeBeforeNeighbourPreviewsAreWarm() {
        let app = XCUIApplication()
        app.launchArguments = ["-hinge", "closed", "-library", UUID().uuidString,
                               "-camera", "pink-compact", "-swapAfter", "0.7"]
        app.launch()
        XCTAssertTrue(app.staticTexts["ARGENTA 2.0"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["Shutter"].isHittable)
        app.swipeRight()
        XCTAssertTrue(app.staticTexts["PIXIE P80"].waitForExistence(timeout: 5))
    }

    func testCompletedSwipeStillChangesCamerasWithoutASnapshot() {
        let app = XCUIApplication()
        app.launchArguments = ["-hinge", "closed", "-library", UUID().uuidString,
                               "-camera", "pink-compact", "-skipSlideStills"]
        app.launch()
        XCTAssertTrue(app.staticTexts["PIXIE P80"].waitForExistence(timeout: 15))
        app.swipeLeft()
        XCTAssertTrue(app.staticTexts["ARGENTA 2.0"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Shutter"].isHittable)
        app.swipeRight()
        XCTAssertTrue(app.staticTexts["PIXIE P80"].waitForExistence(timeout: 8))
    }

    private let packCameras = [
        ("cinema-blockbuster", "Marquee X"), ("cinema-storybook", "Storybook 35"),
        ("cinema-midnight", "Nocturne 500T"), ("cinema-dreamscape", "Reverie S"),
        ("cinema-grindhouse", "Ripcord 16R"), ("professional-sitter", "Sitter 400"),
        ("digicam-spark", "Spark S3"), ("analog-attic", "Attic 36"),
        ("instant-peel", "Peel 88"), ("experimental-ember", "Ember")
    ]

    /// Pick up the last default camera, run through the whole extra shelf
    /// without relaunching, and check every shot survives opening the drawer.
    func testOneContinuousTripThroughTheExtraCameras() {
        let library = UUID().uuidString
        let app = XCUIApplication()
        app.launchArguments = ["-hinge", "closed", "-library", library, "-cameraPacks", "all",
                               "-camera", "superzoom", "-camerasShelved", "()", "-cameraOrder", "()"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Vesper 35"].waitForExistence(timeout: 15))
        // Start on the body, clear of the buttons and dials that own their drags.
        func nextCamera(_ title: String) {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: 0.54))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.54))
            start.press(forDuration: 0.08, thenDragTo: end)
            guard app.staticTexts[title].waitForExistence(timeout: 10) else {
                add(XCTAttachment(screenshot: XCUIScreen.main.screenshot()))
                XCTFail("Expected \(title), found \(app.staticTexts.allElementsBoundByIndex.map(\.label))")
                return
            }
        }
        for (_, title) in packCameras {
            nextCamera(title)
            let shutter = app.buttons["Shutter"].firstMatch
            XCTAssertTrue(shutter.wait(for: \.isHittable, toEqual: true, timeout: 5))
            shutter.tap()
            let saved = expectation(for: NSPredicate(format: "value == %@", "1 photo taken"), evaluatedWith: shutter)
            XCTAssertEqual(XCTWaiter().wait(for: [saved], timeout: 15), .completed, title)
        }
        nextCamera("PIXIE P80")
        app.terminate()
        let drawer = launch(hinge: "open", library: library)
        XCTAssertTrue(drawer.staticTexts["\(packCameras.count) pictures"].waitForExistence(timeout: 15))
        saveScreenshot(named: "all-pack-prints")
    }

    func testPackBodyContactSheet() throws {
        guard ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] != nil else {
            throw XCTSkip("Set TEST_RUNNER_SCREENSHOT_DIR to capture the ten pack prototypes")
        }
        for (id, title) in packCameras {
            let app = XCUIApplication()
            app.launchArguments = ["-hinge", "closed", "-library", UUID().uuidString,
                                   "-cameraPacks", "all", "-camera", id, "-camerasShelved", "()", "-cameraOrder", "()"]
            app.launch()
            XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 15), title)
            XCTAssertTrue(app.buttons["Shutter"].waitForExistence(timeout: 8))
            let flash = app.buttons["Flash"]
            XCTAssertTrue(flash.waitForExistence(timeout: 5))
            saveScreenshot(named: id)
            flash.tap()
            expectFlash(flash, "On")
            saveScreenshot(named: id + "-flash")
            app.terminate()
        }
    }

    private func expectFlash(_ flash: XCUIElement, _ value: String) {
        let changed = expectation(for: NSPredicate(format: "value == %@", value), evaluatedWith: flash)
        wait(for: [changed], timeout: 5)
    }

    func testCinemaFlashSlidesAndFollowsTheOtherCameras() {
        let app = XCUIApplication()
        app.launchArguments = ["-hinge", "closed", "-library", UUID().uuidString,
                               "-cameraPacks", "cinema", "-camera", "cinema-blockbuster", "-camerasShelved", "()", "-cameraOrder", "()"]
        app.launch()
        let flash = app.buttons["Flash"]
        XCTAssertTrue(flash.waitForExistence(timeout: 15))
        expectFlash(flash, "Off")
        flash.tap()
        expectFlash(flash, "On")
        app.swipeLeft()
        XCTAssertTrue(app.staticTexts["Storybook 35"].waitForExistence(timeout: 8))
        expectFlash(flash, "On")
        let left = flash.coordinate(withNormalizedOffset: CGVector(dx: 0.22, dy: 0.5))
        let right = flash.coordinate(withNormalizedOffset: CGVector(dx: 0.78, dy: 0.5))
        right.press(forDuration: 0.12, thenDragTo: left)
        expectFlash(flash, "Off")
        left.press(forDuration: 0.12, thenDragTo: right)
        expectFlash(flash, "On")
        XCTAssertTrue(app.staticTexts["Storybook 35"].exists)
        app.swipeRight()
        XCTAssertTrue(app.staticTexts["Marquee X"].waitForExistence(timeout: 8))
        expectFlash(flash, "On")
        flash.tap()
        expectFlash(flash, "Off")
    }

    func testSwipingPicksUpTheNextCameraAndWrapsAround() {
        let app = launch(hinge: "closed", library: UUID().uuidString)
        XCTAssertTrue(app.staticTexts["PIXIE P80"].waitForExistence(timeout: 15))
        app.swipeLeft()
        XCTAssertTrue(app.staticTexts["ARGENTA 2.0"].waitForExistence(timeout: 5), "swiping left brings the next camera")
        XCTAssertFalse(app.staticTexts["PIXIE P80"].exists)
        app.swipeRight()
        XCTAssertTrue(app.staticTexts["PIXIE P80"].waitForExistence(timeout: 5))
        app.swipeRight()
        XCTAssertTrue(app.staticTexts["Vesper 35"].waitForExistence(timeout: 5), "swiping back from the first camera wraps to the last")
    }

    func testEveryCameraTakesAPictureThatReachesTheScrapbook() {
        let library = UUID().uuidString
        let cameras = ["pink-compact", "silver-brick", "disposable", "instant", "flip-phone",
                       "camcorder", "toy", "bw-rangefinder", "tough", "superzoom"]
        for camera in cameras {
            let app = launch(hinge: "closed", library: library, camera: camera)
            let shutter = app.buttons["Shutter"].firstMatch
            XCTAssertTrue(shutter.waitForExistence(timeout: 15), "\(camera) has a shutter")
            // The handheld console never had a flash.
            if camera != "flip-phone" { XCTAssertTrue(app.buttons["Flash"].firstMatch.exists, "\(camera) has a flash control") }
            XCTAssertTrue(app.buttons["Self-timer"].firstMatch.exists, "\(camera) has a self-timer")
            XCTAssertTrue(app.buttons["Front camera"].firstMatch.exists, "\(camera) has a selfie button")
            XCTAssertTrue(app.buttons["Turn camera around"].firstMatch.exists, "\(camera) turns round when its lens is tapped")
            shutter.tap()
            let saved = expectation(for: NSPredicate(format: "value == %@", "1 photo taken"), evaluatedWith: shutter)
            XCTAssertEqual(XCTWaiter().wait(for: [saved], timeout: 15), .completed, "\(camera) saved its exposure")
            app.terminate()
        }
        let app = launch(hinge: "open", library: library)
        let photos = app.buttons.matching(identifier: "photo")
        XCTAssertTrue(photos.firstMatch.waitForExistence(timeout: 15))
        // The desk only builds the prints that are on screen, so check its own tally instead of counting them.
        XCTAssertTrue(app.staticTexts["\(cameras.count) pictures"].waitForExistence(timeout: 5), "one picture from each camera")
        saveScreenshot(named: "scrapbook-all-cameras")
    }

    func testHeldPrintActionsStayOnScreenAtBothEdges() throws {
        guard let folder = ProcessInfo.processInfo.environment["BRING"] else { throw XCTSkip("no test photos") }
        let library = UUID().uuidString
        let app = XCUIApplication()
        app.launchArguments = ["-hinge", "open", "-library", library, "-bringIn", folder, "-printWidth", "84"]
        app.launch()
        let count = try FileManager.default.contentsOfDirectory(atPath: folder).filter { $0.hasSuffix(".jpg") }.count
        XCTAssertTrue(app.staticTexts["\(count) pictures"].waitForExistence(timeout: 90))
        app.terminate()
        app.launchArguments = ["-hinge", "open", "-library", library, "-printWidth", "84"]
        app.launch()
        let photos = app.buttons.matching(identifier: "photo")
        XCTAssertTrue(photos.firstMatch.wait(for: \.isHittable, toEqual: true, timeout: 15))
        let row = photos.allElementsBoundByIndex.filter { abs($0.frame.midY - photos.firstMatch.frame.midY) < 45 }
        let left = try XCTUnwrap(row.min { $0.frame.midX < $1.frame.midX })
        let right = try XCTUnwrap(row.max { $0.frame.midX < $1.frame.midX })
        XCTAssertGreaterThan(right.frame.midX, left.frame.midX)
        for (side, print) in [("left", left), ("right", right)] {
            print.press(forDuration: 0.9)
            let star = app.buttons["STAR"], delete = app.buttons["DELETE"]
            XCTAssertTrue(star.waitForExistence(timeout: 4))
            saveScreenshot(named: "menu-\(side)", settleSeconds: 0)
            XCTAssertGreaterThanOrEqual(star.frame.minX, app.frame.minX)
            XCTAssertLessThanOrEqual(delete.frame.maxX, app.frame.maxX)
            XCTAssertTrue(star.isHittable && delete.isHittable)
            delete.tap()
            XCTAssertTrue(app.buttons["Delete Print"].waitForExistence(timeout: 4))
            app.buttons["Cancel"].tap()
        }
    }

    /// Needs a folder of pictures to fill the drawer: run with TEST_RUNNER_BRING=<folder of .jpg files>.
    func testADrawerBeingPickedFromStillScrollsAndAHeldPrintKeepsItsMenu() throws {
        guard let folder = ProcessInfo.processInfo.environment["BRING"] else { throw XCTSkip("no folder of pictures given") }
        let library = "ui-\(UUID().uuidString.prefix(6))"
        var app = XCUIApplication()
        app.launchArguments = ["-hinge", "open", "-library", library, "-bringIn", folder]
        app.launch()
        let photos = app.buttons.matching(identifier: "photo")
        XCTAssertTrue(photos.firstMatch.waitForExistence(timeout: 30))
        let count = try FileManager.default.contentsOfDirectory(atPath: folder).filter { $0.hasSuffix(".jpg") }.count
        XCTAssertTrue(app.staticTexts["\(count) pictures"].waitForExistence(timeout: 180))
        app.terminate()
        app = launch(hinge: "open", library: library)
        XCTAssertTrue(photos.firstMatch.waitForExistence(timeout: 15))

        // Held, a print shows its menu, and the menu is still there after the finger is lifted.
        photos.element(boundBy: 1).press(forDuration: 1.0)
        sleep(1)
        saveScreenshot(named: "hold")
        XCTAssertTrue(app.buttons["STAR"].exists, "the menu stays after letting go")
        // A tap on the bare wood puts it away, and holding brings it back.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["STAR"].waitForNonExistence(timeout: 3), "a tap anywhere puts the menu away")
        XCTAssertFalse(app.buttons["Save to Photos"].exists, "and does nothing else")
        photos.element(boundBy: 1).press(forDuration: 1.0)
        XCTAssertTrue(app.buttons["STAR"].waitForExistence(timeout: 3))
        app.buttons["STAR"].tap()
        XCTAssertTrue(app.buttons["STAR"].waitForNonExistence(timeout: 3))

        // While picking, a finger moved up the screen from on top of a print scrolls and picks nothing.
        app.buttons["Select pictures"].tap()
        let first = photos.firstMatch, before = first.frame.minY
        photos.element(boundBy: 1).swipeUp()
        sleep(1)
        saveScreenshot(named: "scrolled")
        XCTAssertTrue(!first.exists || first.frame.minY < before - 40, "the drawer scrolled")
        XCTAssertTrue(app.staticTexts["Tap or sweep to pick"].exists, "nothing was picked by scrolling")

        app.buttons["Stop selecting"].tap()
        let extraSwipes = min(8, count / 20)
        for _ in 0..<extraSwipes { app.swipeUp() }
        for _ in 0..<(extraSwipes + 3) { app.swipeDown() }
        photos.element(boundBy: 1).press(forDuration: 1)
        XCTAssertTrue(app.buttons["UNSTAR"].waitForExistence(timeout: 5), "the starred print returned")
        let share = app.buttons["Share print"]
        XCTAssertTrue(share.wait(for: \.isEnabled, toEqual: true, timeout: 10), "the returned print has its image")
    }

    func testLastRowClearsSelectionBarAfterScrollingStops() throws {
        guard let folder = ProcessInfo.processInfo.environment["BRING"] else { throw XCTSkip("no test photos") }
        let app = XCUIApplication()
        app.launchArguments = ["-hinge", "absent", "-padDrawer", "YES", "-sideways", "YES",
                               "-library", "last-row-\(UUID())", "-bringIn", folder, "-selectFirst", "3", "-printWidth", "160"]
        app.launch()
        XCTAssertTrue(app.staticTexts["3 picked"].waitForExistence(timeout: 180))
        // A small phone fits fewer prints per row. Scroll until the bottom print stops moving.
        let prints = app.buttons.matching(identifier: "photo")
        var previous: CGFloat?
        for _ in 0..<10 {
            app.swipeUp(velocity: .fast)
            let edge = try XCTUnwrap(prints.allElementsBoundByIndex.last).frame.maxY
            if let previous, abs(previous - edge) < 1, edge < app.frame.maxY { break }
            previous = edge
        }
        saveScreenshot(named: "last-row")
        let bottom = try XCTUnwrap(prints.allElementsBoundByIndex.max { $0.frame.maxY < $1.frame.maxY })
        let share = app.buttons["Share selection"]
        XCTAssertLessThan(bottom.frame.maxY, share.frame.minY, "The whole print clears the selection controls at rest")
        XCTAssertTrue(bottom.isHittable)
        bottom.tap()
        XCTAssertTrue(app.staticTexts["4 picked"].waitForExistence(timeout: 3))
    }

    func testOnlyMultiplePhotosOfferTheBoothAndTheStripCanBeShared() throws {
        guard let folder = ProcessInfo.processInfo.environment["BRING"] else { throw XCTSkip("no test photos") }
        let library = "strip-\(UUID())"
        let app = XCUIApplication()
        app.launchArguments = ["-hinge", "open", "-library", library, "-bringIn", folder]
        app.launch()
        let count = try FileManager.default.contentsOfDirectory(atPath: folder).filter { $0.hasSuffix(".jpg") }.count
        XCTAssertTrue(app.staticTexts["\(count) pictures"].waitForExistence(timeout: 180))
        app.terminate()
        app.launchArguments = ["-hinge", "open", "-library", library, "-selectFirst", "YES"]
        app.launch()

        let share = app.buttons["Share selection"]
        XCTAssertTrue(share.waitForExistence(timeout: 15))
        share.tap()
        let systemShare = app.otherElements["ActivityListView"].firstMatch
        XCTAssertTrue(systemShare.waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertFalse(app.buttons["Make photo strip"].exists)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.12)).tap()
        XCTAssertTrue(systemShare.waitForNonExistence(timeout: 5))
        let photos = app.buttons.matching(identifier: "photo")
        photos.element(boundBy: 1).tap()
        XCTAssertTrue(app.staticTexts["2 picked"].waitForExistence(timeout: 5))
        share.tap()
        XCTAssertTrue(app.buttons["Share photos separately"].waitForExistence(timeout: 5))
        app.buttons["Make photo strip"].tap()
        let output = app.buttons["Share photo strip"]
        XCTAssertTrue(output.waitForExistence(timeout: 30))
        saveScreenshot(named: "photo-strip")
        let strip = app.buttons["Photo strip, 2 pictures"]
        strip.tap()
        XCTAssertEqual(strip.value as? String, "Enlarged")
        output.tap()
        XCTAssertTrue(systemShare.waitForExistence(timeout: 15), app.debugDescription)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.12)).tap()
        XCTAssertTrue(systemShare.waitForNonExistence(timeout: 5))
        app.buttons["DONE"].tap()
        XCTAssertTrue(app.staticTexts["2 picked"].waitForExistence(timeout: 5))
        share.tap()
        app.buttons["Share photos separately"].tap()
        XCTAssertTrue(systemShare.waitForExistence(timeout: 20), app.debugDescription)
    }

    func testFiveSelectedPhotosMakeTwoPrintableStrips() throws {
        guard let folder = ProcessInfo.processInfo.environment["BRING"] else { throw XCTSkip("no test photos") }
        let app = XCUIApplication()
        let library = "strip-\(UUID())"
        app.launchArguments = ["-hinge", "open", "-library", library, "-bringIn", folder, "-selectFirst", "YES"]
        app.launch()
        XCTAssertTrue(app.staticTexts["1 picked"].waitForExistence(timeout: 60))
        app.terminate()
        app.launchArguments = ["-hinge", "open", "-library", library, "-selectFirst", "5"]
        app.launch()
        XCTAssertTrue(app.staticTexts["5 picked"].waitForExistence(timeout: 15))
        app.buttons["Share selection"].tap()
        app.buttons["Make photo strip"].tap()
        XCTAssertTrue(app.buttons["Photo strip, 3 pictures"].waitForExistence(timeout: 30))
        app.buttons["Next strip"].tap()
        XCTAssertTrue(app.staticTexts["Strip 2 of 2"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Photo strip, 2 pictures"].waitForExistence(timeout: 30))
        app.buttons["Share photo strip"].tap()
        XCTAssertTrue(app.otherElements["ActivityListView"].firstMatch.waitForExistence(timeout: 20))
    }

    func testUseAndShelveBuiltInCameraWithoutDragging() {
        let app = XCUIApplication()
        app.launchArguments = ["-library", UUID().uuidString, "-camera", "pink-compact",
                               "-hinge", "absent", "-padDrawer", "YES", "-bagFirst", "YES",
                               "-camerasFound", "()", "-camerasShelved", "()", "-cameraOrder", "()"]
        app.launch()
        defer { app.terminate() }
        let camera = app.buttons["bag-disposable"]
        XCTAssertTrue(camera.waitForExistence(timeout: 15))
        saveScreenshot(named: "direct-bag-actions")
        camera.tap()
        let move = app.buttons["lifted-move"]
        XCTAssertTrue(move.waitForExistence(timeout: 8))
        saveScreenshot(named: "lifted-camera")
        if !move.isHittable { app.swipeUp() }
        move.tap()
        app.buttons["‹ BACK"].tap()
        // This fixture has all ten cameras. Its lazy grid does not create
        // the shelved row until we scroll down to it.
        let use = app.buttons["use-disposable"]
        for _ in 0..<6 {
            if camera.exists && camera.value as? String == "On the shelf" && use.isHittable { break }
            app.swipeUp()
        }
        XCTAssertEqual(camera.value as? String, "On the shelf")
        XCTAssertTrue(use.isHittable)
        use.tap()
        XCTAssertTrue(app.buttons["Film wheel"].waitForExistence(timeout: 10))
    }

    func testBagLabelsDefaultAndExtraCamerasEvenWhenThePackIsShelved() {
        let app = XCUIApplication()
        app.launchArguments = ["-hinge", "open", "-library", UUID().uuidString, "-bagFirst", "YES",
                               "-cameraPacks", "professional", "-camerasFound", "()",
                               "-camerasShelved", "(\"professional-sitter\")"]
        app.launch()
        let note = app.staticTexts["bag-pack-note"]
        XCTAssertTrue(note.waitForExistence(timeout: 15))
        XCTAssertTrue(note.label.contains("10 default cameras"))
        XCTAssertTrue(note.label.contains("sold separately"))
        let included = app.descendants(matching: .any)["bag-pink-compact"]
        XCTAssertTrue(included.waitForExistence(timeout: 5))
        XCTAssertTrue(included.label.contains("Default"))
        XCTAssertEqual(included.value as? String, "In the bag")
        saveScreenshot(named: "bag-pack-badges")
        let extra = app.descendants(matching: .any)["bag-professional-sitter"]
        if !extra.exists { app.swipeUp() }
        XCTAssertTrue(extra.waitForExistence(timeout: 5))
        XCTAssertTrue(extra.label.contains("Extra pack"))
        XCTAssertEqual(extra.value as? String, "On the shelf")
    }

    /// A camera held and dragged below the shelf's label is left at home; dragged back above it, it is carried again.
    func testACameraIsDraggedToTheShelfAndBackToTheBag() {
        let app = XCUIApplication()
        app.launchArguments = ["-hinge", "open", "-library", UUID().uuidString, "-bagFirst", "YES",
                               "-camerasFound", "()", "-camerasShelved", "()", "-cameraOrder", "()"]
        app.launch()
        let camera = app.descendants(matching: .any)["bag-disposable"]
        XCTAssertTrue(camera.waitForExistence(timeout: 15), "the cameras lie in the bag")
        XCTAssertEqual(camera.value as? String, "In the bag")
        saveScreenshot(named: "bag")

        let shelf = app.staticTexts["ON THE SHELF"]
        let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95))
        let down = shelf.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1.3))
        camera.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
            .press(forDuration: 0.7, thenDragTo: down.screenPoint.y < bottom.screenPoint.y ? down : bottom)
        XCTAssertEqual(camera.value as? String, "On the shelf", "held and dragged below the shelf's label, it is left at home")
        XCTAssertFalse(camera.label.contains("Default"), "with no packs, every camera is a default one")
        // The camera can be partially visible on a shallow screen. Reveal it
        // before starting the return drag, then aim at the bag or its top strip.
        print("Shelved camera \(camera.frame), visible screen \(app.frame)")
        if !app.frame.contains(camera.frame) { app.swipeUp() }
        XCTAssertTrue(camera.isHittable)
        saveScreenshot(named: "bag-one-shelved")
        let bag = app.staticTexts["IN THE BAG"]
        let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05))
        let up = bag.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        camera.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
            .press(forDuration: 0.7, thenDragTo: up.screenPoint.y > top.screenPoint.y ? up : top)
        XCTAssertEqual(camera.value as? String, "In the bag", "dragged back above the shelf's label, it is carried again")

        // A tap, not a hold, opens the camera to be set up, with the sample picture. (A moment after
        // putting it down: a touch in the instant a camera is let go is taken as part of letting go.)
        sleep(1)
        camera.tap()
        XCTAssertTrue(app.buttons["‹ BACK"].waitForExistence(timeout: 5))
    }

    func testPrintBadgeFollowsTheAppliedLookAfterReopening() {
        let library = UUID().uuidString
        let app = XCUIApplication()
        app.launchArguments = ["-hinge", "closed", "-library", library, "-camera", "pink-compact"]
        if let picture = ProcessInfo.processInfo.environment["DEMO_PICTURE"] {
            app.launchArguments += ["-demoPicture", picture]
        }
        app.launch()
        let shutter = app.buttons["Shutter"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 15))
        for counter in ["101-0002", "101-0003"] {
            shutter.tap()
            XCTAssertTrue(app.staticTexts[counter].waitForExistence(timeout: 15))
        }

        app.terminate()
        app.launchArguments = ["-hinge", "open", "-library", library, "-camera", "pink-compact"]
        app.launch()
        let firstPrint = app.buttons.matching(identifier: "photo").firstMatch
        XCTAssertTrue(firstPrint.waitForExistence(timeout: 15))
        firstPrint.tap()
        let pixie = app.images["Camera look: Pixie P80"]
        let pocketron = app.images["Camera look: Pocketron"]
        XCTAssertTrue(pixie.waitForExistence(timeout: 15))
        app.buttons["Edit this picture"].tap()
        let look = app.buttons["Look: Pocketron"]
        XCTAssertTrue(look.wait(for: \.isHittable, toEqual: true, timeout: 5))
        look.tap()
        XCTAssertTrue(pocketron.waitForExistence(timeout: 10))
        XCTAssertFalse(pixie.exists)

        app.terminate()
        app.launch()
        XCTAssertTrue(firstPrint.waitForExistence(timeout: 15))
        firstPrint.tap()
        XCTAssertTrue(pocketron.waitForExistence(timeout: 15))
        saveScreenshot(named: "applied-camera-badge")
    }

    func testFoundCameraMakesATestPrintWithoutAddingAPhoto() {
        let library = UUID().uuidString
        let app = XCUIApplication()
        app.launchArguments = ["-hinge", "closed", "-library", library, "-camera", "pink-compact"]
        if let picture = ProcessInfo.processInfo.environment["DEMO_PICTURE"] {
            app.launchArguments += ["-demoPicture", picture]
        }
        app.launch()
        let shutter = app.buttons["Shutter"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 15))
        for counter in ["101-0002", "101-0003", "101-0004"] {
            shutter.tap()
            XCTAssertTrue(app.staticTexts[counter].waitForExistence(timeout: 15))
        }
        app.terminate()

        // Show the first find against a real three-picture drawer, regardless of previous test runs.
        app.launchArguments = ["-hinge", "open", "-library", library, "-turnedUp", "flip-phone"]
        app.launch()
        let tryShutter = app.buttons["TRY SHUTTER"]
        XCTAssertTrue(tryShutter.waitForExistence(timeout: 15))
        tryShutter.tap()
        let testPrint = app.descendants(matching: .any)["Your latest photo as a Pocketron test print"].firstMatch
        XCTAssertTrue(testPrint.waitForExistence(timeout: 5))
        saveScreenshot(named: "HandMeDown-Pocketron-test-print")
        app.buttons["SEE CAMERA"].tap()
        XCTAssertTrue(testPrint.waitForNonExistence(timeout: 5))
        app.buttons["GOT IT"].tap()
        XCTAssertTrue(tryShutter.waitForNonExistence(timeout: 5))

        app.terminate()
        app.launchArguments = ["-hinge", "open", "-library", library]
        app.launch()
        XCTAssertTrue(app.staticTexts["3 pictures"].waitForExistence(timeout: 15))
    }

    /// Every camera opened from the bag, one after another, shows the sample picture as it takes it.
    func testEachCameraOpenedFromTheBagShowsItsSamplePicture() throws {
        let library = UUID().uuidString
        let cameraApp = launch(hinge: "closed", library: library)
        let shutter = cameraApp.buttons["Shutter"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 15))
        shutter.tap()
        XCTAssertTrue(cameraApp.staticTexts["101-0002"].waitForExistence(timeout: 15))
        cameraApp.terminate()
        let app = XCUIApplication()
        app.launchArguments = ["-hinge", "open", "-library", library, "-bagFirst", "YES"]
        app.launch()
        let cameras = ["pink-compact", "disposable", "instant"].map { app.descendants(matching: .any)["bag-\($0)"] }
        XCTAssertTrue(cameras[0].waitForExistence(timeout: 15))
        let picture = app.descendants(matching: .any)["tuner-picture"]
        for round in 0..<4 {
            for camera in cameras {
                camera.tap()
                XCTAssertTrue(picture.waitForExistence(timeout: 5), "the captured print is available for tuning")
                let shown = NSPredicate(format: "value == %@", "Shown")
                let arrived = XCTWaiter().wait(for: [expectation(for: shown, evaluatedWith: picture)], timeout: 6) == .completed
                if !arrived { saveScreenshot(named: "missing-\(round)-\(camera.identifier)") }
                XCTAssertTrue(arrived, "round \(round): \(camera.identifier) shows its sample picture")
                app.buttons["‹ BACK"].tap()
                XCTAssertTrue(picture.waitForNonExistence(timeout: 3))
            }
        }
    }
}
