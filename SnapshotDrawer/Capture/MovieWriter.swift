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
    /// `turns` is how many quarter turns clockwise stand the whole clip upright when it is played.
    func start(url: URL, turns: Int) async throws
    func omitAudio(for url: URL) async
    /// False once nothing more can be written, so that filming can stop there. A frame merely skipped is not a failure.
    @discardableResult func append(_ image: CGImage, at time: CMTime, to url: URL) async -> Bool
    func appendAudio(_ chunk: AudioChunk, to url: URL) async
    /// Only an empty press returns nil. An encoding failure must never trigger a still photo.
    func finish() async throws -> RecordedMovie?
}

enum MovieError: Error {
    case cannotWrite
    /// The writer gave up part way. What it had written is left where it was, and may still open.
    case partial
}

/// Writes frames that already wear a camera's look into an H.264 movie.
actor MovieWriter: MovieRecording {
    private var writer: AVAssetWriter?
    private var video: AVAssetWriterInput.PixelBufferReceiver?
    private var sound: AVAssetWriterInput.SampleBufferReceiver?
    private var first: CMTime?
    private var last: CMTime?
    private var lastAudio: CMTime?
    private var audioEnd: CMTime?
    private var includeAudio = true
    private var failed = false
    private var turns = 0

    func start(url: URL, turns: Int = 0) throws {
        guard writer == nil, !FileManager.default.fileExists(atPath: url.path) else {
            throw MovieError.cannotWrite
        }
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        // Finish the file in short pieces. If the app is killed mid-recording,
        // everything up to the last piece still opens.
        writer.movieFragmentInterval = CMTime(seconds: 2, preferredTimescale: 600)
        self.writer = writer
        self.turns = turns
        first = nil
        last = nil
        lastAudio = nil
        audioEnd = nil
        includeAudio = true
        failed = false
    }

    /// The camera knows the result of microphone setup before sending frames.
    func omitAudio(for url: URL) {
        guard writer?.outputURL == url, first == nil else { return }
        includeAudio = false
    }

    /// A quarter turn about the corner, moved back so the turned picture still starts at the origin.
    static func upright(_ turns: Int, width: CGFloat, height: CGFloat) -> CGAffineTransform {
        switch ((turns % 4) + 4) % 4 {
        case 1: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: height, ty: 0)
        case 2: CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: width, ty: height)
        case 3: CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: width)
        default: .identity
        }
    }

    /// The clockwise quarter turns a finished clip asks its player for, from 0 to 3.
    static func turns(ofMovieAt url: URL) async -> Int {
        guard let track = try? await AVURLAsset(url: url).loadTracks(withMediaType: .video).first,
              let transform = try? await track.load(.preferredTransform) else { return 0 }
        return (Int((atan2(transform.b, transform.a) / (.pi / 2)).rounded()) + 4) % 4
    }

    /// How long a clip lasts, if it opens and has a picture in it.
    static func length(ofMovieAt url: URL) async -> TimeInterval? {
        let asset = AVURLAsset(url: url)
        guard let (duration, playable) = try? await asset.load(.duration, .isPlayable),
              playable, duration.isNumeric, duration.seconds > 0,
              let tracks = try? await asset.loadTracks(withMediaType: .video), !tracks.isEmpty else { return nil }
        return duration.seconds
    }

    /// Wait for the first rendered frame so a square camera records a square movie.
    private func begin(_ writer: AVAssetWriter, size: CVImageSize, at time: CMTime) throws {
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height,
        ])
        // Keep both tracks in real-time mode. Despite the SDK 27 deprecation,
        // appendImmediately alone still stalls on track interleaving after
        // about a second of live audio, starving the shared finder as well.
        input.expectsMediaDataInRealTime = true
        // The frames stay as the finder drew them. Players turn them, and a clip already saved is left alone.
        input.transform = Self.upright(turns, width: CGFloat(size.width), height: CGFloat(size.height))
        guard writer.canAdd(input) else { throw MovieError.cannotWrite }
        let attributes = CVPixelBufferCreationAttributes(pixelFormatType: .init(rawValue: kCVPixelFormatType_32BGRA),
                                                         size: size)
        video = writer.inputPixelBufferReceiver(for: input, pixelBufferAttributes: attributes)
        if includeAudio {
            let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 96_000,
            ])
            audio.expectsMediaDataInRealTime = true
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

    @discardableResult func append(_ image: CGImage, at time: CMTime, to url: URL) async -> Bool {
        guard let writer, writer.outputURL == url else { return true }
        // A full disk can also stop the writer between frames.
        if writer.status == .failed { failed = true }
        guard !failed else { return false }
        guard time.isNumeric else { return true }
        if let last, time <= last { return true }
        do {
            let size = CVImageSize(width: image.width, height: image.height)
            if video == nil { try begin(writer, size: size, at: time) }
            guard let video, let pool = video.pixelBufferPool else { throw MovieError.cannotWrite }
            // Ignore a late frame with different dimensions instead of drawing a partial image.
            guard video.sourcePixelBufferAttributes?.size == size else { return true }
            let frame = try Self.draw(image, in: pool)
            // This reader also drives the finder. Give transient encoder pressure
            // part of a frame, without accumulating scheduler delays across sleeps.
            let clock = ContinuousClock()
            let deadline = clock.now + .milliseconds(12)
            while true {
                guard self.writer === writer, !Task.isCancelled else { return true }
                guard writer.status == .writing, !failed else { failed = true; return false }
                if let last, time <= last { return true }
                if try video.appendImmediately(frame, with: time) {
                    last = time
                    return true
                }
                // An empty audio track can block video interleaving. Only close
                // it under backpressure, after the 0.55 s chime and mic startup.
                // Never cut off a track that already delivered sound.
                if let sound, let first, lastAudio == nil, (time - first).seconds >= 1.5 {
                    sound.finish()
                    self.sound = nil
                }
                let now = clock.now
                guard now < deadline else { return true }
                try await clock.sleep(until: min(deadline, now + .milliseconds(2)), tolerance: .zero)
            }
        } catch is CancellationError {
            return true
        } catch {
            // A new clip may have begun while this frame waited.
            guard self.writer === writer else { return true }
            failed = true
            return false
        }
    }

    // The AAC encoder concatenates PCM buffers even if their timestamps jump.
    // Restore missing mic time so a dropout doesn't shift later sound earlier.
    // Never fill the intentional gap before the first microphone sample.
    private func silence(before chunk: AudioChunk) -> AudioChunk? {
        guard let end = audioEnd, end.isNumeric else { return nil }
        let gap = (chunk.presentationTimeStamp - end).seconds
        guard gap > 0.005, gap.isFinite, let format = chunk.formatDescription,
              let pcm = format.audioStreamBasicDescription,
              pcm.mFormatID == kAudioFormatLinearPCM,
              pcm.mFormatFlags & (kAudioFormatFlagIsFloat | kAudioFormatFlagIsSignedInteger) != 0,
              pcm.mChannelsPerFrame == 1 || pcm.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0,
              pcm.mBytesPerFrame > 0, pcm.mBytesPerFrame <= 32,
              pcm.mSampleRate >= 8_000, pcm.mSampleRate <= 192_000 else { return nil }
        // Bound allocation and work even if the capture clock jumps.
        let count = Int((min(gap, 1) * pcm.mSampleRate).rounded())
        let bytes = CMReadOnlyDataBlockBuffer(Data(count: count * Int(pcm.mBytesPerFrame)))
        let silent = CMReadySampleBuffer(audioDataBuffer: bytes, formatDescription: format,
                                         sampleCount: count, presentationTimeStamp: end)
        return AudioChunk(silent)
    }

    func appendAudio(_ chunk: AudioChunk, to url: URL) {
        let time = chunk.presentationTimeStamp
        guard let writer, writer.outputURL == url, writer.status == .writing, !failed,
              let sound, let first, time.isNumeric, time >= first else { return }
        if let lastAudio, time <= lastAudio { return }
        do {
            if let pad = silence(before: chunk) {
                guard try sound.appendImmediately(pad) else { return }
                let end = pad.presentationTimeStamp + pad.duration
                audioEnd = end
                // For a longer outage, catch up one block per callback.
                if (time - end).seconds > 0.005 { return }
            }
            if try sound.appendImmediately(chunk) {
                lastAudio = time
                audioEnd = time + chunk.duration
            }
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
        // A failure after the first frame need not cost the clip: whatever was written is finished, or left to be opened.
        guard let first, let last else {
            let empty = !failed && first == nil && writer.status == .unknown
            if writer.status == .writing || writer.status == .unknown { writer.cancelWriting() }
            try? FileManager.default.removeItem(at: writer.outputURL)
            if empty { return nil }
            throw MovieError.cannotWrite
        }
        guard writer.status == .writing else { throw MovieError.partial }
        video?.finish()
        sound?.finish()
        await writer.finishWriting()
        guard writer.status == .completed else { throw MovieError.partial }
        return RecordedMovie(duration: (last - first).seconds + 1.0 / 30, hasAudio: hasAudio)
    }
}
