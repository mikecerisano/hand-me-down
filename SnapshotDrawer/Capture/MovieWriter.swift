import AVFoundation
import CoreGraphics
import Foundation

/// Something that turns a run of finished frames (and sound) into a movie file.
protocol MovieRecording: Sendable {
    func start(url: URL) async throws
    func append(_ image: CGImage, at time: CMTime) async
    func appendAudio(_ chunk: AudioChunk) async
    /// Closes the file and returns its length in seconds, or nil if nothing was recorded.
    func finish() async -> TimeInterval?
}

enum MovieError: Error { case cannotWrite }

/// Writes frames that already wear a camera's look into an H.264 movie.
actor MovieWriter: MovieRecording {
    private var url: URL?
    private var writer: AVAssetWriter?
    private var video: AVAssetWriterInput?
    private var sound: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var first: CMTime?
    private var last: CMTime?

    func start(url: URL) throws {
        try? FileManager.default.removeItem(at: url)
        self.url = url
        writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        video = nil; sound = nil; adaptor = nil; first = nil; last = nil
    }

    func append(_ image: CGImage, at time: CMTime) async {
        guard let writer else { return }
        if video == nil {
            // The first frame decides the movie's size.
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: image.width, AVVideoHeightKey: image.height,
            ])
            input.expectsMediaDataInRealTime = true
            let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 96_000,
            ])
            audioInput.expectsMediaDataInRealTime = true
            guard writer.canAdd(input) else { return }
            writer.add(input)
            if writer.canAdd(audioInput) { writer.add(audioInput); sound = audioInput }
            adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: image.width, kCVPixelBufferHeightKey as String: image.height,
            ])
            video = input
            guard writer.startWriting() else { return }
            writer.startSession(atSourceTime: time)
            first = time
        }
        guard let video, let adaptor else { return }
        // Give the encoder a moment if it is busy, rather than dropping the frame at once.
        var waited = 0
        while !video.isReadyForMoreMediaData, waited < 25 {
            try? await Task.sleep(for: .milliseconds(2))
            waited += 1
        }
        guard self.writer === writer, writer.status == .writing, video.isReadyForMoreMediaData,
              let pool = adaptor.pixelBufferPool else { return }
        if let last, time <= last { return }
        var made: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made)
        guard let buffer = made else { return }
        // A frame of another size would leave the buffer blank or half drawn.
        guard image.width == CVPixelBufferGetWidth(buffer), image.height == CVPixelBufferGetHeight(buffer) else { return }
        CVPixelBufferLockBaseAddress(buffer, [])
        if let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: image.width, height: image.height,
                                   bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                   space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                   bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        if adaptor.append(buffer, withPresentationTime: time) { last = time }
    }

    func appendAudio(_ chunk: AudioChunk) {
        // Sound before the first picture has nowhere to go.
        guard let sound, let first, sound.isReadyForMoreMediaData,
              CMSampleBufferGetPresentationTimeStamp(chunk.buffer) >= first else { return }
        sound.append(chunk.buffer)
    }

    func finish() async -> TimeInterval? {
        guard let writer, let url else { return nil }
        let video = self.video, sound = self.sound
        // Stop accepting frames before finishWriting suspends. An encoder waiting for space
        // may resume during finalization, or after a new recording has already begun.
        self.writer = nil
        self.video = nil
        self.sound = nil
        self.adaptor = nil
        self.url = nil
        guard let first, let last, writer.status == .writing else {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        video?.markAsFinished()
        sound?.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        return (last - first).seconds + 1.0 / 30
    }
}
