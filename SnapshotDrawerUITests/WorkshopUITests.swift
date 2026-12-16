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
        let shutter = app.buttons.matching(NSPredicate(format:"label BEGINSWITH 'Take sample photo'")).firstMatch
        tap(shutter)
        XCTAssertTrue(control(app,"In your drawer").waitForExistence(timeout:14))
        tap(control(app,"Drawer ›"))
        XCTAssertTrue(app.webViews.firstMatch.waitForNonExistence(timeout:10))
        photo("Drawer")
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

    func testNativeCapture() {
        continueAfterFailure=false
        let app=XCUIApplication()
        app.launchArguments=["-library","live-fixture","-padDrawer","YES","-hinge","absent","-bagFirst","YES","-workshopTest","live"]
        app.launch()
        defer {app.terminate()}
        let shutter=app.buttons["workshop-shutter"]
        XCTAssertTrue(shutter.waitForExistence(timeout:32))
        XCTAssertTrue(shutter.wait(for:\.isEnabled,toEqual:true,timeout:12))
        photo("Native finder")
        tap(shutter)
        XCTAssertTrue(control(app,"In your drawer").waitForExistence(timeout:15))
        photo("Native print")
        tap(app.buttons["Again"])
        XCTAssertTrue(shutter.wait(for:\.isEnabled,toEqual:true,timeout:12))
        tap(app.buttons["Drawer"])
        XCTAssertTrue(shutter.waitForNonExistence(timeout:12))
        photo("Native drawer")
    }

    #if targetEnvironment(simulator)
    func testWorkshopOnInnerCanvas() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-library", UUID().uuidString, "-hinge", "open", "-canvas", "YES",
                               "-innerPreview", "YES", "-bagFirst", "YES", "-camerasFound", "()",
                               "-camerasShelved", "()"]
        app.launch()
        defer { app.terminate() }
        tap(app.buttons["open-workshop"], timeout: 25)
        tap(control(app, "Lens"), timeout: 25)
        tap(control(app, "Blue"))
        photo("Inner screen lens")
        tap(app.buttons["Add to bag"].firstMatch)
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Take sample photo'")).firstMatch)
        tap(control(app, "Drawer ›"))
        XCTAssertTrue(app.webViews.firstMatch.waitForNonExistence(timeout: 12))
        photo("Inner screen drawer")
        app.terminate()
        app.launch()
        let handmade = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'shoot-'")).firstMatch
        XCTAssertTrue(handmade.waitForExistence(timeout: 20))
        photo("Bag with handmade camera")

        // The saved design can push the shelf offscreen. Exercise both edge drop targets.
        let camera = app.buttons["bag-disposable"]
        XCTAssertTrue(camera.waitForExistence(timeout: 10))
        if !camera.isHittable { app.swipeUp() }
        camera.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).press(forDuration: 0.7, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.96)))
        XCTAssertEqual(camera.value as? String, "On the shelf")
        app.swipeUp()
        camera.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).press(forDuration: 0.7, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.04)))
        XCTAssertEqual(camera.value as? String, "In the bag")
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
        tap(app.buttons["open-workshop"])
        tap(control(app,"Lens"),timeout: 25)
        tap(control(app,"White"))
        photo("Duo inner editor")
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
            XCTAssertEqual(app.frame.width > app.frame.height, pose.isLandscape)
            XCTAssertTrue(amber.isSelected || (amber.value as? String) == "1")
            photo(pose.isLandscape ? "Landscape editor" : "Portrait editor")
        }
    }
    #endif
}
