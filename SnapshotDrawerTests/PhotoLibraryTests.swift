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

    @Test func deleteRemovesRecordAndFile() async throws {
        let library = PhotoLibrary(directory: tempDirectory())
        let record = try await addOne(library)
        let url = await library.originalURL(for: record)
        try await library.delete(record.id)
        #expect(await library.all().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func failedWriteLeavesNoRecord() async throws {
        let dir = tempDirectory()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path) }
        let library = PhotoLibrary(directory: dir)
        await #expect(throws: LibraryError.writeFailed) { try await addOne(library) }
        #expect(await library.all().isEmpty)
    }

    @Test func corruptIndexRebuildsFromFiles() async throws {
        let dir = tempDirectory()
        let library = PhotoLibrary(directory: dir)
        _ = try await addOne(library, bytes: [1])
        _ = try await addOne(library, bytes: [2])
        try Data("{not json".utf8).write(to: dir.appending(path: "index.json"))

        let rebuilt = await PhotoLibrary(directory: dir).all()
        #expect(rebuilt.count == 2)
        #expect(rebuilt.allSatisfy { $0.cameraID == "unknown" })
        #expect(rebuilt.allSatisfy { abs($0.capturedAt.timeIntervalSinceNow) < 60 })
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
