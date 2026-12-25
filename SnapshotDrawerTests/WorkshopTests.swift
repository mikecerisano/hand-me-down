import CoreImage
import Foundation
import Testing
import UIKit
@testable import SnapshotDrawer

@Suite struct WorkshopTests {
    @MainActor @Test func workshopLinksWaitForEditsAndDismissal() {
        let router = WorkshopRouter()
        let example = HandmadeCamera(id:"test",json:"{}",name:"Test",illustration:nil)
        router.open(camera:nil)
        let editing = router.session?.id
        router.enqueue("one")
        router.enqueue("two")
        router.enqueue("one")
        router.finishLink("one",camera:example)
        #expect(router.session?.id == editing)
        #expect(router.next == nil)
        router.close(drawer:true)
        #expect(router.next == nil)
        router.didDismiss()
        #expect(router.returnToDrawer)
        #expect(router.next == "one")
        router.finishLink("one",camera:example)
        #expect(router.session?.camera?.id == "test")
        #expect(router.next == nil)
        router.close(drawer:false)
        router.didDismiss()
        #expect(!router.returnToDrawer)
        #expect(router.next == "two")
        router.finishLink("two",camera:nil)
        #expect(router.links.isEmpty)
    }

    @MainActor @Test func deferredEditorFoldIsCancelledByReopeningOrChangingSessions() throws {
        let trial = HingeRouting()
        trial.hingeChanged(.fullyOpen)
        trial.workshop.open(camera: nil)
        let slot = try #require(trial.workshop.session?.id)
        let beforeShare = trial.editorFolds
        trial.hingeChanged(.closed)
        let writing = trial.editorFolds
        #expect(trial.acceptsFoldExit(slot: slot, generation: writing))
        #expect(trial.shouldLeaveEditor(slot: slot, after: beforeShare))
        #expect(!trial.shouldLeaveEditor(slot: slot, after: trial.editorFolds))
        trial.hingeChanged(.fullyOpen)
        #expect(!trial.acceptsFoldExit(slot: slot, generation: writing))
        #expect(!trial.shouldLeaveEditor(slot: slot, after: beforeShare))
        trial.hingeChanged(.closed)
        #expect(!trial.acceptsFoldExit(slot: slot, generation: writing))
        #expect(trial.acceptsFoldExit(slot: slot, generation: trial.editorFolds))
        trial.workshop.close(drawer: false)
        trial.workshop.didDismiss()
        trial.workshop.open(camera: nil)
        #expect(!trial.shouldLeaveEditor(slot: slot, after: beforeShare))
    }

    @MainActor @Test func onlyANewFoldLeavesTheEditor() {
        let trial = HingeRouting()
        trial.hingeChanged(.closed)
        trial.workshop.open(camera:nil)
        trial.hingeChanged(.closed)
        #expect(trial.editorFolds == 0)
        trial.hingeChanged(.fullyOpen)
        trial.hingeChanged(.partiallyOpen)
        trial.hingeChanged(.closed)
        trial.hingeChanged(.closed)
        #expect(trial.editorFolds == 1)
        trial.hingeChanged(.fullyOpen)
        trial.begin(UUID())
        trial.hingeChanged(.closed)
        #expect(trial.phase == .cover)
        #expect(trial.editorFolds == 1)
    }

    @MainActor @Test func onlyALiveTrialClaimsTheCover() {
        let trial = HingeRouting()
        let slot = UUID()
        trial.hingeChanged(.closed)
        #expect(trial.phase == .idle)
        trial.begin(slot)
        trial.hingeChanged(.partiallyOpen)
        trial.hingeChanged(.fullyOpen)
        #expect(trial.phase == .inside)
        trial.hingeChanged(.closed)
        trial.hingeChanged(.closed)
        trial.hingeChanged(.absent)
        #expect(trial.reading == .closed)
        #expect(trial.phase == .cover)
        trial.hingeChanged(.partiallyOpen)
        #expect(trial.phase == .returning)
        trial.hingeChanged(.closed)
        trial.end(UUID())
        #expect(trial.phase == .cover)
        trial.hingeChanged(.fullyOpen)
        #expect(trial.phase == .returning)
        trial.end(slot)
        trial.hingeChanged(.closed)
        #expect(trial.phase == .idle)
    }

    @Test func rawIsLocalAndRequiresAnUnzoomedDaylightRearCamera() {
        for mask in 0..<32 {
            let allowed = DeviceCamera.workshopAllowsRAW(preferred: mask & 1 != 0,
                front: mask & 2 != 0, flash: mask & 4 != 0, dim: mask & 8 != 0, zoomed: mask & 16 != 0)
            #expect(allowed == (mask == 1))
        }
    }

    @Test func darkroomIsStrictAndDoesNotCarryCapturePreferences() throws {
        let source = try gumdrop()
        var row = try #require(JSONSerialization.jsonObject(with: source.data) as? [String:Any])
        row["format"] = "handmedown-workshop-7"
        for key in WorkshopRecipe.Darkroom.fields { row[key] = 0 }
        row["stock"] = "Portrait"
        row["paper"] = "Gloss"
        row["filter"] = "Green"
        func revision() throws -> RecipeRevision {
            try RecipeRevision(JSONSerialization.data(withJSONObject: row))
        }
        let first = try revision()
        let camera = try WorkshopRecipe(json: first.data)
        #expect(camera.darkroom?.stock == .portrait)
        #expect(camera.grainStyle == nil)
        #expect(try RecipeRevision(first.data).id == first.id)
        for (key,value) in [("raw",true as Any),("reds",false),("rolloff",-1),("toe",101),
                            ("stock","unknown"),("paper",NSNull()),("grainSize",2)] {
            let old = row[key]
            row[key] = value
            #expect(throws: WorkshopRecipe.Failure.self) { try revision() }
            row[key] = old
        }
        row["sky"] = nil
        #expect(throws: WorkshopRecipe.Failure.self) { try revision() }
    }

    @Test func darkroomDNGSurvivesRelaunchAndFullExport() async throws {
        let folder = tempDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        var row = try #require(JSONSerialization.jsonObject(with: gumdrop().data) as? [String:Any])
        row["format"] = "handmedown-workshop-7"
        for key in WorkshopRecipe.Darkroom.fields { row[key] = 0 }
        row["stock"] = "Tungsten"
        row["paper"] = "Matte"
        row["filter"] = "Clear"
        row["frame"] = "4:3"
        row["sky"] = -55
        row["grainStyle"] = "35mm"
        row["grainSize"] = -10
        row["roughness"] = 25
        let recipe = try RecipeRevision(JSONSerialization.data(withJSONObject: row))
        let original = try Data(contentsOf: fixture("portrait.dng"))
        let meter = FinderLight(levels: [31, 61, 97, 137, 171])
        let library = PhotoLibrary(directory: folder)
        _ = try await library.add(original: original, fileExtension: "dng", capturedAt: .now,
            cameraID: "workshop." + recipe.id, flashFired: false, dateStampOn: false,
            finderLight: meter, workshopData: recipe.data)
        let reopened = PhotoLibrary(directory: folder)
        let records = try await reopened.checkedRecords()
        let record = try #require(records.first)
        let url = await reopened.originalURL(for: record)
        #expect(record.handmade?.darkroom?.sky == -55)
        #expect(record.renderRequest.development(for: record.printLook) == .matched(meter, flash: false, faces: false))
        let thumb = try #require(await Thumbnailer().render(record: record, originalAt: url, longEdge: 240, from: 480))
        #expect(thumb.width == 240 && thumb.height == 180)
        let data = try LookRenderer().jpeg(of: record, originalAt: url)
        let result = try #require(CIImage(data: data))
        #expect(result.extent.size == CGSize(width: 3000, height: 2250))
        #expect(try Data(contentsOf: url) == original)
    }

    @Test func handmadeExportsResolveDetailFinerThanTheProof() throws {
        let source = try gumdrop()
        var row = try #require(JSONSerialization.jsonObject(with: source.data) as? [String:Any])
        for key in ["exposure","shadows","highlights","contrast","saturation","warmth","tint","bloom",
                    "grain","fade","vignette","streak","halation"] { row[key] = 0 }
        row["palette"] = "Colour"
        let recipe = try WorkshopRecipe(json: JSONSerialization.data(withJSONObject: row))
        let maps = try WorkshopPrint(rgba: [128,128,128,255], width: 1, height: 1)
        var detail: [UInt8] = [55,55,55,255,190,190,190,255,55,55,55,255]
        let original = detail
        try maps.developDetail(recipe, rgba: &detail, width: 3, height: 1)
        #expect(detail == original)
        #expect(throws: WorkshopRecipe.Failure.self) {
            try maps.developDetail(recipe, rgba: &detail, width: 3001, height: 1)
        }
    }

    @Test func customGrainRequiresCompleteVersionedSettings() throws {
        let source = try gumdrop()
        var row = try #require(JSONSerialization.jsonObject(with: source.data) as? [String:Any])
        func revision() throws -> RecipeRevision {
            try RecipeRevision(JSONSerialization.data(withJSONObject: row))
        }
        row["grainStyle"] = "Super 8"
        #expect(throws: WorkshopRecipe.Failure.self) { try revision() }
        row["format"] = "handmedown-workshop-6"
        #expect(throws: WorkshopRecipe.Failure.self) { try revision() }
        row["grainSize"] = -100
        row["roughness"] = 100
        let custom = try revision()
        #expect(custom.id != source.id)
        #expect(try RecipeRevision(custom.data).id == custom.id)
        for invalid in [true,101,2.5,"0"] as [Any] {
            row["grainSize"] = invalid
            #expect(throws: WorkshopRecipe.Failure.self) { try revision() }
        }
        row["grainSize"] = 0
        row["grainStyle"] = "Unknown"
        #expect(throws: WorkshopRecipe.Failure.self) { try revision() }
    }

    @Test func videoGrainMovesButThePictureDoesNot() throws {
        var row = try #require(JSONSerialization.jsonObject(with: gumdrop().data) as? [String:Any])
        row["grain"] = 80
        let grainy = try WorkshopRecipe(json: JSONSerialization.data(withJSONObject: row))
        row["grain"] = 0
        let clean = try WorkshopRecipe(json: JSONSerialization.data(withJSONObject: row))
        let w = 640, h = 480
        var pixels = [UInt8](repeating: 120, count: 4*w*h)
        for i in 0..<w*h { pixels[i*4] = UInt8(i % w * 255 / w); pixels[i*4+3] = 255 }
        let print = try WorkshopPrint(rgba: pixels, width: w, height: h)
        #expect(print.render(grainy, drift: 48_271) != print.render(grainy))
        #expect(print.render(clean, drift: 48_271) == print.render(clean))
    }

    @MainActor @Test func aPrintShowsItsHandmadeCameraEvenAfterItLeavesTheBag() async throws {
        let revision = try gumdrop()
        var record = PhotoRecord(id: UUID(), capturedAt: .now, cameraID: "workshop." + revision.id, lookID: "workshop." + revision.id,
                                 flashFired: false, dateStampOn: false, originalFilename: "a.heic")
        #expect(await HandmadeThumbnails.load(record) == nil)
        record.workshopData = revision.data
        let picture = try #require(await HandmadeThumbnails.load(record))
        #expect(abs(picture.size.width / picture.size.height - 1200.0 / 790) < 0.03)
        #expect(HandmadeThumbnails.cached(record.cameraID) === picture)
    }

    /// The same camera under another name is another body.
    private func renamed(_ name: String) throws -> RecipeRevision {
        var fields = try #require(JSONSerialization.jsonObject(with: gumdrop().data) as? [String: Any])
        fields["name"] = name
        return try RecipeRevision(JSONSerialization.data(withJSONObject: fields))
    }

    // Memory holds four bodies and nothing at all after a launch. Every camera that has been drawn once
    // must be in the hand at once, with no page to load first.
    @MainActor @Test func everyDrawnBodyIsReadyWithoutPaintingItAgain() async throws {
        let cameras = try (1...6).map { try renamed("Kept body \($0)") }
        for camera in cameras { _ = try await WorkshopBodyRenderer.render(camera) }
        // Badges and swipes ask memory alone, so they never wait for a file.
        #expect(cameras.contains { WorkshopBodyRenderer.cached("workshop." + $0.id) == nil })
        for camera in cameras {
            let body = WorkshopBodyRenderer.ready("workshop." + camera.id)
            #expect(body?.revision.id == camera.id, "\(camera.id) has to be painted again")
        }
    }

    @Test func aKeptBodyIsNeverShownDamagedOrOutOfDate() throws {
        let root = tempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = WorkshopBodyStore(folder: root.appending(path: "Bodies"), painter: "one")
        let body = ["recipe": "{}", "body": String(repeating: "a", count: 4000)]
        #expect(store.load("pier") == nil)
        store.save(body, for: "pier")
        #expect(store.load("pier") == body)
        let whole = try Data(contentsOf: store.file("pier"))
        var flipped = whole
        flipped[flipped.count / 2] ^= 1
        for damaged in [Data(), whole.prefix(20), whole.dropLast(), flipped, Data("not a body".utf8)] {
            try damaged.write(to: store.file("pier"))
            #expect(store.load("pier") == nil)
            #expect(!FileManager.default.fileExists(atPath: store.file("pier").path), "A damaged body is thrown away")
        }
        store.save(body, for: "pier")
        // An update that draws differently starts afresh and clears the old drawings out.
        let updated = WorkshopBodyStore(folder: store.folder, painter: "two")
        #expect(updated.load("pier") == nil)
        updated.save(body, for: "night")
        #expect(updated.load("night") == body)
        #expect(!FileManager.default.fileExists(atPath: store.file("pier").path))
    }

    @Test func keptBodiesStayWithinTheirRoomAndLoseTheLeastUsedFirst() throws {
        let root = tempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = WorkshopBodyStore(folder: root.appending(path: "Bodies"), painter: "one", byteLimit: 10_000)
        let body = ["body": String(repeating: "a", count: 4000)]
        for (age, name) in [(300.0, "old"), (200.0, "other")] {
            store.save(body, for: name)
            try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-age)],
                                                  ofItemAtPath: store.file(name).path)
        }
        // Picking up the oldest makes the other one the least used.
        #expect(store.load("old") != nil)
        store.save(body, for: "new")
        #expect(store.load("new") != nil)
        #expect(store.load("old") != nil)
        #expect(store.load("other") == nil)
    }

    // Before a body is painted, the camera shoots with a plain picture and shutter in the same places.
    @MainActor @Test func theStandInLinesUpWithTheRealBody() async throws {
        let revision = try gumdrop()
        let body = try await WorkshopBodyRenderer.render(revision)
        let places = WorkshopShell.places(for: revision)
        #expect(abs(places.finder.minX - body.finder.minX) < 1 && abs(places.finder.minY - body.finder.minY) < 1)
        #expect(abs(places.finder.maxX - body.finder.maxX) < 1 && abs(places.finder.maxY - body.finder.maxY) < 1)
        #expect(abs(places.shutter.midX - body.shutter.midX) < 1 && abs(places.shutter.midY - body.shutter.midY) < 1)
        // Designs from before movable parts have none of their own.
        let row = try #require(JSONSerialization.jsonObject(with: revision.data) as? [String: Any])
        var fields = row.filter { WorkshopRecipe.fields.contains($0.key) }
        fields["format"] = "handmedown-workshop-3"
        // Each of the three old bodies keeps its finder and shutter somewhere else.
        for kind in ["Compact", "Instant", "Rangefinder"] {
            fields["body"] = kind
            let legacy = try RecipeRevision(JSONSerialization.data(withJSONObject: fields))
            let painted = try await WorkshopBodyRenderer.render(legacy)
            let plain = WorkshopShell.places(for: legacy)
            #expect(abs(plain.finder.minX - painted.finder.minX) < 1 && abs(plain.finder.minY - painted.finder.minY) < 1, "\(kind)")
            #expect(abs(plain.finder.width - painted.finder.width) < 1 && abs(plain.finder.height - painted.finder.height) < 1, "\(kind)")
            #expect(abs(plain.shutter.midX - painted.shutter.midX) < 1 && abs(plain.shutter.midY - painted.shutter.midY) < 1, "\(kind)")
        }
    }

    @Test func theEditorSpeaksToPhotographers() throws {
        let page = try #require(Bundle.main.url(forResource: "Mobile", withExtension: "html"))
        let text = try String(contentsOf: page, encoding: .utf8)
        for line in ["Swift and Workshop match exactly", "channel differences. Largest gap", "Save Swift print",
                     "<button>Swift</button>", "REC are decorative"] {
            #expect(!text.contains(line), "The Workshop still says \(line)")
        }
        #expect(text.contains("REC films"))
    }

    @Test func finderGrainDoesNotLeakBetweenRecipes() throws {
        let source = try gumdrop()
        var row = try #require(JSONSerialization.jsonObject(with: source.data) as? [String:Any])
        let w = 300, h = 12
        var pixels = [UInt8](repeating: 120, count: 4*w*h)
        for i in 0..<w*h { pixels[i*4+3] = 255 }
        let fresh = try WorkshopPrint(rgba: pixels, width: w, height: h)
        row["format"] = "handmedown-workshop-6"
        row["grain"] = 72
        row["grainSize"] = 10
        row["roughness"] = 20
        row["palette"] = "Silver"
        var previous: WorkshopPrint.Texture?
        for style in WorkshopRecipe.GrainStyle.allCases {
            row["grainStyle"] = style.rawValue
            let recipe = try WorkshopRecipe(json: JSONSerialization.data(withJSONObject: row))
            let texture = WorkshopPrint.Texture(width: w, height: h, recipe: recipe)
            let expected = fresh.render(recipe)
            #expect(texture.matches(width: w, height: h, recipe: recipe))
            #expect(!texture.matches(width: w - 1, height: h, recipe: recipe))
            #expect(previous?.matches(width: w, height: h, recipe: recipe) != true)
            for cached in [previous,texture] {
                let frame = try WorkshopPrint(rgba: pixels, width: w, height: h, texture: cached)
                #expect(frame.render(recipe) == expected)
            }
            #expect((0..<w*h).allSatisfy { expected[4*$0] == expected[4*$0+1] && expected[4*$0+1] == expected[4*$0+2] })
            previous = texture
        }
    }

    @Test func finderTextureStaysIndependentOfTheSceneAndCrop() throws {
        let recipe = try WorkshopRecipe(json: gumdrop().data)
        let curve = WorkshopPrint.tone(recipe)
        let texture = WorkshopPrint.Texture(width: 40, height: 30)
        for (w, h, value) in [(40,30,24), (40,30,192), (30,40,128)] {
            var pixels = [UInt8](repeating: UInt8(value), count: w*h*4)
            for i in 0..<w*h { pixels[i*4+3] = 255 }
            pixels.replaceSubrange(100..<140, with: repeatElement(UInt8(255), count: 40))
            let fresh = try WorkshopPrint(rgba: pixels, width: w, height: h)
            let reused = try WorkshopPrint(rgba: pixels, width: w, height: h, texture: texture)
            #expect(reused.render(recipe, preparedCurve: curve) == fresh.render(recipe))
            pixels[3] = 0
            #expect(throws: WorkshopRecipe.Failure.invalidFrame) {
                try WorkshopPrint(rgba: pixels, width: w, height: h, texture: texture)
            }
        }
    }

    @Test func innerScreenUsesLensGravityInQuarterTurns() {
        for (angle, expected) in [(0,0), (89,90), (181,180), (-91,270), (359,0), (450,90)] {
            #expect(DeviceCamera.quarterTurn(CGFloat(angle), previous: nil) == CGFloat(expected))
        }
        #expect(DeviceCamera.quarterTurn(48, previous: 0) == 0)
        #expect(DeviceCamera.quarterTurn(43, previous: 90) == 90)
        #expect(DeviceCamera.quarterTurn(320, previous: 270) == 270)
        #expect(DeviceCamera.quarterTurn(330, previous: 270) == 0)
    }

    @Test func reviewCarriesOnlyCanonicalRecipeAndReceipt() throws {
        let original = try gumdrop()
        let token = String(repeating:"a",count:64)
        let json = String(decoding:original.data,as:UTF8.self)
        let data = try WorkshopCommunity.submission(json,token:token)
        let body = try #require(JSONSerialization.jsonObject(with:data) as? [String:Any])
        #expect(Set(body.keys) == ["action","recipe","consent","token"])
        #expect(body["token"] as? String == token)
        let recipe = try #require(body["recipe"])
        #expect(try RecipeRevision(JSONSerialization.data(withJSONObject:recipe)).id == original.id)
        #expect(throws: (any Error).self) { try WorkshopCommunity.submission("{}",token:token) }
        #expect(throws: (any Error).self) { try WorkshopCommunity.submission(json,token:"short") }
        #expect(WorkshopCommunity.cameraID(URL(string:"handmedown://camera/pier-88")!) == "pier-88")
        for bad in ["https://camera/pier-88","handmedown://camera/foo/bar","handmedown://camera/foo?url=x","handmedown://camera/.."] {
            #expect(WorkshopCommunity.cameraID(URL(string:bad)!) == nil)
        }
    }

    private func variation(_ change: (inout [String: Any]) -> Void) throws -> RecipeRevision {
        var row = try #require(JSONSerialization.jsonObject(with: gumdrop().data) as? [String: Any])
        change(&row)
        return try RecipeRevision(JSONSerialization.data(withJSONObject: row))
    }

    @Test func aTweakCanTakeTheOldCamerasPlaceInTheBag() async throws {
        let root = tempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let shelf = WorkshopShelf(root: root), library = PhotoLibrary(directory: root)
        let folder = root.appending(path: "local.handmedown.workshop.desk/Bag")
        func text(_ revision: RecipeRevision) -> String { String(decoding: revision.data, as: UTF8.self) }
        let old = try gumdrop(), newer = try variation { $0["name"] = "Newer" }, tweak = try variation { $0["grain"] = 61 }
        // The bag is in the order things were saved. Put a minute between them.
        for (index, revision) in [old, newer].enumerated() {
            _ = try await shelf.perform(["action": "add", "recipe": text(revision)], slot: UUID(), library: library)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_700_000_000 + Double(index) * 60)],
                                                  ofItemAtPath: folder.appending(path: revision.id + ".json").path)
        }
        let slot = UUID()
        _ = try await shelf.perform(["action": "draft", "recipe": text(tweak)], slot: slot, library: library)
        _ = try await shelf.perform(["action": "replace", "recipe": text(tweak), "replacing": old.id], slot: slot, library: library)
        #expect(try await shelf.cameras().map(\.id) == [newer.id, tweak.id])
        #expect(try await shelf.savedDrafts().isEmpty)

        // Replacing a camera with itself, or with one that has gone, never empties the bag.
        _ = try await shelf.perform(["action": "replace", "recipe": text(tweak), "replacing": tweak.id], slot: slot, library: library)
        _ = try await shelf.perform(["action": "replace", "recipe": text(tweak), "replacing": old.id], slot: slot, library: library)
        #expect(try await shelf.cameras().map(\.id) == [newer.id, tweak.id])
        // Two cameras that end up the same become one.
        _ = try await shelf.perform(["action": "replace", "recipe": text(newer), "replacing": tweak.id], slot: slot, library: library)
        #expect(try await shelf.cameras().map(\.id) == [newer.id])
        for bad in ["", "../" + newer.id, String(newer.id.dropLast())] {
            await #expect(throws: (any Error).self) {
                _ = try await shelf.perform(["action": "replace", "recipe": text(old), "replacing": bad], slot: slot, library: library)
            }
        }
        #expect(try await shelf.cameras().map(\.id) == [newer.id])
    }

    // The bag passes over a damaged file, so nobody could see it, replace it or take it out.
    @Test func aDamagedCameraCanBeReplacedRemovedOrAddedAgain() throws {
        let root = tempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let bag = CameraBagStore(folder: root.appending(path: "Bag"))
        let old = try gumdrop(), tweak = try variation { $0["grain"] = 62 }
        func file(_ revision: RecipeRevision) -> URL { bag.folder.appending(path: revision.id + ".json") }
        func files() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: bag.folder.path) }
        _ = try bag.apply("add", input: old.data)
        try Data("damaged".utf8).write(to: file(old))
        _ = try bag.apply("replace", input: tweak.data, replacing: old.id)
        #expect(try files() == [tweak.id + ".json"])
        #expect(try Data(contentsOf: file(tweak)) == tweak.data)

        try Data("damaged".utf8).write(to: file(tweak))
        _ = try bag.apply("add", input: tweak.data)
        #expect(try Data(contentsOf: file(tweak)) == tweak.data)

        try Data("damaged".utf8).write(to: file(tweak))
        _ = try bag.apply("remove", input: tweak.data)
        #expect(try files().isEmpty)
    }

    // "Couldn't save" has to mean just that, or trying again leaves two of them.
    @Test func aReplacementThatFailsLeavesTheBagAsItWas() throws {
        let root = tempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let bag = CameraBagStore(folder: root.appending(path: "Bag"))
        let old = try gumdrop(), tweak = try variation { $0["grain"] = 62 }
        // A folder in the old camera's place is never deleted, so the replacement cannot finish.
        let stuck = bag.folder.appending(path: old.id + ".json")
        try FileManager.default.createDirectory(at: stuck, withIntermediateDirectories: true)
        #expect(throws: (any Error).self) { try bag.apply("replace", input: tweak.data, replacing: old.id) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: bag.folder.path) == [old.id + ".json"])
    }

    @Test func aTweakFindsTheCameraItCameFrom() throws {
        func camera(_ revision: RecipeRevision) throws -> HandmadeCamera {
            HandmadeCamera(id: revision.id, json: String(decoding: revision.data, as: UTF8.self),
                           name: try WorkshopRecipe(json: revision.data).name, illustration: nil)
        }
        let first = try gumdrop(), second = try variation { $0["grain"] = 61 }
        let other = try variation { $0["name"] = "Bubblegum" }
        let tweak = try variation { $0["grain"] = 62; $0["name"] = "GUMDROP" }
        let bag = try [camera(other), camera(second), camera(first)]
        #expect(BagPlace.of(tweak, openedFrom: nil, in: []) == .new)
        #expect(BagPlace.of(second, openedFrom: first.id, in: bag) == .inBag)
        #expect(BagPlace.of(tweak, openedFrom: first.id, in: bag) == .older(id: first.id, shared: true))
        // Two share the name and neither is known to be the one that was opened. A guess could lose the other.
        #expect(BagPlace.of(tweak, openedFrom: nil, in: bag) == .new)
        #expect(BagPlace.of(tweak, openedFrom: other.id, in: bag) == .new)
        // Only one has the name, so there is no doubt.
        #expect(BagPlace.of(tweak, openedFrom: nil, in: Array(bag.dropLast())) == .older(id: second.id))
        // A different name is a different camera, wherever it started.
        let renamed = try variation { $0["name"] = "Carousel" }
        #expect(BagPlace.of(renamed, openedFrom: first.id, in: bag) == .new)
    }

    @Test func aDraftRemembersTheCameraItCameFrom() async throws {
        let root = tempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let shelf = WorkshopShelf(root: root), library = PhotoLibrary(directory: root), slot = UUID()
        func text(_ revision: RecipeRevision) -> String { String(decoding: revision.data, as: UTF8.self) }
        let old = try gumdrop(), tweak = try variation { $0["grain"] = 62 }
        _ = try await shelf.perform(["action": "draft", "recipe": text(tweak), "origin": text(old)], slot: slot, library: library)
        let reopened = try await WorkshopShelf(root: root).savedDrafts()
        #expect(reopened.map(\.camera.id) == [tweak.id])
        #expect(reopened.first?.camera.openedFrom == text(old))
        // A draft without an original, or with a damaged one, is still a draft. An old hint never lingers.
        for origin in [nil, "not a camera"] as [String?] {
            var request = ["action": "draft", "recipe": text(tweak)]
            request["origin"] = origin
            _ = try await shelf.perform(request, slot: slot, library: library)
            let drafts = try await shelf.savedDrafts()
            #expect(drafts.count == 1 && drafts.first?.camera.openedFrom == nil)
        }
        _ = try await shelf.perform(["action": "draft", "recipe": text(tweak), "origin": text(old)], slot: slot, library: library)
        let kept = try await shelf.savedDrafts()
        let draft = try #require(kept.first)
        try await shelf.discardDraft(draft)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.appending(path: "HandmadeDrafts").path).isEmpty)

        var recovery = WorkshopRecovery()
        recovery.didSave(["action": "draft", "recipe": "Tweak", "origin": "Gumdrop"])
        #expect(recovery.lastOrigin == "Gumdrop")
        recovery.didSave(["action": "draft", "recipe": "Another"])
        #expect(recovery.lastOrigin == nil)
    }

    @Test func tryOnlyAsksWhenThereIsSomethingToAsk() {
        #expect(!BagOffer.needed(for: .new, film: false))
        #expect(BagOffer.needed(for: .new, film: true))
        #expect(BagOffer.needed(for: .inBag, film: true))
        #expect(BagOffer.needed(for: .older(id: "a"), film: false))
        let tweak = BagOffer(place: .older(id: "a"), film: false, closesPhone: true)
        #expect(tweak.choices.map(\.replacing) == ["a", nil])
        #expect(!tweak.message.contains("the one you opened"))
        let oneOfTwo = BagOffer(place: .older(id: "a", shared: true), film: false, closesPhone: false)
        #expect(oneOfTwo.message.contains("the one you opened"))
        #expect(!tweak.message.contains("REC") && !tweak.message.contains("Close the phone"))
        #expect(BagOffer(place: .new, film: true, closesPhone: true).message.contains("Close the phone"))
        #expect(!BagOffer(place: .new, film: true, closesPhone: false).message.contains("Close the phone"))
        #expect(BagOffer(place: .inBag, film: true, closesPhone: false).choices.map(\.replacing) == [nil])
    }

    @MainActor @Test func leavingToFilmClosesTheBagAndTheDrawer() {
        let router = WorkshopRouter()
        router.open(camera: nil)
        router.close(.camera)
        #expect(router.returnToDrawer && router.returnToCamera)
        router.didDismiss()
        router.open(camera: nil)
        #expect(!router.returnToCamera)
        router.close(.drawer)
        #expect(router.returnToDrawer && !router.returnToCamera)
        router.didDismiss()
        router.open(camera: nil)
        router.close(.bag)
        #expect(!router.returnToDrawer && !router.returnToCamera)
    }

    @MainActor @Test func aCameraAddedInTryHasItsOwnPictureInTheBag() async throws {
        let root = tempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let revision = try gumdrop(), shelf = WorkshopShelf(root: root)
        let tile = await WorkshopTile.encoded(try await WorkshopBodyRenderer.render(revision))
        _ = try await shelf.perform(["action": "add", "recipe": String(decoding: revision.data, as: UTF8.self), "tile": tile],
                                    slot: UUID(), library: PhotoLibrary(directory: root))
        // The shelf only keeps a picture of exactly the size the bag expects.
        #expect(try await shelf.cameras().first?.illustration == Data(base64Encoded: tile))
        #expect(!tile.isEmpty)
    }

    @MainActor @Test func aReplacedCameraIsNamedInTheBagChange() throws {
        let router = WorkshopRouter(), revision = try gumdrop()
        router.bagChanged(added: revision, replacing: "old")
        #expect(router.change.added == "workshop." + revision.id)
        #expect(router.change.replaced == "workshop.old")
        router.bagChanged()
        #expect(router.change.replaced == nil)
        // The bag was only read once for both, and nothing about the first is lost.
        let news = router.takeChanges()
        #expect(news.added == "workshop." + revision.id)
        #expect(news.replaced.map(\.old) == ["workshop.old"] && news.replaced.map(\.new) == ["workshop." + revision.id])
        let after = router.takeChanges()
        #expect(after.added == nil && after.replaced.isEmpty)
    }

    @MainActor @Test func everyMomentTheEditorSendsCanBeFelt() throws {
        let page = try #require(Bundle.main.url(forResource: "Mobile", withExtension: "html"))
        let text = try String(contentsOf: page, encoding: .utf8)
        let sent = Set(text.matches(of: /feel\("([a-z]+)"\)/).map { String($0.1) })
        #expect(sent == ["lift", "snap", "blocked", "placed"])
        for moment in sent { #expect(PartFeel.Moment(rawValue: moment) != nil) }
    }

    @Test func aSharedCameraTravelsWholeInsideItsLink() throws {
        // Every length of padding, and letters outside ASCII.
        for name in ["Gumdrop", "Gumdrops", "Gumdrops!", "Été à Nice"] {
            let camera = try variation { $0["name"] = name }
            let web = CameraLink.web(camera)
            #expect(web.host == "handmedown.camera" && web.path == "/workshop" && web.query == nil)
            let fragment = try #require(web.fragment)
            #expect(fragment.wholeMatch(of: /camera=[A-Za-z0-9_\-]+/) != nil)
            let app = try #require(URL(string: "handmedown://workshop#" + fragment))
            let waiting = try #require(CameraLink.waiting(app))
            let received = try CameraLink.camera(waiting)
            #expect(received.id == camera.id && received.name == name)
            #expect(WorkshopCommunity.cameraID(app) == nil)
        }
        let camera = try gumdrop(), id = "c-" + String(repeating: "a", count: 20)
        #expect(CameraLink.web(camera, communityID: id).absoluteString == "https://handmedown.camera/cameras/\(id)/")
        #expect(CameraLink.web(camera, communityID: "../admin").path == "/workshop")
    }

    @Test func aBadCameraLinkIsRefused() throws {
        let code = CameraLink.code(try gumdrop())
        for bad in ["https://workshop#camera=" + code, "handmedown://workshop/x#camera=" + code, "handmedown://workshop?a=b#camera=" + code,
                    "handmedown://workshop#try=" + code, "handmedown://workshop", "handmedown://camera/pier-88"] {
            let url = try #require(URL(string: bad))
            #expect(CameraLink.waiting(url) == nil, "\(bad)")
        }
        for bad in ["camera=", "camera=" + String(code.dropLast(9)), "camera=" + code + "!", "camera=e30", "pier-88"] {
            #expect(throws: WorkshopCommunity.LinkError.self) { try CameraLink.camera(bad) }
        }
    }

    @MainActor @Test func aSentCameraIsIntroducedButAGalleryLinkIsNot() throws {
        let router = WorkshopRouter()
        let sent = "camera=" + CameraLink.code(try gumdrop())
        let camera = try CameraLink.camera(sent)
        router.enqueue(sent)
        router.finishLink(sent, camera: camera)
        #expect(router.session?.camera?.id == camera.id)
        #expect(router.session?.notice?.contains("Add to bag") == true)
        router.close(.bag)
        router.didDismiss()
        router.enqueue("pier-88")
        router.finishLink("pier-88", camera: camera)
        #expect(router.session != nil && router.session?.notice == nil)
    }

    @MainActor @Test func sharingACameraSendsAPictureAndALink() async throws {
        let camera = try gumdrop()
        let items = await CameraShare.items(camera)
        #expect(items.count == 2)
        let picture = try #require(items.first as? UIImage)
        #expect(picture.size == CGSize(width: 600, height: 510))
        #expect(items.last as? URL == CameraLink.web(camera))
    }

    @Test func aReportedCameraStaysHiddenUntilItIsShownAgain() throws {
        let suite = "workshop-hidden-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let one = "c-" + String(repeating: "a", count: 20), two = "c-" + String(repeating: "b", count: 20)
        #expect(try HiddenCameras(defaults: defaults).perform("hidden", id: nil).isEmpty)
        _ = try HiddenCameras(defaults: defaults).perform("hide", id: one)
        _ = try HiddenCameras(defaults: defaults).perform("hide", id: one)
        #expect(try HiddenCameras(defaults: defaults).perform("hide", id: two) == [one, two])
        for bad in [nil, "", "rink-rat-98", one + "0"] {
            #expect(throws: ProofError.self) { try HiddenCameras(defaults: defaults).perform("hide", id: bad) }
        }
        #expect(try HiddenCameras(defaults: defaults).perform("hidden", id: nil) == [one, two])
        #expect(try HiddenCameras(defaults: defaults).perform("unhide", id: nil).isEmpty)
        #expect(HiddenCameras(defaults: defaults).ids.isEmpty)
    }

    private func gumdrop() throws -> RecipeRevision {
        try RecipeRevision(Data(contentsOf: fixture("gumdrop.json")))
    }

    @MainActor @Test func handmadeShelfSurvivesSwitchingBetweenBetaAndStore() throws {
        let suite = "workshop-migration-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let recipe = try gumdrop()
        let design = try HandmadeCamera(id: recipe.id, json: String(decoding: recipe.data, as: UTF8.self),
                                        name: "Gumdrop", illustration: nil).spec()
        let scope = PhotoLibrary.scratchDirectory?.lastPathComponent ?? "app"
        defaults.set([design.id, "instant"], forKey: "workshop.\(scope).betaCamera.shelf")
        func bag(_ lineup: CameraLineup) -> Finds {
            let finds = Finds(defaults: defaults, lineup: lineup)
            finds.installHandmade([design])
            return finds
        }
        let store = bag(.standard)
        #expect(!store.isCarried(design.id))
        #expect(store.isCarried("instant"))
        store.carry(design.id)
        let beta = bag(.beta)
        #expect(beta.isCarried(design.id))
        #expect(beta.shelve(design.id))
        #expect(!bag(.standard).isCarried(design.id))
        #expect(defaults.stringArray(forKey: CaptureContext.shelfKey)?.contains(design.id) != true)
    }

    @Test func addingACatalogueCameraDoesNotReplaceTheRecoveredDraft() {
        var recovery = WorkshopRecovery()
        recovery.didSave(["action":"add", "recipe":"Sunroom"])
        #expect(recovery.lastRecipe == nil)
        recovery.didSave(["action":"draft", "recipe":"My camera"])
        recovery.lostPage()
        #expect(recovery.resume(busy:true) == .wait)
        recovery.didSave(["action":"add", "recipe":"Night Shift"])
        #expect(recovery.resume(busy:false) == .reload)
        #expect(recovery.lastRecipe == "My camera")
    }

    @Test func legacyControlsKeepTheirCameraIdentityAndValidateGeometry() throws {
        let current = try gumdrop()
        let row = try #require(JSONSerialization.jsonObject(with: current.data) as? [String: Any])
        var fields = row.filter { WorkshopRecipe.fields.contains($0.key) }
        fields["format"] = "handmedown-workshop-3"
        fields["body"] = "Compact"
        let legacy = try RecipeRevision(JSONSerialization.data(withJSONObject: fields))
        let defaults = """
        [{"kind":"Finder","x":388,"y":462,"size":98},
         {"kind":"Shutter","x":1060,"y":100,"size":85},
         {"kind":"Flash","x":917,"y":670,"size":100}]
        """
        let controls = try WorkshopShell.captureParts(for: legacy, defaults: defaults)
        #expect(controls.map(\.kind) == ["Finder", "Shutter", "Flash"])
        #expect(try RecipeRevision(legacy.data).id == legacy.id)
        #expect(throws: (any Error).self) {
            try WorkshopShell.captureParts(for: legacy, defaults: defaults.replacingOccurrences(of: "917", with: "388"))
        }
        #expect(throws: (any Error).self) {
            try WorkshopShell.captureParts(for: legacy, defaults: nil)
        }
        let explicit = try WorkshopShell.captureParts(for: current, defaults: defaults)
        #expect(explicit.contains { $0.kind == "Flashbulb" })
    }

    @MainActor @Test func existingBagJoinsBothLineupsAndPrintsKeepTheirRecipe() async throws {
        let root = tempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = PhotoLibrary(directory: root)
        let revision = try gumdrop()
        let id = "workshop." + revision.id
        let shelf = WorkshopShelf(root: root)
        let add = ["action": "add", "recipe": String(decoding: revision.data, as: UTF8.self)]
        _ = try await shelf.perform(add, slot: UUID(), library: library)
        let saved = try await WorkshopShelf(root: root).carriedDesigns()
        #expect(saved.map(\.id) == [id])
        for lineup in [CameraLineup.standard, .beta] {
            let suite = "workshop-carried-\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            func openBag() -> CameraModel {
                let model = CameraModel(camera: FakeCamera(), library: library, reviewDuration: .zero,
                                        defaults: defaults, isolatedLineup: lineup)
                model.installHandmade(saved)
                return model
            }
            let model = openBag()
            #expect(model.camera.id == "pink-compact")
            model.step(-1)
            #expect(model.camera.id == id)
            #expect(model.finds.lastBuiltIn.id == "pink-compact")
            #expect(openBag().camera.id == id)
            model.step(1)
            #expect(model.camera.id == "pink-compact")
            #expect(model.finds.shelve(id))
            #expect(!openBag().finds.isCarried(id))
            model.installHandmade(saved, pickingUp: id)
            #expect(model.camera.id == id)
            #expect(model.finds.carried.filter { $0.id == id }.count == 1)
            for stock in model.finds.cameras { #expect(model.finds.shelve(stock.id)) }
            #expect(openBag().finds.carried.map(\.id) == [id])
            #expect(!model.finds.shelve(id))
            await model.appear()
            model.shutterDown()
            await model.shutterUp()
            await model.disappear()
            model.installHandmade([])
            #expect(model.camera.workshopRevision == nil)
            #expect(model.finds.isCarried(model.camera.id))
        }
        let camera = try #require(try await shelf.cameras().first)
        try await shelf.removeCamera(camera)
        #expect(try await shelf.carriedDesigns().isEmpty)
        let prints = try await library.checkedRecords()
        #expect(prints.count == 2)
        #expect(prints.allSatisfy { $0.cameraID == id && $0.workshopData == revision.data && $0.handmade != nil })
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
        // Its hidden twin goes with it, and doesn't come back as something to resume.
        #expect(try await reopened.savedDrafts().isEmpty)
    }

    @Test func onlyTheExactTwinOfACameraLeavesWithIt() async throws {
        let root = tempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let shelf = WorkshopShelf(root: root), library = PhotoLibrary(directory: root)
        func text(_ revision: RecipeRevision) -> String { String(decoding: revision.data, as: UTF8.self) }
        let old = try gumdrop(), tweak = try variation { $0["grain"] = 62 }, other = try variation { $0["grain"] = 63 }
        let twin = UUID(), changed = UUID()
        _ = try await shelf.perform(["action": "add", "recipe": text(old)], slot: UUID(), library: library)
        _ = try await shelf.perform(["action": "draft", "recipe": text(old)], slot: twin, library: library)
        _ = try await shelf.perform(["action": "draft", "recipe": text(other)], slot: changed, library: library)
        _ = try await shelf.perform(["action": "replace", "recipe": text(tweak), "replacing": old.id], slot: UUID(), library: library)
        #expect(try await shelf.savedDrafts().map(\.id) == [changed])
        // Taken out while it is on the bench, its own draft stays.
        _ = try await shelf.perform(["action": "draft", "recipe": text(tweak)], slot: twin, library: library)
        _ = try await shelf.perform(["action": "remove", "recipe": text(tweak)], slot: twin, library: library)
        #expect(try await Set(shelf.savedDrafts().map(\.id)) == [twin, changed])
    }

    @Test func aCameraSomebodySentIsWrittenDownOnce() async throws {
        let root = tempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let shelf = WorkshopShelf(root: root), revision = try gumdrop()
        let sent = try CameraLink.camera("camera=" + CameraLink.code(revision))
        let slot = await shelf.keepSent(sent), again = await shelf.keepSent(sent)
        #expect(slot == again)
        #expect(try await shelf.savedDrafts().map(\.id) == [slot])
        _ = try await shelf.perform(["action": "add", "recipe": sent.json], slot: slot, library: PhotoLibrary(directory: root))
        _ = await shelf.keepSent(sent)
        #expect(try await shelf.savedDrafts().isEmpty)
    }

    @Test func aRememberedRecipeStillHasToMatchItsPrint() throws {
        let revision = try gumdrop()
        var record = PhotoRecord(id: UUID(), capturedAt: .now, cameraID: "workshop." + revision.id, lookID: "workshop." + revision.id,
                                 flashFired: false, dateStampOn: false, originalFilename: "a.heic")
        record.workshopData = revision.data
        #expect(record.handmade?.name == "Gumdrop")
        record.workshopData = try variation { $0["grain"] = 64 }.data
        #expect(record.handmade == nil)
        record.workshopData = revision.data
        #expect(record.handmade?.name == "Gumdrop")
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

    @Test func drawerFiltersCountCapturesAndDistinguishHandmadeRevisions() throws {
        let first = try gumdrop()
        let text = String(decoding: first.data, as: UTF8.self)
        let second = try RecipeRevision(Data(text.replacingOccurrences(of: "#f992bb", with: "#001122").utf8))
        func printFrom(_ recipe: RecipeRevision) -> PhotoRecord {
            PhotoRecord(id: UUID(), capturedAt: .now, cameraID: "workshop." + recipe.id,
                        lookID: "pink-compact", flashFired: false, dateStampOn: false,
                        originalFilename: "test.heic", workshopData: recipe.data)
        }
        let a = printFrom(first), b = printFrom(second)
        let custom = DrawerCameraFilter.make(from: [a, b, printFrom(first)])
        #expect(custom.map(\.id) == [a.cameraID, b.cameraID])
        #expect(custom.map(\.count) == [2, 1])
        #expect(Set(custom.map(\.label)).count == 2)
        let literal = "Gumdrop · " + first.id.prefix(6)
        let third = try RecipeRevision(Data(text.replacingOccurrences(of: "Gumdrop", with: literal).utf8))
        let collision = DrawerCameraFilter.make(from: [a, b, printFrom(third)])
        #expect(Set(collision.map(\.label)).count == 3)
        #expect(collision.last?.name == literal)
        var damaged = a
        damaged.workshopData = second.data
        #expect(DrawerCameraFilter.make(from: [damaged]).isEmpty)
        let stock = PhotoRecord(id: UUID(), capturedAt: .now, cameraID: "pink-compact",
                                lookID: "bw-rangefinder", flashFired: false, dateStampOn: false,
                                originalFilename: "stock.heic")
        let mixed = DrawerCameraFilter.make(from: [damaged, a, stock])
        #expect(mixed.map(\.label) == ["PIXIE", "GUMDROP"])
        #expect(mixed.map(\.count) == [1, 2])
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
        #expect(DrawerCameraFilter.make(from: records).first?.name == "Gumdrop")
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

extension WorkshopTests {
    @MainActor @Test func removingActiveDesignWhileSavingKeepsRecipeAndRestoresCamera() async throws {
        let root = tempDirectory()
        let domain = "handmade-capture-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer {
            try? FileManager.default.removeItem(at: root)
            defaults.removePersistentDomain(forName: domain)
        }
        let library = PhotoLibrary(directory: root)
        let revision = try gumdrop()
        let id = "workshop." + revision.id
        let shelf = WorkshopShelf(root: root)
        _ = try await shelf.perform(["action": "add", "recipe": String(decoding: revision.data, as: UTF8.self)],
                                    slot: UUID(), library: library)
        let camera = FakeCamera()
        let model = CameraModel(camera: camera, library: library, reviewDuration: .zero,
                                defaults: defaults, isolatedLineup: .beta)
        model.installHandmade(try await shelf.carriedDesigns(), pickingUp: id)
        try #require(model.camera.id == id)
        await model.appear()
        await camera.set(captureDelay: .milliseconds(400))
        let press = Task { await model.shutter() }
        for await _ in camera.captureStarted { break }
        let leave = Task { await model.disappear() }
        let entry = try #require(try await shelf.cameras().first)
        try await shelf.removeCamera(entry)
        try #require(model.status == .saving)
        model.installHandmade(try await shelf.carriedDesigns())
        #expect(model.finds.resolve(id) != nil)
        await press.value
        await leave.value
        await model.appear()
        #expect(model.finds.resolve(id) == nil)
        #expect(model.finds.resolve(model.camera.id) != nil)
        #expect(model.finds.isCarried(model.camera.id))
        let print = try #require(await library.all().first)
        #expect(print.cameraID == id && print.workshopData == revision.data)
    }
}

extension WorkshopTests {
    @Test func darkroomPrintAndProofAgreeOnOverallColour() throws {
        var row = try #require(JSONSerialization.jsonObject(with:gumdrop().data) as? [String:Any])
        row["format"]="handmedown-workshop-7"
        for key in WorkshopRecipe.Darkroom.fields {row[key]=0}
        row["stock"]="Chrome"; row["paper"]="Gloss"; row["filter"]="Yellow"
        row["rolloff"]=85; row["grainStyle"]="Digital"; row["grainSize"]=12; row["roughness"]=35
        row["grain"]=70; row["streak"]=100; row["halation"]=175
        let recipe=try RecipeRevision(JSONSerialization.data(withJSONObject:row))
        let look=WorkshopLook(id:"workshop."+recipe.id,recipe:try WorkshopRecipe(json:recipe.data))
        let renderer=LookRenderer()
        func sample(_ input:CIImage)->[UInt8] {
            let img=LookRenderer.resize(input,longEdge:90)
            var bytes=[UInt8](repeating:0,count:Int(img.extent.width*img.extent.height)*4)
            LookRenderer.context.render(img,toBitmap:&bytes,rowBytes:Int(img.extent.width)*4,bounds:img.extent,format:.RGBA8,colorSpace:CGColorSpace(name:CGColorSpace.sRGB)!)
            return bytes
        }
        for (file,aspect,turn,effect) in [("scene.heic",1.0,0,0.0),("portrait.dng",0.75,1,0.8),("scene.heic",2.39,3,-0.75)] {
            let url=fixture(file)
            var e=Edits();e.aspect=aspect;e.effect=effect;e.quarterTurns=turn
            if turn>0 {e.straighten=8;e.zoom=1.45;e.centreX=0.4}
            let request=RenderRequest(flashFired:false,dateStamp:nil,seed:123,effect:effect)
            let export=try renderer.finished(originalAt:url,look:look,request:request,edits:e)
            let raw=try renderer.develop(originalAt:url,development:request.development(for:look))
            let proof=renderer.preview(frame:LookRenderer.apply(e,to:raw),look:look,lcdSize:CGSize(width:1000,height:1000),request:request,live:false)
            let a=sample(CIImage(cgImage:export)), b=sample(proof)
            let delta=zip(a,b).map{abs(Int($0)-Int($1))}
            let mean=Double(delta.reduce(0,+))*4/Double(delta.count*3)
            #expect(a.count==b.count)
            #expect(mean<6)
        }
    }
}

extension WorkshopTests {
    @MainActor @Test func rapidSecondHandmadeShotKeepsMeterDuringReplay() async throws {
        let root = tempDirectory()
        let domain = "review-capture-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defaults.set(true, forKey: DeviceCamera.workshopRAWKey)
        defer {
            try? FileManager.default.removeItem(at: root)
            defaults.removePersistentDomain(forName: domain)
        }
        let library = PhotoLibrary(directory: root)
        let revision = try gumdrop()
        let id = "workshop." + revision.id
        let shelf = WorkshopShelf(root: root)
        _ = try await shelf.perform(["action":"add","recipe":String(decoding:revision.data,as:UTF8.self)],slot:UUID(),library:library)
        let camera = FakeCamera()
        let model = CameraModel(camera: camera, library: library, reviewDuration: .seconds(2),
                                defaults: defaults, isolatedLineup: .beta)
        model.installHandmade(try await shelf.carriedDesigns(), pickingUp: id)
        try #require(model.camera.id == id)
        await model.appear()
        let frame=CIImage(color:CIColor(red:0.35,green:0.35,blue:0.35)).cropped(to:CGRect(x:0,y:0,width:640,height:480))
        await camera.send(frame:frame)
        for _ in 0..<300 {
            if model.lcdImage != nil {break}
            try await Task.sleep(for:.milliseconds(10))
        }
        try #require(model.lcdImage != nil)
        let press=Task {await model.shutter()}
        for _ in 0..<300 {
            if model.status == .reviewing {break}
            try await Task.sleep(for:.milliseconds(10))
        }
        try #require(model.status == .reviewing)
        for _ in 0..<6 {await camera.send(frame:frame);try await Task.sleep(for:.milliseconds(30))}
        model.shutterDown()
        await model.shutterUp()
        await press.value
        await model.disappear()
        let records=try await library.checkedRecords().sorted{$0.capturedAt<$1.capturedAt}
        try #require(records.count==2)
        #expect(records[0].finderLight != nil)
        #expect(records[1].finderLight == records[0].finderLight)
    }

    @Test func squareHandmadePreviewHasEnoughPixelsAfterCrop() throws {
        let recipe = try WorkshopRecipe(json: gumdrop().data)
        let look = WorkshopLook(id: "square", recipe: recipe)
        let edits = look.applyingGate(nil)
        let needed = look.previewEdge(480, edits: edits)
        let raw = try LookRenderer().develop(originalAt: fixture("portrait.dng"), longEdge: needed,
                                             development: .pack(flash: false, light: nil))
        let crop = LookRenderer.apply(edits, to: raw)
        #expect(crop.extent.width == crop.extent.height)
        #expect(crop.extent.width >= 480)
    }
}
