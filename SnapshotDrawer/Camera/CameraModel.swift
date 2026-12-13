import CoreImage
import CoreMedia
import Foundation
import Observation
import os

/// Renders the live picture off the main thread, once per frame, so every screen that shows it only has to draw a finished image.
private actor LiveRenderer {
    struct Job: Sendable {
        let look: any Look
        let size: CGSize
        let request: RenderRequest
        /// The camera's own light settings, laid on the frame before its look, as they will be on the picture.
        var light: Edits? = nil
        /// A render can outlive the recording it was requested for.
        var recording: URL?
    }

    private let renderer = LookRenderer()

    func render(_ frame: CameraFrame, _ job: Job) -> CGImage? {
        let picture = renderer.preview(frame: LookRenderer.apply(job.light, to: frame.image), look: job.look, lcdSize: job.size, request: job.request)
        return LookRenderer.context.createCGImage(picture, from: picture.extent.integral)
    }
}

/// One shooting session with the camera closed: live view, controls, and taking pictures and video.
@MainActor @Observable final class CameraModel {
    enum Status: Equatable {
        case starting, ready, saving, reviewing, recording, permissionNeeded, failed(String)

        var showsCameraError: Bool {
            switch self {
            case .permissionNeeded, .failed: true
            default: false
            }
        }
    }

    private static let cameraKey = "camera"
    private let finds: Finds
    /// How each camera has been set up: what its live view and new pictures start from.
    private let settings: CameraDefaults
    /// The size video is recorded at (4:3; a square look records the centre square of it).
    private static let videoSize = CGSize(width: 960, height: 720)

    /// The camera currently in hand.
    private(set) var camera: CameraSpec
    private(set) var status: Status = .starting
    /// What the camera's screen shows: the live view or the shot under review, wearing the look.
    private(set) var lcdImage: CIImage?
    /// True while a picture is being gathered in low light and the camera must not be moved.
    private(set) var holdStill = false
    /// True while the screen is lit white as a flash for a picture of whoever is holding the phone.
    private(set) var screenFlash = false
    /// How long the screen is lit before the picture, for the camera to set itself by the new light.
    var screenFlashLead: Duration = .milliseconds(350)
    /// Counts pictures put on the screen, so one being shown knows when a newer one has taken its place.
    private var reviews = 0
    /// Shots taken this session.
    private(set) var frameCount = 0
    private var exposures: [String: Int] = [:]
    func exposures(on cameraID: String) -> Int { exposures[cameraID, default: 0] }
    private(set) var supportsRAW = false
    /// Whether the camera facing the person holding the phone is in use.
    private(set) var isFront = false
    /// Seconds left on the self-timer, or nil when it is not running.
    private(set) var timerRemaining: Int?
    private var timerGeneration = 0
    /// When the current recording began, for the on-screen counter.
    private(set) var recordingSince: Date?
    /// Nil when ready. After an exposure the wheel can advance one frame by hand.
    private var woundFraction: Double?
    var needsWinding: Bool { woundFraction != nil }
    /// Total frames advanced by the shutter so the body can animate just the remaining travel.
    private(set) var automaticWinding = 0.0

    @discardableResult func wind(by amount: Double) -> Bool {
        guard let woundFraction, amount != 0 else { return false }
        let next = woundFraction + abs(amount)
        self.woundFraction = next >= 1 ? nil : next
        return true
    }
    var flashOn = false {
        didSet { if flashOn != oldValue { chargeFlash() } }
    }
    /// True while an old camera's flash is still charging. The lamp shows its progress.
    private(set) var flashIsCharging = false
    var dateStampOn = true
    /// Framing lines over the screen, as a compact's menu offers.
    var showsGrid = false
    /// The battery, counter and other readouts over the screen. The middle button clears them away.
    var showsReadouts = true

    /// Everything back as the camera was when picked up.
    func resetSettings() async {
        zoom = 1
        flashOn = false
        showsGrid = false
        showsReadouts = true
        if isFront { await flipCamera() }
    }
    var zoom: CGFloat = 1 {
        didSet {
            let clamped = min(4, max(1, zoom))
            if clamped != zoom { zoom = clamped; return }
            let hardware = hardware
            Task { await hardware.setZoom(clamped) }
        }
    }
    /// Pixel size of the screen the live view is drawn into.
    var lcdSize = CGSize(width: 640, height: 480)

    private let hardware: any CameraCapturing
    private let library: PhotoLibrary
    private let recorder: any MovieRecording
    private let reviewDuration: Duration
    private let timerTick: Duration
    private let failureDuration: Duration
    private let holdDelay: Duration
    private let flashCharge: Duration
    private var charging: Task<Void, Never>?
    /// A committed swipe borrows one frame from the live stream for the incoming finder.
    private var incoming: (camera: CameraSpec, image: CIImage?)?
    private let defaults: UserDefaults
    private let renderer = LookRenderer()
    private var liveView: Task<Void, Never>?
    private var soundFeed: Task<Void, Never>?
    private var lifecycle: Task<Void, Never>?
    private var wanted = false
    private var running = false
    /// A delayed shutter release belongs only to the opening it began in.
    private var session = 0
    private var save: Task<Void, Never>?
    private var hold: Task<Void, Never>?
    private var buttonIsDown = false
    /// The stretch of time whose sound goes into the video being made.
    private let soundWindow = OSAllocatedUnfairLock<(url: URL, from: CMTime, until: CMTime)?>(initialState: nil)
    /// Whether the video being made has the microphone.
    private var recordedSound = true
    /// Said once each time the app is opened, not after every video: whoever turned it off knows.
    private var saidNoSound = false
    private var lastRelease: Date?
    private var recordingURL: URL?
    /// True between deciding to record and the recording being under way.
    private var startingRecording = false
    private var recordingCamera = ""
    private var liveFrameNumber: UInt64 = 0

    init(camera: any CameraCapturing, library: PhotoLibrary,
         reviewDuration: Duration = .milliseconds(1500), timerTick: Duration = .seconds(1),
         failureDuration: Duration = .seconds(2), holdDelay: Duration = .milliseconds(350),
         flashCharge: Duration = .milliseconds(1800),
         recorder: any MovieRecording = MovieWriter(), defaults: UserDefaults = .shelf) {
        self.defaults = defaults
        // A model given its own settings keeps its own finds, so a test run never adds to the app's.
        let finds = defaults === UserDefaults.shelf ? Finds.shared : Finds(defaults: defaults, everything: false)
        self.finds = finds
        self.settings = defaults === UserDefaults.shelf ? .shared : CameraDefaults(defaults: defaults)
        let last = CameraCatalog.camera(id: defaults.string(forKey: Self.cameraKey) ?? "")
        // The camera last in hand may have been left on the shelf since: the next one in the bag is picked up.
        self.camera = finds.isCarried(last.id) || !finds.found.contains(last.id) ? last : finds.camera(after: last.id, by: 1)
        self.hardware = camera
        #if DEBUG
        if defaults.bool(forKey: "flashOn") { flashOn = true }   // `-flashOn YES`, for screenshots
        #endif
        self.library = library
        self.recorder = recorder
        self.reviewDuration = reviewDuration
        self.timerTick = timerTick
        self.failureDuration = failureDuration
        self.holdDelay = holdDelay
        self.flashCharge = flashCharge
    }

    /// Starts an old camera's flash charging, if it is on and this is that kind of camera.
    private func chargeFlash() {
        charging?.cancel()
        guard flashOn, camera.flashCharges else { flashIsCharging = false; return }
        flashIsCharging = true
        charging = Task { [weak self, flashCharge] in
            try? await Task.sleep(for: flashCharge)
            guard !Task.isCancelled else { return }
            self?.flashIsCharging = false
        }
    }

    // MARK: Choosing a camera

    func prepareFinder(for target: CameraSpec) {
        guard status == .ready, target.id != camera.id else { return }
        incoming = (target, nil)
    }

    func cancelFinderPreparation() { incoming = nil }

    /// Picks up a different camera. Ignored while a picture or a video is being taken.
    func select(_ id: String) {
        defer { incoming = nil }
        guard status != .saving, status != .recording, !startingRecording else { return }
        camera = CameraCatalog.camera(id: id)
        // A camera picked up is ready to shoot: its film is found already wound on. Winding is for between pictures.
        woundFraction = nil
        defaults.set(camera.id, forKey: Self.cameraKey)
        // A camera in hand is a camera found, however it got there, and one being carried.
        finds.keep(camera.id)
        finds.carry(camera.id)
        timerRemaining = nil
        // Nothing wearing the last camera's look stays on this camera's screen.
        lcdImage = incoming?.camera.id == camera.id ? incoming?.image : nil
        chargeFlash()
        if status == .reviewing { status = .ready }
    }

    /// Moves along the drawer by `offset` cameras, wrapping at the ends.
    func step(_ offset: Int) {
        select(finds.camera(after: camera.id, by: offset).id)
    }

    /// Switches between the camera facing away and the one facing you.
    func flipCamera() async {
        guard wanted, running, status == .ready, !startingRecording else { return }
        let wantFront = !isFront
        do {
            try await hardware.setFront(wantFront)
            isFront = await hardware.isFront
            await hardware.setZoom(zoom)
            supportsRAW = await hardware.supportsRAW
        } catch {
            fail("Camera error")
        }
    }

    // MARK: Coming and going

    /// The camera screen is showing: ask for the camera if needed and start the live view.
    /// Safe to call repeatedly; a camera that is already running is left alone.
    func appear() async {
        if !wanted { woundFraction = nil }
        wanted = true
        #if !LOCKSCREEN
        PrintLocation.shared.start()
        #endif
        await reconcile()
    }

    /// The camera screen has gone: stop the camera, but only after any picture or video being taken is safely stored.
    func disappear() async {
        wanted = false
        session += 1
        incoming = nil
        #if !LOCKSCREEN
        PrintLocation.shared.stop()
        #endif
        timerRemaining = nil
        hold?.cancel()
        buttonIsDown = false
        // The session queue can finish adding the microphone after cancellation.
        // Let the same task take it off again before stopping the camera.
        if startingRecording { await hold?.value }
        else if status == .recording { await endRecording(allowStill: false) }
        await reconcile()
    }

    /// Start and stop requests run one at a time, in order, each acting on what is wanted by the time it runs.
    private func reconcile() async {
        let previous = lifecycle
        let step = Task { [weak self] in
            await previous?.value
            await self?.applyWanted()
        }
        lifecycle = step
        await step.value
    }

    private func applyWanted() async {
        if wanted, !running {
            var access = await hardware.access()
            if access == .undetermined { access = await hardware.requestAccess() }
            guard wanted else { return }
            guard access == .allowed else { status = .permissionNeeded; return }
            await hardware.askForEverythingElse()
            guard wanted else { return }
            do {
                try await hardware.start()
            } catch {
                status = .failed("Camera error")
                return
            }
            running = true
            supportsRAW = await hardware.supportsRAW
            isFront = await hardware.isFront
            startLiveViewOnce()
            status = .ready
#if DEBUG
            if defaults.bool(forKey: "showRecording") { status = .recording; recordingSince = .now }   // `-showRecording YES`, for screenshots
#endif
        } else if !wanted, running {
            await save?.value
            // Closed again while the shot was saving: keep the camera going.
            guard !wanted else { return }
            await hardware.stop()
            running = false
            status = .starting
        }
    }

    // MARK: Live view

    /// One reader for the life of the model. The frame stream ends for good if its reader is cancelled,
    /// so it is never restarted; frames are simply ignored while the camera is not showing.
    /// Each frame is given its look off the main thread, once, and handed over as a finished picture.
    private func startLiveViewOnce() {
        guard liveView == nil else { return }
        let hardware = hardware, recorder = recorder, live = LiveRenderer()
        liveView = Task.detached(priority: .userInitiated) { [weak self] in
            for await frame in hardware.frames {
                guard let self else { return }
                guard let job = await self.liveJob() else { continue }
                guard let picture = await live.render(frame, job) else { continue }
                if await self.show(picture, for: job), let url = job.recording {
                    await recorder.append(picture, at: frame.time, to: url)
                }
            }
        }
        soundFeed = Task.detached { [soundWindow] in
            for await chunk in hardware.audio {
                // The phone's own start and stop chimes are for whoever is holding it, not for the video.
                let time = chunk.presentationTimeStamp
                guard let window = soundWindow.withLock({ $0 }),
                      time >= window.from, time < window.until else { continue }
                await recorder.appendAudio(chunk, to: window.url)
            }
        }
    }

    private func liveJob() -> LiveRenderer.Job? {
        guard running, status == .ready || status == .saving || status == .recording else { return nil }
        liveFrameNumber &+= 1
        // Keep the outgoing picture visible. Once the first new frame is ready, resume as usual.
        let target = status == .ready && incoming?.image == nil ? incoming?.camera ?? camera : camera
        let stamp = dateStampOn && target.hasDateStamp ? Date.now : nil
        let own = settings.edits(for: target.id)
        return LiveRenderer.Job(look: target.look, size: status == .recording ? Self.videoSize : lcdSize,
                                request: RenderRequest(flashFired: false, dateStamp: stamp, seed: liveFrameNumber &* 7919, effect: own?.effect ?? 0),
                                light: own, recording: status == .recording ? recordingURL : nil)
    }

    /// Puts a finished live picture on the screen. Returns whether it should also go into the recording.
    /// A picture drawn at the screen's size just before recording began must not start the video: the first
    /// frame decides the video's size.
    private func show(_ picture: CGImage, for job: LiveRenderer.Job) -> Bool {
        guard running, status == .ready || status == .saving || status == .recording else { return false }
        if let recording = job.recording, recording != recordingURL { return false }
        guard job.look.id == camera.id else {
            if status == .ready, job.recording == nil, job.look.id == incoming?.camera.id {
                incoming?.image = CIImage(cgImage: picture)
            }
            return false
        }
        lcdImage = CIImage(cgImage: picture)
        return job.recording != nil && status == .recording
    }

    // MARK: The shutter

    /// The shutter went down. A quick press takes a picture when it comes back up; holding it starts a video.
    func shutterDown() {
        // A picture still being shown on the screen never holds up the next one.
        guard wanted, running, !buttonIsDown, !startingRecording else { return }
        // Nor does a message: it gives way to the press. (It used to swallow a press of the button on the
        // side of the phone, while a tap on the screen got through.)
        if case .failed = status { status = .ready }
        guard status == .ready || status == .reviewing else { return }
        buttonIsDown = true
        hold = Task { [weak self, holdDelay] in
            try? await Task.sleep(for: holdDelay)
            guard !Task.isCancelled, let self, self.buttonIsDown else { return }
            await self.beginRecording()
        }
    }

    /// True while the shutter is held, or for a moment after it is let go. A plain tap that arrives in that
    /// window has already been dealt with as a press and release, and must not take a second picture.
    var shutterPressIsBeingHandled: Bool {
        buttonIsDown || (lastRelease.map { Date().timeIntervalSince($0) < 0.5 } ?? false)
    }

    /// The shutter came back up: take the picture, or finish the video.
    func shutterUp() async {
        guard buttonIsDown else { return }
        buttonIsDown = false
        lastRelease = .now
        // A normal release lets an in-flight start finish. Only leaving the camera cancels it.
        if startingRecording { return }
        hold?.cancel()
        switch status {
        case .recording: await endRecording()
        case .failed(let message): clearFailureLater(message)
        default: await shutter()
        }
    }

    /// Takes a picture, stores it, shows it briefly, then returns to the live view.
    func shutter() async {
        guard wanted, !startingRecording else { return }
        guard running else {
            // The camera never started (or was refused). A press tries again instead of capturing.
            await reconcile()
            return
        }
        switch status {
        // The last picture on the screen gives way at once: the next moment will not wait for it.
        case .ready, .failed, .reviewing: break
        default: return
        }
        if let woundFraction {
            automaticWinding += 1 - woundFraction
            self.woundFraction = nil
        }
        reviews += 1
        status = .saving
        let flash = flashOn && camera.hasFlash, stamp = dateStampOn && camera.hasDateStamp, cameraID = camera.id
        var saved: PhotoRecord?
        var failure: String?
        // An iPad held upright sees a tall picture, but the camera's finder showed the landscape middle of
        // it. The print is that middle; the rest is kept, and "As shot" at the bench brings it back.
        var finderCrop: Edits?
        if Device.padUpright { var crop = Edits(); crop.aspect = 4.0 / 3; finderCrop = crop }
        // The camera's own settings go on the print as edits, so they can still be changed at the bench.
        finderCrop = settings.starting(cameraID, with: finderCrop)
        let work = Task { [hardware, library, finderCrop] in
            // Facing you there is no flash lamp, so the whole screen is the flash: it goes white, the camera is
            // given a moment to see by it, and then the picture is taken.
            if flash, isFront {
                screenFlash = true
                try? await Task.sleep(for: screenFlashLead)
            }
            // In the dark the picture is gathered over a moment. The screen says so until it is safely taken.
            if !flash, await hardware.needsHoldingStill { holdStill = true }
            do {
                let original = try await hardware.capture(flash: flash)
                #if !LOCKSCREEN
                let coordinate = PrintLocation.shared.coordinate
                #else
                let coordinate: (Double, Double)? = nil
                #endif
                do {
                    saved = try await library.add(original: original.data, fileExtension: original.fileExtension,
                                                  capturedAt: .now, cameraID: cameraID,
                                                  flashFired: original.flashFired, dateStampOn: stamp, edits: finderCrop,
                                                  coordinate: coordinate)
                } catch {
                    failure = "Card error"
                }
            } catch {
                failure = "Camera error"
            }
        }
        save = work
        await work.value
        save = nil
        // Put out the moment the picture is taken, not after it has been shown: the screen flash must never
        // hide the picture, and a second picture taken meanwhile keeps its own.
        holdStill = false
        screenFlash = false

        guard let record = saved else {
            fail(failure ?? "Camera error")
            return
        }
        Task(priority: .utility) { [library] in
            try? await library.numberPrint(record.id)
        }
        frameCount += 1
        exposures[cameraID, default: 0] += 1
        if defaults === UserDefaults.shelf { Wear.tookPicture(with: cameraID) }
        if camera.windsOn { woundFraction = 0 }
        // A flash that fired has to charge again.
        if flash { chargeFlash() }
        if wanted, running { await review(record) }
        else if status == .saving { status = .ready }
    }

    // MARK: Video

    private func beginRecording() async {
        guard wanted, running, status == .ready || status == .reviewing, !startingRecording else { return }
        if status == .reviewing { status = .ready }
        timerRemaining = nil
        startingRecording = true
        await prepareRecording()
        startingRecording = false
        // A release during setup still counts, even if the clip has no frames yet.
        if status == .recording, !buttonIsDown { await endRecording() }
    }

    private func prepareRecording() async {
        let url = FileManager.default.temporaryDirectory.appending(path: "recording-\(UUID().uuidString).mov")
        // A video is steadied against shaking hands; stills are not, so the finder shows what they take in.
        await hardware.setSteady(true)
        guard !Task.isCancelled else { await hardware.setSteady(false); return }
        do {
            try await recorder.start(url: url)
        } catch {
            await hardware.setSteady(false)
            guard !Task.isCancelled else { return }
            if buttonIsDown { status = .failed("Recording error") }
            else { fail("Recording error") }
            return
        }
        if !Task.isCancelled { recordedSound = await hardware.startAudio() }
        guard !Task.isCancelled, wanted, running, status == .ready else {
            await hardware.stopAudio()
            _ = try? await recorder.finish()
            await hardware.setSteady(false)
            try? FileManager.default.removeItem(at: url)
            return
        }
        recordingURL = url
        recordingCamera = camera.id
        recordingSince = .now
        // Sound is kept from just after the start chime has finished.
        let from = CMClockGetTime(CMClockGetHostTimeClock()) + CMTime(seconds: 0.55, preferredTimescale: 600)
        soundWindow.withLock { $0 = (url, from, .positiveInfinity) }
        status = .recording
    }

    private enum RecordingResult {
        case saved, noFrames, encoderFailed, storageFailed
    }

    private func endRecording(allowStill: Bool = true) async {
        guard status == .recording else { return }
        let startedIn = session
        // And up to the moment before the stop chime.
        soundWindow.withLock { $0?.until = CMClockGetTime(CMClockGetHostTimeClock()) }
        status = .saving
        let ran = recordingSince.map { Date().timeIntervalSince($0) } ?? 0
        recordingSince = nil
        let work = Task { [hardware, recorder, library, recordingURL, recordingCamera] () -> RecordingResult in
            await hardware.stopAudio()
            await hardware.setSteady(false)
            let length: TimeInterval?
            do {
                length = try await recorder.finish()
            } catch {
                return .encoderFailed
            }
            guard let length else { return .noFrames }
            guard let url = recordingURL else { return .storageFailed }
            do {
                _ = try await library.add(movieAt: url, duration: length, capturedAt: .now, cameraID: recordingCamera)
                return .saved
            } catch {
                return .storageFailed
            }
        }
        save = Task { _ = await work.value }
        let stored = await work.value
        save = nil
        recordingURL = nil
        switch stored {
        case .noFrames where ran <= 1.5:
            // A slow, careful press: held just long enough to start a video, let go before there was one.
            // Whoever pressed wanted a picture, and gets it.
            status = .ready
            if allowStill, session == startedIn { await shutter() }
        case .encoderFailed, .noFrames:
            fail("Video lost")
        case .saved:
            frameCount += 1
            status = .ready
            // A video with no sound says so, once it is safely kept.
            if !recordedSound, !saidNoSound { saidNoSound = true; fail("No sound: mic is off") }
        case .storageFailed:
            fail("Card error")
        }
    }

    // MARK: Review, timer, failures

    /// Shows the newest picture on the screen for a moment.
    func reviewLast() async {
        guard status == .ready, let newest = await library.all().first(where: { !$0.isVideo }),
              wanted, status == .ready, !startingRecording else { return }
        await review(newest)
    }

    /// Counts down, then takes a picture. Pressing it again while counting cancels.
    func selfTimer(seconds: Int) async {
        if timerRemaining != nil { timerRemaining = nil; return }
        guard wanted, status == .ready, !startingRecording else { return }
        timerGeneration += 1
        let generation = timerGeneration
        timerRemaining = seconds
        while let remaining = timerRemaining, remaining > 0 {
            try? await Task.sleep(for: timerTick)
            guard generation == timerGeneration, timerRemaining != nil else { return }
            if Task.isCancelled { timerRemaining = nil; return }
            timerRemaining = remaining - 1
        }
        guard timerRemaining != nil, running else { timerRemaining = nil; return }
        timerRemaining = nil
        await shutter()
    }

    private func review(_ record: PhotoRecord) async {
        reviews += 1
        let mine = reviews
        status = .reviewing
        let url = await library.originalURL(for: record)
        // Developed off the main thread, so the shutter stays live while the last picture is got ready.
        let renderer = renderer, size = lcdSize
        let shown = await Task.detached(priority: .userInitiated) { () -> Developed? in
            guard let original = try? renderer.develop(originalAt: url, longEdge: max(size.width, size.height)) else { return nil }
            // With the camera's own light on it, as the print will have.
            let picture = renderer.preview(frame: LookRenderer.apply(record.edits?.light, to: original), look: LookRegistry.look(id: record.lookID), lcdSize: size,
                                           request: record.renderRequest, live: false)
            // Drawn here, so nothing is left to decode on the main thread when it reaches the screen.
            guard let drawn = LookRenderer.context.createCGImage(picture, from: picture.extent.integral) else { return nil }
            return Developed(image: CIImage(cgImage: drawn))
        }.value
        // Another picture has been taken since: this one is no longer the one to show.
        guard reviews == mine, status == .reviewing else { return }
        if let shown { lcdImage = shown.image }
        try? await Task.sleep(for: reviewDuration)
        if reviews == mine, status == .reviewing { status = .ready }
    }

    /// A picture handed back from the thread that developed it.
    private struct Developed: @unchecked Sendable { let image: CIImage }

    private func fail(_ message: String) {
        status = .failed(message)
        clearFailureLater(message)
    }

    /// Shows an error for a moment, then gives the live view back.
    private func clearFailureLater(_ message: String) {
        Task { [weak self, failureDuration] in
            try? await Task.sleep(for: failureDuration)
            guard let self, self.running, self.status == .failed(message) else { return }
            self.status = .ready
        }
    }
}
