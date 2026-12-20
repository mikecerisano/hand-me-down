import CoreImage
import CoreMedia
import Foundation

enum CameraAccess: Sendable { case allowed, denied, undetermined }

/// What comes off the camera: the untouched file and how it was taken.
struct CapturedOriginal: Sendable {
    let data: Data
    let fileExtension: String
    let flashFired: Bool
    var finder = FinderPose()
}

/// The print is upright in the file. Only the brief replay needs to go back
/// into the fixed camera body, including its mirror when taking a selfie.
struct FinderPose: Sendable {
    var clockwiseTurns = 0
    var mirrored = false

    var sideways: Bool { !clockwiseTurns.isMultiple(of: 2) }

    func printSize(for lcd: CGSize) -> CGSize {
        sideways ? CGSize(width: lcd.height, height: lcd.width) : lcd
    }

    func replay(_ print: CIImage) -> CIImage {
        let turns: [CGImagePropertyOrientation] = [.up, .left, .down, .right]
        let level = print.oriented(turns[(clockwiseTurns % 4 + 4) % 4])
        return mirrored ? level.oriented(.upMirrored) : level
    }

    func crop(_ edits: Edits?, gate: Double?) -> Edits? {
        guard sideways, let gate, gate > 0, gate != 1 else { return edits }
        var portrait = edits ?? Edits()
        portrait.aspect = 1 / gate
        return portrait
    }
}

/// One live picture from the camera and the moment it was taken.
struct CameraFrame: @unchecked Sendable {
    let image: CIImage
    let time: CMTime
}

/// A ready, immutable slice of microphone audio shared with the movie writer.
typealias AudioChunk = CMReadySampleBuffer<CMSampleBuffer.DynamicContent>

extension CMReadySampleBuffer where Content == CMSampleBuffer.DynamicContent {
    init?(microphoneSample sample: CMSampleBuffer) {
        guard CMSampleBufferDataIsReady(sample), CMSampleBufferGetNumSamples(sample) > 0,
              let copy = try? CMSampleBuffer(copying: sample) else { return nil }
        // The delegate borrows the original. Only this new header crosses queues.
        // Core Media retains the read-only audio bytes for the lifetime of the copy.
        nonisolated(unsafe) let owned = copy
        self.init(unsafeBuffer: owned)
    }
}

/// The camera hardware as the app sees it. The real one is `DeviceCamera`; tests use a fake.
protocol CameraCapturing: Sendable {
    func access() async -> CameraAccess
    func requestAccess() async -> CameraAccess
    func start() async throws
    func stop() async
    /// Live view frames, upright for landscape shooting.
    var frames: AsyncStream<CameraFrame> { get }
    /// Microphone sound, flowing only between `startAudio` and `stopAudio`.
    var audio: AsyncStream<AudioChunk> { get }
    var supportsRAW: Bool { get async }
    var isFront: Bool { get async }
    /// Switches between the camera facing away and the one facing the person holding the phone.
    func setFront(_ front: Bool) async throws
    /// Clamped to 1...4.
    func setZoom(_ factor: CGFloat) async
    /// Steadies the moving picture against shaking hands, where the phone can. On for a video, off for stills,
    /// so the finder shows exactly what a photograph will take in.
    func setSteady(_ on: Bool) async
    func capture(flash: Bool) async throws -> CapturedOriginal
    /// True when the light is so low that the next picture is gathered over a moment, and the camera must be held still for it.
    var needsHoldingStill: Bool { get async }
    /// Turns the microphone on for a recording. False if it is not allowed or not there.
    func startAudio() async -> Bool
    func stopAudio() async
    /// Asks, once, for everything else the app will need (the microphone, saving to Photos), so that no
    /// question ever appears in the middle of a shot.
    func askForEverythingElse() async
    /// Told which way up the screen is, on a device that is used every way up.
    func turned(to orientation: ScreenTurn) async
}

/// Which way up the screen is being held.
enum ScreenTurn: Sendable { case landscapeRight, portrait, landscapeLeft, upsideDown }

extension CameraCapturing {
    func setSteady(_ on: Bool) async {}
    func turned(to orientation: ScreenTurn) async {}
}

extension CameraCapturing {
    func askForEverythingElse() async {}
    /// Unless a camera says otherwise, nothing needs holding still.
    var needsHoldingStill: Bool { get async { false } }
}
