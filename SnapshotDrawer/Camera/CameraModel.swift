import CoreImage
import Combine
import CoreMedia
import Foundation
import Observation
import os
import UIKit
#if !LOCKSCREEN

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
        let prepared = LookRenderer.apply(job.light, to: job.look.lens(frame.image, job.request), balanceBacklight: job.request.balanceBacklight)
        let picture = renderer.preview(frame: prepared, look: job.look, lcdSize: job.size, request: job.request)
        return LookRenderer.context.createCGImage(picture, from: picture.extent.integral)
    }
}

extension CameraSpec {
    /// Whether its flash key is a lamp that stays lit, to film by.
    var hasVideoLight: Bool {
        if case .camcorder = body { return true }
        return false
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
        /// Clockwise quarter turns a player gives the clip to stand it up. The camera's own screen never
        /// stood up, so it takes them off again and shows what the finder showed.
        var turns = 0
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
    /// Videos stored this session. Nothing is shown back after one, so this is what says it is safe.
    private(set) var clipsSaved = 0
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
                tendLamp()
            }
        }
    }
    /// Lights or puts out the lamp on the phone. False if it could not be lit.
    @ObservationIgnored var lamp: @MainActor (Bool) async -> Bool = { _ in true }
    @ObservationIgnored private var lampAsked = false
    @ObservationIgnored private var lampWork: Task<Void, Never>?
    /// What the flash was set to when a camera with a lamp was picked up. It goes back to the next camera.
    @ObservationIgnored private var flashBesideLamp = false
    /// True while an old camera's flash is still charging. The lamp shows its progress.
    private(set) var flashIsCharging = false
    var dateStampOn = true {
        didSet {
            guard dateStampOn != oldValue else { return }
            interaction &+= 1
            guard !recallingDateStamp, remembersDateStamp else { return }
            let now = Date.now
            defaults.set(dateStampOn, forKey: UserDefaults.dateStampKey)
            defaults.set(now, forKey: UserDefaults.dateStampMovedKey)
            #if LOCKSCREEN
            // Sent at once: the phone may put this camera away without warning.
            if defaults === UserDefaults.shelf, PhotoLibrary.scratchDirectory == nil {
                CaptureHandoff.shared.submit(finds.handoff(lockedStamp: now))
            }
            #endif
        }
    }
    /// True while the switch is being set to what was remembered, which is nobody moving it.
    @ObservationIgnored private var recallingDateStamp = false
    /// How the date switch was found, to tell whether anybody has moved it since.
    @ObservationIgnored private var dateStampAsFound = true
    /// A disposable UI-test drawer must not move the switch on the real cameras.
    private var remembersDateStamp: Bool { defaults !== UserDefaults.shelf || PhotoLibrary.scratchDirectory == nil }

    /// Sets the switch as it was left, on this phone or in a backup just restored.
    func recallDateStamp() {
        guard remembersDateStamp else { return }
        recallingDateStamp = true
        defer { recallingDateStamp = false }
        dateStampAsFound = defaults.dateStampOn
        dateStampOn = dateStampAsFound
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
            let now = ContinuousClock.now
            defer { lastZoomStep = now }
            // A handmade rocker repeats while it is held. After an interruption the same hold moves nothing more.
            if ignoresZoomRepeats, let lastZoomStep, lastZoomStep.duration(to: now) < .milliseconds(500) { return }
            ignoresZoomRepeats = false
            moveZoom(to: newValue)
        }
    }
    /// Counts the times somebody moved the lens, for its motor. Putting it back for another camera is silent.
    private(set) var zoomMoves = 0
    /// Counts the times the lens met the end of its travel under a finger.
    private(set) var zoomStops = 0
    @ObservationIgnored private var zoomGlide: ZoomGlide?
    @ObservationIgnored private var zoomFollower: Task<Void, Never>?
    @ObservationIgnored private var zoomTouch = HeldTouch()
    /// Changes with every new instruction to the lens, so that word of an older one is not believed.
    @ObservationIgnored private var zoomTurn = 0
    /// True while the lens may not be quite where `zoom` says.
    @ObservationIgnored private var lensUnsettled = false
    /// How far the lens in use can zoom, so the screen never promises more.
    @ObservationIgnored private var zoomReach = ZoomGlide.range.upperBound
    @ObservationIgnored private var lastZoomStep: ContinuousClock.Instant?
    @ObservationIgnored private var ignoresZoomRepeats = false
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
    /// How long the finder is left alone before each question.
    private let questionPause: Duration
    @ObservationIgnored private var asking: Task<Void, Never>?
    /// Something was taken and stored since the camera opened, and since the last question was answered.
    /// Putting the camera away clears it, so no question meets somebody who has just opened it to take a picture.
    @ObservationIgnored private var storedThisOpening = false
    /// Until the microphone has been asked about, nobody can be said to have turned it off.
    @ObservationIgnored private var microphoneAnswered = false
    /// From the start of a camera swipe until it lands or is let go.
    @ObservationIgnored private var swiping = false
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
    /// A finger may still be on the shutter after an interruption ended its video. Its lift is swallowed.
    @ObservationIgnored private var liftIsStale = false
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

    private static let photoWaiting = "Your photo isn't saved yet. Keep HandMeDown open, and free up space if your phone is full."
    private static let movieWaiting = "Your video is safe and still saving. Free up space if your phone is full."

    /// The camera's own small screen has room for `message`. The banner that follows can say it in full.
    private func reportCaptureIssue(_ message: String, inFull: String? = nil) {
        let notice = inFull ?? message
        if wanted {
            if buttonIsDown { status = .failed(message) }
            else { fail(message) }
            visibleCaptureIssue = notice
        } else {
            // A quick return can cancel the pending stop before it sets .starting.
            if status == .saving { status = .ready }
            captureNotice = notice
        }
    }

    /// What a message warned about has been put right, so it is taken down unread.
    private func withdraw(_ notice: String) {
        if captureNotice == notice { captureNotice = nil }
        if visibleCaptureIssue == notice { visibleCaptureIssue = nil }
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
         flashCharge: Duration = .milliseconds(1800), questionPause: Duration = .seconds(1),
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
        self.questionPause = questionPause
        recallDateStamp()
        if let device = camera as? DeviceCamera {
            lamp = { await device.setLamp($0) }
            // Listed first so a recording is closed before the camera is restarted.
            interruptionObserver = device.observeInterruptions { [weak self] in
                Task { @MainActor [weak self] in await self?.cameraInterrupted() }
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

    // MARK: The video light

    /// Keeps the phone's lamp in step with the LIGHT key. Nothing waits for it, least of all the shutter.
    private func tendLamp() {
        // Facing you there is no lamp: the key lights the screen for a picture, as a flash does elsewhere.
        let lit = flashOn && camera.hasVideoLight && !isFront && wanted && running
        guard lit != lampAsked else { return }
        lampAsked = lit
        let previous = lampWork
        lampWork = Task { [weak self, lamp] in
            await previous?.value
            let done = await lamp(lit)
            // No lamp here, or the phone is too hot. The key must not glow for a light that is not there.
            if lit, !done, let self, self.lampAsked { self.flashOn = false }
        }
    }

    /// The light never outlasts what it was lit for.
    private func putLampOut() {
        if camera.hasVideoLight, flashOn { flashOn = false }
    }

    /// Asks for the light again after the microphone came or went. That rearranges the camera, which can put a lamp out.
    private func relightLamp() {
        lampAsked = false
        tendLamp()
    }

    /// The LIGHT key. While a video films you it has nothing to light, so it stays dark.
    func toggleLight() {
        if !flashOn, isFront, status == .recording { return }
        flashOn.toggle()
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

    /// Whether another camera can be picked up. Unlike `canSwipeCamera` this needs no live finder, so the
    /// row still moves while Camera access is off or a message is showing.
    var canBrowse: Bool {
        canSwipeCamera || (wanted && status.showsCameraError && !captureInProgress && !adjustingFocus)
    }

    /// A handoff that arrives during the drag must not change its neighbours.
    /// Once the shot is safe, swiping can dismiss its review just like another
    /// shutter press. A late review render must never cover the next finder.
    func beganCameraSwipe() {
        interaction &+= 1
        choseCamera = true
        swiping = true
        if canSwipeCamera { dismissReview() }
    }

    func prepareFinder(for target: CameraSpec) {
        guard canSwipeCamera, target.id != camera.id, finds.permits(target) else { return }
        incoming = (target, nil)
    }

    func cancelFinderPreparation() {
        incoming = nil
        swiping = false
    }

    /// The Lock Screen may already be showing a cached camera when the app
    /// answers. A switch, a countdown or a shutter press takes priority.
    @discardableResult func acceptLateHandoff(_ context: CaptureContext) -> Bool {
        guard status == .starting || status == .ready, !choseCamera, incoming == nil,
              frameCount == 0, !buttonIsDown, lastRelease == nil, !startingRecording,
              timerRemaining == nil, !isFront, zoom == 1, !flashOn, dateStampOn == dateStampAsFound else { return false }
        finds.install(context)
        settings.reload()
        recallDateStamp()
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
        let untouched = interaction == start
        // The date switch goes by when it was last moved, so nothing newer done here is undone.
        if let on = finds.returningDateStamp(context) { dateStampOn = on }
        guard untouched, !captureInProgress, incoming == nil,
              let id = finds.returningCamera(context) else { return }
        switchTo(id, pickedAt: context.pickedWhileLocked, publish: false)
    }

    private func switchTo(_ id: String, pickedAt: Date?, publish: Bool = true) {
        defer {
            incoming = nil
            swiping = false
        }
        guard status != .saving, status != .recording, !startingRecording, !buttonIsDown else { return }
        guard let selected = finds.resolve(id), finds.permits(selected) else { return }
        releaseWorkshopFocus()
        choseCamera = true
        // Fixed-lens bodies have no controls to undo another camera's zoom.
        let changing = camera.id != selected.id, hadLamp = camera.hasVideoLight
        if changing {
            resetZoom()
            putLampOut()
        }
        let hadWide = camera.takesItAllIn
        camera = selected
        if hadWide != selected.takesItAllIn { changeLens() }
        if changing, hadLamp != selected.hasVideoLight {
            // Swiping past a lamp never lights it, and never costs the other cameras their flash.
            if hadLamp { flashOn = flashBesideLamp }
            else {
                flashBesideLamp = flashOn
                flashOn = false
            }
        }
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

    /// The camera's own queue keeps this ahead of any shot that follows it.
    private func changeLens() {
        let wide = camera.takesItAllIn
        Task {
            await hardware.setWide(wide)
            guard camera.takesItAllIn == wide else { return }
            finderSample = nil
            zoomReach = await hardware.zoomReach
            supportsRAW = await hardware.supportsRAW
        }
    }

    /// Moves along the drawer by `offset` cameras, wrapping at the ends.
    func step(_ offset: Int) {
        select(finds.camera(after: camera.id, by: offset).id)
    }

    /// Switches between the camera facing away and the one facing you.
    func flipCamera() async {
        guard canSwipeCamera else { return }
        haltZoom()
        // Don't wait here for a slowing lens to stop: by the time it answered, the other would be in its place.
        endGlide()
        putLampOut()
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
            // LIGHT pressed while the lenses changed over means the side now in use.
            tendLamp()
            // The other lens starts from where this one was, whatever a finger did meanwhile.
            let left = await (hardware as? DeviceCamera)?.zoomLeftBehind()
            zoomReach = await hardware.zoomReach
            endGlide()
            let start = ZoomGlide.rest(ZoomGlide.clamp(lensUnsettled ? left ?? zoom : zoom, to: zoomReach), reach: zoomReach)
            if start != zoomFactor { zoomFactor = start }
            // Cleared before the wait, so a zoom button pressed during it keeps its own claim on the lens.
            lensUnsettled = false
            await hardware.setZoom(start)
            supportsRAW = await hardware.supportsRAW
        } catch {
            // The old lens is still in use, and may have come to rest somewhere new.
            if zoomGlide == nil { settleLens() }
            // A delayed lens error must not replace .recording or .saving.
            guard startedIn == session, status == .ready, canSwipeCamera else { return }
            fail("Camera error")
        }
    }

    // MARK: Zoom

    /// Whether the hands are busy with a picture, a video or the lens. Work that would hold up the finder waits.
    var handsFull: Bool { captureInProgress || zoomGlide != nil }

    /// A zoom button went down. The lens starts at once and keeps going until the button comes up or it can go no further.
    func zoomPressed(_ way: ZoomGlide.Way) {
        zoomTouch.down()
        guard wanted, running else { return }
        let glide = ZoomGlide(from: zoomFactor, way: way, filming: status == .recording, reach: zoomReach)
        guard glide.hasRoom else { zoomStops &+= 1; return }
        endGlide()
        dismissReview()
        interaction &+= 1
        finderSample = nil
        zoomGlide = glide
        lensUnsettled = true
        zoomMoves &+= 1
        (hardware as? DeviceCamera)?.moveLens(to: glide.end, rate: glide.rate)
        let turn = zoomTurn
        zoomFollower = Task { [weak self] in
            while true {
                do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
                guard await self?.followGlide(turn) == true else { return }
            }
        }
    }

    /// The button came up. A quick press was a tap, worth one step; after a longer one the lens stops where it is.
    func zoomReleased() {
        zoomTouch.up()
        guard let glide = zoomGlide else { return }
        if glide.isTap(at: .now) { moveZoom(to: ZoomGlide.step(from: glide.start, glide.way, reach: zoomReach)) }
        else { haltZoom() }
    }

    /// The button's own tap. It counts only if no press was seen first, as when VoiceOver works it. Says whether it did.
    @discardableResult func zoomTapped(_ way: ZoomGlide.Way) -> Bool {
        guard !zoomTouch.answers() else { return false }
        guard wanted, running else { return true }
        let target = ZoomGlide.step(from: zoomFactor, way, reach: zoomReach)
        if target == zoomFactor { zoomStops &+= 1 } else { moveZoom(to: target) }
        return true
    }

    private func moveZoom(to wanted: CGFloat) {
        let target = ZoomGlide.clamp(wanted, to: zoomReach)
        guard target != zoomFactor || lensUnsettled else { return }
        endGlide()
        showZoom(target)
        zoomMoves &+= 1
        lensUnsettled = false
        sendLens(to: target, rate: ZoomGlide.stepRate(filming: status == .recording))
    }

    /// No zoom, at once: for a camera just picked up.
    private func resetZoom() {
        guard zoomFactor != 1 || lensUnsettled else { return }
        endGlide()
        showZoom(1)
        lensUnsettled = false
        sendLens(to: 1, rate: nil)
    }

    private func endGlide() {
        zoomFollower?.cancel()
        zoomFollower = nil
        zoomGlide = nil
        zoomTurn &+= 1
    }

    private func showZoom(_ zoom: CGFloat) {
        dismissReview()
        interaction &+= 1
        finderSample = nil
        zoomFactor = zoom
    }

    private func sendLens(to zoom: CGFloat, rate: Double?) {
        if let device = hardware as? DeviceCamera { device.moveLens(to: zoom, rate: rate); return }
        let hardware = hardware
        Task { await hardware.setZoom(zoom) }
    }

    /// Stops a held zoom where the lens is, then shows where that turned out to be.
    private func haltZoom() {
        guard let glide = zoomGlide else { return }
        endGlide()
        guard let device = hardware as? DeviceCamera else {
            let zoom = ZoomGlide.rest(glide.position(at: .now), reach: zoomReach)
            showZoom(zoom)
            lensUnsettled = false
            sendLens(to: zoom, rate: nil)
            return
        }
        device.easeLens()
        settleLens()
    }

    /// Waits for a slowing lens to stop, then shows where. Any newer instruction to the lens ends the wait.
    private func settleLens() {
        guard lensUnsettled, let device = hardware as? DeviceCamera else { return }
        let turn = zoomTurn
        zoomFollower = Task { [weak self] in
            guard let found = await device.settledLens(), let self, turn == self.zoomTurn else { return }
            let zoom = ZoomGlide.rest(found, reach: self.zoomReach)
            if zoom != found { device.moveLens(to: zoom, rate: nil) }
            // A picture being looked at is not put away for a last hair's breadth.
            self.zoomFactor = zoom
            self.lensUnsettled = false
        }
    }

    /// Keeps the number on the screen in step with a held zoom. False once there is nothing left to follow.
    private func followGlide(_ turn: Int) async -> Bool {
        guard turn == zoomTurn, let glide = zoomGlide else { return false }
        let zoom: CGFloat, arrived: Bool
        if let device = hardware as? DeviceCamera {
            guard let lens = await device.lensPosition() else { return turn == zoomTurn }
            zoom = ZoomGlide.clamp(lens.zoom, to: zoomReach)
            // A lens with less travel than most stops short of the end.
            arrived = glide.isAtEnd(zoom) || (!lens.moving && zoom != glide.start)
        } else {
            zoom = glide.position(at: .now)
            arrived = glide.isAtEnd(zoom)
            await hardware.setZoom(zoom)
        }
        guard turn == zoomTurn else { return false }
        // Until it is plainly a hold, the screen waits to show the whole step at once.
        guard arrived || !glide.isTap(at: .now) else { return true }
        if arrived || !ZoomGlide.showsAlike(zoom, zoomFactor) {
            showZoom(arrived && glide.isAtEnd(zoom) ? glide.end : zoom)
            zoomMoves &+= 1
        }
        guard arrived else { return true }
        zoomStops &+= 1
        lensUnsettled = false
        endGlide()
        return false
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
        if !waitingMovies.isEmpty { Task { await checkWaitingMovie() } }
        await reconcile()
    }

    /// The camera screen has gone: stop the camera, but only after any picture or video being taken is safely stored.
    func disappear() async {
        defer { applyPendingBag() }
        if let visibleCaptureIssue { captureNotice = visibleCaptureIssue }
        wanted = false
        needsFreshPress = false
        dismissReview()
        haltZoom()
        putLampOut()
        zoomTouch = HeldTouch()
        releaseWorkshopFocus()
        session += 1
        storedThisOpening = false
        finderSample = nil
        incoming = nil
        swiping = false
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
        if source != .hardware { liftIsStale = false }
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
    func hinged(_ has: Bool) {
        Task { await hardware.hinged(has) }
    }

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

    /// The phone took the camera away. Finish any video first. If another app is sharing the screen the
    /// finder would stay frozen, so say what brings it back. `cameraCameBack` clears it.
    func cameraInterrupted() async {
        haltZoom()
        putLampOut()
        ignoresZoomRepeats = lastZoomStep != nil
        await recordingInterrupted()
        await lifecycle?.value
        await save?.value
        guard await hardware.needsFullScreen, wanted, status != .permissionNeeded,
              status != .saving, status != .recording, !startingRecording else { return }
        if let visibleCaptureIssue { captureNotice = visibleCaptureIssue }
        timerRemaining = nil
        running = false
        status = .failed(Self.fullScreenNeeded)
    }

    private static let fullScreenNeeded = "Make HandMeDown full screen"

    /// Why the camera is not there, in words for its own screen.
    private func cameraTrouble() async -> String {
        await hardware.needsFullScreen ? Self.fullScreenNeeded : "Camera error"
    }

    /// A camera that lost its session, or never got it, may still be asked for. Leaving lets go of it too.
    private var needsStop: Bool {
        if case .failed = status { return true }
        return false
    }

    private func restart() async {
        await save?.value
        for delay in [Duration.zero, .milliseconds(300), .milliseconds(900)] {
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard wanted, running, status != .recording, !startingRecording else { return }
            // Does nothing if the session is already running.
            if (try? await hardware.start()) != nil { return }
        }
        let trouble = await cameraTrouble()
        // A shot may have restarted it in the meantime. Its own result stands.
        guard wanted, running, status != .saving, status != .recording, !startingRecording else { return }
        running = false
        status = .failed(trouble)
    }

    private func applyWanted() async {
        if wanted, !running {
            var access = await hardware.access()
            if access == .undetermined { access = await hardware.requestAccess() }
            guard wanted else { return }
            guard access == .allowed else { status = .permissionNeeded; return }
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
                    await hardware.setWide(camera.takesItAllIn)
                    try await hardware.start()
                    break
                } catch {
                    Self.captureLog.error("Start failed, attempt \(index + 1): \((error as NSError).domain, privacy: .public) \((error as NSError).code)")
                    guard wanted, session == opening else { return }
                    if index + 1 == delays.count {
                        let trouble = await cameraTrouble()
                        guard wanted, session == opening else { return }
                        status = .failed(trouble)
                        return
                    }
                }
            }
            running = true
            supportsRAW = await hardware.supportsRAW
            isFront = await hardware.isFront
            zoomReach = await hardware.zoomReach
            startLiveViewOnce()
            status = .ready
            tendLamp()
            askTheRest()
#if DEBUG
            if defaults.bool(forKey: "showRecording") { status = .recording; recordingSince = .now }   // `-showRecording YES`, for screenshots
#endif
        } else if !wanted, running || needsStop {
            await save?.value
            // Closed again while the shot was saving: keep the camera going.
            guard !wanted else { return }
            await hardware.stop()
            running = false
            status = .starting
        } else if wanted {
            // Closed and opened again before the camera stopped. The questions may have given up in between.
            askTheRest()
        }
    }

    /// The microphone and the location are asked for over the live finder, each in a quiet moment after a picture
    /// or a video from this opening is safely stored. Somebody lining up their first picture is quiet too, and must not be interrupted.
    private func askTheRest() {
        guard asking == nil, !lockedCapture else { return }
        asking = Task { [weak self, hardware] in
            for question in CameraQuestion.allCases {
                if await !hardware.isAnswered(question) {
                    guard await self?.comesToRest() == true else { break }
                    await hardware.ask(question)
                    self?.storedThisOpening = false
                }
                if question == .microphone { self?.microphoneAnswered = true }
            }
            self?.asking = nil
        }
    }

    private var atRest: Bool {
        wanted && running && status == .ready && !captureInProgress && incoming == nil && !swiping
    }

    /// Waits for something new to be stored, and then a whole pause in which nothing is taken or touched.
    /// False once the camera has been put away.
    private func comesToRest() async -> Bool {
        while wanted {
            let wasAtRest = atRest, before = interaction
            do { try await Task.sleep(for: questionPause) } catch { return false }
            if wasAtRest, atRest, interaction == before, storedThisOpening { return true }
        }
        return false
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

    /// Held in memory only, so stop before the phone has to close the app for it. False if it was not kept.
    private func keep(_ picture: Unsaved) -> Bool {
        guard unsaved.reduce(picture.bytes, { $0 + $1.bytes }) <= 200_000_000 else { return false }
        unsaved.append(picture)
        guard retry == nil else { return true }
        retry = Task { [weak self] in
            var waits = [15, 5, 2]
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(waits.popLast() ?? 30))
                guard let self, self.retrying || !self.unsaved.isEmpty else { break }
                await self.saveUnsaved()
            }
            self?.retry = nil
        }
        return true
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
        if unsaved.isEmpty { withdraw(Self.photoWaiting) }
    }

    /// Finished videos that could not be filed yet. The library files each once there is room.
    @ObservationIgnored private var waitingMovies: Set<URL> = []
    @ObservationIgnored private var filing: Task<Void, Never>?

    /// Keeps trying wherever the photographer goes next, the open drawer included.
    private func fileLater(_ url: URL) {
        waitingMovies.insert(url)
        filing?.cancel()
        filing = Task { [weak self] in
            var waits = [15, 5, 2]
            while true {
                do { try await Task.sleep(for: .seconds(waits.popLast() ?? 30)) } catch { return }
                guard let self, !self.waitingMovies.isEmpty else { return }
                // Reading the clip back can wait until nothing is being taken.
                if !self.captureInProgress { await self.checkWaitingMovie() }
            }
        }
    }

    private func checkWaitingMovie() async {
        guard !waitingMovies.isEmpty else { return }
        await library.recoverMovies()
        for url in waitingMovies {
            guard await !library.hasStagedMovie(at: url) else { continue }
            waitingMovies.remove(url)
        }
        if waitingMovies.isEmpty { withdraw(Self.movieWaiting) }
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

    private func liveJob(_ frame: CameraFrame) -> LiveRenderer.Job? {
        guard wanted, running else { return nil }
        // A quick second press can interrupt replay before a new frame is drawn.
        // Keep a fresh sensor sample without rendering over the previous print.
        if status == .reviewing {
            if movieReview == nil, !startingRecording { finderSample = (frame, .now) }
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
                                                       balanceBacklight: true, film: SceneLight.engine),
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
            guard await recorder.append(picture, at: frame.time, to: url) else {
                // Nothing more can be written, usually because the phone is full. Stop now, so nobody goes on
                // filming what is not kept. Not awaited: the end of a video waits for this frame.
                Task { [weak self] in
                    guard let self, self.recordingURL == url else { return }
                    await self.recordingInterrupted()
                }
                return
            }
            // The screen can't be a flash for a whole video, so the key stops promising it. Not before now:
            // with nothing filmed yet, letting go still takes a picture, and that needs its flash.
            if isFront, status == .recording, url == recordingURL { putLampOut() }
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
        if status == .ready, !startingRecording {
            finderSample = (frame, .now)
        }
        lcdImage = CIImage(cgImage: picture)
    }

    /// How long a finder's last frame is taken to be what the photographer was looking at.
    static let finderKept: Duration = .seconds(2)

    private func takeMeterReading(flash: Bool) -> Task<FinderLight?, Never>? {
        defer { finderSample = nil }
        guard !flash else { return nil }
        // The last frame drawn is what is being looked at, even if the finder has stuttered since.
        let age = finderSample.map { $0.shown.duration(to: .now) }
        let sample = age.flatMap { $0 < Self.finderKept ? finderSample : nil }
        let missed = age.map { "finder frame was \($0) old" } ?? "no finder frame yet"
        if sample == nil { Self.captureLog.notice("Photo without a finder reading: \(missed, privacy: .public)") }
        return Task.detached(priority: .userInitiated) { FinderLight.forCapture(sample?.frame.image, missed: missed) }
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
        if source == .touch { liftIsStale = false }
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
        buttonIsDown || liftIsStale || (lastRelease.map { Date().timeIntervalSince($0) < 0.5 } ?? false)
    }

    /// Whether a tap on the shutter counts. One that ends a press already seen does not, and settles any lift
    /// still owed after an interruption, so a lift that never came costs one tap and no more.
    func takesShutterTap() -> Bool {
        guard shutterPressIsBeingHandled else { return true }
        liftIsStale = false
        return false
    }

    /// The shutter came back up: take the picture, or finish the video.
    func shutterUp(from source: ShutterSource = .touch) async {
        if source == .touch, liftIsStale {
            liftIsStale = false
            lastRelease = .now
            return
        }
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
        if status == .recording, latched {
            // VoiceOver's double-tap comes here without a press first. It ends the video, as a press would.
            await endRecording(allowStill: false)
            return
        }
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
        let opening = session
        status = .saving
        // A lamp is already lighting the picture. Facing you it can't, and the screen is the flash as usual.
        let flash = flashOn && camera.hasFlash && !(camera.hasVideoLight && !isFront), stamp = dateStampOn && camera.hasDateStamp, cameraID = camera.id
        let workshopData = camera.workshopRevision?.data
        let reading = takeMeterReading(flash: flash)
        var saved: PhotoRecord?
        var failure: String?, inFull: String?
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
                let light = original.flashFired ? nil : await reading?.value
                let store: @Sendable () async throws -> PhotoRecord = {
                    try await library.add(original: original.data, fileExtension: original.fileExtension,
                                          capturedAt: taken, cameraID: cameraID,
                                          flashFired: original.flashFired, dateStampOn: stamp, edits: edits,
                                          coordinate: coordinate, finderLight: light, workshopData: workshopData)
                }
                do { saved = try await store() } catch {
                    // The moment is gone but the picture isn't. Keep it and try again.
                    let kept = keep(Unsaved(cameraID: cameraID, bytes: original.data.count, store: store))
                    Self.captureLog.error("Still storage failed: \((error as NSError).domain, privacy: .public) \((error as NSError).code)")
                    failure = kept ? "Photo not saved yet" : "Photo not saved"
                    inFull = kept ? Self.photoWaiting : "That photo didn't save. Free up some space and take it again."
                }
            } catch {
                Self.captureLog.error("Still capture failed: \((error as NSError).domain, privacy: .public) \((error as NSError).code)")
                failure = await cameraTrouble()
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
            reportCaptureIssue(failure ?? "Camera error", inFull: inFull)
            return
        }
        Task(priority: .utility) { [library] in
            try? await library.numberPrint(record.id)
            // Storage is working again.
            await self.saveUnsaved()
        }
        frameCount += 1
        if session == opening { storedThisOpening = true }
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
        // The release might never arrive, so the press ends here. For a finger,
        // VoiceOver's double tap and hold included, swallow the lift when it comes
        // so the Button's separate tap action can't turn the interrupted recording
        // into a still. A video started by name has no press, so nothing is owed.
        if pressedBy == .touch { liftIsStale = true }
        pressedBy = nil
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
        // The last frame is kept: a press let go before the video began still takes a photo.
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
            reportCaptureIssue("Video didn't start", inFull: "That video didn't start. Your phone may be full.")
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
            // One turn for the whole clip, however the phone is moved while it films.
            try await recorder.start(url: url, turns: hardware.finderPose().filmTurns)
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
        relightLamp()
    }

    private enum RecordingResult {
        case saved(RecordedMovie, cut: Bool), noFrames, encoderFailed, storageFailed, staged
    }

    private func endRecording(allowStill: Bool = true, interrupted: Bool = false) async {
        guard status == .recording else { return }
        latched = false
        // A video ended by putting the camera away belongs to no opening.
        let startedIn: Int? = wanted ? session : nil
        // And up to the moment before the stop chime.
        soundWindow.withLock { $0?.until = CMClockGetTime(CMClockGetHostTimeClock()) }
        status = .saving
        let capturedAt = recordingSince ?? .now
        let ran = Date().timeIntervalSince(capturedAt)
        recordingSince = nil
        // A press this short may yet turn out to be a picture, and still want its light.
        if !allowStill || interrupted || ran > 1.5 { putLampOut() }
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
        var cut = false
        do {
            movie = try await recorder.finish()
        } catch MovieError.partial {
            // The writer gave up, but what it had already written in finished pieces may well open.
            guard let url = recordingURL else { return .encoderFailed }
            guard let length = await MovieWriter.length(ofMovieAt: url) else {
                // Not judged on one look. With no length the library only lets go of it, and looks again later.
                try? await library.finishMovie(at: url, duration: 0)
                return .encoderFailed
            }
            movie = RecordedMovie(duration: length, hasAudio: true)
            cut = true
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
            return .saved(movie, cut: cut)
        } catch {
            guard await library.hasStagedMovie(at: url) else { return .storageFailed }
            fileLater(url)
            return .staged
        }
    }

    private func didFinishRecording(_ stored: RecordingResult, ran: TimeInterval, allowStill: Bool, startedIn: Int?,
                                    interrupted: Bool) async {
        if case .noFrames = stored, ran <= 1.5, !interrupted, allowStill, flashOn, camera.hasVideoLight, !isFront {
            // This press becomes a picture, lit by the lamp and not a flash, so be sure the lamp is back.
            // The clip still counts as being saved until then, so leaving the camera waits for it.
            relightLamp()
            await lampWork?.value
        }
        save = nil
        soundWindow.withLock { $0 = nil }
        recordingURL = nil
        if case .noFrames = stored, ran <= 1.5, !interrupted {} else { putLampOut() }
        switch stored {
        case .noFrames where ran <= 1.5 && !interrupted:
            // A slow, careful press: held just long enough to start a video, let go before there was one.
            // Whoever pressed wanted a picture, and gets it.
            status = .ready
            if allowStill, session == startedIn { await shutter() }
        case .encoderFailed, .noFrames:
            reportCaptureIssue("Video lost")
        case .saved(let movie, let cut):
            frameCount += 1
            clipsSaved += 1
            if session == startedIn { storedThisOpening = true }
            // The pack cameras' take counters include saved clips.
            if PackCamera(rawValue: recordingCamera) != nil { exposures[recordingCamera, default: 0] += 1 }
            status = .ready
            // Very short clips can fall entirely inside the muted start chime.
            if cut {
                reportCaptureIssue("Shorter clip saved", inFull: "Only the first part of that video was saved. Your phone may be full.")
            } else if interrupted {
                reportCaptureIssue("Interrupted. Shorter clip saved.")
            } else if !saidNoSound, !movie.hasAudio, !micStarted || movie.duration >= 1.5 {
                if micStarted || microphoneAnswered || lockedCapture {
                    saidNoSound = true
                    reportCaptureIssue(micStarted ? "Video saved without sound" : "No sound: mic is off")
                } else {
                    // Filmed before the question was put. If the answer is no, the next video says so.
                    reportCaptureIssue("Saved without sound this time")
                }
            }
        case .staged:
            reportCaptureIssue("Video safe. Still saving.", inFull: Self.movieWaiting)
        case .storageFailed:
            reportCaptureIssue("Video not saved", inFull: "That video didn't save. Your phone may be full.")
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
            let turns = await MovieWriter.turns(ofMovieAt: url)
            guard reviews == mine, status == .reviewing, wanted else { return }
            movieReview = MovieReview(id: mine, url: url, turns: turns)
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
            let prepared = LookRenderer.apply(edits, to: look.lens(original, request), balanceBacklight: request.balanceBacklight)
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
