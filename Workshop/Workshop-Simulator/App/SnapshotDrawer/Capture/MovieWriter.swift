import AVFoundation
import CoreGraphics
import Foundation

/// Microphone setup can succeed without the writer ever receiving audio.
struct RecordedMovie: Sendable, Equatable {
    let duration: TimeInterval
    let hasAudio: Bool
}

/// Something that turns a run of finished frames (and sound) into a movie file.
protocol MovieRecording: Sendable {
    func start(url: URL) async throws
    func omitAudio(for url: URL) async
    func append(_ image: CGImage, at time: CMTime, to url: URL) async
    func appendAudio(_ chunk: AudioChunk, to url: URL) async
    /// Only an empty press returns nil. An encoding failure must never trigger a still photo.
    func finish() async throws -> RecordedMovie?
}

enum MovieError: Error { case cannotWrite }

/// Writes frames that already wear a camera's look into an H.264 movie.
actor MovieWriter: MovieRecording {
    private var writer: AVAssetWriter?
    private var video: AVAssetWriterInput.PixelBufferReceiver?
    private var sound: AVAssetWriterInput.SampleBufferReceiver?
    private var first: CMTime?
    private var last: CMTime?
    private var lastAudio: CMTime?
    private var includeAudio = true
    private var failed = false

    func start(url: URL) throws {
        guard writer == nil, !FileManager.default.fileExists(atPath: url.path) else {
            throw MovieError.cannotWrite
        }
        writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        first = nil
        last = nil
        lastAudio = nil
        includeAudio = true
        failed = false
    }

    /// The camera knows the result of microphone setup before sending frames.
    func omitAudio(for url: URL) {
        guard writer?.outputURL == url, first == nil else { return }
        includeAudio = false
    }

    /// Wait for the first rendered frame so a square camera records a square movie.
    private func begin(_ writer: AVAssetWriter, size: CVImageSize, at time: CMTime) throws {
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height,
        ])
        guard writer.canAdd(input) else { throw MovieError.cannotWrite }
        let attributes = CVPixelBufferCreationAttributes(pixelFormatType: .init(rawValue: kCVPixelFormatType_32BGRA),
                                                         size: size)
        video = writer.inputPixelBufferReceiver(for: input, pixelBufferAttributes: attributes)
        if includeAudio {
            let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 96_000,
            ])
            if writer.canAdd(audio) { sound = writer.inputReceiver(for: audio) }
        }
        try writer.start()
        writer.startSession(atSourceTime: time)
        first = time
    }

    private static func draw(_ image: CGImage, in pool: CVMutablePixelBuffer.Pool) throws -> CVReadOnlyPixelBuffer {
        var buffer = try pool.makeMutablePixelBuffer()
        try buffer.accessUnsafeMutableRawPlaneBytes { planes in
            guard let plane = planes.first, let pixels = plane.bytes.baseAddress,
                  plane.properties.size == CVImageSize(width: image.width, height: image.height),
                  let context = CGContext(data: pixels, width: image.width, height: image.height,
                                          bitsPerComponent: 8, bytesPerRow: plane.properties.bytesPerRow,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
            else { throw MovieError.cannotWrite }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return CVReadOnlyPixelBuffer(buffer)
    }

    func append(_ image: CGImage, at time: CMTime, to url: URL) async {
        guard let writer, writer.outputURL == url, !failed, time.isNumeric else { return }
        if let last, time <= last { return }
        do {
            let size = CVImageSize(width: image.width, height: image.height)
            if video == nil { try begin(writer, size: size, at: time) }
            guard let video, let pool = video.pixelBufferPool else { throw MovieError.cannotWrite }
            // Ignore a late frame with different dimensions instead of drawing a partial image.
            guard video.sourcePixelBufferAttributes?.size == size else { return }
            let frame = try Self.draw(image, in: pool)
            // A slow encoder gets up to 50 ms. Recheck ownership after each suspension
            // so finishing this clip or starting another cannot pick up a stale frame.
            for attempt in 0...25 {
                guard self.writer === writer, writer.status == .writing, !failed, !Task.isCancelled else { return }
                if let last, time <= last { return }
                if try video.appendImmediately(frame, with: time) {
                    last = time
                    return
                }
                // An empty audio track can block video interleaving. Only close
                // it under backpressure, after the 0.55 s chime and mic startup.
                // Never cut off a track that already delivered sound.
                if let sound, let first, lastAudio == nil, (time - first).seconds >= 1.5 {
                    sound.finish()
                    self.sound = nil
                }
                if attempt < 25 { try? await Task.sleep(for: .milliseconds(2)) }
            }
        } catch {
            failed = true
        }
    }

    func appendAudio(_ chunk: AudioChunk, to url: URL) {
        let time = chunk.presentationTimeStamp
        guard let writer, writer.outputURL == url, writer.status == .writing, !failed,
              let sound, let first, time.isNumeric, time >= first else { return }
        if let lastAudio, time <= lastAudio { return }
        do {
            if try sound.appendImmediately(chunk) { lastAudio = time }
        } catch {
            failed = true
        }
    }

    func finish() async throws -> RecordedMovie? {
        guard let writer else { return nil }
        let video = self.video, sound = self.sound
        // Another start can reset the timestamps while finishWriting suspends.
        let hasAudio = lastAudio != nil
        self.writer = nil
        self.video = nil
        self.sound = nil
        guard !failed, let first, let last, writer.status == .writing else {
            let empty = !failed && first == nil && writer.status == .unknown
            if writer.status == .writing || writer.status == .unknown { writer.cancelWriting() }
            try? FileManager.default.removeItem(at: writer.outputURL)
            if empty { return nil }
            throw MovieError.cannotWrite
        }
        video?.finish()
        sound?.finish()
        await writer.finishWriting()
        guard writer.status == .completed else {
            try? FileManager.default.removeItem(at: writer.outputURL)
            throw MovieError.cannotWrite
        }
        return RecordedMovie(duration: (last - first).seconds + 1.0 / 30, hasAudio: hasAudio)
    }
}
