import Foundation
import CoreLocation
import ImageIO
import Testing
import UIKit
@testable import SnapshotDrawer

@Suite struct PrintMemoryTests {
    @MainActor @Test func aLaterFlipCanFillOnlyTheMissingLocation() async throws {
        let folder = tempDirectory(), domain = "place-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer {
            defaults.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: folder)
        }
        let library = PhotoLibrary(directory: folder)
        let photo = try await library.add(original: Data([1]), fileExtension: "heic", capturedAt: .now,
                                          cameraID: "instant", flashFired: false, dateStampOn: false, coordinate: (12, -53))
        try await library.addFacts(photo.id) {
            $0.memoryComplete = true
            $0.memoryTitle = "Sunday"
            $0.peopleCount = 2
        }
        let model = ScrapbookModel(library: library, defaults: defaults)
        await model.reload()
        await model.remember(photo.id) { _, _ in nil }
        #expect(model.records.first?.placeName == nil)
        await model.remember(photo.id) { lat, lon in
            #expect(lat == 12 && lon == -53)
            return "Test place"
        }
        await model.remember(photo.id) { _, _ in Issue.record("Repeated a completed lookup"); return nil }
        let saved = try #require(try await PhotoLibrary(directory: folder).checkedRecords().first)
        #expect(saved.placeName == "Test place")
        #expect(saved.memoryTitle == "Sunday" && saved.peopleCount == 2 && saved.memoryComplete == true)
    }

    @MainActor @Test func theNextFlipRetriesAnUnavailableOriginalAndKeepsTheCaption() async throws {
        let directory = tempDirectory()
        let domain = "flip-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer {
            defaults.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: directory)
        }
        let library = PhotoLibrary(directory: directory)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 128, height: 128)).pngData { context in
            UIColor.orange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 128, height: 128))
        }
        let record = try await library.add(original: image, fileExtension: "png", capturedAt: .now,
                                           cameraID: "instant", flashFired: false, dateStampOn: false)
        let url = await library.originalURL(for: record)
        let hidden = directory.appending(path: "in-transit.png")
        try FileManager.default.moveItem(at: url, to: hidden)
        let model = ScrapbookModel(library: library, defaults: defaults)
        await model.reload()
        await model.remember(record.id)
        let pending = try #require(try await library.checkedRecords().first)
        #expect(pending.memoryComplete == nil && pending.memoryTitle == nil)

        try await library.addFacts(record.id) { $0.caption = "Sunday" }
        try FileManager.default.moveItem(at: hidden, to: url)
        await model.reload()
        await model.remember(record.id)
        let reopened = PhotoLibrary(directory: directory)
        let result = try #require(try await reopened.checkedRecords().first)
        #expect(result.memoryComplete == true)
        #expect(result.caption == "Sunday" && result.memoryTitle == nil)
        #expect(try Data(contentsOf: url) == image)
    }

    @Test func locationRequiresAnExplicitGrant() {
        #expect(!PrintLocation.permitsLocation(.notDetermined))
        #expect(!PrintLocation.permitsLocation(.restricted))
        #expect(!PrintLocation.permitsLocation(.denied))
        #expect(PrintLocation.permitsLocation(.authorizedWhenInUse))
        #expect(PrintLocation.permitsLocation(.authorizedAlways))
    }

    @Test func importedCoordinatesRequireValidMagnitudesAndHemispheres() throws {
        var gps: [CFString: Any] = [
            kCGImagePropertyGPSLatitude: 32.5, kCGImagePropertyGPSLatitudeRef: "s",
            kCGImagePropertyGPSLongitude: 71.1, kCGImagePropertyGPSLongitudeRef: "W"
        ]
        let coordinate = try #require(PrintMemory.coordinate(gps))
        #expect(coordinate.0 == -32.5 && coordinate.1 == -71.1)
        gps[kCGImagePropertyGPSLongitudeRef] = nil
        #expect(PrintMemory.coordinate(gps) == nil)
        gps[kCGImagePropertyGPSLongitudeRef] = "E"
        gps[kCGImagePropertyGPSLongitude] = 181.0
        #expect(PrintMemory.coordinate(gps) == nil)
        gps[kCGImagePropertyGPSLongitude] = Double.nan
        #expect(PrintMemory.coordinate(gps) == nil)
        gps[kCGImagePropertyGPSLongitude] = 0.0
        gps[kCGImagePropertyGPSLatitude] = -5.0
        #expect(PrintMemory.coordinate(gps) == nil)
    }

    @Test func titleUsesOnlyTheFacts() {
        #expect(PrintMemory.title(place: "Griffith Park, Los Angeles", day: "afternoon", labels: []) == "Afternoon at Griffith Park, Los Angeles")
        #expect(PrintMemory.title(place: nil, day: "evening", labels: ["cake", "candle"]) == "Cake And Candle in the evening")
        #expect(PrintMemory.title(place: nil, day: "morning", labels: []) == "Morning")
    }

    @Test func filtersUncertainAndVagueLabels() {
        let found = PrintMemory.labels([("scene", 0.99), ("cake", 0.9), ("dog", 0.3), ("cake", 0.8), ("candle", 0.8), ("tree", 0.9)])
        #expect(found == ["cake", "candle"])
    }

    @Test func oldRecordHasNoMemoryFields() throws {
        let json = #"{"id":"0D473EED-FEA3-4CFB-9347-ECB782F87222","capturedAt":786400000,"cameraID":"pink-compact","lookID":"pink-compact","flashFired":false,"dateStampOn":true,"originalFilename":"old.dng"}"#
        let record = try JSONDecoder().decode(PhotoRecord.self, from: Data(json.utf8))
        #expect(record.printNumber == nil && record.latitude == nil && record.longitude == nil)
        #expect(record.placeName == nil && record.memoryTitle == nil && record.peopleCount == nil && record.memoryComplete == nil)
    }

    @Test func numbersStayWithEachCameraAfterDeletion() async throws {
        let library = PhotoLibrary(directory: tempDirectory())
        func add(_ camera: String) async throws -> PhotoRecord {
            try await library.add(original: Data([1]), fileExtension: "jpg", capturedAt: .now,
                                  cameraID: camera, flashFired: false, dateStampOn: false)
        }
        let first = try await add("a")
        try await library.numberPrint(first.id)
        let other = try await add("b")
        try await library.numberPrint(other.id)
        let second = try await add("a")
        try await library.numberPrint(second.id)
        let records = await library.all()
        #expect(records.first { $0.id == first.id }?.printNumber == 1)
        #expect(records.first { $0.id == other.id }?.printNumber == 1)
        #expect(records.first { $0.id == second.id }?.printNumber == 2)
        try await library.delete(second.id)
        let third = try await add("a")
        try await library.numberPrint(third.id)
        #expect(await library.all().first { $0.id == third.id }?.printNumber == 3)
    }
}
