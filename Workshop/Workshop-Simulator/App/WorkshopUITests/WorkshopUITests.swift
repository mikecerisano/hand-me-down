import XCTest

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
        app.launchArguments = ["-library","touch-fixture","-padDrawer","YES","-hinge","absent","-bagFirst","YES"]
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
        app.launchArguments=["-library","draft-fixture","-padDrawer","YES","-hinge","absent","-bagFirst","YES"]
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
}
