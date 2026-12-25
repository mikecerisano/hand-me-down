@preconcurrency import AVFoundation
import Combine
import Photos
import CoreImage
import Foundation

enum DeviceCameraError: Error { case noCamera, cannotConfigure, noData }

/// The real camera: the wide camera on either face of the phone, RAW when the phone offers it, and the microphone for video.
final class DeviceCamera: NSObject, CameraCapturing, @unchecked Sendable {
    let frames: AsyncStream<CameraFrame>
    private let frameContinuation: AsyncStream<CameraFrame>.Continuation
    let audio: AsyncStream<AudioChunk>
    private let audioContinuation: AsyncStream<AudioChunk>.Continuation

    // Everything below is touched only on `queue`.
    private let queue = DispatchQueue(label: "app.snapshotdrawer.camera")
    private let session = AVCaptureSession()
    private let photoOutput = AVCapturePhotoOutput()
    private let videoOutput = AVCaptureVideoDataOutput()
    private var device: AVCaptureDevice?
    private var videoInput: AVCaptureDeviceInput?
    private var audioInput: AVCaptureDeviceInput?
    private let audioOutput = AVCaptureAudioDataOutput()
    private let soundQueue = DispatchQueue(label: "app.snapshotdrawer.sound")
    private var front = false
    /// The camera in hand wants the widest lens. The front has only the one.
    private var wide = false
    private var configured = false
    private var sessionRequested = false
    /// Whether the last interruption came from another app sharing the screen.
    private var crowded = false
    /// Where the lens was as the last change of side began.
    private var zoomLeft: CGFloat?
    private var inFlight: [Int64: PhotoDelegate] = [:]

    /// Rotation that makes the picture upright in the landscape the phone is held in.
    private let rotationAngle: CGFloat
    /// Set on an iPad, which is held every way up. Nil leaves the fixed turn above.
    private var turn: ScreenTurn?

    /// Set on a phone that does not fold, whose front lens is mounted the other way up from the Duo's.
    private var hingeless = false

    func hinged(_ has: Bool) async {
        _ = try? await onQueue {
            guard self.hingeless == has else { return }
            self.hingeless = !has
            if self.configured { self.orientConnections() }
        }
    }

    func turned(to orientation: ScreenTurn) async {
        _ = try? await onQueue {
            self.turn = orientation
            if self.configured { self.orientConnections() }
        }
    }

    private let workshopCapture: Bool
    private let followsHorizon: Bool
    private var coordinator: AVCaptureDevice.RotationCoordinator?
    private var horizonObservation: NSKeyValueObservation?
    private var horizonTurn: CGFloat?

    init(rotationAngle: CGFloat = 0, workshopCapture: Bool = false, followsHorizon: Bool = false) {
        self.followsHorizon = workshopCapture && followsHorizon
        self.workshopCapture = workshopCapture
        self.rotationAngle = rotationAngle
        (frames, frameContinuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
        (audio, audioContinuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(64))
    }

    var isFront: Bool {
        get async { (try? await onQueue { self.front }) ?? false }
    }

    func setFront(_ wanted: Bool) async throws {
        try await onQueue {
            self.zoomLeft = self.device?.videoZoomFactor
            guard self.configured, wanted != self.front else { return }
            guard let camera = Self.lens(front: wanted, wide: self.wide) else { throw DeviceCameraError.noCamera }
            try self.use(camera)
            self.front = wanted
            self.orientConnections()
        }
    }

    func setWide(_ wanted: Bool) async {
        _ = try? await onQueue {
            guard wanted != self.wide else { return }
            self.wide = wanted
            // Before the session is made there is nothing to change, and the front has only one lens.
            guard self.configured, !self.front, let camera = Self.lens(front: false, wide: wanted),
                  camera.uniqueID != self.device?.uniqueID else { return }
            // If it cannot be had, the lens already in use goes on working.
            try self.use(camera)
            self.orientConnections()
        }
    }

    private static func lens(front: Bool, wide: Bool) -> AVCaptureDevice? {
        if wide, !front, let widest = AVCaptureDevice.default(.builtInUltraWideCamera, for: .video, position: .back) { return widest }
        return AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: front ? .front : .back)
    }

    /// Called only on the camera's queue.
    private func use(_ camera: AVCaptureDevice) throws {
        let input = try AVCaptureDeviceInput(device: camera)
        lampOut()
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        if let old = videoInput { session.removeInput(old) }
        guard session.canAddInput(input) else {
            // Put the old camera back rather than leave the session with none.
            if let old = videoInput, session.canAddInput(old) { session.addInput(old) }
            throw DeviceCameraError.cannotConfigure
        }
        session.addInput(input)
        // A change of lens can quietly switch these off again.
        if photoOutput.isZeroShutterLagSupported { photoOutput.isZeroShutterLagEnabled = true }
        if photoOutput.isResponsiveCaptureSupported { photoOutput.isResponsiveCaptureEnabled = true }
        videoInput = input
        device = camera
    }

    func setSteady(_ on: Bool) async {
        _ = try? await onQueue {
            guard let live = self.videoOutput.connection(with: .video), live.isVideoStabilizationSupported, let format = self.device?.activeFormat else {
                print("steady: this camera cannot steady its live picture")
                return
            }
            // The kind made for a picture that is watched while it is recorded: it adds no delay to the
            // finder. Failing that, the plain kind.
            let kinds: [AVCaptureVideoStabilizationMode] = [.previewOptimized, .standard]
            let wanted = on ? kinds.first { format.isVideoStabilizationModeSupported($0) } ?? .off : .off
            guard live.preferredVideoStabilizationMode != wanted else { return }
            live.preferredVideoStabilizationMode = wanted
            print("steady: asked for \(wanted.rawValue), got \(live.activeVideoStabilizationMode.rawValue)")
        }
    }

    func startAudio() async -> Bool {
        // Never ask here: a question appearing while the shutter is held freezes the shot. It is asked over the live finder.
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { return false }
        return (try? await onQueue {
            guard self.audioInput == nil, let microphone = AVCaptureDevice.default(for: .audio) else { return self.audioInput != nil }
            // Finish the one-time playback category setup before capture configures the microphone.
            _ = FeedbackAudioSession.configureAmbient
            let input = try AVCaptureDeviceInput(device: microphone)
            self.session.beginConfiguration()
            defer { self.session.commitConfiguration() }
            guard self.session.canAddInput(input) else { return false }
            self.session.addInput(input)
            if !self.session.outputs.contains(self.audioOutput) {
                guard self.session.canAddOutput(self.audioOutput) else {
                    self.session.removeInput(input)
                    return false
                }
                self.audioOutput.setSampleBufferDelegate(self, queue: self.soundQueue)
                self.session.addOutput(self.audioOutput)
            }
            self.audioInput = input
            return true
        }) ?? false
    }

    /// Lets go of the microphone, so the phone's recording indicator goes out between videos.
    func stopAudio() async {
        try? await onQueue {
            guard let input = self.audioInput else { return }
            self.session.beginConfiguration()
            self.session.removeInput(input)
            self.session.removeOutput(self.audioOutput)
            self.session.commitConfiguration()
            self.audioInput = nil
        }
    }

    func access() async -> CameraAccess {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: .allowed
        case .notDetermined: .undetermined
        default: .denied
        }
    }

    func requestAccess() async -> CameraAccess {
        await AVCaptureDevice.requestAccess(for: .video) ? .allowed : .denied
    }

    func isAnswered(_ question: CameraQuestion) async -> Bool {
        #if LOCKSCREEN
        return true
        #else
        switch question {
        case .microphone: return AVCaptureDevice.authorizationStatus(for: .audio) != .notDetermined
        case .location: return await MainActor.run { PrintLocation.shared.answered }
        }
        #endif
    }

    func ask(_ question: CameraQuestion) async {
        // The camera on the lock screen may not put questions to anyone: they are asked in the app.
        // Photos is asked for when a print is first saved there, not before the first picture.
        #if !LOCKSCREEN
        switch question {
        case .microphone:
            guard AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined else { return }
            _ = await AVCaptureDevice.requestAccess(for: .audio)
        case .location:
            await MainActor.run { PrintLocation.shared.request() }
        }
        #endif
    }

    func start() async throws {
        try await onQueue {
            try self.configureIfNeeded()
            try self.ensureRunning()
            self.sessionRequested = true
        }
    }

    // Called only on the capture queue. Media services may have stopped
    // an otherwise configured session while the app stayed foregrounded.
    private func ensureRunning() throws {
        guard configured, !session.isInterrupted else { throw DeviceCameraError.cannotConfigure }
        if !session.isRunning { session.startRunning() }
        guard session.isRunning else { throw DeviceCameraError.cannotConfigure }
        orientConnections()
    }

    /// Camera Control and Workshop can have separate sessions. Only stop a
    /// recording for an interruption of the session that is actually filming.
    func observeInterruptions(_ handler: @escaping @Sendable () -> Void) -> AnyCancellable {
        let center = NotificationCenter.default
        return center.publisher(for: AVCaptureSession.wasInterruptedNotification, object: session)
            .merge(with: center.publisher(for: AVCaptureSession.runtimeErrorNotification, object: session))
            .sink { [weak self] note in
                if note.name == AVCaptureSession.wasInterruptedNotification {
                    let reason = note.userInfo?[AVCaptureSessionInterruptionReasonKey] as? Int
                    let crowded = reason == AVCaptureSession.InterruptionReason.videoDeviceNotAvailableWithMultipleForegroundApps.rawValue
                    self?.queue.async { [weak self] in self?.crowded = crowded }
                }
                handler()
            }
    }

    var needsFullScreen: Bool {
        get async { (try? await onQueue { self.crowded && self.session.isInterrupted }) ?? false }
    }

    func observeResumption(_ handler: @escaping @Sendable () -> Void) -> AnyCancellable {
        let center = NotificationCenter.default
        // A media services reset stops the session without ever "ending" an interruption.
        return center.publisher(for: AVCaptureSession.interruptionEndedNotification, object: session)
            .merge(with: center.publisher(for: AVCaptureSession.runtimeErrorNotification, object: session))
            .sink { _ in handler() }
    }

    func prepareForMovie() async throws {
        try await onQueue {
            guard self.sessionRequested, !self.session.isInterrupted else { throw DeviceCameraError.cannotConfigure }
            if !self.session.isRunning { try self.ensureRunning() }
        }
    }

    func stop() async {
        try? await onQueue {
            self.sessionRequested = false
            self.lampOut()
            self.horizonObservation = nil
            self.coordinator = nil
            self.horizonTurn = nil
            // An interrupted session is not running, but starts itself again afterwards unless it is told to stop.
            if self.session.isRunning || self.session.isInterrupted { self.session.stopRunning() }
        }
    }

    var needsHoldingStill: Bool {
        get async { (try? await onQueue { self.isDim }) ?? false }
    }

    var supportsRAW: Bool {
        get async { (try? await onQueue { self.bayerRAWFormat != nil }) ?? false }
    }

    var canFlash: Bool {
        get async { (try? await onQueue { self.photoOutput.supportedFlashModes.contains(.on) }) ?? false }
    }

    func releaseFocus() async {
        _ = try? await onQueue {
            guard let lens = self.device, lens.focusMode == .locked, lens.isFocusModeSupported(.continuousAutoFocus) else { return }
            try lens.lockForConfiguration()
            defer { lens.unlockForConfiguration() }
            lens.focusMode = .continuousAutoFocus
        }
    }

    func toggleFocusLock() async throws -> Bool {
        try await onQueue {
            guard let lens = self.device else { throw DeviceCameraError.noCamera }
            let locking = lens.focusMode != .locked
            let next: AVCaptureDevice.FocusMode = locking ? .locked : .continuousAutoFocus
            guard lens.isFocusModeSupported(next) else { throw DeviceCameraError.cannotConfigure }
            try lens.lockForConfiguration()
            defer { lens.unlockForConfiguration() }
            lens.focusMode = next
            return locking
        }
    }

    var zoomReach: CGFloat {
        get async { (try? await onQueue { min(4, self.device?.maxAvailableVideoZoomFactor ?? 4) }) ?? 4 }
    }

    /// Where the lens was as `setFront` was last asked for, even if it was still moving.
    func zoomLeftBehind() async -> CGFloat? {
        try? await onQueue { self.zoomLeft }
    }

    func setZoom(_ factor: CGFloat) async {
        _ = try? await applyZoom(factor)
    }

    func applyZoom(_ factor: CGFloat) async throws -> CGFloat {
        try await onQueue {
            guard let device = self.device else { throw DeviceCameraError.noCamera }
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            let minimum = max(1, device.minAvailableVideoZoomFactor)
            let limit = min(4, device.maxAvailableVideoZoomFactor)
            device.videoZoomFactor = min(limit, max(minimum, factor))
            return device.videoZoomFactor
        }
    }

    /// Lights the phone's lamp to film by, or puts it out. False if there is no lamp on this side, or the
    /// phone is too hot to light it.
    func setLamp(_ on: Bool) async -> Bool {
        (try? await onQueue {
            guard on else { self.lampOut(); return true }
            guard self.sessionRequested, self.session.isRunning, !self.front, let device = self.device,
                  device.hasTorch, device.isTorchAvailable, device.isTorchModeSupported(.on) else { return false }
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            // Enough for a room, short of the glare and heat of full power.
            try device.setTorchModeOn(level: 0.6)
            return true
        }) ?? false
    }

    /// Called only on the camera's queue.
    private func lampOut() {
        guard let device, device.hasTorch, device.torchMode != .off, (try? device.lockForConfiguration()) != nil else { return }
        device.torchMode = .off
        device.unlockForConfiguration()
    }

    // These three only join the camera's queue, so a press, a lift and a shutter keep the order they came in.

    /// Runs the lens to `factor`, doubling or halving `rate` times a second. With no rate it goes straight there.
    func moveLens(to factor: CGFloat, rate: Double?) {
        queue.async {
            guard let device = self.device, (try? device.lockForConfiguration()) != nil else { return }
            defer { device.unlockForConfiguration() }
            let minimum = max(1, device.minAvailableVideoZoomFactor)
            let target = min(min(4, device.maxAvailableVideoZoomFactor), max(minimum, factor))
            if let rate {
                device.ramp(toVideoZoomFactor: target, withRate: Float(rate))
            } else {
                // Setting it also ends any move under way.
                device.videoZoomFactor = target
            }
        }
    }

    /// Lets a moving lens slow to a stop where it is.
    func easeLens() {
        queue.async {
            guard let device = self.device, device.isRampingVideoZoom,
                  (try? device.lockForConfiguration()) != nil else { return }
            defer { device.unlockForConfiguration() }
            device.cancelVideoZoomRamp()
        }
    }

    struct LensPosition: Sendable {
        let zoom: CGFloat
        let moving: Bool
    }

    /// Where the lens is now. Nil if there is no lens to ask.
    func lensPosition() async -> LensPosition? {
        try? await onQueue {
            self.device.map { LensPosition(zoom: $0.videoZoomFactor, moving: $0.isRampingVideoZoom) }
        }
    }

    /// Where the lens comes to rest, once it has. Longer than any lens takes to slow down, but not for ever:
    /// a session stopped under it may never say so.
    func settledLens() async -> CGFloat? {
        for _ in 0..<200 {
            guard let lens = await lensPosition() else { return nil }
            if !lens.moving { return lens.zoom }
            do { try await Task.sleep(for: .milliseconds(30)) } catch { return nil }
        }
        return nil
    }

    func capture(flash: Bool) async throws -> CapturedOriginal {
        try await capture(flash:flash, workshop:workshopCapture)
    }

    // A local storage choice, never imported from a camera file or the gallery.
    static let workshopRAWKey = "workshopPreferBayerRAW"
    /// RAW unless it has been turned off, as on every other camera.
    static func workshopRAW(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: workshopRAWKey) == nil || defaults.bool(forKey: workshopRAWKey)
    }

    static func workshopAllowsRAW(preferred: Bool, front: Bool, flash: Bool, dim: Bool, zoomed: Bool) -> Bool {
        preferred && !front && !flash && !dim && !zoomed
    }

    func capture(flash: Bool, workshop: Bool) async throws -> CapturedOriginal {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                // Asking an unconfigured output for a photo raises an exception, so refuse instead.
                do {
                    guard self.sessionRequested, !self.session.isInterrupted else { throw DeviceCameraError.cannotConfigure }
                    if !self.session.isRunning { try self.ensureRunning() }
                } catch {
                    continuation.resume(throwing: error)
                    return
                }
                // Facing you, the screen is the flash and is already lit: the phone must not add one of its own.
                let useFlash = flash && !self.front && self.photoOutput.supportedFlashModes.contains(.on)
                // In good light the picture is the sensor's own, unprocessed, for the look to start from.
                // In the dark one unprocessed frame is mostly noise, so the phone is asked for its best
                // many-frame picture instead, and the look is laid on that. A flash makes its own light.
                // The sensor's own picture is only to be had with no zoom on the lens: asking for one zoomed in stops the app.
                let zoomed = (self.device?.videoZoomFactor ?? 1) != 1 || (self.device?.isRampingVideoZoom ?? false)
                let allowRAW = workshop
                    ? Self.workshopAllowsRAW(preferred: Self.workshopRAW(), front: self.front,
                                             flash: flash, dim: self.isDim, zoomed: zoomed)
                    : !(self.isDim && !flash) && !zoomed
                // Only select a format advertised by the currently connected output.
                let raw = allowRAW ? self.bayerRAWFormat : nil
                let settings: AVCapturePhotoSettings
                if let raw {
                    settings = AVCapturePhotoSettings(rawPixelFormatType: raw)
                    // Required of an unprocessed picture; anything else is refused outright.
                    settings.photoQualityPrioritization = .speed
                } else {
                    settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.hevc])
                    settings.photoQualityPrioritization = self.photoOutput.maxPhotoQualityPrioritization
                }
                settings.flashMode = useFlash ? .on : .off
                // The camera's own recorded shutter is the sound; the phone's would play over it.
                if self.photoOutput.isShutterSoundSuppressionSupported { settings.isShutterSoundSuppressionEnabled = true }
                let finder = self.prepareStill()
                let id = settings.uniqueID
                let delegate = PhotoDelegate(fileExtension: raw == nil ? "heic" : "dng", flashFired: flash && (useFlash || self.front)) { result in
                    self.queue.async {
                        guard self.inFlight.removeValue(forKey:id) != nil else { return }
                        continuation.resume(with: result.map { capture in
                            var original = capture
                            original.finder = finder
                            return original
                        })
                    }
                }
                self.inFlight[id] = delegate
                // An interruption can strand any shutter. The camera queue arbitrates
                // timeout and completion so a late delegate can't resume twice.
                self.queue.asyncAfter(deadline: .now() + 15) { [weak self] in
                    guard self?.inFlight.removeValue(forKey: id) != nil else { return }
                    continuation.resume(throwing: DeviceCameraError.noData)
                }
                self.photoOutput.capturePhoto(with: settings, delegate: delegate)
            }
        }
    }

    // MARK: Queue-confined

    /// True when the lens is wide open on the light it has: the sensor turned most of the way up, or a slow shutter.
    private var isDim: Bool {
        guard let device else { return false }
        return Self.isDim(iso: device.iso, highestISO: device.activeFormat.maxISO, shutter: device.exposureDuration.seconds)
    }

    static func isDim(iso: Float, highestISO: Float, shutter: Double) -> Bool {
        iso >= highestISO * 0.4 || shutter >= 1.0 / 20
    }

    private var bayerRAWFormat: OSType? {
        photoOutput.availableRawPhotoPixelFormatTypes.first { AVCapturePhotoOutput.isBayerRAWPixelFormat($0) }
    }

    private func configureIfNeeded() throws {
        guard !configured else { return }
        guard let camera = Self.lens(front: false, wide: wide) else {
            throw DeviceCameraError.noCamera
        }
        let input = try AVCaptureDeviceInput(device: camera)
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .photo
        // Where an iPad allows it, keep the camera running beside another app.
        if session.isMultitaskingCameraAccessSupported { session.isMultitaskingCameraAccessEnabled = true }
        guard session.canAddInput(input), session.canAddOutput(photoOutput), session.canAddOutput(videoOutput) else {
            throw DeviceCameraError.cannotConfigure
        }
        session.addInput(input)
        videoInput = input
        session.addOutput(photoOutput)
        // The picture is the moment the button was pressed, not a moment after, wherever the phone can manage that.
        photoOutput.maxPhotoQualityPrioritization = .quality
        if photoOutput.isZeroShutterLagSupported { photoOutput.isZeroShutterLagEnabled = true }
        if photoOutput.isResponsiveCaptureSupported { photoOutput.isResponsiveCaptureEnabled = true }
        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.setSampleBufferDelegate(self, queue: DispatchQueue(label: "app.snapshotdrawer.frames"))
        session.addOutput(videoOutput)
        device = camera
        orientConnections()
        configured = true
    }

    // The Duo's inner display and sensor do not share a portrait axis. Follow
    // the actual lens relative to gravity. Keep some slack near 45° so a small
    // movement cannot repeatedly swap the crop. Both outputs use the same turn.
    static func quarterTurn(_ angle: CGFloat, previous: CGFloat?) -> CGFloat {
        guard angle.isFinite else { return previous ?? 0 }
        let degrees = angle.truncatingRemainder(dividingBy: 360) + 360
        if let previous {
            let delta = (degrees - previous + 540).truncatingRemainder(dividingBy: 360) - 180
            if abs(delta) < 55 { return previous }
        }
        return ((degrees / 90).rounded() * 90).truncatingRemainder(dividingBy: 360)
    }

    private func followLens(_ lens: AVCaptureDevice) {
        if coordinator?.device === lens { return }
        horizonObservation = nil
        let sensor = AVCaptureDevice.RotationCoordinator(device: lens, previewLayer: nil)
        coordinator = sensor
        horizonTurn = nil
        horizonObservation = sensor.observe(\.videoRotationAngleForHorizonLevelCapture, options: [.new]) { [weak self] _, _ in
            self?.queue.async { [weak self] in
                guard let self, let sensor = self.coordinator else { return }
                let angle = Self.quarterTurn(sensor.videoRotationAngleForHorizonLevelCapture, previous:self.horizonTurn)
                if angle != self.horizonTurn { self.orientConnections() }
            }
        }
    }

    /// The phone UI stays landscape even when the photographer turns it.
    /// Sample the active lens once per shutter, before delivery can be delayed.
    /// Leave the live stream, Workshop Try and rotating iPad UI alone. A movie keeps
    /// the finder's frames and is turned in its file instead (see `finderPose`).
    private func prepareStill() -> FinderPose {
        let live = videoOutput.connection(with: .video)
        var pose = FinderPose(mirrored: live?.isVideoMirrored == true)
        guard !workshopCapture, turn == nil, let coordinator, let live,
              let photo = photoOutput.connection(with: .video) else { return pose }
        let angle = Self.quarterTurn(coordinator.videoRotationAngleForHorizonLevelCapture, previous: horizonTurn)
        if photo.isVideoRotationAngleSupported(angle) {
            photo.videoRotationAngle = angle
            horizonTurn = angle
        }
        pose.clockwiseTurns = Int(((photo.videoRotationAngle - live.videoRotationAngle) / 90).rounded())
        return pose
    }

    func finderPose() async -> FinderPose {
        (try? await onQueue {
            let live = self.videoOutput.connection(with: .video)
            var pose = FinderPose(mirrored: live?.isVideoMirrored == true)
            // An iPad's frames are already upright.
            guard !self.workshopCapture, self.turn == nil, let coordinator = self.coordinator, let live else { return pose }
            let angle = Self.quarterTurn(coordinator.videoRotationAngleForHorizonLevelCapture, previous: self.horizonTurn)
            self.horizonTurn = angle
            pose.clockwiseTurns = Int(((angle - live.videoRotationAngle) / 90).rounded())
            return pose
        }) ?? FinderPose()
    }

    /// Turns pictures upright for the way the phone is held, and mirrors the live view of the front camera
    /// so it behaves like a mirror. On the Duo both cameras need the same turn: adding a half turn for the
    /// front one, as other iPhones need, gave upside-down selfies.
    private func orientConnections() {
        var angle = rotationAngle
        if !workshopCapture, turn == nil, let device, coordinator?.device !== device {
            coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
            horizonTurn = nil
        }
        if followsHorizon, let device {
            followLens(device)
            angle = Self.quarterTurn(coordinator?.videoRotationAngleForHorizonLevelCapture ?? rotationAngle,
                                     previous: horizonTurn)
            horizonTurn = angle
        } else if workshopCapture, let turn, let device {
            // Ask again for each lens and use one angle for both the finder and the HEIC.
            let orientation: AVCaptureVideoOrientation = switch turn {
            case .landscapeRight: .landscapeRight
            case .landscapeLeft: .landscapeLeft
            case .portrait: .portrait
            case .upsideDown: .portraitUpsideDown
            }
            angle = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
                .videoRotationAngleRelative(toDeviceOrientation: orientation)
        } else if let turn {
            // The back camera's sensor is level when the screen is held landscape-right; the front one faces the other way.
            switch turn {
            case .landscapeRight: angle = front ? 180 : 0
            case .portrait: angle = 90
            case .landscapeLeft: angle = front ? 0 : 180
            case .upsideDown: angle = 270
            }
        } else if !workshopCapture, hingeless, let device {
            // The screen is held landscape-right. Each lens knows what it needs for that.
            angle = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
                .videoRotationAngleRelative(toDeviceOrientation: .landscapeRight)
        }
        for connection in [photoOutput.connection(with: .video), videoOutput.connection(with: .video)].compactMap({ $0 })
        where connection.isVideoRotationAngleSupported(angle) {
            connection.videoRotationAngle = angle
        }
        if let live = videoOutput.connection(with: .video), live.isVideoMirroringSupported {
            live.automaticallyAdjustsVideoMirroring = false
            live.isVideoMirrored = front
        }
    }

    private func onQueue<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result { try work() }) }
        }
    }
}

extension DeviceCamera: AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    /// A queued portrait buffer can arrive after the iPad has turned back to landscape.
    /// Use the actual buffer to keep the finder and the first movie frame in the same format.
    static func finderFrame(_ image: CIImage, workshopCapture: Bool = false) -> CIImage {
        let bounds = image.extent
        // Handmade cameras crop to their own gate. Forcing portrait into a
        // landscape movie frame first would zoom square finders by a third.
        guard !workshopCapture, bounds.height > bounds.width else { return image }
        let height = (bounds.width * 3 / 4).rounded()
        let middle = CGRect(x: bounds.minX, y: (bounds.midY - height / 2).rounded(), width: bounds.width, height: height)
        return image.cropped(to: middle).transformed(by: CGAffineTransform(translationX: -middle.minX, y: -middle.minY))
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) {
            let image = Self.finderFrame(CIImage(cvPixelBuffer: pixels), workshopCapture:workshopCapture)
            frameContinuation.yield(CameraFrame(image: image, time: CMSampleBufferGetPresentationTimeStamp(sampleBuffer)))
        } else if output === audioOutput, let chunk = AudioChunk(microphoneSample: sampleBuffer) {
            audioContinuation.yield(chunk)
        }
    }
}

private final class PhotoDelegate: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    private let fileExtension: String
    private let flashFired: Bool
    private let finish: (Result<CapturedOriginal, any Error>) -> Void
    private var data: Data?

    init(fileExtension: String, flashFired: Bool, finish: @escaping (Result<CapturedOriginal, any Error>) -> Void) {
        self.fileExtension = fileExtension
        self.flashFired = flashFired
        self.finish = finish
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: (any Error)?) {
        if error == nil { data = photo.fileDataRepresentation() }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: (any Error)?) {
        if let error {
            finish(.failure(error))
        } else if let data {
            finish(.success(CapturedOriginal(data: data, fileExtension: fileExtension, flashFired: flashFired)))
        } else {
            finish(.failure(DeviceCameraError.noData))
        }
    }
}
