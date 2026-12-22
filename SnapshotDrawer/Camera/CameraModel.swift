import CoreImage
import Combine
import CoreMedia
import Foundation
import Observation
import os
#if !LOCKSCREEN
import UIKit

/// Give a save already in progress time to finish if the photographer locks
/// the phone. The capture extension has its own, system-managed lifetime.
@MainActor
final class CaptureSaveTime {
    private var token = UIBackgroundTaskIdentifier.invalid
    init(_ name: String) {
        token = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            self?.end()
        }
    }
    func end() {
        guard token != .invalid else { return }
        let current = token
        token = .invalid
        UIApplication.shared.endBackgroundTask(current)
    }
}
#endif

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
        let session: Int
    }

    private let renderer = LookRenderer()
    private var workshop: (id:String, finder:WorkshopFinder)?

    func render(_ frame: CameraFrame, _ job: Job) async -> CGImage? {
        if let look = job.look as? WorkshopLook {
            if workshop?.id != look.id {
                workshop = (look.id, WorkshopFinder(look, edits:look.applyingGate(job.light)))
            }
            return await workshop?.finder.render(frame, movieFrame: job.recording == nil ? nil : job.request.movieFrame)
        }
        workshop = nil
        let prepared = LookRenderer.apply(job.light, to: frame.image, balanceBacklight: job.request.balanceBacklight)
        let picture = renderer.preview(frame: prepared, look: job.look, lcdSize: job.size, request: job.request)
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

    let finds: Finds
    /// How each camera has been set up: what its live view and new pictures start from.
    private let settings: CameraDefaults
    /// The size video is recorded at (4:3; a square look records the centre square of it).
    private static let videoSize = CGSize(width: 960, height: 720)

    /// The camera currently in hand.
    private(set) var camera: CameraSpec
    private(set) var status: Status = .starting {
        didSet {
            if oldValue == .reviewing && status != .reviewing { movieReview = nil }
            if oldValue != status { visibleCaptureIssue = nil }
        }
    }
    struct MovieReview: Identifiable, Equatable {
        let id: Int
        let url: URL
    }
    private(set) var movieReview: MovieReview?
    /// What the camera's screen shows: the live view or the shot under review, wearing the look.
    private(set) var lcdImage: CIImage?
    /// True while a picture is being gathered in low light and the camera must not be moved.
    private(set) var holdStill = false
    var needsHoldingStill: Bool {
        get async { await hardware.needsHoldingStill }
    }
    /// True while the screen is lit white as a flash for a picture of whoever is holding the phone.
    private(set) var screenFlash = false
    /// How long the screen is lit before the picture, for the camera to set itself by the new light.
    var screenFlashLead: Duration = .milliseconds(350)
    /// Counts pictures put on the screen, so one being shown knows when a newer one has taken its place.
    private var reviews = 0
    private var lastFinder: (id: UUID, pose: FinderPose)?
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
        didSet {
            if flashOn != oldValue {
                interaction &+= 1
                chargeFlash()
            }
        }
    }
    /// True while an old camera's flash is still charging. The lamp shows its progress.
    private(set) var flashIsCharging = false
    var dateStampOn = true {
        didSet { if dateStampOn != oldValue { interaction &+= 1 } }
    }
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
    private var zoomFactor: CGFloat = 1
    var zoom: CGFloat {
        get { zoomFactor }
        set {
            let clamped = min(4, max(1, newValue))
            guard zoomFactor != clamped else { return }
            dismissReview()
            interaction &+= 1
            zoomFactor = clamped
            finderSample = nil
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
    private var choseCamera = false
    @ObservationIgnored private(set) var interaction = 0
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
    enum ShutterSource { case touch, hardware }
    private var pressedBy: ShutterSource?
    private var retryOnly = false
    /// A video started with a tap on REC runs until something stops it.
    private var latched = false
    private let lockedCapture: Bool
    private(set) var needsFreshPress = false
    var needsStartRetry: Bool { wanted && !running && status.showsCameraError && status != .permissionNeeded }
    @ObservationIgnored private var resumptionObserver: AnyCancellable?
    private static let captureLog = Logger(subsystem: "app.snapshotdrawer", category: "Capture")
    private var buttonIsDown: Bool { pressedBy != nil }
    /// The stretch of time whose sound goes into the video being made.
    private let soundWindow = OSAllocatedUnfairLock<(url: URL, from: CMTime, until: CMTime)?>(initialState: nil)
    /// Setup may succeed even when the microphone sends no samples.
    private var micStarted = true
    /// Said once each time the app is opened, not after every video: whoever turned it off knows.
    private var saidNoSound = false
    // The camera screen may already be gone by the time the encoder finishes.
    // Keep the outcome independent of the session's .starting/.ready transitions.
    private(set) var captureNotice: String?
    private var visibleCaptureIssue: String?
    func acknowledgeCaptureNotice() { captureNotice = nil }

    private func reportCaptureIssue(_ message: String) {
        if wanted {
            if buttonIsDown { status = .failed(message) }
            else { fail(message) }
            visibleCaptureIssue = message
        } else {
            // A quick return can cancel the pending stop before it sets .starting.
            if status == .saving { status = .ready }
            captureNotice = message
        }
    }
    private var lastRelease: Date?
    private var recordingURL: URL?
    // The frame reader is serial. At release at most one frame is between
    // admission and the end of its write, including the encoder's retry loop.
    @ObservationIgnored private var movieFramePending = false
    @ObservationIgnored private var frameDrain: CheckedContinuation<Void, Never>?
    /// True between deciding to record and the recording being under way.
    private var startingRecording = false
    @ObservationIgnored private var interruptionObserver: AnyCancellable?
    private var recordingCamera = ""
    private var liveFrameNumber: UInt64 = 0
    // Only the last displayed, ungraded video buffer. Meter once per shutter
    // press off the main thread, never once per video frame.
    @ObservationIgnored private var finderSample: (frame: CameraFrame, shown: ContinuousClock.Instant)?

    init(camera: any CameraCapturing, library: PhotoLibrary,
         reviewDuration: Duration = .milliseconds(1500), timerTick: Duration = .seconds(1),
         failureDuration: Duration = .seconds(2), holdDelay: Duration = .milliseconds(350),
         flashCharge: Duration = .milliseconds(1800),
         recorder: any MovieRecording = MovieWriter(), defaults: UserDefaults = .shelf,
         isolatedLineup: CameraLineup = .standard, lockedCapture: Bool = false) {
        self.lockedCapture = lockedCapture
        self.defaults = defaults
        // A model given its own settings keeps its own finds, so a test run never adds to the app's.
        let finds = defaults === UserDefaults.shelf ? Finds.shared : Finds(defaults: defaults, lineup: isolatedLineup)
        self.finds = finds
        self.settings = defaults === UserDefaults.shelf ? .shared : CameraDefaults(defaults: defaults)
        self.camera = finds.lastCamera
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
        if let device = camera as? DeviceCamera {
            // Listed first so a recording is closed before the camera is restarted.
            interruptionObserver = device.observeInterruptions { [weak self] in
                Task { @MainActor [weak self] in await self?.recordingInterrupted() }
            }
            resumptionObserver = device.observeResumption { [weak self] in
                Task { @MainActor [weak self] in await self?.cameraCameBack() }
            }
        }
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

    /// A gallery link may finish loading while the photographer is already shooting.
    /// The drawer and cold start have no running camera, but can still accept links.
    var captureInProgress: Bool {
        timerRemaining != nil || buttonIsDown || startingRecording || status == .recording || status == .saving
    }

    var canSwipeCamera: Bool {
        wanted && running && !adjustingFocus && (status == .ready || status == .reviewing) && !buttonIsDown && !startingRecording
    }

    /// A handoff that arrives during the drag must not change its neighbours.
    /// Once the shot is safe, swiping can dismiss its review just like another
    /// shutter press. A late review render must never cover the next finder.
    func beganCameraSwipe() {
        interaction &+= 1
        choseCamera = true
        if canSwipeCamera { dismissReview() }
    }

    func prepareFinder(for target: CameraSpec) {
        guard canSwipeCamera, target.id != camera.id, finds.permits(target) else { return }
        incoming = (target, nil)
    }

    func cancelFinderPreparation() { incoming = nil }

    /// The Lock Screen may already be showing a cached camera when the app
    /// answers. A switch, a countdown or a shutter press takes priority.
    @discardableResult func acceptLateHandoff(_ context: CaptureContext) -> Bool {
        guard status == .starting || status == .ready, !choseCamera, incoming == nil,
              frameCount == 0, !buttonIsDown, lastRelease == nil, !startingRecording,
              timerRemaining == nil, !isFront, zoom == 1, !flashOn, dateStampOn else { return false }
        finds.install(context)
        settings.reload()
        let target = finds.lastCamera.id
        if target != camera.id { switchTo(target, pickedAt: nil) }
        return true
    }

    /// Matches the shared flash setting on the included cameras. A drag
    /// or tap never changes the colour settings saved in the bag.
    func setPackFlash(_ on: Bool, for body: PackCamera) {
        guard camera.id == body.rawValue, camera.hasFlash, flashOn != on,
              status == .ready || status == .reviewing, !buttonIsDown, !startingRecording else { return }
        choseCamera = true
        flashOn = on
        Feedback.detent(on: body)
    }

    // Keep the body and its recipe together until the shutter has finished.
    // If the bag changes again, only its latest contents should be installed.
    private var pendingBag: (designs: [CameraSpec], pick: String?)?

    func installHandmade(_ designs: [CameraSpec], pickingUp added: String? = nil) {
        pendingBag = (designs, added)
        applyPendingBag()
    }

    private func applyPendingBag() {
        guard let (designs, added) = pendingBag, !captureInProgress else { return }
        pendingBag = nil
        finds.installHandmade(designs)
        if let added, designs.contains(where: { $0.id == added }) {
            select(added)
        } else if !finds.isCarried(camera.id) || (!choseCamera && finds.lastCamera.workshopRevision != nil) {
            switchTo(finds.lastCamera.id, pickedAt: nil)
        }
    }

    private(set) var focusLocked = false
    private var adjustingFocus = false

    func toggleWorkshopFocus() async {
        guard camera.workshopRevision != nil, canSwipeCamera, !adjustingFocus else { return }
        adjustingFocus = true
        defer { adjustingFocus = false }
        do {
            if let device = hardware as? DeviceCamera {
                focusLocked = try await device.toggleFocusLock()
            } else { focusLocked.toggle() }
        } catch { fail("Focus unavailable") }
    }

    private func releaseWorkshopFocus() {
        guard focusLocked else { return }
        focusLocked = false
        if let device = hardware as? DeviceCamera { Task { await device.releaseFocus() } }
    }

    /// Picks up a different camera. Ignored while a picture or a video is being taken.
    func select(_ id: String) {
        switchTo(id, pickedAt: .now)
    }

    func restoreLockedPick(_ context: CaptureContext, ifUnchangedSince start: Int) {
        guard interaction == start, !captureInProgress, incoming == nil,
              let id = finds.returningCamera(context) else { return }
        switchTo(id, pickedAt: context.pickedWhileLocked, publish: false)
    }

    private func switchTo(_ id: String, pickedAt: Date?, publish: Bool = true) {
        defer { incoming = nil }
        guard status != .saving, status != .recording, !startingRecording, !buttonIsDown else { return }
        guard let selected = finds.resolve(id), finds.permits(selected) else { return }
        releaseWorkshopFocus()
        choseCamera = true
        // Fixed-lens bodies have no controls to undo another camera's zoom.
        if camera.id != selected.id, zoom != 1 { zoom = 1 }
        camera = selected
        finderSample = nil
        // A camera picked up is ready to shoot: its film is found already wound on. Winding is for between pictures.
        woundFraction = nil
        finds.pickedUp(camera, at: pickedAt)
        if let pickedAt, publish {
            interaction &+= 1
            // Publish on selection. Locking can suspend the process before
            // the final background callback finishes.
            if defaults === UserDefaults.shelf, PhotoLibrary.scratchDirectory == nil {
                #if LOCKSCREEN
                CaptureHandoff.shared.submit(finds.handoff(lockedPick: pickedAt))
                #else
                CaptureHandoff.shared.submit(finds.handoff())
                #endif
            }
        }
        timerRemaining = nil
        // Nothing wearing the last camera's look stays on this camera's screen.
        lcdImage = incoming?.camera.id == camera.id ? incoming?.image : nil
        chargeFlash()
        dismissReview()
    }

    /// Moves along the drawer by `offset` cameras, wrapping at the ends.
    func step(_ offset: Int) {
        select(finds.camera(after: camera.id, by: offset).id)
    }

    /// Switches between the camera facing away and the one facing you.
    func flipCamera() async {
        guard canSwipeCamera else { return }
        dismissReview()
        choseCamera = true
        let startedIn = session
        interaction &+= 1
        let wantFront = !isFront
        do {
            releaseWorkshopFocus()
            finderSample = nil
            try await hardware.setFront(wantFront)
            finderSample = nil
            isFront = await hardware.isFront
            await hardware.setZoom(zoom)
            supportsRAW = await hardware.supportsRAW
        } catch {
            // A delayed lens error must not replace .recording or .saving.
            guard startedIn == session, status == .ready, canSwipeCamera else { return }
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
        defer { applyPendingBag() }
        if let visibleCaptureIssue { captureNotice = visibleCaptureIssue }
        wanted = false
        needsFreshPress = false
        dismissReview()
        releaseWorkshopFocus()
        session += 1
        finderSample = nil
        incoming = nil
        #if !LOCKSCREEN
        PrintLocation.shared.stop()
        #endif
        timerRemaining = nil
        await cancelPress()
        await reconcile()
    }

    /// A cancelled hardware press must never turn into a photo on release.
    func cancelPress(from source: ShutterSource? = nil) async {
        defer { applyPendingBag() }
        // Disappearance cancels either source. A rejected second press must
        // never end a clip started by the other control.
        if let source, source != pressedBy { return }
        hold?.cancel()
        pressedBy = nil
        // The session queue can finish adding the microphone after cancellation.
        // Let the same task take it off again before stopping the camera.
        if startingRecording { await hold?.value }
        else if status == .recording { await endRecording(allowStill: false) }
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

    /// The phone gave the camera back, or its media services restarted. Bring the
    /// finder back without waiting for a press, and never take a picture.
    func cameraCameBack() async {
        guard wanted else { return }
        guard running else {
            if needsStartRetry { await reconcile() }
            return
        }
        let previous = lifecycle
        let step = Task { [weak self] in
            await previous?.value
            await self?.restart()
        }
        lifecycle = step
        await step.value
    }

    private func restart() async {
        await save?.value
        for delay in [Duration.zero, .milliseconds(300), .milliseconds(900)] {
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard wanted, running, status != .recording, !startingRecording else { return }
            // Does nothing if the session is already running.
            if (try? await hardware.start()) != nil { return }
        }
        // A shot may have restarted it in the meantime. Its own result stands.
        guard wanted, running, status != .saving, status != .recording, !startingRecording else { return }
        running = false
        status = .failed("Camera error")
    }

    private func applyWanted() async {
        if wanted, !running {
            var access = await hardware.access()
            if access == .undetermined { access = await hardware.requestAccess() }
            guard wanted else { return }
            guard access == .allowed else { status = .permissionNeeded; return }
            await hardware.askForEverythingElse()
            guard wanted else { return }
            // A cover transition can briefly interrupt the capture session. Retry
            // starting it, never a shutter event. A new opening owns its own attempts.
            let opening = session
            let delays: [Duration] = lockedCapture ? [.zero, .milliseconds(180), .milliseconds(420)] : [.zero]
            for (index, delay) in delays.enumerated() {
                if delay > .zero {
                    do { try await Task.sleep(for: delay) } catch { return }
                    guard wanted, session == opening else { return }
                }
                do {
                    try await hardware.start()
                    break
                } catch {
                    Self.captureLog.error("Start failed, attempt \(index + 1): \((error as NSError).domain, privacy: .public) \((error as NSError).code)")
                    guard wanted, session == opening else { return }
                    if index + 1 == delays.count {
                        status = .failed("Camera error")
                        return
                    }
                }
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

    // MARK: Pictures that could not be stored

    /// A picture already taken, waiting for somewhere to go. Usually the phone is full.
    private struct Unsaved {
        let cameraID: String
        let bytes: Int
        let store: @Sendable () async throws -> PhotoRecord
    }
    @ObservationIgnored private var unsaved = [Unsaved]()
    @ObservationIgnored private var retrying = false
    @ObservationIgnored private var retry: Task<Void, Never>?

    /// Held in memory only, so stop before the phone has to close the app for it.
    private func keep(_ picture: Unsaved) {
        guard unsaved.reduce(picture.bytes, { $0 + $1.bytes }) <= 200_000_000 else { return }
        unsaved.append(picture)
        guard retry == nil else { return }
        retry = Task { [weak self] in
            var waits = [15, 5, 2]
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(waits.popLast() ?? 30))
                guard let self, self.retrying || !self.unsaved.isEmpty else { break }
                await self.saveUnsaved()
            }
            self?.retry = nil
        }
    }

    private func saveUnsaved() async {
        guard !retrying else { return }
        retrying = true
        defer { retrying = false }
        // Try each once. A small picture may fit where a large one still doesn't.
        let batch = unsaved
        unsaved = []
        var left = [Unsaved]()
        for picture in batch {
            guard let record = try? await picture.store() else { left.append(picture); continue }
            frameCount += 1
            exposures[picture.cameraID, default: 0] += 1
            try? await library.numberPrint(record.id)
        }
        unsaved = left + unsaved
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
                guard let job = await self.liveJob(frame) else { continue }
                let picture = await live.render(frame, job)
                await self.receive(picture, for: job, frame: frame)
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

    private var metersFinder: Bool {
        camera.cameraPack != nil || (camera.look is WorkshopLook && defaults.bool(forKey: DeviceCamera.workshopRAWKey))
    }

    private func liveJob(_ frame: CameraFrame) -> LiveRenderer.Job? {
        guard wanted, running else { return nil }
        // A quick second press can interrupt replay before a new frame is drawn.
        // Keep a fresh sensor sample without rendering over the previous print.
        if status == .reviewing {
            if metersFinder, movieReview == nil, !startingRecording { finderSample = (frame, .now) }
            return nil
        }
        guard status == .ready || status == .saving || status == .recording else { return nil }
        liveFrameNumber &+= 1
        // Keep the outgoing picture visible. Once the first new frame is ready, resume as usual.
        let target = status == .ready && incoming?.image == nil ? incoming?.camera ?? camera : camera
        let stamp = dateStampOn && target.hasDateStamp ? Date.now : nil
        let own = settings.edits(for: target.id)
        let clip = status == .recording ? recordingURL : nil
        if clip != nil { movieFramePending = true }
        return LiveRenderer.Job(look: target.look, size: status == .recording ? Self.videoSize : lcdSize,
                                request: RenderRequest(flashFired: false, dateStamp: stamp, seed: liveFrameNumber &* 7919,
                                                       effect: own?.effect ?? 0, movieFrame: status == .recording ? liveFrameNumber : nil,
                                                       balanceBacklight: true),
                                light: own, recording: clip, session: session)
    }

    /// Keep the last admitted video frame even if the shutter has since
    /// lifted or the drawer has opened. No new frames enter a closing clip.
    private func receive(_ picture: CGImage?, for job: LiveRenderer.Job, frame: CameraFrame) async {
        if let url = job.recording {
            defer {
                movieFramePending = false
                frameDrain?.resume()
                frameDrain = nil
            }
            guard url == recordingURL, let picture else { return }
            if wanted, status == .recording { lcdImage = CIImage(cgImage: picture) }
            await recorder.append(picture, at: frame.time, to: url)
            return
        }
        guard let picture, job.session == session, wanted, running,
              status == .ready || status == .saving || (status == .recording && recordingURL == nil) else { return }
        guard job.look.id == camera.id else {
            if canSwipeCamera, job.look.id == incoming?.camera.id {
                incoming?.image = CIImage(cgImage: picture)
            }
            return
        }
        if status == .ready, !startingRecording, metersFinder {
            finderSample = (frame, .now)
        }
        lcdImage = CIImage(cgImage: picture)
    }

    private func takeMeterReading(flash: Bool) -> Task<FinderLight?, Never>? {
        defer { finderSample = nil }
        guard !flash, let sample = finderSample,
              sample.shown.duration(to: .now) < .milliseconds(400) else { return nil }
        return Task.detached(priority: .userInitiated) { FinderLight.measure(sample.frame.image) }
    }

    private func drainMovieFrame() async {
        guard movieFramePending else { return }
        await withCheckedContinuation { frameDrain = $0 }
    }

    // MARK: The shutter

    /// The shutter went down. A quick press takes a picture when it comes back up; holding it starts a video.
    func shutterDown(from source: ShutterSource = .touch) {
        // A picture still being shown on the screen never holds up the next one.
        guard wanted, !buttonIsDown, !startingRecording else { return }
        if status == .recording, latched {
            // The shutter also ends a video started with REC. Letting go must not add a photo.
            pressedBy = source
            retryOnly = true
            Task { await endRecording(allowStill: false) }
            return
        }
        retryOnly = !running
        if !running {
            // As with tapping the body, the first press retries a failed start.
            // Keep the release paired so it can't turn into an unintended shot.
            if lockedCapture { needsFreshPress = true }
            if case .failed = status { pressedBy = source }
            return
        }
        // Nor does a message: it gives way to the press. (It used to swallow a press of the button on the
        // side of the phone, while a tap on the screen got through.)
        if case .failed = status { status = .ready }
        guard status == .ready || status == .reviewing else { return }
        needsFreshPress = false
        incoming = nil
        timerRemaining = nil
        dismissReview()
        pressedBy = source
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
    func shutterUp(from source: ShutterSource = .touch) async {
        guard pressedBy == source else { return }
        defer { applyPendingBag() }
        pressedBy = nil
        lastRelease = .now
        if retryOnly {
            // Even if a foreground transition started the camera under
            // this press, a retry must never take a surprise picture.
            if wanted && !running { await reconcile() }
            return
        }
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
        guard wanted, !buttonIsDown, !startingRecording else { return }
        defer { applyPendingBag() }
        guard running else {
            // The camera never started (or was refused). A press tries again instead of capturing.
            if lockedCapture { needsFreshPress = true }
            await reconcile()
            return
        }
        switch status {
        // The last picture on the screen gives way at once: the next moment will not wait for it.
        case .ready, .failed, .reviewing: break
        default: return
        }
        needsFreshPress = false
        timerRemaining = nil
        if let woundFraction {
            automaticWinding += 1 - woundFraction
            self.woundFraction = nil
        }
        interaction &+= 1
        reviews += 1
        status = .saving
        let flash = flashOn && camera.hasFlash, stamp = dateStampOn && camera.hasDateStamp, cameraID = camera.id
        let workshopData = camera.workshopRevision?.data
        let reading = takeMeterReading(flash: flash)
        var saved: PhotoRecord?
        var failure: String?
        let gate = camera.fixedAspect
        var finder = FinderPose()
        // An iPad held upright sees a tall picture, but the camera's finder showed the landscape middle of
        // it. The print is that middle; the rest is kept, and "As shot" at the bench brings it back.
        var finderCrop: Edits?
        if Device.padUpright {
            var crop = Edits()
            crop.aspect = gate ?? (4.0 / 3)
            finderCrop = crop
        }
        // The camera's own settings go on the print as edits, so they can still be changed at the bench.
        finderCrop = settings.starting(cameraID, with: finderCrop)
        #if !LOCKSCREEN
        let protection = CaptureSaveTime("Save print")
        #endif
        let work = Task { [hardware, library, finderCrop] in
            // Facing you there is no flash lamp, so the whole screen is the flash: it goes white, the camera is
            // given a moment to see by it, and then the picture is taken.
            // Query the same serial queue as setFront. A flip may already
            // have changed lenses before its UI update reaches the model.
            if flash, await hardware.isFront {
                screenFlash = true
                try? await Task.sleep(for: screenFlashLead)
            }
            // In the dark the picture is gathered over a moment. The screen says so until it is safely taken.
            if !flash, await hardware.needsHoldingStill { holdStill = true }
            do {
                let original: CapturedOriginal
                if workshopData != nil, let device = hardware as? DeviceCamera {
                    original = try await device.capture(flash:flash, workshop:true)
                } else {
                    original = try await hardware.capture(flash:flash)
                }
                // The sensor is done. Don't keep the selfie flash lit through disk I/O.
                screenFlash = false
                holdStill = false
                finder = original.finder
                #if !LOCKSCREEN
                let coordinate = PrintLocation.shared.coordinate
                #else
                let coordinate: (Double, Double)? = nil
                #endif
                let taken = Date.now, edits = finder.crop(finderCrop, gate: gate)
                let light = original.flashFired || (workshopData != nil && original.fileExtension != "dng") ? nil : await reading?.value
                let store: @Sendable () async throws -> PhotoRecord = {
                    try await library.add(original: original.data, fileExtension: original.fileExtension,
                                          capturedAt: taken, cameraID: cameraID,
                                          flashFired: original.flashFired, dateStampOn: stamp, edits: edits,
                                          coordinate: coordinate, finderLight: light, workshopData: workshopData)
                }
                do { saved = try await store() } catch {
                    // The moment is gone but the picture isn't. Keep it and try again.
                    keep(Unsaved(cameraID: cameraID, bytes: original.data.count, store: store))
                    Self.captureLog.error("Still storage failed: \((error as NSError).domain, privacy: .public) \((error as NSError).code)")
                    failure = "Card error"
                }
            } catch {
                Self.captureLog.error("Still capture failed: \((error as NSError).domain, privacy: .public) \((error as NSError).code)")
                failure = "Camera error"
            }
        }
        save = work
        await work.value
        save = nil
        #if !LOCKSCREEN
        protection.end()
        #endif
        // Also clear the indicators if capture itself failed.
        holdStill = false
        screenFlash = false

        guard let record = saved else {
            reportCaptureIssue(failure ?? "Camera error")
            return
        }
        Task(priority: .utility) { [library] in
            try? await library.numberPrint(record.id)
            // Storage is working again.
            await self.saveUnsaved()
        }
        frameCount += 1
        exposures[cameraID, default: 0] += 1
        if defaults === UserDefaults.shelf, workshopData == nil { Wear.tookPicture(with: cameraID) }
        if camera.windsOn { woundFraction = 0 }
        // A flash that fired has to charge again.
        if flash { chargeFlash() }
        lastFinder = (record.id, finder)
        if wanted, running { await review(record, finder: finder) }
        else if status == .saving { status = .ready }
    }

    // MARK: Video

    func recordingInterrupted() async {
        guard status == .recording || startingRecording else { return }
        // A hardware release might never arrive. For a touch, keep the press
        // paired until lift or cancellation so the Button's separate tap action
        // can't turn the interrupted recording into a still.
        if pressedBy == .hardware { pressedBy = nil }
        if status == .recording {
            await endRecording(allowStill: false, interrupted: true)
        } else {
            hold?.cancel()
            await hold?.value
            if wanted, status == .ready { reportCaptureIssue("Recording interrupted") }
        }
        applyPendingBag()
    }

    /// REC on a handmade body: one tap starts a video and the next one ends it.
    func toggleRecording() async {
        if startingRecording {
            // It ends as soon as it has begun.
            latched = false
        } else if status == .recording {
            if latched { await endRecording(allowStill: false) }
        } else if canSwipeCamera, timerRemaining == nil {
            latched = true
            let start = Task { await beginRecording() }
            hold = start
            await start.value
            if status != .recording { latched = false }
        }
    }

    private func beginRecording() async {
        guard wanted, running, status == .ready || status == .reviewing, !startingRecording else { return }
        defer { applyPendingBag() }
        dismissReview()
        timerRemaining = nil
        finderSample = nil
        startingRecording = true
        await prepareRecording()
        startingRecording = false
        // A release during setup still counts, even if the clip has no frames yet.
        if status == .recording, !buttonIsDown, !latched { await endRecording() }
    }

    private func prepareRecording() async {
        let started = Date.now
        let url: URL
        if let device = hardware as? DeviceCamera {
            do { try await device.prepareForMovie() }
            catch {
                guard !Task.isCancelled else { return }
                reportCaptureIssue("Recording unavailable")
                return
            }
            guard !Task.isCancelled else { return }
        }
        do {
            url = try await library.reserveMovie(cameraID: camera.id, capturedAt: started,
                                                 workshopData: camera.workshopRevision?.data)
        } catch {
            guard !Task.isCancelled else { return }
            reportCaptureIssue("Card error")
            return
        }
        // A video is steadied against shaking hands; stills are not, so the finder shows what they take in.
        await hardware.setSteady(true)
        guard !Task.isCancelled else {
            await hardware.setSteady(false)
            await library.abandonMovie(at: url)
            return
        }
        do {
            try await recorder.start(url: url)
        } catch {
            await library.abandonMovie(at: url)
            await hardware.setSteady(false)
            guard !Task.isCancelled else { return }
            reportCaptureIssue("Recording error")
            return
        }
        if !Task.isCancelled {
            micStarted = await hardware.startAudio()
            if !micStarted { await recorder.omitAudio(for: url) }
        }
        guard !Task.isCancelled, wanted, running, status == .ready else {
            await hardware.stopAudio()
            _ = try? await recorder.finish()
            await hardware.setSteady(false)
            await library.abandonMovie(at: url)
            return
        }
        recordingURL = url
        recordingCamera = camera.id
        recordingSince = started
        // Sound is kept from just after the start chime has finished.
        let from = CMClockGetTime(CMClockGetHostTimeClock()) + CMTime(seconds: 0.55, preferredTimescale: 600)
        soundWindow.withLock { $0 = (url, from, .positiveInfinity) }
        status = .recording
    }

    private enum RecordingResult {
        case saved(RecordedMovie), noFrames, encoderFailed, storageFailed, staged
    }

    private func endRecording(allowStill: Bool = true, interrupted: Bool = false) async {
        guard status == .recording else { return }
        latched = false
        let startedIn = session
        // And up to the moment before the stop chime.
        soundWindow.withLock { $0?.until = CMClockGetTime(CMClockGetHostTimeClock()) }
        status = .saving
        let capturedAt = recordingSince ?? .now
        let ran = Date().timeIntervalSince(capturedAt)
        recordingSince = nil
        // A simultaneous close must wait for the state transition too. Waiting
        // just for the file move could let .ready overwrite .starting.
        #if !LOCKSCREEN
        let protection = CaptureSaveTime("Finish recording")
        #endif
        let work = Task {
            let stored = await storeRecording()
            #if !LOCKSCREEN
            protection.end()
            #endif
            await didFinishRecording(stored, ran: ran, allowStill: allowStill, startedIn: startedIn, interrupted: interrupted)
        }
        save = work
        await work.value
    }

    private func storeRecording() async -> RecordingResult {
        await hardware.stopAudio()
        await hardware.setSteady(false)
        await drainMovieFrame()
        let movie: RecordedMovie?
        do {
            movie = try await recorder.finish()
        } catch {
            if let url = recordingURL { await library.abandonMovie(at: url) }
            return .encoderFailed
        }
        guard let url = recordingURL else { return .storageFailed }
        guard let movie else {
            await library.abandonMovie(at: url)
            return .noFrames
        }
        do {
            try await library.finishMovie(at: url, duration: movie.duration)
            return .saved(movie)
        } catch {
            return await library.hasStagedMovie(at: url) ? .staged : .storageFailed
        }
    }

    private func didFinishRecording(_ stored: RecordingResult, ran: TimeInterval, allowStill: Bool, startedIn: Int,
                                    interrupted: Bool) async {
        save = nil
        soundWindow.withLock { $0 = nil }
        recordingURL = nil
        switch stored {
        case .noFrames where ran <= 1.5 && !interrupted:
            // A slow, careful press: held just long enough to start a video, let go before there was one.
            // Whoever pressed wanted a picture, and gets it.
            status = .ready
            if allowStill, session == startedIn { await shutter() }
        case .encoderFailed, .noFrames:
            reportCaptureIssue("Video lost")
        case .saved(let movie):
            frameCount += 1
            // The pack cameras' take counters include saved clips.
            if PackCamera(rawValue: recordingCamera) != nil { exposures[recordingCamera, default: 0] += 1 }
            status = .ready
            // Very short clips can fall entirely inside the muted start chime.
            if interrupted {
                reportCaptureIssue("Interrupted. Shorter clip saved.")
            } else if !saidNoSound, !movie.hasAudio, !micStarted || movie.duration >= 1.5 {
                saidNoSound = true
                reportCaptureIssue(micStarted ? "Video saved without sound" : "No sound: mic is off")
            }
        case .staged:
            reportCaptureIssue("Video pending. Reopen to retry.")
        case .storageFailed:
            reportCaptureIssue("Card error")
        }
    }

    // MARK: Review, timer, failures

    /// A return to shooting also invalidates any review still loading from disk.
    private func dismissReview() {
        guard status == .reviewing else { return }
        reviews += 1
        status = .ready
    }

    /// PLAY reviews the newest capture, including movies. A second press
    /// returns to the finder without waiting for the end of a long clip.
    func reviewLast() async {
        guard canSwipeCamera, timerRemaining == nil, incoming == nil else { return }
        if status == .reviewing {
            dismissReview()
            return
        }
        let startedIn = session, before = reviews, body = camera.id
        guard let newest = await library.all().first,
              session == startedIn, reviews == before, camera.id == body,
              status == .ready, canSwipeCamera, timerRemaining == nil, incoming == nil else { return }
        let pose = lastFinder.flatMap { $0.id == newest.id ? $0.pose : nil }
        await review(newest, finder: pose ?? FinderPose())
    }

    func finishMovieReview(_ review: MovieReview, failed: Bool = false) {
        guard status == .reviewing, movieReview == review else { return }
        if failed { fail("Can't play video") }
        else { status = .ready }
    }

    /// Counts down, then takes a picture. Pressing it again while counting cancels.
    func selfTimer(seconds: Int) async {
        defer { applyPendingBag() }
        if timerRemaining != nil { timerRemaining = nil; return }
        if canSwipeCamera { dismissReview() }
        guard wanted, status == .ready, !buttonIsDown, !startingRecording else { return }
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

    private func review(_ record: PhotoRecord, finder: FinderPose = FinderPose()) async {
        reviews += 1
        let mine = reviews
        finderSample = nil
        status = .reviewing
        let url = await library.originalURL(for: record)
        guard reviews == mine, status == .reviewing, wanted else { return }
        if record.isVideo {
            movieReview = MovieReview(id: mine, url: url)
            return
        }
        // Developed off the main thread, so the shutter stays live while the last picture is got ready.
        let renderer = renderer, size = lcdSize
        let shown = await Task.detached(priority: .userInitiated) { () -> Developed? in
            let request = record.renderRequest
            let look = record.printLook
            let edits = (look as? WorkshopLook)?.applyingGate(record.edits) ?? record.edits
            let edge = max(size.width, size.height)
            let needed = (look as? WorkshopLook)?.previewEdge(edge, edits: edits) ?? edge
            guard let original = try? renderer.develop(originalAt: url, longEdge: needed,
                                                        development: request.development(for: look)) else { return nil }
            let prepared = LookRenderer.apply(edits, to: original, balanceBacklight: request.balanceBacklight)
            let picture = renderer.preview(frame: prepared, look: look,
                                           lcdSize: finder.printSize(for: size), request: request, live: false)
            // Drawn here, so nothing is left to decode on the main thread when it reaches the screen.
            guard let drawn = LookRenderer.context.createCGImage(picture, from: picture.extent.integral) else { return nil }
            return Developed(image: finder.replay(CIImage(cgImage: drawn)))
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
            // A previous timeout for the same error must not arm a still while
            // a second failed recording press is waiting for its release.
            guard let self, self.running, !self.buttonIsDown, self.status == .failed(message) else { return }
            if let issue = self.visibleCaptureIssue { self.captureNotice = issue }
            self.status = .ready
        }
    }
}
