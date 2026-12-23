import CoreImage
import Foundation
import Testing
@testable import SnapshotDrawer

@Suite struct CameraPackTests {
    @Test func returningToACameraKeepsItWarmAndNewWearReplacesIt() {
        var bodies = RecentBodies<Int>(limit: 2)
        bodies["ember w0"] = 1
        bodies["marquee w0"] = 2
        let revisited = bodies["ember w0"]
        #expect(revisited == 1)
        bodies["peel w0"] = 3
        #expect(bodies["marquee w0"] == nil)
        bodies["ember w1"] = 4
        #expect(bodies["ember w0"] == nil)
        #expect(bodies["peel w0"] == 3)
        #expect(bodies["ember w1"] == 4)
        bodies.removeAll()
        #expect(bodies["ember w1"] == nil)
        #expect(bodies["peel w0"] == nil)
    }

    @Test func eachPrototypeHasItsOwnShutter() {
        let clips = PackCamera.allCases.map { $0.spec.shutterSound.clip }
        #expect(Set(clips).count == PackCamera.allCases.count)
        #expect(Set(clips).isDisjoint(with: CameraCatalog.included.map { $0.shutterSound.clip }))
    }

    @MainActor @Test func reprintingChangesThePaperAndKeepsTheOriginalReveal() {
        var seen: [Paper] = []
        var print = PhotoRecord(id: UUID(), capturedAt: .now, cameraID: PackCamera.peel.rawValue,
                                lookID: PackCamera.peel.rawValue, flashFired: false, dateStampOn: false,
                                originalFilename: "sample.heic")
        for camera in PackCamera.allCases {
            print.lookID = camera.rawValue
            let paper = Paper.stock(for: print)
            #expect(!seen.contains(paper))
            seen.append(paper)
            #expect(PrintEntrance(print) == .instant)
            #expect(Paper.stock(for: print.lookID, finish: .taped).taped)
        }
        print.duration = 2
        #expect(PrintEntrance(print) == .printer)
        #expect(!PrintEntrance(print).develops)
    }

    @Test func previewSelectionIsExplicit() {
        #expect(CameraPack.previews(in: ["camera"]).isEmpty)
        #expect(CameraPack.previews(in: ["-cameraPacks"]).isEmpty)
        #expect(CameraPack.previews(in: ["-cameraPacks", "cinema,experimental,oops"]) == [.cinema, .experimental])
        #expect(CameraPack.previews(in: ["-cameraPacks", "all"]) == Set(CameraPack.allCases))
    }

    @MainActor @Test func packsNeverUseUpAFreeFindOrUnlockFromAStalePreference() {
        let name = "pack-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let scope = PackCamera.blockbuster.rawValue
        defaults.set(scope, forKey: "camera")
        defaults.set(Finds.starting + [scope], forKey: "camerasFound")
        let bag = Finds(defaults: defaults, everything: false, packs: [.cinema])
        #expect(bag.cameras.count == Finds.starting.count + 5)
        #expect(!bag.isCarried(PackCamera.spark.rawValue))
        #expect(bag.isCarried(scope))
        #expect(bag.shelve(scope))
        #expect(!bag.isCarried(scope))
        bag.keep(scope)
        #expect(!bag.found.contains(scope))
        #expect(bag.lying(pictures: Finds.picturesEach)?.id == Finds.hidden.first)
        bag.carry(scope)
        #expect(bag.isCarried(scope))

        let without = Finds(defaults: defaults, everything: false)
        #expect(without.cameras.map(\.id) == Finds.starting)
        #expect(without.camera(after: scope, by: 1).id == "pink-compact")
        #expect(Finds(defaults: defaults, everything: true).cameras == CameraCatalog.included)
        let folder = tempDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = CameraModel(camera: FakeCamera(), library: PhotoLibrary(directory: folder), defaults: defaults)
        model.select(scope)
        #expect(model.camera.id == "pink-compact")
    }

    @MainActor @Test(arguments: PackCamera.allCases)
    func packRulersLeaveEarlierPicturesAlone(_ camera: PackCamera) throws {
        let suite = "pack-ruler-\(UUID())"
        let store = try #require(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        let bag = CameraDefaults(defaults: store)
        let id = camera.rawValue
        var edits = Edits()
        edits.warmth = 0.3
        edits.effect = 0.45
        bag.set(edits, for: id)
        let first = try #require(bag.starting(id, with: nil))
        edits.effect = -0.8
        bag.set(edits, for: id)
        let reopened = CameraDefaults(defaults: store)
        #expect(reopened.edits(for: id) == edits)
        #expect(first.effect == 0.45)
        #expect(reopened.settings.count == 1)
    }

    @Test func eachLookRecallsItsOwnRulerOnTheSamePrint() {
        var print = PhotoRecord(id: UUID(), capturedAt: .now, cameraID: "pink-compact", lookID: "pink-compact",
                                flashFired: false, dateStampOn: false, originalFilename: "test.heic")
        var choices = LookChoices()
        var edits = Edits()
        edits.effect = -0.6
        edits.warmth = 0.4
        print.edits = edits
        for camera in PackCamera.allCases {
            choices.select(camera.rawValue, on: &print)
            #expect(print.renderRequest.effect == 0)
            print.edits?.effect = 0.75
        }
        for camera in PackCamera.allCases.reversed() {
            choices.select(camera.rawValue, on: &print)
            #expect(print.renderRequest.effect == 0.75)
            print.edits?.effect = -0.25
        }
        choices.select("disposable", on: &print)
        #expect(print.edits == edits)
        #expect(PackCamera.midnight.lookControl.name == "Red glow")
        #expect(PackCamera.storybook.lookControl.ends.0 == "rich")
        #expect(PackCamera.storybook.lookControl.ends.1 == "muted")
    }

    @MainActor @Test func lockedBagGetsTheSameTuningButNoExtraCameraAccess() throws {
        let appName = "pack-app-\(UUID())", lockName = "pack-locked-\(UUID())"
        let app = try #require(UserDefaults(suiteName: appName))
        let locked = try #require(UserDefaults(suiteName: lockName))
        defer {
            app.removePersistentDomain(forName: appName)
            locked.removePersistentDomain(forName: lockName)
        }
        let bag = Finds(defaults: app, everything: false, packs: [.cinema])
        bag.shelve("disposable")
        let settings = CameraDefaults(defaults: app)
        var tuning = Edits()
        tuning.effect = 1
        settings.set(tuning, for: PackCamera.midnight.rawValue)
        app.set(PackCamera.midnight.rawValue, forKey: "camera")
        let context = CaptureContext.snapshot(from: app)
        let received = try JSONDecoder().decode(CaptureContext.self, from: JSONEncoder().encode(context))
        received.install(in: locked)
        let id = PackCamera.midnight.rawValue
        #expect(CameraDefaults(defaults: locked).edits(for: id)?.effect == 1)
        let free = Finds(defaults: locked, everything: false)
        #expect(!free.isCarried("disposable"))
        #expect(!free.isCarried(id))
        #expect(Finds(defaults: locked, everything: false, packs: [.cinema]).isCarried(id))
        // A handoff from an older build cannot keep a previous session's tuning.
        let old = try JSONDecoder().decode(CaptureContext.self, from: Data("{}".utf8))
        old.install(in: locked)
        #expect(CameraDefaults(defaults: locked).edits(for: id) == nil)
        #expect(Finds(defaults: locked, everything: false).isCarried("disposable"))
    }

    @MainActor @Test func aSlowLaunchUpdateCannotReplaceTheBagAtLockTime() async throws {
        let (entered, started) = AsyncStream<Void>.makeStream()
        let (wait, release) = AsyncStream<Void>.makeStream()
        defer { started.finish(); release.finish() }
        var received: [String] = []
        let queue = CaptureHandoff { context in
            received.append(context.camera ?? "")
            if received.count == 1 {
                started.yield(())
                for await _ in wait { break }
                throw FakeCaptureError()
            }
        }
        let work = queue.submit(CaptureContext(camera: "instant", still: Data([1])))
        for await _ in entered { break }
        queue.submit(CaptureContext(camera: "disposable"))
        queue.submit(CaptureContext(camera: PackCamera.sitter.rawValue))
        release.finish()
        await work.value
        #expect(received == ["instant", PackCamera.sitter.rawValue])
        await queue.submit(CaptureContext(camera: "pink-compact")).value
        #expect(received.last == "pink-compact")
    }

    @MainActor @Test func handoffRetriesWithoutArtworkAndClearsTheOldExtensionPreview() async throws {
        let name = "pack-retry-\(UUID())"
        let store = try #require(UserDefaults(suiteName: name))
        defer { store.removePersistentDomain(forName: name) }
        let id = PackCamera.peel.rawValue
        store.set(PackCamera.midnight.rawValue, forKey: "camera")
        let preview = Data([1, 2])
        var context = CaptureContext.snapshot(from: store, inHand: id)
        context.still = preview
        context.tuning = Data([3, 4])
        context.shelved = ["instant"]
        store.set(preview, forKey: "body-\(id)")
        store.set(["silver-brick"], forKey: "camerasFound")
        var attempts = 0
        let queue = CaptureHandoff { next in
            attempts += 1
            if next.still != nil { throw FakeCaptureError() }
            next.install(in: store)
        }
        await queue.submit(context).value
        #expect(attempts == 2)
        #expect(store.string(forKey: "camera") == id)
        #expect(store.data(forKey: "body-\(id)") == nil)
        #expect(store.stringArray(forKey: "camerasFound") == nil)
        #expect(store.data(forKey: CaptureContext.tuningKey) == context.tuning)
        #expect(store.stringArray(forKey: CaptureContext.shelfKey) == ["instant"])
    }

    @MainActor @Test func lateHandoffCannotOverrideAPressOrAnExplicitCameraChoice() async throws {
        let folder = tempDirectory()
        let name = "pack-delay-\(UUID())"
        let store = try #require(UserDefaults(suiteName: name))
        defer {
            store.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: folder)
        }
        let library = PhotoLibrary(directory: folder)
        let model = CameraModel(camera: FakeCamera(), library: library, defaults: store)
        var reply = CaptureContext()
        reply.camera = "instant"
        await model.appear()
        model.shutterDown()
        #expect(!model.acceptLateHandoff(reply))
        #expect(model.camera.id == "pink-compact")
        await model.disappear()
        let second = CameraModel(camera: FakeCamera(), library: library, defaults: store)
        second.beganCameraSwipe()
        #expect(!second.acceptLateHandoff(reply))
        second.select("disposable")
        #expect(!second.acceptLateHandoff(reply))
        #expect(store.string(forKey: "camera") == "disposable")
        let idle = CameraModel(camera: FakeCamera(), library: library, defaults: store)
        #expect(idle.acceptLateHandoff(reply))
        #expect(idle.camera.id == "instant")
    }

    @MainActor @Test(.serialized, arguments: PackCamera.allCases)
    func betaCaptureRemainsPrintableWithoutUnlockingTheCamera(_ camera: PackCamera) async throws {
        let folder = tempDirectory()
        let name = "pack-transition-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer {
            defaults.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: folder)
        }
        let id = camera.rawValue
        var settings = Edits()
        settings.effect = 0.4
        CameraDefaults(defaults: defaults).set(settings, for: id)
        let hardware = FakeCamera()
        await hardware.set(raw: false)
        let beta = CameraModel(camera: hardware, library: PhotoLibrary(directory: folder), reviewDuration: .zero,
                               defaults: defaults, isolatedLineup: .beta)
        beta.select(id)
        #expect(beta.camera.id == id)
        await beta.appear()
        await beta.shutter()
        #expect(beta.lcdImage != nil)
        await beta.disappear()

        let reopened = PhotoLibrary(directory: folder)
        let standard = CameraModel(camera: FakeCamera(), library: reopened, defaults: defaults)
        standard.select(id)
        #expect(standard.camera.id == "pink-compact")
        let records = try await reopened.checkedRecords()
        #expect(records.count == 1)
        let print = try #require(records.first)
        #expect(print.cameraID == id && print.lookID == id)
        #expect(print.renderRequest.effect == 0.4)
        #expect(ScrapbookModel.looks(for: print).contains(camera.spec))
        #expect(LookRegistry.look(id: id).id == id)
        let original = await reopened.originalURL(for: print)
        let source = try Data(contentsOf: fixture("scene.heic"))
        #expect(try Data(contentsOf: original) == source)
    }

    @Test func editedPackPrintReopensAndExportsWithItsAppliedGate() async throws {
        let folder = tempDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = PhotoLibrary(directory: folder)
        let bytes = try Data(contentsOf: fixture("scene.heic"))
        let shot = try await library.add(original: bytes, fileExtension: "heic", capturedAt: .now,
                                         cameraID: PackCamera.midnight.rawValue, flashFired: false, dateStampOn: false)
        var edited = shot
        edited.lookID = PackCamera.blockbuster.rawValue
        var edits = Edits()
        edits.effect = 0.75
        edited.edits = edits
        try await library.update(edited, from: shot)
        let reopened = PhotoLibrary(directory: folder)
        let records = await reopened.all()
        let print = try #require(records.first { $0.id == shot.id })
        #expect(print.cameraID == shot.cameraID)
        #expect(print.lookID == edited.lookID)
        #expect(print.renderRequest.effect == 0.75)
        #expect(print.renderRequest.balanceBacklight)
        let printer = PhotoStripPrinter(library: reopened)
        let jpeg = try await printer.individual(print)
        let image = try #require(CIImage(data: jpeg))
        #expect(abs(image.extent.width / image.extent.height - 2.39) < 0.005)
        let square = try await reopened.add(original: bytes, fileExtension: "heic", capturedAt: .now,
                                            cameraID: PackCamera.peel.rawValue, flashFired: false, dateStampOn: false)
        let selection = try #require(PhotoStripSelection.group([print, square]).first)
        let strip = try await printer.make(selection)
        // A 932-point square and a 2.39 frame, plus paper margins, gap and footer.
        #expect((1496...1498).contains(strip.preview.height))
        let original = await reopened.originalURL(for: print)
        #expect(try Data(contentsOf: original) == bytes)
    }

    @Test func firstDragStartsInTheWideGateAndPreservesLightAdjustments() {
        var record = PhotoRecord(id: UUID(), capturedAt: Date(), cameraID: "pink-compact",
                                 lookID: "cinema-blockbuster", flashFired: false, dateStampOn: false,
                                 originalFilename: "fixture.heic")
        let picture = CGSize(width: 1920, height: 1440)
        let before = record
        let starting = record.framingEdits
        #expect(starting.hasRoomToMove(in: picture))
        let next = starting.gestured(pinch: 1, drag: CGSize(width: 0, height: 20),
                                     shown: CGSize(width: 478, height: 200), picture: picture)
        #expect(next.centreY < 0.5)
        var relit = Edits()
        relit.brightness = 0.25
        record.edits = relit
        record.applyEdits(next, from: before)
        #expect(record.edits?.aspect == 2.39)
        #expect(record.edits?.brightness == 0.25)
        #expect(record.edits?.centreY == next.centreY)
    }

    @Test(arguments: [320, 960, 3000])
    func horizontalFlareScalesWithThePicture(_ width: Int) {
        let w = CGFloat(width)
        let background = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: w, height: 96))
        let side = (w / 80).rounded()
        let bulb = CGRect(x: (w - side) / 2, y: 48 - side / 2, width: side, height: side)
        let light = CIImage(color: .white).cropped(to: bulb).composited(over: background)
        func blue(_ strength: CGFloat) -> Int {
            Pixels(PackLook.streaks(light, strength: strength)).rgb(width / 2 + width / 16, 48).b
        }
        let normal = blue(1)
        #expect(blue(0) == 0)
        #expect(normal > 60)
        #expect(normal < 110)
        #expect(blue(2) > normal + 35)
        let tail = Pixels(PackLook.streaks(light)).rgb(width / 2 + width / 8, 48).b
        #expect(tail > 0)
        #expect(tail < normal / 2)
    }

    @Test(arguments: [PackCamera.spark, .peel, .attic])
    func flashOpensShadowsWithoutBleachingWarmHighlights(_ camera: PackCamera) {
        let look = PackLook(camera: camera)
        func sample(_ value: CGFloat, flash: Bool) -> (r: Double, g: Double, b: Double) {
            let colour = CIColor(red: value, green: value * 0.82, blue: value * 0.70)
            let field = CIImage(color: colour).cropped(to: CGRect(x: 0, y: 0, width: 320, height: 240))
            let image = look.treatment(field, RenderRequest(flashFired: flash, seed: 42))
            return Pixels(image).mean(xRange: 130..<190, yRange: 90..<150)
        }
        let dark = sample(0.25, flash: false)
        let lit = sample(0.25, flash: true)
        #expect(lit.g > dark.g + 8)
        let skin = sample(0.88, flash: true)
        #expect(skin.r > skin.g + 8)
        #expect(skin.g > skin.b + 5)
        #expect(sample(0.98, flash: true).g > skin.g + 5)
    }

    @Test func ripcordGrainIsVisibleInMoviesAndStillPreservesMidtones() {
        let look = PackLook(camera: .grindhouse)
        func contrast(movie: Bool, effect: Double) -> Double {
            let width: CGFloat = movie ? 960 : look.workingLongEdge
            let source = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5))
                .cropped(to: CGRect(x: 0, y: 0, width: width, height: 240))
            let request = RenderRequest(flashFired: false, seed: 31, isLive: movie,
                                        effect: effect, movieFrame: movie ? 1 : nil)
            let sample = look.treatment(source, request)
                .cropped(to: CGRect(x: width / 2 - 80, y: 40, width: 160, height: 160))
            let bytes = Pixels(sample).bytes
            let values = stride(from: 1, to: bytes.count, by: 4).map { Double(bytes[$0]) }
            let mean = values.reduce(0, +) / Double(values.count)
            let variance = values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(values.count)
            return sqrt(variance)
        }
        for movie in [false, true] {
            let normal = contrast(movie: movie, effect: 0)
            #expect(contrast(movie: movie, effect: -1) < 1)
            #expect(normal > 5)
            #expect(normal < 24)
            #expect(contrast(movie: movie, effect: 1) > normal + 2)
        }
    }

    @Test func redReturnKeepsTheColdPrintOutsideTheLamp() {
        let rect = CGRect(x: 0, y: 0, width: 640, height: 180)
        let dusk = CIImage(color: CIColor(red: 0.10, green: 0.20, blue: 0.4)).cropped(to: rect)
        let lamp = CIImage(color: .white).cropped(to: CGRect(x: 312, y: 82, width: 16, height: 16))
        let scene = lamp.composited(over: dusk)
        let print = Stage.apply(cube: PackColour.table(for: .midnight), to: scene)
        let plain = Pixels(print)
        let lit = Pixels(PackLook.scatter(scene, strength: 1, halation: true, over: print))
        #expect(lit.rgb(329, 90).r > plain.rgb(329, 90).r + 24)
        #expect(lit.rgb(320, 90).g == plain.rgb(320, 90).g)
        #expect(lit.rgb(360, 90).r == plain.rgb(360, 90).r)
        #expect(Pixels(PackLook.scatter(scene, strength: 0, halation: true, over: print)).bytes == plain.bytes)
    }

    @Test(arguments: PackCamera.allCases)
    func packStopsProduceThreeDifferentPrints(_ camera: PackCamera) {
        // Include shaded foliage, a point light and a sharp edge near the
        // corner. Peel and Attic intentionally leave the centre alone.
        let colour = CIColor(red: 0.16, green: 0.38, blue: 0.12)
        let wall = CIImage(color: colour).cropped(to: CGRect(x: 0, y: 0, width: 320, height: 240))
        let bulb = CIImage(color: .white).cropped(to: CGRect(x: 158, y: 118, width: 4, height: 4))
        let corner = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 58, height: 52))
        let source = corner.composited(over: bulb.composited(over: wall))
        let look = PackLook(camera: camera)
        func sample(_ effect: Double) -> [UInt8] {
            let request = RenderRequest(flashFired: false, dateStamp: nil, seed: 123, effect: effect)
            return Pixels(LookRenderer.treated(source, look, request)).bytes
        }
        let stops = Set([-1.0, 0, 1].map(sample))
        #expect(stops.count == 3)
    }

    @Test func sitterLiftsTheShadedSubjectAndLeavesTheWindowAlone() {
        let face = CIImage(color: CIColor(red: 0.30, green: 0.19, blue: 0.14))
            .cropped(to: CGRect(x: 0, y: 0, width: 80, height: 80))
        let window = CIImage(color: CIColor(red: 0.85, green: 0.88, blue: 0.91))
            .cropped(to: CGRect(x: 80, y: 0, width: 80, height: 80))
        let source = face.composited(over: window)
        let stops = [-1.0, 0, 0.5, 1].map { value in
            let request = RenderRequest(flashFired: false, dateStamp: nil, seed: 124, effect: value)
            return Pixels(LookRenderer.treated(source, PackLook(camera: .sitter), request))
        }
        let shadows = stops.map { $0.brightness(aroundX: 40, y: 40) }
        let highlights = stops.map { $0.brightness(aroundX: 120, y: 40) }
        for i in 1..<stops.count {
            #expect(shadows[i] > shadows[i - 1] + 5)
            #expect(abs(highlights[i] - highlights[0]) < 1)
        }
    }

    @Test func emberChangesFoliageWithoutShiftingSkyOrSkin() {
        let sky = CIImage(color: CIColor(red: 0.15, green: 0.44, blue: 0.82))
            .cropped(to: CGRect(x: 0, y: 0, width: 160, height: 120))
        let tree = CIImage(color: CIColor(red: 0.18, green: 0.48, blue: 0.12))
            .cropped(to: CGRect(x: 0, y: 0, width: 50, height: 120))
        let face = CIImage(color: CIColor(red: 0.7, green: 0.44, blue: 0.31))
            .cropped(to: CGRect(x: 110, y: 0, width: 50, height: 120))
        let source = face.composited(over: tree.composited(over: sky))
        func sample(_ value: Double) -> Pixels {
            let request = RenderRequest(flashFired: false, dateStamp: nil, seed: 57, effect: value)
            return Pixels(LookRenderer.treated(source, PackLook(camera: .ember), request))
        }
        let green = sample(-1), red = sample(1)
        #expect(red.rgb(25, 60).r > green.rgb(25, 60).r + 60)
        #expect(red.rgb(25, 60).g < green.rgb(25, 60).g - 40)
        for x in [80, 135] {
            #expect(red.crop(x: x, y: 60, size: 10) == green.crop(x: x, y: 60, size: 10))
        }
    }

    @MainActor @Test(arguments: [true, false])
    func resetKeepsTheRestoredLookOnTheMatOnlyForThisPrint(afterComparison: Bool) {
        let applied = PackCamera.ember.rawValue
        var print = PhotoRecord(id: UUID(), capturedAt: .now, cameraID: "instant", lookID: applied,
                                flashFired: false, dateStampOn: false, originalFilename: "one.heic")
        print.edits = Edits()
        print.edits?.effect = 0.7
        print.finish = "taped"
        var choices = LookChoices()
        if afterComparison { choices.select("pink-compact", on: &print) }
        choices.reset(&print)
        #expect(print.lookID == "instant")
        #expect(print.edits == nil)
        #expect(print.finish == nil)
        #expect(choices.startingLook(on: print) == applied)
        #expect(ScrapbookModel.looks(for: print, choices: choices).contains { $0.id == applied })
        choices.select(applied, on: &print)
        #expect(print.renderRequest.effect == 0)
        var other = PhotoRecord(id: UUID(), capturedAt: .now, cameraID: "instant", lookID: "instant",
                                flashFired: false, dateStampOn: false, originalFilename: "two.heic")
        choices.reset(&other)
        #expect(choices.startingLook(on: other) == "instant")
    }

    @MainActor @Test func theBenchOffersOnlyWhatIsInTheBagInItsOrderAndThePrintsOwn() {
        let bag = ["toy", "pink-compact"].map { CameraCatalog.camera(id: $0) }
        #expect(bag.map(\.id) == ["toy", "pink-compact"])
        var print = PhotoRecord(id: UUID(), capturedAt: .now, cameraID: "pink-compact", lookID: "pink-compact",
                                flashFired: false, dateStampOn: false, originalFilename: "one.heic")
        #expect(ScrapbookModel.looks(for: print, bag: bag).map(\.id) == ["toy", "pink-compact"])
        // Its own camera has been left on the shelf since: still there to go back to.
        print = PhotoRecord(id: UUID(), capturedAt: .now, cameraID: "instant", lookID: "instant",
                            flashFired: false, dateStampOn: false, originalFilename: "two.heic")
        #expect(ScrapbookModel.looks(for: print, bag: bag).map(\.id) == ["instant", "toy", "pink-compact"])
        var choices = LookChoices()
        choices.select("toy", on: &print)
        #expect(ScrapbookModel.looks(for: print, choices: choices, bag: bag).map(\.id) == ["instant", "toy", "pink-compact"])
    }

    @MainActor @Test func aRestoredPrintKeepsItsOriginalAndAppliedPackLooks() throws {
        var record = PhotoRecord(id: UUID(), capturedAt: Date(), cameraID: "cinema-midnight",
                                 lookID: "cinema-blockbuster", flashFired: false, dateStampOn: false,
                                 originalFilename: "fixture.heic")
        var edits = Edits()
        edits.aspect = 1
        record.edits = edits
        let restored = try JSONDecoder().decode(PhotoRecord.self, from: JSONEncoder().encode(record))
        let options = ScrapbookModel.looks(for: restored).map(\.id)
        #expect(options.contains("cinema-midnight"))
        #expect(options.contains("cinema-blockbuster"))
        #expect(LookRegistry.look(id: restored.lookID).id == restored.lookID)
        #expect(restored.renderRequest.keepsShape)

        var comparing = restored
        var choices = LookChoices()
        choices.select("pink-compact", on: &comparing)
        #expect(choices.startingLook(on: comparing) == restored.lookID)
        #expect(ScrapbookModel.looks(for: comparing, choices: choices).contains { $0.id == restored.lookID })
        choices.select(restored.lookID, on: &comparing)
        #expect(comparing == restored)
        let other = PhotoRecord(id: UUID(), capturedAt: .now, cameraID: "pink-compact", lookID: "pink-compact",
                                flashFired: false, dateStampOn: false, originalFilename: "second.heic")
        #expect(choices.startingLook(on: other) == nil)
    }

    @Test(arguments: PackCamera.allCases)
    func finderMatchesPrintAndExplicitCropsWin(_ camera: PackCamera) {
        let look = PackLook(camera: camera)
        let frame = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 960, height: 720))
        var request = RenderRequest(flashFired: false, dateStamp: nil, seed: 17)
        let size = look.frame(frame, request).extent.size
        #expect(abs(size.width / size.height - camera.aspect) < 0.004)
        request.movieFrame = 9
        let movie = look.frame(frame, request).extent
        #expect(Int(movie.width).isMultiple(of: 2) && Int(movie.height).isMultiple(of: 2))
        request.movieFrame = nil
        request.keepsShape = true
        #expect(look.frame(frame, request).extent == frame.extent)
    }

    @MainActor @Test(arguments: PackCamera.allCases)
    func cameraLetteringFitsItsMount(_ camera: PackCamera) {
        for width: CGFloat in [120, 145, 222] {
            let plan = PackBodyDesign(camera, width: width)
            let names = PackHardware(plan).legends.filter { $0.lettering != nil }
            #expect(!names.isEmpty)
            for mark in names {
                let box = mark.letterOutline().cgPath.boundingBoxOfPath
                #expect(!box.isEmpty)
                #expect(abs(box.midX) < 0.01 && abs(box.midY) < 0.01)
                #expect(box.width <= mark.width + 0.01 && box.height <= mark.size + 0.01)
                let placed = box.offsetBy(dx: mark.centre.x, dy: mark.centre.y)
                #expect(!placed.intersects(plan.bezel) && !placed.intersects(plan.counter))
                #expect(!plan.keys.contains { $0.intersects(placed) })
            }
        }
    }

    @MainActor @Test(arguments: PackCamera.allCases)
    func physicalControlsClearTheMonitorAndShutter(_ camera: PackCamera) {
        #expect(camera.spec.hasFlash)
        let count = 3 + (camera.pack == .cinema ? 0 : 1) + (camera.spec.hasDateStamp ? 1 : 0)
        for width: CGFloat in [120, 133, 134, 135, 145, 160, 176, 200, 217] {
            let layout = PackBodyDesign(camera, width: width)
            let hardware = PackHardware(layout)
            let named = hardware.pieces.map(\.name).filter { !$0.isEmpty }
            #expect(Set(named).count == named.count)
            #expect(named.contains("shutter"))
            #expect(named.contains("FLASH"))
            #expect(layout.keyNames.contains(.flash) != (layout.track != nil))
            #expect(!hardware.legends.contains { $0.text == "+" || $0.text == "−" })
            #expect(layout.keyNames.count == count && layout.keys.count == count)
            #expect(layout.keyNames.allSatisfy { named.contains($0.rawValue) })
            #expect(hardware.pieces.allSatisfy { !$0.frame.isEmpty })
            #expect((layout.track != nil) == (camera.pack == .cinema))
            if let track = layout.track {
                #expect(!track.intersects(layout.bezel))
                #expect(track.minX > 3 && track.maxX < width - 3 && track.maxY < 93)
                let travel = layout.flashTravel
                #expect(travel > 0)
                for on in [false, true] {
                    let slider = Control.SlideSwitch(isOn: on, travel: travel)
                    #expect(slider.position(offset: -3 * travel) == -travel)
                    #expect(slider.position(offset: 3 * travel) == travel)
                    #expect((slider.position(offset: -slider.position * 0.8) > 0) == on)
                    let tab = layout.flashTab(on: on) ?? .zero
                    #expect(tab.x == track.midX + slider.position)
                    #expect(track.insetBy(dx: PackBodyDesign.tabWidth / 2, dy: 0).contains(tab))
                }
            }
            #expect(abs(layout.lcd.width / layout.lcd.height - camera.aspect) < 0.001)
            #expect(layout.bezel.minX > 0 && layout.bezel.minY >= 3 && layout.bezel.maxY < 96)
            // Match Body3D's minimum 44-point target on a 320-point-high phone.
            let shutter = CGRect(x: layout.shutter.x - layout.radius, y: layout.shutter.y - layout.radius,
                                 width: layout.radius * 2, height: layout.radius * 2)
            var controls = layout.keys + [shutter]
            if let track = layout.track { controls.append(track.insetBy(dx: -3, dy: -4)) }
            let minimum = 44.0 / 3.2
            let targets = controls.map {
                $0.insetBy(dx: min(0, ($0.width - minimum) / 2), dy: min(0, ($0.height - minimum) / 2))
            }
            let bounds = CGRect(x: 0, y: 0, width: width, height: 100)
            for (index, key) in targets.enumerated() {
                #expect(bounds.contains(key))
                #expect(!key.intersects(layout.bezel) && !key.intersects(layout.counter))
                #expect(!targets.dropFirst(index + 1).contains { $0.intersects(key) })
            }
            let hole = Eyepiece.glassFrame(cutout: nil, unit: 1)
            let finder = Finder(hole: hole, window: layout.eyeWindow)
            #expect(!layout.bezel.intersects(finder.housing))
            #expect(!hardware.pieces.contains { $0.lift + $0.height > 0.68 && $0.frame.intersects(finder.housing) })
            for mark in hardware.legends {
                let box = CGRect(x: mark.centre.x - mark.width / 2, y: mark.centre.y - mark.size / 2,
                                 width: mark.width, height: mark.size)
                #expect(!box.intersects(layout.lcd) && !box.intersects(finder.housing))
            }
            if hardware.axle != nil {
                let start = hardware.poses(flashOn: false, count: 0)["index"]
                #expect(start != hardware.poses(flashOn: false, count: 1)["index"])
                #expect(start == hardware.poses(flashOn: false, count: 12)["index"])
            }
        }
    }

    @Test func aHeadlightStreaksAcrossTheFrameButAWindowDoesNot() {
        let frame = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 320, height: 160))
        func lit(_ rect: CGRect) -> Pixels {
            let light = CIImage(color: .white).cropped(to: rect).composited(over: frame)
            return Pixels(PackLook.streaks(light))
        }
        let lamp = lit(CGRect(x: 158, y: 78, width: 4, height: 4))
        let blue = lamp.rgb(178, 80)
        #expect(blue.b > blue.g && blue.g > blue.r)
        #expect(lamp.rgb(160, 98).b < 3)
        let window = lit(CGRect(x: 100, y: 40, width: 120, height: 80))
        let sky = lit(CGRect(x: 0, y: 80, width: 320, height: 80))
        // Check the corners too. An axis-only detector misses the interior
        // of a window there and mistakes the corner for a separate light.
        for neutral in [window, sky] {
            let tint = stride(from: 0, to: neutral.bytes.count, by: 4).map { i in
                Int(neutral.bytes[i + 2]) - Int(neutral.bytes[i])
            }
            #expect((tint.max() ?? 0) < 3)
        }
    }

    @Test func redReturnAndNeutralDiffusionStayDistinct() {
        let dark = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 640, height: 160))
        let edge = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 320, height: 160))
        let scene = edge.composited(over: dark)
        let rim = Pixels(PackLook.scatter(scene, strength: 1, halation: true))
        let mist = Pixels(PackLook.scatter(scene, strength: 1, halation: false))
        let warm = rim.rgb(321, 80), neutral = mist.rgb(321, 80)
        #expect(warm.r > warm.g + 30 && warm.b < 3)
        #expect(neutral.b > 15 && abs(neutral.b - neutral.r) < 3)
        #expect(mist.rgb(330, 80).b > rim.rgb(330, 80).r)
        #expect(rim.rgb(310, 80).b == 255)
    }

    @Test func printDensityHasSmoothOrderedShadowsAndHighlights() {
        for (negative, paper): (Float, Float) in [(1.35, 1.2), (2.55, 2.1), (3.5, 2.95)] {
            let steps = (0...100).map { PackColour.printValue(Float($0) / 100, negative: negative, paper: paper) }
            #expect(abs(steps[0]) < 0.0001)
            #expect(abs(steps[50] - 0.5) < 0.0001)
            #expect(abs(steps[100] - 1) < 0.0001)
            #expect(zip(steps, steps.dropFirst()).allSatisfy { $0 < $1 })
        }
    }
}

private extension PackCamera {
    /// A compact line of bright strokes on a middle-grey screen, like backlit type.
    static func monitor(width: CGFloat, white: CGFloat, grey: CGFloat) -> CIImage {
        let frame = CGRect(x: 0, y: 0, width: width, height: width * 0.75)
        var scene = CIImage(color: CIColor(red: grey, green: grey, blue: grey)).cropped(to: frame)
        for i in -2...2 {
            let rect = CGRect(x: width * (0.499 + 0.005 * CGFloat(i)), y: frame.midY - width * 0.005,
                              width: width * 0.002, height: width * 0.01).integral
            scene = CIImage(color: CIColor(red: white, green: white, blue: white)).cropped(to: rect).composited(over: scene)
        }
        return scene
    }
}

extension CameraPackTests {
    @Test func meterTracksMidtonesAndRejectsADifferentScene() throws {
        func reading(_ value: CGFloat) throws -> FinderLight {
            let colour = CIColor(red: value, green: value, blue: value)
            return try #require(FinderLight.measure(CIImage(color: colour).cropped(to: CGRect(x: 0, y: 0, width: 800, height: 600))))
        }
        let display = try reading(0.32), sensor = try reading(0.42)
        let power = display.power(matching: sensor)
        #expect(abs(pow(0.42, Double(power)) - 0.32) < 0.01)
        #expect(display.power(matching: display) == 1)
        let different = try reading(0.86)
        #expect(display.power(matching: different) == 1)
        #expect(display.power(matching: FinderLight(levels: [])) == 1)
        let window = FinderLight(levels: [30, 60, 90, 120, 180])
        let clipped = FinderLight(levels: [45, 78, 110, 140, 255])
        #expect(window.power(matching: clipped) > 1.05)
        #expect(window.power(matching: FinderLight(levels: [45, 78, 170, 190, 255])) == 1)
        for camera in PackCamera.allCases {
            var req = RenderRequest(flashFired: false, seed: 12, finderLight: display)
            let mode = req.development(for: camera.spec.look)
            #expect(mode == .pack(flash: false, light: display))
            #expect(mode.forSource(fixture("scene.heic")) == mode)
            #expect(mode.forSource(fixture("portrait.dng")) == mode)
            #expect(req.development(for: PinkCompactLook()) == .standard)
            req.flashFired = true
            let flashed = req.development(for: camera.spec.look)
            #expect(flashed == .pack(flash: true, light: nil))
            #expect(flashed.forSource(fixture("scene.heic")) == .standard)
            #expect(flashed.forSource(fixture("portrait.dng")) == flashed)
        }
    }

    @MainActor @Test func savedRawRemembersOnlyTheCurrentFindersBrightness() async throws {
        let folder = tempDirectory(), name = "meter-\(UUID())"
        let store = try #require(UserDefaults(suiteName: name))
        defer {
            store.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: folder)
        }
        let hardware = FakeCamera()
        let model = CameraModel(camera: hardware, library: PhotoLibrary(directory: folder), reviewDuration: .zero,
                                defaults: store, isolatedLineup: .beta)
        let id = PackCamera.blockbuster.rawValue
        model.select(id)
        await model.appear()
        let grey = CIImage(color: CIColor(red: 0.35, green: 0.35, blue: 0.35))
            .cropped(to: CGRect(x: 0, y: 0, width: 800, height: 600))
        await hardware.send(frame: grey)
        for _ in 0..<500 where model.lcdImage == nil { try await Task.sleep(for: .milliseconds(10)) }
        try #require(model.lcdImage != nil)
        await model.shutter()
        model.select(PackCamera.storybook.rawValue)
        await model.shutter()
        await model.disappear()
        let reopened = PhotoLibrary(directory: folder)
        let records = try await reopened.checkedRecords()
        let saved = try #require(records.first { $0.cameraID == id })
        let light = try #require(saved.renderRequest.finderLight)
        #expect(light == FinderLight.forCapture(grey))
        #expect(records.count == 2)
        #expect(records.first { $0.cameraID != id }?.finderLight?.levels == [], "the last finder's reading is not this one's")
        let original = await reopened.originalURL(for: saved)
        #expect(try Data(contentsOf: original) == Data(contentsOf: fixture("portrait.dng")))
    }

    @Test(arguments: PackCamera.allCases)
    func reviewMatchesFinderOnTheSameMidtones(_ camera: PackCamera) throws {
        let scene = CIImage(color: CIColor(red: 0.42, green: 0.34, blue: 0.31))
            .cropped(to: CGRect(x: 0, y: 0, width: 800, height: 600))
        let request = RenderRequest(flashFired: false, seed: 32, balanceBacklight: true)
        let renderer = LookRenderer()
        func screen(live: Bool) -> Pixels {
            Pixels(renderer.preview(frame: scene, look: camera.spec.look, lcdSize: scene.extent.size,
                                    request: request, live: live))
        }
        let live = screen(live: true), review = screen(live: false)
        #expect(live.crop(x: 336, y: 100, size: 96) == review.crop(x: 336, y: 100, size: 96))
    }

    @Test func finderMatchPrecedesEditsAndNeverCorrectsAFlash() throws {
        let frame = CGRect(x: 0, y: 0, width: 320, height: 240)
        func grey(_ v: CGFloat) -> CIImage {
            CIImage(color: CIColor(red: v, green: v, blue: v)).cropped(to: frame)
        }
        let reading = try #require(FinderLight.measure(grey(0.32)))
        let sensor = grey(0.42)
        var edits = Edits()
        edits.brightness = 0.7
        for flash in [true, false] {
            let mode = LookRenderer.Development.pack(flash: flash, light: reading)
            let adjusted = LookRenderer.apply(edits, to: mode.matchingFinder(sensor))
            let expected = LookRenderer.apply(edits, to: flash ? sensor : grey(0.32))
            #expect(abs(Pixels(adjusted).rgb(160, 120).g - Pixels(expected).rgb(160, 120).g) < 3)
        }
    }

    @Test func marqueeKeepsThinLightsAfterDevelopment() {
        func flare(_ edge: CGFloat, _ white: CGFloat, _ grey: CGFloat) -> Double {
            let scene = PackCamera.monitor(width: edge, white: white, grey: grey)
            let lit = PackLook.streaks(scene)
            let pixels = Pixels(LookRenderer.resize(lit, longEdge: 640))
            var strongest = 0.0
            for y in 235...245 {
                let row = pixels.mean(xRange: 352..<365, yRange: y..<(y + 1))
                strongest = max(strongest, row.b - row.r)
            }
            return strongest
        }
        let live = flare(800, 0.96, 0.29)
        let review = flare(800, 0.83, 0.42)
        let drawer = flare(1800, 0.83, 0.42)
        let export = flare(3000, 0.83, 0.42)
        #expect(live > 15)
        for value in [review, drawer, export] {
            #expect(value > live * 0.55 && value < live * 1.55)
        }
        #expect(flare(800, 0.59, 0.31) < 1)
    }
}
