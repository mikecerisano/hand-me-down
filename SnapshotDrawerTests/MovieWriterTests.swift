import AVFoundation
import CoreGraphics
import Testing
@testable import SnapshotDrawer

@Suite struct MovieWriterTests {
    private func frame(_ level: CGFloat, width: Int = 320, height: Int = 240) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(srgbRed: level, green: 0.3, blue: 1 - level, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    @Test func framesBecomeAPlayableMovieOfTheRightLengthAndSize() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).mov")
        let writer = MovieWriter()
        try await writer.start(url: url)
        for index in 0..<30 {
            await writer.append(frame(CGFloat(index) / 30), at: CMTime(value: CMTimeValue(1000 + index), timescale: 30))
        }
        let length = try #require(await writer.finish())
        #expect(length > 0.8 && length < 1.2)

        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        #expect(duration > 0.8 && duration < 1.3)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let size = try await track.load(.naturalSize)
        #expect(size == CGSize(width: 320, height: 240))
    }

    @Test func aRecordingWithNoFramesLeavesNothingBehind() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).mov")
        let writer = MovieWriter()
        try await writer.start(url: url)
        #expect(await writer.finish() == nil)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }
}
