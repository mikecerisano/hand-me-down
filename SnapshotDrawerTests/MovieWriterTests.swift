import AVFoundation
import CoreGraphics
import Testing
@testable import SnapshotDrawer

@Suite struct MovieWriterTests {
    private func stagedMovie(in library: PhotoLibrary, at date: Date) async throws -> (URL, Double) {
        let file = try await library.reserveMovie(cameraID: "camcorder", capturedAt: date)
        let writer = MovieWriter()
        try await writer.start(url: file)
        let picture = frame(0.4)
        for i in 0..<30 {
            let time = CMTime(value: Int64(i), timescale: 30)
            await writer.append(picture, at: time, to: file)
            await writer.appendAudio(try tone(at: time), to: file)
        }
        let movie = try #require(try await writer.finish())
        try #require(movie.hasAudio)
        return (file, movie.duration)
    }

    @Test func stagedMovieSurvivesBlockedHandoffAndRepeatedRecovery() async throws {
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let date = Date(timeIntervalSince1970: 1234567890)
        let library = PhotoLibrary(directory: dir)
        let (file, duration) = try await stagedMovie(in: library, at: date)
        let bytes = try Data(contentsOf: file)
        try await library.finishPendingSaves()
        #expect(await library.all().isEmpty) // Still owned by the recorder.
        let pending = dir.appending(path: "Pending")
        try Data([0]).write(to: pending)
        await #expect(throws: LibraryError.writeFailed) { try await library.finishMovie(at: file, duration: duration) }
        #expect(await library.hasStagedMovie(at: file))
        try FileManager.default.removeItem(at: pending)
        let relaunched = PhotoLibrary(directory: dir)
        try await relaunched.finishPendingSaves()
        try await relaunched.finishPendingSaves()
        let records = try await PhotoLibrary(directory: dir).checkedRecords()
        try #require(records.count == 1)
        let record = records[0]
        #expect(record.cameraID == "camcorder" && record.capturedAt == date)
        #expect(record.originalFilename == file.lastPathComponent)
        #expect((record.duration ?? 0) > 0.8)
        let original = await relaunched.originalURL(for: record)
        #expect(try Data(contentsOf: original) == bytes)
        #expect(try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path).isEmpty)
    }

    @Test func stagedLockScreenMovieIsCopiedExactlyOnceAndIncompleteFileBlocksRelease() async throws {
        let folder = tempDirectory(), dest = tempDirectory()
        defer {
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.removeItem(at: dest)
        }
        let library = PhotoLibrary(directory: folder.appending(path: "Library"))
        let drawer = PhotoLibrary(directory: dest)
        let (file, _) = try await stagedMovie(in: library, at: .now)
        let partial = try await library.reserveMovie(cameraID: "camcorder", capturedAt: .now)
        try Data([1, 2]).write(to: partial)
        #expect(await !LockScreenShots.take(from: folder, into: drawer, invalidate: { Issue.record("Premature release") }))
        #expect(await drawer.all().count == 1)
        await library.abandonMovie(at: partial)
        #expect(await LockScreenShots.take(from: folder, into: drawer, invalidate: {}))
        let records = try await drawer.checkedRecords()
        try #require(records.count == 1)
        #expect(records[0].originalFilename == file.lastPathComponent)
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    /// The app can be killed at any moment. Whatever was on disk then must still open.
    @Test func aRecordingCutOffPartwayIsRecovered() async throws {
        let dir = tempDirectory(), later = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir); try? FileManager.default.removeItem(at: later) }
        let library = PhotoLibrary(directory: dir)
        let file = try await library.reserveMovie(cameraID: "camcorder", capturedAt: .now)
        let writer = MovieWriter()
        try await writer.start(url: file)
        let picture = frame(0.4)
        for i in 0..<240 {
            let time = CMTime(value: Int64(i), timescale: 30)
            await writer.append(picture, at: time, to: file)
            await writer.appendAudio(try tone(at: time), to: file)
        }
        try await Task.sleep(for: .seconds(1))
        // Copy the unfinished file and its ticket: this is what a killed app leaves behind.
        try FileManager.default.createDirectory(at: later, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: dir.appending(path: "Recordings"), to: later.appending(path: "Recordings"))
        _ = try await writer.finish()
        let relaunched = PhotoLibrary(directory: later)
        try await relaunched.finishPendingSaves()
        let record = try #require(await relaunched.all().first)
        #expect((record.duration ?? 0) > 2)
    }

    @Test func onlyOldRecordingsWithNoMovieInThemAreCleared() async throws {
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let folder = dir.appending(path: "Recordings")
        for age in [0.0, 200_000] {
            let file = try await PhotoLibrary(directory: dir).reserveMovie(cameraID: "camcorder", capturedAt: .now - age)
            try Data([1, 2]).write(to: file)
        }
        try await PhotoLibrary(directory: dir).finishPendingSaves()
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 2)
    }

    @Test func aDeadRecordingEventuallyReleasesItsLockScreenSession() async throws {
        let session = tempDirectory(), dest = tempDirectory()
        defer { try? FileManager.default.removeItem(at: session); try? FileManager.default.removeItem(at: dest) }
        let theirs = PhotoLibrary(directory: session.appending(path: "Library"))
        let file = try await theirs.reserveMovie(cameraID: "camcorder", capturedAt: .now - 200_000)
        try Data([1, 2]).write(to: file)
        for url in [file, file.deletingPathExtension().appendingPathExtension("json")] {
            try FileManager.default.setAttributes([.modificationDate: Date.now - 200_000], ofItemAtPath: url.path)
        }
        #expect(await LockScreenShots.take(from: session, into: PhotoLibrary(directory: dest), invalidate: {}))
    }

    private func frame(_ level: CGFloat, width: Int = 320, height: Int = 240) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(srgbRed: level, green: 0.3, blue: 1 - level, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    /// One frame's worth of mono PCM at 30 fps. No microphone or audio session.
    private func tone(at time: CMTime) throws -> AudioChunk {
        let count = 1470
        var format = AudioStreamBasicDescription(mSampleRate: 44_100, mFormatID: kAudioFormatLinearPCM,
                                                 mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
                                                 mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2,
                                                 mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0)
        var description: CMAudioFormatDescription?
        guard CMAudioFormatDescriptionCreate(allocator: nil, asbd: &format, layoutSize: 0, layout: nil,
                                             magicCookieSize: 0, magicCookie: nil, extensions: nil,
                                             formatDescriptionOut: &description) == noErr, let description else { throw MovieError.cannotWrite }
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: count * 2,
                                                 blockAllocator: kCFAllocatorDefault, customBlockSource: nil,
                                                 offsetToData: 0, dataLength: count * 2, flags: 0, blockBufferOut: &block) == noErr,
              let block else { throw MovieError.cannotWrite }
        let samples = (0..<count).map { Int16(2000 * sin(Double($0) * 2 * .pi / 98)) }
        let copied = samples.withUnsafeBytes { bytes in
            CMBlockBufferReplaceDataBytes(with: bytes.baseAddress!, blockBuffer: block, offsetIntoDestination: 0,
                                          dataLength: bytes.count)
        }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 44_100),
                                        presentationTimeStamp: time, decodeTimeStamp: .invalid)
        var size = 2
        var buffer: CMSampleBuffer?
        guard copied == noErr,
              CMSampleBufferCreateReady(allocator: nil, dataBuffer: block, formatDescription: description,
                                        sampleCount: count, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                                        sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &buffer) == noErr,
              let buffer, let chunk = AudioChunk(microphoneSample: buffer) else { throw MovieError.cannotWrite }
        return chunk
    }

    @Test func aSquareMovieKeepsItsAudioAndRejectsEarlyAndRepeatedSamples() async throws {
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appending(path: "square.mov")
        let writer = MovieWriter()
        let muted = dir.appending(path: "previous.mov")
        try await writer.start(url: muted)
        await writer.omitAudio(for: muted)
        #expect(try await writer.finish() == nil)
        try await writer.start(url: url)
        await writer.omitAudio(for: muted)
        let square = frame(0.4, width: 240)
        await writer.appendAudio(try tone(at: .zero), to: url)
        for index in 0..<30 {
            let time = CMTime(value: CMTimeValue(300 + index), timescale: 30)
            await writer.append(square, at: time, to: url)
            let audio = try tone(at: time)
            await writer.appendAudio(audio, to: url)
            if index == 5 {
                await writer.appendAudio(audio, to: url)
                await writer.appendAudio(try tone(at: .zero), to: url)
                let later = CMTime(value: 350, timescale: 30)
                await writer.appendAudio(try tone(at: later), to: dir.appending(path: "old.mov"))
                await writer.append(frame(1), at: later, to: url)
                await writer.append(square, at: .invalid, to: url)
            }
        }
        let result = try #require(try await writer.finish())
        #expect(abs(result.duration - 1) < 0.05)
        #expect(result.hasAudio)
        let asset = AVURLAsset(url: url)
        let video = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let audio = try #require(try await asset.loadTracks(withMediaType: .audio).first)
        #expect(try await video.load(.naturalSize) == CGSize(width: 240, height: 240))
        let picture = try await video.load(.timeRange)
        let sound = try await audio.load(.timeRange)
        #expect(abs((picture.start - sound.start).seconds) < 0.1)
        #expect(abs((picture.end - sound.end).seconds) < 0.1)
        #expect(sound.duration.seconds > 0.85)
    }

    @Test func aRetryCannotReplaceAnExistingMovieOrAbandonTheOneInProgress() async throws {
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let first = dir.appending(path: "one.mov")
        let second = dir.appending(path: "two.mov")
        let writer = MovieWriter()
        try await writer.start(url: first)
        await writer.append(frame(0), at: .zero, to: first)
        await #expect(throws: MovieError.cannotWrite) { try await writer.start(url: second) }
        await writer.append(frame(1), at: CMTime(value: 1, timescale: 30), to: first)
        _ = try #require(try await writer.finish())
        let original = try Data(contentsOf: first)
        await #expect(throws: MovieError.cannotWrite) { try await writer.start(url: first) }
        #expect(try Data(contentsOf: first) == original)
        try await writer.start(url: second)
        // The previous render finished after the next press. The second clip is still empty.
        await writer.append(frame(1), at: CMTime(value: 2, timescale: 30), to: first)
        #expect(try await writer.finish() == nil)
        #expect(!FileManager.default.fileExists(atPath: second.path))
    }

    @Test func framesBecomeAPlayableMovieOfTheRightLengthAndSize() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = MovieWriter()
        try await writer.start(url: url)
        for index in 0..<30 {
            let time = CMTime(value: CMTimeValue(1000 + index), timescale: 30)
            await writer.append(frame(CGFloat(index) / 30), at: time, to: url)
        }
        let result = try #require(try await writer.finish())
        #expect(result.duration > 0.8 && result.duration < 1.2)
        #expect(!result.hasAudio)

        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        #expect(duration > 0.8 && duration < 1.3)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let size = try await track.load(.naturalSize)
        #expect(size == CGSize(width: 320, height: 240))
    }

    @Test(arguments: [-1, 0, 1, 2, 3])
    func aTurnedClipKeepsItsFramesAndStartsAtTheOrigin(turns: Int) async throws {
        let folder = tempDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let writer = MovieWriter(), url = folder.appending(path: "turned.mov")
        try await writer.start(url: url, turns: turns)
        for index in 0..<10 {
            await writer.append(frame(0.5), at: CMTime(value: CMTimeValue(index), timescale: 30), to: url)
        }
        _ = try #require(try await writer.finish())
        let track = try #require(try await AVURLAsset(url: url).loadTracks(withMediaType: .video).first)
        let (size, transform) = try await track.load(.naturalSize, .preferredTransform)
        #expect(size == CGSize(width: 320, height: 240))
        let shown = CGRect(origin: .zero, size: size).applying(transform)
        #expect(shown == CGRect(origin: .zero, size: turns.isMultiple(of: 2) ? size : CGSize(width: 240, height: 320)))
        #expect(transform.isIdentity == (turns == 0))
        #expect(await MovieWriter.turns(ofMovieAt: url) == (turns + 4) % 4)
    }

    @Test(arguments: [false, true])
    func liveMicrophoneDoesNotStarveVideoAfterTheStartChime(dropout: Bool) async throws {
        let folder = tempDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let writer = MovieWriter(), url = folder.appending(path: "live.mov")
        try await writer.start(url: url)
        let frames = [frame(0.2, width: 960, height: 720), frame(0.8, width: 960, height: 720)]
        let clock = ContinuousClock(), start = clock.now
        // Like the device, feed sound independently even when the video reader is busy.
        // The first 0.55 seconds of sound are suppressed for the shutter chime.
        async let microphone: Void = {
            for index in 17..<180 {
                try await clock.sleep(until: start + .seconds(Double(index) / 30))
                // A one-second interruption must leave later sound at its original time.
                if dropout && (60..<90).contains(index) { continue }
                let time = CMTime(value: Int64(900 + index), timescale: 30)
                await writer.appendAudio(try tone(at: time), to: url)
            }
        }()
        for index in 0..<180 {
            try await clock.sleep(until: start + .seconds(Double(index) / 30))
            let time = CMTime(value: Int64(900 + index), timescale: 30)
            await writer.append(frames[index % 2], at: time, to: url)
        }
        try await microphone
        let result = try #require(try await writer.finish())
        #expect(result.hasAudio)
        let asset = AVURLAsset(url: url)
        let video = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let audio = try #require(try await asset.loadTracks(withMediaType: .audio).first)
        let sound = try await audio.load(.timeRange)
        #expect(abs(sound.end.seconds - 6) < 0.15)
        #expect(sound.duration.seconds > 5)

        // A file can be six seconds long while showing one picture for a second.
        // Read actual presentation times, allowing for H.264 frame reordering.
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: video, outputSettings: nil)
        let provider = reader.outputProvider(for: output)
        try reader.start()
        var times = Set<Double>()
        while let sample = try await provider.next() {
            // The reader can also deliver untimed marker buffers.
            let time = sample.presentationTimeStamp
            if time.isNumeric { times.insert(time.seconds) }
        }
        let sorted = times.sorted()
        #expect(sorted.count >= 170)
        let last = try #require(sorted.last)
        #expect(last > 5.85)
        let gaps = zip(sorted.dropFirst(), sorted).map(-)
        let longestGap = try #require(gaps.max())
        #expect(longestGap < 0.2)
    }

    @Test(arguments: [true, false])
    func twelveSecondsWithoutAnyMicrophoneSamplesReachTheEndOfTheMovie(micDenied: Bool) async throws {
        let folder = tempDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let writer = MovieWriter(), url = folder.appending(path: "silent.mov")
        try await writer.start(url: url)
        if micDenied { await writer.omitAudio(for: url) }
        let frames = [frame(0.2), frame(0.8)]
        for index in 0..<360 {
            await writer.append(frames[index % 2], at: CMTime(value: Int64(900 + index), timescale: 30), to: url)
        }
        let result = try #require(try await writer.finish())
        #expect(!result.hasAudio)
        let movie = AVURLAsset(url: url)
        let track = try #require(try await movie.loadTracks(withMediaType: .video).first)
        let range = try await track.load(.timeRange)
        #expect(abs(result.duration - 12) < 0.1, "Reported \(result.duration) seconds")
        #expect(abs(range.duration.seconds - 12) < 0.1, "Encoded \(range.duration.seconds) seconds")
        #expect(try await track.load(.nominalFrameRate) > 29)
        if micDenied { #expect(try await movie.loadTracks(withMediaType: .audio).isEmpty) }
    }

    @Test func aRecordingWithNoFramesLeavesNothingBehind() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).mov")
        let writer = MovieWriter()
        try await writer.start(url: url)
        #expect(try await writer.finish() == nil)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }
}
