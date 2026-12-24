import CoreImage
import CoreMedia
import Foundation
import Observation
@testable import SnapshotDrawer

struct FakeCaptureError: Error {}

/// A scripted camera for tests: no hardware, every behaviour settable.
actor FakeCamera: CameraCapturing {
    var accessValue: CameraAccess = .allowed
    var raw = true
    private var finder = FinderPose()
    func set(finder: FinderPose) { self.finder = finder }
    func finderPose() -> FinderPose { finder }
    var captureDelay: Duration = .zero
    var captureError: (any Error)?
    var startError: (any Error)?
    private(set) var starts = 0
    private var failNextStart = false
    func interruptNextStart() { failNextStart = true }
    var onStop: (@Sendable () async -> Void)?
    private(set) var events: [String] = []
    private(set) var front = false
    private var clock: Int64 = 0

    nonisolated let frames: AsyncStream<CameraFrame>
    private let frameContinuation: AsyncStream<CameraFrame>.Continuation
    nonisolated let audio: AsyncStream<AudioChunk>
    nonisolated let captureStarted: AsyncStream<Void>
    private let captureStartedContinuation: AsyncStream<Void>.Continuation

    init() {
        (frames, frameContinuation) = AsyncStream.makeStream()
        (audio, _) = AsyncStream.makeStream()
        (captureStarted, captureStartedContinuation) = AsyncStream.makeStream()
    }

    func set(access: CameraAccess) { accessValue = access }
    func set(raw: Bool) { self.raw = raw }
    func set(captureDelay: Duration) { self.captureDelay = captureDelay }
    func set(captureError: (any Error)?) { self.captureError = captureError }
    func set(startError: (any Error)?) { self.startError = startError }
    private(set) var needsFullScreen = false
    /// Another app has the other half of the screen: nothing starts until it goes.
    func set(crowded: Bool) { needsFullScreen = crowded; startError = crowded ? FakeCaptureError() : nil }
    func set(onStop: @escaping @Sendable () async -> Void) { self.onStop = onStop }
    /// Delivers one live frame, stamped a thirtieth of a second after the last.
    func send(frame: CIImage) {
        clock += 1
        frameContinuation.yield(CameraFrame(image: frame, time: CMTime(value: clock, timescale: 30)))
    }

    func access() -> CameraAccess { accessValue }
    func requestAccess() -> CameraAccess { events.append("request"); return accessValue }
    func start() throws {
        starts += 1
        if failNextStart { failNextStart = false; throw FakeCaptureError() }
        if let startError { throw startError }
        events.append("start")
    }
    func stop() async { await onStop?(); events.append("stop") }
    var supportsRAW: Bool { raw }
    var isFront: Bool { front }
    private var failingFlipGate: AsyncStream<Void>?
    private(set) var flipping = false

    func pauseFailingFlip() -> AsyncStream<Void>.Continuation {
        let (stream, gate) = AsyncStream<Void>.makeStream()
        failingFlipGate = stream
        return gate
    }

    func setFront(_ wanted: Bool) async throws {
        if let gate = failingFlipGate {
            flipping = true
            for await _ in gate { break }
            flipping = false
            failingFlipGate = nil
            throw FakeCaptureError()
        }
        front = wanted
        events.append(wanted ? "front" : "back")
    }
    private(set) var wide = false
    func setWide(_ wanted: Bool) { wide = wanted }
    private(set) var zoomReach: CGFloat = 4
    func set(zoomReach: CGFloat) { self.zoomReach = zoomReach }
    func setZoom(_ factor: CGFloat) { events.append("zoom \(factor)") }
    func setSteady(_ on: Bool) { events.append(on ? "steady on" : "steady off") }
    private var audioGate: AsyncStream<Void>?
    private(set) var settingUpAudio = false
    private var microphoneAvailable = true
    func denyMicrophone() { microphoneAvailable = false }

    /// Pause microphone setup until the test releases it or the camera cancels startup.
    func pauseAudioStart() -> AsyncStream<Void>.Continuation {
        let (stream, gate) = AsyncStream<Void>.makeStream()
        audioGate = stream
        return gate
    }

    func startAudio() async -> Bool {
        if let gate = audioGate {
            settingUpAudio = true
            for await _ in gate { break }
            settingUpAudio = false
            audioGate = nil
        }
        events.append("audio on")
        return microphoneAvailable
    }
    /// What the camera had already done each time a further question was put.
    private(set) var eventsWhenAsked: [[String]] = []
    private var questionGate: AsyncStream<Void>?

    /// Leaves a question on the screen until the test answers it.
    func pauseQuestions() -> AsyncStream<Void>.Continuation {
        let (stream, gate) = AsyncStream<Void>.makeStream()
        questionGate = stream
        return gate
    }

    private(set) var asked: [CameraQuestion] = []
    /// Questions answered on an earlier day.
    private var answered: Set<CameraQuestion> = []
    func answerEverything() { answered = Set(CameraQuestion.allCases) }
    private(set) var checked: [CameraQuestion] = []
    func isAnswered(_ question: CameraQuestion) -> Bool {
        checked.append(question)
        return answered.contains(question)
    }
    func ask(_ question: CameraQuestion) async {
        asked.append(question)
        eventsWhenAsked.append(events)
        if let gate = questionGate { for await _ in gate { break } }
        answered.insert(question)
    }
    func stopAudio() { events.append("audio off") }

    func capture(flash: Bool) async throws -> CapturedOriginal {
        events.append("capture")
        captureStartedContinuation.yield()
        if captureDelay > .zero { try? await Task.sleep(for: captureDelay) }
        if let captureError { throw captureError }
        let name = raw ? "portrait.dng" : "scene.heic"
        return CapturedOriginal(data: try Data(contentsOf: fixture(name)),
                                fileExtension: raw ? "dng" : "heic", flashFired: flash, finder: finder)
    }
}

/// A movie recorder that writes nothing real: it counts what it is given and leaves a small file behind.
actor FakeRecorder: MovieRecording {
    private(set) var silent = false
    func omitAudio(for url: URL) { if url == self.url { silent = true } }
    private(set) var frames = 0
    private(set) var size = CGSize.zero
    private(set) var started = false
    private(set) var finished = false
    var failOnStart = false
    private var failOnFinish = false
    private var url: URL?
    private var frameGate: AsyncStream<Void>?
    private(set) var writingFrame = false
    private var simulatedDuration: TimeInterval?

    func pauseFrame() -> AsyncStream<Void>.Continuation {
        let (stream, gate) = AsyncStream<Void>.makeStream()
        frameGate = stream
        return gate
    }

    func simulateDuration(_ duration: TimeInterval) { simulatedDuration = duration }

    func set(failOnStart: Bool) { self.failOnStart = failOnStart }
    func set(failOnFinish: Bool) { self.failOnFinish = failOnFinish }
    private var full = false
    private var written: URL?
    /// The phone fills up: no more frames go in, and all that is left is what `written` holds.
    func fillUp(leaving written: URL) {
        full = true
        self.written = written
    }

    private(set) var turns: Int?
    func start(url: URL, turns: Int) throws {
        if failOnStart { throw FakeCaptureError() }
        self.turns = turns
        started = true
        silent = false
        finished = false
        frames = 0
        self.url = url
    }
    func append(_ image: CGImage, at time: CMTime, to url: URL) async -> Bool {
        if full { return false }
        if let gate = frameGate {
            writingFrame = true
            for await _ in gate { break }
            writingFrame = false
            frameGate = nil
        }
        if url == self.url, !finished { frames += 1; size = CGSize(width: image.width, height: image.height) }
        return true
    }
    func appendAudio(_ chunk: AudioChunk, to url: URL) {}
    func finish() throws -> RecordedMovie? {
        finished = true
        if failOnFinish { throw MovieError.cannotWrite }
        if full, let url, let written {
            try FileManager.default.copyItem(at: written, to: url)
            throw MovieError.partial
        }
        guard let url, frames > 0 else { return nil }
        try? Data([0, 1, 2]).write(to: url)
        return RecordedMovie(duration: simulatedDuration ?? Double(frames) / 30, hasAudio: false)
    }
}

/// Collects every status a model passes through, in order.
@MainActor final class StatusRecorder {
    private(set) var seen: [CameraModel.Status] = []
    private let model: CameraModel

    init(_ model: CameraModel) {
        self.model = model
        seen = [model.status]
        track()
    }

    private func track() {
        withObservationTracking { _ = model.status } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                if self.seen.last != self.model.status { self.seen.append(self.model.status) }
                self.track()
            }
        }
    }
}
