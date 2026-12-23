import CoreGraphics
import CoreImage
import Foundation
import Testing
@testable import SnapshotDrawer

/// How the built-in cameras answer the hand: the zoom, the flash switches and the TapeMate's light.
@MainActor @Suite struct CameraFeelTests {
    let camera = FakeCamera()
    let recorder = FakeRecorder()
    let library = PhotoLibrary(directory: tempDirectory())
    let model: CameraModel

    init() {
        model = CameraModel(camera: camera, library: library,
                            reviewDuration: .milliseconds(20), timerTick: .milliseconds(10),
                            failureDuration: .milliseconds(40), holdDelay: .milliseconds(30), recorder: recorder,
                            defaults: UserDefaults(suiteName: "camera-feel-\(UUID().uuidString)")!)
    }

    private func wait(for condition: () -> Bool) async throws {
        for _ in 0..<600 where !condition() { try await Task.sleep(for: .milliseconds(5)) }
        try #require(condition())
    }

    // MARK: Zoom

    private var zoomIn: Control { Control("T", frame: .zero) {}.zooms(.closer, model) }

    @Test func aHeldZoomDoublesInTheTimeItShouldAndStopsAtBothEnds() {
        let began = ContinuousClock.now
        let closer = ZoomGlide(from: 1, way: .closer, filming: false, began: began)
        #expect(closer.position(at: began) == 1)
        #expect(abs(closer.position(at: began + .seconds(1)) - 2) < 0.001)
        #expect(closer.position(at: began + .seconds(9)) == 4)
        let filming = ZoomGlide(from: 1, way: .closer, filming: true, began: began)
        #expect(filming.position(at: began + .seconds(1)) < 1.6)
        let wider = ZoomGlide(from: 4, way: .wider, filming: false, began: began)
        #expect(abs(wider.position(at: began + .seconds(1)) - 2) < 0.001)
        #expect(wider.position(at: began + .seconds(9)) == 1)
        #expect(!ZoomGlide(from: 4, way: .closer, filming: false).hasRoom)
        #expect(ZoomGlide.rest(1.02) == 1 && ZoomGlide.rest(3.98) == 4 && ZoomGlide.rest(1.4) == 1.4)
    }

    @Test func aPressAnswersForItsOwnTapAndNoOther() {
        let now = ContinuousClock.now
        var touch = HeldTouch()
        // Each answer changes the touch, which #expect cannot do itself.
        let unpressed = touch.answers(at: now)
        #expect(!unpressed)
        touch.down()
        touch.up(at: now)
        let first = touch.answers(at: now + .milliseconds(5))
        #expect(first)
        let second = touch.answers(at: now + .milliseconds(10))
        #expect(!second)
        // A finger that slid off the button gave no tap. A later VoiceOver tap is its own.
        touch.down()
        touch.up(at: now)
        let late = touch.answers(at: now + .seconds(2))
        #expect(!late)
    }

    @Test func aTapMovesTheLensOneStepOnce() async {
        await model.appear()
        let button = zoomIn
        button.held?(true)
        button.held?(false)
        button.action()
        #expect(model.zoom == 1.5)
        #expect(model.zoomMoves > 0 && !model.handsFull)
    }

    @Test func aTapWithNoPressStillMovesTheLens() async {
        await model.appear()
        zoomIn.action()
        #expect(model.zoom == 1.5)
        #expect(model.spokenValues["T"] == "1.5 times")
    }

    @Test func holdingKeepsZoomingAndLettingGoStopsIt() async throws {
        await model.appear()
        let button = zoomIn
        button.held?(true)
        #expect(model.handsFull)
        try await wait { model.zoom > 1.4 }
        button.held?(false)
        button.action()
        let stopped = model.zoom
        #expect(stopped < 4 && !model.handsFull)
        try await Task.sleep(for: .milliseconds(200))
        #expect(model.zoom == stopped)
        #expect(await camera.events.last { $0.hasPrefix("zoom") } == "zoom \(stopped)")
    }

    @Test func aHeldZoomStopsAtTheEndByItself() async throws {
        await model.appear()
        model.zoom = 3.5
        model.zoomPressed(.closer)
        try await wait { model.zoom == 4 }
        #expect(model.zoomStops == 1 && !model.handsFull)
        model.zoomReleased()
        #expect(model.zoom == 4)
        let moves = model.zoomMoves
        model.zoomPressed(.closer)
        model.zoomReleased()
        #expect(model.zoomStops == 2 && model.zoomMoves == moves)
    }

    /// The number on the screen used to climb to 4 whatever the lens could do.
    @Test func aLensWithLessTravelNeverClaimsMore() async throws {
        await camera.set(zoomReach: 3)
        await model.appear()
        model.zoom = 3.5
        #expect(model.zoom == 3)
        let moves = model.zoomMoves
        model.zoomPressed(.closer)
        #expect(model.zoomStops == 1 && !model.handsFull)
        model.zoomReleased()
        zoomIn.action()
        #expect(model.zoom == 3 && model.zoomMoves == moves)
        model.zoom = 2.5
        model.zoomPressed(.closer)
        try await wait { !model.handsFull }
        #expect(model.zoom == 3)
    }

    @Test func aLensWithLessTravelTakesOverNoFurtherThanItGoes() async {
        await model.appear()
        model.zoom = 4
        await camera.set(zoomReach: 2)
        await model.flipCamera()
        #expect(model.zoom == 2)
        #expect(await camera.events.last { $0.hasPrefix("zoom") } == "zoom 2.0")
    }

    enum Ending: CaseIterable { case interruption, leaving, flip, swap }

    @Test(arguments: Ending.allCases)
    func aHeldZoomNeverOutlastsWhatEndsIt(_ ending: Ending) async throws {
        await model.appear()
        model.zoomPressed(.closer)
        try await wait { model.zoom > 1.2 }
        switch ending {
        case .interruption: await model.cameraInterrupted()
        case .leaving: await model.disappear()
        case .flip: await model.flipCamera()
        case .swap: model.select("disposable")
        }
        #expect(!model.handsFull)
        let zoom = model.zoom
        #expect(ending == .swap ? zoom == 1 : zoom > 1.2)
        // The finger is still down, and lifts later. Neither moves the lens again.
        try await Task.sleep(for: .milliseconds(150))
        model.zoomReleased()
        #expect(model.zoom == zoom)
        #expect(await camera.events.last { $0.hasPrefix("zoom") } == "zoom \(zoom)")
    }

    /// A handmade rocker repeats its step while it is held, and only the lift ends that.
    @Test func aRepeatingRockerStopsAtAnInterruption() async throws {
        await model.appear()
        model.zoom += 0.5
        await model.cameraInterrupted()
        model.zoom += 0.5
        #expect(model.zoom == 1.5)
        try await Task.sleep(for: .milliseconds(550))
        model.zoom += 0.5
        #expect(model.zoom == 2)
    }

    @Test func pickingUpAnotherCameraNeverSoundsTheLensMotor() async {
        await model.appear()
        model.zoom = 2
        let moves = model.zoomMoves
        #expect(moves == 1)
        model.select("disposable")
        #expect(model.zoom == 1 && model.zoomMoves == moves)
    }

    @Test func theShutterWorksWhileTheLensMoves() async {
        await model.appear()
        model.zoomPressed(.closer)
        await model.shutter()
        #expect(await camera.events.contains("capture"))
        #expect(model.frameCount == 1)
        model.zoomReleased()
    }

    // MARK: Flash switches

    @Test func aFlashKnobFollowsTheThumbBetweenItsOwnStops() {
        let track = CGRect(x: 83, y: 8, width: 13, height: 4.8)
        let off = Control.flashSlide(track: track, touch: track.insetBy(dx: -4, dy: -3), model: model)
        #expect(off.part == "knob" && off.label == "Flash" && off.at.x == track.midX)
        // Where the bodies draw the knob when it is off, and where it goes under a thumb.
        #expect(abs(track.midX + (off.slider?.position ?? 0) - (track.minX + 3.4)) < 0.001)
        #expect((off.slider?.position(offset: 2) ?? 0) < 0)
        #expect((off.slider?.position(offset: 5) ?? 0) > 0)
        off.action()
        #expect(model.flashOn)
        let on = Control.flashSlide(track: track, touch: track, model: model)
        #expect(on.slider?.isOn == true)
        #expect(abs(track.midX + (on.slider?.position ?? 0) - (track.maxX - 3.4)) < 0.001)
        // Pushing a switch that is on further on leaves it on.
        #expect((on.slider?.position(offset: 9) ?? 0) > 0)
    }

    // MARK: The TapeMate's light

    /// What the phone's lamp was told, in order.
    @MainActor private final class Lamp { var said: [Bool] = []; var works = true; var backInTime = false }

    private func tapeMate(working: Bool = true) async -> Lamp {
        let lamp = Lamp()
        lamp.works = working
        model.lamp = { on in lamp.said.append(on); return lamp.works }
        model.select("camcorder")
        await model.appear()
        return lamp
    }

    private func film() async throws {
        model.shutterDown()
        try await wait { model.status == .recording }
    }

    private func filmOneFrame() async throws {
        await camera.send(frame: CIImage(color: .gray).cropped(to: CGRect(x: 0, y: 0, width: 640, height: 480)))
        for _ in 0..<400 {
            if await recorder.frames > 0 { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("No frame was filmed")
    }

    @Test func theLightStaysOnThroughFramingAndFilmingAndGoesOutWithTheVideo() async throws {
        let lamp = await tapeMate()
        model.flashOn = true
        try await wait { lamp.said == [true] }
        try await film()
        #expect(model.flashOn)
        try await filmOneFrame()
        #expect(model.flashOn)
        await model.shutterUp()
        #expect(!model.flashOn)
        try await wait { lamp.said.last == false }
    }

    /// Losing the microphone can put the lamp out, and this picture has no other light.
    @Test func aSlowPressThatBecomesAPictureWaitsForTheLightToComeBack() async throws {
        let lamp = await tapeMate()
        model.lamp = { [camera] on in
            lamp.said.append(on)
            if lamp.said.count == 3 {
                try? await Task.sleep(for: .milliseconds(50))
                let events = await camera.events
                lamp.backInTime = events.contains("audio off") && !events.contains("capture")
            }
            return true
        }
        model.flashOn = true
        try await film()
        await model.shutterUp()
        #expect(lamp.said == [true, true, true])
        #expect(lamp.backInTime)
        let prints = await library.all()
        #expect(prints.count == 1 && prints.first?.flashFired == false)
        #expect(model.flashOn)
    }

    @Test func aPictureUnderTheLightFiresNoFlashAndLeavesItOn() async throws {
        _ = await tapeMate()
        model.flashOn = true
        await model.shutter()
        #expect(await library.all().first?.flashFired == false)
        #expect(model.flashOn)
    }

    @Test(arguments: Ending.allCases)
    func theLightGoesOutWith(_ ending: Ending) async throws {
        let lamp = await tapeMate()
        model.flashOn = true
        try await wait { lamp.said == [true] }
        switch ending {
        case .interruption: await model.cameraInterrupted()
        case .leaving: await model.disappear()
        case .flip: await model.flipCamera()
        case .swap: model.select("pink-compact")
        }
        #expect(!model.flashOn)
        try await wait { lamp.said == [true, false] }
    }

    @Test func swipingPastTheLightNeitherLightsItNorCostsTheOthersTheirFlash() async throws {
        let lamp = await tapeMate()
        model.select("pink-compact")
        model.flashOn = true
        model.select("camcorder")
        #expect(!model.flashOn)
        model.select("instant")
        #expect(model.flashOn)
        try await Task.sleep(for: .milliseconds(30))
        #expect(lamp.said.isEmpty)
    }

    @Test func theKeyGoesDarkWhenTheLampCannotBeLit() async throws {
        let lamp = await tapeMate(working: false)
        model.flashOn = true
        try await wait { !model.flashOn }
        #expect(lamp.said.first == true)
    }

    /// Facing you there is no lamp. The screen still flashes for a picture, but cannot light a video.
    @Test func facingYouTheKeyIsAScreenFlashForPicturesOnly() async throws {
        let lamp = await tapeMate()
        model.screenFlashLead = .zero
        await model.flipCamera()
        model.flashOn = true
        await model.shutter()
        #expect(await library.all().first?.flashFired == true)
        #expect(model.flashOn && lamp.said.isEmpty)
        try await wait { model.status == .ready }
        try await film()
        try await filmOneFrame()
        try await wait { !model.flashOn }
        // Nothing can light this video, so the key does not say otherwise.
        model.toggleLight()
        #expect(!model.flashOn)
        await model.shutterUp()
        try await wait { model.status == .ready }
        model.toggleLight()
        #expect(model.flashOn && lamp.said.isEmpty)
    }

    /// Held long enough to start a video, let go before there was one: still a picture, still with its flash.
    @Test func facingYouASlowPressStillFlashes() async throws {
        let lamp = await tapeMate()
        model.screenFlashLead = .zero
        await model.flipCamera()
        model.flashOn = true
        try await film()
        #expect(model.flashOn)
        await model.shutterUp()
        let prints = await library.all()
        #expect(prints.count == 1 && prints.first?.flashFired == true)
        #expect(model.flashOn && lamp.said.isEmpty)
    }

    // MARK: After the shot

    @Test func aPrintGoesIntoTheDrawerOnceItHasBeenLookedAtUntilTheDrawerIsOpened() {
        func lands(_ old: CameraModel.Status, _ new: CameraModel.Status, taken: Int = 1, landed: Int = 0, seen: Bool = false) -> Bool {
            PrintArrival.lands(from: old, to: new, taken: taken, landed: landed, seen: seen)
        }
        #expect(lands(.reviewing, .ready))
        // The next press cuts the look short, and the print still goes in.
        #expect(lands(.reviewing, .saving, taken: 2, landed: 1))
        #expect(!lands(.saving, .reviewing))
        #expect(!lands(.saving, .ready))
        // PLAY looks at the same print again. Nothing new went in.
        #expect(!lands(.reviewing, .ready, taken: 1, landed: 1))
        #expect(!lands(.reviewing, .ready, seen: true))
    }

    /// Building and photographing the cameras either side holds up the finder, so it asks this first.
    @Test func theHandsAreFullFromThePressToTheSavedPicture() async throws {
        await model.appear()
        #expect(!model.handsFull)
        model.shutterDown()
        #expect(model.handsFull)
        try await wait { model.status == .recording }
        #expect(model.handsFull)
        await model.shutterUp()
        try await wait { model.status == .ready }
        #expect(!model.handsFull)
        let timer = Task { await model.selfTimer(seconds: 3) }
        try await wait { model.timerRemaining != nil }
        #expect(model.handsFull)
        await model.selfTimer(seconds: 3)
        await timer.value
        #expect(!model.handsFull)
    }
}
