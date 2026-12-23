import Foundation
import Testing
@testable import SnapshotDrawer

func tempDirectory() -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "lib-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func addOne(_ library: PhotoLibrary, bytes: [UInt8] = [1, 2, 3], at date: Date = .now) async throws -> PhotoRecord {
    try await library.add(original: Data(bytes), fileExtension: "heic", capturedAt: date,
                          cameraID: "pink-compact", flashFired: false, dateStampOn: true)
}

@Suite struct PhotoLibraryTests {
    @Test func aDrawerReadLaterLosesNothingToAnEarlyShot() async throws {
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let old = try await addOne(PhotoLibrary(directory: dir))
        let library = PhotoLibrary(directory: dir, readsLater: true)
        let new = try await addOne(library)
        #expect(try await Set(library.checkedRecords().map(\.id)) == [old.id, new.id])
        #expect(try await Set(PhotoLibrary(directory: dir).checkedRecords().map(\.id)) == [old.id, new.id])
        // Sharing may be the first thing asked of it.
        let sharing = PhotoLibrary(directory: dir, readsLater: true)
        let name = try await sharing.withExport(of: old.id) { $0.lastPathComponent }
        #expect(name == old.originalFilename)
    }

    @Test func aDateBackKeepsTheDayThePictureWasTaken() throws {
        var newYork = Calendar(identifier: .gregorian)
        newYork.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        // Eight in the morning on 22 December in Tokyo.
        var record = PhotoRecord(id: UUID(), capturedAt: Date(timeIntervalSince1970: 1_797_894_000), cameraID: "toy", lookID: "toy",
                                 flashFired: false, dateStampOn: true, originalFilename: "a.heic")
        #expect(DateStamp.text(for: record.stampDate(in: newYork), calendar: newYork) == "2026 12 21")
        record.captureZone = 9 * 3600
        #expect(DateStamp.text(for: record.stampDate(in: newYork), calendar: newYork) == "2026 12 22")
        let words = record.taken(date: .numeric, time: .shortened)
        #expect(words.contains("22") && words.contains("8"), "the paper agrees with the stamp")
        record.captureZone = -5 * 3600
        #expect(record.stampDate(in: newYork) == record.capturedAt)
    }

    @Test func aClipTheWriterGaveUpOnIsNotThrownAway() async throws {
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let library = PhotoLibrary(directory: dir)
        let url = try await library.reserveMovie(cameraID: "tape", capturedAt: .now)
        try Data([1, 2, 3]).write(to: url)
        await #expect(throws: LibraryError.writeFailed) { try await library.finishMovie(at: url, duration: 0) }
        #expect(await library.hasStagedMovie(at: url))
    }

    @Test func puttingManyBackKeepsThoseBeforeADamagedOne() async throws {
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let library = PhotoLibrary(directory: dir)
        var shots = [PhotoRecord]()
        for number in 1...3 { shots.append(try await addOne(library, bytes: [UInt8(number)])) }
        _ = try await library.delete(Set(shots.map(\.id)))
        let bin = try await library.recentlyDeleted()
        let last = try #require(bin.last)
        try Data([9]).write(to: last.url)
        await #expect(throws: LibraryError.writeFailed) {
            try await library.resolveDeleted(bin.map(\.change), permanently: false)
        }
        let reopened = PhotoLibrary(directory: dir)
        #expect(try await Set(reopened.checkedRecords().map(\.id)) == Set(bin.dropLast().map(\.id)))
        #expect(try await reopened.recentlyDeleted().map(\.id) == [last.id])
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.appending(path: "Pending").path).isEmpty)
    }

    @Test func failedUnlinkDoesNotReviveADeletedPrintDuringRepair() async throws {
        let dir = tempDirectory(), files = FileManager.default
        let library = PhotoLibrary(directory: dir)
        let target = try await addOne(library)
        let kept = try await addOne(library)
        let url = await library.originalURL(for: target)
        let originals = url.deletingLastPathComponent()
        defer {
            try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: originals.path)
            try? files.removeItem(at: dir)
        }
        try files.setAttributes([.posixPermissions: 0o500], ofItemAtPath: originals.path)
        try await library.delete(target.id)
        try #require(files.fileExists(atPath: url.path))
        try Data("[".utf8).write(to: dir.appending(path: "index.json"), options: .atomic)
        let repaired = try await PhotoLibrary(directory: dir).checkedRecords()
        #expect(repaired.map(\.id) == [kept.id])
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: originals.path)
        let again = try await PhotoLibrary(directory: dir).checkedRecords()
        #expect(again.map(\.id) == [kept.id])
        #expect(!files.fileExists(atPath: url.path))
    }

    @Test func failedIndexReplacementLeavesRemovalUncommitted() async throws {
        let dir = tempDirectory(), files = FileManager.default
        defer { try? files.removeItem(at: dir) }
        let library = PhotoLibrary(directory: dir)
        let target = try await addOne(library)
        let index = dir.appending(path: "index.json")
        let originalIndex = try Data(contentsOf: index)
        try files.removeItem(at: index)
        try files.createDirectory(at: index, withIntermediateDirectories: false)
        await #expect(throws: LibraryError.writeFailed) { try await library.delete(target.id) }
        try files.removeItem(at: index)
        try originalIndex.write(to: index)
        let again = try await PhotoLibrary(directory: dir).checkedRecords()
        #expect(again.map(\.id) == [target.id])
        #expect(try Data(contentsOf: await library.originalURL(for: target)) == Data([1, 2, 3]))
    }

    /// The pre-pack beta wrote these rows without Workshop data, finder
    /// metering, shadows or highlights. Exercise a real index rewrite too.
    @Test func prePackDrawerSurvivesWorkshopCaptureAndBatchEdits() async throws {
        let root = tempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let originals = root.appending(path: "Originals")
        try FileManager.default.createDirectory(at: originals, withIntermediateDirectories: true)
        let count = ProcessInfo.processInfo.environment["HMD_STRESS"] == "1" ? 5000 : 12
        let bytes = try Data(contentsOf: fixture("scene.heic"))
        let ids = (0..<count).map { _ in UUID() }
        var rows = [[String:Any]]()
        for (i,id) in ids.enumerated() {
            let file = id.uuidString + ".heic"
            try bytes.write(to: originals.appending(path: file))
            rows.append(["id":id.uuidString, "capturedAt":700000000+i, "cameraID":"pink-compact",
                         "lookID":"bw-rangefinder", "flashFired":false, "dateStampOn":false,
                         "originalFilename":file, "caption":"Frame \(i)", "printNumber":i+1,
                         "edits":["zoom":1.25, "brightness":0.3, "centreX":0.35, "effect":-0.2]])
        }
        try JSONSerialization.data(withJSONObject: rows).write(to: root.appending(path:"index.json"))
        let clock = ContinuousClock()
        let start = clock.now
        let library = PhotoLibrary(directory: root)
        let old = try await library.checkedRecords()
        let readTime = start.duration(to: clock.now)
        #expect(old.map(\.id) == Array(ids.reversed()))
        let selected = Set(ids.prefix(count / 2))
        try await library.setStars(selected, to: true)
        let recipe = try RecipeRevision(Data(contentsOf: fixture("gumdrop.json")))
        let camera = "workshop." + recipe.id
        let new = try await library.add(original: bytes, fileExtension: "heic", capturedAt: .now,
                                        cameraID: camera, flashFired: false, dateStampOn: false, workshopData: recipe.data)
        try await library.finishPendingSaves()
        let reopened = PhotoLibrary(directory: root)
        let records = try await reopened.checkedRecords()
        let filters = DrawerCameraFilter.make(from: records)
        Swift.print("Drawer upgrade", count, "initial read", readTime, "through reopen", start.duration(to: clock.now))
        #expect(filters.map(\.count) == [count, 1])
        #expect(records.first?.id == new.id)
        #expect(records.first?.handmade?.name == "Gumdrop")
        let restored = records.filter { $0.id != new.id }
        #expect(Set(restored.filter { $0.starred == true }.map(\.id)) == selected)
        #expect(restored.enumerated().allSatisfy { offset, r in
            r.id == ids[count-1-offset] && r.originalFilename == r.id.uuidString + ".heic" &&
            r.caption == "Frame \(count-1-offset)" && r.printNumber == count-offset &&
            r.lookID == "bw-rangefinder" && r.edits?.zoom == 1.25 && r.edits?.centreX == 0.35 &&
            r.edits?.brightness == 0.3 && r.edits?.effect == -0.2 && r.edits?.shadows == 0 &&
            r.edits?.highlights == 0 && !r.shouldBalanceBacklight
        })
        for record in records {
            let file = await reopened.originalURL(for: record)
            if try Data(contentsOf: file) != bytes { Issue.record("Changed original"); break }
        }
    }


    @Test func addThenAllReturnsRecordNewestFirst() async throws {
        let library = PhotoLibrary(directory: tempDirectory())
        let early = Date(timeIntervalSince1970: 1_000_000)
        let first = try await addOne(library, bytes: [1], at: early)
        let second = try await addOne(library, bytes: [2, 2], at: early.addingTimeInterval(60))

        let all = await library.all()
        #expect(all.map(\.id) == [second.id, first.id])
        #expect(try Data(contentsOf: await library.originalURL(for: first)) == Data([1]))
        #expect(try Data(contentsOf: await library.originalURL(for: second)) == Data([2, 2]))
        #expect(first.lookID == "pink-compact")
        #expect(first.originalFilename == "\(first.id.uuidString).heic")
    }

    @Test func survivesRelaunch() async throws {
        let dir = tempDirectory()
        let record = try await addOne(PhotoLibrary(directory: dir))
        let reopened = await PhotoLibrary(directory: dir).all()
        #expect(reopened == [record])
    }

    @Test func independentEditsFromTheSamePrintMergeWithoutRevivingOldValues() async throws {
        let folder = tempDirectory()
        let library = PhotoLibrary(directory: folder)
        let initial = try await addOne(library)
        var caption = initial, look = initial, paper = initial
        caption.caption = "Thursday night"
        look.lookID = "bw-rangefinder"
        look.edits = Edits()
        look.edits?.warmth = 0.3
        paper.finish = "worn"
        paper.finishSeed = 43
        try await library.update(caption, from: initial)
        try await library.addFacts(initial.id) { $0.memoryComplete = true }
        _ = try await library.resolveTidy(removing: [], keeping: [initial.id])
        try await library.update(look, from: initial)
        try await library.update(paper, from: initial)
        let saved = try #require(await PhotoLibrary(directory: folder).all().first)
        #expect(saved.caption == caption.caption)
        #expect(saved.lookID == look.lookID && saved.edits == look.edits)
        #expect(saved.finish == paper.finish && saved.finishSeed == 43)
        #expect(saved.tidyKept == true && saved.memoryComplete == true)
        try await library.update(initial, from: caption)
        let cleared = try #require(await library.all().first)
        #expect(cleared.caption == nil && cleared.memoryComplete == nil)
        #expect(cleared.lookID == look.lookID && cleared.finish == paper.finish)
        #expect(cleared.tidyKept == true)
    }

    @Test(arguments: [true, false])
    func aLateShadowAdjustmentCannotRecolourEmbersLeaves(switchFirst: Bool) async throws {
        let folder = tempDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = PhotoLibrary(directory: folder)
        let first = try await addOne(library)
        var portrait = first
        portrait.lookID = PackCamera.sitter.rawValue
        try await library.update(portrait, from: first)

        var switchLook = portrait
        switchLook.lookID = PackCamera.ember.rawValue
        var drag = portrait
        drag.edits = Edits()
        drag.edits?.effect = 0.9
        drag.edits?.warmth = -0.2
        for edit in switchFirst ? [switchLook, drag] : [drag, switchLook] {
            try await library.update(edit, from: portrait)
        }
        let saved = try #require(await PhotoLibrary(directory: folder).all().first)
        #expect(saved.lookID == PackCamera.ember.rawValue)
        #expect(saved.renderRequest.effect == 0)
        #expect(saved.edits?.warmth == -0.2)
        #expect(saved.cameraID == first.cameraID)
    }

    @Test func deleteRemovesRecordAndFile() async throws {
        let library = PhotoLibrary(directory: tempDirectory())
        let record = try await addOne(library)
        let url = await library.originalURL(for: record)
        try await library.delete(record.id)
        #expect(await library.all().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func retriedAdoptionReplacesAnOrphanAndRepairsAMissingOriginal() async throws {
        let source = PhotoLibrary(directory: tempDirectory())
        let record = try await addOne(source, bytes: [1, 2, 3])
        let original = await source.originalURL(for: record)
        let drawer = PhotoLibrary(directory: tempDirectory())
        let destination = await drawer.originalURL(for: record)
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([1]).write(to: destination)
        #expect(try await drawer.adopt(record, fileAt: original))
        #expect(try Data(contentsOf: destination) == Data([1, 2, 3]))
        try FileManager.default.removeItem(at: destination)
        #expect(try await !drawer.adopt(record, fileAt: original))
        #expect(try Data(contentsOf: destination) == Data([1, 2, 3]))
        #expect(await drawer.all().count == 1)
    }

    @MainActor @Test func failedBatchDeletionLeavesSelectionAndOriginalsIntact() async throws {
        let directory = tempDirectory()
        let library = PhotoLibrary(directory: directory)
        let first = try await addOne(library)
        let second = try await addOne(library)
        let model = ScrapbookModel(library: library, defaults: UserDefaults(suiteName: UUID().uuidString)!)
        await model.reload()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: directory.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path) }
        let removed = await model.delete([first.id, second.id])
        #expect(!removed && model.storageError != nil)
        #expect(model.records.count == 2)
        #expect(try Data(contentsOf: await library.originalURL(for: first)) == Data([1, 2, 3]))
        #expect(try Data(contentsOf: await library.originalURL(for: second)) == Data([1, 2, 3]))
    }

    @Test func failedWriteLeavesNoRecord() async throws {
        let dir = tempDirectory()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path) }
        let library = PhotoLibrary(directory: dir)
        await #expect(throws: LibraryError.writeFailed) { try await addOne(library) }
        #expect(await library.all().isEmpty)
    }

    @Test func savingToPhotosProtectsTheOriginalAcrossDrawerActions() async throws {
        let library = PhotoLibrary(directory: tempDirectory())
        let first = try await addOne(library)
        let second = try await addOne(library)
        let firstURL = await library.originalURL(for: first)
        let copied = try await library.withExport(of: first.id) { url in
            await #expect(throws: LibraryError.exportInProgress) {
                try await library.delete([first.id, second.id])
            }
            await #expect(throws: LibraryError.exportInProgress) {
                try await library.resolveTidy(removing: [first.id], keeping: [])
            }
            await #expect(throws: LibraryError.exportInProgress) {
                try await library.withExport(of: first.id) { _ in false }
            }
            #expect(await library.all().count == 2)
            return url == firstURL && FileManager.default.fileExists(atPath: url.path)
        }
        #expect(copied)
        try await library.delete(first.id)
        #expect(await library.all().count == 1)
    }

    @Test func tidyChecksTheKeptOriginalBeforeRemovingAnyAlternatives() async throws {
        let folder = tempDirectory()
        let library = PhotoLibrary(directory: folder)
        let keeper = try await addOne(library)
        let other = try await addOne(library)
        // The file exists and is nonempty, but these are not image bytes.
        await #expect(throws: LibraryError.keeperUnavailable) {
            try await library.resolveTidy(removing: [other.id], keeping: [keeper.id])
        }
        #expect(await library.all().count == 2)
        try FileManager.default.removeItem(at: await library.originalURL(for: keeper))
        await #expect(throws: LibraryError.keeperUnavailable) {
            try await library.resolveTidy(removing: [other.id], keeping: [keeper.id])
        }
        #expect(await PhotoLibrary(directory: folder).all().count == 2)
        #expect(try Data(contentsOf: await library.originalURL(for: other)) == Data([1, 2, 3]))
    }

    @Test(arguments: ["scene.heic", "portrait.dng"])
    func tidyAcceptsReadableOriginals(name: String) async throws {
        let library = PhotoLibrary(directory: tempDirectory())
        let keeper = try await library.add(original: Data(contentsOf: fixture(name)), fileExtension: fixture(name).pathExtension,
                                           capturedAt: .now, cameraID: "pink-compact", flashFired: false, dateStampOn: true)
        let other = try await addOne(library)
        let removed = try await library.resolveTidy(removing: [other.id], keeping: [keeper.id])
        #expect(removed == [other.id])
    }

    @Test func failedTidyLeavesBothTheKeeperDecisionAndAlternativesUnchanged() async throws {
        let folder = tempDirectory()
        let library = PhotoLibrary(directory: folder)
        let keeper = try await addOne(library, bytes: Array(Data(contentsOf: fixture("scene.heic"))))
        let other = try await addOne(library)
        // A directory in the way forces the atomic write to fail, even with elevated permissions.
        let index = folder.appending(path: "index.json")
        let backup = folder.appending(path: "old.json")
        try FileManager.default.moveItem(at: index, to: backup)
        try FileManager.default.createDirectory(at: index, withIntermediateDirectories: false)
        await #expect(throws: LibraryError.writeFailed) {
            try await library.resolveTidy(removing: [other.id], keeping: [keeper.id])
        }
        let unchanged = try await library.checkedRecords()
        #expect(unchanged.contains(keeper) && unchanged.contains(other))
        #expect(try Data(contentsOf: await library.originalURL(for: other)) == Data([1, 2, 3]))
        try FileManager.default.removeItem(at: index)
        try FileManager.default.moveItem(at: backup, to: index)
        let removed = try await library.resolveTidy(removing: [other.id], keeping: [keeper.id])
        #expect(removed == [other.id])
        let after = try await PhotoLibrary(directory: folder).checkedRecords()
        #expect(after.map(\.id) == [keeper.id])
        #expect(after.first?.tidyKept == true)
    }

    @Test func staleTidySelectionRespectsKeepsStarsAndVideos() async throws {
        let folder = tempDirectory()
        let library = PhotoLibrary(directory: folder)
        let earlier = try await addOne(library)
        let chosen = try await addOne(library, bytes: Array(Data(contentsOf: fixture("scene.heic"))))
        let starred = try await addOne(library)
        let other = try await addOne(library)
        let movie = folder.appending(path: "clip.mov")
        try Data([1]).write(to: movie)
        let video = try await library.add(movieAt: movie, duration: 2, capturedAt: .now, cameraID: "camcorder")
        _ = try await library.resolveTidy(removing: [], keeping: [earlier.id])
        try await library.setStars([starred.id], to: true)
        let removed = try await library.resolveTidy(
            removing: [chosen.id, earlier.id, starred.id, other.id, video.id], keeping: [chosen.id]
        )
        #expect(removed == [other.id])
        let saved = try await PhotoLibrary(directory: folder).checkedRecords()
        #expect(Set(saved.filter { $0.tidyKept == true }.map(\.id)) == [chosen.id, earlier.id])
        #expect(saved.count == 4)
        // A deliberate deletion in the drawer still works.
        try await library.delete(chosen.id)
        #expect(await library.all().count == 3)
    }

    @Test func corruptIndexRebuildsFromFiles() async throws {
        let dir = tempDirectory()
        let library = PhotoLibrary(directory: dir)
        _ = try await addOne(library, bytes: [1])
        _ = try await addOne(library, bytes: [2])
        let movie = dir.appending(path: "clip.mov")
        try Data([3]).write(to: movie)
        let clip = try await library.add(movieAt: movie, duration: 2, capturedAt: .now, cameraID: "camcorder")
        try Data("{not json".utf8).write(to: dir.appending(path: "index.json"))

        let rebuilt = await PhotoLibrary(directory: dir).all()
        #expect(rebuilt.count == 3)
        #expect(rebuilt.filter(\.isVideo).map(\.id) == [clip.id])
        #expect(rebuilt.allSatisfy { $0.cameraID == "unknown" })
        #expect(rebuilt.allSatisfy { abs($0.capturedAt.timeIntervalSinceNow) < 60 })
    }

    @Test func duplicateAndMisdirectedRowsCannotDeleteAnotherPrintsOriginal() async throws {
        let directory = tempDirectory()
        let library = PhotoLibrary(directory: directory)
        let first = try await addOne(library)
        let second = try await addOne(library)
        let index = directory.appending(path: "index.json")
        var rows = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: index)) as? [[String: Any]])
        rows[0]["originalFilename"] = second.originalFilename
        rows[1]["caption"] = "Keep this"
        rows.append(rows[1])
        try JSONSerialization.data(withJSONObject: rows).write(to: index)
        let recovered = PhotoLibrary(directory: directory)
        let restored = try await recovered.checkedRecords()
        #expect(restored.count == 2)
        #expect(restored.first { $0.id == first.id }?.originalFilename == first.originalFilename)
        try await recovered.delete(first.id)
        let kept = try #require(try await PhotoLibrary(directory: directory).checkedRecords().first)
        #expect(kept.caption == "Keep this")
        let original = await recovered.originalURL(for: kept)
        #expect(try Data(contentsOf: original) == Data([1, 2, 3]))
    }

    @Test func recoverySkipsFoldersAndLinksAndTidyRejectsAnEmptyKeeper() async throws {
        let directory = tempDirectory()
        let library = PhotoLibrary(directory: directory)
        let first = try await addOne(library)
        let second = try await addOne(library)
        let url = await library.originalURL(for: first)
        try Data().write(to: url)
        await #expect(throws: LibraryError.keeperUnavailable) {
            try await library.resolveTidy(removing: [second.id], keeping: [first.id])
        }
        let originals = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: originals.appending(path: "\(UUID()).heic"), withIntermediateDirectories: false)
        try FileManager.default.createSymbolicLink(at: originals.appending(path: "\(UUID()).heic"), withDestinationURL: url)
        try FileManager.default.removeItem(at: directory.appending(path: "index.json"))
        let recovered = try await PhotoLibrary(directory: directory).checkedRecords()
        #expect(recovered.map(\.id) == [second.id])
    }

    @Test func closingTidyRetainsAvailableChoicesIfOneKeeperDisappears() async throws {
        let directory = tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = PhotoLibrary(directory: directory)
        let good = try await addOne(library), missing = try await addOne(library)
        try FileManager.default.removeItem(at: await library.originalURL(for: missing))
        let removed = try await library.resolveTidy(removing: [], keeping: [good.id, missing.id, UUID()])
        #expect(removed.isEmpty)
        let records = try await PhotoLibrary(directory: directory).checkedRecords()
        #expect(records.count == 2)
        #expect(records.first { $0.id == good.id }?.tidyKept == true)
        #expect(records.first { $0.id == missing.id }?.tidyKept != true)
    }

    @Test func numberingWaitsForTheCounterThenCatchesUpInSaveOrder() async throws {
        let directory = tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = PhotoLibrary(directory: directory)
        let counter = directory.appending(path: "camera-counts.json")
        let first = try await addOne(library)
        let other = try await library.add(original: Data([4]), fileExtension: "jpg", capturedAt: .now,
                                          cameraID: "instant", flashFired: false, dateStampOn: false, coordinate: (12, -53))
        let last = try await addOne(library, at: .distantPast)
        try FileManager.default.createDirectory(at: counter, withIntermediateDirectories: false)
        await #expect(throws: (any Error).self) { try await library.numberPrint(last.id) }
        #expect(await library.all().allSatisfy { $0.numberPending == true })
        try FileManager.default.removeItem(at: counter)
        try JSONEncoder().encode([first.cameraID: 8]).write(to: counter)
        try await library.numberPrint(last.id)
        let numbered = try await PhotoLibrary(directory: directory).checkedRecords()
        #expect(numbered.first { $0.id == first.id }?.printNumber == 9)
        #expect(numbered.first { $0.id == last.id }?.printNumber == 10)
        let instant = try #require(numbered.first { $0.id == other.id })
        #expect(instant.printNumber == 1 && instant.latitude == 12 && instant.longitude == -53)
    }

    @Test func aTruncatedCounterRebuildsFromNumberedPrintsAndSurvivesRelaunch() async throws {
        let folder = tempDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = PhotoLibrary(directory: folder)
        let old = try await addOne(library)
        try await library.addFacts(old.id) { $0.printNumber = 42; $0.numberPending = nil }
        let counter = folder.appending(path: "camera-counts.json")
        try Data("{\"pink-compact\":".utf8).write(to: counter)
        let next = try await addOne(library)
        try await library.finishPendingSaves()
        let reopened = PhotoLibrary(directory: folder)
        #expect(try await reopened.checkedRecords().first { $0.id == next.id }?.printNumber == 43)
        #expect(try JSONDecoder().decode([String: Int].self, from: Data(contentsOf: counter))[old.cameraID] == 43)
    }

    @Test func oneDamagedEntryPreservesOtherPrintsAndTheirEditsAcrossTheNextSave() async throws {
        let directory = tempDirectory()
        let library = PhotoLibrary(directory: directory)
        let original = try await addOne(library)
        var good = original
        good.caption = "The whole table"
        good.lookID = "instant"
        good.edits = Edits()
        good.edits?.warmth = 0.4
        try await library.update(good, from: original)
        try await library.setStars([good.id], to: true)
        let damaged = try await addOne(library)
        let index = directory.appending(path: "index.json")
        var rows = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: index)) as? [[String: Any]])
        rows[1]["dateStampOn"] = "unreadable"
        try JSONSerialization.data(withJSONObject: rows).write(to: index)
        let recovered = PhotoLibrary(directory: directory)
        _ = try await addOne(recovered)
        let saved = try await PhotoLibrary(directory: directory).checkedRecords()
        good.starred = true
        good.editedAt = saved.first { $0.id == good.id }?.editedAt
        #expect(saved.count == 3)
        #expect(saved.contains(good))
        #expect(saved.contains { $0.id == damaged.id && $0.originalFilename == damaged.originalFilename })
    }

    @MainActor @Test func anUnreadableDrawerCanRetryWithoutMarkingPrintsAsSeen() async throws {
        let directory = tempDirectory()
        let original = try await addOne(PhotoLibrary(directory: directory))
        let index = directory.appending(path: "index.json")
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: index.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: index.path) }
        let drawer = ScrapbookModel(library: PhotoLibrary(directory: directory), defaults: defaults)
        await drawer.reload()
        #expect(drawer.loadState == .unavailable)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: index.path)
        await drawer.reload()
        #expect(drawer.loadState == .ready)
        #expect(drawer.soloArrival?.id == original.id)
    }

    @Test func unreadableIndexRefusesChangesAndRetriesAfterAccessReturns() async throws {
        let directory = tempDirectory()
        let original = try await addOne(PhotoLibrary(directory: directory))
        let index = directory.appending(path: "index.json")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: index.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: index.path) }
        let reopened = PhotoLibrary(directory: directory)
        await #expect(throws: (any Error).self) { try await addOne(reopened) }
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: index.path)
        let next = try await addOne(reopened)
        #expect(Set(try await reopened.checkedRecords().map(\.id)) == [original.id, next.id])
        #expect(await reopened.all().contains(original))
    }

    @Test func aMovieIsStoredWithItsLengthAndListedWithThePhotos() async throws {
        let library = PhotoLibrary(directory: tempDirectory())
        let movie = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).mov")
        try Data([9, 9, 9]).write(to: movie)
        let clip = try await library.add(movieAt: movie, duration: 2.5, capturedAt: .now, cameraID: "camcorder")
        #expect(clip.isVideo && clip.duration == 2.5)
        #expect(!FileManager.default.fileExists(atPath: movie.path), "the movie is moved in, not copied")
        #expect(try Data(contentsOf: await library.originalURL(for: clip)) == Data([9, 9, 9]))
        _ = try await addOne(library, at: .now.addingTimeInterval(-60))
        #expect(await library.all().map(\.isVideo) == [true, false])
    }

    @Test func photosSavedBeforeVideoExistedStillLoad() async throws {
        let dir = tempDirectory()
        let old = #"[{"id":"0D473EED-FEA3-4CFB-9347-ECB782F87222","capturedAt":786400000,"cameraID":"pink-compact","lookID":"pink-compact","flashFired":false,"dateStampOn":true,"originalFilename":"0D473EED-FEA3-4CFB-9347-ECB782F87222.dng"}]"#
        try Data(old.utf8).write(to: dir.appending(path: "index.json"))
        let all = await PhotoLibrary(directory: dir).all()
        #expect(all.count == 1)
        #expect(all.first?.isVideo == false)
    }
}

@Suite struct CaptureRecoveryTests {
    @Test func aLateFirstShotImportsWithoutAnotherFolderNotification() async throws {
        let folder = tempDirectory(), destination = tempDirectory(), other = tempDirectory()
        defer {
            for url in [folder, destination, other] { try? FileManager.default.removeItem(at: url) }
        }
        let drawer = PhotoLibrary(directory: destination)
        let ready = try await addOne(PhotoLibrary(directory: other.appending(path: "Library")))
        var released = [URL]()
        var late: PhotoRecord?
        await LockScreenShots.importBatch([folder, other], into: drawer, pause: {
            #expect(released == [other])
            late = try await addOne(PhotoLibrary(directory: folder.appending(path: "Library")), bytes: [3, 9])
        }, invalidate: { released.append($0) })
        #expect(released == [other, folder])
        let shot = try #require(late)
        let reopened = PhotoLibrary(directory: destination)
        let rows = try await reopened.checkedRecords()
        #expect(rows.count == 2 && Set(rows.map(\.id)) == [ready.id, shot.id])
        #expect(try Data(contentsOf: await reopened.originalURL(for: shot)) == Data([3, 9]))
    }

    @Test func anEmptySessionWaitsForAWriteButCanEventuallyRetire() async throws {
        let folder = tempDirectory(), destination = tempDirectory()
        defer {
            for url in [folder, destination] { try? FileManager.default.removeItem(at: url) }
        }
        let drawer = PhotoLibrary(directory: destination)
        var retries = 0
        await LockScreenShots.importBatch([folder], into: drawer, pause: { retries += 1 },
                                        invalidate: { _ in Issue.record("Released too early") })
        #expect(retries == 1)
        try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-7200)], ofItemAtPath: folder.path)
        #expect(await LockScreenShots.take(from: folder, into: drawer, invalidate: {}))
    }

    @Test func delayedCropAndSliderChangesMergeAndUndoIndependently() async throws {
        let folder = tempDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = PhotoLibrary(directory: folder)
        let initial = try await addOne(library)
        var cropped = initial, warmer = initial, brighter = initial
        cropped.edits = Edits()
        cropped.edits?.zoom = 2
        cropped.edits?.centreX = 0.65
        cropped.edits?.aspect = 1
        warmer.edits = Edits()
        warmer.edits?.warmth = 0.6
        brighter.edits = Edits()
        brighter.edits?.brightness = 0.2
        try await library.update(warmer, from: initial)
        try await library.update(cropped, from: initial)
        try await library.update(brighter, from: initial)
        let saved = try #require(try await PhotoLibrary(directory: folder).checkedRecords().first?.edits)
        #expect(saved.brightness == 0.2 && saved.warmth == 0.6)
        #expect(saved.zoom == 2 && saved.aspect == 1 && saved.centreX == 0.65)
        try await library.update(initial, from: cropped)
        let restored = try #require(try await library.checkedRecords().first?.edits)
        #expect(restored.zoom == 1 && restored.centreX == 0.5 && restored.aspect == nil)
        #expect(restored.warmth == 0.6 && restored.brightness == 0.2)
    }

    @Test func unreadableAdjustmentsLeaveOtherControlsAndOtherCamerasIntact() throws {
        let data = Data(#"{"instant":{"brightness":"bad","warmth":0.6,"zoom":false,"aspect":{}},"toy":7,"disposable":{"effect":-0.4}}"#.utf8)
        let bag = try JSONDecoder().decode([String: Edits].self, from: data)
        let instant = try #require(bag["instant"])
        #expect(instant.brightness == 0 && instant.zoom == 1 && instant.aspect == nil && instant.warmth == 0.6)
        #expect(bag["toy"]?.isUntouched == true)
        #expect(bag["disposable"]?.effect == -0.4)
    }

    @Test func blockedIndexPreservesThePhotoAndMovieAcrossRelaunchAndDeletion() async throws {
        let folder = tempDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = PhotoLibrary(directory: folder)
        let first = try await addOne(library, at: .distantPast)
        let index = folder.appending(path: "index.json")
        let backup = folder.appending(path: "previous")
        try FileManager.default.moveItem(at: index, to: backup)
        try FileManager.default.createDirectory(at: index, withIntermediateDirectories: false)
        var edits = Edits()
        edits.warmth = 0.45
        let photo = try await library.add(original: Data([6]), fileExtension: "dng", capturedAt: .now,
                                          cameraID: "instant", flashFired: true, dateStampOn: false,
                                          edits: edits, coordinate: (13, 48))
        let source = folder.appending(path: "clip.mov")
        try Data([5, 4]).write(to: source)
        let clip = try await library.add(movieAt: source, duration: 1.75, capturedAt: .distantFuture, cameraID: "camcorder")
        try FileManager.default.removeItem(at: index)
        try FileManager.default.moveItem(at: backup, to: index)

        let reopened = PhotoLibrary(directory: folder)
        #expect(try await reopened.checkedRecords() == [clip, photo, first])
        #expect(try Data(contentsOf: await reopened.originalURL(for: clip)) == Data([5, 4]))
        try await reopened.delete(photo.id)
        let pending = folder.appending(path: "Pending")
        #expect(try FileManager.default.contentsOfDirectory(atPath: pending.path).isEmpty)
        let again = PhotoLibrary(directory: folder)
        try await again.finishPendingSaves()
        #expect(try await again.checkedRecords().map(\.id) == [clip.id, first.id])
        #expect(try await again.checkedRecords().map(\.printNumber) == [nil, 1])
    }

    @Test func aMarkerNeedsItsOriginalAndNeverReplacesACommittedEdit() async throws {
        let folder = tempDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = PhotoLibrary(directory: folder)
        let first = try await library.add(original: Data([1]), fileExtension: "heic", capturedAt: .now,
                                          cameraID: "unknown", flashFired: true, dateStampOn: false)
        try await library.setStars([first.id], to: true)
        let marker = folder.appending(path: "Pending/\(first.id.uuidString).json")
        try JSONEncoder().encode(first).write(to: marker)
        let saved = try await PhotoLibrary(directory: folder).checkedRecords()
        #expect(saved.count == 1 && saved.first?.starred == true)
        try FileManager.default.removeItem(at: folder.appending(path: "index.json"))
        #expect(try await PhotoLibrary(directory: folder).checkedRecords() == [first])
        try FileManager.default.removeItem(at: await library.originalURL(for: first))
        #expect(try await PhotoLibrary(directory: folder).checkedRecords().isEmpty)
    }

    @Test func missingFirstIndexNumbersRecoveredCapturesByTimeInsteadOfFilename() async throws {
        let folder = tempDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["Pending", "Originals"] {
            try FileManager.default.createDirectory(at: folder.appending(path: name), withIntermediateDirectories: true)
        }
        let early = try #require(UUID(uuidString: "FFFFFFFF-FFFF-4FFF-8FFF-FFFFFFFFFFFF"))
        let late = try #require(UUID(uuidString: "00000000-0000-4000-8000-000000000000"))
        for (id, date) in [(early, Date.distantPast), (late, Date.distantFuture)] {
            let record = PhotoRecord(id: id, capturedAt: date, cameraID: "instant", lookID: "instant",
                                     flashFired: true, dateStampOn: false, originalFilename: "\(id).heic", numberPending: true)
            try JSONEncoder().encode(record).write(to: folder.appending(path: "Pending/\(id).json"))
            try Data([1]).write(to: folder.appending(path: "Originals/\(id).heic"))
        }
        try await PhotoLibrary(directory: folder).finishPendingSaves()
        let stored = try await PhotoLibrary(directory: folder).checkedRecords()
        #expect(stored.map(\.id) == [late, early])
        #expect(stored.map(\.printNumber) == [2, 1])
        #expect(stored.allSatisfy { $0.cameraID == "instant" && $0.flashFired })
    }

    @Test func rejectedMovieLeavesItsSourceInPlace() async throws {
        let folder = tempDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = PhotoLibrary(directory: folder)
        let source = folder.appending(path: "clip.mov")
        try Data([8]).write(to: source)
        await #expect(throws: LibraryError.writeFailed) {
            try await library.add(movieAt: source, duration: 0, capturedAt: .now, cameraID: "camcorder")
        }
        try Data().write(to: folder.appending(path: "Pending"))
        await #expect(throws: LibraryError.writeFailed) {
            try await library.add(movieAt: source, duration: 4, capturedAt: .now, cameraID: "camcorder")
        }
        #expect(try Data(contentsOf: source) == Data([8]))
        #expect(await library.all().isEmpty)
    }

    @Test func onlyTheSessionCanRecoverOlderUnindexedFilesAndARetryKeepsDrawerEdits() async throws {
        let folder = tempDirectory(), destination = tempDirectory()
        defer {
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.removeItem(at: destination)
        }
        let pocket = folder.appending(path: "Library")
        let shot = try await addOne(PhotoLibrary(directory: pocket))
        let files = pocket.appending(path: "Originals")
        let raw = UUID(), video = UUID()
        try Data([9]).write(to: files.appending(path: "\(raw).dng"))
        try Data([8, 7]).write(to: files.appending(path: "\(video).mov"))
        let unexpected = files.appending(path: "\(UUID()).tmp")
        try Data([4]).write(to: unexpected)
        #expect(try await PhotoLibrary(directory: pocket).checkedRecords() == [shot])
        let drawer = PhotoLibrary(directory: destination)
        #expect(await !LockScreenShots.take(from: folder, into: drawer))
        let kept = try await drawer.checkedRecords()
        #expect(Set(kept.map(\.id)) == [raw, video, shot.id])
        #expect(kept.first { $0.id == video }?.isVideo == true)
        try await drawer.addFacts(raw) { $0.caption = "Still here" }
        try FileManager.default.removeItem(at: unexpected)
        let again = PhotoLibrary(directory: destination)
        #expect(await LockScreenShots.take(from: folder, into: again))
        let final = try await again.checkedRecords()
        #expect(final.count == 3)
        #expect(final.first { $0.id == raw }?.caption == "Still here")
        #expect(final.first { $0.id == shot.id }?.printNumber == 1)
    }

    @Test func deletingDuringAPartialHandoffSurvivesRetriesAndAReleaseFailure() async throws {
        let folder = tempDirectory(), destination = tempDirectory()
        defer {
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.removeItem(at: destination)
        }
        let source = PhotoLibrary(directory: folder.appending(path: "Library"))
        let first = try await addOne(source)
        let second = try await addOne(source)
        let missing = await source.originalURL(for: second)
        try Data().write(to: missing)
        let drawer = PhotoLibrary(directory: destination)
        #expect(await !LockScreenShots.take(from: folder, into: drawer))
        #expect(try await drawer.checkedRecords().map(\.id) == [first.id])
        try await drawer.delete(first.id)

        try Data([7]).write(to: missing)
        let again = PhotoLibrary(directory: destination)
        let released = await LockScreenShots.take(from: folder, into: again) { throw LibraryError.writeFailed }
        #expect(!released)
        #expect(try await again.checkedRecords().map(\.id) == [second.id])
        let original = await source.originalURL(for: first)
        try Data([3, 2, 1]).write(to: original)
        #expect(await !LockScreenShots.take(from: folder, into: again))
        try Data([1, 2, 3]).write(to: original)
        let final = PhotoLibrary(directory: destination)
        let finished = await LockScreenShots.take(from: folder, into: final, invalidate: {})
        #expect(finished)
        #expect(try await final.checkedRecords().map(\.id) == [second.id])
        let receipts = destination.appending(path: "Handoffs")
        #expect(try FileManager.default.contentsOfDirectory(atPath: receipts.path).isEmpty)
    }

    @Test func conflictingSessionBytesAreNeverReportedAsTransferred() async throws {
        let folder = tempDirectory(), destination = tempDirectory()
        defer {
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.removeItem(at: destination)
        }
        let source = PhotoLibrary(directory: folder.appending(path: "Library"))
        let shot = try await addOne(source)
        let drawer = PhotoLibrary(directory: destination)
        #expect(await LockScreenShots.take(from: folder, into: drawer))
        let original = await source.originalURL(for: shot)
        try Data([3, 2, 1]).write(to: original)
        #expect(await !LockScreenShots.take(from: folder, into: drawer))
        #expect(try Data(contentsOf: original) == Data([3, 2, 1]))
        #expect(try Data(contentsOf: await drawer.originalURL(for: shot)) == Data([1, 2, 3]))
    }

    @Test func unindexedOriginalMustMatchBeforeAHandoffCanReplaceIt() async throws {
        let folder = tempDirectory(), destination = tempDirectory()
        defer {
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.removeItem(at: destination)
        }
        let source = PhotoLibrary(directory: folder.appending(path: "Library"))
        let shot = try await addOne(source)
        let drawer = PhotoLibrary(directory: destination)
        let saved = try await addOne(drawer)
        let orphan = await drawer.originalURL(for: shot)
        for bytes in [Data([7]), Data([4, 5, 6]), Data([1, 2, 3, 4])] {
            try bytes.write(to: orphan)
            let reopened = PhotoLibrary(directory: destination)
            #expect(await !LockScreenShots.take(from: folder, into: reopened))
            #expect(try Data(contentsOf: orphan) == bytes)
            #expect(try await reopened.checkedRecords() == [saved])
        }
        try Data([1, 2]).write(to: orphan)
        let retry = PhotoLibrary(directory: destination)
        #expect(await LockScreenShots.take(from: folder, into: retry))
        #expect(try Data(contentsOf: orphan) == Data([1, 2, 3]))
        #expect(try await retry.checkedRecords().count == 2)
    }

    @Test func aRecoveredPlaceholderGetsTheOriginalCaptureDetailsOnRetry() async throws {
        let folder = tempDirectory(), destination = tempDirectory()
        defer {
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.removeItem(at: destination)
        }
        let source = PhotoLibrary(directory: folder.appending(path: "Library"))
        var crop = Edits()
        crop.aspect = 1
        let shot = try await source.add(original: Data([4, 2]), fileExtension: "dng", capturedAt: .distantPast,
                                        cameraID: "instant", flashFired: true, dateStampOn: false, edits: crop)
        let originals = destination.appending(path: "Originals")
        try FileManager.default.createDirectory(at: originals, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: await source.originalURL(for: shot), to: originals.appending(path: shot.originalFilename))
        let drawer = PhotoLibrary(directory: destination)
        #expect(try await drawer.checkedRecords().first?.cameraID == "unknown")
        try await drawer.addFacts(shot.id) {
            $0.caption = "Kitchen table"
            $0.starred = true
            $0.memoryTitle = "Afternoon"
            $0.peopleCount = 2
            $0.memoryComplete = true
        }
        #expect(await LockScreenShots.take(from: folder, into: drawer))
        let stored = try await PhotoLibrary(directory: destination).checkedRecords()
        #expect(stored.count == 1)
        let restored = try #require(stored.first)
        #expect(restored.cameraID == "instant" && restored.lookID == "instant")
        #expect(restored.capturedAt == shot.capturedAt && restored.flashFired && !restored.dateStampOn)
        #expect(restored.edits == crop && restored.printNumber == 1)
        #expect(restored.caption == "Kitchen table" && restored.starred == true)
        #expect(restored.peopleCount == 2)
        #expect(restored.memoryComplete != true && restored.memoryTitle == nil)
    }

    @Test(arguments: [true, false])
    func recoveringPackTuningRespectsEditsOnTheBareOriginal(reprinted: Bool) async throws {
        let folder = tempDirectory(), destination = tempDirectory()
        defer {
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.removeItem(at: destination)
        }
        let source = PhotoLibrary(directory: folder.appending(path: "Library"))
        let sitter = PackCamera.sitter.rawValue
        var settings = Edits()
        settings.effect = 0.8
        settings.warmth = 0.25
        settings.aspect = 1.5
        let bytes = Data([4, 8, 12])
        let shot = try await source.add(original: bytes, fileExtension: "heic", capturedAt: .now,
                                        cameraID: sitter, flashFired: false, dateStampOn: false, edits: settings)
        let originals = destination.appending(path: "Originals")
        try FileManager.default.createDirectory(at: originals, withIntermediateDirectories: true)
        try bytes.write(to: originals.appending(path: shot.originalFilename))
        let drawer = PhotoLibrary(directory: destination)
        let bare = try #require(try await drawer.checkedRecords().first)
        #expect(bare.lookID == "unknown")
        var edited = bare
        if reprinted {
            edited.lookID = PackCamera.ember.rawValue
        } else {
            edited.edits = Edits()
            edited.edits?.brightness = 0.45
            edited.edits?.aspect = 1
        }
        try await drawer.update(edited, from: bare)
        #expect(await LockScreenShots.take(from: folder, into: drawer))
        let reopened = PhotoLibrary(directory: destination)
        #expect(await LockScreenShots.take(from: folder, into: reopened))
        let records = try await reopened.checkedRecords()
        #expect(records.count == 1)
        let restored = try #require(records.first)
        #expect(restored.cameraID == sitter)
        #expect(restored.lookID == (reprinted ? PackCamera.ember.rawValue : sitter))
        #expect(restored.renderRequest.effect == (reprinted ? 0 : 0.8))
        #expect(restored.edits?.warmth == 0.25)
        #expect(restored.edits?.brightness == (reprinted ? 0 : 0.45))
        #expect(restored.edits?.aspect == (reprinted ? 1.5 : 1))
        #expect(try Data(contentsOf: await reopened.originalURL(for: restored)) == bytes)
        if reprinted {
            // Reset was tapped while the source camera still read "unknown".
            var reset = edited
            reset.lookID = edited.cameraID
            reset.edits = nil
            try await reopened.update(reset, from: edited)
            let updated = try #require(try await reopened.checkedRecords().first)
            #expect(updated.lookID == sitter)
            #expect(updated.cameraID == sitter)
        }
    }

    @Test func looseFilesKeepDistinctIdentitiesOnReplayAndLinksAreLeftAlone() async throws {
        let folder = tempDirectory(), destination = tempDirectory()
        defer {
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.removeItem(at: destination)
        }
        let first = folder.appending(path: "a.heic")
        let second = folder.appending(path: "b.heic")
        try Data([6]).write(to: first)
        try Data([6]).write(to: second)
        #expect(await LockScreenShots.take(from: folder, into: PhotoLibrary(directory: destination)))
        // Replay after a crash between writing the drawer and removing the original.
        try Data([6]).write(to: first)
        let linked = folder.appending(path: "link.heic")
        try FileManager.default.createSymbolicLink(at: linked, withDestinationURL: destination.appending(path: "index.json"))
        let drawer = PhotoLibrary(directory: destination)
        #expect(await !LockScreenShots.take(from: folder, into: drawer))
        #expect(try await drawer.checkedRecords().count == 2)
        #expect(FileManager.default.fileExists(atPath: linked.path))
        #expect(!FileManager.default.fileExists(atPath: first.path))
    }

    @Test func aPendingCaptureHoldsTheSessionUntilItsOriginalAppears() async throws {
        let files = FileManager.default
        let folder = tempDirectory(), destination = tempDirectory()
        defer {
            try? files.removeItem(at: folder)
            try? files.removeItem(at: destination)
        }
        let pocket = folder.appending(path: "Library")
        let source = PhotoLibrary(directory: pocket)
        let first = try await addOne(source, at: .distantPast)
        let next = PhotoRecord(id: UUID(), capturedAt: .now, cameraID: "pink-compact", lookID: "pink-compact",
                               flashFired: true, dateStampOn: false, originalFilename: "next.heic", numberPending: true)
        try JSONEncoder().encode(next).write(to: pocket.appending(path: "Pending/\(next.id).json"))
        let drawer = PhotoLibrary(directory: destination)
        #expect(await !LockScreenShots.take(from: folder, into: drawer) {
            Issue.record("Released a session while the next original was unavailable")
        })
        #expect(try await drawer.checkedRecords().map(\.id) == [first.id])

        try Data([5, 6]).write(to: await source.originalURL(for: next))
        let reopened = PhotoLibrary(directory: destination)
        #expect(await LockScreenShots.take(from: folder, into: reopened, invalidate: {}))
        let stored = try await reopened.checkedRecords()
        #expect(stored.map(\.id) == [next.id, first.id])
        #expect(stored.map(\.printNumber) == [2, 1])
        #expect(stored.first?.flashFired == true)
    }

    @Test func staleEmptyLockScreenArtifactsReleaseOnlyAfterTheRealPhotoIsSafe() async throws {
        let files = FileManager.default
        let folder = tempDirectory(), destination = tempDirectory()
        defer {
            try? files.removeItem(at: folder)
            try? files.removeItem(at: destination)
        }
        let pocket = folder.appending(path: "Library")
        let source = PhotoLibrary(directory: pocket)
        let shot = try await addOne(source)
        let id = UUID()
        let interrupted = PhotoRecord(id: id, capturedAt: .distantPast, cameraID: "instant", lookID: "instant",
                                      flashFired: false, dateStampOn: false, originalFilename: "\(id).heic")
        let marker = pocket.appending(path: "Pending/\(id).json")
        try JSONEncoder().encode(interrupted).write(to: marker)
        let empty = folder.appending(path: "old.HEIC")
        try Data().write(to: empty)
        let drawer = PhotoLibrary(directory: destination)
        #expect(await !LockScreenShots.take(from: folder, into: drawer) { Issue.record("Fresh files") })
        for url in [marker, empty, pocket.appending(path: "index.json"), await source.originalURL(for: shot)] {
            try files.setAttributes([.modificationDate: Date.now.addingTimeInterval(-7200)], ofItemAtPath: url.path)
        }
        let reopened = PhotoLibrary(directory: destination)
        let stale = try LockScreenShots.Session(folder)
        try Data([8, 9]).write(to: empty)
        #expect(await !stale.transfer(into: reopened) { Issue.record("Changed before release") })
        #expect(await !LockScreenShots.take(from: folder, into: reopened) { Issue.record("Recent write") })
        try files.setAttributes([.modificationDate: Date.now.addingTimeInterval(-7200)], ofItemAtPath: empty.path)
        #expect(await LockScreenShots.take(from: folder, into: reopened, invalidate: {}))
        let stored = try await reopened.checkedRecords()
        #expect(stored.count == 2 && stored.contains { $0.id == shot.id })
    }

    @Test func onlyAnOldEmptyRegularLegacyFileCanBeIgnored() async throws {
        let folder = tempDirectory(), destination = tempDirectory()
        defer {
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.removeItem(at: destination)
        }
        let empty = folder.appending(path: "old.heic")
        try Data().write(to: empty)
        let drawer = PhotoLibrary(directory: destination)
        #expect(await !LockScreenShots.take(from: folder, into: drawer, invalidate: {}))
        try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-7200)], ofItemAtPath: empty.path)
        #expect(await LockScreenShots.take(from: folder, into: drawer, invalidate: {}))
        #expect(try await drawer.checkedRecords().isEmpty)
    }

    @Test func aDifferentFileCannotRepairAMissingPhotoWithTheSameID() async throws {
        let folder = tempDirectory(), destination = tempDirectory()
        defer {
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.removeItem(at: destination)
        }
        let source = PhotoLibrary(directory: folder.appending(path: "Library"))
        let shot = try await addOne(source)
        let drawer = PhotoLibrary(directory: destination)
        #expect(await LockScreenShots.take(from: folder, into: drawer))
        let missing = await drawer.originalURL(for: shot)
        try FileManager.default.removeItem(at: missing)
        try FileManager.default.removeItem(at: await source.originalURL(for: shot))
        try FileManager.default.removeItem(at: folder.appending(path: "Library/index.json"))
        let movie = folder.appending(path: "Library/Originals/\(shot.id).mov")
        try Data([8, 9]).write(to: movie)
        #expect(await !LockScreenShots.take(from: folder, into: drawer, invalidate: {}))
        #expect(!FileManager.default.fileExists(atPath: missing.path))
        #expect(try Data(contentsOf: movie) == Data([8, 9]))
    }

    @Test func unlockingAnotherOriginalRequiresAFreshSessionBeforeRelease() async throws {
        let folder = tempDirectory(), destination = tempDirectory()
        defer {
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.removeItem(at: destination)
        }
        let source = PhotoLibrary(directory: folder.appending(path: "Library"))
        let first = try await addOne(source)
        let starting = try LockScreenShots.Session(folder)
        let movie = folder.appending(path: "finished.mov")
        try Data([3, 4]).write(to: movie)
        let second = try await source.add(movieAt: movie, duration: 1.75, capturedAt: .now, cameraID: "camcorder")
        let drawer = PhotoLibrary(directory: destination)
        let stale = await starting.transfer(into: drawer) { Issue.record("Released a changed session") }
        #expect(!stale)
        let reopened = PhotoLibrary(directory: destination)
        let finished = await LockScreenShots.take(from: folder, into: reopened, invalidate: {})
        #expect(finished)
        let stored = try await reopened.checkedRecords()
        #expect(stored.count == 2)
        #expect(stored.first { $0.id == first.id }?.printNumber == 1)
        #expect(stored.first { $0.id == second.id }?.duration == 1.75)
        #expect(try Data(contentsOf: await reopened.originalURL(for: second)) == Data([3, 4]))
    }

    @Test func aFailedSystemReleaseKeepsLooseOriginalsAvailableForRetry() async throws {
        let folder = tempDirectory(), destination = tempDirectory()
        defer {
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.removeItem(at: destination)
        }
        let photo = folder.appending(path: "one.heic")
        try Data([1, 4, 6]).write(to: photo)
        let first = PhotoLibrary(directory: destination)
        let released = await LockScreenShots.take(from: folder, into: first) { throw LibraryError.writeFailed }
        #expect(!released)
        #expect(try Data(contentsOf: photo) == Data([1, 4, 6]))
        let initial = try await first.checkedRecords()
        #expect(initial.count == 1)
        let retry = PhotoLibrary(directory: destination)
        let complete = await LockScreenShots.take(from: folder, into: retry, invalidate: {})
        #expect(complete)
        #expect(try await retry.checkedRecords() == initial)
    }

    @Test func anUnrecognizedLooseMovieKeepsItsSessionAlive() async throws {
        let folder = tempDirectory(), destination = tempDirectory()
        defer {
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.removeItem(at: destination)
        }
        let movie = folder.appending(path: "unfinished.MOV")
        try Data([4, 8]).write(to: movie)
        let source = PhotoLibrary(directory: folder.appending(path: "Library"))
        let shot = try await addOne(source)
        let drawer = PhotoLibrary(directory: destination)
        let finished = await LockScreenShots.take(from: folder, into: drawer) { Issue.record("Dropped a loose movie") }
        #expect(!finished)
        #expect(try Data(contentsOf: movie) == Data([4, 8]))
        #expect(try await drawer.checkedRecords().map(\.id) == [shot.id])
    }

    @Test func interruptedLockScreenSaveAndBlockedDrawerIndexRecoverExactlyOnce() async throws {
        let files = FileManager.default
        let folder = tempDirectory(), destination = tempDirectory()
        defer {
            try? files.removeItem(at: folder)
            try? files.removeItem(at: destination)
        }
        func blockIndex(in directory: URL) throws {
            let index = directory.appending(path: "index.json")
            try files.moveItem(at: index, to: directory.appending(path: "previous.json"))
            try files.createDirectory(at: index, withIntermediateDirectories: false)
        }
        func restoreIndex(in directory: URL) throws {
            let index = directory.appending(path: "index.json")
            try files.removeItem(at: index)
            try files.moveItem(at: directory.appending(path: "previous.json"), to: index)
        }

        let pocket = folder.appending(path: "Library")
        let source = PhotoLibrary(directory: pocket)
        let first = try await addOne(source, at: .distantPast)
        try blockIndex(in: pocket)
        let last = try await addOne(source, bytes: [5, 7])
        try restoreIndex(in: pocket)

        let drawer = PhotoLibrary(directory: destination)
        let original = try await addOne(drawer)
        try await drawer.numberPrint(original.id)
        try blockIndex(in: destination)
        let staging = destination.appending(path: "Handoffs/\(last.id).part")
        try files.createDirectory(at: staging.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([5]).write(to: staging)
        let accepted = await LockScreenShots.take(from: folder, into: drawer) {
            Issue.record("Released a session before the destination index could be committed")
        }
        #expect(!accepted)
        #expect(!files.fileExists(atPath: staging.path))
        #expect(try Data(contentsOf: await source.originalURL(for: last)) == Data([5, 7]))
        try restoreIndex(in: destination)

        let reopened = PhotoLibrary(directory: destination)
        try await reopened.finishPendingSaves()
        let complete = await LockScreenShots.take(from: folder, into: reopened, invalidate: {})
        #expect(complete)
        let after = PhotoLibrary(directory: destination)
        let rows = try await after.checkedRecords()
        #expect(rows.count == 3)
        #expect(rows.first { $0.id == original.id }?.printNumber == 1)
        #expect(rows.first { $0.id == first.id }?.printNumber == 2)
        #expect(rows.first { $0.id == last.id }?.printNumber == 3)
        #expect(try Data(contentsOf: await after.originalURL(for: last)) == Data([5, 7]))
    }
}

extension PhotoLibraryTests {
    @Test(arguments: ["collision", "replacement", "invalid"])
    func badRowIDRecoversNamedOriginalWithoutClaimingANeighbour(damage: String) async throws {
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let library = PhotoLibrary(directory: dir)
        let a = try await addOne(library)
        let b = try await addOne(library, bytes: [9])
        let unrelated = UUID()
        try Data([8]).write(to: dir.appending(path: "Originals/\(unrelated).heic"))
        let index = dir.appending(path: "index.json")
        var rows = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: index)) as? [[String: Any]])
        rows[0]["id"] = switch damage {
        case "collision": b.id.uuidString
        case "invalid": "bad UUID"
        default: UUID().uuidString
        }
        rows[0]["caption"] = "Untrusted"
        rows[1]["caption"] = "Keep this"
        try JSONSerialization.data(withJSONObject: rows).write(to: index)
        let c = try await addOne(PhotoLibrary(directory: dir))
        let reopened = PhotoLibrary(directory: dir)
        let seen = try await reopened.checkedRecords()
        #expect(Set(seen.map(\.id)) == [a.id, b.id, c.id])
        #expect(seen.count == 3)
        #expect(seen.first { $0.id == b.id }?.caption == "Keep this")
        let recovered = try #require(seen.first { $0.id == a.id })
        #expect(recovered.caption == nil)
        #expect(try Data(contentsOf: await reopened.originalURL(for: recovered)) == Data([1, 2, 3]))
    }
}
