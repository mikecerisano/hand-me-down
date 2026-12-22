import Foundation
import os
import Testing
@testable import SnapshotDrawer

private actor CopiesSpy {
    var submitted = [PhotoRecord]()
    func submit(_ record: PhotoRecord) -> PhotoSaveResult {
        submitted.append(record)
        return .saved
    }
}

@Suite struct DrawerProtectionTests {
    private let fs = FileManager.default

    private func shoot(_ library: PhotoLibrary, imported: Bool = false) async throws -> PhotoRecord {
        try await library.add(original: Data([1,2,3,4]), fileExtension: "heic", capturedAt: Date(),
                              cameraID: "pink-compact", flashFired: false, dateStampOn: true, imported: imported)
    }

    @Test func uploadNeedsBothIndexAndEveryOriginal() throws {
        let root = tempDirectory()
        defer { try? fs.removeItem(at: root) }
        var upload = DrawerCloud.Upload(created: .now, index: "index", originals: ["a", "b"])
        let partial = upload.poll(in: root) { $0.lastPathComponent == "b" ? .uploaded : .queued }
        #expect(partial.uploaded == 1 && partial.total == 2 && !partial.complete)
        #expect(partial.fraction > 0 && partial.fraction < 1)
        let waiting = upload.poll(in: root) { $0.lastPathComponent != "index" ? .uploaded : .queued }
        #expect(waiting.uploaded == 2 && !waiting.complete && waiting.fraction < 1)
        let lost = upload.poll(in: root) { $0.lastPathComponent != "b" ? .uploaded : .queued }
        #expect(lost.indexUploaded && lost.uploaded == 1 && !lost.complete)
        let done = upload.poll(in: root) { _ in .uploaded }
        #expect(done.complete && done.fraction == 1)
    }

    @Test func earlyIndexCannotMaskErrorsOrUnconfirmedOriginals() throws {
        let root = tempDirectory()
        defer { try? fs.removeItem(at: root) }
        var upload = DrawerCloud.Upload(created: .now, index: "index", originals: ["a", "b", "c"])
        let initial = upload.poll(in: root) { $0.lastPathComponent == "index" ? .uploaded : .queued }
        #expect(!initial.complete && initial.uploaded == 0)
        #expect(throws: DrawerCloud.Problem.self) {
            try upload.poll(in: root) { url in
                if url.lastPathComponent == "c" { throw DrawerCloud.Problem.unavailable }
                return .queued
            }
        }
        #expect(upload.pending?.count == 3)
        let partial = upload.poll(in: root) { $0.lastPathComponent != "c" ? .uploaded : .queued }
        #expect(!partial.complete && partial.uploaded == 2)
        var checked = [String]()
        _ = upload.poll(in: root) { url in
            checked.append(url.lastPathComponent)
            return .queued
        }
        #expect(checked == ["index", "c"])
    }

    @Test func waitingOnlyAppearsBetweenBatchesAndClearsOnActivity() {
        let root = URL.temporaryDirectory
        let start = ContinuousClock.now
        var upload = DrawerCloud.Upload(created: .now, index: "index", originals: ["a", "b"])
        func sample(_ seconds: Int, _ state: DrawerCloud.Upload.State) -> DrawerCloud.Progress {
            upload.poll(in: root, at: start.advanced(by: .seconds(seconds))) { url in
                url.lastPathComponent == "a" ? .uploaded : state
            }
        }
        #expect(!sample(0, .queued).waitingForCloud)
        #expect(!sample(10, .queued).waitingForCloud)
        let waiting = sample(16, .queued)
        #expect(waiting.waitingForCloud && waiting.uploaded == 1 && !waiting.complete)
        #expect(!sample(17, .uploading).waitingForCloud)
        #expect(!sample(90, .uploading).waitingForCloud)
        #expect(sample(108, .queued).waitingForCloud)
        let done = sample(120, .uploaded)
        #expect(done.complete && !done.waitingForCloud)
    }

    @Test func discoverOnlyDatedIndexesIncludingICloudPlaceholders() {
        let name = "Drawer-1800000000-\(UUID()).json"
        #expect(DrawerArchive.indexName(name) == name)
        #expect(DrawerArchive.indexName("." + name + ".icloud") == name)
        for invalid in ["." + name, name + ".icloud", "../" + name, ".temp.icloud", ".a.heic.icloud"] {
            #expect(DrawerArchive.indexName(invalid) == nil)
        }
    }

    @Test func accountChangeBeforeCommitLeavesNoRestorablePartialBackup() async throws {
        let root = tempDirectory()
        defer { try? fs.removeItem(at: root) }
        let library = PhotoLibrary(directory: root.appending(path: "source"))
        let archive = DrawerArchive()
        _ = try await shoot(library)
        // Simulate account loss once the asset is staged, before the index write.
        await #expect(throws: DrawerCloud.Problem.self) {
            try await archive.save(library: library, in: root, verify: false) {
                if try FileManager.default.contentsOfDirectory(atPath: root.path).contains(where: { $0.hasSuffix(".heic") }) {
                    throw DrawerCloud.Problem.account
                }
            }
        }
        let partial = try fs.contentsOfDirectory(atPath: root.path)
        #expect(!partial.contains(where: DrawerArchive.isIndex))
        #expect(partial.filter { $0.hasSuffix(".heic") }.count == 1)
        _ = try await archive.save(library: library, in: root, verify: false)
        let complete = try fs.contentsOfDirectory(atPath: root.path)
        #expect(complete.filter(DrawerArchive.isIndex).count == 1)
        #expect(complete.filter { $0.hasSuffix(".heic") }.count == 1)
    }

    @Test func versionsShareBytesAndRestoreWithoutOverwritingEdits() async throws {
        let root = tempDirectory()
        defer { try? fs.removeItem(at: root) }
        let library = PhotoLibrary(directory: root.appending(path: "source"))
        let target = PhotoLibrary(directory: root.appending(path: "target"))
        let archive = DrawerArchive()
        let saved = try await shoot(library)
        let first = try await archive.save(library: library, in: root, verify: false)
        let again = try await archive.save(library: library, in: root, verify: false)
        #expect(first == again)
        let coldStart = try await DrawerArchive().save(library: library, in: root, verify: false)
        #expect(first == coldStart)
        let earlier = try Set(fs.contentsOfDirectory(atPath: root.path))
        try await library.addFacts(saved.id) { $0.caption = "Written on the back"; $0.starred = true }
        let edited = try await archive.save(library: library, in: root, verify: false)
        #expect(first.items.first?.digest == edited.items.first?.digest)
        let added = try Set(fs.contentsOfDirectory(atPath: root.path)).subtracting(earlier)
        #expect(added.count == 1)
        let index = try #require(added.first)
        #expect(DrawerArchive.isIndex(index))
        try await library.delete(saved.id)
        #expect(try await archive.restore(from: root, index: index, library: target) == 1)
        let record = try #require(try await target.checkedRecords().first)
        #expect(record.arrivedAt == nil)
        #expect(record.starred == true && record.caption == "Written on the back")
        let bytes = try Data(contentsOf: await target.originalURL(for: record))
        #expect(bytes == Data([1,2,3,4]))
        try await target.addFacts(saved.id) { $0.caption = "Newer local edit" }
        #expect(try await archive.restore(from: root, index: index, library: target) == 0)
        #expect(try await target.checkedRecords().first?.caption == "Newer local edit")
    }

    @Test func unknownNestedFileKeepsEvenAnOldSession() async throws {
        let root = tempDirectory(), destination = tempDirectory()
        defer { try? fs.removeItem(at: root); try? fs.removeItem(at: destination) }
        let folder = root.appending(path: "Library/Staging")
        try fs.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data([1, 2]).write(to: folder.appending(path: "clip.mov"))
        for path in [folder, folder.deletingLastPathComponent(), root] {
            try fs.setAttributes([.modificationDate: Date.now.addingTimeInterval(-7200)], ofItemAtPath: path.path)
        }
        let library = PhotoLibrary(directory: destination)
        #expect(await !LockScreenShots.take(from: root, into: library) { Issue.record("Discarded unknown media") })
    }

    @Test func restoreRejectsDamagedMediaAndEscapingPaths() async throws {
        let root = tempDirectory()
        defer { try? fs.removeItem(at: root) }
        let library = PhotoLibrary(directory: root.appending(path: "source"))
        let target = PhotoLibrary(directory: root.appending(path: "target"))
        let archive = DrawerArchive()
        _ = try await shoot(library)
        let snap = try await archive.save(library: library, in: root, verify: false)
        let asset = try #require(snap.items.first)
        let index = try #require(try fs.contentsOfDirectory(atPath: root.path).first(where: DrawerArchive.isIndex))
        #expect(!DrawerArchive.isIndex("../" + index))
        try Data([4,3,2,1]).write(to: root.appending(component: asset.name))
        await #expect(throws: DrawerArchive.Failure.self) {
            try await archive.restore(from: root, index: index, library: target)
        }
        #expect(await target.all().isEmpty)
        let bad = DrawerArchive.Item(record: asset.record, digest: "../outside", bytes: 4)
        #expect(throws: DrawerArchive.Failure.self) { try DrawerArchive.validate(bad) }
    }

    @Test func copiesAreNewOnlyAndUseCaptureTimeEditsExactlyOnce() async throws {
        let root = tempDirectory()
        defer { try? fs.removeItem(at: root) }
        let library = PhotoLibrary(directory: root)
        let queue = PhotoCopies(in: root)
        let old = try await shoot(library)
        let consent = CopyChoice.Consent(choice: .both, since: .now, generation: UUID())
        let shot = try await shoot(library)
        let imported = try await shoot(library, imported: true)
        for record in [old, shot, imported] { try queue.enqueue(record, consent: consent) }
        try await library.addFacts(shot.id) { $0.caption = "Later" }
        let spy = CopiesSpy()
        for _ in 0..<2 {
            let notice = try await queue.drain(library: library, consent: consent, current: { consent.generation }) {
                record, _, _ in await spy.submit(record)
            }
            #expect(notice == nil)
        }
        #expect(await spy.submitted == [shot])
    }

    @Test func interruptedSubmissionAndRevokedConsentNeverWriteAgain() async throws {
        let root = tempDirectory()
        defer { try? fs.removeItem(at: root) }
        let library = PhotoLibrary(directory: root)
        let queue = PhotoCopies(in: root)
        let consent = CopyChoice.Consent(choice: .original, since: .now, generation: UUID())
        let shot = try await shoot(library)
        try queue.enqueue(shot, consent: consent)
        let ticket = queue.folder.appending(component: shot.id.uuidString + ".json")
        let uncertain = PhotoCopies.Job(record: shot, generation: consent.generation, submitted: true)
        try JSONEncoder().encode(uncertain).write(to: ticket)
        let spy = CopiesSpy()
        let notice = try await queue.drain(library: library, consent: consent, current: { consent.generation }) {
            record, _, _ in await spy.submit(record)
        }
        #expect(notice != nil)
        let new = try await shoot(library)
        try queue.enqueue(new, consent: consent)
        _ = try await queue.drain(library: library, consent: nil, current: { nil }) { record, _, _ in await spy.submit(record) }
        #expect(await spy.submitted.isEmpty)
        #expect(try fs.contentsOfDirectory(atPath: queue.folder.path).isEmpty)
    }
}

extension DrawerProtectionTests {
    @Test func localBinKeepsOriginalAndEditsAcrossRelaunch() async throws {
        let root = tempDirectory()
        defer { try? fs.removeItem(at: root) }
        let library = PhotoLibrary(directory: root)
        let photo = try await shoot(library)
        try await library.addFacts(photo.id) { $0.caption = "A keeper"; $0.starred = true }
        let video = try await library.add(original: Data([7,6,5]), fileExtension: "mov", capturedAt: .now,
                                          cameraID: "tape", flashFired: false, dateStampOn: false)
        _ = try await library.delete([photo.id, video.id])
        let reopened = PhotoLibrary(directory: root)
        let bin = try await reopened.recentlyDeleted()
        #expect(bin.count == 2)
        let deleted = try #require(bin.first { $0.id == photo.id })
        #expect(deleted.daysLeft(at: .now) == 30)
        #expect(deleted.daysLeft(at: deleted.change.expiry.addingTimeInterval(-1)) == 1)
        #expect(try Data(contentsOf: deleted.url) == Data([1,2,3,4]))
        try await reopened.resolveDeleted([deleted.change], permanently: false)
        let active = try #require(try await reopened.checkedRecords().first)
        #expect(active.id == photo.id && active.starred == true && active.caption == "A keeper")
        #expect(active.arrivedAt == nil)
        let movie = try #require(try await reopened.recentlyDeleted().first)
        #expect(movie.id == video.id && movie.record.isVideo)
        try await reopened.resolveDeleted([movie.change], permanently: true)
        #expect(!fs.fileExists(atPath: movie.url.path))
        try await reopened.delete(photo.id)
        await #expect(throws: LibraryError.writeFailed) {
            try await reopened.resolveDeleted([deleted.change], permanently: true)
        }
        let current = try #require(try await reopened.recentlyDeleted().first)
        #expect(try await reopened.recentlyDeleted(now: current.change.expiry).isEmpty)
        #expect(!fs.fileExists(atPath: current.url.path))
        #expect(try await PhotoLibrary(directory: root).checkedRecords().isEmpty)
    }

    @Test func oldCloudVersionsRespectDeletionRecoveryAndPurge() async throws {
        let root = tempDirectory()
        defer { try? fs.removeItem(at: root) }
        let library = PhotoLibrary(directory: root.appending(path: "source"))
        let folder = root.appending(path: "cloud")
        try fs.createDirectory(at: folder, withIntermediateDirectories: false)
        let archive = DrawerArchive()
        let photo = try await shoot(library)
        let active = try await archive.save(library: library, in: folder, verify: false, trackingChanges: true)
        let original = folder.appending(component: try #require(active.items.first).name)
        let first = try #require(try fs.contentsOfDirectory(atPath: folder.path).first(where: DrawerArchive.isIndex))
        try await library.delete(photo.id)
        let empty = try await archive.save(library: library, in: folder, verify: false, trackingChanges: true)
        #expect(empty.items.isEmpty && empty.trash?.count == 1)
        let deletion = try #require(empty.changes?.first)
        #expect(DrawerChange(marker: deletion.marker) == deletion)
        #expect(DrawerChange(marker: "../" + deletion.marker) == nil)
        let fresh = PhotoLibrary(directory: root.appending(path: "new"))
        await #expect(throws: DrawerArchive.Failure.empty) {
            try await DrawerArchive().save(library: fresh, in: folder, verify: false, trackingChanges: true)
        }
        #expect(fs.fileExists(atPath: original.path))
        #expect(try await archive.restore(from: folder, index: first, library: fresh, trackingChanges: true) == 1)
        #expect(try await fresh.checkedRecords().isEmpty)
        #expect(try await fresh.recentlyDeleted().first?.change == deletion)
        try await fresh.resolveDeleted([deletion], permanently: false)
        _ = try await archive.save(library: fresh, in: folder, verify: true, trackingChanges: true)
        let third = PhotoLibrary(directory: root.appending(path: "third"))
        #expect(try await archive.restore(from: folder, index: first, library: third, trackingChanges: true) == 1)
        #expect(try await third.checkedRecords().first?.id == photo.id)
        try await fresh.delete(photo.id)
        let next = try #require(try await fresh.recentlyDeleted().first)
        try await fresh.resolveDeleted([next.change], permanently: true)
        let final = try await archive.save(library: fresh, in: folder, verify: false, trackingChanges: true)
        let purge = try #require(final.changes?.first)
        #expect(purge.action == .purged)
        let spare = folder.appending(component: "unrelated.heic")
        try Data([4]).write(to: spare)
        try await archive.retire([purge], in: folder)
        #expect(!fs.fileExists(atPath: original.path) && fs.fileExists(atPath: spare.path))
        let other = PhotoLibrary(directory: root.appending(path: "fourth"))
        #expect(try await archive.restore(from: folder, index: first, library: other, trackingChanges: true) == 0)
        #expect(try await other.recentlyDeleted().isEmpty)
    }

    @Test func emptyBackupWaitsForBinAndDeletionReceipts() {
        var upload = DrawerCloud.Upload(created: .now, index: "index", originals: [], extra: ["trash", "change"])
        let first = upload.poll(in: .temporaryDirectory) { $0.lastPathComponent == "index" ? .uploaded : .queued }
        #expect(!first.complete && first.total == 0)
        #expect(upload.poll(in: .temporaryDirectory) { _ in .uploaded }.complete)
    }
}

/// One bad item, one stale device or one damaged copy must never cost the rest of the drawer.
extension DrawerProtectionTests {
    private func indexes(_ folder: URL) throws -> [String] {
        try fs.contentsOfDirectory(atPath: folder.path).filter(DrawerArchive.isIndex).sorted(by: >)
    }

    private func setUp() throws -> (root: URL, folder: URL, library: PhotoLibrary) {
        let root = tempDirectory()
        let folder = root.appending(path: "cloud")
        try fs.createDirectory(at: folder, withIntermediateDirectories: true)
        return (root, folder, PhotoLibrary(directory: root.appending(path: "source")))
    }

    @Test(arguments: ["gif", "webp", "tiff", "cr2"])
    func everyImportedFormatIsBackedUpAndRestored(format: String) async throws {
        let (root, folder, library) = try setUp()
        defer { try? fs.removeItem(at: root) }
        let photo = try await library.add(original: Data([9, 8, 7]), fileExtension: format, capturedAt: .now,
                                          cameraID: "pink-compact", flashFired: false, dateStampOn: false, imported: true)
        let saved = try await DrawerArchive().save(library: library, in: folder, verify: false)
        #expect(saved.items.map(\.record.id) == [photo.id])
        let fresh = PhotoLibrary(directory: root.appending(path: "new"))
        #expect(try await DrawerArchive().restore(from: folder, index: try #require(indexes(folder).first), library: fresh) == 1)
        let restored = try #require(await fresh.all().first)
        #expect(try Data(contentsOf: await fresh.originalURL(for: restored)) == Data([9, 8, 7]))
    }

    @Test func aMissingOriginalDoesNotStopOtherPhotosBackingUp() async throws {
        let (root, folder, library) = try setUp()
        defer { try? fs.removeItem(at: root) }
        let lost = try await shoot(library), good = try await shoot(library)
        try fs.removeItem(at: await library.originalURL(for: lost))
        let saved = try await DrawerArchive().save(library: library, in: folder, verify: false)
        #expect(saved.items.map(\.record.id) == [good.id])
    }

    @Test func anOriginalLostAfterBackupStaysInTheNextIndex() async throws {
        let (root, folder, library) = try setUp()
        defer { try? fs.removeItem(at: root) }
        let lost = try await shoot(library), good = try await shoot(library)
        _ = try await DrawerArchive().save(library: library, in: folder, verify: false)
        try fs.removeItem(at: await library.originalURL(for: lost))
        try await library.addFacts(good.id) { $0.starred = true }
        let next = try await DrawerArchive().save(library: library, in: folder, verify: false)
        #expect(Set(next.items.map(\.record.id)) == [lost.id, good.id])
    }

    @Test func aDamagedBackupCopyIsReplacedFromTheOriginal() async throws {
        let (root, folder, library) = try setUp()
        defer { try? fs.removeItem(at: root) }
        _ = try await shoot(library)
        let archive = DrawerArchive()
        let copy = folder.appending(component: try #require(try await archive.save(library: library, in: folder, verify: false).items.first).name)
        try Data([4, 3, 2, 1]).write(to: copy)
        _ = try await archive.save(library: library, in: folder, verify: true)
        #expect(try Data(contentsOf: copy) == Data([1, 2, 3, 4]))
    }

    @Test(arguments: [nil, Data(), Data([1, 2])])
    func restoreRepairsAMissingOrTruncatedOriginal(damage: Data?) async throws {
        let (root, folder, library) = try setUp()
        defer { try? fs.removeItem(at: root) }
        let photo = try await shoot(library)
        try await library.addFacts(photo.id) { $0.caption = "Mine" }
        _ = try await DrawerArchive().save(library: library, in: folder, verify: false)
        let original = await library.originalURL(for: photo)
        if let damage { try damage.write(to: original) } else { try fs.removeItem(at: original) }
        #expect(try await DrawerArchive().restore(from: folder, index: try #require(indexes(folder).first), library: library) == 1)
        #expect(try Data(contentsOf: original) == Data([1, 2, 3, 4]))
        #expect(await library.all().map(\.caption) == ["Mine"])
    }

    @Test func aPhotoStillOnThisPhoneSurvivesAnotherDevicesPurge() async throws {
        let (root, folder, library) = try setUp()
        defer { try? fs.removeItem(at: root) }
        let photo = try await shoot(library)
        let archive = DrawerArchive()
        let item = try #require(try await archive.save(library: library, in: folder, verify: false, trackingChanges: true).items.first)
        let purge = DrawerChange(id: photo.id, digest: item.digest, ext: "heic", date: .now, action: .purged)
        try JSONEncoder().encode(purge).write(to: folder.appending(component: purge.marker))
        try fs.removeItem(at: folder.appending(component: item.name))
        _ = try await archive.save(library: library, in: folder, verify: false, trackingChanges: true)
        // Another device's older decision can no longer remove the shared copy.
        try await archive.retire([purge], in: folder)
        let fresh = PhotoLibrary(directory: root.appending(path: "new"))
        #expect(try await archive.restore(from: folder, index: try #require(indexes(folder).first), library: fresh, trackingChanges: true) == 1)
        #expect(await fresh.all().map(\.id) == [photo.id])
        // The claim is stable. It must not write another index on every pass.
        let count = try indexes(folder).count
        _ = try await archive.save(library: library, in: folder, verify: false, trackingChanges: true)
        #expect(try indexes(folder).count == count)
    }

    @Test func expiringADeletionNeverOutranksALaterRecovery() async throws {
        let (root, _, library) = try setUp()
        defer { try? fs.removeItem(at: root) }
        let photo = try await shoot(library)
        try await library.delete(photo.id)
        let deleted = try #require(try await library.recentlyDeleted().first).change
        let recoveredElsewhere = deleted.changing(to: .recovered, at: deleted.date.addingTimeInterval(86_400))
        let expired = try #require(try await library.binSnapshot(now: deleted.expiry).changes.first)
        #expect(expired.action == .purged)
        #expect(expired.time > deleted.time && expired.time < recoveredElsewhere.time)
    }

    @Test func aFolderBackupCanBringBackAPermanentlyDeletedPhoto() async throws {
        let (root, folder, library) = try setUp()
        defer { try? fs.removeItem(at: root) }
        let photo = try await shoot(library)
        _ = try await DrawerArchive().save(library: library, in: folder, verify: false)
        try await library.delete(photo.id)
        let index = try #require(indexes(folder).first)
        // Still recoverable in the bin, so a restore leaves it there.
        #expect(try await DrawerArchive().restore(from: folder, index: index, library: library) == 0)
        try await library.resolveDeleted(try await library.recentlyDeleted().map(\.change), permanently: true)
        #expect(try await DrawerArchive().restore(from: folder, index: index, library: library) == 1)
        #expect(await library.all().map(\.id) == [photo.id])
        #expect(try await library.binSnapshot().changes.map(\.action) == [.recovered])
    }

    @Test func deletingAPhotoWhoseOriginalIsGoneStillReachesTheBackup() async throws {
        let (root, folder, library) = try setUp()
        defer { try? fs.removeItem(at: root) }
        let photo = try await shoot(library)
        let archive = DrawerArchive()
        _ = try await archive.save(library: library, in: folder, verify: false, trackingChanges: true)
        let index = try #require(indexes(folder).first)
        try fs.removeItem(at: await library.originalURL(for: photo))
        try await library.delete(photo.id)
        _ = try await archive.save(library: library, in: folder, verify: false, trackingChanges: true)
        let fresh = PhotoLibrary(directory: root.appending(path: "new"))
        _ = try await archive.restore(from: folder, index: index, library: fresh, trackingChanges: true)
        #expect(await fresh.all().isEmpty)
        #expect(try await fresh.recentlyDeleted().map(\.id) == [photo.id])
    }

    @Test func oneDamagedBinEntryLeavesTheOthersRecoverable() async throws {
        let (root, folder, library) = try setUp()
        defer { try? fs.removeItem(at: root) }
        let photos = [try await shoot(library), try await shoot(library), try await shoot(library)]
        _ = try await library.delete(Set(photos.map(\.id)))
        let bin = root.appending(path: "source/RecentlyDeleted")
        try Data("?".utf8).write(to: bin.appending(component: photos[0].id.uuidString + ".json"))
        let missing = try #require(try fs.contentsOfDirectory(atPath: bin.path).first {
            $0.hasPrefix(photos[1].id.uuidString) && $0.hasSuffix(".heic")
        })
        try fs.removeItem(at: bin.appending(component: missing))
        #expect(try await library.recentlyDeleted().map(\.id) == [photos[2].id])
        let saved = try await DrawerArchive().save(library: library, in: folder, verify: false, trackingChanges: true)
        #expect(saved.trash?.map(\.record.id) == [photos[2].id])
    }

    @Test func aDamagedDeletionLogDoesNotHideTheDrawer() async throws {
        let (root, _, library) = try setUp()
        defer { try? fs.removeItem(at: root) }
        let photo = try await shoot(library)
        let logs = root.appending(path: "source/Removals")
        try fs.createDirectory(at: logs, withIntermediateDirectories: true)
        try Data("torn".utf8).write(to: logs.appending(component: UUID().uuidString + ".json"))
        let reopened = PhotoLibrary(directory: root.appending(path: "source"))
        #expect(try await reopened.checkedRecords().map(\.id) == [photo.id])
        _ = try await shoot(reopened)
        #expect(await PhotoLibrary(directory: root.appending(path: "source")).all().count == 2)
    }

    @Test func changingPhotosModeKeepsShotsAlreadyWaiting() throws {
        let kept = UserDefaults.standard.data(forKey: CopyChoice.key)
        defer { UserDefaults.standard.set(kept, forKey: CopyChoice.key) }
        CopyChoice.off.set()
        CopyChoice.original.set()
        let first = try #require(CopyChoice.consent)
        CopyChoice.both.set()
        let second = try #require(CopyChoice.consent)
        #expect(second.choice == .both && second.generation == first.generation && second.since == first.since)
        CopyChoice.off.set()
        CopyChoice.both.set()
        #expect(try #require(CopyChoice.consent).generation != first.generation)
    }

    @Test func oneUnavailablePhotoDoesNotStopTheRestore() async throws {
        let (root, folder, library) = try setUp()
        defer { try? fs.removeItem(at: root) }
        for _ in 0..<3 { _ = try await shoot(library) }
        let saved = try await DrawerArchive().save(library: library, in: folder, verify: false)
        let slow = saved.items[0].name
        let fresh = PhotoLibrary(directory: root.appending(path: "new"))
        let index = try #require(indexes(folder).first)
        await #expect(throws: DrawerArchive.Failure.incomplete(restored: 2, missing: 1)) {
            try await DrawerArchive().restore(from: folder, index: index, library: fresh) { url in
                if url.lastPathComponent == slow { throw DrawerCloud.Problem.downloading }
            }
        }
        #expect(await fresh.all().count == 2)
        #expect(try await DrawerArchive().restore(from: folder, index: index, library: fresh) == 1)
        // Signing out is different: stop at once.
        await #expect(throws: DrawerCloud.Problem.self) {
            try await DrawerArchive().restore(from: folder, index: index, library: PhotoLibrary(directory: root.appending(path: "other"))) { _ in
                throw DrawerCloud.Problem.account
            }
        }
    }

    @Test func oldIndexesAreThinnedAndForgetPurgedPhotos() async throws {
        let (root, folder, library) = try setUp()
        defer { try? fs.removeItem(at: root) }
        let secret = try await shoot(library), kept = try await shoot(library)
        try await library.addFacts(secret.id) { $0.caption = "Private words" }
        let archive = DrawerArchive()
        for turn in 0..<14 {
            try await library.addFacts(kept.id) { $0.caption = "\(turn)" }
            _ = try await archive.save(library: library, in: folder, verify: false, trackingChanges: true)
        }
        // Another device's index is not ours to touch.
        let foreign = "Drawer-1000000000-\(UUID()).json"
        try fs.copyItem(at: folder.appending(component: try #require(indexes(folder).first)), to: folder.appending(component: foreign))
        try await library.delete(secret.id)
        try await library.resolveDeleted(try await library.recentlyDeleted().map(\.change), permanently: true)
        let last = try await archive.save(library: library, in: folder, verify: false, trackingChanges: true)
        try await archive.thin(folder, purges: (last.changes ?? []).filter { $0.action == .purged })
        let left = try indexes(folder)
        #expect(left.contains(foreign) && (10...12).contains(left.count))
        for name in left where name != foreign {
            let text = try String(contentsOf: folder.appending(component: name), encoding: .utf8)
            #expect(!text.contains("Private words") && text.contains(kept.id.uuidString))
        }
        let fresh = PhotoLibrary(directory: root.appending(path: "new"))
        #expect(try await archive.restore(from: folder, index: try #require(left.first), library: fresh, trackingChanges: true) == 1)
    }

    @Test func checkingPhotosClearsOnlyInterruptedCopies() async throws {
        let root = tempDirectory()
        defer { try? fs.removeItem(at: root) }
        let library = PhotoLibrary(directory: root), queue = PhotoCopies(in: root)
        let consent = CopyChoice.Consent(choice: .original, since: .distantPast, generation: UUID())
        let waiting = try await shoot(library), stuck = try await shoot(library)
        try queue.enqueue(waiting, consent: consent)
        try JSONEncoder().encode(PhotoCopies.Job(record: stuck, generation: consent.generation, submitted: true))
            .write(to: queue.folder.appending(component: stuck.id.uuidString + ".json"))
        try queue.forgetInterrupted()
        #expect(try fs.contentsOfDirectory(atPath: queue.folder.path) == [waiting.id.uuidString + ".json"])
    }

    @Test func sameSizeCorruptionNeverReplacesTheHealthyBackup() async throws {
        let (root, folder, library) = try setUp()
        defer { try? fs.removeItem(at: root) }
        let photo = try await shoot(library)
        let archive = DrawerArchive()
        let healthy = try await archive.save(library: library, in: folder, verify: false).items
        let original = await library.originalURL(for: photo)
        try Data([1, 2, 3, 9]).write(to: original)
        let checked = try await archive.save(library: library, in: folder, verify: true)
        #expect(checked.items.map(\.digest) == healthy.map(\.digest) && checked.unreadable == 1)
        #expect(try await archive.restore(from: folder, index: try #require(indexes(folder).first), library: library) == 1)
        #expect(try Data(contentsOf: original) == Data([1, 2, 3, 4]))
    }

    @Test func deletingARecoveredPhotoWithNoOriginalOutranksTheRecovery() async throws {
        let (root, folder, library) = try setUp()
        defer { try? fs.removeItem(at: root) }
        let photo = try await shoot(library)
        let archive = DrawerArchive()
        try await library.delete(photo.id)
        try await library.resolveDeleted(try await library.recentlyDeleted().map(\.change), permanently: false)
        _ = try await archive.save(library: library, in: folder, verify: false, trackingChanges: true)
        let index = try #require(indexes(folder).first)
        try fs.removeItem(at: await library.originalURL(for: photo))
        try await library.delete(photo.id)
        _ = try await archive.save(library: library, in: folder, verify: false, trackingChanges: true)
        let fresh = PhotoLibrary(directory: root.appending(path: "new"))
        _ = try await archive.restore(from: folder, index: index, library: fresh, trackingChanges: true)
        #expect(await fresh.all().isEmpty)
    }

    @Test func recoveryOutranksAPurgeEvenWhenClocksDisagree() {
        for second in 0..<200 {
            let deleted = DrawerChange(id: UUID(), digest: String(repeating: "a", count: 64), ext: "heic",
                                       date: Date(timeIntervalSince1970: 1_800_000_000 + Double(second) * 1.000137), action: .deleted)
            // This device's clock is an hour behind the one that deleted it.
            #expect(deleted.changing(to: .recovered, at: deleted.date - 3600).time > deleted.purging.time)
        }
    }

    @Test func aBackupCopyThatCannotBeReadDoesNotStopTheOthers() async throws {
        let (root, folder, library) = try setUp()
        defer { try? fs.removeItem(at: root) }
        _ = try await shoot(library)
        let archive = DrawerArchive()
        let copy = folder.appending(component: try #require(try await archive.save(library: library, in: folder, verify: false).items.first).name)
        try fs.setAttributes([.posixPermissions: 0], ofItemAtPath: copy.path)
        _ = try await shoot(library)
        let next = try await archive.save(library: library, in: folder, verify: true)
        #expect(next.items.count == 2 && next.unreadable == 1)
        try fs.setAttributes([.posixPermissions: 0o644], ofItemAtPath: copy.path)
        #expect(try Data(contentsOf: copy) == Data([1, 2, 3, 4]))
    }

    @Test func oneBadRowInAnIndexDoesNotStopTheRestore() async throws {
        let (root, folder, library) = try setUp()
        defer { try? fs.removeItem(at: root) }
        for _ in 0..<3 { _ = try await shoot(library) }
        _ = try await DrawerArchive().save(library: library, in: folder, verify: false)
        let name = try #require(indexes(folder).first), url = folder.appending(component: name)
        var json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        var rows = try #require(json["items"] as? [[String: Any]])
        rows[0]["digest"] = "nonsense"
        rows[1]["record"] = "torn"
        json["items"] = rows
        try JSONSerialization.data(withJSONObject: json).write(to: url)
        let fresh = PhotoLibrary(directory: root.appending(path: "new"))
        await #expect(throws: DrawerArchive.Failure.incomplete(restored: 1, missing: 2)) {
            try await DrawerArchive().restore(from: folder, index: name, library: fresh)
        }
    }

    @Test func oneCopyThatCannotBeWrittenDoesNotStopTheRest() async throws {
        let (root, folder, library) = try setUp()
        let stuck = try await shoot(library)
        let first = try await DrawerArchive().save(library: library, in: folder, verify: false)
        let copy = folder.appending(component: try #require(first.items.first?.name))
        // A damaged copy that can't be replaced.
        try Data([9]).write(to: copy)
        try fs.setAttributes([.immutable: true], ofItemAtPath: copy.path)
        defer {
            try? fs.setAttributes([.immutable: false], ofItemAtPath: copy.path)
            try? fs.removeItem(at: root)
        }
        let fine = try await shoot(library)
        let next = try await DrawerArchive().save(library: library, in: folder, verify: true)
        #expect(next.items.map(\.record.id) == [fine.id])
        #expect(next.unreadable == 1)
        #expect(await library.all().contains { $0.id == stuck.id })
    }

    @Test func aDamagedChangeRowDoesNotStopTheRestore() async throws {
        let (root, folder, library) = try setUp()
        defer { try? fs.removeItem(at: root) }
        let gone = try await shoot(library), kept = try await shoot(library)
        try await library.delete(gone.id)
        _ = try await DrawerArchive().save(library: library, in: folder, verify: false, trackingChanges: true)
        let name = try #require(indexes(folder).first), url = folder.appending(component: name)
        var json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        var rows = try #require(json["changes"] as? [[String: Any]])
        rows[0]["digest"] = "nonsense"
        json["changes"] = rows
        try JSONSerialization.data(withJSONObject: json).write(to: url)
        let fresh = PhotoLibrary(directory: root.appending(path: "new"))
        // The folder's own marker still says it was deleted, so it goes to the bin.
        #expect(try await DrawerArchive().restore(from: folder, index: name, library: fresh, trackingChanges: true) == 2)
        #expect(await fresh.all().map(\.id) == [kept.id])
        #expect(try await fresh.recentlyDeleted().map(\.id) == [gone.id])
    }

    @Test func waitingCopiesFollowTheKindChosenWhileOthersWereSaving() async throws {
        let root = tempDirectory()
        defer { try? fs.removeItem(at: root) }
        let library = PhotoLibrary(directory: root), queue = PhotoCopies(in: root)
        let consent = CopyChoice.Consent(choice: .both, since: .distantPast, generation: UUID())
        for _ in 0..<2 { try queue.enqueue(try await shoot(library), consent: consent) }
        let chosen = OSAllocatedUnfairLock(initialState: CopyChoice.both), sent = OSAllocatedUnfairLock(initialState: [CopyChoice]())
        _ = try await queue.drain(library: library, consent: consent, choice: { chosen.withLock { $0 } }, current: { consent.generation }) { _, _, kind in
            sent.withLock { $0.append(kind) }
            chosen.withLock { $0 = .print }
            return .saved
        }
        #expect(sent.withLock { $0 } == [.both, .print])
    }
}
