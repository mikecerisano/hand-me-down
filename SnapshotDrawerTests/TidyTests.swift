import CoreGraphics
import Foundation
import Testing
@testable import SnapshotDrawer

struct TidyTests {
    private func value(_ seconds: Double, score: Double = 1, sharpness: Double = 0.1, brightness: Double = 0.5) -> TidyValue {
        TidyValue(id: UUID(), time: Date(timeIntervalSince1970: seconds), score: score, sharpness: sharpness, brightness: brightness)
    }

    @Test func groupsOnlyCloseAndSimilarPicturesAndPicksTheBest() {
        let a = value(0), b = value(30, score: 3), c = value(61), d = value(20)
        let groups = TidyGrouping.moments([a, b, c, d]) { x, y in
            x == d.id || y == d.id ? 1 : 0.1
        }
        #expect(groups.count == 1)
        #expect(Set(groups[0].prints.map(\.id)) == Set([a.id, b.id]))
        #expect(groups[0].keeper == b.id)
    }

    @Test func unknownDistanceDoesNotGroup() {
        #expect(TidyGrouping.moments([value(0), value(1)]) { _, _ in nil }.isEmpty)
    }

    @Test func darkOrVeryUnsharpPicturesAreDuds() {
        #expect(value(0, brightness: 0.01).isDud)
        #expect(value(0, sharpness: 0.00001).isDud)
        #expect(!value(0).isDud)
    }

    @Test func flatBlackImageHasNoLightOrEdges() throws {
        let bytes = [UInt8](repeating: 0, count: 16 * 16)
        let provider = try #require(CGDataProvider(data: Data(bytes) as CFData))
        let image = try #require(CGImage(width: 16, height: 16, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: 16, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let measures = try #require(TidyEngine.measures(image))
        #expect(measures.brightness == 0)
        #expect(measures.sharpness == 0)
    }

    @Test func greyCopiesTellTheSameViewFromADifferentOne() {
        let view = Data((0..<256).map { UInt8($0) }), nudged = Data((0..<256).map { UInt8(min(255, $0 + 6)) })
        let elsewhere = Data((0..<256).map { UInt8(255 - $0) })
        #expect(TidyGrouping.difference(view, nudged) < TidyLimits.difference)
        #expect(TidyGrouping.difference(view, elsewhere) > TidyLimits.difference)
    }
}

@MainActor @Suite struct TidyStarTests {
    @Test func starredPrintsAreNeitherSuggestedNorRemoved() async throws {
        let folder = tempDirectory()
        let library = PhotoLibrary(directory: folder)
        let starred = try await library.add(original: Data([1]), fileExtension: "jpg", capturedAt: .now,
                                            cameraID: "toy", flashFired: false, dateStampOn: false)
        let other = try await library.add(original: Data([2]), fileExtension: "jpg", capturedAt: .now,
                                          cameraID: "toy", flashFired: false, dateStampOn: false)
        try await library.addFacts(starred.id) { $0.starred = true }
        let directory = await library.tidyDirectory()
        let cache = directory.appending(path: "Tidy")
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        let analysis: [String: Any] = ["feature": "", "small": Data(repeating: 0, count: 256).base64EncodedString(),
                                       "score": 0, "sharpness": 0, "brightness": 0]
        let data = try JSONSerialization.data(withJSONObject: analysis)
        for id in [starred.id, other.id] { try data.write(to: cache.appending(path: "\(id.uuidString).json")) }
        let model = ScrapbookModel(library: library, defaults: UserDefaults(suiteName: "tidy-\(UUID())")!)
        await model.reload()
        await model.tidy()
        #expect(model.tidyRejects == [other.id])
        #expect(!model.tidyMoments.flatMap(\.prints).contains { $0.id == starred.id })
        await model.deleteFromTidy([starred.id, other.id])
        #expect(model.records.map(\.id) == [starred.id])
        #expect(try Data(contentsOf: await library.originalURL(for: starred)) == Data([1]))
    }
}
