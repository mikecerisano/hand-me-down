import XCTest
import UIKit

@MainActor
final class WorkshopUITests: XCTestCase {
    private func tap(_ element: XCUIElement, timeout: TimeInterval = 14,
                     file:StaticString = #filePath, line:UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout:timeout), "Missing \(element)",file:file,line:line)
        element.tap()
    }

    // WebKit exposes aria-pressed items as toggles on some OS versions.
    private func control(_ app:XCUIApplication,_ title:String) -> XCUIElement {
        app.descendants(matching:.any).matching(NSPredicate(format:"label == %@",title)).firstMatch
    }

    private func photo(_ title:String){
        let attachment = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
        attachment.name=title
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func expectLive(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let shutter = app.buttons["workshop-shutter"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 30), file: file, line: line)
        XCTAssertTrue(shutter.wait(for: \.isEnabled, toEqual: true, timeout: 12), file: file, line: line)
    }

    // Opt in on a networked simulator. Only fetch the public starter recipe.
    func testGalleryStarterOpensAndTries() throws {
        guard ProcessInfo.processInfo.environment["HMD_GALLERY"] == "1" else {
            throw XCTSkip("Set TEST_RUNNER_HMD_GALLERY=1 for the public gallery smoke test.")
        }
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-library", UUID().uuidString, "-hinge", "absent", "-padDrawer", "NO"]
        defer { app.terminate() }
        app.open(try XCTUnwrap(URL(string: "handmedown://camera/rink-rat-98")))
        tap(control(app, "Lens"), timeout: 40)
        XCTAssertGreaterThan(app.frame.height, app.frame.width)
        photo("Gallery link in portrait")
        tap(control(app, "Try"))
        expectLive(app)
        XCTAssertTrue(app.staticTexts["Rink Rat 98"].exists)
        tap(app.buttons["workshop-edit"])
        XCTAssertTrue(control(app, "Lens").waitForExistence(timeout: 15))
    }

    func testCommunityFromBagAndSubmitFromEditor() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-library", UUID().uuidString, "-padDrawer", "YES", "-hinge", "absent", "-bagFirst", "YES"]
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["open-community"].waitForExistence(timeout:25))
        photo("Camera bag shortcuts")
        tap(app.buttons["open-community"],timeout:25)
        let gallery = app.webViews.firstMatch
        XCTAssertTrue(gallery.waitForExistence(timeout:20))
        XCTAssertTrue(control(app, "Community cameras").waitForExistence(timeout:15))
        // WebKit can expose the heading before it has painted the first card.
        let cover = gallery.buttons.matching(NSPredicate(format:"label BEGINSWITH 'Use ' AND label != 'Use look'")).firstMatch
        // There are no bundled cards here. Empty and offline are valid results.
        let state = gallery.descendants(matching: .any).matching(NSPredicate(
            format: "label IN %@", ["No community cameras yet. Be the first to share yours!", "Try again"]
        )).firstMatch
        XCTAssertTrue(cover.wait(for: \.isHittable, toEqual: true, timeout: 10) || state.waitForExistence(timeout: 15))
        XCTAssertFalse(control(app,"Workshop starter").exists)
        photo("Community cameras")
        tap(control(app, "Close ×"))
        XCTAssertTrue(gallery.waitForNonExistence(timeout:12))
        XCTAssertFalse(app.buttons["resume-design"].firstMatch.exists)

        tap(app.buttons["open-workshop"])
        tap(control(app,"Lens"),timeout:25)
        tap(control(app,"Amber"))
        XCTAssertTrue(control(app,"My Cameras").isHittable)
        photo("Editor toolbar")
        tap(control(app,"Submit to gallery"))
        XCTAssertTrue(app.buttons["Submit camera"].firstMatch.waitForExistence(timeout:8))
        photo("Review consent")
        tap(control(app,"Cancel"))
        XCTAssertTrue(control(app,"Try").isHittable)
        tap(control(app,"‹ Bag"))
        tap(app.buttons["resume-design"].firstMatch,timeout:12)
        tap(control(app,"Lens"),timeout:30)
        let restored = control(app,"Amber")
        XCTAssertTrue(restored.waitForExistence(timeout:8))
        XCTAssertTrue(restored.isSelected || (restored.value as? String) == "1")
    }

    func testHandmade() throws {
        continueAfterFailure=false
        let app = XCUIApplication()
        app.launchArguments = ["-library",UUID().uuidString,"-padDrawer","YES","-hinge","absent","-bagFirst","YES"]
        app.launch()
        defer {app.terminate()}
        tap(app.buttons["open-workshop"],timeout:25)
        let add = app.buttons["Add to bag"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout:30))
        if app.buttons["Edit parts"].firstMatch.waitForExistence(timeout:3) {
            tap(app.buttons["Edit parts"].firstMatch)
            tap(app.buttons["Done"].firstMatch)
        } else {
            tap(control(app,"Parts"))
        }
        tap(control(app,"Lens"))
        tap(control(app,"Blue"))
        photo("Lens")
        tap(add)
        tap(control(app, "Try"))
        expectLive(app)
        photo("Live camera")
        tap(app.buttons["Drawer"])
        XCTAssertTrue(app.webViews.firstMatch.waitForNonExistence(timeout:10))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format:"label BEGINSWITH 'Nothing here yet'")).firstMatch.waitForExistence(timeout:10))
        photo("Empty drawer")
    }

    func testDraftSurvivesRelaunch() {
        continueAfterFailure=false
        let app=XCUIApplication()
        app.launchArguments=["-library",UUID().uuidString,"-padDrawer","YES","-hinge","absent","-bagFirst","YES"]
        app.launch()
        defer {app.terminate()}
        tap(app.buttons["open-workshop"],timeout:25)
        tap(control(app,"Lens"),timeout:30)
        tap(control(app,"Amber"))
        tap(control(app,"‹ Bag"))
        XCTAssertTrue(app.webViews.firstMatch.waitForNonExistence(timeout:12))
        app.terminate()
        app.launch()
        tap(app.buttons["resume-design"].firstMatch,timeout:25)
        tap(control(app,"Lens"),timeout:30)
        let amber = control(app,"Amber")
        XCTAssertTrue(amber.waitForExistence(timeout:6))
        XCTAssertTrue(amber.isSelected || (amber.value as? String) == "1")
        photo("Resumed draft")
    }

    func testSavedCameraOpensLiveAndReturnsToEdit() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-library", UUID().uuidString, "-padDrawer", "YES", "-hinge", "absent",
                               "-bagFirst", "YES", "-workshopTest", "shoot"]
        app.launch()
        defer { app.terminate() }
        expectLive(app)
        tap(app.buttons["workshop-edit"])
        tap(control(app, "‹ Bag"))
        let saved = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'shoot-'")).firstMatch
        let inBag = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'bag-workshop.'")).firstMatch
        XCTAssertTrue(inBag.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["resume-design"].firstMatch.exists)
        tap(inBag)
        tap(saved)
        expectLive(app)
        tap(app.buttons["workshop-edit"])
        tap(control(app, "‹ Bag"))
        tap(app.buttons["Remove camera Gumdrop"])
        photo("Camera-specific confirmation")
        tap(app.buttons["Remove camera"].firstMatch)
        XCTAssertTrue(inBag.waitForNonExistence(timeout: 8))
    }

    func testRinkRatControlsAndReviewConsent() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-library", UUID().uuidString, "-padDrawer", "YES", "-hinge", "absent",
                               "-bagFirst", "YES"]
        app.launch()
        defer { app.terminate() }
        tap(app.buttons["open-workshop"], timeout: 25)
        tap(control(app, "Try"), timeout: 30)
        expectLive(app)
        tap(app.buttons["workshop-edit"])
        tap(control(app, "Submit to gallery"))
        XCTAssertTrue(control(app, "Submit camera").waitForExistence(timeout: 8))
        photo("Review before submission")
        tap(control(app, "Cancel"))
        tap(control(app, "Try"))
        let flash = app.buttons["workshop-flash"]
        XCTAssertTrue(flash.waitForExistence(timeout: 16))
        XCTAssertTrue(flash.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        XCTAssertFalse(app.buttons["workshop-dial"].exists)
        tap(flash)
        XCTAssertTrue(control(app, "Flash on").waitForExistence(timeout: 6))
        XCTAssertTrue(flash.isSelected)
        photo("Live switch on")
        tap(flash)
        XCTAssertTrue(control(app, "Flash off").waitForExistence(timeout: 6))
        XCTAssertFalse(flash.isSelected)
        tap(app.buttons["workshop-tele"])
        XCTAssertTrue(control(app, "1.5× zoom").waitForExistence(timeout: 6))
        tap(app.buttons["workshop-wide"])
        XCTAssertTrue(control(app, "1.0× zoom").waitForExistence(timeout: 6))
        photo("Live switch off")
    }

    func testNativeCapture() {
        continueAfterFailure=false
        let app=XCUIApplication()
        app.launchArguments=["-library",UUID().uuidString,"-padDrawer","YES","-hinge","absent","-bagFirst","YES","-workshopTest","live","-workshopTrace","YES","-workshopFailRestore","YES"]
        app.launch()
        defer {app.terminate()}
        let shutter=app.buttons["workshop-shutter"]
        XCTAssertTrue(shutter.waitForExistence(timeout:32))
        XCTAssertTrue(shutter.wait(for:\.isEnabled,toEqual:true,timeout:12))
        photo("Native finder")
        let flip = app.buttons["workshop-flip"]
        tap(flip)
        XCTAssertTrue(control(app,"Front camera").waitForExistence(timeout:8))
        XCTAssertTrue(flip.isSelected)
        photo("Round selfie indicator")
        tap(flip)
        XCTAssertTrue(control(app,"Rear camera").waitForExistence(timeout:8))
        XCTAssertFalse(flip.isSelected)
        let bulb = app.buttons["workshop-flashbulb"]
        tap(bulb)
        XCTAssertTrue(control(app,"Flash on").waitForExistence(timeout:8))
        tap(bulb)
        XCTAssertTrue(control(app,"Flash off").waitForExistence(timeout:8))
        tap(shutter)
        XCTAssertTrue(control(app,"In your drawer").waitForExistence(timeout:15))
        app.buttons["Again"].tap()
        XCTAssertTrue(shutter.wait(for:\.isEnabled,toEqual:true,timeout:12))
        #if targetEnvironment(simulator)
        XCTAssertEqual(shutter.value as? String, "Session 1")
        tap(flip)
        XCTAssertTrue(control(app,"Front camera").waitForExistence(timeout:8))
        #endif
        // Exercise a quick repeat followed by a longer review. The camera
        // must wake up again even after its short idle timeout has passed.
        tap(shutter)
        XCTAssertTrue(control(app,"In your drawer").waitForExistence(timeout:15))
        photo("Native print")
        let again = app.buttons["Again"]
        XCTAssertTrue(again.waitForExistence(timeout: 8))
        XCTAssertFalse(again.waitForNonExistence(timeout: 6))
        tap(again)
        expectLive(app)
        #if targetEnvironment(simulator)
        XCTAssertEqual(shutter.value as? String, "Session 2")
        XCTAssertTrue(control(app,"Front camera unavailable. Using rear camera.").waitForExistence(timeout:5))
        XCTAssertFalse(flip.isSelected)
        #endif
        tap(app.buttons["workshop-play"])
        XCTAssertTrue(shutter.waitForNonExistence(timeout:12))
        photo("Native drawer")
    }

    #if targetEnvironment(simulator)
    func testWorkshopOnInnerCanvas() {
        continueAfterFailure = false
        let app = XCUIApplication()
        // Match the device to this landscape-only fixture. Otherwise XCTest
        // may deliver the shelf drop in portrait coordinates after relaunch.
        let device = XCUIDevice.shared
        let priorOrientation = device.orientation
        device.orientation = .landscapeLeft
        defer { device.orientation = priorOrientation }
        app.launchArguments = ["-library", UUID().uuidString, "-hinge", "open", "-canvas", "YES",
                               "-innerPreview", "YES", "-bagFirst", "YES", "-camerasFound", "()",
                               "-camerasShelved", "()", "-cameraOrder", "()"]
        app.launch()
        defer { app.terminate() }
        tap(app.buttons["open-workshop"], timeout: 25)
        tap(control(app, "Lens"), timeout: 25)
        tap(control(app, "Blue"))
        let add = app.buttons["Add to bag"].firstMatch
        let startY = add.frame.midY
        let web = app.webViews.firstMatch
        for _ in 0..<2 {
            web.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.88)).press(forDuration: 0.05,
                thenDragTo: web.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.25)))
        }
        XCTAssertTrue(add.isHittable)
        XCTAssertEqual(add.frame.midY, startY, accuracy: 2)
        photo("Inner screen lens after scroll")
        // Shrunk to fit, the middle of the top bar takes no touches in this simulator. Full size, it does.
        for bar in [app.buttons["Add to bag"].firstMatch, control(app, "Try")] {
            XCTAssertTrue(bar.waitForExistence(timeout: 14))
            bar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)).tap()
        }
        expectLive(app)
        tap(app.buttons["Drawer"])
        XCTAssertTrue(app.webViews.firstMatch.waitForNonExistence(timeout: 12))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format:"label BEGINSWITH 'Nothing here yet'")).firstMatch.waitForExistence(timeout:10))
        photo("Inner screen drawer")
        app.terminate()
        app.launch()
        let handmade = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'bag-workshop.'")).firstMatch
        XCTAssertTrue(handmade.waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["resume-design"].firstMatch.exists)
        photo("Bag with handmade camera")
        tap(handmade)
        let remove = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Remove camera '")).firstMatch
        tap(remove)
        XCTAssertTrue(app.buttons["Keep camera"].waitForExistence(timeout: 5) || app.buttons["Remove camera"].exists)
        photo("Remove saved design")
        if app.buttons["Keep camera"].exists {
            tap(app.buttons["Keep camera"])
        } else {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.9)).tap()
        }
        tap(app.buttons["‹ BACK"])
        XCTAssertTrue(handmade.waitForExistence(timeout: 5))

        // The saved design can push the shelf offscreen. Exercise both edge drop targets.
        let camera = app.buttons["bag-disposable"]
        XCTAssertTrue(camera.waitForExistence(timeout: 10))
        if !camera.isHittable { app.swipeUp() }
        // Resolve both ends against views in the same rotated window. The
        // application coordinate can stay in portrait after a landscape launch.
        let window = app.windows.firstMatch
        func carry(to y: CGFloat) {
            let edge = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: y))
            camera.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
                .press(forDuration: 0.7, thenDragTo: edge)
        }
        carry(to: 0.96)
        // The destination grid is lazy. Bring the shelf into view before
        // querying the moved camera, then reverse the trip for the bag.
        app.swipeUp()
        XCTAssertTrue(camera.waitForExistence(timeout: 8))
        XCTAssertEqual(camera.value as? String, "On the shelf")
        carry(to: 0.04)
        app.swipeDown()
        XCTAssertTrue(camera.waitForExistence(timeout: 8))
        XCTAssertEqual(camera.value as? String, "In the bag")
    }

    func testUseHandmadeCameraOnRegularPhone() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-library", UUID().uuidString, "-camera", "pink-compact",
                               "-hinge", "absent", "-padDrawer", "YES", "-bagFirst", "YES"]
        app.launch()
        defer { app.terminate() }
        tap(app.buttons["open-workshop"], timeout: 25)
        tap(app.buttons["Add to bag"].firstMatch, timeout: 30)
        tap(control(app, "‹ Bag"))
        // Adding a camera puts it in the hand, so its label already says so. Pressing that goes to shoot.
        tap(app.buttons["In hand, Rink Rat 98"])
        expectLive(app)
        XCTAssertTrue(app.buttons["Open the drawer"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["workshop-edit"].exists)
        photo("Regular phone handmade camera")
        app.swipeLeft()
        XCTAssertTrue(app.staticTexts["PIXIE P80"].waitForExistence(timeout: 10))
    }

    func testHandmadeCameraFilmsAndShowsItselfOnThePrint() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-library", UUID().uuidString, "-camera", "pink-compact",
                               "-hinge", "absent", "-padDrawer", "YES", "-bagFirst", "YES"]
        app.launch()
        defer { app.terminate() }
        tap(app.buttons["open-workshop"], timeout: 25)
        tap(control(app, "Parts"), timeout: 30)
        tap(control(app, "Add parts"))
        tap(control(app, "+ Record"))
        tap(app.buttons["Add to bag"].firstMatch, timeout: 30)
        tap(control(app, "‹ Bag"))
        // Adding a camera puts it in the hand, so its label already says so. Pressing that goes to shoot.
        tap(app.buttons["In hand, Rink Rat 98"])
        expectLive(app)
        let shutter = app.buttons["workshop-shutter"]
        shutter.press(forDuration: 5)
        XCTAssertTrue(shutter.wait(for: \.isEnabled, toEqual: true, timeout: 12))
        let record = app.buttons["workshop-record"]
        photo("After holding the shutter")
        // A message about the microphone gives the finder back after a moment.
        XCTAssertTrue(record.wait(for: \.isEnabled, toEqual: true, timeout: 12))
        tap(record)
        XCTAssertTrue(record.wait(for: \.label, toEqual: "Stop video", timeout: 8))
        Thread.sleep(forTimeInterval: 3)
        photo("REC on a handmade camera")
        tap(record)
        XCTAssertTrue(record.wait(for: \.label, toEqual: "Record video", timeout: 12))
        XCTAssertTrue(record.wait(for: \.isEnabled, toEqual: true, timeout: 12))
        tap(shutter)
        Thread.sleep(forTimeInterval: 2)
        tap(app.buttons["Open the drawer"])
        if app.buttons["DONE"].waitForExistence(timeout: 4) { app.buttons["DONE"].tap() }
        let videos = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Video taken'"))
        XCTAssertTrue(videos.firstMatch.waitForExistence(timeout: 15))
        XCTAssertEqual(videos.count, 2)
        photo("Handmade clips in the drawer")
        let still = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Photo taken'")).firstMatch
        tap(still)
        let badge = app.images["Camera look: Rink Rat 98"]
        XCTAssertTrue(badge.waitForExistence(timeout: 15))
        Thread.sleep(forTimeInterval: 2)
        photo("Handmade camera on its print")
    }

    func testSavedCameraInClosedDuoRotation() {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        let args = ["-library", UUID().uuidString, "-camera", "pink-compact",
                    "-cameraPacks", "all", "-camerasShelved", "()", "-cameraOrder", "()", "-printsSeen", "NO"]
        // Populate the bag, then cold-launch on the cover with the same library.
        // No hinge automation is required for this test.
        app.launchArguments = args + ["-hinge", "open", "-bagFirst", "YES"]
        app.launch()
        let pixie = app.staticTexts["PIXIE P80"]
        tap(app.buttons["open-workshop"], timeout: 25)
        tap(app.buttons["Add to bag"].firstMatch, timeout: 30)
        tap(control(app, "‹ Bag"))
        XCTAssertTrue(app.buttons["In hand, Rink Rat 98"].waitForExistence(timeout: 12))
        photo("Rink Rat in hand")
        tap(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'bag-workshop.'")).firstMatch)
        tap(app.buttons["lifted-move"])
        tap(app.buttons["lifted-move"])
        tap(app.buttons["‹ BACK"])
        tap(app.buttons["Use Rink Rat 98"])
        app.terminate()
        app.launchArguments = args + ["-hinge", "closed"]
        app.launch()
        expectLive(app)
        XCTAssertFalse(app.staticTexts["workshop-cover"].exists)
        app.swipeLeft()
        XCTAssertTrue(pixie.waitForExistence(timeout: 10))
        app.terminate()

        // Start on Pixie with an existing bag. Never open the editor or Try.
        app.launch()
        XCTAssertTrue(pixie.waitForExistence(timeout: 25))
        XCTAssertTrue(app.buttons["Shutter"].waitForExistence(timeout: 10))
        app.swipeRight()
        expectLive(app)
        let shutter = app.buttons["workshop-shutter"]
        XCTAssertEqual(shutter.value as? String, "Rink Rat 98")
        let flash = app.buttons["workshop-flash"]
        tap(flash)
        XCTAssertTrue(flash.isSelected)
        photo("Closed Duo regular Rink Rat")
        tap(shutter)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'IN THE DRAWER'")).firstMatch.waitForExistence(timeout: 10))
        app.terminate()
        app.launch()
        expectLive(app)
        XCTAssertEqual(shutter.value as? String, "Rink Rat 98")
    }

    func testFoldDuringRecipeSharingReturnsToCameraAfterDismissal() {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        app.launchArguments = ["-library", UUID().uuidString, "-hinge", "open", "-bagFirst", "YES",
                               "-testShareFold", "YES", "-camera", "pink-compact"]
        app.launch()
        let shutter = app.buttons["Shutter"]
        tap(app.buttons["open-workshop"], timeout: 25)
        tap(control(app, "Lens"), timeout: 25)
        let save = control(app, "Save recipe")
        if !save.exists || !save.isHittable { tap(control(app, "Files")) }
        tap(save)
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 12))
        let dismiss = app.otherElements["PopoverDismissRegion"]
        if dismiss.exists {
            // Tap outside the system popover without selecting a share target.
            dismiss.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.1)).tap()
        } else {
            tap(app.buttons.matching(NSPredicate(format: "label IN %@", ["Close", "Cancel", "Dismiss"])).firstMatch)
        }
        XCTAssertTrue(shutter.waitForExistence(timeout: 18))
        XCTAssertTrue(app.webViews.firstMatch.waitForNonExistence(timeout: 10))
    }

    func testWorkshopSurvivesDuoFold() throws {
        guard #available(iOS 27.1, *), ProcessInfo.processInfo.environment["HMD_HINGE"] == "1",
              let hinge = XCUIDevice.shared.hinge else {
            throw XCTSkip("Set TEST_RUNNER_HMD_HINGE=1 on a closed Duo simulator with hinge control.")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        app.launchArguments = ["-library", UUID().uuidString, "-camera", "pink-compact"]
        app.launch()
        let shutter = app.buttons["Shutter"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 20))
        photo("Closed Duo")
        hinge.angle = .pi
        defer { hinge.angle = 0 }
        let bag = app.buttons.matching(NSPredicate(format:"label BEGINSWITH 'Camera bag:'")).firstMatch
        tap(bag, timeout: 18)
        tryCameraAcrossFold(app) { hinge.angle = $0 ? 0 : .pi }
        // Once out of Try, folding normally should still launch the regular bag.
        hinge.angle = 0
        XCTAssertTrue(shutter.waitForExistence(timeout: 18))
        XCTAssertTrue(app.webViews.firstMatch.waitForNonExistence(timeout: 10))
        hinge.angle = .pi
        tap(bag, timeout: 18)
        tap(app.buttons["resume-design"].firstMatch)
        tap(control(app,"Lens"),timeout: 25)
        let white = control(app,"White")
        XCTAssertTrue(white.waitForExistence(timeout: 8))
        XCTAssertTrue(white.isSelected || (white.value as? String) == "1")
        photo("Duo reopened draft")
    }

    func testWorkshopCoverWithSimulatedHinge() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-library", UUID().uuidString, "-hinge", "open", "-bagFirst", "YES",
                               "-testTrialHinge", "YES"]
        app.launch()
        defer { app.terminate() }
        tryCameraAcrossFold(app) { _ in self.tap(app.buttons["simulate-hinge"]) }
    }

    func testRetrySavesTheSameWorkshopShot() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-library", UUID().uuidString, "-hinge", "open", "-bagFirst", "YES",
                               "-workshopFailSave", "YES", "-workshopTest", "live"]
        app.launch()
        defer { app.terminate() }
        expectLive(app)
        tap(app.buttons["workshop-shutter"])
        // Every new exposure fails. Only a retry using the retained bytes can succeed.
        tap(app.buttons["Retry save"], timeout: 14)
        XCTAssertTrue(app.buttons["Again"].waitForExistence(timeout: 14))
        XCTAssertFalse(app.buttons["Retry save"].exists)
    }

    func testFailedSaveFollowsTheFoldBackToTheEditor() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-library", UUID().uuidString, "-hinge", "open", "-bagFirst", "YES",
                               "-testTrialHinge", "YES", "-workshopFailSave", "YES", "-workshopTest", "live"]
        app.launch()
        defer { app.terminate() }
        expectLive(app)
        tap(app.buttons["simulate-hinge"])
        XCTAssertTrue(app.staticTexts["workshop-cover"].waitForExistence(timeout: 12))
        tap(app.buttons["workshop-shutter"])
        tap(app.buttons["simulate-hinge"])
        tap(app.buttons["Retry save"], timeout: 16)
        XCTAssertTrue(control(app, "Try").waitForExistence(timeout: 16))
        XCTAssertTrue(control(app, "Try").isHittable)
    }

    private func tryCameraAcrossFold(_ app: XCUIApplication, setClosed: (Bool) -> Void) {
        let shutter = app.buttons["Shutter"]
        tap(app.buttons["open-workshop"], timeout: 25)
        tap(control(app,"Lens"),timeout: 25)
        tap(control(app,"White"))
        photo("Duo inner editor")
        tap(control(app, "Try"))
        expectLive(app)
        let flash = app.buttons["workshop-flash"]
        tap(flash)
        XCTAssertTrue(flash.isSelected)
        let badge = app.staticTexts["workshop-cover"]
        XCTAssertFalse(badge.exists)
        setClosed(true)
        XCTAssertTrue(badge.waitForExistence(timeout: 18))
        expectLive(app)
        XCTAssertFalse(shutter.exists)
        XCTAssertFalse(app.buttons["workshop-edit"].exists)
        photo("Single Workshop camera on cover")
        app.swipeLeft()
        app.swipeRight()
        XCTAssertTrue(badge.exists)
        XCTAssertTrue(flash.isSelected)
        XCTAssertFalse(shutter.exists)
        tap(app.buttons["workshop-shutter"])
        XCTAssertTrue(control(app, "In your drawer").waitForExistence(timeout: 18))
        tap(app.buttons["Again"])
        expectLive(app)
        setClosed(false)
        let lens = control(app, "White")
        XCTAssertTrue(lens.waitForExistence(timeout: 18))
        XCTAssertTrue(lens.isSelected || (lens.value as? String) == "1")
        XCTAssertFalse(badge.exists)
        XCTAssertFalse(app.buttons["workshop-shutter"].exists)
        photo("Duo returned to current lens")
    }

    func testEditorSurvivesRotation() {
        continueAfterFailure = false
        let app = XCUIApplication()
        let device = XCUIDevice.shared
        device.orientation = .portrait
        app.launchArguments = ["-library", UUID().uuidString, "-padDrawer","YES","-hinge","absent","-bagFirst","YES"]
        app.launch()
        defer { app.terminate(); device.orientation = .portrait }
        tap(app.buttons["open-workshop"],timeout:25)
        tap(control(app,"Lens"),timeout:25)
        tap(control(app,"Amber"))
        let amber = control(app,"Amber")
        for pose in [UIDeviceOrientation.landscapeLeft, .portrait] {
            device.orientation = pose
            XCTAssertTrue(amber.wait(for: \.isHittable, toEqual:true, timeout:10))
            // A busy Mac can take a while to turn the simulator.
            let turned = expectation(for: NSPredicate { app, _ in
                guard let frame = (app as? XCUIApplication)?.frame else { return false }
                return (frame.width > frame.height) == pose.isLandscape
            }, evaluatedWith: app)
            wait(for: [turned], timeout: 12)
            XCTAssertTrue(amber.isSelected || (amber.value as? String) == "1")
            photo(pose.isLandscape ? "Landscape editor" : "Portrait editor")
        }
    }
    #endif
}

extension WorkshopUITests {
    func testLowLightOnCover() {
        checkLowLight(workshop: false, hinge: "closed")
    }

    func testLowLightInPhoneFrame() {
        checkLowLight(workshop: false)
    }

    func testLowLightInWorkshopTry() {
        checkLowLight(workshop: true)
    }

    private func checkLowLight(workshop: Bool, hinge: String = "absent") {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-library", UUID().uuidString, "-dim", "YES", "-flashOn", "NO"]
        app.launchArguments += workshop
            ? ["-padDrawer", "YES", "-hinge", "absent", "-bagFirst", "YES", "-workshopTest", "live"]
            : ["-hinge", hinge, "-padDrawer", "NO", "-camera", "pink-compact", "-camerasShelved", "()", "-cameraOrder", "()"]
        app.launch()
        defer { app.terminate() }
        if workshop { expectLive(app) }
        let moon = control(app, "Low light")
        let flash = app.buttons[workshop ? "workshop-flashbulb" : "Flash"]
        let shutter = app.buttons[workshop ? "workshop-shutter" : "Shutter"]
        XCTAssertTrue(moon.waitForExistence(timeout: 20))
        photo("Low light before capture")
        tap(flash)
        XCTAssertTrue(moon.waitForNonExistence(timeout: 4))
        tap(flash)
        XCTAssertTrue(moon.waitForExistence(timeout: 5))
        tap(shutter)
        let warning = control(app, "Hold still")
        XCTAssertTrue(warning.waitForExistence(timeout: 4))
        photo("Gathering the exposure")
        XCTAssertTrue(warning.waitForNonExistence(timeout: 12))
        if workshop {
            XCTAssertTrue(app.buttons["Again"].waitForExistence(timeout: 15))
        } else {
            XCTAssertTrue(moon.waitForExistence(timeout: 15))
        }
    }

    func testWorkshopPrintInspection() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-library", UUID().uuidString, "-padDrawer", "YES", "-hinge", "absent", "-bagFirst", "YES"]
        app.launch()
        defer { app.terminate() }
        tap(app.buttons["open-workshop"], timeout: 25)
        tap(control(app, "Film"), timeout: 25)
        let sample = control(app, "Sample print")
        XCTAssertTrue(sample.waitForExistence(timeout: 10))
        sample.pinch(withScale: 2, velocity: 1.5)
        let fit = control(app, "Fit whole print")
        XCTAssertTrue(fit.waitForExistence(timeout: 5))
        tap(control(app, "Lens"))
        tap(control(app, "Amber"))
        photo("Magnified lens preview")
        tap(fit)
        tap(control(app, "Proof roll"))
        tap(control(app, "Zoom in on print"))
        tap(control(app, "Original"))
        photo("Magnified original")
        tap(fit)
        tap(control(app, "Close ×"))
        XCTAssertTrue(control(app, "Zoom in on print").waitForExistence(timeout: 5))
    }

    func testWorkshopControlGroups() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-library", UUID().uuidString, "-padDrawer", "YES", "-hinge", "absent", "-bagFirst", "YES"]
        app.launch()
        defer { app.terminate() }
        tap(app.buttons["open-workshop"], timeout: 25)
        tap(control(app, "Paint"), timeout: 25)
        tap(control(app, "Shell Taxi"))
        tap(control(app, "Parts"))
        tap(control(app, "Add parts"))
        tap(control(app, "+ Timer"))
        XCTAssertTrue(control(app, "Remove").waitForExistence(timeout: 8))
        tap(control(app, "Remove"))
        tap(control(app, "Film"))
        tap(control(app, "Grain"))
        tap(control(app, "35mm"))
        tap(control(app, "Lens"))
        tap(control(app, "Amber"))
        tap(control(app, "Film"))
        let style = control(app, "35mm")
        XCTAssertTrue(style.waitForExistence(timeout: 8))
        XCTAssertTrue(style.isSelected || (style.value as? String) == "1")
        photo("Grain stays selected")
        tap(control(app, "Recipe"))
        XCTAssertTrue(control(app, "Share recipe").waitForExistence(timeout: 8))
        tap(control(app, "Edit JSON"))
        XCTAssertTrue(control(app, "Apply recipe").waitForExistence(timeout: 8))
        tap(control(app, "Body"))
        XCTAssertTrue(control(app, "Shell Taxi").waitForExistence(timeout: 8))
        XCTAssertTrue(control(app, "Submit to gallery").isHittable)
    }

    func testDarkroomTryAndRAWOptOutAfterRemovingLastDesign() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-library", UUID().uuidString,"-padDrawer","YES","-hinge","absent","-bagFirst","YES"]
        app.launch()
        defer { app.terminate() }
        tap(app.buttons["open-workshop"],timeout:25)
        tap(control(app,"Film"),timeout:25)
        let dark=app.webViews.firstMatch.descendants(matching:.any).matching(NSPredicate(format:"label BEGINSWITH 'Darkroom'")).firstMatch
        photo("Review Film")
        tap(dark)
        tap(control(app,"Tungsten"))
        photo("Review Tungsten")
        tap(app.buttons["Add to bag"].firstMatch)
        tap(control(app,"Try"))
        expectLive(app)
        tap(app.buttons["Drawer"])
        XCTAssertTrue(app.webViews.firstMatch.waitForNonExistence(timeout:12))
        app.terminate(); app.launch()
        let raw=app.buttons["workshop-prefer-raw"]
        // The scratch library is fresh, but this preference survives an interrupted run.
        let design = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'bag-workshop.'")).firstMatch
        XCTAssertTrue(design.waitForExistence(timeout: 25))
        for _ in 0..<8 where !(raw.exists && raw.isHittable) { app.swipeUp() }
        if raw.label == "RAW preferred" {
            tap(raw)
            XCTAssertTrue(raw.wait(for: \.label, toEqual: "Prefer RAW", timeout: 5))
        }
        tap(raw)
        tap(app.alerts["Keep RAW originals?"].buttons["Prefer RAW"].firstMatch)
        XCTAssertTrue(raw.wait(for:\.label,toEqual:"RAW preferred",timeout:5))
        photo("Review bag")
        for _ in 0..<8 where !(design.exists && design.isHittable) { app.swipeDown() }
        tap(design)
        let remove = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Remove camera '")).firstMatch
        tap(remove)
        tap(app.buttons["Remove camera"].firstMatch)
        XCTAssertTrue(remove.waitForNonExistence(timeout: 8))
        for _ in 0..<8 where !(raw.exists && raw.isHittable) { app.swipeUp() }
        tap(raw)
        XCTAssertTrue(raw.waitForNonExistence(timeout: 5))
    }
}
