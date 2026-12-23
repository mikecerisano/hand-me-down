import Foundation
import SwiftUI
import Testing
@testable import SnapshotDrawer

@MainActor @Suite struct CameraBagTests {
    private func defaults() -> UserDefaults { UserDefaults(suiteName: "bag-\(UUID().uuidString)")! }

    @Test func lockedSwipeSurvivesAnotherQuickLaunchAndUnlock() async throws {
        let folder = tempDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = PhotoLibrary(directory: folder)
        for lineup in [CameraLineup.standard, .beta] {
            let store = defaults()
            let app = CameraModel(camera: FakeCamera(), library: library, defaults: store, isolatedLineup: lineup)
            app.select("disposable")
            let locked = CameraModel(camera: FakeCamera(), library: library, defaults: defaults(), isolatedLineup: lineup)
            #expect(locked.acceptLateHandoff(app.finds.handoff()))
            #expect(locked.camera.id == "disposable")
            let choice = lineup == .beta ? PackCamera.midnight.rawValue : "instant"
            locked.select(choice)
            await locked.appear()
            await locked.shutter()
            await locked.disappear()
            let sent = locked.finds.handoff(lockedPick: .now).fittingIntentBudget()
            let data = try JSONEncoder().encode(sent)
            let reply = try JSONDecoder().decode(CaptureContext.self, from: data)
            let again = Finds(defaults: defaults(), lineup: lineup)
            again.install(reply)
            #expect(again.lastCamera.id == choice)
            app.restoreLockedPick(reply, ifUnchangedSince: app.interaction)
            #expect(app.camera.id == choice)
            #expect(Finds(defaults: store, lineup: lineup).lastCamera.id == choice)
            #expect(app.finds.handoff().pickedWhileLocked == nil)
            app.select("pink-compact")
            app.restoreLockedPick(reply, ifUnchangedSince: app.interaction)
            #expect(app.camera.id == "pink-compact")
        }
    }

    @Test func theDateStampSwitchReachesTheLockScreen() throws {
        let app = defaults()
        #expect(CaptureContext.snapshot(from: app).dateStampOn == nil, "never moved, so the Lock Screen keeps its own default")
        app.set(false, forKey: UserDefaults.dateStampKey)
        let sent = CaptureContext.snapshot(from: app).fittingIntentBudget()
        let locked = defaults()
        try JSONDecoder().decode(CaptureContext.self, from: JSONEncoder().encode(sent)).install(in: locked)
        #expect(locked.object(forKey: UserDefaults.dateStampKey) as? Bool == false)
    }

    /// The switch went to the Lock Screen and never came back.
    @Test func theDateStampSwitchComesBackFromTheLockScreen() async throws {
        let library = PhotoLibrary(directory: tempDirectory()), store = defaults()
        let app = CameraModel(camera: FakeCamera(), library: library, defaults: store)
        app.select("disposable")
        let there = defaults()
        let locked = Finds(defaults: there, lineup: .standard)
        locked.install(app.finds.handoff())
        locked.pickedUp(CameraCatalog.camera(id: "instant"))
        _ = locked.handoff(lockedPick: .now)
        // Moved after a swipe. The second handoff takes the place of the first, and must carry both.
        there.set(false, forKey: UserDefaults.dateStampKey)
        let sent = locked.handoff(lockedStamp: .now)
        #expect(sent.pickedWhileLocked != nil && sent.dateStampMoved != nil)
        let reply = try JSONDecoder().decode(CaptureContext.self, from: JSONEncoder().encode(sent.fittingIntentBudget()))
        app.restoreLockedPick(reply, ifUnchangedSince: app.interaction)
        #expect(app.camera.id == "instant" && !app.dateStampOn)
        #expect(!store.dateStampOn)
        #expect(app.finds.handoff().dateStampMoved == nil)
        // A newer choice in the app stands, however late the old word arrives.
        app.dateStampOn = true
        app.restoreLockedPick(reply, ifUnchangedSince: app.interaction)
        #expect(app.dateStampOn)
    }

    @Test func aRestoredDateStampIsTakenUpWithoutCountingAsAMove() {
        let store = defaults()
        let app = CameraModel(camera: FakeCamera(), library: PhotoLibrary(directory: tempDirectory()), defaults: store)
        store.set(false, forKey: UserDefaults.dateStampKey)
        app.recallDateStamp()
        #expect(!app.dateStampOn)
        #expect(store.object(forKey: UserDefaults.dateStampMovedKey) == nil)
    }

    @Test func aHandoffWithNoRoomForTheOrderLeavesTheOldOne() {
        let locked = defaults()
        locked.set(["instant", "disposable"], forKey: CaptureContext.orderKey)
        CaptureContext(camera: "instant").install(in: locked)
        #expect(locked.stringArray(forKey: CaptureContext.orderKey) == ["instant", "disposable"])
        var context = CaptureContext(camera: "instant")
        context.order = ["disposable", "instant"]
        context.install(in: locked)
        #expect(locked.stringArray(forKey: CaptureContext.orderKey) == ["disposable", "instant"])
    }

    @Test func aReplacedCameraKeepsItsPlaceInTheOrder() {
        let store = defaults()
        store.set(["workshop.old", "disposable", "workshop.new"], forKey: CaptureContext.orderKey)
        let finds = Finds(defaults: store, lineup: .standard)
        finds.replace("workshop.old", with: "workshop.new")
        #expect(finds.order == ["workshop.new", "disposable"])
        #expect(store.stringArray(forKey: CaptureContext.orderKey) == ["workshop.new", "disposable"])
        finds.replace("workshop.gone", with: "instant")
        #expect(finds.order == ["workshop.new", "disposable"])
    }

    @Test func failedOrInterruptedReturnDoesNotOverwriteALockedPick() async throws {
        var sent: [CaptureContext] = []
        let handoff = CameraReturn(handoff: CaptureHandoff { sent.append($0) })
        let app = CameraModel(camera: FakeCamera(), library: PhotoLibrary(directory: tempDirectory()), defaults: defaults())
        let reply = CaptureContext(camera: "instant", pickedWhileLocked: .now)
        await handoff.activate(app) { throw FakeCaptureError() }
        handoff.resign(app)
        await handoff.activate(app) {
            handoff.resign(app)
            return reply
        }
        await Task.yield()
        #expect(sent.isEmpty)
        #expect(app.camera.id == "pink-compact")
        await handoff.activate(app) { reply }
        #expect(app.camera.id == "instant")
    }

    @Test func lateHandoffRespectsFramingAndFlash() async {
        let app = CameraModel(camera: FakeCamera(), library: PhotoLibrary(directory: tempDirectory()), defaults: defaults())
        let reply = CaptureContext(camera: "instant", pickedWhileLocked: .now)
        await app.appear()
        var start = app.interaction
        app.zoom = 2
        app.restoreLockedPick(reply, ifUnchangedSince: start)
        #expect(app.camera.id == "pink-compact" && app.zoom == 2)
        start = app.interaction
        app.flashOn = true
        app.restoreLockedPick(reply, ifUnchangedSince: start)
        #expect(app.camera.id == "pink-compact")
        start = app.interaction
        await app.flipCamera()
        app.restoreLockedPick(reply, ifUnchangedSince: start)
        #expect(app.camera.id == "pink-compact")
        await app.disappear()
    }

    @Test func lateLockedChoiceCannotInterruptASwipeOrUnshelveACamera() {
        let folder = tempDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let app = CameraModel(camera: FakeCamera(), library: PhotoLibrary(directory: folder), defaults: defaults())
        let start = app.interaction
        let reply = CaptureContext(camera: "instant", pickedWhileLocked: .now)
        app.beganCameraSwipe()
        app.restoreLockedPick(reply, ifUnchangedSince: start)
        #expect(app.camera.id == "pink-compact")
        #expect(app.finds.shelve("instant"))
        app.restoreLockedPick(reply, ifUnchangedSince: app.interaction)
        #expect(app.camera.id == "pink-compact")
        #expect(app.finds.shelved.contains("instant"))
        #expect(app.finds.returningCamera(CaptureContext(betaCamera: "disposable", pickedWhileLocked: .now)) == nil)
    }

    @Test func oversizeHandoffPreservesCurrentCameraAndItsSettings() async throws {
        let store = defaults()
        let bag = Finds(defaults: store, lineup: .beta)
        bag.pickedUp(PackCamera.midnight.spec)
        store.set(3, forKey: "shots-workshop.private")
        let settings = CameraDefaults(defaults: store)
        var edits = Edits()
        edits.effect = 0.75
        for camera in bag.cameras { settings.set(edits, for: camera.id) }
        var request = bag.handoff(lockedPick: .now)
        #expect(request.shots?["shots-workshop.private"] == nil)
        request.still = Data(repeating: 1, count: 10_000)
        request.shots = Dictionary(uniqueKeysWithValues: (0..<500).map { ("shots-\($0)", $0) })
        let lock = defaults()
        var size = 0
        let queue = CaptureHandoff { context in
            size = try JSONEncoder().encode(context).count
            context.install(in: lock, selection: .betaCamera)
        }
        await queue.submit(request).value
        #expect(size > 0 && size < 4000)
        #expect(Finds(defaults: lock, lineup: .beta).lastCamera == PackCamera.midnight.spec)
        #expect(CameraDefaults(defaults: lock).edits(for: PackCamera.midnight.rawValue)?.effect == 0.75)
    }

    @Test func betaHasEveryBodyWithoutChangingRegularDiscoveryProgress() throws {
        let name = "beta-bag-\(UUID())"
        let store = try #require(UserDefaults(suiteName: name))
        defer { store.removePersistentDomain(forName: name) }
        let regular = Finds(defaults: store, lineup: .standard)
        regular.pickedUp(CameraCatalog.camera(id: "instant"))
        regular.keep("flip-phone")
        let progress = regular.found
        let beta = Finds(defaults: store, lineup: .beta)
        #expect(beta.lastCamera.id == "instant")
        #expect(beta.carried == CameraCatalog.all)
        #expect(beta.lying(pictures: 100) == nil)
        for camera in CameraCatalog.all {
            beta.pickedUp(camera)
            #expect(beta.lastCamera == camera)
            #expect(beta.found == progress)
        }
        #expect(beta.shelve("disposable"))
        beta.pickedUp(CameraCatalog.camera(id: "tough"))
        #expect(Finds(defaults: store, lineup: .beta).lastCamera.id == "tough")
        let back = Finds(defaults: store, lineup: .standard)
        #expect(back.lastCamera.id == "instant")
        #expect(back.found == progress)
        #expect(!back.isCarried("disposable"))
        #expect(back.lying(pictures: 100)?.id == "bw-rangefinder")
        #expect(back.cameras.allSatisfy { $0.cameraPack == nil })
    }

    @Test func betaHandoffWorksForAllPacksAndCannotGrantAccessAfterAnUpdate() throws {
        let appName = "beta-app-\(UUID())", lockName = "beta-lock-\(UUID())"
        let app = try #require(UserDefaults(suiteName: appName))
        let lock = try #require(UserDefaults(suiteName: lockName))
        defer {
            app.removePersistentDomain(forName: appName)
            lock.removePersistentDomain(forName: lockName)
        }
        let beta = Finds(defaults: app, lineup: .beta)
        let locked = Finds(defaults: lock, lineup: .beta)
        let regular = Finds(defaults: lock, lineup: .standard)
        regular.pickedUp(CameraCatalog.camera(id: "instant"))
        let old = try JSONDecoder().decode(CaptureContext.self, from: Data(#"{"camera":"instant"}"#.utf8))
        locked.install(old)
        #expect(locked.lastCamera.id == "instant")
        let cameraSettings = CameraDefaults(defaults: app)
        var tuning = Edits()
        tuning.effect = 0.75
        for camera in PackCamera.allCases.map(\.spec) + [CameraCatalog.camera(id: "tough")] {
            beta.pickedUp(camera)
            cameraSettings.set(tuning, for: camera.id)
            let context = CaptureContext.snapshot(from: app, inHand: beta.lastCamera.id, selection: CameraLineup.beta.selection)
            let data = try JSONEncoder().encode(context)
            let reply = try JSONDecoder().decode(CaptureContext.self, from: data)
            #expect(reply.camera == nil)
            locked.install(reply)
            #expect(locked.lastCamera == camera)
            #expect(CameraDefaults(defaults: lock).edits(for: camera.id) == tuning)
            // The first lock after a downgrade can still receive the beta's context.
            regular.install(reply)
            #expect(regular.lastCamera.id == "instant")
            #expect(regular.cameras.map(\.id) == Finds.starting)
            #expect(!regular.isCarried(camera.id))
        }
    }

    @Test func bagBadgesFollowTheCameraAcrossDiscoveryAndShelving() throws {
        let name = "bag-badges-\(UUID())"
        let store = try #require(UserDefaults(suiteName: name))
        defer { store.removePersistentDomain(forName: name) }
        let bag = Finds(defaults: store, everything: false, packs: Set(CameraPack.allCases))
        for id in Finds.hidden { bag.keep(id) }
        let included = bag.cameras.filter { $0.cameraPack == nil }
        #expect(included.count == 10)
        #expect(included == CameraCatalog.included)
        #expect(bag.cameras.compactMap(\.cameraPack) == PackCamera.allCases.map(\.pack))

        let extra = PackCamera.blockbuster.rawValue
        let discovered = try #require(Finds.hidden.first)
        #expect(bag.shelve(extra))
        #expect(bag.shelve(discovered))
        let reopened = Finds(defaults: store, everything: false, packs: Set(CameraPack.allCases))
        let shelf = reopened.cameras.filter { reopened.shelved.contains($0.id) }
        #expect(shelf.filter { $0.cameraPack == nil }.map(\.id) == [discovered])
        #expect(shelf.compactMap(\.cameraPack) == [.cinema])
    }

    @Test func aSwipePassesOverWhatIsOnTheShelf() {
        let finds = Finds(defaults: defaults(), everything: false)
        // Starting cameras, in the drawer's order: pink-compact, disposable, instant.
        #expect(finds.shelve("disposable"))
        #expect(finds.carried.map(\.id) == ["pink-compact", "instant"])
        #expect(finds.camera(after: "pink-compact", by: 1).id == "instant")
        #expect(finds.camera(after: "pink-compact", by: -1).id == "instant")
        // Found all the same: it can still be printed as.
        #expect(finds.cameras.contains { $0.id == "disposable" })
    }

    @Test func theCameraJustShelvedStepsToTheNextOneCarried() {
        let finds = Finds(defaults: defaults(), everything: false)
        finds.shelve("disposable")
        #expect(finds.camera(after: "disposable", by: 1).id == "instant")
        #expect(finds.camera(after: "disposable", by: -1).id == "pink-compact")
    }

    @Test func swipesFollowTheOwnersOrder() {
        let store = defaults()
        let finds = Finds(defaults: store, everything: false)
        // From pink-compact, disposable, instant.
        #expect(finds.place("instant", .before, "disposable"))
        #expect(finds.carried.map(\.id) == ["pink-compact", "instant", "disposable"])
        #expect(finds.camera(after: "pink-compact", by: 1).id == "instant")
        #expect(finds.camera(after: "pink-compact", by: -1).id == "disposable")
        #expect(store.stringArray(forKey: "cameraOrder") == ["pink-compact", "instant", "disposable"])
        #expect(Finds(defaults: store, everything: false).carried.map(\.id) == ["pink-compact", "instant", "disposable"])
        // A camera found later joins at the end, wherever the catalogue has it.
        finds.keep("silver-brick")
        #expect(finds.carried.map(\.id) == ["pink-compact", "instant", "disposable", "silver-brick"])
        // Shelved while in hand, the next one is its neighbour in this order, not the catalogue's.
        finds.shelve("instant")
        #expect(finds.camera(after: "instant", by: 1).id == "disposable")
        #expect(finds.camera(after: "instant", by: -1).id == "pink-compact")
        finds.carry("instant")
        #expect(finds.carried.map(\.id) == ["pink-compact", "instant", "disposable", "silver-brick"], "it goes back where it was")
    }

    @Test func puttingACameraBackWhereItWasSavesNothing() {
        let store = defaults()
        let finds = Finds(defaults: store, everything: false)
        #expect(!finds.place("disposable", .after, "pink-compact"))
        #expect(!finds.place("disposable", .before, "disposable"))
        #expect(!finds.place("disposable", .before, "nobody"))
        #expect(!finds.shift("pink-compact", by: -1))
        #expect(store.object(forKey: "cameraOrder") == nil)
    }

    @Test func movingAlongTheRowPassesOverTheShelf() {
        let finds = Finds(defaults: defaults(), everything: false)
        finds.shelve("disposable")
        #expect(finds.shift("instant", by: -1))
        #expect(finds.carried.map(\.id) == ["instant", "pink-compact"])
        #expect(!finds.shift("instant", by: -5))
        #expect(finds.shift("instant", by: 9))
        #expect(finds.carried.map(\.id) == ["pink-compact", "instant"])
    }

    @Test func anOrderKeepsCamerasThatAreNotHereYet() {
        // Repeats and strangers are passed over when the row is laid out.
        #expect(CameraOrder.arranged(["a", "b", "c"], by: ["x", "c", "a", "c"]) == ["c", "a", "b"])
        #expect(CameraOrder.arranged(["a", "b"], by: []) == ["a", "b"])
        // A move does not forget a handmade camera that has not been loaded or restored.
        #expect(CameraOrder.moving("b", .before, "a", natural: ["a", "b"], saved: ["workshop.x", "a"]) == ["workshop.x", "b", "a"])
        #expect(CameraOrder.moving("a", .after, "b", natural: ["a", "b"], saved: []) == ["b", "a"])
    }

    @Test func theLockScreenFollowsTheOwnersOrder() throws {
        let app = defaults()
        let bag = Finds(defaults: app, lineup: .beta)
        #expect(bag.handoff().order == nil)
        for camera in CameraCatalog.all.dropFirst() { bag.place(camera.id, .before, bag.owned[0].id) }
        let mine = bag.carried.map(\.id)
        #expect(mine == CameraCatalog.all.map(\.id).reversed())
        app.set(["workshop.private"] + mine, forKey: CaptureContext.orderKey)
        let settings = CameraDefaults(defaults: app)
        var edits = Edits()
        edits.effect = 0.75
        for camera in bag.cameras { settings.set(edits, for: camera.id) }
        var sent = bag.handoff()
        #expect(sent.order == mine, "handmade cameras stay out of the handoff")
        sent.still = Data(repeating: 1, count: 10_000)
        let data = try JSONEncoder().encode(sent.fittingIntentBudget())
        #expect(data.count < 4000)
        let locked = Finds(defaults: defaults(), lineup: .beta)
        locked.install(try JSONDecoder().decode(CaptureContext.self, from: data))
        #expect(locked.carried.map(\.id) == mine)
        // An order too long to send is left behind before the bag itself is.
        sent.order = (0..<600).map { "camera-\($0)" }
        sent.shelved = ["instant"]
        let tight = sent.fittingIntentBudget()
        #expect(tight.order == nil && tight.shelved == ["instant"])
    }

    @Test func oneCameraAlwaysStaysInTheBag() {
        let finds = Finds(defaults: defaults(), everything: false)
        #expect(finds.shelve("pink-compact"))
        #expect(finds.shelve("disposable"))
        #expect(!finds.shelve("instant"))
        #expect(finds.carried.map(\.id) == ["instant"])
    }

    @Test func temporarilyMissingPackBorrowsOneBodyWithoutChangingTheShelf() throws {
        let name = "bag-fallback-\(UUID())"
        let store = try #require(UserDefaults(suiteName: name))
        defer { store.removePersistentDomain(forName: name) }
        let withPack = Finds(defaults: store, everything: false, packs: [.professional])
        for id in Finds.starting { #expect(withPack.shelve(id)) }
        let sitter = PackCamera.sitter.rawValue
        store.set(sitter, forKey: "camera")
        #expect(withPack.carried.map(\.id) == [sitter])

        let withoutPack = Finds(defaults: store, everything: false)
        #expect(withoutPack.carried.map(\.id) == ["pink-compact"])
        #expect(!withoutPack.shelve("pink-compact"))
        #expect(withoutPack.camera(after: sitter, by: 1).id == "pink-compact")
        withPack.reload()
        #expect(withPack.carried.map(\.id) == [sitter])

        // A deliberate change in the smaller bag must still work.
        withoutPack.carry("instant")
        #expect(withoutPack.shelve("pink-compact"))
        #expect(Finds(defaults: store, everything: false).carried.map(\.id) == ["instant"])
    }

    @Test func theShelfIsRemembered() {
        let store = defaults()
        Finds(defaults: store, everything: false).shelve("instant")
        let again = Finds(defaults: store, everything: false)
        #expect(!again.isCarried("instant"))
        again.carry("instant")
        #expect(Finds(defaults: store, everything: false).isCarried("instant"))
    }

    @Test func aCameraLeftOnTheShelfIsNotPickedUpAtStart() {
        let store = defaults()
        store.set("disposable", forKey: "camera")
        Finds(defaults: store, everything: false).shelve("disposable")
        let model = CameraModel(camera: FakeCamera(), library: PhotoLibrary(directory: tempDirectory()), defaults: store)
        #expect(model.camera.id == "instant")
    }

    @Test func aCamerasSettingsKeepOnlyLightAndLook() {
        let store = defaults()
        var edits = Edits()
        edits.brightness = 0.3
        edits.effect = -0.5
        edits.aspect = 1
        edits.quarterTurns = 1
        CameraDefaults(defaults: store).set(edits, for: "toy")
        let kept = CameraDefaults(defaults: store).edits(for: "toy")
        #expect(kept?.brightness == 0.3)
        #expect(kept?.effect == -0.5)
        #expect(kept?.aspect == nil)
        #expect(kept?.quarterTurns == 0)
    }

    @Test func settingsAtRestPutTheCameraBackAsItCame() {
        let settings = CameraDefaults(defaults: defaults())
        var edits = Edits()
        edits.contrast = 0.4
        settings.set(edits, for: "toy")
        settings.set(Edits(), for: "toy")
        #expect(settings.edits(for: "toy") == nil)
        #expect(settings.starting("toy", with: nil) == nil)
    }

    @Test func aNewPictureStartsFromItsCamerasSettings() {
        let settings = CameraDefaults(defaults: defaults())
        var own = Edits()
        own.warmth = 0.5
        settings.set(own, for: "instant")
        var crop = Edits()
        crop.aspect = 4.0 / 3
        let start = settings.starting("instant", with: crop)
        #expect(start?.warmth == 0.5)
        #expect(start?.aspect == 4.0 / 3)
        #expect(settings.starting("toy", with: crop) == crop)
    }

    @Test func picturesTakenWearTheCamerasSettings() async throws {
        let store = defaults()
        store.set("pink-compact", forKey: "camera")
        var own = Edits()
        own.brightness = 0.25
        CameraDefaults(defaults: store).set(own, for: "pink-compact")
        let library = PhotoLibrary(directory: tempDirectory())
        let model = CameraModel(camera: FakeCamera(), library: library, reviewDuration: .milliseconds(1), defaults: store)
        await model.appear()
        model.dateStampOn = false
        await model.shutter()
        let record = try #require(await library.all().first)
        #expect(record.edits?.brightness == 0.25)
    }

    @Test func tidyingTheDrawerDoesNotHoldBackTheNextCamera() {
        let store = defaults()
        let finds = Finds(defaults: store, lineup: .standard)
        // Seven cameras turn up over 21 pictures, though only two prints are ever kept.
        for camera in Finds.hidden {
            for _ in 0..<Finds.picturesEach { Wear.tookPicture(with: "pink-compact", defaults: store) }
            #expect(finds.lying(pictures: 2)?.id == camera)
            finds.keep(camera)
            #expect(finds.lying(pictures: 2) == nil)
        }
        #expect(finds.cameras == CameraCatalog.included)
    }

    @Test func aCameraLyingInTheDrawerStaysWhenPrintsAreDeleted() {
        let store = defaults()
        let finds = Finds(defaults: store, lineup: .standard)
        for id in ["pink-compact", "disposable", "instant"] { Wear.tookPicture(with: id, defaults: store) }
        #expect(finds.lying(pictures: 3)?.id == "flip-phone")
        #expect(finds.lying(pictures: 0)?.id == "flip-phone")
    }

    /// Lock Screen, handmade camera and video pictures are only ever seen as prints in the drawer.
    @Test func aCameraEarnedWithoutShotCountsStaysWhenPrintsAreDeleted() {
        let store = defaults()
        let finds = Finds(defaults: store, lineup: .standard)
        #expect(finds.lying(pictures: 2) == nil)
        #expect(finds.lying(pictures: 3)?.id == "flip-phone")
        #expect(finds.lying(pictures: 2)?.id == "flip-phone")
        // Still there the next time the app opens, even with an empty drawer.
        let again = Finds(defaults: store, lineup: .standard)
        #expect(again.lying(pictures: 0)?.id == "flip-phone")
        // One set of pictures earns one camera, not the next one too.
        again.keep("flip-phone")
        #expect(again.lying(pictures: 3) == nil)
    }

    @Test func aCameraOnlyHeldNearTheEdgeStaysWhereItIs() {
        let screen = CGRect(x: 0, y: 0, width: 400, height: 800)
        func moves(_ carried: Bool, _ start: CGFloat, _ end: CGFloat, shelfTop: CGFloat = 1000) -> Bool {
            CameraBagView.changesPlaces(carried: carried, from: start, to: end, shelfTop: shelfTop, screen: screen)
        }
        // Held still in either strip, or with the small slip of a resting finger.
        #expect(!moves(true, 760, 760))
        #expect(!moves(true, 720, 730))
        #expect(!moves(false, 40, 40, shelfTop: -200))
        #expect(!moves(false, 80, 70, shelfTop: -200))
        // Carried away from the other place, though still inside the strip.
        #expect(!moves(true, 780, 740))
        #expect(!moves(false, 20, 60, shelfTop: -200))
        // Really carried there: onto a strip, or across the shelf's label.
        #expect(moves(true, 400, 760))
        #expect(moves(false, 400, 40, shelfTop: -200))
        #expect(moves(true, 300, 520, shelfTop: 500))
        #expect(moves(false, 600, 450, shelfTop: 500))
        // Put down short of it.
        #expect(!moves(true, 300, 480, shelfTop: 500))
        #expect(!moves(false, 700, 550, shelfTop: 500))
    }

    @Test func theRulersStayWhereTheyAreLeft() {
        let store = defaults()
        let settings = CameraDefaults(defaults: store)
        var visit = TuningVisit(settings.edits(for: "toy"))
        #expect(!visit.changed)
        visit.edits.warmth = 0.4
        visit.keep(for: "toy", in: settings)
        #expect(CameraDefaults(defaults: store).edits(for: "toy")?.warmth == 0.4)
    }

    @Test func putItBackUndoesTheWholeVisitEvenAfterAsItCame() {
        let settings = CameraDefaults(defaults: defaults())
        var own = Edits()
        own.brightness = 0.3
        settings.set(own, for: "toy")
        var visit = TuningVisit(settings.edits(for: "toy"))
        visit.edits.brightness = -0.6
        visit.keep(for: "toy", in: settings)
        visit.edits = Edits()
        visit.keep(for: "toy", in: settings)
        #expect(settings.edits(for: "toy") == nil)
        #expect(visit.changed)
        visit.putBack()
        visit.keep(for: "toy", in: settings)
        #expect(settings.edits(for: "toy") == own)
        #expect(!visit.changed)
    }

    @Test func theDefaultLabelIsOnlyShownBesidePackCameras() {
        let store = Finds(defaults: defaults(), lineup: .standard).cameras
        #expect(store.allSatisfy { CameraBagView.badge(for: $0, among: store) == nil })
        let beta = Finds(defaults: defaults(), lineup: .beta).cameras
        #expect(beta.allSatisfy { CameraBagView.badge(for: $0, among: beta) == ($0.cameraPack == nil ? "Default" : "Extra pack") })
    }

    /// USE lies beside the pack label, whichever of the two words is on it, so the rows stay short.
    @Test func theUseLabelSharesALineWithThePackLabel() {
        for camera in [CameraCatalog.camera(id: "toy"), PackCamera.midnight.spec] {
            for inHand in [false, true] {
                let words = BagWords(camera: camera, badge: camera.cameraPack == nil ? "Default" : "Extra pack",
                                     inHand: inHand, tuned: false, usable: true)
                    .environment(\.dynamicTypeSize, .large)
                let size = UIHostingController(rootView: words).sizeThatFits(in: CGSize(width: 150, height: 1000))
                #expect(size.height < 60, "\(camera.name) \(inHand)")
            }
        }
    }

    @Test func smallPrintOnTheWoodCanBeRead() {
        func light(_ color: Color) -> Double {
            let resolved = color.resolve(in: EnvironmentValues())
            return 0.2126 * Double(resolved.linearRed) + 0.7152 * Double(resolved.linearGreen) + 0.0722 * Double(resolved.linearBlue)
        }
        // The desk's middling board, before the shade at its edges.
        let wood = light(Color(red: 0.74, green: 0.55, blue: 0.35))
        // 4.5 is enough for small print, but not here: the margin is for the desk's shaded edges.
        // This only checks the ink itself. Fading it on the view would not show up here.
        #expect((wood + 0.05) / (light(CameraBagView.ink) + 0.05) >= 5.5)
    }

    // MARK: Putting cameras down

    /// Two lines of cameras: a, b and c, then d.
    private let lying: [String: CGRect] = [
        "a": CGRect(x: 0, y: 0, width: 100, height: 100), "b": CGRect(x: 120, y: 0, width: 100, height: 100),
        "c": CGRect(x: 240, y: 0, width: 100, height: 100), "d": CGRect(x: 0, y: 130, width: 100, height: 100),
    ]

    @Test func aCameraIsPutDownInTheGapUnderTheFinger() {
        typealias Gap = CameraBagView.Gap
        func gap(_ id: String, _ x: CGFloat, _ y: CGFloat, row: [String] = ["a", "b", "c", "d"]) -> Gap? {
            CameraBagView.landing(for: id, at: CGPoint(x: x, y: y), in: row, places: lying)
        }
        #expect(gap("d", 130, 50) == Gap(side: .before, other: "b"))
        #expect(gap("d", 210, 50) == Gap(side: .after, other: "b"))
        #expect(gap("a", 390, 50) == Gap(side: .after, other: "c"), "past the end of a line")
        // Its own place, and the gaps on either side of it, change nothing.
        #expect(gap("b", 170, 50) == nil)
        #expect(gap("b", 90, 50) == nil)
        #expect(gap("b", 250, 50) == nil)
        // Where no cameras lie.
        #expect(gap("a", 50, 400) == nil)
        // One coming over from the shelf can go anywhere, and one gone from the screen is not a place.
        #expect(gap("new", 10, 50) == Gap(side: .before, other: "a"))
        #expect(gap("a", 50, 180, row: ["a", "b", "e"]) == nil)
    }

    @Test func handmadeCamerasLieInTheSameRowAndKeepTheirPlace() throws {
        let revision = try RecipeRevision(Data(contentsOf: fixture("gumdrop.json")))
        let made = HandmadeCamera(id: revision.id, json: String(decoding: revision.data, as: UTF8.self), name: "Gumdrop", illustration: Data([1]))
        let spec = try made.spec()
        let store = defaults()
        let finds = Finds(defaults: store, everything: false)
        finds.installHandmade([spec])
        #expect(finds.owned.map(\.id) == [spec.id, "pink-compact", "disposable", "instant"])
        #expect(finds.place(spec.id, .after, "disposable"))
        #expect(CameraBagView.badge(for: spec, among: finds.cameras) == "Handmade")
        let again = Finds(defaults: store, everything: false)
        #expect(again.carried.map(\.id) == ["pink-compact", "disposable", "instant"])
        // Moving something before the handmade ones have loaded does not lose their place.
        again.place("instant", .before, "pink-compact")
        again.installHandmade([spec])
        #expect(again.carried.map(\.id) == ["instant", "pink-compact", "disposable", spec.id])
        #expect(again.handoff().order?.contains(spec.id) == false)
        // The bag can open or remove the very design it was made from.
        let back = try #require(HandmadeCamera(spec))
        #expect(back.id == made.id && back.json == made.json && back.illustration == made.illustration)
        #expect(HandmadeCamera(CameraCatalog.all[0]) == nil)
    }

    // MARK: Pictures of the cameras

    @Test func bagPicturesAreDrawnOneAtATimeFromTheTop() {
        let me = UUID()
        var queue = BagQueue<String>()
        queue.want("first", at: 5, by: me)
        queue.want("low", at: 9, by: me)
        queue.want("high", at: 1, by: me)
        queue.want("high", at: 1, by: me)
        #expect(queue.drawing == "first", "one already started is finished")
        queue.finish("first")
        #expect(queue.drawing == "high")
        // Scrolled away before its turn.
        queue.want("gone", at: 2, by: me)
        queue.leave("gone", by: me)
        #expect(queue.drawing == "high")
        queue.leave("high", by: me)
        #expect(queue.drawing == "low")
        queue.leave("low", by: me)
        #expect(queue.drawing == nil)
    }

    @Test func aCameraChangingPlacesKeepsItsTurn() {
        let old = UUID(), new = UUID()
        var queue = BagQueue<String>()
        queue.want("moved", at: 0, by: old)
        queue.want("waiting", at: 1, by: old)
        // The one in its new place appears before the one in its old place has faded away.
        queue.want("moved", at: 1000, by: new)
        queue.want("waiting", at: 1001, by: new)
        let leftMoved = queue.leave("moved", by: old)
        #expect(!leftMoved)
        let leftWaiting = queue.leave("waiting", by: old)
        #expect(!leftWaiting)
        #expect(queue.drawing == "moved")
        // Drawn, the next goes, whoever is still looking at this one.
        queue.finish("moved")
        #expect(queue.drawing == "waiting")
        let lastLeft = queue.leave("waiting", by: new)
        #expect(lastLeft)
        #expect(queue.drawing == nil)
    }

    // MARK: The camera lifted out

    @Test func swipingGoesOnThroughTheRowTheCameraCameFrom() {
        let row = ["a", "b", "c"]
        // Put on the shelf or not, b is followed by c.
        #expect(LiftedCamera.next(from: "b", by: 1, in: row, among: ["a", "b", "c", "d"]) == "c")
        #expect(LiftedCamera.next(from: "a", by: -1, in: row, among: ["a", "b", "c"]) == "c")
        #expect(LiftedCamera.next(from: "a", by: 1, in: row, among: ["a", "c"]) == "c", "b has been removed")
        #expect(LiftedCamera.next(from: "a", by: 1, in: row, among: ["a"]) == nil)
    }

    @Test func aCameraJustMovedIsNotNumberedInARowThatASwipeDoesNotFollow() {
        #expect(LiftedCamera.place(at: 2, of: 4, carried: true, fromBag: true) == "2 of 4 in the bag")
        #expect(LiftedCamera.place(at: 1, of: 1, carried: false, fromBag: true) == "Now on the shelf")
        #expect(LiftedCamera.place(at: 1, of: 3, carried: false, fromBag: false) == "1 of 3 on the shelf")
        #expect(LiftedCamera.place(at: 5, of: 5, carried: true, fromBag: false) == "Now in the bag")
    }

    @Test func putFirstWorksOnlyForACameraFurtherDownTheBag() {
        #expect(LiftedCamera.canPutFirst("b", inBag: ["a", "b"]))
        #expect(!LiftedCamera.canPutFirst("a", inBag: ["a", "b"]))
        #expect(!LiftedCamera.canPutFirst("c", inBag: ["a", "b"]), "on the shelf")
        #expect(!LiftedCamera.canPutFirst("a", inBag: ["a"]))
    }

    @Test func theFirstRulersShowUnderTheTestPrint() {
        for size in [CGSize(width: 393, height: 759), CGSize(width: 375, height: 647), CGSize(width: 440, height: 860)] {
            let widths = LiftedCamera.upright(size, sample: false)
            let print = (widths.print - 16) * 3 / 4 + 16
            // Down to the print is 279 points and the camera; from it to the foot of the first rulers, 74.
            #expect(279 + widths.body * 466 / 678 + print + 74 <= size.height + 0.5)
            #expect(widths.print >= 220 && widths.print <= size.width - 36)
        }
    }

    @Test func theBagKeepsClearOfTheCameraHoleInEitherCorner() {
        let upright = CGSize(width: 669, height: 951)
        let left = HoleRoom(around: CGRect(x: 41, y: 41, width: 52, height: 52), in: CGSize(width: 951, height: 669), margin: 22)
        #expect(left.side == .leading && left.leading == 81 && left.trailing == 0 && left.below == 103)
        let right = HoleRoom(around: CGRect(x: 576, y: 41, width: 52, height: 52), in: upright, margin: 22)
        #expect(right.side == .trailing && right.trailing == 81 && right.leading == 0)
        // At the foot of the screen, or not there at all.
        #expect(HoleRoom(around: CGRect(x: 41, y: 858, width: 52, height: 52), in: upright, margin: 22).side == .none)
        #expect(HoleRoom(around: nil, in: upright, margin: 22).side == .none)
    }

    @Test func bagPicturesOutliveALaunchAndStandInAfterAnUpdate() {
        let folder = tempDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        func key(_ camera: String = "toy", wear: Int = 1, width: CGFloat = 190) -> BagPictureKey {
            BagPictureKey(camera: camera, wear: wear, width: width, scale: 3, hasHinge: true)
        }
        let store = BagPictureStore(folder: folder, painter: "1")
        #expect(store.load(key())?.data == nil)
        store.save(Data([1]), for: key())
        store.save(Data([2]), for: key(width: 150))
        #expect(store.load(key())?.data == Data([1]))
        #expect(store.load(key())?.current == true)
        #expect(store.load(key("tough")) == nil)
        // More worn, or drawn by an older version: good enough to show, not good enough to keep.
        #expect(store.load(key(wear: 2))?.current == false)
        let updated = BagPictureStore(folder: folder, painter: "2")
        #expect(updated.load(key())?.data == Data([1]))
        #expect(updated.load(key())?.current == false)
        updated.save(Data([3]), for: key())
        #expect(updated.load(key())?.current == true)
        #expect(store.load(key())?.data == Data([3]), "the old picture is gone")
        #expect(store.load(key(width: 150))?.data == Data([2]), "the other size is left alone")
    }

    @Test func aCameraShowsASampleBeforeTheFirstPicture() async throws {
        let folder = tempDirectory()
        let store = defaults()
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = ScrapbookModel(library: PhotoLibrary(directory: folder), defaults: store)
        let revision = try RecipeRevision(Data(contentsOf: fixture("gumdrop.json")))
        let made = try HandmadeCamera(id: revision.id, json: String(decoding: revision.data, as: UTF8.self), name: "Gumdrop", illustration: nil).spec()
        #expect(SampleBench.record(for: made, from: nil).printLook is WorkshopLook)
        for camera in [CameraCatalog.camera(id: "toy"), made] {
            let bench = SampleBench()
            bench.draw(camera, edits: Edits(), from: nil, by: model)
            for _ in 0..<1000 where bench.image(for: camera.id) == nil && bench.failed == nil {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(bench.image(for: camera.id) != nil)
            #expect(bench.image(for: "pink-compact") == nil)
        }
        #expect(model.records.isEmpty)
    }

    @Test func aHandmadeCameraTriesOutTheNewestPictureWithItsOwnRecipe() async throws {
        let folder = tempDirectory()
        let store = defaults()
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = PhotoLibrary(directory: folder)
        _ = try await library.add(original: Data(contentsOf: fixture("scene.heic")), fileExtension: "heic", capturedAt: .now,
                              cameraID: "pink-compact", flashFired: false, dateStampOn: false)
        let model = ScrapbookModel(library: library, defaults: store)
        await model.reload()
        let picture = try #require(model.testPicture)
        let revision = try RecipeRevision(Data(contentsOf: fixture("gumdrop.json")))
        let made = try HandmadeCamera(id: revision.id, json: String(decoding: revision.data, as: UTF8.self), name: "Gumdrop", illustration: nil).spec()
        let record = SampleBench.record(for: made, from: picture)
        #expect(record.originalFilename == picture.originalFilename)
        #expect((record.printLook as? WorkshopLook)?.id == made.id)
        #expect(await model.testPrint(from: record, camera: made.id, edits: Edits()) != nil)
        #expect(model.records == [picture])
    }
}
