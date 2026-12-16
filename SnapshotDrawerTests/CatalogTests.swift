import Foundation
import Testing
@testable import SnapshotDrawer

@Suite struct CatalogTests {
    @Test func thereAreTenIncludedCamerasAndEveryCameraIsDistinct() {
        #expect(CameraCatalog.included.count == 10)
        #expect(Set(CameraCatalog.all.map(\.id)).count == CameraCatalog.all.count)
        #expect(Set(CameraCatalog.all.map(\.name)).count == CameraCatalog.all.count)
        #expect(CameraCatalog.all.first?.id == "pink-compact")
    }

    @Test func everyCameraSaysWhenItIsFrom() {
        for camera in CameraCatalog.all {
            #expect(camera.era.count == 4 && Int(camera.era) != nil, "\(camera.id)")
        }
        #expect(CameraCatalog.camera(id: "bw-rangefinder").era < CameraCatalog.camera(id: "pink-compact").era)
    }

    @Test func savedCameraAndLookIDsRemainInDrawerOrder() {
        let ids = ["pink-compact", "silver-brick", "disposable", "instant", "flip-phone",
                   "camcorder", "toy", "bw-rangefinder", "tough", "superzoom"]
        #expect(CameraCatalog.included.map(\.id) == ids)
        #expect(Array(LookRegistry.all.prefix(ids.count)).map(\.id) == ids)
        #expect(LookRegistry.look(id: "unknown").id == "pink-compact")
    }

    @Test func everyCameraHasItsOwnLook() {
        for camera in CameraCatalog.all {
            #expect(LookRegistry.look(id: camera.id).id == camera.id, "\(camera.id)")
        }
    }

    @Test func steppingWrapsAroundInBothDirections() {
        let first = CameraCatalog.all.first!, last = CameraCatalog.all.last!
        #expect(CameraCatalog.camera(after: last.id, by: 1).id == first.id)
        #expect(CameraCatalog.camera(after: first.id, by: -1).id == last.id)
        #expect(CameraCatalog.camera(after: first.id, by: 1).id == CameraCatalog.all[1].id)
        #expect(CameraCatalog.camera(after: "no-such-camera", by: 1).id == first.id)
    }
}

@MainActor @Suite struct CameraSelectionTests {
    let camera = FakeCamera()
    let library = PhotoLibrary(directory: tempDirectory())
    let defaults: UserDefaults
    let suite = "test-\(UUID().uuidString)"

    init() { defaults = UserDefaults(suiteName: suite)! }

    private func makeModel() -> CameraModel {
        CameraModel(camera: camera, library: library, reviewDuration: .milliseconds(20), defaults: defaults)
    }

    @Test func aShotIsRecordedWithTheSelectedCameraAndItsLook() async throws {
        let model = makeModel()
        await model.appear()
        model.step(1)
        let chosen = model.camera.id
        // The next camera along that has been found: at the start, the disposable.
        #expect(chosen == "disposable")
        await model.shutter()
        let record = try #require(await library.all().first)
        #expect(record.cameraID == chosen)
        #expect(record.lookID == chosen)
    }

    @Test func theLastCameraIsRememberedNextLaunch() async {
        let model = makeModel()
        model.select("bw-rangefinder")
        #expect(makeModel().camera.id == "bw-rangefinder")
    }

    @Test func switchingIsIgnoredWhileAPictureIsBeingTaken() async throws {
        let model = makeModel()
        await model.appear()
        await camera.set(captureDelay: .milliseconds(80))
        let press = Task { await model.shutter() }
        for await _ in camera.captureStarted { break }
        model.step(1)
        #expect(model.camera.id == "pink-compact")
        await press.value
        #expect(await library.all().first?.cameraID == "pink-compact")
    }

    @Test func aCameraWithoutADateStampNeverStampsItsPictures() async throws {
        let model = makeModel()
        await model.appear()
        model.select("disposable")
        model.dateStampOn = true
        await model.shutter()
        #expect(await library.all().first?.dateStampOn == false)
    }
}
