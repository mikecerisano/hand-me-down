import Foundation
import Testing
import UIKit
@testable import SnapshotDrawer

/// Cameras somebody built can't be made again. A backup must hold them, and a restore must only ever add.
@Suite struct CameraKeepTests {
    private let fs = FileManager.default
    private let owner = UUID()

    private func recipe(_ name: String = "Gumdrop") throws -> RecipeRevision {
        let text = try String(contentsOf: fixture("gumdrop.json"), encoding: .utf8)
        return try RecipeRevision(Data(text.replacingOccurrences(of: "Gumdrop", with: name).utf8))
    }

    private func phone(_ root: URL, _ name: String) -> (shelf: CameraShelf, bag: CameraBagStore, drafts: WorkshopDrafts) {
        let home = root.appending(path: name)
        return (CameraShelf(root: home), CameraBagStore(folder: home.appending(path: "local.handmedown.workshop.desk/Bag")),
                WorkshopDrafts(root: home.appending(path: "HandmadeDrafts")))
    }

    private func bagIDs(_ bag: CameraBagStore) throws -> [String] {
        let list = try JSONSerialization.jsonObject(with: Data(bag.contents().utf8)) as? [String: Any]
        return (list?["rows"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
    }

    private func setUp() throws -> (root: URL, folder: URL) {
        let root = tempDirectory(), folder = root.appending(path: "cloud")
        try fs.createDirectory(at: folder, withIntermediateDirectories: true)
        return (root, folder)
    }

    private func date(_ url: URL, _ seconds: Double) throws {
        try fs.setAttributes([.modificationDate: Date(timeIntervalSince1970: seconds)], ofItemAtPath: url.path)
    }

    @Test func camerasAndDraftsComeBackOnANewPhoneInTheSameOrder() async throws {
        let (root, folder) = try setUp()
        defer { try? fs.removeItem(at: root) }
        let old = phone(root, "old"), new = phone(root, "new")
        let older = try recipe("Older"), newer = try recipe("Newer"), sketch = try recipe("Sketch")
        _ = try old.bag.apply("add", input: older.data)
        _ = try old.bag.apply("add", input: newer.data)
        try date(old.bag.folder.appending(path: older.id + ".json"), 1_700_000_000)
        try date(old.bag.folder.appending(path: newer.id + ".json"), 1_700_000_500)
        let slot = UUID()
        try old.drafts.store(sketch.data, in: slot)
        let archive = DrawerArchive()
        let name = try await archive.saveCameras(CameraBackup(owner: owner, memory: CameraMemory(), shelf: old.shelf), in: folder)
        #expect(name != nil)
        let back = try await archive.restoreCameras(from: folder, index: nil, to: new.shelf)
        #expect(back.cameras == [older.id, newer.id] && back.drafts == 1 && !back.incomplete)
        #expect(try bagIDs(new.bag) == [newer.id, older.id])
        #expect(try new.drafts.entries().map(\.id) == [slot])
        #expect(try new.drafts.entries().first?.data == sketch.data)
        // A second go has nothing left to add.
        let again = try await archive.restoreCameras(from: folder, index: nil, to: new.shelf)
        #expect(!again.changed && !again.incomplete)
        #expect(try new.drafts.entries().count == 1)
    }

    @Test func aDifferentDraftHereIsKeptBesideTheOneFromTheBackup() async throws {
        let (root, folder) = try setUp()
        defer { try? fs.removeItem(at: root) }
        let old = phone(root, "old"), new = phone(root, "new")
        let slot = UUID(), before = try recipe("Before"), after = try recipe("After")
        try old.drafts.store(before.data, in: slot)
        try new.drafts.store(after.data, in: slot)
        let archive = DrawerArchive()
        _ = try await archive.saveCameras(CameraBackup(owner: owner, memory: CameraMemory(), shelf: old.shelf), in: folder)
        #expect(try await archive.restoreCameras(from: folder, index: nil, to: new.shelf).drafts == 1)
        let entries = try new.drafts.entries()
        #expect(entries.count == 2)
        #expect(entries.first { $0.id == slot }?.data == after.data)
        #expect(entries.first { $0.id != slot }?.data == before.data)
        #expect(try await archive.restoreCameras(from: folder, index: nil, to: new.shelf).drafts == 0)
        #expect(try new.drafts.entries().count == 2)
    }

    @Test func aDraftChangedOrDiscardedSinceTheLastBackupDoesNotComeBack() async throws {
        let (root, folder) = try setUp()
        defer { try? fs.removeItem(at: root) }
        let here = phone(root, "here"), slot = UUID()
        let before = try recipe("Before"), after = try recipe("After")
        try here.drafts.store(before.data, in: slot)
        var memory = CameraMemory()
        memory.tuning = ["toy": Edits()]
        let archive = DrawerArchive()
        let name = try #require(try await archive.saveCameras(CameraBackup(owner: owner, memory: memory, shelf: here.shelf), in: folder))
        try here.drafts.store(after.data, in: slot)
        let back = try await archive.restoreCameras(from: folder, index: nil, to: here.shelf, own: owner)
        #expect(back.found && !back.changed && back.memories.isEmpty && back.words == nil)
        #expect(try here.drafts.entries().map(\.data) == [after.data])
        try here.drafts.remove(slot, matching: after.data)
        #expect(try await archive.restoreCameras(from: folder, index: nil, to: here.shelf, own: owner).drafts == 0)
        // Choosing a date still gets it back.
        let time = try #require(CameraFile(name)).time
        let dated = "Drawer-\(time)-\(UUID().uuidString).json"
        let earlier = try await archive.restoreCameras(from: folder, index: dated, to: here.shelf, own: owner)
        #expect(earlier.drafts == 1 && earlier.memories == [memory])
        #expect(try here.drafts.entries().map(\.data) == [before.data])
    }

    @Test func whatARestoreBroughtBackCanBeThrownAwayForGood() async throws {
        let (root, folder) = try setUp()
        defer { try? fs.removeItem(at: root) }
        let old = phone(root, "old"), new = phone(root, "new"), slot = UUID()
        let made = try recipe("Made"), sketch = try recipe("Sketch")
        _ = try old.bag.apply("add", input: made.data)
        try old.drafts.store(sketch.data, in: slot)
        var memory = CameraMemory()
        memory.tuning = ["toy": Edits()]
        memory.order = ["toy", "workshop." + made.id]
        let archive = DrawerArchive()
        let name = try #require(try await archive.saveCameras(CameraBackup(owner: owner, memory: memory, shelf: old.shelf), in: folder))
        let first = try await archive.restoreCameras(from: folder, index: nil, to: new.shelf, own: UUID())
        #expect(first.cameras == [made.id] && first.drafts == 1 && first.memories == [memory])
        _ = try new.bag.apply("remove", input: made.data)
        try new.drafts.remove(slot, matching: sketch.data)
        // A reset camera stays reset, and one that has gone leaves no gap in the order.
        let again = try await archive.restoreCameras(from: folder, index: nil, to: new.shelf, own: UUID())
        #expect(!again.changed && again.memories.first?.tuning == [:] && again.memories.first?.order == ["toy"])
        #expect(try bagIDs(new.bag).isEmpty && new.drafts.entries().isEmpty)
        let time = try #require(CameraFile(name)).time
        let dated = try await archive.restoreCameras(from: folder, index: "Drawer-\(time)-\(UUID().uuidString).json", to: new.shelf, own: UUID())
        #expect(dated.cameras == [made.id] && dated.drafts == 1 && dated.memories == [memory])
    }

    @Test func aDraftSeenHereDoesNotHideTheCameraItBecameElsewhere() async throws {
        let (root, folder) = try setUp()
        defer { try? fs.removeItem(at: root) }
        let old = phone(root, "old"), new = phone(root, "new"), slot = UUID()
        let design = try recipe(), later = try recipe("Later")
        try new.drafts.store(design.data, in: slot)
        let archive = DrawerArchive(), here = CameraBackup(owner: UUID(), memory: CameraMemory(), shelf: new.shelf)
        _ = try await archive.saveCameras(here, in: folder)
        try new.drafts.store(later.data, in: slot)
        _ = try old.bag.apply("add", input: design.data)
        _ = try await archive.saveCameras(CameraBackup(owner: owner, memory: CameraMemory(), shelf: old.shelf), in: folder)
        let back = try await archive.restoreCameras(from: folder, index: nil, to: new.shelf, own: here.owner)
        #expect(back.cameras == [design.id] && back.drafts == 0)
    }

    @Test func aDamagedDraftIsRepairedInItsOwnPlace() async throws {
        let (root, folder) = try setUp()
        defer { try? fs.removeItem(at: root) }
        let here = phone(root, "here"), slot = UUID(), sketch = try recipe()
        try here.drafts.store(sketch.data, in: slot)
        let archive = DrawerArchive()
        _ = try await archive.saveCameras(CameraBackup(owner: owner, memory: CameraMemory(), shelf: here.shelf), in: folder)
        try here.drafts.store(Data("not a camera".utf8), in: slot)
        #expect(try await archive.restoreCameras(from: folder, index: nil, to: here.shelf, own: owner).drafts == 1)
        let entries = try here.drafts.entries()
        #expect(entries.map(\.id) == [slot] && entries.map(\.data) == [sketch.data])
    }

    @Test func aDamagedCameraStaysInTheBackupAndIsRepairedFromIt() async throws {
        let (root, folder) = try setUp()
        defer { try? fs.removeItem(at: root) }
        let old = phone(root, "old"), made = try recipe(), other = try recipe("Other")
        _ = try old.bag.apply("add", input: made.data)
        let backup = CameraBackup(owner: owner, memory: CameraMemory(), shelf: old.shelf)
        let archive = DrawerArchive()
        let first = try await archive.saveCameras(backup, in: folder)
        let file = old.bag.folder.appending(path: made.id + ".json")
        try Data("not a camera".utf8).write(to: file)
        _ = try old.bag.apply("add", input: other.data)
        let second = try await archive.saveCameras(backup, in: folder)
        #expect(first != second)
        let back = try await archive.restoreCameras(from: folder, index: nil, to: old.shelf)
        #expect(back.cameras == [made.id])
        #expect(try Set(bagIDs(old.bag)) == [made.id, other.id])
        // What was there is put aside, not thrown away.
        #expect(try fs.contentsOfDirectory(atPath: old.bag.folder.path).contains { $0.hasSuffix(".damaged") })
    }

    /// One damaged file must not stop every backup that comes after it.
    @Test func aDamagedBackupFileDoesNotStopTheNextCameraBackup() async throws {
        let (root, folder) = try setUp()
        defer { try? fs.removeItem(at: root) }
        let old = phone(root, "old"), made = try recipe(), other = try recipe("Other")
        let backup = CameraBackup(owner: owner, memory: CameraMemory(), shelf: old.shelf)
        let archive = DrawerArchive()
        _ = try old.bag.apply("add", input: made.data)
        _ = try await archive.saveCameras(backup, in: folder)
        _ = try old.bag.apply("add", input: other.data)
        let second = try #require(try await archive.saveCameras(backup, in: folder))
        try Data("{".utf8).write(to: folder.appending(component: second))
        try Data("not a camera".utf8).write(to: old.bag.folder.appending(path: made.id + ".json"))
        let third = try await archive.saveCameras(backup, in: folder)
        #expect(third != nil && third != second)
        // The camera that can't be read here came along from the file before the damaged one.
        let back = try await archive.restoreCameras(from: folder, index: nil, to: phone(root, "new").shelf)
        #expect(back.cameras == [made.id, other.id] && !back.incomplete && !back.damaged)
        // With no readable file left, what can be read here is still backed up.
        for file in try await archive.cameraFiles(in: folder) { try Data("{".utf8).write(to: folder.appending(component: file.name)) }
        _ = try await archive.saveCameras(backup, in: folder)
        #expect(try await archive.restoreCameras(from: folder, index: nil, to: phone(root, "newer").shelf).cameras == [other.id])
    }

    @Test func aBackupFileCutShortIsWrittenAgain() async throws {
        let (root, folder) = try setUp()
        defer { try? fs.removeItem(at: root) }
        let old = phone(root, "old"), made = try recipe()
        _ = try old.bag.apply("add", input: made.data)
        let backup = CameraBackup(owner: owner, memory: CameraMemory(), shelf: old.shelf), archive = DrawerArchive()
        let first = try #require(try await archive.saveCameras(backup, in: folder))
        try Data("{".utf8).write(to: folder.appending(component: first))
        #expect(try await archive.saveCameras(backup, in: folder) != first)
        #expect(try await archive.restoreCameras(from: folder, index: nil, to: phone(root, "new").shelf).cameras == [made.id])
    }

    @Test func aDraftStillKnowsTheCameraItCameFrom() async throws {
        let (root, folder) = try setUp()
        defer { try? fs.removeItem(at: root) }
        let old = phone(root, "old"), new = phone(root, "new"), slot = UUID()
        let opened = try recipe("Opened"), tweak = try recipe("Tweak"), mine = try recipe("Mine")
        try old.drafts.store(tweak.data, in: slot, openedFrom: opened.data)
        // Another draft in the same place, so the one from the backup goes in beside it.
        try new.drafts.store(mine.data, in: slot)
        let archive = DrawerArchive()
        _ = try await archive.saveCameras(CameraBackup(owner: owner, memory: CameraMemory(), shelf: old.shelf), in: folder)
        #expect(try await archive.restoreCameras(from: folder, index: nil, to: new.shelf).drafts == 1)
        let entries = try new.drafts.entries()
        #expect(entries.first { $0.data == tweak.data }?.openedFrom == opened.data)
        #expect(entries.first { $0.data == mine.data }?.openedFrom == nil)
    }

    @Test(arguments: ["", #","from":7"#, #","from":"e30=""#])
    func aDraftWithNoUsableOriginStillComesBackWhole(origin: String) async throws {
        let (root, folder) = try setUp()
        defer { try? fs.removeItem(at: root) }
        let new = phone(root, "new"), sketch = try recipe()
        let text = #"{"version":1,"drafts":[{"slot":"\#(UUID().uuidString)","date":0,"recipe":"\#(sketch.data.base64EncodedString())"\#(origin)}]}"#
        try Data(text.utf8).write(to: folder.appending(component: CameraFile(time: 100, owner: owner).name))
        let back = try await DrawerArchive().restoreCameras(from: folder, index: nil, to: new.shelf)
        #expect(back.drafts == 1 && !back.incomplete)
        let entries = try new.drafts.entries()
        #expect(entries.map(\.data) == [sketch.data])
        #expect(entries.first?.openedFrom == nil)
    }

    @MainActor @Test func aLostOrDamagedPictureOfACameraComesBack() async throws {
        let (root, folder) = try setUp()
        defer { try? fs.removeItem(at: root) }
        let here = phone(root, "here"), made = try recipe()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 360, height: 237), format: format).pngData { context in
            UIColor.orange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 360, height: 237))
        }
        _ = try here.bag.apply("add", input: made.data)
        here.shelf.addTile(picture, for: made.id)
        try #require(here.shelf.tile(made.id) == picture)
        let archive = DrawerArchive()
        _ = try await archive.saveCameras(CameraBackup(owner: owner, memory: CameraMemory(), shelf: here.shelf), in: folder)
        let file = root.appending(path: "here/CameraTiles").appending(component: made.id)
        try Data("torn".utf8).write(to: file)
        _ = try await archive.restoreCameras(from: folder, index: nil, to: here.shelf, own: owner)
        #expect(here.shelf.tile(made.id) == picture)
        try fs.removeItem(at: file)
        _ = try await archive.restoreCameras(from: folder, index: nil, to: here.shelf, own: owner)
        #expect(here.shelf.tile(made.id) == picture)
    }

    @Test func aNewFileIsWrittenOnlyWhenSomethingChanges() async throws {
        let (root, folder) = try setUp()
        defer { try? fs.removeItem(at: root) }
        let here = phone(root, "here"), made = try recipe()
        let archive = DrawerArchive(), start = Date(timeIntervalSince1970: 1_800_000_000)
        func save(_ memory: CameraMemory = CameraMemory(), after seconds: Double) async throws -> String? {
            try await archive.saveCameras(CameraBackup(owner: owner, memory: memory, shelf: here.shelf),
                                          in: folder, now: start.addingTimeInterval(seconds))
        }
        // An untouched phone has nothing to say.
        #expect(try await save(after: 0) == nil)
        #expect(try fs.contentsOfDirectory(atPath: folder.path).isEmpty)
        _ = try here.bag.apply("add", input: made.data)
        let first = try #require(try await save(after: 10))
        #expect(try await save(after: 20) == first)
        var worn = CameraMemory()
        worn.shots = ["toy": 5]
        #expect(try await save(worn, after: 30) == first)
        let nextDay = try await save(worn, after: 90_000)
        #expect(nextDay != first)
        // Throwing the last camera away is a change worth keeping, or it would come back.
        _ = try here.bag.apply("remove", input: made.data)
        #expect(try await save(after: 90_010) != nextDay)
        let new = phone(root, "new")
        #expect(try await archive.restoreCameras(from: folder, index: nil, to: new.shelf).cameras.isEmpty)
        // The clock going back never puts a new file behind an old one.
        _ = try here.bag.apply("add", input: made.data)
        let last = try await save(after: -5_000)
        #expect(try await archive.cameraFiles(in: folder).first?.name == last)
    }

    @Test func aReinstallOrASecondPhoneNeverStandsInForTheFirst() async throws {
        let vendor = UUID(), install = UUID()
        let first = CameraBackup.owner(vendor: vendor, install: install)
        #expect(first == CameraBackup.owner(vendor: vendor, install: install))
        #expect(first != CameraBackup.owner(vendor: vendor, install: UUID()))
        #expect(first != CameraBackup.owner(vendor: UUID(), install: install))

        let (root, folder) = try setUp()
        defer { try? fs.removeItem(at: root) }
        let old = phone(root, "old"), new = phone(root, "new")
        let made = try recipe(), later = try recipe("Later")
        _ = try old.bag.apply("add", input: made.data)
        _ = try new.bag.apply("add", input: later.data)
        let archive = DrawerArchive()
        _ = try await archive.saveCameras(CameraBackup(owner: UUID(), memory: CameraMemory(), shelf: old.shelf), in: folder)
        _ = try await archive.saveCameras(CameraBackup(owner: UUID(), memory: CameraMemory(), shelf: new.shelf), in: folder,
                                          now: .now.addingTimeInterval(60))
        #expect(try await archive.restoreCameras(from: folder, index: nil, to: new.shelf).cameras == [made.id])
        #expect(try Set(bagIDs(new.bag)) == [made.id, later.id])
    }

    @Test func anEarlierDateFindsACameraThrownAwaySince() {
        let one = UUID(), two = UUID()
        let files = [CameraFile(time: 10, owner: one), CameraFile(time: 20, owner: one), CameraFile(time: 40, owner: one),
                     CameraFile(time: 5, owner: two)]
        func times(_ groups: [[CameraFile]]) -> [[Int]] { groups.map { $0.map(\.time) } }
        #expect(times(CameraFile.choose(files, from: nil, until: nil)) == [[40, 20, 10], [5]])
        #expect(times(CameraFile.choose(files, from: 12, until: 30)) == [[20], [10], [5]])
        #expect(times(CameraFile.choose(files, from: 45, until: nil)) == [[40, 20, 10], [5]])
        #expect(CameraFile.choose(files, from: 1, until: 3).isEmpty)
    }

    @Test func onlyOurOwnNamesAreRead() {
        let file = CameraFile(time: 1_800_000_000, owner: owner)
        #expect(CameraFile(file.name) == file)
        #expect(CameraFile("." + file.name + ".icloud") == file)
        for bad in ["../" + file.name, file.name + ".icloud", "Cameras--5-\(owner).json", "Cameras-+5-\(owner).json",
                    "Cameras-5.json", "Cameras-.json", "Drawer-5-\(owner).json"] {
            #expect(CameraFile(bad) == nil)
        }
        // An older app looks for these and must see nothing of its own.
        #expect(DrawerArchive.indexName(file.name) == nil)
        #expect(DrawerChange(marker: file.name) == nil)
    }

    @Test func aDamagedFileFallsBackAndADamagedRowCostsOnlyItself() async throws {
        let (root, folder) = try setUp()
        defer { try? fs.removeItem(at: root) }
        let new = phone(root, "new"), made = try recipe()
        let good = """
        {"version":9,"created":0,"surprise":true,"memory":{"tuning":7,"found":["toy"]},
         "cameras":[{"recipe":"!!","date":0},{"recipe":"\(made.data.base64EncodedString())","date":700000000},{"recipe":"e30=","date":0}]}
        """
        try Data(good.utf8).write(to: folder.appending(component: CameraFile(time: 100, owner: owner).name))
        try Data("{".utf8).write(to: folder.appending(component: CameraFile(time: 200, owner: owner).name))
        let back = try await DrawerArchive().restoreCameras(from: folder, index: nil, to: new.shelf)
        #expect(back.cameras == [made.id] && back.damaged && !back.incomplete)
        #expect(back.memories.first?.found == ["toy"])
    }

    @Test(arguments: [
        (#""cameras":[]"#, false),
        // Something a later version added is not damage.
        (#""cameras":[],"surprise":7"#, false),
        (#""cameras":[{"recipe":"!!","date":0}]"#, true),
        (#""cameras":[{"recipe":"e30=","date":0}]"#, true),
        (#""drafts":[{"slot":"torn","recipe":"e30=","date":0}]"#, true),
        (#""drafts":[{"slot":"7B1C4E0A-3C52-4F53-9C0D-0B5B4C1D2E3F","recipe":"e30=","date":0}]"#, true),
        (#""drafts":7"#, true)
    ])
    func aCameraOrDraftThatCannotBeReadIsReported(rows: String, lost: Bool) async throws {
        let (root, folder) = try setUp()
        defer { try? fs.removeItem(at: root) }
        try Data("{\"version\":1,\(rows)}".utf8).write(to: folder.appending(component: CameraFile(time: 100, owner: owner).name))
        let back = try await DrawerArchive().restoreCameras(from: folder, index: nil, to: phone(root, "new").shelf)
        #expect(back.damaged == lost && !back.incomplete && back.found && !back.changed)
    }

    @Test func aFileThatFallsBackToAnOlderOneIsReported() async throws {
        let (root, folder) = try setUp()
        defer { try? fs.removeItem(at: root) }
        let old = phone(root, "old"), made = try recipe()
        _ = try old.bag.apply("add", input: made.data)
        let archive = DrawerArchive()
        let name = try #require(try await archive.saveCameras(CameraBackup(owner: owner, memory: CameraMemory(), shelf: old.shelf), in: folder))
        let newer = CameraFile(time: try #require(CameraFile(name)).time + 1, owner: owner)
        try Data("{".utf8).write(to: folder.appending(component: newer.name))
        let back = try await archive.restoreCameras(from: folder, index: nil, to: phone(root, "new").shelf)
        #expect(back.cameras == [made.id] && back.damaged && !back.incomplete)
    }

    @Test func onlyWhatMayStillArriveIsWorthAnotherTry() async throws {
        let (root, folder) = try setUp()
        defer { try? fs.removeItem(at: root) }
        let older = CameraFile(time: 100, owner: owner), torn = CameraFile(time: 200, owner: owner)
        try Data("{".utf8).write(to: folder.appending(component: torn.name))
        // Nothing but damage: trying again would never help.
        let hopeless = try await DrawerArchive().restoreCameras(from: folder, index: nil, to: phone(root, "one").shelf)
        #expect(hopeless.damaged && !hopeless.incomplete && !hopeless.found)
        // The one before it hasn't come down yet, so there is something to come back for as well.
        try Data("{\"version\":1}".utf8).write(to: folder.appending(component: older.name))
        let slow = DrawerDelivery(check: {}, request: { _ in },
                                  state: { $0.lastPathComponent == older.name ? .waiting : .here }, pause: {})
        let late = try await DrawerArchive().restoreCameras(from: folder, index: nil, to: phone(root, "two").shelf, delivery: slow)
        #expect(late.damaged && late.incomplete && !late.found)
    }

    @Test func aFolderKnowsWhoseCamerasItHolds() async throws {
        let (root, folder) = try setUp()
        defer { try? fs.removeItem(at: root) }
        let archive = DrawerArchive(), other = UUID()
        #expect(try await archive.cameraOwners(in: root.appending(path: "nowhere")).isEmpty)
        for file in [CameraFile(time: 1, owner: owner), CameraFile(time: 2, owner: owner), CameraFile(time: 3, owner: other)] {
            try Data([1]).write(to: folder.appending(component: file.name))
        }
        #expect(try await archive.cameraOwners(in: folder) == [owner, other])
    }

    @Test func aBackupFromBeforeThisStillRestoresAndHasNoCameras() async throws {
        let (root, folder) = try setUp()
        defer { try? fs.removeItem(at: root) }
        let library = PhotoLibrary(directory: root.appending(path: "source"))
        _ = try await library.add(original: Data([1, 2, 3]), fileExtension: "heic", capturedAt: .now,
                                  cameraID: "toy", flashFired: false, dateStampOn: false)
        let archive = DrawerArchive()
        _ = try await archive.save(library: library, in: folder, verify: false, trackingChanges: true)
        let index = try #require(try fs.contentsOfDirectory(atPath: folder.path).first(where: DrawerArchive.isIndex))
        let back = try await archive.restoreCameras(from: folder, index: index, to: phone(root, "new").shelf)
        #expect(back == BagRestore() && back.words == nil)
        // And prints restore just the same with a camera file lying beside them.
        _ = try phone(root, "old").bag.apply("add", input: recipe().data)
        _ = try await archive.saveCameras(CameraBackup(owner: owner, memory: CameraMemory(), shelf: phone(root, "old").shelf), in: folder)
        let target = PhotoLibrary(directory: root.appending(path: "target"))
        #expect(try await archive.restore(from: folder, index: index, library: target, trackingChanges: true) == 1)
    }

    @Test func aCameraFileThatNeverArrivesIsReported() async throws {
        let (root, folder) = try setUp()
        defer { try? fs.removeItem(at: root) }
        let old = phone(root, "old"), new = phone(root, "new")
        _ = try old.bag.apply("add", input: recipe().data)
        let archive = DrawerArchive()
        _ = try await archive.saveCameras(CameraBackup(owner: owner, memory: CameraMemory(), shelf: old.shelf), in: folder)
        let stuck = DrawerDelivery(check: {}, request: { _ in }, state: { _ in .waiting }, pause: {})
        let back = try await archive.restoreCameras(from: folder, index: nil, to: new.shelf, delivery: stuck)
        #expect(back.incomplete && !back.damaged && !back.changed && back.words != nil)
    }

    @Test func oldCameraFilesAreThinnedButOnlyOurOwn() async throws {
        let (root, folder) = try setUp()
        defer { try? fs.removeItem(at: root) }
        let now = Date(timeIntervalSince1970: 1_800_000_000), other = CameraFile(time: 1_000_000_000, owner: UUID())
        let recent = (0..<15).map { CameraFile(time: 1_800_000_000 - $0, owner: owner) }
        let yesterday = CameraFile(time: 1_800_000_000 - 100_000, owner: owner)
        let ancient = CameraFile(time: 1_700_000_000, owner: owner)
        for file in recent + [yesterday, ancient, other] { try Data([1]).write(to: folder.appending(component: file.name)) }
        try await DrawerArchive().thinCameras(keeping: recent[0].name, in: folder, now: now)
        let left = try Set(fs.contentsOfDirectory(atPath: folder.path))
        #expect(left == Set((recent.prefix(10) + [yesterday, other]).map(\.name)))
    }

    @Test func aRestoreSaysWhatCameBack() {
        #expect(BagRestore(cameras: ["a"]).words == "1 camera is back in your bag.")
        #expect(BagRestore(cameras: ["a", "b"], drafts: 1).words == "2 cameras and 1 draft are back in your bag.")
        #expect(BagRestore(settings: true).words == "Your camera setups are back.")
        #expect(BagRestore(incomplete: true).words == "Some cameras couldn’t be brought back yet. Try again later.")
        #expect(BagRestore(cameras: ["a"], damaged: true).words
                == "1 camera is back in your bag. Part of your camera backup couldn’t be read, so a camera may still be missing.")
    }
}

@MainActor @Suite struct CameraMemoryTests {
    private func store() -> UserDefaults { UserDefaults(suiteName: "camera-memory-\(UUID().uuidString)")! }
    private func tuned(_ brightness: Double) -> Edits {
        var edits = Edits()
        edits.brightness = brightness
        return edits
    }

    @Test func aNewPhoneTakesOnTheWholeSetup() throws {
        let old = store(), new = store()
        CameraDefaults(defaults: old).set(tuned(0.4), for: "toy")
        old.set(["toy", "tough"], forKey: "camerasFound")
        old.set(["disposable"], forKey: CaptureContext.shelfKey)
        old.set(["workshop.abc"], forKey: CameraMemory.handmadeShelfKey)
        old.set(["toy", "workshop.abc", "instant"], forKey: "cameraOrder")
        for _ in 0..<9 { Wear.tookPicture(with: "toy", defaults: old) }
        let packed = try JSONEncoder().encode(CameraMemory.current(old))
        let memory = try JSONDecoder().decode(CameraMemory.self, from: packed)
        #expect(memory == CameraMemory.current(old))
        #expect(memory.add(to: new, arrived: ["abc"]))
        #expect(CameraDefaults(defaults: new).edits(for: "toy")?.brightness == 0.4)
        let finds = Finds(defaults: new, everything: false)
        #expect(finds.found.isSuperset(of: ["toy", "tough"]))
        #expect(finds.shelved.isSuperset(of: ["disposable", "workshop.abc"]))
        #expect(new.stringArray(forKey: "cameraOrder") == ["toy", "workshop.abc", "instant"])
        #expect(Wear.level(shots: Wear.shots(for: "toy", defaults: new)) == 1)
        #expect(!memory.add(to: new, arrived: []))
    }

    @Test func nothingSetUpHereIsReplaced() {
        let here = store()
        CameraDefaults(defaults: here).set(tuned(-0.2), for: "toy")
        here.set([String](), forKey: CaptureContext.shelfKey)
        here.set(["instant", "toy"], forKey: "cameraOrder")
        for _ in 0..<30 { Wear.tookPicture(with: "toy", defaults: here) }
        var memory = CameraMemory()
        memory.tuning = ["toy": tuned(0.9), "instant": tuned(0.1)]
        memory.shelved = ["disposable"]
        memory.order = ["toy", "tough", "instant"]
        memory.shots = ["toy": 12]
        #expect(memory.add(to: here))
        #expect(CameraDefaults(defaults: here).edits(for: "toy")?.brightness == -0.2)
        #expect(CameraDefaults(defaults: here).edits(for: "instant")?.brightness == 0.1)
        #expect(here.stringArray(forKey: CaptureContext.shelfKey) == [])
        #expect(here.stringArray(forKey: "cameraOrder") == ["instant", "toy", "tough"])
        #expect(Wear.shots(for: "toy", defaults: here) == 30)
    }

    @Test func theDateSwitchComesBackUnlessItWasSetHere() throws {
        let key = UserDefaults.dateStampKey
        func passed(_ memory: CameraMemory) throws -> CameraMemory {
            try JSONDecoder().decode(CameraMemory.self, from: JSONEncoder().encode(memory))
        }
        // Never touched, so nothing is kept and nothing is set.
        let untouched = try passed(CameraMemory.current(store()))
        #expect(untouched.dateStampOn == nil && untouched == CameraMemory())
        let blank = store()
        let nothing = untouched.add(to: blank)
        #expect(!nothing && blank.object(forKey: key) == nil)

        let old = store(), new = store(), set = store()
        old.set(false, forKey: key)
        set.set(true, forKey: key)
        let memory = try passed(CameraMemory.current(old))
        #expect(memory.dateStampOn == false)
        let changed = memory.add(to: new), replaced = memory.add(to: set)
        #expect(changed && !new.dateStampOn)
        #expect(!replaced && set.dateStampOn)
    }

    @Test func noOrderHereOrInTheBackupLeavesNone() {
        let here = store()
        var memory = CameraMemory()
        memory.found = ["toy"]
        #expect(memory.add(to: here))
        #expect(here.object(forKey: "cameraOrder") == nil)
        #expect(CameraMemory.merge(["a", "b"], into: []) == ["a", "b"])
    }
}
