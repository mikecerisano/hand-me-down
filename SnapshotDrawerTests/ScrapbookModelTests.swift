import Foundation
import Testing
@testable import SnapshotDrawer

@MainActor @Suite struct ScrapbookModelTests {
    /// A shot still being saved when the phone opens must show up once it lands.
    @Test func aPhotoSavedAfterTheGridLoadedAppears() async throws {
        let library = PhotoLibrary(directory: tempDirectory())
        let model = ScrapbookModel(library: library, defaults: UserDefaults(suiteName: "drawer-\(UUID().uuidString)")!)
        await model.reload()
        #expect(model.records.isEmpty)
        let watching = Task { await model.watch() }
        defer { watching.cancel() }
        try await Task.sleep(for: .milliseconds(20))

        _ = try await library.add(original: Data([1]), fileExtension: "heic", capturedAt: .now,
                                  cameraID: "pink-compact", flashFired: false, dateStampOn: true)
        try await Task.sleep(for: .milliseconds(150))
        #expect(model.records.count == 1)
    }

    private func add(_ library: PhotoLibrary, at date: Date) async throws -> PhotoRecord {
        try await library.add(original: Data([1]), fileExtension: "heic", capturedAt: date,
                              cameraID: "pink-compact", flashFired: false, dateStampOn: true)
    }

    @Test func picturesTakenSinceTheDrawerWasLastOpenedAreFresh() async throws {
        let library = PhotoLibrary(directory: tempDirectory())
        let defaults = UserDefaults(suiteName: "drawer-\(UUID().uuidString)")!
        let old = try await add(library, at: .now.addingTimeInterval(-3600))
        for extra in 1...12 { _ = try await add(library, at: .now.addingTimeInterval(-3600 - Double(extra))) }

        // The first ever look: a full drawer does not all rain down.
        let first = ScrapbookModel(library: library, defaults: defaults)
        await first.reload()
        #expect(first.fresh.isEmpty)

        // Close the phone, take a picture, open it again.
        try await Task.sleep(for: .milliseconds(30))
        let new = try await add(library, at: .now)
        let second = ScrapbookModel(library: library, defaults: defaults)
        await second.reload()
        #expect(second.fresh == [new.id])
        #expect(!second.fresh.contains(old.id))

        // Once it has landed it is no longer fresh, and the next look finds nothing new.
        second.settled(new.id)
        #expect(second.fresh.isEmpty)
        let third = ScrapbookModel(library: library, defaults: defaults)
        await third.reload()
        #expect(third.fresh.isEmpty)
    }

    @Test func theVeryFirstPicturesArriveTheFirstTimeTheDrawerIsOpened() async throws {
        let library = PhotoLibrary(directory: tempDirectory())
        let defaults = UserDefaults(suiteName: "drawer-\(UUID().uuidString)")!
        let only = try await add(library, at: .now)
        let drawer = ScrapbookModel(library: library, defaults: defaults)
        await drawer.reload()
        #expect(drawer.fresh == [only.id])
        #expect(drawer.soloArrival?.id == only.id, "a first picture comes out of the slot on its own")
    }

    @Test func printsKeepTheSameSmallTiltEveryTime() {
        let id = UUID()
        #expect(Tilted.angle(for: id) == Tilted.angle(for: id))
        #expect(abs(Tilted.angle(for: id)) <= 3.5)
    }

    @Test func exactlyOneNewPictureGetsTheFullSizeArrivalAndSeveralDoNot() async throws {
        let library = PhotoLibrary(directory: tempDirectory())
        let defaults = UserDefaults(suiteName: "drawer-\(UUID().uuidString)")!
        for extra in 0...12 { _ = try await add(library, at: .now.addingTimeInterval(-3600 - Double(extra))) }
        let first = ScrapbookModel(library: library, defaults: defaults)
        await first.reload()
        #expect(first.soloArrival == nil, "nothing new, nothing to present")

        try await Task.sleep(for: .milliseconds(30))
        let one = try await add(library, at: .now)
        let second = ScrapbookModel(library: library, defaults: defaults)
        await second.reload()
        #expect(second.soloArrival?.id == one.id)
        second.settled(one.id)
        #expect(second.soloArrival == nil)

        try await Task.sleep(for: .milliseconds(30))
        _ = try await add(library, at: .now)
        try await Task.sleep(for: .milliseconds(5))
        _ = try await add(library, at: .now)
        let third = ScrapbookModel(library: library, defaults: defaults)
        await third.reload()
        #expect(third.fresh.count == 2)
        #expect(third.soloArrival == nil, "several new pictures rain onto the desk instead")
        // As they settle one by one, the last of several must not be mistaken for a lone arrival.
        let ids = Array(third.fresh)
        third.settled(ids[0])
        #expect(third.fresh.count == 1)
        #expect(third.soloArrival == nil, "the last of a batch is not a lone new picture")
    }
}

@MainActor @Suite struct SaveToPhotosTests {
    /// Photos runs its change on a queue of its own. A change tied to the main thread stops the app there.
    /// Needs Photos access on the simulator, which scripts/test.sh grants.
    @Test func aPrintWithWritingOnItSavesToPhotos() async throws {
        let library = PhotoLibrary(directory: tempDirectory())
        let record = try await library.add(original: Data(contentsOf: fixture("scene.heic")), fileExtension: "heic",
                                           capturedAt: .now, cameraID: "pink-compact", flashFired: false, dateStampOn: true)
        let model = ScrapbookModel(library: library, defaults: UserDefaults(suiteName: "drawer-\(UUID().uuidString)")!)
        await model.reload()
        await model.write("At the beach", on: record.id)
        let written = try #require(model.records.first)
        #expect(await model.saveToPhotos(written))
    }
}

@Suite struct LockScreenShotsTests {
    @Test func picturesTakenFromTheLockScreenComeIntoTheDrawerOldestFirstAndLeaveTheirFolder() async throws {
        let folder = tempDirectory()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let picture = try Data(contentsOf: fixture("scene.heic"))
        for (name, age) in [("b", -10.0), ("a", -60.0)] {
            let url = folder.appending(path: "\(name).heic")
            try picture.write(to: url)
            try FileManager.default.setAttributes([.creationDate: Date.now.addingTimeInterval(age)], ofItemAtPath: url.path)
        }
        try Data("not a picture".utf8).write(to: folder.appending(path: "notes.txt"))

        let library = PhotoLibrary(directory: tempDirectory())
        #expect(await LockScreenShots.take(from: folder, into: library))
        let kept = await library.all()
        #expect(kept.count == 2)
        #expect(kept.allSatisfy { $0.cameraID == "pink-compact" })
        #expect(Set(kept.map { Int($0.capturedAt.timeIntervalSinceNow.rounded() / 10) }) == [-1, -6])
        let left = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(left == ["notes.txt"])
    }
}

@MainActor @Suite struct BringInTests {
    @Test func aPictureFromElsewhereIsPrintedByTheCameraInHandAndSomethingThatIsNotAPictureIsRefused() async throws {
        let library = PhotoLibrary(directory: tempDirectory())
        let model = ScrapbookModel(library: library, defaults: UserDefaults(suiteName: "drawer-\(UUID().uuidString)")!)
        let record = try #require(await model.bringIn(Data(contentsOf: fixture("scene.heic")), fileExtension: "HEIC", camera: "toy"))
        #expect(record.cameraID == "toy")
        #expect(model.records.count == 1)
        await model.loadThumbnail(for: record)
        #expect(model.thumbnails[record.id] != nil)

        #expect(await model.bringIn(Data("not a picture".utf8), fileExtension: "jpg", camera: "toy") == nil)
        #expect(model.records.count == 1)
    }
}

@MainActor @Suite struct FindsTests {
    private func finds() -> Finds { Finds(defaults: UserDefaults(suiteName: "finds-\(UUID().uuidString)")!, everything: false) }

    @Test func threeCamerasAreReadyFromTheStartAndTheRowWrapsWithinThem() {
        let finds = finds()
        #expect(finds.cameras.map(\.id) == ["pink-compact", "disposable", "instant"])
        #expect(finds.camera(after: "pink-compact", by: 1).id == "disposable")
        #expect(finds.camera(after: "pink-compact", by: -1).id == "instant")
    }

    @Test func aCameraTurnsUpEveryThreePicturesAndJoinsTheRowOnceKept() {
        let finds = finds()
        #expect(finds.lying(pictures: 2) == nil)
        #expect(finds.lying(pictures: 3)?.id == "flip-phone")
        finds.keep("flip-phone")
        #expect(finds.cameras.contains { $0.id == "flip-phone" })
        #expect(finds.lying(pictures: 5) == nil)
        #expect(finds.lying(pictures: 6)?.id == "bw-rangefinder")
        for id in Finds.hidden { finds.keep(id) }
        #expect(finds.lying(pictures: 500) == nil)
        #expect(finds.cameras.count == CameraCatalog.all.count)
    }

    @Test func whatWasFoundIsRemembered() {
        let defaults = UserDefaults(suiteName: "finds-\(UUID().uuidString)")!
        Finds(defaults: defaults, everything: false).keep("toy")
        #expect(Finds(defaults: defaults, everything: false).found.contains("toy"))
    }
}

@MainActor @Suite struct InstantFireTests {
    @Test func aPlainCopySavesToPhotosToo() async throws {
        let library = PhotoLibrary(directory: tempDirectory())
        let record = try await library.add(original: Data(contentsOf: fixture("scene.heic")), fileExtension: "heic",
                                           capturedAt: .now, cameraID: "toy", flashFired: false, dateStampOn: false)
        let model = ScrapbookModel(library: library, defaults: UserDefaults(suiteName: "drawer-\(UUID().uuidString)")!)
        #expect(await model.saveToPhotos(record, plain: true))
    }

    @Test func dimLightIsAHighSensorGainOrASlowShutter() {
        #expect(!DeviceCamera.isDim(iso: 100, highestISO: 6400, shutter: 1.0 / 120))
        #expect(DeviceCamera.isDim(iso: 3200, highestISO: 6400, shutter: 1.0 / 60))
        #expect(DeviceCamera.isDim(iso: 400, highestISO: 6400, shutter: 1.0 / 15))
    }
}
