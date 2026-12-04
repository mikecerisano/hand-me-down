import Foundation
import Testing
@testable import SnapshotDrawer

/// The disposable camera has to be wound on between pictures, as the real ones did.
@MainActor @Suite struct WindingTests {
    let camera = FakeCamera()
    let library = PhotoLibrary(directory: tempDirectory())
    let model: CameraModel

    init() {
        model = CameraModel(camera: camera, library: library, reviewDuration: .milliseconds(10), flashCharge: .milliseconds(80),
                            defaults: UserDefaults(suiteName: "winding-\(UUID().uuidString)")!)
    }

    @Test func aFreshDisposableIsReadyToShoot() async {
        await model.appear()
        model.select("disposable")
        #expect(!model.needsWinding)
        await model.shutter()
        #expect(await library.all().count == 1)
    }

    @Test func afterAShotItWillNotShootAgainUntilWound() async {
        await model.appear()
        model.select("disposable")
        await model.shutter()
        #expect(model.needsWinding)
        try? await Task.sleep(for: .milliseconds(30))
        await model.shutter()
        #expect(await library.all().count == 1, "the shutter is locked")
        #expect(model.status == .ready)
    }

    @Test func windingPartWayIsNotEnoughAndWindingAllTheWayUnlocksIt() async {
        await model.appear()
        model.select("disposable")
        await model.shutter()
        try? await Task.sleep(for: .milliseconds(30))
        #expect(model.wind(by: 0.5))
        #expect(model.needsWinding)
        #expect(model.wind(by: 0.6))
        #expect(!model.needsWinding)
        // Once it stops, the wheel will not turn further.
        #expect(!model.wind(by: 0.3))
        await model.shutter()
        #expect(await library.all().count == 2)
    }

    @Test func otherCamerasNeverNeedWinding() async {
        await model.appear()
        await model.shutter()
        #expect(!model.needsWinding)
        #expect(!model.wind(by: 0.5))
    }

    /// Winding is for between pictures. A camera picked up again is always ready for its first.
    @Test func aCameraPickedUpAgainIsFoundAlreadyWoundOn() async {
        await model.appear()
        model.select("disposable")
        await model.shutter()
        try? await Task.sleep(for: .milliseconds(30))
        #expect(model.needsWinding)
        model.select("pink-compact")
        #expect(!model.needsWinding)
        model.select("disposable")
        #expect(!model.needsWinding)
    }

    @Test func pickingUpAnotherCameraClearsTheScreenUntilItsOwnPictureArrives() async throws {
        await model.appear()
        await camera.send(frame: try LookRenderer().develop(originalAt: fixture("scene.heic")))
        try await Task.sleep(for: .milliseconds(100))
        #expect(model.lcdImage != nil)
        model.step(1)
        #expect(model.lcdImage == nil, "no picture wearing the old camera's look is left on the new camera's screen")
    }

    @Test func everyRecordedSoundClipIsInTheApp() {
        #expect(Clips.shared.allLoaded)
    }

    /// Old flashes took a moment to charge. The lamp shows it, but the camera never refuses a picture for it.
    @Test func theSilverBricksFlashShowsItsChargeButNeverHoldsUpAPicture() async throws {
        await model.appear()
        model.select("silver-brick")
        model.flashOn = true
        #expect(model.flashIsCharging)
        await model.shutter()
        #expect(await library.all().count == 1, "the picture is taken even while the flash charges")
        #expect(model.lockedPresses == 0)
        // It charges again after firing.
        #expect(model.flashIsCharging)
        try await Task.sleep(for: .milliseconds(140))
        #expect(!model.flashIsCharging)
    }

    @Test func aModernCamerasFlashIsReadyAtOnce() async {
        await model.appear()
        model.flashOn = true
        #expect(!model.flashIsCharging)
        await model.shutter()
        #expect(await library.all().count == 1)
    }

    @Test func turningTheFlashOffStopsItCharging() async {
        await model.appear()
        model.select("disposable")
        model.flashOn = true
        model.flashOn = false
        #expect(!model.flashIsCharging)
    }
}

@MainActor @Suite struct NeverWaitingTests {
    @Test func aSecondPictureCanBeTakenWhileTheFirstIsStillOnTheScreenAndAPickedUpCameraIsAlreadyWound() async throws {
        let library = PhotoLibrary(directory: tempDirectory())
        let defaults = UserDefaults(suiteName: "never-\(UUID().uuidString)")!
        let model = CameraModel(camera: DemoCamera(), library: library, reviewDuration: .seconds(5), defaults: defaults)
        await model.appear()
        let first = Task { await model.shutter() }
        // Wait for the first to be on the screen, then shoot straight through it.
        for _ in 0..<200 where model.status != .reviewing { try await Task.sleep(for: .milliseconds(10)) }
        #expect(model.status == .reviewing)
        let second = Task { await model.shutter() }
        for _ in 0..<200 where await library.all().count < 2 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(await library.all().count == 2)
        first.cancel(); second.cancel()

        // The disposable needs winding after a picture, but never when it is picked up again.
        let film = CameraModel(camera: DemoCamera(), library: library, reviewDuration: .milliseconds(10), defaults: defaults)
        await film.appear()
        film.select("disposable")
        await film.shutter()
        #expect(film.needsWinding)
        film.select("pink-compact")
        film.select("disposable")
        #expect(!film.needsWinding)
    }
}

@MainActor @Suite struct WearTests {
    @Test func aCameraWearsInStagesAsItTakesPicturesAndOldPicturesAreCreditedOnce() {
        #expect(Wear.level(shots: 0) == 0)
        #expect(Wear.level(shots: 8) == 1)
        #expect(Wear.level(shots: 59) == 2)
        #expect(Wear.level(shots: 500) == 4)
        let defaults = UserDefaults(suiteName: "wear-\(UUID().uuidString)")!
        Wear.catchUp(taken: ["toy": 30], defaults: defaults)
        #expect(Wear.level(for: "toy", defaults: defaults) == 2)
        Wear.tookPicture(with: "toy", defaults: defaults)
        #expect(Wear.shots(for: "toy", defaults: defaults) == 31)
        // Only ever once: binning prints later does not un-wear a camera, and a second run does not reset it.
        Wear.catchUp(taken: ["toy": 500], defaults: defaults)
        #expect(Wear.shots(for: "toy", defaults: defaults) == 31)
    }
}

@MainActor @Suite struct ScreenFlashTests {
    @Test func facingYouWithTheFlashOnTheScreenLightsForThePictureAndGoesOutAfter() async throws {
        let library = PhotoLibrary(directory: tempDirectory())
        let model = CameraModel(camera: DemoCamera(), library: library, reviewDuration: .milliseconds(10),
                                defaults: UserDefaults(suiteName: "flash-\(UUID().uuidString)")!)
        model.screenFlashLead = .milliseconds(120)
        await model.appear()
        model.flashOn = true

        // Facing away, a real flash does the work: the screen stays as it is.
        let away = Task { await model.shutter() }
        try await Task.sleep(for: .milliseconds(40))
        #expect(!model.screenFlash)
        await away.value

        await model.flipCamera()
        #expect(model.isFront)
        let facing = Task { await model.shutter() }
        try await Task.sleep(for: .milliseconds(40))
        #expect(model.screenFlash, "lit before the picture is taken")
        await facing.value
        #expect(!model.screenFlash)
        #expect(await library.all().count == 2)
    }
}
