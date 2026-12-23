import Foundation
import Testing
@testable import SnapshotDrawer

/// The disposable can advance by hand or finish winding on the next shutter press.
@MainActor @Suite struct WindingTests {
    let camera = FakeCamera()
    let library = PhotoLibrary(directory: tempDirectory())
    let model: CameraModel

    init() {
        model = CameraModel(camera: camera, library: library, reviewDuration: .milliseconds(10), flashCharge: .milliseconds(400),
                            defaults: UserDefaults(suiteName: "winding-\(UUID().uuidString)")!)
    }

    @Test func aFreshDisposableIsReadyToShoot() async {
        await model.appear()
        model.select("disposable")
        #expect(!model.needsWinding)
        await model.shutter()
        #expect(await library.all().count == 1)
    }

    @Test func theNextShutterPressAdvancesAnUntouchedWheelAndTakesThePicture() async {
        await model.appear()
        model.select("disposable")
        await model.shutter()
        #expect(model.needsWinding)
        model.shutterDown()
        await model.shutterUp()
        #expect(await library.all().count == 2)
        #expect(model.automaticWinding == 1)
        #expect(model.needsWinding)
    }

    @Test func shutterFinishesAPartialWind() async {
        await model.appear()
        model.select("disposable")
        await model.shutter()
        #expect(model.wind(by: 0.75))
        await model.appear()
        await model.shutter()
        #expect(model.automaticWinding == 0.25)
        #expect(await library.all().count == 2)
    }

    @Test func aFullManualWindNeedsNoAutomaticAdvance() async {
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
        #expect(model.automaticWinding == 0)
        #expect(await library.all().count == 2)
    }

    @Test func holdingAnUnwoundCameraDuringReviewRecordsOneMovie() async throws {
        let recorder = FakeRecorder()
        let film = CameraModel(camera: camera, library: library, reviewDuration: .seconds(3),
                               holdDelay: .milliseconds(30), recorder: recorder,
                               defaults: UserDefaults(suiteName: UUID().uuidString)!)
        await film.appear()
        film.select("disposable")
        let first = Task { await film.shutter() }
        for _ in 0..<200 where film.status != .reviewing { try await Task.sleep(for: .milliseconds(5)) }
        #expect(film.needsWinding && film.status == .reviewing)
        film.shutterDown()
        for _ in 0..<200 where film.status != .recording { try await Task.sleep(for: .milliseconds(5)) }
        #expect(film.status == .recording)
        await camera.send(frame: try LookRenderer().develop(originalAt: fixture("scene.heic")))
        for _ in 0..<200 where await recorder.frames == 0 { try await Task.sleep(for: .milliseconds(5)) }
        await film.shutterUp()
        first.cancel()
        await first.value
        let records = await library.all()
        #expect(records.map(\.isVideo) == [true, false])
        #expect(film.exposures(on: "disposable") == 1)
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

    /// Old flashes took a moment to charge. The lamp shows it, but the camera never refuses a picture for it.
    @Test func theSilverBricksFlashShowsItsChargeButNeverHoldsUpAPicture() async throws {
        await model.appear()
        model.select("silver-brick")
        model.flashOn = true
        #expect(model.flashIsCharging)
        let shot = Task { await model.shutter() }
        // The review render can outlast the charge on a busy simulator. Inspect the lamp
        // when the film is saved, while the render is still in flight.
        for _ in 0..<400 where model.frameCount == 0 { try await Task.sleep(for: .milliseconds(5)) }
        #expect(model.flashIsCharging)
        await shot.value
        #expect(await library.all().count == 1, "the picture is taken even while the flash charges")
        for _ in 0..<200 where model.flashIsCharging { try await Task.sleep(for: .milliseconds(5)) }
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
    @Test func aCameraWearsInStagesAsItTakesPicturesAndOldPicturesAreCredited() {
        #expect(Wear.level(shots: 0) == 0)
        #expect(Wear.level(shots: 8) == 1)
        #expect(Wear.level(shots: 59) == 2)
        #expect(Wear.level(shots: 500) == 4)
        let defaults = UserDefaults(suiteName: "wear-\(UUID().uuidString)")!
        Wear.catchUp(taken: ["toy": 30], defaults: defaults)
        #expect(Wear.level(for: "toy", defaults: defaults) == 2)
        Wear.tookPicture(with: "toy", defaults: defaults)
        #expect(Wear.shots(for: "toy", defaults: defaults) == 31)
        // Binning prints later does not un-wear a camera.
        Wear.catchUp(taken: ["toy": 12], defaults: defaults)
        #expect(Wear.shots(for: "toy", defaults: defaults) == 31)
    }

    @Test func aRestoreAfterAnEmptyFirstLaunchBringsTheScuffsBack() async throws {
        let defaults = UserDefaults(suiteName: "wear-\(UUID().uuidString)")!
        Wear.catchUp(taken: [:], defaults: defaults)
        let library = PhotoLibrary(directory: tempDirectory())
        for _ in 0..<8 {
            _ = try await library.add(original: Data([1, 2]), fileExtension: "heic", capturedAt: .now,
                                      cameraID: "toy", flashFired: false, dateStampOn: false)
        }
        _ = try await library.add(original: Data([1, 2]), fileExtension: "mov", capturedAt: .now,
                                  cameraID: "tape", flashFired: false, dateStampOn: false)
        let taken = Wear.taken(in: try await library.checkedRecords())
        #expect(taken == ["toy": 8])
        Wear.catchUp(taken: taken, defaults: defaults)
        #expect(Wear.level(for: "toy", defaults: defaults) == 1)
    }

    @Test func picturesBroughtInFromPhotosDoNotWearACameraEvenAfterARestore() async throws {
        let root = tempDirectory(), folder = root.appending(path: "backup")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let library = PhotoLibrary(directory: root.appending(path: "source"))
        for number in 1...3 {
            _ = try await library.add(original: Data([1, UInt8(number)]), fileExtension: "heic", capturedAt: .now,
                                      cameraID: "toy", flashFired: false, dateStampOn: false, imported: number > 1)
        }
        #expect(Wear.taken(in: try await library.checkedRecords()) == ["toy": 1])
        // What comes back has no arrival date either. The backup still knows which one the camera took.
        let archive = DrawerArchive()
        _ = try await archive.save(library: library, in: folder, verify: false)
        let index = try #require(try FileManager.default.contentsOfDirectory(atPath: folder.path).first(where: DrawerArchive.isIndex))
        let target = PhotoLibrary(directory: root.appending(path: "target"))
        #expect(try await archive.restore(from: folder, index: index, library: target) == 3)
        #expect(Wear.taken(in: try await target.checkedRecords()).isEmpty)
        #expect(await archive.picturesTaken == ["toy": 1])
    }

    @Test func aLockScreenShotWearsTheCameraOnce() async throws {
        let camera = "wear-\(UUID().uuidString)"
        defer { UserDefaults.shelf.removeObject(forKey: "shots-\(camera)") }
        let session = PhotoLibrary(directory: tempDirectory())
        let shot = try await session.add(original: Data([1, 2]), fileExtension: "heic", capturedAt: .now,
                                         cameraID: camera, flashFired: false, dateStampOn: false)
        let original = await session.originalURL(for: shot)
        let drawer = PhotoLibrary(directory: tempDirectory(), personalDrawer: true)
        #expect(try await drawer.adopt(shot, fileAt: original))
        #expect(try await !drawer.adopt(shot, fileAt: original))
        for _ in 0..<200 where Wear.shots(for: camera) == 0 { try await Task.sleep(for: .milliseconds(10)) }
        try await Task.sleep(for: .milliseconds(50))
        #expect(Wear.shots(for: camera) == 1)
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

@Suite struct RecordedSoundTests {
    @Test func everyRecordedSoundClipIsInTheApp() {
        let bank = ClipPlayers()
        for clip in Clips.Clip.allCases {
            #expect(bank.prepare(clip).first?.duration ?? 0 > 0)
        }
    }

    @Test func preparingTheFunSnapLoadsOnlyItsShutterAndWheel() throws {
        let bank = ClipPlayers()
        #expect(bank.players.isEmpty)
        bank.prepare(for: CameraCatalog.camera(id: "disposable"))
        let shutter = try #require(bank.players[.plasticShutter]?.first)
        let wheel = try #require(bank.players[.windClick])
        #expect(wheel.count == 2)
        #expect(wheel.first !== wheel.last)
        #expect(bank.playerToPlay(.plasticShutter) === shutter)
        #expect(bank.players[.plasticShutter]?.count == 1)
        #expect(bank.players.count == 2)
        bank.prepare(for: CameraCatalog.camera(id: "pink-compact"))
        #expect(bank.players[.digitalShutter]?.count == 1)
        #expect(bank.players.count == 3)
    }
}
