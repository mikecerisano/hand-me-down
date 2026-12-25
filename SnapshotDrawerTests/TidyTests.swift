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
        var grouping = TidyGrouping()
        for picture in [a, d, b, c] {
            grouping.append(picture) { x, y in x == d.id || y == d.id ? 1 : 0.1 }
        }
        let groups = grouping.moments
        #expect(groups.count == 1)
        #expect(Set(groups[0].prints.map(\.id)) == Set([a.id, b.id]))
        #expect(groups[0].keeper == b.id)
    }

    @Test func unknownDistanceDoesNotGroup() {
        var groups = TidyGrouping()
        groups.append(value(0)) { _, _ in nil }
        groups.append(value(1)) { _, _ in nil }
        #expect(groups.moments.isEmpty)
    }

    @Test func removingProtectedPrintsRecomputesTheSuggestedKeeper() throws {
        let first = value(0), best = value(1, score: 3), next = value(2, score: 2)
        let moment = TidyMoment(prints: [first, best, next])
        let updated = try #require(moment.eligible(in: [first.id, next.id]))
        #expect(updated.id == moment.id && updated != moment)
        #expect(updated.keeper == next.id)
        #expect(moment.eligible(in: [first.id]) == nil)
    }

    @Test func exactMinuteCountsButTheNextFrameStartsANewGroup() {
        let first = value(0), last = value(60), after = value(60.01)
        var groups = TidyGrouping()
        var evicted: [UUID] = []
        for picture in [first, last, after] {
            groups.append(picture, expire: { evicted.append($0) }) { _, _ in 0 }
        }
        #expect(evicted == [first.id, last.id])
        #expect(groups.moments.map { $0.prints.map(\.id) } == [[first.id, last.id]])
    }

    @Test func expiringOneGroupLeavesAnotherFromTheSameMinuteOpen() {
        let a = value(0), b = value(40), c = value(50), d = value(61)
        var groups = TidyGrouping()
        var evicted: [UUID] = []
        for picture in [a, b, c, d] {
            groups.append(picture, expire: { evicted.append($0) }) { x, y in
                x == b.id && y == a.id ? 1 : 0
            }
        }
        #expect(evicted == [a.id, c.id])
        #expect(groups.moments.map { $0.prints.map(\.id) } == [[a.id, c.id], [b.id, d.id]])
    }

    @Test func closeNeighboursCannotBridgeTwoDifferentPictures() {
        let a = value(0), b = value(1), c = value(2)
        var groups = TidyGrouping()
        for picture in [a, b, c] {
            groups.append(picture) { x, y in x == c.id && y == b.id ? 1 : 0 }
        }
        #expect(groups.moments.map { $0.prints.map(\.id) } == [[a.id, b.id]])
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
    @Test func correctedCaptureTimeRefreshesTidyAndOnlyDatedPrints() async throws {
        let folder = tempDirectory(), domain = "tidy-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer {
            defaults.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: folder)
        }
        let library = PhotoLibrary(directory: folder)
        let first = try await library.add(original: Data([1]), fileExtension: "heic", capturedAt: .now,
                                          cameraID: "instant", flashFired: false, dateStampOn: true)
        let model = ScrapbookModel(library: library, defaults: defaults)
        await model.reload()
        let initial = model.tidyCandidates
        var corrected = PhotoRecord(id: first.id, capturedAt: first.capturedAt.addingTimeInterval(-86400),
                                    cameraID: first.cameraID, lookID: first.lookID, flashFired: false,
                                    dateStampOn: true, originalFilename: first.originalFilename,
                                    balanceBacklight: first.balanceBacklight)
        corrected.film = first.film
        try await library.addFacts(first.id) { [corrected] in $0 = corrected }
        await model.reload()
        #expect(initial.map(\.id) == model.tidyCandidates.map(\.id))
        #expect(initial != model.tidyCandidates)
        #expect(PrintCache.key(first) != PrintCache.key(corrected))
        var undated = first, revised = corrected
        undated.dateStampOn = false
        revised.dateStampOn = false
        #expect(PrintCache.key(undated) == PrintCache.key(revised))
        revised.balanceBacklight = false
        #expect(PrintCache.key(undated) != PrintCache.key(revised))
    }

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
        let candidates = model.tidyCandidates
        #expect(candidates.map(\.id) == [other.id])
        await model.write("Behind the library", on: other.id)
        #expect(model.tidyCandidates == candidates)
        await model.tidy()
        #expect(model.tidyRejects == [other.id])
        #expect(!model.tidyMoments.flatMap(\.prints).contains { $0.id == starred.id })
        await model.resolveTidy(removing: [starred.id, other.id])
        #expect(model.records.map(\.id) == [starred.id])
        #expect(try Data(contentsOf: await library.originalURL(for: starred)) == Data([1]))
    }

    /// Keeping a whole group settles it: none of them is removed, and none is suggested again.
    @Test func keepingAllOfAGroupLeavesEveryPrintAndSettlesTheGroup() async throws {
        let library = PhotoLibrary(directory: tempDirectory())
        var ids: [UUID] = []
        for index in 0..<3 {
            ids.append(try await library.add(original: Data(contentsOf: fixture("scene.heic")), fileExtension: "heic",
                                             capturedAt: Date(timeIntervalSince1970: Double(index)), cameraID: "toy",
                                             flashFired: false, dateStampOn: false).id)
        }
        let model = ScrapbookModel(library: library, defaults: UserDefaults(suiteName: "tidy-\(UUID())")!)
        await model.reload()
        #expect(model.tidyCandidates.count == 3)
        #expect(await model.resolveTidy(removing: [], keeping: Set(ids)))
        #expect(Set(model.records.map(\.id)) == Set(ids))
        #expect(model.tidyCandidates.isEmpty)
    }

    @Test func aGroupKeepsTheLastOnePickedInItWhateverElseLeaves() throws {
        func value(_ seconds: Double, score: Double) -> TidyValue {
            TidyValue(id: UUID(), time: Date(timeIntervalSince1970: seconds), score: score, sharpness: 0.1, brightness: 0.5)
        }
        let first = value(0, score: 1), best = value(1, score: 3), picked = value(2, score: 2)
        let moment = TidyMoment(prints: [first, best, picked])
        #expect(TidyPile.keeper(of: moment, picks: []) == best.id)
        #expect(TidyPile.keeper(of: moment, picks: [first.id, picked.id, UUID()]) == picked.id)
        // The first print names the group. When it is starred elsewhere, the pick still stands.
        let smaller = try #require(moment.eligible(in: [best.id, picked.id]))
        #expect(smaller.id != moment.id)
        #expect(TidyPile.keeper(of: smaller, picks: [picked.id]) == picked.id)
        #expect(TidyPile.keeper(of: smaller, picks: [first.id]) == best.id)
    }

    @Test func thePrintOnTopIsTheOnePickedUntilItLeavesThePile() {
        let a = UUID(), b = UUID(), c = UUID()
        #expect(TidyPile.shown(nil, in: [a, b]) == a)
        #expect(TidyPile.shown(b, in: [a, b]) == b)
        #expect(TidyPile.shown(b, in: [a, c]) == a, "kept or removed, it gives way to the next")
        #expect(TidyPile.shown(b, in: []) == nil)
    }
}
