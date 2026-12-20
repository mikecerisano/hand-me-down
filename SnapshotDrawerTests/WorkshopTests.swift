import CoreImage
import Foundation
import Testing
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
        #expect(trial.shouldLeaveEditor(slot: slot, after: beforeShare))
        #expect(!trial.shouldLeaveEditor(slot: slot, after: trial.editorFolds))
        trial.hingeChanged(.fullyOpen)
        #expect(!trial.shouldLeaveEditor(slot: slot, after: beforeShare))
        trial.hingeChanged(.closed)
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
