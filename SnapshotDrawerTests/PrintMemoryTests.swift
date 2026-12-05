import Foundation
import Testing
@testable import SnapshotDrawer

@Suite struct PrintMemoryTests {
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
