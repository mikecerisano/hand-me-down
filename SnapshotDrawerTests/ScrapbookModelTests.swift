import SwiftUI
import Foundation
import Testing
@testable import SnapshotDrawer

@Suite struct PhotoSaveBatchTests {
    @Test func switchingBetweenOriginalsAndPrintsKeepsSeparateRetriesAndOneVideo() {
        let photo = UUID(), other = UUID(), video = UUID()
        var batch = PhotoSaveBatch(selection: [photo, other, video])
        batch.begin(.originals)
        batch.record(.saved, for: video, isVideo: true)
        batch.record(.saved, for: photo)
        batch.record(.failed, for: other)
        #expect(batch.retryCount(for: .originals) == 1)
        #expect(batch.retryCount(for: .prints) == nil)
        batch.begin(.prints)
        #expect(batch.remaining == [photo, other])
        #expect(batch.failure == nil)
        batch.record(.saved, for: other)
        batch.begin(.originals)
        #expect(batch.remaining == [other])
        batch.record(.saved, for: other)
        #expect(batch.retryCount(for: .originals) == 0)
        #expect(batch.retryCount(for: .prints) == 1)
        #expect(batch.message == "Saved 3 to Photos.")
    }

    @Test func retryKeepsSuccessfulPhotosOutOfTheNextAttempt() {
        let one = UUID(), two = UUID(), three = UUID()
        var batch = PhotoSaveBatch(selection: [one, two, three])
        batch.record(.saved, for: one)
        batch.record(.unreadable, for: two)
        batch.record(.saved, for: three)
        #expect(batch.remaining == [two])
        #expect(batch.message.contains("2 of 3"))
        #expect(!batch.message.contains("Settings"))
        batch.record(.saved, for: two)
        #expect(batch.remaining.isEmpty)
        #expect(batch.message == "Saved 3 to Photos.")
    }

    @Test func deniedAccessKeepsUnattemptedItemsForRetry() {
        let one = UUID(), two = UUID()
        var batch = PhotoSaveBatch(selection: [one, two])
        batch.record(.noAccess, for: one)
        #expect(batch.remaining == [one, two])
        #expect(batch.message.contains("Settings"))
        batch.record(.saved, for: UUID())
        #expect(batch.saved.isEmpty)
    }
}

@MainActor @Suite struct ScrapbookModelTests {
    @Test func layoutReusesGroupsUntilRecordsFiltersOrLocalDayChange() async throws {
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let library = PhotoLibrary(directory: dir)
        let model = ScrapbookModel(library: library, defaults: UserDefaults(suiteName: UUID().uuidString)!)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        let now = Date(timeIntervalSince1970: 86400 * 10000 + 3600)
        let a = try await library.add(original: Data([1]), fileExtension: "jpg", capturedAt: now,
                                      cameraID: "instant", flashFired: false, dateStampOn: false)
        let b = try await library.add(original: Data([2]), fileExtension: "jpg", capturedAt: now.addingTimeInterval(-7200),
                                      cameraID: "camcorder", flashFired: false, dateStampOn: false)
        await model.reload()
        let layout = model.layout(camera: nil, starred: false, calendar: calendar, now: now)
        #expect(layout.days.map(\.title) == ["TODAY", "YESTERDAY"])
        #expect(layout.positions[b.id] == 1)
        #expect(model.layout(camera: nil, starred: false, calendar: calendar, now: now) === layout)
        try await library.setStars([b.id], to: true)
        await model.reload()
        #expect(model.layout(camera: nil, starred: false, calendar: calendar, now: now).starCount == 1)
        #expect(model.layout(camera: nil, starred: true, calendar: calendar, now: now).order == [b.id])
        #expect(model.layout(camera: "instant", starred: false, calendar: calendar, now: now).order == [a.id])
        let tomorrow = model.layout(camera: nil, starred: false, calendar: calendar, now: now.addingTimeInterval(86400))
        #expect(tomorrow.days.first?.title == "YESTERDAY")
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 4 * 3600))
        #expect(model.layout(camera: nil, starred: false, calendar: calendar, now: now).days.count == 1)
    }

    @Test func cameraSamplesFollowRecoveredLightButIgnoreCaptionsAndEdits() {
        var print = PhotoRecord(id: UUID(), capturedAt: .now, cameraID: "unknown", lookID: "unknown",
                                flashFired: false, dateStampOn: false, originalFilename: "recovered.heic")
        let source = ScrapbookModel.SampleSource(print)
        print.caption = "Tuesday"
        print.edits = Edits()
        print.edits?.brightness = 0.8
        print.lookID = PackCamera.storybook.rawValue
        #expect(ScrapbookModel.SampleSource(print) == source)
        print.balanceBacklight = true
        #expect(ScrapbookModel.SampleSource(print) != source)
    }

    @Test func unreadableBagSampleCanBeRetried() async throws {
        let folder = tempDirectory()
        let suite = "sample-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            try? FileManager.default.removeItem(at: folder)
            defaults.removePersistentDomain(forName: suite)
        }
        let library = PhotoLibrary(directory: folder)
        let record = try await library.add(original: Data([1]), fileExtension: "heic", capturedAt: .now,
                                           cameraID: "pink-compact", flashFired: false, dateStampOn: false)
        let model = ScrapbookModel(library: library, defaults: defaults)
        await model.reload()
        let camera = PackCamera.storybook.rawValue
        model.tune(camera, edits: Edits())
        for _ in 0..<200 where model.unavailablePreview == nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(model.unavailablePreview == camera)
        let url = await library.originalURL(for: record)
        try Data(contentsOf: fixture("scene.heic")).write(to: url, options: .atomic)
        model.tune(camera, edits: Edits(), comparisonChanged: true)
        #expect(model.unavailablePreview == nil)
        for _ in 0..<500 where model.tuningImage(for: camera) == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        let preview = try #require(model.tuningImage(for: camera))
        model.clearTuningDraft()
        #expect(model.tuningImage(for: camera) == nil)
        model.tune(camera, edits: Edits())
        #expect(model.tuningImage(for: camera) === preview)
        // Switching to a different ruler leaves the previous image hidden.
        let portrait = PackCamera.sitter.rawValue
        model.tune(portrait, edits: Edits())
        #expect(model.tuningImage(for: portrait) == nil)
        model.forgetTuning()
        #expect(model.tuningImage(for: camera) == nil)
        model.tune(camera, edits: Edits())
        #expect(model.tuningImage(for: camera) == nil)
        model.forgetTuning()
    }

    @Test func thumbnailMemoryKeepsRecentPrintsWithinItsByteBudget() throws {
        func image(height: Int) throws -> CGImage {
            let context = try #require(CGContext(data: nil, width: 16, height: height, bitsPerComponent: 8,
                                                 bytesPerRow: 64, space: CGColorSpaceCreateDeviceRGB(),
                                                 bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            return try #require(context.makeImage())
        }
        let small = try image(height: 1), double = try image(height: 2), oversized = try image(height: 4)
        var memory = ThumbnailMemory(byteLimit: 192)
        memory.keep(small, for: "a")
        memory.keep(double, for: "b")
        #expect(memory.image(for: "a") === small)
        memory.keep(double, for: "c")
        #expect(memory.image(for: "b") == nil)
        #expect(memory.image(for: "a") === small)
        memory.keep(small, for: "c")
        memory.keep(small, for: "d")
        #expect(memory.image(for: "a") === small)
        memory.keep(oversized, for: "d")
        #expect(memory.image(for: "d") == nil)
        #expect(memory.image(for: "c") === small)
    }

    /// A shot finishing between the first read and the start of the refresh loop must still appear.
    @Test func aPhotoSavedAfterTheGridLoadedAppears() async throws {
        let library = PhotoLibrary(directory: tempDirectory())
        let model = ScrapbookModel(library: library, defaults: UserDefaults(suiteName: "drawer-\(UUID().uuidString)")!)
        let watching = Task {
            await model.watch {
                #expect(model.records.isEmpty)
                do {
                    let shot = try await library.add(original: Data([1]), fileExtension: "heic", capturedAt: .now,
                                                     cameraID: "pink-compact", flashFired: false, dateStampOn: true)
                    try await library.numberPrint(shot.id)
                } catch { Issue.record(error) }
            }
        }
        defer { watching.cancel() }
        for _ in 0..<100 where model.records.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        #expect(model.records.count == 1)
        #expect(model.records.first?.printNumber == 1)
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

    @Test func openingWhileRecordingShowsTheFinishedMovieExactlyOnce() async throws {
        let directory = tempDirectory()
        let library = PhotoLibrary(directory: directory)
        let defaults = try #require(UserDefaults(suiteName: "drawer-\(UUID())"))
        let drawer = ScrapbookModel(library: library, defaults: defaults)
        let started = Date.now.addingTimeInterval(-20)
        await drawer.reload()
        let source = directory.appending(path: "late.mov")
        try Data([1, 2, 3]).write(to: source)
        let clip = try await library.add(movieAt: source, duration: 20, capturedAt: started, cameraID: "camcorder")
        await drawer.reload()
        #expect(drawer.soloArrival?.id == clip.id)
        #expect(drawer.soloArrival?.capturedAt == started)
        drawer.settled(clip.id)
        await drawer.reload()
        #expect(drawer.soloArrival == nil)
        let reopened = ScrapbookModel(library: PhotoLibrary(directory: directory), defaults: defaults)
        await reopened.reload()
        #expect(reopened.fresh.isEmpty)
    }

    @Test func aLateStillSurvivesRelaunchButAnOldImportDoesNotPopUp() async throws {
        let directory = tempDirectory()
        let library = PhotoLibrary(directory: directory)
        let defaults = try #require(UserDefaults(suiteName: "drawer-\(UUID())"))
        let before = Date.now.addingTimeInterval(-60)
        await ScrapbookModel(library: library, defaults: defaults).reload()
        let still = try await add(library, at: before)
        _ = try await library.add(original: Data([2]), fileExtension: "heic", capturedAt: before,
                                  cameraID: "instant", flashFired: false, dateStampOn: false, imported: true)
        let reopened = ScrapbookModel(library: PhotoLibrary(directory: directory), defaults: defaults)
        await reopened.reload()
        #expect(reopened.records.count == 2)
        #expect(reopened.soloArrival?.id == still.id)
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
        #expect(await model.saveToPhotos(written) == .saved)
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
        // Both pictures come in, but an unknown file means the folder is never reported as finished.
        #expect(await !LockScreenShots.take(from: folder, into: library))
        let kept = await library.all()
        #expect(kept.count == 2)
        #expect(kept.allSatisfy { $0.cameraID == "pink-compact" })
        #expect(Set(kept.map { Int($0.capturedAt.timeIntervalSinceNow.rounded() / 10) }) == [-1, -6])
        let left = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(left == ["notes.txt"])
    }
}

@MainActor @Suite struct BringInTests {
    @Test func slowImportKeepsTheCameraAndTuningFromWhenTheBatchStarted() async throws {
        let folder = tempDirectory()
        let name = "import-batch-\(UUID())"
        let store = try #require(UserDefaults(suiteName: name))
        defer {
            store.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: folder)
        }
        let bag = Finds(defaults: store, lineup: .beta)
        let settings = CameraDefaults(defaults: store)
        let id = PackCamera.midnight.rawValue
        bag.pickedUp(PackCamera.midnight.spec)
        var tuned = Edits()
        tuned.effect = 0.65
        settings.set(tuned, for: id)
        let batch = ScrapbookModel.ImportCamera(bag.lastCamera.id, settings: settings)
        let data = try Data(contentsOf: fixture("scene.heic"))
        let library = PhotoLibrary(directory: folder)
        let model = ScrapbookModel(library: library, defaults: store)
        let first = try #require(await model.bringIn(data, fileExtension: "heic", camera: batch))
        settings.set(Edits(), for: id)
        bag.pickedUp(PackCamera.ember.spec)
        let last = try #require(await model.bringIn(data, fileExtension: "heic", camera: batch))
        #expect(first.id != last.id)
        for print in [first, last] {
            #expect(print.cameraID == id && print.lookID == id)
            #expect(print.edits == tuned)
            let url = await library.originalURL(for: print)
            #expect(try Data(contentsOf: url) == data)
        }
    }

    @Test func aPictureFromElsewhereIsPrintedByTheCameraInHandAndSomethingThatIsNotAPictureIsRefused() async throws {
        let library = PhotoLibrary(directory: tempDirectory())
        let model = ScrapbookModel(library: library, defaults: UserDefaults(suiteName: "drawer-\(UUID().uuidString)")!)
        let camera = ScrapbookModel.ImportCamera("toy", settings: CameraDefaults(defaults: nil))
        let record = try #require(await model.bringIn(Data(contentsOf: fixture("scene.heic")), fileExtension: "HEIC", camera: camera))
        #expect(record.cameraID == "toy")
        #expect(model.records.count == 1)
        #expect(await model.thumbnail(for: record) != nil)

        #expect(await model.bringIn(Data("not a picture".utf8), fileExtension: "jpg", camera: camera) == nil)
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
        #expect(finds.cameras == CameraCatalog.included)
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
        #expect(await model.saveToPhotos(record, plain: true) == .saved)
    }

    @Test func dimLightIsAHighSensorGainOrASlowShutter() {
        #expect(!DeviceCamera.isDim(iso: 100, highestISO: 6400, shutter: 1.0 / 120))
        #expect(DeviceCamera.isDim(iso: 3200, highestISO: 6400, shutter: 1.0 / 60))
        #expect(DeviceCamera.isDim(iso: 400, highestISO: 6400, shutter: 1.0 / 15))
    }
}

@MainActor @Suite struct DrawerActionsTests {
    @Test func starsPersistWithoutChangingTheOriginalOrLosingLaterEdits() async throws {
        let folder = tempDirectory()
        let library = PhotoLibrary(directory: folder)
        let original = try await library.add(original: Data([1, 2, 3]), fileExtension: "jpg", capturedAt: .now,
                                             cameraID: "toy", flashFired: false, dateStampOn: false)
        let model = ScrapbookModel(library: library, defaults: UserDefaults(suiteName: "drawer-\(UUID())")!)
        await model.reload()
        await model.setStar(original.id, to: true)
        #expect(model.records.first?.starred == true)
        var stale = original
        stale.caption = "A day out"
        try await library.update(stale, from: original)
        let reopened = PhotoLibrary(directory: folder)
        let saved = try #require(await reopened.all().first)
        #expect(saved.starred == true)
        #expect(saved.caption == "A day out")
        #expect(try Data(contentsOf: await reopened.originalURL(for: saved)) == Data([1, 2, 3]))
        await model.setStar(original.id, to: false)
        #expect(await library.all().first?.starred == false)
    }

    @Test func oldRecordsWithoutStarsStillDecode() throws {
        let record = PhotoRecord(id: UUID(), capturedAt: .now, cameraID: "toy", lookID: "toy",
                                 flashFired: false, dateStampOn: false, originalFilename: "one.jpg")
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(record)) as? [String: Any])
        object.removeValue(forKey: "starred")
        let decoded = try JSONDecoder().decode(PhotoRecord.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(decoded.starred == nil)
    }

    @Test func deletingShowsTheNextPrintOrThePreviousAtTheEnd() async throws {
        let library = PhotoLibrary(directory: tempDirectory())
        var records: [PhotoRecord] = []
        for index in 0..<3 {
            records.append(try await library.add(original: Data([1]), fileExtension: "jpg", capturedAt: .now.addingTimeInterval(Double(index)),
                                                 cameraID: "toy", flashFired: false, dateStampOn: false))
        }
        #expect(ScrapbookModel.nextAfterDeleting(records[0].id, in: records) == records[1].id)
        #expect(ScrapbookModel.nextAfterDeleting(records[1].id, in: records) == records[2].id)
        #expect(ScrapbookModel.nextAfterDeleting(records[2].id, in: records) == records[1].id)
        #expect(ScrapbookModel.nextAfterDeleting(records[0].id, in: [records[0]]) == nil)
        #expect(ScrapbookModel.nextAfterDeleting(UUID(), in: records) == nil)
    }

    @Test func selectionDistinguishesTapsScrollsAndSidewaysSweeps() {
        #expect(PrintSelectionGesture.decide(translation: .zero, elapsed: 0.1) == .tap)
        #expect(PrintSelectionGesture.decide(translation: CGSize(width: 3, height: 20), elapsed: 1) == .scroll)
        #expect(PrintSelectionGesture.decide(translation: CGSize(width: 20, height: 3), elapsed: 0.1) == .select)
        #expect(PrintSelectionGesture.decide(translation: CGSize(width: 11, height: 8), elapsed: 0.5) == .select)
        #expect(PrintSelectionGesture.decide(translation: CGSize(width: 11, height: 8), elapsed: 0.1) == .tap)
    }
}

@MainActor @Suite struct BatchStarTests {
    @Test func mixedSelectionStarsAllAndAnAllStarredSelectionUnstarsAll() async throws {
        let library = PhotoLibrary(directory: tempDirectory())
        let first = try await library.add(original: Data([1]), fileExtension: "jpg", capturedAt: .now,
                                          cameraID: "toy", flashFired: false, dateStampOn: false)
        let second = try await library.add(original: Data([2]), fileExtension: "jpg", capturedAt: .now,
                                           cameraID: "toy", flashFired: false, dateStampOn: false)
        let model = ScrapbookModel(library: library, defaults: UserDefaults(suiteName: "stars-\(UUID())")!)
        await model.reload()
        await model.setStar(first.id, to: true)
        let ids: Set<UUID> = [first.id, second.id]
        #expect(ScrapbookModel.starChoice(model.records))
        await model.setStars(ids)
        #expect(model.records.allSatisfy { $0.starred == true })
        #expect(!ScrapbookModel.starChoice(model.records))
        await model.setStars(ids)
        #expect(model.records.allSatisfy { $0.starred == false })
        #expect(!ScrapbookModel.starChoice([]))
    }

    @Test func unstarredPrintAdvancesWithinTheStarredPile() async throws {
        let library = PhotoLibrary(directory: tempDirectory())
        var prints: [PhotoRecord] = []
        for _ in 0..<3 {
            prints.append(try await library.add(original: Data([1]), fileExtension: "jpg", capturedAt: .now,
                                                cameraID: "toy", flashFired: false, dateStampOn: false))
        }
        prints[0].starred = true
        prints[2].starred = true
        #expect(ScrapbookModel.nextAfterUnstarring(prints[0].id, in: prints) == prints[2].id)
        #expect(ScrapbookModel.nextAfterUnstarring(prints[2].id, in: prints) == prints[0].id)
        #expect(ScrapbookModel.nextAfterUnstarring(prints[0].id, in: [prints[0]]) == nil)
    }

    @Test func aVideoIsCalledAVideoWhenAskingToDeleteIt() {
        #expect(DeleteWords.question(videos: 1, photos: 0) == "Delete this video?")
        #expect(DeleteWords.answer(videos: 1, photos: 0) == "Delete Video")
        #expect(DeleteWords.question(videos: 0, photos: 1) == "Delete this print?")
        #expect(DeleteWords.question(videos: 0, photos: 4) == "Delete 4 prints?")
        #expect(DeleteWords.question(videos: 2, photos: 3) == "Delete 5 prints and videos?")
        #expect(DeleteWords.answer(videos: 2, photos: 3) == "Delete All")
    }

    @Test func aPrintWithNoSizeYetHasNoEdgeAndDoesNotCrash() {
        for look in ["bw-rangefinder", "flip-phone", "pink-compact", "instant"] {
            let edge = PaperEdge(paper: Paper.stock(for: look))
            for rect in [CGRect.null, .infinite, .zero, CGRect(x: 0, y: 0, width: CGFloat.nan, height: 10), CGRect(x: 0, y: 0, width: 2, height: 2)] {
                #expect(edge.path(in: rect).isEmpty)
            }
            #expect(!edge.path(in: CGRect(x: 0, y: 0, width: 120, height: 90)).isEmpty)
        }
    }
}

extension PhotoSaveBatchTests {
    @MainActor @Test func drawerReopeningKeepsProgressAndRetriesOnlyFailures() async throws {
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let library = PhotoLibrary(directory: dir)
        var photos: [PhotoRecord] = []
        for _ in 0..<2 {
            photos.append(try await library.add(original: Data([1]), fileExtension: "heic", capturedAt: .now,
                                                cameraID: "instant", flashFired: false, dateStampOn: true))
        }
        let exports = DrawerExports()
        var writes: [UUID] = []
        exports.start(photos, kind: .originals) { record, plain in
            #expect(plain)
            writes.append(record.id)
            return writes.count == 1 ? .saved : .failed
        }
        exports.drawerClosed()
        #expect(exports.progress != nil)
        #expect(exports.batch?.selection == Set(photos.map(\.id)))
        exports.start(photos, kind: .prints) { _, _ in Issue.record("Started overlapping export"); return .saved }
        while exports.progress != nil { await Task.yield() }
        exports.drawerClosed()
        #expect(exports.batch?.remaining == [photos[1].id])
        exports.start(photos, kind: .originals) { record, _ in writes.append(record.id); return .saved }
        while exports.progress != nil { await Task.yield() }
        #expect(writes == [photos[0].id, photos[1].id, photos[1].id])
        #expect(exports.batch?.retryCount(for: .originals) == 0)
        exports.drawerClosed()
        #expect(exports.batch == nil)
    }

    /// A slip with PICK ALL used to lock the drawer until every last copy was made.
    @MainActor @Test func aStoppedSaveFinishesTheOneInHandAndKeepsTheRestForLater() async throws {
        let library = PhotoLibrary(directory: tempDirectory())
        var photos: [PhotoRecord] = []
        for _ in 0..<3 {
            photos.append(try await library.add(original: Data([1]), fileExtension: "heic", capturedAt: .now,
                                                cameraID: "instant", flashFired: false, dateStampOn: false))
        }
        let exports = DrawerExports()
        var writes: [UUID] = []
        exports.stop()
        #expect(!exports.stopping, "nothing is being saved")
        exports.start(photos, kind: .prints) { record, _ in
            writes.append(record.id)
            exports.stop()
            return .saved
        }
        while exports.progress != nil { await Task.yield() }
        #expect(writes == [photos[0].id])
        #expect(exports.batch?.message == "Stopped. Saved 1 of 3.")
        #expect(exports.batch?.retryCount(for: .prints) == 2)
        exports.start(photos, kind: .prints) { record, _ in writes.append(record.id); return .saved }
        while exports.progress != nil { await Task.yield() }
        #expect(writes == photos.map(\.id))
        #expect(exports.batch?.message == "Saved 3 to Photos.")
    }

    @Test func printKeyTracksLocalDayOnlyWithStampEnabled() throws {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        var west = utc
        west.timeZone = try #require(TimeZone(secondsFromGMT: -18000))
        let id = UUID()
        var print = PhotoRecord(id: id, capturedAt: Date(timeIntervalSince1970: 86400 + 1800),
                                cameraID: "pink-compact", lookID: "pink-compact", flashFired: false,
                                dateStampOn: true, originalFilename: "\(id).heic")
        #expect(PrintCache.key(print, calendar: utc) != PrintCache.key(print, calendar: west))
        print.dateStampOn = false
        #expect(PrintCache.key(print, calendar: utc) == PrintCache.key(print, calendar: west))
    }
}

@MainActor @Suite struct LabelTapeTests {
    /// A label left at its default was only as tall as its tape: about 24 points in the drawer.
    @Test func everyLabelIsBigEnoughToPress() {
        for (word, size) in [("BAG", 11.0), ("MORE", 11.0), ("SELECT", 12.0), ("DELETE", 14.0)] {
            let label = UIHostingController(rootView: Button(word) {}.buttonStyle(LabelTape(size: size)))
            let area = label.sizeThatFits(in: CGSize(width: 400, height: 400))
            #expect(area.height >= 44, "\(word) is \(area.height) points tall")
        }
    }
}

@MainActor @Suite struct PutBackTests {
    private func drawer() throws -> (PhotoLibrary, ScrapbookModel) {
        let library = PhotoLibrary(directory: tempDirectory())
        return (library, ScrapbookModel(library: library, defaults: try #require(UserDefaults(suiteName: "put-back-\(UUID())"))))
    }

    private func add(_ library: PhotoLibrary, _ byte: UInt8 = 1) async throws -> PhotoRecord {
        try await library.add(original: Data([byte, 2, 3]), fileExtension: "heic", capturedAt: .now,
                              cameraID: "toy", flashFired: false, dateStampOn: false)
    }

    @Test func aDeletedPrintComesBackWithItsWritingEditsAndStar() async throws {
        let (library, model) = try drawer()
        let kept = try await add(library), print = try await add(library, 9)
        await model.reload()
        await model.write("Snow day", on: print.id)
        await model.setStar(print.id, to: true)
        var edited = try #require(await library.all().first { $0.id == print.id })
        let before = edited
        edited.edits = Edits()
        edited.edits?.quarterTurns = 1
        try await library.update(edited, from: before)
        await model.reload()
        model.settled(kept.id)
        model.settled(print.id)

        #expect(await model.delete([print.id]))
        await model.offering?.value
        #expect(model.records.map(\.id) == [kept.id])
        #expect(model.putBackOffer?.changes.map(\.id) == [print.id])
        #expect(model.putBackOffer?.label == "UNDO DELETE")

        #expect(await model.putBackDeleted())
        let back = try #require(model.records.first { $0.id == print.id })
        #expect(back.caption == "Snow day" && back.starred == true && back.edits?.quarterTurns == 1)
        #expect(back.arrivedAt == nil, "coming back must not send another copy to Photos")
        #expect(try Data(contentsOf: await library.originalURL(for: back)) == Data([9, 2, 3]))
        #expect(try await library.recentlyDeleted().isEmpty)
        #expect(model.fresh == [print.id])
        #expect(model.soloArrival == nil)
        #expect(model.putBackOffer == nil)
        #expect(await !model.putBackDeleted(), "a second press has nothing to do")
    }

    @Test func thePutBackTapeStaysUpUntilThePrintsAreBack() async throws {
        let (library, model) = try drawer()
        let print = try await add(library)
        await model.reload()
        #expect(await model.delete([print.id]))
        await model.offering?.value
        let work = Task { await model.putBackDeleted() }
        while model.putBackOffer?.working == false { await Task.yield() }
        #expect(model.putBackOffer?.label == "PUTTING BACK…")
        #expect(await !model.putBackDeleted(), "a second press while they come back does nothing")
        #expect(await work.value)
        #expect(model.putBackOffer == nil)
        #expect(model.records.map(\.id) == [print.id])
    }

    @Test func openingAnotherPrintTakesTheOfferAway() async throws {
        let (library, model) = try drawer()
        let a = try await add(library), b = try await add(library)
        await model.reload()
        #expect(await model.delete([a.id]))
        await model.offering?.value
        #expect(model.putBackOffer != nil)
        model.dropPutBackOffer()
        #expect(model.putBackOffer == nil)
        // Opened before the offer was even ready: it must not turn up late.
        #expect(await model.delete([b.id]))
        model.dropPutBackOffer()
        await model.offering?.value
        #expect(model.putBackOffer == nil)
        #expect(try await library.recentlyDeleted().count == 2, "both can still come back from Recently Deleted")
    }

    @Test func aLonePrintPutBackDoesNotComeOutOfTheSlotAgain() async throws {
        let (library, model) = try drawer()
        let print = try await add(library)
        await model.reload()
        #expect(model.soloArrival?.id == print.id)
        #expect(await model.delete([print.id]))
        await model.offering?.value
        #expect(await model.putBackDeleted())
        #expect(model.fresh == [print.id])
        #expect(model.soloArrival == nil)
    }

    @Test func tidyingOffersTheSameAndOnlyTheLastDeleteIsOnOffer() async throws {
        let (library, model) = try drawer()
        let a = try await add(library), b = try await add(library), c = try await add(library)
        await model.reload()
        #expect(await model.delete([a.id]))
        #expect(await model.resolveTidy(removing: [b.id, c.id]))
        await model.offering?.value
        #expect(Set(model.putBackOffer?.changes.map(\.id) ?? []) == [b.id, c.id])
        #expect(model.putBackOffer?.label == "UNDO DELETE 2")
        // Closing Tidy records what was kept. That is not a delete, and takes nothing off offer.
        #expect(await model.resolveTidy())
        #expect(model.putBackOffer != nil)
        #expect(await model.putBackDeleted())
        #expect(Set(model.records.map(\.id)) == [b.id, c.id])
        #expect(try await library.recentlyDeleted().map(\.id) == [a.id])
    }

    @Test func theOfferGoesAwayAndAPrintDeletedForGoodSaysWhereToLook() async throws {
        let (library, model) = try drawer()
        let a = try await add(library), b = try await add(library)
        await model.reload()
        model.putBackTime = .milliseconds(500)
        #expect(await model.delete([a.id]))
        await model.offering?.value
        #expect(model.putBackOffer != nil)
        for _ in 0..<200 where model.putBackOffer != nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(model.putBackOffer == nil)
        model.putBackTime = .seconds(60)
        #expect(await model.delete([b.id]))
        await model.offering?.value
        try await library.resolveDeleted(try await library.recentlyDeleted().map(\.change), permanently: true)
        #expect(await !model.putBackDeleted())
        #expect(model.storageError?.contains("Recently Deleted") == true)
        #expect(model.fresh.isEmpty)
    }
}

@MainActor @Suite struct PrintPileTests {
    /// The viewer asks for its prints on every frame of a push.
    @Test func thePileIsKeptUntilTheDrawerChanges() async throws {
        let library = PhotoLibrary(directory: tempDirectory())
        let model = ScrapbookModel(library: library, defaults: try #require(UserDefaults(suiteName: "pile-\(UUID())")))
        for camera in ["toy", "instant", "toy"] {
            _ = try await library.add(original: Data([1]), fileExtension: "heic", capturedAt: .now,
                                      cameraID: camera, flashFired: false, dateStampOn: false)
        }
        await model.reload()
        let all = model.pile(camera: nil, starred: false)
        #expect(all.records == model.records)
        #expect(all === model.pile(camera: nil, starred: false))
        let second = try #require(all.records.dropFirst().first)
        #expect(all.positions[second.id] == 1 && all.record(second.id) == second && all.record(UUID()) == nil)

        let toys = model.pile(camera: "toy", starred: false)
        #expect(toys.records == model.records.filter { $0.cameraID == "toy" })
        let toy = try #require(toys.records.last)
        #expect(model.pile(camera: "toy", starred: true).records.isEmpty)
        await model.write("Snow day", on: toy.id)
        await model.setStar(toy.id, to: true)
        let starred = model.pile(camera: "toy", starred: true)
        #expect(starred.records.map(\.id) == [toy.id])
        #expect(starred.record(toy.id)?.caption == "Snow day")
    }
}

@MainActor @Suite struct ProtectionOfferTests {
    @Test func theBackupFormWaitsForAFewPrintsAndNothingStillArriving() async throws {
        let library = PhotoLibrary(directory: tempDirectory())
        let model = ScrapbookModel(library: library, defaults: try #require(UserDefaults(suiteName: "offer-\(UUID())")))
        #expect(model.protectionOffer == .wait, "not before the drawer has loaded")
        await model.reload()
        #expect(model.protectionOffer == .onlyToRestore, "an empty drawer has nothing to protect")
        for count in 1...5 {
            let print = try await library.add(original: Data([1]), fileExtension: "heic", capturedAt: .now,
                                              cameraID: "toy", flashFired: false, dateStampOn: false)
            await model.reload()
            #expect(model.fresh == [print.id])
            #expect(model.protectionOffer == .wait, "never over a print that is still arriving")
            model.settled(print.id)
            #expect(model.protectionOffer == (count == 5 ? .now : .onlyToRestore))
        }
    }

    @Test func aPrintTakenAwayBeforeItArrivedIsNotWaitedFor() async throws {
        let library = PhotoLibrary(directory: tempDirectory())
        let model = ScrapbookModel(library: library, defaults: try #require(UserDefaults(suiteName: "offer-\(UUID())")))
        let print = try await library.add(original: Data([1]), fileExtension: "heic", capturedAt: .now,
                                          cameraID: "toy", flashFired: false, dateStampOn: false)
        await model.reload()
        #expect(model.fresh == [print.id])
        // Not through this drawer, so it only hears of it by looking again.
        try await library.delete(print.id)
        await model.reload()
        #expect(model.fresh.isEmpty && model.protectionOffer == .onlyToRestore)
    }
}

extension BringInTests {
    @Test func aBatchHasNoLimitCountsAsItGoesAndReportsWhatItMissed() async throws {
        let library = PhotoLibrary(directory: tempDirectory())
        let imports = DrawerImports()
        let model = ScrapbookModel(library: library, defaults: try #require(UserDefaults(suiteName: "batch-\(UUID())")), imports: imports)
        await model.reload()
        let data = try Data(contentsOf: fixture("scene.heic"))
        var said: [String] = []
        imports.start(count: 14, camera: .init("toy", settings: CameraDefaults(defaults: nil)), library: library) { index in
            await model.reload()
            said.append(imports.printing?.message ?? "nothing")
            #expect(model.protectionOffer == .wait)
            #expect(model.soloArrival == nil, "one of many never takes over the drawer")
            return index == 3 ? nil : (data, "heic")
        }
        while imports.news == nil { await Task.yield() }
        await model.reload()
        let result = try #require(imports.news)
        #expect(said.first == "Printing 1 of 14…")
        #expect(said.last == "Printing 14 of 14…")
        #expect(imports.printing == nil)
        #expect(result.prints.count == 13 && result.missed == 1)
        #expect(Set(model.records.map(\.id)) == result.prints)
        #expect(model.records.allSatisfy { $0.arrivedAt == nil }, "a picture from Photos is never copied back to Photos")
        #expect(model.soloArrival == nil)
        for id in result.prints { model.settled(id) }
        #expect(model.protectionOffer == .wait, "never over what went wrong")
        imports.newsRead()
        #expect(model.protectionOffer == .now)
        model.deal(result.prints.union([UUID()]))
        #expect(model.fresh == result.prints)
    }

    @Test func closingTheDrawerKeepsABatchCountedAndItsMissesTold() async throws {
        let library = PhotoLibrary(directory: tempDirectory())
        let defaults = try #require(UserDefaults(suiteName: "batch-\(UUID())"))
        let exports = DrawerExports()
        await ScrapbookModel(library: library, defaults: defaults, imports: exports.imports).reload()
        let data = try Data(contentsOf: fixture("scene.heic"))
        let camera = ScrapbookModel.ImportCamera("toy", settings: CameraDefaults(defaults: nil))
        var said: [String] = []
        exports.imports.start(count: 2, camera: camera, library: library) { index in
            said.append(exports.imports.printing?.message ?? "nothing")
            return index == 0 ? (data, "heic") : nil
        }
        exports.drawerClosed()
        exports.imports.start(count: 9, camera: camera, library: library) { _ in
            Issue.record("Started a second batch over the first")
            return nil
        }
        while exports.imports.news == nil { await Task.yield() }
        #expect(said == ["Printing 1 of 2…", "Printing 2 of 2…"])

        let reopened = ScrapbookModel(library: library, defaults: defaults, imports: exports.imports)
        await reopened.reload()
        let news = try #require(exports.imports.news)
        #expect(news.trouble?.hasPrefix("1 of 2") == true)
        #expect(reopened.fresh == news.prints, "a closed drawer has not seen the print yet")
        #expect(reopened.soloArrival == nil, "it was brought in with another, so it does not come out of the slot")
    }

    @Test func missesNobodyHasBeenToldOfAreToldWithTheNextBatch() async throws {
        let library = PhotoLibrary(directory: tempDirectory())
        let imports = DrawerImports()
        let data = try Data(contentsOf: fixture("scene.heic"))
        let camera = ScrapbookModel.ImportCamera("toy", settings: CameraDefaults(defaults: nil))
        imports.start(count: 2, camera: camera, library: library) { index in index == 0 ? (data, "heic") : nil }
        while imports.news == nil { await Task.yield() }
        imports.start(count: 1, camera: camera, library: library) { _ in (data, "heic") }
        while imports.news == nil { await Task.yield() }
        let news = try #require(imports.news)
        #expect(news.prints.count == 1 && news.missed == 0, "only the new print is dealt and scrolled to")
        #expect(news.trouble?.hasPrefix("1 of 3") == true)
        // The second was still brought in by itself.
        let second = try #require(news.prints.first)
        #expect(!imports.cameWithOthers(second))
        imports.newsRead()
        imports.start(count: 1, camera: camera, library: library) { _ in (data, "heic") }
        while imports.news == nil { await Task.yield() }
        #expect(imports.news?.trouble == nil, "what has been read is not said again")
    }

    @Test func tryingAgainAfterSeeingTheMissesDoesNotRepeatThem() async throws {
        let library = PhotoLibrary(directory: tempDirectory())
        let imports = DrawerImports()
        let data = try Data(contentsOf: fixture("scene.heic"))
        let camera = ScrapbookModel.ImportCamera("toy", settings: CameraDefaults(defaults: nil))
        imports.start(count: 2, camera: camera, library: library) { index in index == 0 ? (data, "heic") : nil }
        while imports.news == nil { await Task.yield() }
        imports.newsSeen()
        #expect(imports.news?.trouble?.hasPrefix("1 of 2") == true, "seen, but still up to be read")
        imports.start(count: 1, camera: camera, library: library) { _ in (data, "heic") }
        while imports.news == nil { await Task.yield() }
        let retried = try #require(imports.news)
        #expect(retried.trouble == nil && retried.prints.count == 1)
        // Having seen one batch's misses says nothing about the next batch's.
        imports.start(count: 2, camera: camera, library: library) { index in index == 0 ? (data, "heic") : nil }
        while imports.news == nil { await Task.yield() }
        imports.start(count: 1, camera: camera, library: library) { _ in (data, "heic") }
        while imports.news == nil { await Task.yield() }
        #expect(imports.news?.trouble?.hasPrefix("1 of 3") == true)
    }

    @Test func aMissedPictureMentionsICloud() {
        let one = DrawerImports.BroughtIn(count: 1), all = DrawerImports.BroughtIn(count: 3)
        var some = DrawerImports.BroughtIn(count: 3)
        some.prints = [UUID()]
        for batch in [one, all, some] { #expect(batch.trouble?.contains("iCloud") == true) }
        #expect(some.trouble?.hasPrefix("2 of 3") == true)
        some.prints.formUnion([UUID(), UUID()])
        #expect(some.trouble == nil)
        #expect(DrawerImports.Printing(number: 1, count: 1).message == "Printing your picture…")
    }
}

@MainActor @Suite struct DrawerWordsTests {
    @Test func aPrintIsReadWithItsCaptionCameraStarAndLength() {
        var print = PhotoRecord(id: UUID(), capturedAt: .now, cameraID: "toy", lookID: "instant",
                                flashFired: false, dateStampOn: false, originalFilename: "a.heic")
        let camera = CameraCatalog.camera(id: "toy").name
        #expect(PrintWords.label(print).hasPrefix("Photo taken "))
        #expect(PrintWords.label(print).hasSuffix("with the \(camera)"))
        #expect(PrintWords.value(print).isEmpty)
        print.caption = "Snow day"
        print.starred = true
        #expect(PrintWords.label(print).hasPrefix("Snow day. Photo taken "))
        #expect(PrintWords.value(print) == "Starred")
        print.captionHidden = true
        #expect(!PrintWords.label(print).contains("Snow day"))
        print.duration = 12.2
        #expect(PrintWords.label(print).hasPrefix("Video taken "))
        #expect(PrintWords.value(print).hasPrefix("Starred, "))
        #expect(PrintWords.value(print).contains("12"))
    }

    @Test func deletingSaysWhereToLookAndAboutShowsTheBuild() {
        #expect(DeleteWords.recovery(count: 1).contains("Find it in Recently Deleted, under MORE"))
        #expect(DeleteWords.recovery(count: 2).contains("Find them in"))
        #expect(AboutNote.version(["CFBundleShortVersionString": "1.0", "CFBundleVersion": "1275"]) == "Version 1.0, build 1275")
        #expect(AboutNote.version([:]) == "Version 1.0")
    }
}
