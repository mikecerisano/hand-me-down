import CoreImage
import Foundation
import Testing
@testable import SnapshotDrawer

@Suite struct WorkshopTests {
    private func gumdrop() throws -> RecipeRevision {
        try RecipeRevision(Data(contentsOf: fixture("gumdrop.json")))
    }

    @Test func aPrivateDrawerKeepsItsOwnBagAndDraftsAcrossRelaunch() async throws {
        let root = tempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let first = root.appending(path: "one")
        let shelf = WorkshopShelf(root: first)
        let library = PhotoLibrary(directory: first)
        let recipe = try gumdrop()
        let text = String(decoding: recipe.data, as: UTF8.self)
        let slot = UUID()
        _ = try await shelf.perform(["action": "add", "recipe": text], slot: UUID(), library: library)
        _ = try await shelf.perform(["action": "draft", "recipe": text], slot: slot, library: library)
        let second = WorkshopShelf(root: root.appending(path: "two"))
        #expect(try await second.cameras().isEmpty)
        #expect(try await second.savedDrafts().isEmpty)
        let reopened = WorkshopShelf(root: first)
        let cameras = try await reopened.cameras()
        let drafts = try await reopened.savedDrafts()
        #expect(cameras.map(\.id) == [recipe.id])
        #expect(drafts.map(\.id) == [slot])
        let filtered = try await reopened.savedDrafts(excluding: Set(cameras.map(\.id)))
        #expect(filtered.isEmpty)
        let camera = try #require(cameras.first)
        try await reopened.removeCamera(camera)
        #expect(try await reopened.cameras().isEmpty)
        #expect(try await reopened.savedDrafts().count == 1)
    }

    @Test func sampleShutterCannotCreateLibraryRecords() async throws {
        let folder = tempDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let shelf = WorkshopShelf(root: folder)
        let library = PhotoLibrary(directory: folder)
        let recipe = try gumdrop()
        let request = ["action": "capture", "recipe": String(decoding: recipe.data, as: UTF8.self)]
        await #expect(throws: ProofError.self) {
            _ = try await shelf.perform(request, slot: UUID(), library: library)
        }
        #expect(try await library.checkedRecords().isEmpty)
    }

    @Test func removedCameraCanStillRenderEditAndExportAfterRelaunch() async throws {
        let folder = tempDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let recipe = try gumdrop()
        let bag = CameraBagStore(folder: folder.appending(path: "Bag"))
        _ = try bag.apply("add", input: recipe.data)
        let library = PhotoLibrary(directory: folder)
        let original = try Data(contentsOf: fixture("scene.heic"))
        let shot = try await library.add(original: original, fileExtension: "heic", capturedAt: .now,
            cameraID: "workshop." + recipe.id, flashFired: false, dateStampOn: false, workshopData: recipe.data)
        try await library.numberPrint(shot.id)
        _ = try bag.apply("remove", input: recipe.data)
        let reopened = PhotoLibrary(directory: folder)
        let records = try await reopened.checkedRecords()
        #expect(records.count == 1)
        let print = try #require(records.first)
        #expect(print.printNumber == 1)
        #expect(print.appliedSpec.name == "Gumdrop")
        #expect(print.balanceBacklight == false)
        #expect(CameraRecipeFile(print) != nil)
        let url = await reopened.originalURL(for: print)
        #expect(try Data(contentsOf: url) == original)
        var reprint = print
        reprint.lookID = "bw-rangefinder"
        #expect(reprint.appliedSpec.id == "bw-rangefinder")
        #expect(reprint.handmadeSpec?.id == print.cameraID)
        reprint.lookID = print.cameraID
        let preview = try #require(await Thumbnailer().render(record: reprint, originalAt: url, longEdge: 150, from: 180))
        #expect(preview.width == 150 && preview.height == 150)
        let data = try LookRenderer().jpeg(of: reprint, originalAt: url)
        let exported = try #require(CIImage(data: data))
        #expect(exported.extent.width == exported.extent.height)
    }

    @Test func mismatchedRecipeCannotWriteOrSpoofAPrint() async throws {
        let folder = tempDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = PhotoLibrary(directory: folder)
        let recipe = try gumdrop()
        await #expect(throws: (any Error).self) {
            _ = try await library.add(original: Data([1]), fileExtension: "heic", capturedAt: .now,
                cameraID: "workshop.mismatch", flashFired: false, dateStampOn: false, workshopData: recipe.data)
        }
        #expect(try await library.checkedRecords().isEmpty)
        let original = try await library.add(original: Data([1]), fileExtension: "heic", capturedAt: .now,
            cameraID: "pink-compact", flashFired: false, dateStampOn: false)
        #expect(original.workshopData == nil)
        #expect(CameraRecipeFile(original) == nil)
        #expect(original.appliedSpec.id == "pink-compact")
    }

    @Test func staleDraftDiscardLeavesLatestEditsAndOtherDraftsAlone() throws {
        let folder = tempDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let drafts = WorkshopDrafts(root: folder)
        let one = UUID(), two = UUID()
        let data = try gumdrop().data
        try drafts.store(data, in: one)
        try drafts.store(data, in: two)
        let next = Data(String(decoding: data, as: UTF8.self).replacingOccurrences(of: "Gumdrop", with: "Carousel").utf8)
        try drafts.store(next, in: one)
        #expect(throws: (any Error).self) { try drafts.remove(one, matching: data) }
        try drafts.remove(two, matching: data)
        let entries = try drafts.entries()
        #expect(entries.count == 1)
        #expect(entries.first?.data == next)
    }

    @Test func portraitFinderKeepsSquareFieldOfView() {
        let raw = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 960, height: 1280))
        let full = DeviceCamera.finderFrame(raw, workshopCapture: true)
        #expect(full.extent == raw.extent)
        #expect(DeviceCamera.finderFrame(raw).extent.height == 720)
        var square = Edits()
        square.aspect = 1
        #expect(LookRenderer.apply(square, to: full).extent.size == CGSize(width: 960, height: 960))
    }
}
