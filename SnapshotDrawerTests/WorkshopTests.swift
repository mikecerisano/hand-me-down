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
        #expect(record.renderRequest.development(for: record.printLook) == .pack(flash:false, light:meter))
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
