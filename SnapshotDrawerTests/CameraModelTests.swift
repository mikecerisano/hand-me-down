import Foundation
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
                            failureDuration: .milliseconds(40), holdDelay: .milliseconds(60), recorder: recorder,
                            // Its own settings, so a camera chosen in another test or in the app cannot leak in.
                            defaults: UserDefaults(suiteName: "camera-model-tests-\(UUID().uuidString)")!)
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
        #expect(model.status == .failed("Card error"))
        #expect(await library.all().isEmpty)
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

    @Test func selfTimerCountsDownThenShoots() async throws {
        await model.appear()
        let countdown = Task { await model.selfTimer(seconds: 3) }
        try await Task.sleep(for: .milliseconds(5))
        #expect(model.timerRemaining != nil)
        await countdown.value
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
        await model.shutter()
        #expect(model.status == .ready)
        await model.shutter()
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

    @Test func holdingTheShutterRecordsAVideoUntilItIsReleased() async throws {
        await model.appear()
        let statuses = StatusRecorder(model)
        model.shutterDown()
        try await Task.sleep(for: .milliseconds(120))
        #expect(model.status == .recording)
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

    @Test func everyOtherPermissionIsAskedForBeforeTheCameraStarts() async throws {
        await model.appear()
        let events = await camera.events
        let asked = try #require(events.firstIndex(of: "ask the rest"))
        let started = try #require(events.firstIndex(of: "start"))
        #expect(asked < started)
    }
}
