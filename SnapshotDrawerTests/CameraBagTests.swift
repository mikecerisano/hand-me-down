import Foundation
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
}
