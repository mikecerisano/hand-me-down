import CoreGraphics
import Foundation
import Testing
@testable import SnapshotDrawer

@Suite struct EditTests {
    private let landscape = CGSize(width: 800, height: 600)
    private let renderer = LookRenderer()
    private let request = RenderRequest(flashFired: false, dateStamp: nil, seed: 3)

    @Test func withNoCropTheWholePictureIsKept() {
        #expect(Edits().cropRect(in: landscape) == CGRect(x: 0, y: 0, width: 800, height: 600))
    }

    @Test func aSquareCropIsTheLargestCentredSquare() {
        var edits = Edits(); edits.aspect = 1
        #expect(edits.cropRect(in: landscape) == CGRect(x: 100, y: 0, width: 600, height: 600))
    }

    @Test func roundedCropsStayInsideTheLastPixel() {
        var edits = Edits()
        edits.centreX = 1
        edits.centreY = 1
        edits.zoom = 2
        #expect(edits.cropRect(in: CGSize(width: 5, height: 3)) == CGRect(x: 2, y: 1, width: 3, height: 2))
        edits.zoom = 4
        edits.aspect = 16.0 / 9
        #expect(edits.cropRect(in: CGSize(width: 1, height: 1)) == CGRect(x: 0, y: 0, width: 1, height: 1))
        #expect(edits.cropRect(in: .zero) == .zero)
    }

    @Test func invalidSavedAdjustmentsCannotReachTheRenderer() throws {
        let json = #"{"brightness":1e80,"contrast":-6,"warmth":0.25,"aspect":0,"zoom":90,"quarterTurns":-1,"centreX":-3,"centreY":8}"#
        let edits = try JSONDecoder().decode(Edits.self, from: Data(json.utf8))
        #expect(edits.brightness == 1 && edits.contrast == -1 && edits.warmth == 0.25)
        #expect(edits.aspect == nil && edits.zoom == 4 && edits.quarterTurns == 3)
        #expect(edits.centreX == 0 && edits.centreY == 1)
        #expect(edits.cropRect(in: landscape) == CGRect(x: 0, y: 450, width: 200, height: 150))
    }

    /// The instant camera's pictures are square, but a shape someone chose in the editor wins.
    @Test func aChosenShapeBeatsTheInstantCamerasSquare() throws {
        var edits = Edits(); edits.aspect = 16.0 / 9
        let wide = try renderer.finished(originalAt: fixture("scene.heic"), look: InstantLook(), request: request, edits: edits)
        #expect(abs(Double(wide.width) / Double(wide.height) - 16.0 / 9) < 0.02)
        let untouched = try renderer.finished(originalAt: fixture("scene.heic"), look: InstantLook(), request: request)
        #expect(untouched.width == untouched.height)
    }

    // Cropping with the fingers, on the print itself.
    private let shown = CGSize(width: 400, height: 300)

    @Test func pinchingOutZoomsIn() {
        let edits = Edits().gestured(pinch: 2, drag: .zero, shown: shown, picture: landscape)
        #expect(edits.cropRect(in: landscape) == CGRect(x: 200, y: 150, width: 400, height: 300))
    }

    @Test func draggingThePictureRightBringsInWhatWasToTheLeft() {
        var edits = Edits(); edits.zoom = 2
        // Half the print's width, at twice life size, is a quarter of the whole picture.
        let moved = edits.gestured(pinch: 1, drag: CGSize(width: 200, height: 0), shown: shown, picture: landscape)
        #expect(moved.cropRect(in: landscape) == CGRect(x: 0, y: 150, width: 400, height: 300))
    }

    @Test func aDragPastTheEdgeStopsAtTheEdgeAndComesStraightBack() {
        var edits = Edits(); edits.zoom = 2
        let pushed = edits.gestured(pinch: 1, drag: CGSize(width: 5000, height: 0), shown: shown, picture: landscape)
        #expect(pushed.centreX == 0.25)
        // Not stuck beyond the edge: a small drag the other way moves it at once.
        let back = pushed.gestured(pinch: 1, drag: CGSize(width: -100, height: 0), shown: shown, picture: landscape)
        #expect(back.cropRect(in: landscape).minX == 100)
    }

    @Test func pinchingInNeverGoesWiderThanThePictureOrCloserThanFourTimes() {
        #expect(Edits().gestured(pinch: 0.3, drag: .zero, shown: shown, picture: landscape).zoom == 1)
        #expect(Edits().gestured(pinch: 9, drag: .zero, shown: shown, picture: landscape).zoom == 4)
    }

    @Test func aWholePictureHasNoRoomToMoveButACropDoes() {
        #expect(!Edits().hasRoomToMove(in: landscape))
        var square = Edits(); square.aspect = 1
        #expect(square.hasRoomToMove(in: landscape))
        var close = Edits(); close.zoom = 1.5
        #expect(close.hasRoomToMove(in: landscape))
    }

    @Test func zoomingInHalvesTheAreaKeptAndStaysCentred() {
        var edits = Edits(); edits.zoom = 2
        #expect(edits.cropRect(in: landscape) == CGRect(x: 200, y: 150, width: 400, height: 300))
    }

    @Test func aCropDraggedPastTheEdgeStopsAtTheEdge() {
        var edits = Edits(); edits.zoom = 2; edits.centreX = 0.02; edits.centreY = 0.99
        let rect = edits.cropRect(in: landscape)
        #expect(rect.minX == 0 && rect.maxY == 600)
        #expect(rect.size == CGSize(width: 400, height: 300))
    }

    @Test func aQuarterTurnMakesALandscapePictureUpright() throws {
        var edits = Edits(); edits.quarterTurns = 1
        let image = try renderer.finished(originalAt: fixture("scene.heic"), look: SuperzoomLook(), request: request, edits: edits)
        #expect(image.height > image.width)
        #expect(max(image.width, image.height) == 3000)
    }

    @Test func aSquareCropGivesASquarePicture() throws {
        var edits = Edits(); edits.aspect = 1
        let image = try renderer.finished(originalAt: fixture("scene.heic"), look: SuperzoomLook(), request: request, edits: edits)
        #expect(image.width == image.height)
    }

    @Test func brighteningMakesThePictureBrighterAndDarkeningDarker() throws {
        func mean(_ brightness: Double) throws -> Double {
            var edits = Edits(); edits.brightness = brightness
            let p = Pixels(try renderer.finished(originalAt: fixture("scene.heic"), look: SuperzoomLook(), request: request, edits: edits))
            let m = p.mean(xRange: 1000..<2000, yRange: 800..<1400)
            return (m.r + m.g + m.b) / 3
        }
        let plain = try mean(0)
        #expect(try mean(0.7) > plain + 10)
        #expect(try mean(-0.7) < plain - 10)
    }

    @Test func brighteningRollsHighlightsOffAndNeverFlattensThemToWhite() {
        let table = LookRenderer.toneTable(brightness: 1, contrast: 0, warmth: 0)
        // The grey ramp runs along the cube's diagonal: read red from each step of it.
        let ramp = table.withUnsafeBytes { bytes -> [Float] in
            let values = bytes.bindMemory(to: Float.self)
            return (0..<32).map { values[($0 * 32 * 32 + $0 * 32 + $0) * 4] }
        }
        // Still rising right to the top: two bright tones that differed before still differ after.
        for step in 1..<32 { #expect(ramp[step] > ramp[step - 1]) }
        #expect(ramp[31] <= 1)
        #expect(ramp[16] > 16.0 / 31 + 0.1)
    }

    @Test func noLightEditLeavesTonesAlone() {
        let table = LookRenderer.toneTable(brightness: 0, contrast: 0, warmth: 0)
        table.withUnsafeBytes { bytes in
            let values = bytes.bindMemory(to: Float.self)
            for step in 0..<32 { #expect(abs(values[(step * 32 * 32 + step * 32 + step) * 4] - Float(step) / 31) < 0.001) }
        }
    }

    @Test func warmingShiftsThePictureTowardRedAndCoolingTowardBlue() throws {
        func balance(_ warmth: Double) throws -> Double {
            var edits = Edits(); edits.warmth = warmth
            let p = Pixels(try renderer.finished(originalAt: fixture("scene.heic"), look: SuperzoomLook(), request: request, edits: edits))
            let m = p.mean(xRange: 1000..<2000, yRange: 200..<600)
            return m.r - m.b
        }
        #expect(try balance(0.8) > balance(0) + 4)
        #expect(try balance(-0.8) < balance(0) - 4)
    }

    @Test func editsAreSavedWithThePhotoAndSurviveARelaunch() async throws {
        let dir = tempDirectory()
        let library = PhotoLibrary(directory: dir)
        var record = try await library.add(original: Data([1]), fileExtension: "heic", capturedAt: .now,
                                           cameraID: "pink-compact", flashFired: false, dateStampOn: true)
        let before = record
        record.lookID = "bw-rangefinder"
        var edits = Edits(); edits.brightness = 0.4; edits.quarterTurns = 3; edits.aspect = 1
        record.edits = edits
        try await library.update(record, from: before)

        let reopened = try #require(await PhotoLibrary(directory: dir).all().first)
        #expect(reopened.lookID == "bw-rangefinder")
        #expect(reopened.edits == edits)
        #expect(reopened.cameraID == "pink-compact", "the camera that took it is never rewritten")
    }

    @MainActor @Test func changingAPhotoInTheDrawerRedrawsIt() async throws {
        let library = PhotoLibrary(directory: tempDirectory())
        let record = try await library.add(original: try Data(contentsOf: fixture("scene.heic")), fileExtension: "heic", capturedAt: .now,
                                           cameraID: "pink-compact", flashFired: false, dateStampOn: false)
        let model = ScrapbookModel(library: library, defaults: UserDefaults(suiteName: "drawer-\(UUID().uuidString)")!)
        await model.reload()
        let before = Pixels(try #require(await model.thumbnail(for: record)))
        await model.loadLarge(for: record)
        var pending = record
        pending.lookID = "bw-rangefinder"
        #expect(model.shareImage(for: record) != nil)
        #expect(model.shareImage(for: pending) == nil)

        await model.change(record.id) { $0.lookID = "bw-rangefinder" }
        let changed = try #require(model.records.first)
        #expect(model.shareImage(for: changed) != nil)
        #expect(model.shareImage(for: record) == nil)
        var captioned = changed
        captioned.caption = "Tonight"
        #expect(model.shareImage(for: captioned) != nil)
        model.releasePreviews(keeping: record.id)
        #expect(model.shareImage(for: changed) != nil)
        #expect(changed.lookID == "bw-rangefinder")
        let after = Pixels(try #require(await model.thumbnail(for: changed)))
        let colour = after.rgb(after.width / 2, after.height - 20)
        #expect(abs(colour.r - colour.g) <= 3 && abs(colour.g - colour.b) <= 3, "now black and white")
        #expect(before.rgb(before.width / 2, before.height - 20).g > before.rgb(before.width / 2, before.height - 20).r + 20, "was green grass")

        await model.change(record.id) { $0.lookID = $0.cameraID; $0.edits = nil }
        #expect(model.records.first?.edits == nil)
        // A change arriving from another viewer leaves a cached image with the old key.
        try await library.update(changed, from: record)
        await model.reload()
        #expect(model.shareImage(for: changed) == nil)
        await model.loadLarge(for: changed)
        #expect(model.shareImage(for: changed) != nil)
        #expect(model.shareImage(for: record) == nil)
        model.releasePreviews(keeping: nil)
        #expect(model.large.isEmpty)
    }

    @MainActor @Test func aPhotoCanBePreviewedAsEveryCameraFoundAndWrittenOn() async throws {
        let library = PhotoLibrary(directory: tempDirectory())
        let record = try await library.add(original: try Data(contentsOf: fixture("scene.heic")), fileExtension: "heic", capturedAt: .now,
                                           cameraID: "bw-rangefinder", flashFired: false, dateStampOn: false)
        let model = ScrapbookModel(library: library, defaults: UserDefaults(suiteName: "drawer-\(UUID().uuidString)")!)
        await model.reload()

        await model.loadLookPreviews(for: record)
        let previews = try #require(model.lookPreviews[record.id])
        // Its own camera and the three every drawer starts with, at least; never one that has not been found.
        #expect(previews.count == ScrapbookModel.looks(for: record).count && previews.count >= 4)
        let mono = Pixels(try #require(previews["bw-rangefinder"])), colour = Pixels(try #require(previews["pink-compact"]))
        let m = mono.rgb(mono.width / 2, mono.height - 8), c = colour.rgb(colour.width / 2, colour.height - 8)
        #expect(abs(m.r - m.g) <= 3 && c.g > c.r + 20, "the previews really are different looks")

        await model.write("  Mum's kitchen, Sunday  ", on: record.id)
        #expect(model.records.first?.caption == "Mum's kitchen, Sunday")
        #expect(await PhotoLibrary(directory: await library.originalURL(for: record).deletingLastPathComponent().deletingLastPathComponent()).all().first?.caption == "Mum's kitchen, Sunday")
        await model.write("   ", on: record.id)
        #expect(model.records.first?.caption == nil, "writing nothing rubs it out")
    }
}
