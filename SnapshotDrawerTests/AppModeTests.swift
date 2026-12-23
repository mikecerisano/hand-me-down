import CoreGraphics
import CoreImage
import Foundation
import SwiftUI
import Testing
@testable import SnapshotDrawer

// On a Duo the hinge decides, whichever way the phone is turned.
@Test func closedIsCamera()        { #expect(appMode(for: .closed, sideways: false) == .camera) }
@Test func partlyOpenIsScrapbook() { #expect(appMode(for: .partiallyOpen, sideways: true) == .scrapbook) }
@Test func fullyOpenIsScrapbook()  { #expect(appMode(for: .fullyOpen, sideways: true) == .scrapbook) }

// The old rule for a phone with no hinge, kept for reference: the app now gives such a phone two labels instead.
@Test func aPlainPhoneHeldSidewaysIsACamera() { #expect(appMode(for: .absent, sideways: true) == .camera) }
@Test func aPlainPhoneHeldUprightIsTheDrawer() { #expect(appMode(for: .absent, sideways: false) == .scrapbook) }

@Test func lockedDrawerOnlyRequestsOncePerUnfold() {
    var drawer = LockScreenDrawer()
    drawer.observe(.absent)
    #expect(!drawer.inside && !drawer.pending)
    drawer.observe(.fullyOpen)
    #expect(drawer.inside && !drawer.pending)
    drawer.observe(.closed)
    drawer.observe(.absent)
    drawer.observe(.partiallyOpen)
    #expect(drawer.inside && drawer.pending)
    drawer.observe(.fullyOpen)
    let first = drawer.consumeRequest()
    #expect(first)
    drawer.observe(.fullyOpen)
    let duplicate = drawer.consumeRequest()
    #expect(!duplicate)
    drawer.observe(.closed)
    drawer.observe(.fullyOpen)
    drawer.observe(.closed)
    #expect(!drawer.inside && !drawer.pending)
}

/// A phone with no hinge had no way into the drawer from the Lock Screen.
@Test func aPlainPhoneIsOfferedTheDrawerOnceAPictureIsSafe() {
    var drawer = LockScreenDrawer()
    drawer.observe(.absent)
    #expect(!drawer.isOffered(hasHinge: false, saved: 0))
    #expect(drawer.isOffered(hasHinge: false, saved: 1))
    #expect(!drawer.isOffered(hasHinge: true, saved: 1))
    drawer.observe(.fullyOpen)
    #expect(drawer.isOffered(hasHinge: true, saved: 0))
}

@Test func theLockedCameraLeavesRoomForTheWayToTheDrawer() {
    // Only a device whose camera would reach its ends is made to give any up.
    let phone = CGSize(width: 393, height: 852)
    #expect(LockedCameraLayout(in: phone, ends: 108).size == LockedCameraLayout(in: phone).size)
    let pad = LockedCameraLayout(in: CGSize(width: 1133, height: 744), ends: 108)
    #expect(pad.size.width <= 917)
}

/// The camera's button left an ordinary phone in its drawer.
@MainActor @Test func theCameraButtonAsksForTheCamera() async throws {
    let before = SideWanted.shared.asks
    _ = try await OpenCameraIntent().perform()
    #expect(SideWanted.shared.asks == before + 1)
    let wanted = SideWanted()
    wanted.ask(for: .drawer)
    wanted.ask(for: .camera)
    let first = wanted.answer(), second = wanted.answer()
    #expect(first == .camera && second == nil)
}

/// VoiceOver starts a video by name, with no finger on the shutter. A double tap on the shutter arrives as
/// its plain action, and used to be dropped, leaving the video running.
@MainActor @Test func theShutterEndsAVideoStartedByName() async throws {
    let model = CameraModel(camera: FakeCamera(), library: PhotoLibrary(directory: tempDirectory()), recorder: FakeRecorder(),
                            defaults: UserDefaults(suiteName: "named-video-tests-\(UUID().uuidString)")!)
    await model.appear()
    await model.toggleRecording()
    try #require(model.status == .recording)
    Control.shutter(part: "shutter", at: .zero, radius: 6, model: model).action()
    for _ in 0..<200 where model.status == .recording { try await Task.sleep(for: .milliseconds(5)) }
    #expect(model.status != .recording)
    #expect(!model.shutterPressIsBeingHandled)
    await model.disappear()
}

@Test func aPhoneIsAskedAboutItsHingeOnlyOnce() {
    let defaults = UserDefaults(suiteName: "hinge-tests-\(UUID().uuidString)")!
    let plain = HingeMemory(defaults: defaults, phone: "plain")
    #expect(plain.hasHinge == nil)
    plain.learn(.absent)
    #expect(plain.hasHinge == false)
    // Settings restored onto another phone say nothing about it.
    #expect(HingeMemory(defaults: defaults, phone: "duo").hasHinge == nil)
    // Nor does the other phone's answer wipe this one's.
    HingeMemory(defaults: defaults, phone: "duo").learn(.closed)
    #expect(plain.hasHinge == false)
    // A slow first launch that guessed wrong is put right, and a hinge that drops out for a moment is not forgotten.
    plain.learn(.closed)
    #expect(plain.hasHinge == true)
    plain.learn(.absent)
    #expect(plain.hasHinge == true)
}

@MainActor @Test func aPhoneKnownToHaveNoHingeStartsAsOne() {
    let memory = HingeMemory(defaults: UserDefaults(suiteName: "hinge-tests-\(UUID().uuidString)")!, phone: "phone")
    #expect(HingeRouting(memory: memory).reading == nil)
    HingeRouting(memory: memory).hingeChanged(.absent)
    let next = HingeRouting(memory: memory)
    #expect(next.reading == .absent)
    next.hingeChanged(.closed)
    #expect(next.reading == .closed)
    // A Duo still waits to hear whether it is open or closed.
    #expect(HingeRouting(memory: memory).reading == nil)
}

@Test func theCurtainLiftsOnceTheCameraIsDrawnAndTheScreenIsStill() {
    var cue = CurtainCue()
    let early = Duration.milliseconds(60)
    // Neither a drawn camera on a turning screen nor a still screen with no camera will do.
    for _ in 0..<5 {
        let turning = cue.lifts(turning: true, drawn: true, waited: early)
        let empty = cue.lifts(turning: false, drawn: false, waited: early)
        #expect(!turning && !empty)
    }
    let answers = (0..<3).map { _ in cue.lifts(turning: false, drawn: true, waited: early) }
    #expect(answers == [false, false, true])
}

@Test func theCurtainNeverStaysPastItsCeiling() {
    var cue = CurtainCue()
    let before = cue.lifts(turning: false, drawn: false, waited: .milliseconds(499))
    let after = cue.lifts(turning: false, drawn: false, waited: .milliseconds(500))
    #expect(!before && after)
}

/// It used to lift part way through a slow turn, on a camera still stretched to the old shape.
@Test func theCurtainWaitsOutASlowTurnButNotForEver() {
    var cue = CurtainCue()
    let turning = cue.lifts(turning: true, drawn: true, waited: .milliseconds(600))
    let settling = cue.lifts(turning: false, drawn: false, waited: .milliseconds(620))
    let settled = cue.lifts(turning: false, drawn: false, waited: .milliseconds(700))
    #expect(!turning && !settling && settled)
    var stuck = CurtainCue()
    let late = stuck.lifts(turning: true, drawn: false, waited: .milliseconds(990))
    let last = stuck.lifts(turning: true, drawn: false, waited: .seconds(1))
    #expect(!late && last)
}

@MainActor @Test func everyControlCountsAsUsingTheCamera() async {
    let model = CameraModel(camera: FakeCamera(), library: PhotoLibrary(directory: tempDirectory()),
                            defaults: UserDefaults(suiteName: "awake-tests-\(UUID().uuidString)")!)
    await model.appear()
    var seen = [StayAwake.use(of: model)]
    model.dateStampOn.toggle()
    seen.append(StayAwake.use(of: model))
    model.showsGrid.toggle()
    seen.append(StayAwake.use(of: model))
    model.showsReadouts.toggle()
    seen.append(StayAwake.use(of: model))
    await model.flipCamera()
    seen.append(StayAwake.use(of: model))
    #expect(Set(seen).count == seen.count)
    await model.disappear()
}

@MainActor @Test func theShutterHintFollowsTheVideo() async throws {
    let model = CameraModel(camera: FakeCamera(), library: PhotoLibrary(directory: tempDirectory()), recorder: FakeRecorder(),
                            defaults: UserDefaults(suiteName: "hint-tests-\(UUID().uuidString)")!)
    await model.appear()
    #expect(model.shutterHint.contains("Start a video"))
    await model.toggleRecording()
    try #require(model.status == .recording)
    #expect(model.shutterHint == "Stops the video")
    await model.disappear()
}

@Test func thePhoneStaysAwakeOnlyWhileTheCameraIsInUse() {
    #expect(StayAwake(active: true, status: .ready, counting: false) == .forAWhile)
    #expect(StayAwake(active: true, status: .ready, counting: true) == .throughout)
    #expect(StayAwake(active: true, status: .recording, counting: false) == .throughout)
    #expect(StayAwake(active: true, status: .permissionNeeded, counting: false) == .no)
    #expect(StayAwake(active: false, status: .recording, counting: true) == .no)
}

@MainActor @Test func puttingTheCameraAwayLeavesARestoreItsScreen() {
    let before = ScreenAwake.reasons
    defer { for reason in [ScreenAwake.Reason.camera, .restore] { ScreenAwake.keep(before.contains(reason), for: reason) } }
    ScreenAwake.keep(true, for: .camera)
    ScreenAwake.keep(true, for: .restore)
    ScreenAwake.keep(false, for: .camera)
    #expect(UIApplication.shared.isIdleTimerDisabled)
    ScreenAwake.keep(false, for: .restore)
    #expect(!UIApplication.shared.isIdleTimerDisabled)
}

@Test func theFilmTipShowsRarelyAndStopsForGood() {
    #expect((1...100).filter { FilmTip.shows(after: $0, hasFilmed: false) } == [3, 10, 30])
    #expect(!(1...100).contains { FilmTip.shows(after: $0, hasFilmed: true) })
}

@Test func aSlowPressIsNotFilming() {
    let start = Date(timeIntervalSinceReferenceDate: 0)
    #expect(!FilmTip.learned(from: nil, to: start))
    #expect(!FilmTip.learned(from: start, to: start.addingTimeInterval(0.4)))
    #expect(FilmTip.learned(from: start, to: start.addingTimeInterval(3)))
}

/// The last picture from one room was shown as the live view of the next, until a new frame came.
@Test func aPictureLeftFromBeforeIsNotLive() {
    let old = CIImage(color: .red), new = CIImage(color: .red)
    var fresh = FreshPicture()
    #expect(!fresh.isFresh(old, status: .ready))
    fresh.watch(from: old)
    #expect(!fresh.isFresh(old, status: .starting))
    #expect(!fresh.isFresh(old, status: .ready))
    #expect(!fresh.isFresh(nil, status: .ready))
    #expect(fresh.isFresh(new, status: .ready))
    // Put away and picked up again.
    #expect(!fresh.isFresh(new, status: .starting))
    fresh.watch(from: new)
    #expect(!fresh.isFresh(new, status: .ready))
    // The very first opening has nothing left over.
    fresh.watch(from: nil)
    #expect(fresh.isFresh(old, status: .ready))
}

/// Pressing down on a cross pad could zoom in, because the arms' touch areas lay over each other.
@MainActor @Test func eachArmOfACrossPadHasItsOwnQuarter() {
    let pad = CrossPad(centre: CGPoint(x: 50, y: 40), reach: 10, middle: 3)
    var controls = CrossPad.Arm.allCases.map { arm in pad.arm(arm, "\(arm)", part: "pad") { } }
    controls.append(pad.centreButton("middle", part: "ok") { })
    func pressed(_ x: CGFloat, _ y: CGFloat) -> [String] {
        controls.filter { control in
            let frame = CGRect(x: control.at.x - control.size.width / 2, y: control.at.y - control.size.height / 2,
                               width: control.size.width, height: control.size.height)
            return control.padArea!.path(in: frame).contains(CGPoint(x: 50 + x, y: 40 + y))
        }.map(\.label)
    }
    #expect(pressed(0, -6) == ["up"])
    #expect(pressed(6, 0) == ["right"])
    #expect(pressed(0, 6) == ["down"])
    #expect(pressed(-6, 0) == ["left"])
    // The inner right corner of Down, which used to be Zoom in.
    #expect(pressed(2.5, 4) == ["down"])
    #expect(pressed(-2.5, -4) == ["up"])
    #expect(pressed(0, 1) == ["middle"])
    #expect(pressed(0, 12).isEmpty)
    // The middle of each arm's frame, where VoiceOver presses, belongs to that arm.
    for control in controls { #expect(pressed(control.at.x - 50, control.at.y - 40) == [control.label]) }
}

@MainActor @Test func controlsSayWhatTheyAreSetTo() async {
    let model = CameraModel(camera: FakeCamera(), library: PhotoLibrary(directory: tempDirectory()),
                            defaults: UserDefaults(suiteName: "spoken-tests-\(UUID().uuidString)")!)
    model.dateStampOn = true
    #expect(model.spokenValues["Date stamp"] == "On")
    #expect(model.spokenValues["Framing lines"] == "Off")
    #expect(model.spokenValues["Self-timer"] == "Off")
    #expect(model.spokenValues["T"] == "Not zoomed")
    model.dateStampOn = false
    model.showsGrid = true
    model.zoom = 1.5
    #expect(model.spokenValues["Date stamp"] == "Off")
    #expect(model.spokenValues["Framing lines"] == "On")
    #expect(model.spokenValues["W"] == "1.5 times")
}
