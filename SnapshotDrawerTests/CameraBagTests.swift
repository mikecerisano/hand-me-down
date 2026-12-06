import Foundation
import Testing
@testable import SnapshotDrawer

@MainActor @Suite struct CameraBagTests {
    private func defaults() -> UserDefaults { UserDefaults(suiteName: "bag-\(UUID().uuidString)")! }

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
