import Foundation
import Testing
import UIKit
@testable import SnapshotDrawer

/// The drawer's pictures live through an update, and only those of the very same print.
@Suite struct PrintCacheTests {
    private func print(_ change: (inout PhotoRecord) -> Void = { _ in }) -> PhotoRecord {
        var record = PhotoRecord(id: UUID(uuidString: "11111111-2222-3333-4444-555555555555")!,
                                 capturedAt: Date(timeIntervalSince1970: 1_700_000_000), cameraID: "toy", lookID: "toy",
                                 flashFired: false, dateStampOn: false, originalFilename: "one.heic")
        change(&record)
        return record
    }

    @Test func anUpdateMakesANewKeyButStillFindsTheLastPicture() {
        let record = print(), old = PrintCache.key(record, build: "1275"), new = PrintCache.key(record, build: "1276")
        #expect(old != new)
        let files = PrintCache.earlier(among: [old + ".jpg"], build: "1276")
        #expect(files[PrintCache.drawing(record)] == old + ".jpg")
        #expect(PrintCache.earlier(among: [new + ".jpg"], build: "1276").isEmpty, "this version's own picture is not an earlier one")
    }

    @Test func aPrintEditedSinceNeverShowsItsOlderSelf() {
        let old = PrintCache.key(print(), build: "1275") + ".jpg"
        let files = PrintCache.earlier(among: [old], build: "1276")
        let turned = print { $0.edits = Edits(); $0.edits?.quarterTurns = 1 }
        let reprinted = print { $0.lookID = "instant" }
        #expect(files[PrintCache.drawing(turned)] == nil)
        #expect(files[PrintCache.drawing(reprinted)] == nil)
    }

    @Test func oldPicturesGoOnlyOnceTheyAreReplacedOrTheirPrintHasGone() {
        let record = print(), wanted: Set<String> = [PrintCache.drawing(record)]
        let older = PrintCache.key(record, build: "9") + ".jpg"
        let old = PrintCache.key(record, build: "10") + ".jpg"
        let new = PrintCache.key(record, build: "11") + ".jpg"
        #expect(PrintCache.stale(among: [old], wanted: wanted, build: "11").isEmpty, "nothing has replaced it yet")
        #expect(PrintCache.stale(among: [older, old], wanted: wanted, build: "11") == [older])
        #expect(PrintCache.stale(among: [old, new], wanted: wanted, build: "11") == [old])
        #expect(PrintCache.stale(among: [old, new], wanted: [], build: "11") == [old, new])
        // A name from an unknown build, with the build mixed into it, cannot be matched to a print's edits.
        let before = "\(record.id.uuidString)-1a2b3c.jpg"
        #expect(PrintCache.stale(among: [before], wanted: wanted, build: "11") == [before])
        #expect(PrintCache.stale(among: ["shapes.json"], wanted: [], build: "11").isEmpty)
    }

    /// The name build 1275 gave this print, worked out here as that build did.
    @Test func picturesFromTheLastReleaseOutliveTheUpdateThatRenamesThem() {
        let record = print()
        let words = "202612111275 11111111-2222-3333-4444-555555555555 toy nil off false"
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in words.utf8 { hash = (hash ^ UInt64(byte)) &* 1_099_511_628_211 }
        let former = PrintCache.former(record), drawing = PrintCache.drawing(record)
        #expect(former == "\(record.id.uuidString)-\(String(hash, radix: 16))")
        let old = former + ".jpg", new = PrintCache.key(record, build: "11") + ".jpg"
        #expect(PrintCache.stale(among: [old], wanted: [drawing], former: [former: drawing], build: "11").isEmpty)
        #expect(PrintCache.stale(among: [old, new], wanted: [drawing], former: [former: drawing], build: "11") == [old])
        #expect(PrintCache.stale(among: [old], wanted: [], former: [:], build: "11") == [old], "the print has gone")
        #expect(PrintCache.former(print { $0.edits = Edits(); $0.edits?.quarterTurns = 1 }) != former)
    }

    @Test func shapesAreReadFromTheSmallPicturesOnDisk() async throws {
        let folder = tempDirectory()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let record = print()
        #expect(await PrintCache.sizes(of: [record], in: folder).isEmpty)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 54, height: 72), format: format).jpegData(withCompressionQuality: 0.8) { $0.fill(CGRect(x: 0, y: 0, width: 54, height: 72)) }
        try picture.write(to: folder.appending(path: PrintCache.former(record) + ".jpg"))
        #expect(await PrintCache.sizes(of: [record], in: folder) == [record.id: CGSize(width: 54, height: 72)])
    }

    /// Well over a hundred small prints can be out at once, each holding its own picture.
    @Test func aPrintLyingSmallHoldsASmallPicture() throws {
        #expect(PrintCache.isSmall(112, scale: 3))
        #expect(!PrintCache.isSmall(160, scale: 3), "shown from more pixels than the small one has")
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: 540, height: 720)
        let picture = UIGraphicsImageRenderer(size: size, format: format).image { $0.fill(CGRect(origin: .zero, size: size)) }
        let folder = tempDirectory()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "one.jpg")
        try #require(picture.jpegData(compressionQuality: 0.8)).write(to: file)
        let full = try #require(PrintCache.read(file, small: false)), small = try #require(PrintCache.read(file, small: true))
        #expect(full.width == 540 && full.height == 720)
        #expect(small.width == 288 && small.height == 384)
        let shrunk = PrintCache.shrunk(full)
        #expect(shrunk.width == 288 && shrunk.height == 384)
        #expect(PrintCache.shrunk(shrunk).width == 288, "small already")
        #expect(PrintCache.read(folder.appending(path: "none.jpg"), small: true) == nil)
    }
}
