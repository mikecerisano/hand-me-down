import CoreImage
import CoreMedia
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Testing
@testable import SnapshotDrawer

private actor Counter { var value = -1; func set(_ v: Int) { value = v } }

@MainActor @Suite struct CameraModelTests {
    let camera = FakeCamera()
    let recorder = FakeRecorder()
    let directory = tempDirectory()
    let library: PhotoLibrary
    let model: CameraModel

    init() {
        library = PhotoLibrary(directory: directory)
        model = CameraModel(camera: camera, library: library, reviewDuration: .milliseconds(30), timerTick: .milliseconds(10),
                            failureDuration: .milliseconds(40), holdDelay: .milliseconds(60), questionPause: .milliseconds(20), recorder: recorder,
                            // Its own settings, so a camera chosen in another test or in the app cannot leak in.
                            defaults: UserDefaults(suiteName: "camera-model-tests-\(UUID().uuidString)")!)
    }

    @Test func lockedGeometryStaysLandscapeThroughRotation() {
        let cover = LockedCameraLayout(in: CGSize(width: 466, height: 678))
        #expect(cover.upright)
        #expect(cover.size == CGSize(width: 678, height: 466))
        for bounds in [CGSize(width: 678, height: 466), CGSize(width: 333, height: 333),
                       CGSize(width: 951, height: 669), CGSize(width: 390, height: 844), .zero] {
            let layout = LockedCameraLayout(in: bounds)
            #expect(layout.size.width > layout.size.height)
            #expect(abs(layout.size.width / layout.size.height - 678.0 / 466) < 0.0001)
            if bounds != .zero {
                #expect(layout.size.width <= max(bounds.width, bounds.height) + 0.001)
                #expect(layout.size.height <= min(bounds.width, bounds.height) + 0.001)
            }
        }
    }

    private func lockedModel() -> CameraModel {
        CameraModel(camera: camera, library: library, reviewDuration: .milliseconds(10),
                    defaults: UserDefaults(suiteName: "locked-camera-tests-\(UUID())")!, lockedCapture: true)
    }

    @Test func lockedStartRecoversFromTransientInterruptionWithoutShooting() async {
        let locked = lockedModel()
        await camera.interruptNextStart()
        await locked.appear()
        #expect(locked.status == .ready)
        #expect(await camera.starts == 2)
        #expect(locked.frameCount == 0)
        #expect(await library.all().isEmpty)
        await locked.disappear()
    }

    @Test func lockedRestartIsDistinctFromTakingAPicture() async {
        let locked = lockedModel()
        await camera.set(startError: FakeCaptureError())
        await locked.appear()
        #expect(await camera.starts == 3)
        #expect(locked.needsStartRetry)
        await camera.set(startError: nil)
        locked.shutterDown(from: .hardware)
        await locked.shutterUp(from: .hardware)
        #expect(locked.needsFreshPress)
        #expect(!locked.needsStartRetry)
        #expect(await library.all().isEmpty)
        locked.shutterDown(from: .hardware)
        await locked.shutterUp(from: .hardware)
        #expect(!locked.needsFreshPress)
        #expect(locked.frameCount == 1)
        #expect(await library.all().count == 1)
        await locked.disappear()
    }

    @Test func shutterSavesOneRecord() async throws {
        await model.appear()
        model.flashOn = true
        model.dateStampOn = false
        await model.shutter()
        let all = await library.all()
        #expect(all.count == 1)
        #expect(all.first?.cameraID == "pink-compact")
        #expect(all.first?.flashFired == true)
        #expect(all.first?.dateStampOn == false)
        #expect(model.frameCount == 1)
    }

    @Test func playReviewsTheLatestClipAndGivesWayToTheShutter() async throws {
        await model.appear()
        await model.shutter()
        let file = directory.appending(path: "example.mov")
        try Data([1, 2, 3]).write(to: file)
        let clip = try await library.add(movieAt: file, duration: 2, capturedAt: .now, cameraID: "pink-compact")
        let stored = await library.originalURL(for: clip)
        await model.reviewLast()
        let first = try #require(model.movieReview)
        #expect(first.url == stored)
        #expect(model.status == .reviewing)
        await model.reviewLast()
        #expect(model.status == .ready)
        #expect(model.movieReview == nil)

        await model.reviewLast()
        let replay = try #require(model.movieReview)
        model.finishMovieReview(first, failed: true)
        #expect(model.movieReview == replay)
        model.shutterDown()
        #expect(model.movieReview == nil)
        await model.shutterUp()
        model.finishMovieReview(replay)
        let records = await library.all()
        #expect(records.count == 3)
        #expect(records.first?.isVideo == false)
    }

    @Test func shootingControlsLeavePlaybackAndAPlaybackErrorIsRecoverable() async throws {
        await model.appear()
        let file = directory.appending(path: "example.mov")
        try Data([1, 2, 3]).write(to: file)
        _ = try await library.add(movieAt: file, duration: 3, capturedAt: .now, cameraID: "pink-compact")
        await model.reviewLast()
        let clip = try #require(model.movieReview)
        model.finishMovieReview(clip, failed: true)
        #expect(model.status == .failed("Can't play video"))
        #expect(model.movieReview == nil)
        for _ in 0..<100 where model.status != .ready { try await Task.sleep(for: .milliseconds(5)) }

        await model.reviewLast()
        try #require(model.movieReview != nil)
        await model.flipCamera()
        #expect(model.isFront && model.movieReview == nil)
        await model.reviewLast()
        try #require(model.movieReview != nil)
        model.zoom = 2
        #expect(model.status == .ready && model.movieReview == nil)
        await model.reviewLast()
        try #require(model.movieReview != nil)
        await model.selfTimer(seconds: 1)
        #expect(model.movieReview == nil)
        #expect(await library.all().count == 2)
    }

    @Test func portraitStillRemainsUprightInDrawerAndReplaysInLandscape() async throws {
        await camera.set(finder: FinderPose(clockwiseTurns: 1))
        await model.appear()
        await model.shutter()
        let record = try #require(await library.all().first)
        let original = await library.originalURL(for: record)
        #expect(try Data(contentsOf: original) == Data(contentsOf: fixture("portrait.dng")))
        let replay = try #require(model.lcdImage)
        #expect(replay.extent.width > replay.extent.height)
        let print = try #require(await Thumbnailer().render(record: record, originalAt: original, longEdge: 240))
        #expect(print.height > print.width)
        await model.reviewLast()
        let repeated = try #require(model.lcdImage)
        #expect(repeated.extent == replay.extent)
    }

    @Test(arguments: [0, 1, 2, 3])
    func replayUndoesOnlyTheShutterTurnAndMatchesSelfieMirror(turns: Int) throws {
        let source = CIImage(color: .red).cropped(to: CGRect(x: 0, y: 0, width: 40, height: 60))
            .composited(over: CIImage(color: .blue).cropped(to: CGRect(x: 0, y: 0, width: 80, height: 60)))
        let orientations: [CGImagePropertyOrientation] = [.up, .right, .down, .left]
        let upright = source.oriented(orientations[turns])
        for front in [false, true] {
            let pose = FinderPose(clockwiseTurns: turns, mirrored: front)
            let image = pose.replay(upright)
            #expect(pose.printSize(for: source.extent.size) == upright.extent.size)
            #expect(image.extent == source.extent)
            let pixels = Pixels(image)
            #expect(pixels.rgb(10, 25).r == (front ? 0 : 255))
            #expect(pixels.rgb(70, 25).b == (front ? 0 : 255))
            var initial = Edits()
            initial.shadows = 0.3
            let crop = try #require(pose.crop(initial, gate: 2.39))
            #expect(crop.shadows == 0.3)
            #expect(crop.aspect == (turns.isMultiple(of: 2) ? nil : 1 / 2.39))
            #expect(pose.crop(nil, gate: 1) == nil)
        }
    }

    @Test(arguments: [1, 3])
    func sidewaysHEICMetadataSurvivesDevelopmentAndPortraitCinemaCrop(turns: Int) async throws {
        let file = directory.appendingPathComponent("turned.heic")
        let source = try #require(CGImageSourceCreateWithURL(fixture("scene.heic") as CFURL, nil))
        let output = try #require(CGImageDestinationCreateWithURL(file as CFURL, UTType.heic.identifier as CFString, 1, nil))
        let orientation: CGImagePropertyOrientation = turns == 1 ? .right : .left
        CGImageDestinationAddImageFromSource(output, source, 0, [kCGImagePropertyOrientation: orientation.rawValue] as CFDictionary)
        try #require(CGImageDestinationFinalize(output))
        let pose = FinderPose(clockwiseTurns: turns)
        let portrait = try LookRenderer().develop(originalAt: file)
        #expect(portrait.extent.size == CGSize(width: 600, height: 800))
        let replay = Pixels(pose.replay(portrait))
        let reference = Pixels(try LookRenderer().develop(originalAt: fixture("scene.heic")))
        for y in [100, 490] {
            let actual = replay.mean(xRange: 100..<200, yRange: y..<(y + 40))
            let expected = reference.mean(xRange: 100..<200, yRange: y..<(y + 40))
            #expect(abs(actual.r - expected.r) + abs(actual.g - expected.g) + abs(actual.b - expected.b) < 15)
        }
        let spec = PackCamera.blockbuster.spec
        let print = PhotoRecord(id: UUID(), capturedAt: .now, cameraID: spec.id, lookID: spec.id,
                                flashFired: false, dateStampOn: false, originalFilename: file.lastPathComponent,
                                edits: pose.crop(nil, gate: spec.fixedAspect))
        let thumbnail = try #require(await Thumbnailer().render(record: print, originalAt: file, longEdge: 480))
        #expect(abs(Double(thumbnail.height) / Double(thumbnail.width) - 2.39) < 0.04)
    }

    @Test func statusSequence() async throws {
        await model.appear()
        let recorder = StatusRecorder(model)
        await camera.set(captureDelay: .milliseconds(30))
        await model.shutter()
        try await Task.sleep(for: .milliseconds(50))
        #expect(recorder.seen == [.ready, .saving, .reviewing, .ready])
    }

    @Test func secondPressWhileSavingIsIgnored() async throws {
        await model.appear()
        await camera.set(captureDelay: .milliseconds(50))
        async let first: Void = model.shutter()
        async let second: Void = model.shutter()
        _ = await (first, second)
        #expect(await library.all().count == 1)
    }

    @Test func deniedShowsPermissionNeeded() async throws {
        await camera.set(access: .denied)
        await model.appear()
        #expect(model.status == .permissionNeeded)
        #expect(model.status.showsCameraError)
        #expect(await camera.events.contains("start") == false)
    }

    @Test func undeterminedAsksThenStarts() async throws {
        await camera.set(access: .undetermined)
        await model.appear()
        #expect(await camera.events.prefix(1) == ["request"])
    }

    @Test func openingDuringCaptureStillSaves() async throws {
        await model.appear()
        await camera.set(captureDelay: .milliseconds(200))
        let savedWhenStopped = Counter()
        let library = library
        await camera.set(onStop: { await savedWhenStopped.set(await library.all().count) })

        let press = Task { await model.shutter() }
        for await _ in camera.captureStarted { break }
        await model.disappear()
        await press.value

        #expect(await savedWhenStopped.value == 1)
        #expect(await library.all().count == 1)
    }

    @Test func flashFollowsTheLensEvenBeforeTheModelCatchesUp() async throws {
        await model.appear()
        try await camera.setFront(true)
        #expect(!model.isFront)
        model.flashOn = true
        let press = Task { await model.shutter() }
        for _ in 0..<200 where !model.screenFlash { try await Task.sleep(for: .milliseconds(2)) }
        #expect(model.screenFlash)
        await press.value
        #expect(!model.screenFlash)
    }

    @Test func leavingDuringScreenFlashKeepsThePictureBeforeStoppingHardware() async throws {
        await model.appear()
        await model.flipCamera()
        model.flashOn = true
        let countAtStop = Counter()
        let library = library
        await camera.set(onStop: { await countAtStop.set(await library.all().count) })
        let press = Task { await model.shutter() }
        for _ in 0..<100 where !model.screenFlash { try await Task.sleep(for: .milliseconds(2)) }
        #expect(model.screenFlash)
        await model.disappear()
        await press.value
        #expect(await countAtStop.value == 1)
        #expect(!model.screenFlash)
    }

    @Test func noRAWStillSaves() async throws {
        await camera.set(raw: false)
        await model.appear()
        await model.shutter()
        #expect(await library.all().first?.originalFilename.hasSuffix(".heic") == true)
    }

    @Test func captureErrorReportsFailed() async throws {
        await model.appear()
        await camera.set(captureError: FakeCaptureError())
        await model.shutter()
        #expect(model.status == .failed("Camera error"))
        #expect(await library.all().isEmpty)

        await camera.set(captureError: nil)
        await model.shutter()
        #expect(await library.all().count == 1)
    }

    @Test func libraryErrorReportsFailed() async throws {
        await model.appear()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: directory.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path) }
        await model.shutter()
        #expect(model.status == .failed("Photo not saved yet"))
        #expect(await library.all().isEmpty)
    }

    @Test func theFinderComesBackByItselfWithoutTakingAPicture() async throws {
        await model.appear()
        #expect(await camera.starts == 1)
        await model.cameraCameBack()
        #expect(await camera.starts == 2 && model.status == .ready)
        await camera.set(startError: FakeCaptureError())
        await model.cameraCameBack()
        #expect(model.status == .failed("Camera error") && model.needsStartRetry)
        await camera.set(startError: nil)
        await model.cameraCameBack()
        #expect(model.status == .ready)
        #expect(await library.all().isEmpty)
        await model.disappear()
        let starts = await camera.starts
        await model.cameraCameBack()
        #expect(await camera.starts == starts)
    }

    @Test func aPhotoThatCouldNotBeSavedIsKeptAndSavedLater() async throws {
        await model.appear()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: directory.path)
        await model.shutter()
        #expect(model.status == .failed("Photo not saved yet"))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path)
        await model.shutter()
        for _ in 0..<40 where await library.all().count < 2 { try await Task.sleep(for: .milliseconds(50)) }
        let saved = await library.all()
        #expect(saved.count == 2)
        #expect(Set(saved.map(\.capturedAt)).count == 2)
    }

    @Test func liveFramesReachTheScreenWearingTheLook() async throws {
        await model.appear()
        #expect(model.lcdImage == nil)
        await camera.send(frame: try LookRenderer().develop(originalAt: fixture("scene.heic")))
        try await Task.sleep(for: .milliseconds(100))
        let lcd = try #require(model.lcdImage)
        #expect(lcd.extent.width == 640)
    }

    @Test(arguments: ["instant", "cancel", "silver-brick"])
    func preparedFinderOnlyAppearsOnTheIntendedCamera(destination: String) async throws {
        await model.appear()
        let frame = try LookRenderer().develop(originalAt: fixture("scene.heic"))
        model.prepareFinder(for: CameraCatalog.camera(id: "instant"))
        // One frame goes to the incoming Popprint, the next to the outgoing Pixie.
        await camera.send(frame: frame)
        await camera.send(frame: frame)
        for _ in 0..<200 where model.lcdImage == nil { try await Task.sleep(for: .milliseconds(5)) }
        let outgoing = try #require(model.lcdImage)
        #expect(outgoing.extent.width > outgoing.extent.height)

        if destination == "cancel" { model.cancelFinderPreparation() }
        model.select(destination == "cancel" ? "instant" : destination)
        if destination == "instant" {
            let incoming = try #require(model.lcdImage)
            #expect(incoming.extent.width == incoming.extent.height)
        } else {
            #expect(model.lcdImage == nil)
        }
    }

    @Test func renderRequestCarriesRecordSettings() async throws {
        await model.appear()
        model.flashOn = true
        await model.shutter()
        let record = try #require(await library.all().first)
        let request = record.renderRequest
        #expect(request.flashFired)
        #expect(request.dateStamp == record.capturedAt)
        #expect(request.seed == record.renderRequest.seed)
        var off = record; off.dateStampOn = false
        #expect(off.renderRequest.dateStamp == nil)
    }

    @Test func shutterPressOwnsTheCameraEvenIfASwipeWasFinishing() async throws {
        await model.appear()
        let original = model.camera.id
        #expect(model.canSwipeCamera)
        model.prepareFinder(for: CameraCatalog.camera(id: "disposable"))
        model.shutterDown()
        #expect(!model.canSwipeCamera)
        #expect(model.captureInProgress)
        model.step(1)
        #expect(model.camera.id == original)
        await model.shutterUp()
        #expect(await library.all().first?.cameraID == original)
        #expect(model.canSwipeCamera)
        model.step(1)
        #expect(model.camera.id == "disposable")
    }

    @Test func swipingAsSoonAsAShotIsSafeDismissesItsReview() async throws {
        let model = CameraModel(camera: camera, library: library, reviewDuration: .milliseconds(450),
                                recorder: recorder, defaults: UserDefaults(suiteName: "swipe-\(UUID())")!)
        await camera.set(captureDelay: .milliseconds(80))
        await model.appear()
        let shot = Task { await model.shutter() }
        for _ in 0..<100 where model.status == .ready { try await Task.sleep(for: .milliseconds(2)) }
        #expect(model.status == .saving)
        #expect(!model.canSwipeCamera)
        model.beganCameraSwipe()
        #expect(model.status == .saving)
        for _ in 0..<300 where model.status == .saving { try await Task.sleep(for: .milliseconds(5)) }
        #expect(model.status == .reviewing)
        #expect(model.canSwipeCamera)
        model.beganCameraSwipe()
        #expect(model.status == .ready)
        model.step(1)
        await shot.value
        #expect(model.camera.id == "disposable")
        #expect(model.status == .ready)
        #expect(await library.all().first?.cameraID == "pink-compact")
    }

    @Test func reviewLastShowsNewestThenReturns() async throws {
        await model.appear()
        await model.shutter()
        let recorder = StatusRecorder(model)
        await model.reviewLast()
        try await Task.sleep(for: .milliseconds(50))
        #expect(recorder.seen == [.ready, .reviewing, .ready])
        #expect(await library.all().count == 1)
    }

    @Test func reviewLastWithEmptyLibraryDoesNothing() async throws {
        await model.appear()
        await model.reviewLast()
        #expect(model.status == .ready)
    }

    @Test func switchingBodiesReleasesThePreviousZoom() async throws {
        await model.appear()
        model.zoom = 4
        model.select("disposable")
        #expect(model.camera.id == "disposable")
        #expect(model.zoom == 1)
        await model.shutter()
        let events = await camera.events
        let capture = try #require(events.firstIndex(of: "capture"))
        #expect(events[..<capture].last(where: { $0.hasPrefix("zoom ") }) == "zoom 1.0")
    }

    @Test(arguments: [CameraModel.ShutterSource.hardware, .touch])
    func overlappingControlsOnlyReleaseTheirOwnPress(first: CameraModel.ShutterSource) async throws {
        await model.appear()
        let other: CameraModel.ShutterSource = first == .hardware ? .touch : .hardware
        model.shutterDown(from: first)
        model.shutterDown(from: other)
        await model.shutterUp(from: other)
        await model.cancelPress(from: other)
        #expect(model.captureInProgress)
        #expect(await library.all().isEmpty)
        for _ in 0..<200 where model.status != .recording { try await Task.sleep(for: .milliseconds(5)) }
        try #require(model.status == .recording)
        await model.shutterUp(from: other)
        await model.cancelPress(from: other)
        #expect(model.status == .recording)
        try await sendRecordedFrame()
        await model.shutterUp(from: first)
        #expect(await library.all().map(\.isVideo) == [true])
    }

    @Test func cancelledHardwarePressDoesNotTakeAPicture() async throws {
        await model.appear()
        model.shutterDown(from: .hardware)
        await model.cancelPress(from: .hardware)
        await model.shutterUp(from: .hardware)
        #expect(await library.all().isEmpty)
        model.shutterDown()
        await model.shutterUp()
        #expect(await library.all().count == 1)
    }

    @Test(arguments: [false, true])
    func manualShotConsumesCountdown(hardware: Bool) async throws {
        await model.appear()
        let countdown = Task { await model.selfTimer(seconds: 40) }
        while model.timerRemaining == nil { await Task.yield() }
        if hardware {
            model.shutterDown()
            #expect(model.timerRemaining == nil)
            await model.selfTimer(seconds: 1)
            await model.shutterUp()
        } else {
            await model.shutter()
        }
        await countdown.value
        #expect(model.timerRemaining == nil)
        #expect(await library.all().count == 1)
    }

    @Test func selfTimerCountsDownThenShoots() async throws {
        await model.appear()
        let countdown = Task { await model.selfTimer(seconds: 3) }
        try await Task.sleep(for: .milliseconds(5))
        #expect(model.timerRemaining != nil)
        #expect(model.captureInProgress)
        await countdown.value
        #expect(!model.captureInProgress)
        #expect(model.timerRemaining == nil)
        #expect(await library.all().count == 1)
    }

    @Test func selfTimerPressedAgainCancels() async throws {
        await model.appear()
        let countdown = Task { await model.selfTimer(seconds: 50) }
        try await Task.sleep(for: .milliseconds(5))
        await model.selfTimer(seconds: 50)
        await countdown.value
        #expect(model.timerRemaining == nil)
        #expect(await library.all().isEmpty)
    }

    @Test func aCancelledCountdownCannotTakeOverItsReplacement() async throws {
        await model.appear()
        let old = Task { await model.selfTimer(seconds: 500) }
        while model.timerRemaining == nil { await Task.yield() }
        await model.selfTimer(seconds: 1)
        let replacement = Task { await model.selfTimer(seconds: 2) }
        await replacement.value
        #expect(await library.all().count == 1)
        #expect(model.timerRemaining == nil)
        await old.value
    }

    // MARK: Lifecycle (found in the final review)

    private func sendFrame() async throws {
        await camera.send(frame: try LookRenderer().develop(originalAt: fixture("scene.heic")))
        try await Task.sleep(for: .milliseconds(100))
    }

    @Test func liveViewSurvivesCloseAndReopen() async throws {
        await model.appear()
        try await sendFrame()
        await model.disappear()
        await model.appear()
        model.lcdSize = CGSize(width: 320, height: 240)
        try await sendFrame()
        #expect(model.status == .ready)
        #expect(model.lcdImage?.extent.width == 320)
    }

    @Test func repeatedAppearKeepsLiveViewAndStartsOnce() async throws {
        await model.appear()
        await model.appear()
        model.lcdSize = CGSize(width: 320, height: 240)
        try await sendFrame()
        #expect(model.lcdImage?.extent.width == 320)
        #expect(await camera.events.filter { $0 == "start" }.count == 1)
    }

    @Test func appearDuringSaveDoesNotReopenTheShutter() async throws {
        await model.appear()
        await camera.set(captureDelay: .milliseconds(100))
        let press = Task { await model.shutter() }
        for await _ in camera.captureStarted { break }
        await model.appear()
        #expect(model.status == .saving)
        await model.shutter()
        await press.value
        #expect(await library.all().count == 1)
    }

    @Test func reclosingDuringAShotLeavesTheCameraRunning() async throws {
        await model.appear()
        await camera.set(captureDelay: .milliseconds(150))
        let press = Task { await model.shutter() }
        for await _ in camera.captureStarted { break }
        let opened = Task { await model.disappear() }
        await Task.yield()
        await model.appear()
        await opened.value
        await press.value
        try await Task.sleep(for: .milliseconds(60))
        #expect(model.status == .ready)
        #expect(await camera.events.contains("stop") == false)
        #expect(await library.all().count == 1)
    }

    @Test func closingTheScreenCancelsTheSelfTimer() async throws {
        await model.appear()
        let countdown = Task { await model.selfTimer(seconds: 3) }
        try await Task.sleep(for: .milliseconds(5))
        await model.disappear()
        await model.appear()
        await countdown.value
        try await Task.sleep(for: .milliseconds(60))
        #expect(model.timerRemaining == nil)
        #expect(await library.all().isEmpty)
    }

    @Test func startFailureIsReportedAndTheShutterRetriesInsteadOfCapturing() async throws {
        await camera.set(startError: FakeCaptureError())
        await model.appear()
        #expect(model.status == .failed("Camera error"))
        #expect(model.status.showsCameraError)
        await model.shutter()
        #expect(await camera.events.contains("capture") == false)
        try await Task.sleep(for: .milliseconds(80))
        #expect(model.status == .failed("Camera error"), "a camera that never started does not pretend to be ready")

        await camera.set(startError: nil)
        model.shutterDown(from: .hardware)
        await model.shutterUp(from: .hardware)
        #expect(model.status == .ready)
        #expect(await library.all().isEmpty)
        await model.shutter()
        #expect(await library.all().count == 1)
    }

    @Test func startupRetryCannotTakeAShotIfTheCameraRecoversBeforeRelease() async throws {
        await camera.set(startError: FakeCaptureError())
        await model.appear()
        model.shutterDown()
        await camera.set(startError: nil)
        await model.appear()
        await model.shutterUp()
        #expect(model.status == .ready)
        #expect(await library.all().isEmpty)
        model.shutterDown()
        await model.shutterUp()
        #expect(await library.all().count == 1)
    }

    @Test func aFailedShotClearsItselfAndTheLiveViewReturns() async throws {
        await model.appear()
        await camera.set(captureError: FakeCaptureError())
        await model.shutter()
        #expect(model.status == .failed("Camera error"))
        try await Task.sleep(for: .milliseconds(100))
        #expect(model.status == .ready)
    }

    // MARK: Front camera and video

    @Test func theFlipButtonSwitchesToTheFrontCameraAndBack() async throws {
        await model.appear()
        await model.flipCamera()
        #expect(model.isFront)
        #expect(await camera.isFront)
        await model.flipCamera()
        #expect(!model.isFront)
        #expect(await camera.events.suffix(4) == ["front", "zoom 1.0", "back", "zoom 1.0"])
    }

    @Test func aQuickPressAndReleaseTakesAPhotoNotAVideo() async throws {
        await model.appear()
        model.shutterDown()
        try await Task.sleep(for: .milliseconds(15))
        await model.shutterUp()
        try await Task.sleep(for: .milliseconds(90))
        let all = await library.all()
        #expect(all.count == 1)
        #expect(all.first?.isVideo == false)
        #expect(await recorder.started == false)
    }

    @Test func aButtonPressWhileAMessageIsShowingStillTakesThePicture() async throws {
        await model.appear()
        await camera.set(captureError: FakeCaptureError())
        await model.shutter()
        #expect(model.status == .failed("Camera error"))
        await camera.set(captureError: nil)
        // The message is still up. The button on the side of the phone must not be ignored because of it.
        model.shutterDown()
        try await Task.sleep(for: .milliseconds(10))
        await model.shutterUp()
        #expect(await library.all().count == 1)
    }

    @Test func aVideoIsSteadiedWhileItRecords() async throws {
        await model.appear()
        model.shutterDown()
        try await Task.sleep(for: .milliseconds(120))
        #expect(await camera.events.contains("steady on"))
        await model.shutterUp()
        try await Task.sleep(for: .milliseconds(60))
        #expect(await camera.events.last { $0.hasPrefix("steady") } == "steady off")
    }

    @Test func aLatePortraitBufferAndLandscapeBufferGiveTheSameMovieSize() {
        let source = CIImage(color: CIColor(red: 0.2, green: 0.4, blue: 0.6))
        let portrait = source.cropped(to: CGRect(x: 0, y: 0, width: 1080, height: 1440))
        let landscape = source.cropped(to: CGRect(x: 0, y: 0, width: 1440, height: 1080))
        let upright = DeviceCamera.finderFrame(portrait)
        let sideways = DeviceCamera.finderFrame(landscape)
        #expect(upright.extent == CGRect(x: 0, y: 0, width: 1080, height: 810))
        #expect(sideways.extent == landscape.extent)
        for frame in [upright, sideways] {
            #expect(LookRenderer.resize(frame, longEdge: 960).extent.size == CGSize(width: 960, height: 720))
        }
    }

    @Test func holdingTheShutterRecordsAVideoUntilItIsReleased() async throws {
        await model.appear()
        let statuses = StatusRecorder(model)
        model.shutterDown()
        try await Task.sleep(for: .milliseconds(120))
        #expect(model.status == .recording)
        #expect(model.captureInProgress)
        for _ in 0..<6 { try await sendFrame() }
        await model.shutterUp()
        try await Task.sleep(for: .milliseconds(60))

        let all = await library.all()
        #expect(all.count == 1)
        let clip = try #require(all.first)
        #expect(clip.isVideo)
        #expect((clip.duration ?? 0) > 0.1)
        #expect(clip.originalFilename.hasSuffix(".mov"))
        #expect(FileManager.default.fileExists(atPath: await library.originalURL(for: clip).path))
        #expect(await recorder.frames >= 5)
        let events = await camera.events
        #expect(events.contains("audio on") && events.contains("audio off"))
        #expect(statuses.seen.contains(.recording))
        #expect(model.status == .ready)
    }

    private func pickUpHandmade() throws -> RecipeRevision {
        let revision = try RecipeRevision(Data(contentsOf: fixture("gumdrop.json")))
        let made = HandmadeCamera(id: revision.id, json: String(decoding: revision.data, as: UTF8.self), name: "Gumdrop", illustration: nil)
        model.installHandmade([try made.spec()], pickingUp: "workshop." + revision.id)
        try #require(model.camera.workshopRevision?.id == revision.id)
        return revision
    }

    @Test func holdingAHandmadeShutterRecordsAVideoThatKeepsItsCamera() async throws {
        let revision = try pickUpHandmade()
        await model.appear()
        model.shutterDown()
        for _ in 0..<200 where model.status != .recording { try await Task.sleep(for: .milliseconds(5)) }
        try #require(model.status == .recording)
        try await sendRecordedFrame()
        await model.shutterUp()
        let clip = try #require(await library.all().first)
        #expect(clip.isVideo)
        #expect(clip.handmade?.name == (try WorkshopRecipe(json: revision.data).name))
        let size = await recorder.size
        #expect(max(size.width, size.height) > 600)
        #expect(Int(size.width) % 2 == 0 && Int(size.height) % 2 == 0)
        // And it survives a relaunch, and goes into a backup like any other clip.
        #expect(await PhotoLibrary(directory: directory).all().first?.workshopData == revision.data)
    }

    @Test(arguments: [false, true])
    func recStartsAVideoAndEitherControlEndsIt(withShutter: Bool) async throws {
        _ = try pickUpHandmade()
        await model.appear()
        await model.toggleRecording()
        try #require(model.status == .recording)
        try await sendRecordedFrame()
        #expect(model.status == .recording)
        if withShutter {
            model.shutterDown()
            await model.shutterUp()
        } else { await model.toggleRecording() }
        for _ in 0..<200 where model.status != .ready { try await Task.sleep(for: .milliseconds(5)) }
        #expect(await recorder.finished)
        let all = await library.all()
        #expect(all.count == 1 && all.first?.isVideo == true)
        // The next press is an ordinary photo again.
        model.shutterDown()
        await model.shutterUp()
        #expect(await library.all().count == 2)
        #expect(await library.all().filter(\.isVideo).count == 1)
    }

    @Test func aDelayedFlipErrorCannotStrandAnOpenRecording() async throws {
        await model.appear()
        let gate = await camera.pauseFailingFlip()
        defer { gate.finish() }
        let flip = Task { await model.flipCamera() }
        for _ in 0..<200 {
            if await camera.flipping { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(await camera.flipping)
        model.shutterDown()
        for _ in 0..<200 where model.status != .recording { try await Task.sleep(for: .milliseconds(5)) }
        try #require(model.status == .recording)
        gate.finish()
        await flip.value
        try #require(model.status == .recording)
        try await sendRecordedFrame()
        await model.shutterUp()
        #expect(await recorder.finished)
        #expect(await library.all().first?.isVideo == true)
    }

    /// Wait for the first write instead of assuming a fixed render time on a cold camera.
    private func sendRecordedFrame() async throws {
        await camera.send(frame: try LookRenderer().develop(originalAt: fixture("scene.heic")))
        for _ in 0..<400 {
            if await recorder.frames > 0 { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(await recorder.frames > 0)
    }

    @Test func aDeniedMicrophoneStartsAVideoWithoutAnAudioInput() async throws {
        await camera.denyMicrophone()
        try await answerQuestions()
        model.shutterDown()
        for _ in 0..<200 where model.status != .recording { try await Task.sleep(for: .milliseconds(5)) }
        #expect(await recorder.silent)
        try await sendRecordedFrame()
        await model.shutterUp()
        #expect(model.status == .failed("No sound: mic is off"))
        #expect(await library.all().first?.isVideo == true)
    }

    enum RecordingStop: CaseIterable, Sendable { case release, close, closeDuringSave }

    @Test(arguments: RecordingStop.allCases)
    func releaseWaitsForTheLastFrameEvenWhenLeavingTheCamera(action: RecordingStop) async throws {
        await model.appear()
        let gate = await recorder.pauseFrame()
        defer { gate.finish() }
        model.shutterDown()
        for _ in 0..<200 where model.status != .recording { try await Task.sleep(for: .milliseconds(5)) }
        try #require(model.status == .recording)
        let started = try #require(model.recordingSince)
        let frame = try LookRenderer().develop(originalAt: fixture("scene.heic"))
        await camera.send(frame: frame)
        for _ in 0..<400 {
            if await recorder.writingFrame { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(await recorder.writingFrame)
        let stop = Task {
            if action == .close { await model.disappear() } else { await model.shutterUp() }
        }
        for _ in 0..<200 {
            if await camera.events.contains("steady off") { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(await camera.events.contains("steady off"))
        #expect(model.status == .saving)
        #expect(await recorder.finished == false)
        if action == .closeDuringSave {
            // Enter disappear() on the main actor before permitting the write to finish.
            let unblock = Task { @MainActor in gate.finish() }
            await model.disappear()
            await unblock.value
        } else {
            gate.finish()
        }
        await stop.value
        let records = await library.all()
        #expect(records.count == 1 && records.first?.isVideo == true)
        #expect(records.first?.capturedAt == started)
        #expect(await recorder.frames == 1)
        #expect(await camera.events.contains("capture") == false)
        let expected: CameraModel.Status = action == .release ? .ready : .starting
        #expect(model.status == expected)
    }

    @Test func missingAudioAfterSuccessfulMicSetupIsReportedOnce() async throws {
        await model.appear()
        await recorder.simulateDuration(12)
        for index in 0..<2 {
            model.shutterDown()
            for _ in 0..<200 where model.status != .recording { try await Task.sleep(for: .milliseconds(5)) }
            try #require(model.status == .recording)
            #expect(await recorder.silent == false)
            try await sendRecordedFrame()
            await model.shutterUp()
            let expected: CameraModel.Status = index == 0 ? .failed("Video saved without sound") : .ready
            #expect(model.status == expected)
        }
        let clips = await library.all()
        #expect(clips.count == 2 && clips.allSatisfy { $0.isVideo && $0.duration == 12 })
    }

    @Test func aRecordingThatCannotStartIsReportedAndNothingIsSaved() async throws {
        await model.appear()
        await recorder.set(failOnStart: true)
        model.shutterDown()
        try await Task.sleep(for: .milliseconds(120))
        await model.shutterUp()
        #expect(model.status == .failed("Recording error"))
        #expect(await library.all().isEmpty)
    }

    @Test func aShortRecordingThatFailsToEncodeNeverFiresTheShutter() async throws {
        await model.appear()
        await recorder.set(failOnFinish: true)
        model.shutterDown()
        for _ in 0..<100 where model.status != .recording { try await Task.sleep(for: .milliseconds(5)) }
        try #require(model.status == .recording)
        try await sendFrame()
        await model.shutterUp()
        #expect(model.status == .failed("Video lost"))
        let events = await camera.events
        #expect(!events.contains("capture"))
        #expect(events.contains("audio off") && events.contains("steady off"))
        #expect(await library.all().isEmpty)

        model.shutterDown()
        await model.shutterUp()
        let next = await library.all()
        #expect(next.count == 1 && next.first?.isVideo == false)
    }

    @Test func openingThePhoneWhileRecordingStillSavesTheClip() async throws {
        await model.appear()
        model.shutterDown()
        try await Task.sleep(for: .milliseconds(120))
        for _ in 0..<4 { try await sendFrame() }
        await model.disappear()
        #expect(await library.all().first?.isVideo == true)
    }

    private func holdUntilAudioSetup() async throws {
        model.shutterDown()
        for _ in 0..<200 {
            if await camera.settingUpAudio { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(await camera.settingUpAudio)
    }

    @Test func lettingGoWhileAVideoIsStillStartingStopsItAndTakesAPictureInstead() async throws {
        await model.appear()
        let gate = await camera.pauseAudioStart()
        defer { gate.finish() }
        try await holdUntilAudioSetup()
        await model.shutterUp()
        gate.finish()
        for _ in 0..<200 where model.frameCount == 0 { try await Task.sleep(for: .milliseconds(5)) }
        // A slow, careful press is someone wanting a picture: no video is kept, and they get the picture.
        let kept = await library.all()
        #expect(kept.count == 1)
        #expect(kept.first?.isVideo == false)
        let events = await camera.events
        #expect(events.contains("capture"))
        #expect(events.contains("audio off"))
    }

    @Test func leavingDuringMicrophoneSetupCleansUpBeforeStoppingTheCamera() async throws {
        await model.appear()
        let gate = await camera.pauseAudioStart()
        defer { gate.finish() }
        try await holdUntilAudioSetup()
        await model.disappear()
        let events = await camera.events
        #expect(Array(events.suffix(4)) == ["audio on", "audio off", "steady off", "stop"])
        #expect(await recorder.finished)
        #expect(await library.all().isEmpty)
        #expect(model.status == .starting)
        await model.appear()
        model.shutterDown()
        await model.shutterUp()
        #expect(await library.all().count == 1)
        #expect(model.status == .ready)
    }

    @Test func leavingBeforeTheFirstVideoFrameDoesNotTakeAnUnrequestedPicture() async throws {
        await model.appear()
        model.shutterDown()
        for _ in 0..<100 where model.status != .recording { try await Task.sleep(for: .milliseconds(5)) }
        try #require(model.status == .recording)
        await model.disappear()
        #expect(await recorder.finished)
        #expect(await camera.events.contains("capture") == false)
        #expect(await library.all().isEmpty)
    }

    /// Somebody framing their first picture touches nothing, which used to be taken for a quiet moment.
    @Test func nothingIsAskedBeforeTheFirstPictureAndOneThingAfterEach() async throws {
        await model.appear()
        try await Task.sleep(for: .milliseconds(300))
        #expect(await camera.asked.isEmpty)
        await model.shutter()
        try await waitUntilAsked(1)
        try await Task.sleep(for: .milliseconds(300))
        #expect(await camera.asked == [.microphone])
        await model.shutter()
        try await waitUntilAsked(2)
        #expect(await camera.asked == [.microphone, .location])
        let before = try #require(await camera.eventsWhenAsked.first)
        #expect(before.contains("start") && before.contains("capture"))
        await model.disappear()
    }

    private func patientModel() -> CameraModel {
        CameraModel(camera: camera, library: library, reviewDuration: .milliseconds(10), holdDelay: .milliseconds(10),
                    questionPause: .milliseconds(300), recorder: recorder,
                    defaults: UserDefaults(suiteName: "reopened-questions-\(UUID())")!)
    }

    /// The camera is open again and nothing has been taken since: no question comes until something is.
    private func expectAQuestionOnlyAfterAnotherPicture(_ fresh: CameraModel) async throws {
        try await Task.sleep(for: .milliseconds(1200))
        #expect(await camera.asked.isEmpty)
        await fresh.shutter()
        try await waitUntilAsked(1)
        #expect(await camera.asked == [.microphone])
        await fresh.disappear()
    }

    @Test func aPictureFromBeforeTheCameraWasPutAwayBringsNoQuestion() async throws {
        let fresh = patientModel()
        await fresh.appear()
        await fresh.shutter()
        #expect(fresh.frameCount == 1)
        await fresh.disappear()
        await fresh.appear()
        try await expectAQuestionOnlyAfterAnotherPicture(fresh)
    }

    /// Folded and unfolded so fast that the camera never stopped, with the picture stored only afterwards.
    @Test func aPictureStoredAfterAQuickFoldBringsNoQuestion() async throws {
        await camera.set(captureDelay: .milliseconds(400))
        let fresh = patientModel()
        await fresh.appear()
        let shot = Task { await fresh.shutter() }
        for _ in 0..<200 where fresh.status != .saving { try await Task.sleep(for: .milliseconds(5)) }
        try #require(fresh.status == .saving)
        let closing = Task { await fresh.disappear() }
        try await Task.sleep(for: .milliseconds(20))
        await fresh.appear()
        await closing.value
        await shot.value
        await camera.set(captureDelay: .zero)
        #expect(fresh.frameCount == 1)
        try await expectAQuestionOnlyAfterAnotherPicture(fresh)
    }

    @Test func aVideoEndedByPuttingTheCameraAwayBringsNoQuestion() async throws {
        let fresh = patientModel()
        await fresh.appear()
        fresh.shutterDown()
        for _ in 0..<200 where fresh.status != .recording { try await Task.sleep(for: .milliseconds(5)) }
        try #require(fresh.status == .recording)
        try await sendRecordedFrame()
        await fresh.disappear()
        #expect(fresh.clipsSaved == 1)
        await fresh.appear()
        try await expectAQuestionOnlyAfterAnotherPicture(fresh)
    }

    private func waitUntilAsked(_ count: Int) async throws {
        for _ in 0..<800 {
            if await camera.asked.count >= count { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(await camera.asked.count >= count)
    }

    @Test func noQuestionLandsOnAShotOrAFilm() async throws {
        let fresh = CameraModel(camera: camera, library: library, holdDelay: .milliseconds(10), questionPause: .milliseconds(150),
                                recorder: recorder, defaults: UserDefaults(suiteName: "questions-\(UUID())")!)
        await fresh.appear()
        fresh.shutterDown()
        for _ in 0..<200 where fresh.status != .recording { try await Task.sleep(for: .milliseconds(5)) }
        try #require(fresh.status == .recording)
        try await Task.sleep(for: .milliseconds(400))
        #expect(await camera.asked.isEmpty)
        try await sendRecordedFrame()
        await fresh.shutterUp()
        try await waitUntilAsked(1)
        #expect(await camera.asked == [.microphone])
        await fresh.disappear()
    }

    @Test func theLockScreenCameraAsksNothing() async throws {
        let locked = CameraModel(camera: camera, library: library, questionPause: .zero,
                                 defaults: UserDefaults(suiteName: "locked-questions-\(UUID())")!, lockedCapture: true)
        await locked.appear()
        try await Task.sleep(for: .milliseconds(60))
        #expect(await camera.asked.isEmpty)
        await locked.disappear()
    }

    @Test func theFinderIsLiveWhileAQuestionIsStillOpen() async throws {
        let gate = await camera.pauseQuestions()
        defer { gate.finish() }
        await model.appear()
        await model.shutter()
        try await waitUntilAsked(1)
        #expect(model.status == .ready)
        await model.shutter()
        #expect(await library.all().count == 2)
    }
}

extension CameraModelTests {
    private func startClip(from source: CameraModel.ShutterSource = .touch) async throws {
        await model.appear()
        model.shutterDown(from: source)
        for _ in 0..<200 where model.status != .recording { try await Task.sleep(for: .milliseconds(5)) }
        try #require(model.status == .recording)
    }

    /// Opens the camera on a phone where every question was answered long ago, and waits until it knows that.
    private func answerQuestions() async throws {
        await camera.answerEverything()
        await model.appear()
        for _ in 0..<600 {
            // The microphone's answer has been taken in by the time the next one is looked up.
            if await camera.checked.contains(.location) { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(await camera.checked.contains(.location))
    }

    /// The phone fills up part way through a video. Filming stops by itself and what was written is kept.
    @Test func aVideoTheWriterGivesUpOnKeepsItsFirstPart() async throws {
        let written = tempDirectory().appending(path: "written.mov")
        let writer = MovieWriter()
        try await writer.start(url: written)
        let context = try #require(CGContext(data: nil, width: 320, height: 240, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let picture = try #require(context.makeImage())
        for index in 0..<30 {
            await writer.append(picture, at: CMTime(value: CMTimeValue(index), timescale: 30), to: written)
        }
        _ = try await writer.finish()

        await model.appear()
        model.shutterDown()
        for _ in 0..<200 where model.status != .recording { try await Task.sleep(for: .milliseconds(5)) }
        try #require(model.status == .recording)
        await recorder.fillUp(leaving: written)
        await camera.send(frame: try LookRenderer().develop(originalAt: fixture("scene.heic")))
        // Nobody lets go of the shutter.
        for _ in 0..<800 where model.status != .failed("Shorter clip saved") { try await Task.sleep(for: .milliseconds(5)) }
        let kept = await library.all()
        #expect(kept.count == 1 && kept.first?.isVideo == true)
        #expect((kept.first?.duration ?? 0) > 0.5)
        #expect(model.clipsSaved == 1)
        // The finger comes up at last, and no picture is taken.
        await model.shutterUp()
        #expect(await !camera.events.contains("capture"))
        await model.disappear()
    }

    @Test func onlyAStoredVideoSaysAVideoIsSafe() async throws {
        await model.appear()
        await model.shutter()
        #expect(model.frameCount == 1 && model.clipsSaved == 0)
        try await startClip()
        try await sendRecordedFrame()
        await model.shutterUp()
        #expect(model.frameCount == 2 && model.clipsSaved == 1)
        await model.disappear()
    }

    @Test func aVideoFilmedBeforeTheMicrophoneQuestionDoesNotSayTheMicIsOff() async throws {
        await camera.denyMicrophone()
        let fresh = CameraModel(camera: camera, library: library, failureDuration: .milliseconds(300), holdDelay: .milliseconds(10),
                                questionPause: .milliseconds(500), recorder: recorder,
                                defaults: UserDefaults(suiteName: "first-video-\(UUID())")!)
        await fresh.appear()
        for words in ["Saved without sound this time", "No sound: mic is off"] {
            fresh.shutterDown()
            for _ in 0..<200 where fresh.status != .recording { try await Task.sleep(for: .milliseconds(5)) }
            try #require(fresh.status == .recording)
            try await sendRecordedFrame()
            await fresh.shutterUp()
            #expect(fresh.status == .failed(words))
            // Then the question is put, and refused.
            try await waitUntilAsked(1)
        }
        await fresh.disappear()
    }

    @Test func noQuestionLandsOnACameraSwipe() async throws {
        let fresh = CameraModel(camera: camera, library: library, reviewDuration: .milliseconds(10), questionPause: .milliseconds(150),
                                recorder: recorder, defaults: UserDefaults(suiteName: "swipe-questions-\(UUID())")!)
        await fresh.appear()
        await fresh.shutter()
        fresh.beganCameraSwipe()
        // However slowly the finger moves.
        try await Task.sleep(for: .milliseconds(500))
        #expect(await camera.asked.isEmpty)
        fresh.cancelFinderPreparation()
        try await waitUntilAsked(1)
        #expect(await camera.asked == [.microphone])
        await fresh.disappear()
    }

    @Test func leavingDuringFailedRecordingPreservesNoticeUntilAcknowledged() async throws {
        await recorder.set(failOnFinish: true)
        try await startClip()
        try await sendRecordedFrame()
        await model.disappear()
        #expect(await library.all().isEmpty)
        #expect(model.status == .starting)
        await model.appear()
        #expect(model.status == .ready)
        #expect(model.captureNotice == "Video lost")
        model.acknowledgeCaptureNotice()
        await model.disappear()
        #expect(model.captureNotice == nil)
    }

    @Test func firstSilentMovieWarnsAcrossFoldExactlyOnce() async throws {
        await camera.denyMicrophone()
        try await answerQuestions()
        try await startClip()
        try await sendRecordedFrame()
        await model.disappear()
        #expect(model.captureNotice == "No sound: mic is off")
        model.acknowledgeCaptureNotice()
        try await startClip()
        try await sendRecordedFrame()
        await model.shutterUp()
        #expect(model.status == .ready)
        #expect(model.captureNotice == nil)
        #expect(await library.all().count == 2)
    }

    @Test func leavingDuringUncommittedRecordingReportsPendingInsteadOfLost() async throws {
        // Simulate a clip whose bytes are on disk but whose duration cannot be indexed yet.
        await recorder.simulateDuration(0)
        try await startClip()
        try await sendRecordedFrame()
        await model.disappear()
        #expect(await library.all().isEmpty)
        #expect(model.captureNotice?.contains("safe") == true)
    }

    @Test func interruptedMovieEndsWithoutTakingAStillOnRelease() async throws {
        try await startClip()
        try await sendRecordedFrame()
        await model.recordingInterrupted()
        #expect(model.status == .failed("Interrupted. Shorter clip saved."))
        #expect(model.recordingSince == nil)
        #expect(model.shutterPressIsBeingHandled)
        await model.shutterUp()
        #expect(model.shutterPressIsBeingHandled)
        #expect(!model.captureInProgress)
        #expect(await library.all().count == 1)
        #expect(await library.all().first?.isVideo == true)
        #expect(await camera.events.contains("audio off"))
        #expect(await !camera.events.contains("capture"))
        try await startClip()
        try await sendRecordedFrame()
        await model.shutterUp()
        #expect(await library.all().count == 2)
    }

    @Test func interruptedEmptyRecordingCannotFallBackToAPhoto() async throws {
        try await startClip(from: .hardware)
        await model.recordingInterrupted()
        #expect(!model.captureInProgress)
        await model.shutterUp(from: .hardware)
        #expect(model.status == .failed("Video lost"))
        #expect(await library.all().isEmpty)
    }

    @Test func startErrorSurvivesTheFinderMessageTimeoutAndFold() async throws {
        await model.appear()
        await recorder.set(failOnStart: true)
        model.shutterDown()
        for _ in 0..<200 where model.status != .failed("Recording error") { try await Task.sleep(for: .milliseconds(5)) }
        try #require(model.status == .failed("Recording error"))
        await model.shutterUp()
        for _ in 0..<200 where model.status != .ready { try await Task.sleep(for: .milliseconds(5)) }
        try #require(model.status == .ready)
        await model.disappear()
        #expect(model.captureNotice == "Recording error")
        #expect(await library.all().isEmpty)
    }

    /// VoiceOver's double tap and hold puts a real finger on the shutter. Its lift used to take a picture.
    @Test func aHeldVideoCutShortTakesNoPictureWhenTheFingerLifts() async throws {
        let shutter = Control.shutter(part: "shutter", at: .zero, radius: 10, model: model)
        await model.appear()
        shutter.held?(true)
        for _ in 0..<200 where model.status != .recording { try await Task.sleep(for: .milliseconds(5)) }
        try #require(model.status == .recording)
        try await sendRecordedFrame()
        await model.recordingInterrupted()
        for _ in 0..<200 where model.status != .ready { try await Task.sleep(for: .milliseconds(5)) }
        shutter.held?(false)
        shutter.action()
        try await Task.sleep(for: .milliseconds(100))
        #expect(await !camera.events.contains("capture"))
        // Even if the lift had never come, the next tap is a picture.
        shutter.action()
        for _ in 0..<400 {
            if await library.all().count == 2 { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(await library.all().filter { !$0.isVideo }.count == 1)
    }

    /// VoiceOver starts a video by name, so no lift follows, and its double-tap goes through the body's own shutter.
    @Test func voiceOverCanTakeAPhotoAfterItsVideoIsInterrupted() async throws {
        let shutter = Control.shutter(part: "shutter", at: .zero, radius: 10, model: model)
        await model.appear()
        await model.toggleRecording()
        try #require(model.status == .recording)
        try await sendRecordedFrame()
        await model.recordingInterrupted()
        #expect(!model.shutterPressIsBeingHandled)
        for _ in 0..<200 where model.status != .ready { try await Task.sleep(for: .milliseconds(5)) }
        shutter.action()
        for _ in 0..<400 {
            if await library.all().count == 2 { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(await library.all().filter { !$0.isVideo }.count == 1)
    }

    @Test func anInterruptedVideoFreesTheShutterEvenIfTheLiftNeverComes() async throws {
        try await startClip()
        try await sendRecordedFrame()
        await model.recordingInterrupted()
        #expect(!model.captureInProgress)
        for _ in 0..<200 where model.status != .ready { try await Task.sleep(for: .milliseconds(5)) }
        #expect(model.canSwipeCamera)
        await model.shutter()
        let all = await library.all()
        #expect(all.count == 2 && all.filter(\.isVideo).count == 1)
    }

    /// A VoiceOver double-tap arrives as a plain shutter, with no press before it.
    @Test func aPlainShutterEndsAVideoStartedWithATap() async throws {
        await model.appear()
        await model.toggleRecording()
        try #require(model.status == .recording)
        try await sendRecordedFrame()
        await model.shutter()
        #expect(model.status == .ready)
        #expect(await library.all().map(\.isVideo) == [true])
        await model.disappear()
    }

    @Test func theNoticeAboutAWaitingPhotoGoesOnceItIsSaved() async throws {
        await model.appear()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: directory.path)
        await model.shutter()
        for _ in 0..<200 where model.captureNotice == nil { try await Task.sleep(for: .milliseconds(5)) }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path)
        try #require(model.captureNotice != nil)
        await model.shutter()
        for _ in 0..<400 where model.captureNotice != nil { try await Task.sleep(for: .milliseconds(5)) }
        #expect(await library.all().count == 2)
        #expect(model.captureNotice == nil)
    }

    /// Films a clip that cannot be filed until the returned file is taken away, then leaves the camera.
    private func filmWithoutRoom() async throws -> (model: CameraModel, blockage: URL) {
        let filming = CameraModel(camera: camera, library: library, failureDuration: .milliseconds(20), holdDelay: .milliseconds(10),
                                  defaults: UserDefaults(suiteName: "waiting-\(UUID())")!)
        await filming.appear()
        // A plain file where the Pending folder belongs stops the finished clip from being filed.
        let pending = directory.appending(path: "Pending")
        try Data([0]).write(to: pending)
        try await filmClip(with: filming)
        #expect(filming.captureNotice?.contains("safe") == true)
        #expect(await library.all().isEmpty)
        return (filming, pending)
    }

    /// Films with a camera already up, then leaves it.
    private func filmClip(with filming: CameraModel) async throws {
        filming.shutterDown()
        for _ in 0..<200 where filming.status != .recording { try await Task.sleep(for: .milliseconds(5)) }
        try #require(filming.status == .recording)
        let frame = try LookRenderer().develop(originalAt: fixture("scene.heic"))
        let before = filming.lcdImage
        await camera.send(frame: frame)
        for _ in 0..<400 where filming.lcdImage === before { try await Task.sleep(for: .milliseconds(5)) }
        for _ in 0..<3 {
            await camera.send(frame: frame)
            try await Task.sleep(for: .milliseconds(60))
        }
        await filming.shutterUp()
        await filming.disappear()
    }

    /// Only the newer clip was watched, so once it was filed the older one was forgotten.
    @Test func everyWaitingVideoIsFiledBeforeTheNoticeGoes() async throws {
        let (filming, blockage) = try await filmWithoutRoom()
        let staged = try FileManager.default.contentsOfDirectory(at: directory.appending(path: "Recordings"), includingPropertiesForKeys: nil)
        let older = try #require(staged.first { $0.pathExtension == "mov" })
        await filming.appear()
        try await filmClip(with: filming)
        #expect(await library.all().isEmpty)
        try FileManager.default.removeItem(at: blockage)
        // A folder where the older clip's own note belongs holds up that clip alone, for one more try.
        let marker = blockage.appending(path: older.deletingPathExtension().lastPathComponent + ".json")
        try FileManager.default.createDirectory(at: marker, withIntermediateDirectories: true)
        for _ in 0..<1200 {
            if await library.all().count == 2, filming.captureNotice == nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(await library.all().map(\.isVideo) == [true, true])
        #expect(filming.captureNotice == nil)
    }

    @Test func aWaitingVideoIsFiledWithoutGoingBackToTheCamera() async throws {
        let (filming, blockage) = try await filmWithoutRoom()
        try FileManager.default.removeItem(at: blockage)
        for _ in 0..<1500 where filming.captureNotice != nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(filming.captureNotice == nil)
        #expect(await library.all().map(\.isVideo) == [true])
    }

    @Test func theNoticeAboutAWaitingVideoGoesOnceItIsFiled() async throws {
        let (filming, blockage) = try await filmWithoutRoom()
        try FileManager.default.removeItem(at: blockage)
        await filming.appear()
        for _ in 0..<400 where filming.captureNotice != nil { try await Task.sleep(for: .milliseconds(5)) }
        #expect(filming.captureNotice == nil)
        #expect(await library.all().map(\.isVideo) == [true])
        await filming.disappear()
    }

    @Test func theDateStampStaysOffAfterARelaunch() throws {
        let store = try #require(UserDefaults(suiteName: "date-stamp-\(UUID())"))
        func launch() -> CameraModel { CameraModel(camera: camera, library: library, recorder: recorder, defaults: store) }
        let first = launch()
        #expect(first.dateStampOn)
        first.dateStampOn = false
        #expect(!launch().dateStampOn)
        first.dateStampOn = true
        #expect(launch().dateStampOn)
    }

    @Test func aLateHandoffIsTakenWithTheDateStampOffButNotOnceItHasBeenMoved() throws {
        let store = try #require(UserDefaults(suiteName: "date-handoff-\(UUID())"))
        store.set(false, forKey: UserDefaults.dateStampKey)
        var reply = CaptureContext()
        reply.camera = "instant"
        let moved = CameraModel(camera: camera, library: library, recorder: recorder, defaults: store)
        moved.dateStampOn = true
        #expect(!moved.acceptLateHandoff(reply))
        store.set(false, forKey: UserDefaults.dateStampKey)
        let idle = CameraModel(camera: camera, library: library, recorder: recorder, defaults: store)
        #expect(!idle.dateStampOn)
        #expect(idle.acceptLateHandoff(reply))
        #expect(idle.camera.id == "instant" && !idle.dateStampOn)
    }

    @Test func theRowCanBeBrowsedWithCameraAccessOff() async throws {
        #expect(!model.canBrowse)
        await camera.set(access: .denied)
        await model.appear()
        #expect(!model.canSwipeCamera && model.canBrowse)
        model.step(1)
        #expect(model.camera.id == "disposable" && model.status == .permissionNeeded)
        await model.disappear()
        #expect(!model.canBrowse)
    }

    @Test func theRowHoldsStillWhileShootingOrFilming() async throws {
        await model.appear()
        #expect(model.canBrowse)
        model.shutterDown()
        #expect(!model.canBrowse)
        for _ in 0..<200 where model.status != .recording { try await Task.sleep(for: .milliseconds(5)) }
        try #require(model.status == .recording)
        #expect(!model.canBrowse)
        try await sendRecordedFrame()
        await model.shutterUp()
        #expect(model.canBrowse)
        await camera.set(captureDelay: .milliseconds(80))
        let press = Task { await model.shutter() }
        for await _ in camera.captureStarted { break }
        #expect(model.status == .saving && !model.canBrowse)
        await press.value
    }

    @Test func besideAnotherAppTheFinderSaysWhatToDoAndComesBackByItself() async throws {
        await model.appear()
        await model.cameraInterrupted()
        #expect(model.status == .ready)
        await camera.set(crowded: true)
        await model.cameraInterrupted()
        #expect(model.status == .failed("Make HandMeDown full screen"))
        #expect(model.canBrowse)
        // The message stays, and a press tries again without taking a picture.
        try await Task.sleep(for: .milliseconds(80))
        model.shutterDown()
        await model.shutterUp()
        #expect(model.status == .failed("Make HandMeDown full screen"))
        await camera.set(crowded: false)
        await model.cameraCameBack()
        #expect(model.status == .ready)
        #expect(await library.all().isEmpty)
    }

    @Test func leavingAStrandedCameraStillLetsGoOfIt() async throws {
        await camera.set(crowded: true)
        await model.appear()
        #expect(model.status == .failed("Make HandMeDown full screen"))
        await model.disappear()
        #expect(model.status == .starting)
        #expect(await camera.events.last == "stop")
    }

    /// Films a frame that is white on its left half and black on its right, and returns the first picture of the clip.
    /// PLAY on the camera must know how far the clip was turned, to show it as the finder did.
    private func filmHalves(held finder: FinderPose, turns: Int) async throws -> CGImage {
        await camera.set(finder: finder)
        let filming = CameraModel(camera: camera, library: library, holdDelay: .milliseconds(10),
                                  defaults: UserDefaults(suiteName: "upright-\(UUID())")!)
        let frame = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 720, height: 1080))
            .composited(over: CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 1440, height: 1080)))
        await filming.appear()
        filming.shutterDown()
        for _ in 0..<200 where filming.status != .recording { try await Task.sleep(for: .milliseconds(5)) }
        try #require(filming.status == .recording)
        await camera.send(frame: frame)
        for _ in 0..<400 where filming.lcdImage == nil { try await Task.sleep(for: .milliseconds(5)) }
        for _ in 0..<3 {
            await camera.send(frame: frame)
            try await Task.sleep(for: .milliseconds(60))
        }
        await filming.shutterUp()
        await filming.reviewLast()
        #expect(filming.movieReview?.turns == turns)
        await filming.disappear()
        let clip = try #require(await library.all().first)
        try #require(clip.isVideo)
        let url = await library.originalURL(for: clip)
        return try #require(await Thumbnailer().render(record: clip, originalAt: url, longEdge: 240))
    }

    @Test func aLandscapeVideoIsNotTurned() async throws {
        let picture = try await filmHalves(held: FinderPose(), turns: 0)
        #expect(picture.width > picture.height)
        let pixels = Pixels(picture)
        let left = pixels.brightness(aroundX: picture.width / 4, y: picture.height / 2)
        let right = pixels.brightness(aroundX: picture.width * 3 / 4, y: picture.height / 2)
        #expect(left > right + 50)
    }

    @Test func turningThePhoneMidwayDoesNotTurnTheClip() async throws {
        await camera.set(finder: FinderPose(clockwiseTurns: 1))
        try await startClip()
        await camera.set(finder: FinderPose())
        try await sendRecordedFrame()
        await model.shutterUp()
        #expect(await recorder.turns == 1)
        try await startClip()
        try await sendRecordedFrame()
        await model.shutterUp()
        #expect(await recorder.turns == 0)
    }

    @Test func aHandmadeCameraFilmedUprightIsTurnedToo() async throws {
        _ = try pickUpHandmade()
        await camera.set(finder: FinderPose(clockwiseTurns: 1, mirrored: true))
        try await startClip()
        try await sendRecordedFrame()
        await model.shutterUp()
        #expect(await recorder.turns == -1)
        let size = await recorder.size
        #expect(size.width >= size.height)
    }

    /// The finder is a mirror when the camera faces you, so the same quarter turn goes the other way.
    @Test(arguments: [false, true])
    func aVideoFilmedUprightPlaysUpright(front: Bool) async throws {
        let picture = try await filmHalves(held: FinderPose(clockwiseTurns: 1, mirrored: front), turns: front ? 3 : 1)
        #expect(picture.height > picture.width)
        let pixels = Pixels(picture)
        let top = pixels.brightness(aroundX: picture.width / 2, y: picture.height / 4)
        let bottom = pixels.brightness(aroundX: picture.width / 2, y: picture.height * 3 / 4)
        #expect(front ? bottom > top + 50 : top > bottom + 50)
    }
}
