import CoreGraphics
import CoreImage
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

    @Test(arguments: [0, 1, 2, 3])
    func fullFrameRestoresTheOriginalInsideAWideLook(turns: Int) throws {
        var edits = Edits()
        edits.quarterTurns = turns
        edits.brightness = 0.25
        edits.effect = -0.5
        edits.aspect = 2.39
        edits.zoom = 2
        edits.centreX = 0.8
        edits.centreY = 0.1
        edits.showFullFrame(of: landscape)
        let size = turns % 2 == 0 ? landscape : CGSize(width: 600, height: 800)
        #expect(edits.cropRect(in: size) == CGRect(origin: .zero, size: size))
        #expect(edits.centreX == 0.5 && edits.centreY == 0.5)
        #expect(edits.quarterTurns == turns && edits.brightness == 0.25 && edits.effect == -0.5)
        let record = PhotoRecord(id: UUID(), capturedAt: .now, cameraID: "pink-compact",
                                 lookID: PackCamera.blockbuster.rawValue, flashFired: false, dateStampOn: false,
                                 originalFilename: "scene.heic", edits: edits)
        #expect(record.renderRequest.keepsShape)
        let image = try renderer.finished(originalAt: fixture("scene.heic"), look: PackLook(camera: .blockbuster),
                                          request: record.renderRequest, edits: edits)
        #expect(abs(Double(image.width) / Double(image.height) - size.width / size.height) < 0.001)
    }

    @Test func turningAFullFrameKeepsEveryEdgeButTurningACropKeepsItsShape() {
        var edits = Edits()
        edits.turn(originalSize: landscape)
        #expect(edits.aspect == nil)
        edits.showFullFrame(of: landscape)
        #expect(edits.aspect == 0.75)
        edits.turn(originalSize: landscape)
        #expect(edits.aspect == 4.0 / 3)
        edits.aspect = 2.39
        edits.turn(originalSize: landscape)
        #expect(edits.aspect == 2.39)
        edits.turn(originalSize: nil)
        #expect(edits.quarterTurns == 0)
    }

    @Test func aSquareCropIsTheLargestCentredSquare() {
        var edits = Edits(); edits.aspect = 1
        #expect(edits.cropRect(in: landscape) == CGRect(x: 100, y: 0, width: 600, height: 600))
    }

    @Test func aShapeLandsThePicturesOwnWayUpAndStandsOnEndWhenPickedAgain() {
        let portrait = CGSize(width: 600, height: 800)
        for shape in [4.0 / 3, 1.5, 16.0 / 9] {
            var edits = Edits()
            #expect(!edits.isShaped(shape))
            edits.aspect = edits.nextAspect(shape, picture: portrait)
            #expect(edits.aspect == 1 / shape)
            edits.aspect = edits.nextAspect(shape, picture: portrait)
            #expect(edits.aspect == shape && edits.isShaped(shape))
            edits.aspect = edits.nextAspect(shape, picture: portrait)
            #expect(edits.aspect == 1 / shape && edits.isShaped(shape))
        }
        // From a sideways photo, two taps give an upright crop without turning the picture.
        var edits = Edits()
        edits.aspect = edits.nextAspect(1.5, picture: landscape)
        #expect(edits.aspect == 1.5)
        edits.aspect = edits.nextAspect(1.5, picture: landscape)
        #expect(edits.cropRect(in: landscape) == CGRect(x: 200, y: 0, width: 400, height: 600))
        #expect(edits.quarterTurns == 0)
        // Another shape starts afresh from the picture, whichever way the last one stood.
        #expect(!edits.isShaped(4.0 / 3))
        #expect(edits.nextAspect(4.0 / 3, picture: landscape) == 4.0 / 3)
    }

    @Test func aShapeFollowsATurnedPictureAndASquareStaysSquare() {
        var edits = Edits()
        edits.quarterTurns = 1
        #expect(edits.nextAspect(1.5, picture: landscape) == 1 / 1.5)
        #expect(edits.nextAspect(1.5, picture: nil) == 1.5)
        edits.aspect = 1
        #expect(edits.nextAspect(1, picture: landscape) == 1)
        #expect(edits.isShaped(1) && !edits.isShaped(4.0 / 3))
    }

    @Test func spokenRulerStepsComeBackExactlyToRest() {
        var edits = Edits()
        for _ in 0..<3 { edits.brightness = RulerDial.nudged(edits.brightness, by: 1) }
        #expect(abs(edits.brightness - 0.3) < 1e-12)
        for _ in 0..<3 { edits.brightness = RulerDial.nudged(edits.brightness, by: -1) }
        #expect(edits.brightness == 0 && edits.isUntouched)
        // A finger can leave it between marks; the next steps still find rest.
        var value = 0.37
        for _ in 0..<4 { value = RulerDial.nudged(value, by: -1) }
        #expect(value == 0)
        #expect(RulerDial.nudged(1, by: 1) == 1 && RulerDial.nudged(-1, by: -1) == -1)
        // A ruler that rests off centre behaves the same.
        value = 1
        for _ in 0..<5 { value = RulerDial.nudged(value, by: 1, in: 0.5...3, resting: 1) }
        for _ in 0..<5 { value = RulerDial.nudged(value, by: -1, in: 0.5...3, resting: 1) }
        #expect(value == 1)
    }

    @Test func aPushAtTheBenchNeverDealsOrPutsAwayThePrint() {
        let pushes = [CGSize(width: 300, height: 0), CGSize(width: -300, height: 20), CGSize(width: 0, height: 400)]
        for push in pushes {
            #expect(PrintRelease.decide(push, atBench: true, writing: false) == .springBack)
            let give = PrintRelease.give(push)
            #expect(abs(give.width) < 12 && abs(give.height) < 12)
        }
        #expect(PrintRelease.give(.zero) == .zero)
        // Away from the bench the same pushes do what they always did.
        #expect(PrintRelease.decide(pushes[0], atBench: false, writing: false) == .deal(-1))
        #expect(PrintRelease.decide(pushes[1], atBench: false, writing: false) == .deal(1))
        #expect(PrintRelease.decide(pushes[2], atBench: false, writing: false) == .putDown)
        #expect(PrintRelease.decide(CGSize(width: 80, height: 100), atBench: false, writing: false) == .springBack)
    }

    /// Missing a corner of the print by a hair used to put away the print, the bench and all.
    @Test func aTapBesideThePrintAtTheBenchDoesNothing() {
        #expect(PrintRelease.besideTap(atBench: true, writing: false) == .springBack)
        #expect(PrintRelease.besideTap(atBench: false, writing: false) == .putDown)
        for atBench in [false, true] { #expect(PrintRelease.besideTap(atBench: atBench, writing: true) == .liftPen) }
    }

    @Test(arguments: [false, true])
    func aPushWhileWritingOnlyLiftsThePen(atBench: Bool) {
        #expect(PrintRelease.decide(CGSize(width: 0, height: 200), atBench: atBench, writing: true) == .liftPen)
        #expect(PrintRelease.decide(CGSize(width: 300, height: 0), atBench: atBench, writing: true) == .springBack)
    }

    @Test func firstDragOnPopprintStartsWithTheVisibleSquare() {
        var record = PhotoRecord(id: UUID(), capturedAt: .now, cameraID: "pink-compact", lookID: "instant",
                                 flashFired: false, dateStampOn: false, originalFilename: "test.heic")
        let frame = record.framingEdits
        #expect(frame.cropRect(in: landscape) == CGRect(x: 100, y: 0, width: 600, height: 600))
        let moved = frame.gestured(pinch: 1, drag: CGSize(width: 50, height: 0),
                                   shown: CGSize(width: 300, height: 300), picture: landscape)
        #expect(moved.cropRect(in: landscape) == CGRect(x: 0, y: 0, width: 600, height: 600))
        #expect(record.edits == nil)
        var wide = Edits()
        wide.aspect = 16.0 / 9
        record.edits = wide
        #expect(record.framingEdits == wide)
    }

    @Test func lensControlsStayWithTheirOwnLookWhileComparingPrints() {
        let marquee = PackCamera.blockbuster.rawValue, nocturne = PackCamera.midnight.rawValue
        var print = PhotoRecord(id: UUID(), capturedAt: .now, cameraID: marquee, lookID: marquee,
                                flashFired: false, dateStampOn: false, originalFilename: "test.heic")
        var edits = Edits()
        edits.effect = -1
        edits.warmth = 0.2
        edits.brightness = 0.4
        edits.aspect = 1.5
        edits.zoom = 2
        print.edits = edits
        var choices = LookChoices()
        #expect(choices.effect(for: nocturne, on: print) == 0)
        choices.select(nocturne, on: &print)
        #expect(print.renderRequest.effect == 0)
        print.edits?.effect = 0.65
        choices.select("pink-compact", on: &print)
        #expect(print.renderRequest.effect == 0)
        print.edits?.effect = 0.25
        choices.select("disposable", on: &print)
        #expect(print.renderRequest.effect == 0.25)
        #expect(choices.effect(for: marquee, on: print) == -1)
        choices.select(marquee, on: &print)
        #expect(print.edits == edits)
        choices.select(nocturne, on: &print)
        #expect(print.renderRequest.effect == 0.65)
        #expect(print.cameraID == marquee)
        let other = PhotoRecord(id: UUID(), capturedAt: .now, cameraID: "instant", lookID: "instant",
                                flashFired: false, dateStampOn: false, originalFilename: "other.heic")
        #expect(choices.effect(for: marquee, on: other) == 0)
    }

    @Test func lookSheetReusesOneDevelopedSourceUntilDiscarded() async throws {
        let folder = tempDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("sample.heic")
        try FileManager.default.copyItem(at: fixture("scene.heic"), to: file)
        let worker = Thumbnailer()
        var record = PhotoRecord(id: UUID(), capturedAt: .now, cameraID: "instant", lookID: "instant",
                                 flashFired: false, dateStampOn: false, originalFilename: file.lastPathComponent)
        let square = try #require(await worker.render(record: record, originalAt: file, longEdge: 240,
                                                      from: 900, keepDeveloped: true))
        #expect(square.width == 240 && square.height == 240)
        try FileManager.default.removeItem(at: file)
        record.lookID = PackCamera.blockbuster.rawValue
        let wide = try #require(await worker.render(record: record, originalAt: file, longEdge: 240,
                                                    from: 900, keepDeveloped: true))
        #expect(wide.width == 240 && (100...101).contains(wide.height))
        await worker.discardDeveloped()
        let missing = await worker.render(record: record, originalAt: file, longEdge: 240, from: 900, keepDeveloped: true)
        #expect(missing == nil)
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

    @Test func simultaneousPinchAndPanUseTheDisplayedScale() {
        let moved = Edits().gestured(pinch: 2, drag: CGSize(width: 40, height: -30), shown: shown, picture: landscape)
        #expect(moved.centreX == 0.45)
        #expect(moved.centreY == 0.55)
    }

    @Test func turnFollowsTheSubjectInsideACrop() {
        var edits = Edits()
        edits.zoom = 2
        edits.centreX = 0.25
        edits.centreY = 0.25
        let initial = edits
        edits.turn(originalSize: landscape)
        #expect(edits.centreX == 0.75 && edits.centreY == 0.25)
        for _ in 0..<3 { edits.turn(originalSize: landscape) }
        #expect(edits == initial)
    }

    @Test(arguments: [2.39, 4.0 / 3])
    func resetRestoresThePortraitCameraFrame(gate: Double) async throws {
        let directory = tempDirectory()
        let initial = FinderPose(clockwiseTurns: 1).crop(nil, gate: gate)
        let library = PhotoLibrary(directory: directory)
        let shot = try await library.add(original: Data([1]), fileExtension: "heic", capturedAt: .now,
                                         cameraID: PackCamera.blockbuster.rawValue, flashFired: false, dateStampOn: true, edits: initial)
        var record = try #require(await PhotoLibrary(directory: directory).all().first)
        #expect(!record.canResetPrint)
        record.dateStampOn = false
        #expect(record.canResetPrint)
        var edits = Edits()
        edits.zoom = 2
        edits.brightness = 0.3
        edits.straighten = 8
        edits.restoreFrame(aspect: record.captureAspect)
        #expect(edits.brightness == 0.3 && edits.zoom == 1 && edits.straighten == 0)
        #expect(edits.aspect == 1 / gate)
        record.edits = edits
        var choices = LookChoices()
        choices.reset(&record)
        #expect(record.edits == shot.edits)
        #expect(record.dateStampOn && !record.canResetPrint)
    }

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

    @Test func twistSnapsBothWaysAndKeepsTheSelectedSubject() throws {
        var edits = Edits()
        edits.zoom = 2
        edits.centreX = 0.25
        edits.centreY = 0.375
        edits.aspect = 2
        let original = edits
        var gesture = PrintTwist()
        gesture.update(degrees: 97.3)
        gesture.update(degrees: 101)
        edits.twist(by: gesture.delta)
        #expect(edits.straighten == 0 && edits.quarterTurns == 1 && edits.aspect == 0.5)
        #expect(edits.centreX == 0.625 && edits.centreY == 0.25 && edits.zoom == 2)
        gesture.update(degrees: -93)
        edits.twist(by: gesture.delta)
        #expect(edits == original)
        gesture.update(degrees: 1)
        #expect(gesture.delta == 0)
        gesture.update(degrees: -7.5)
        edits.twist(by: gesture.delta)
        #expect(edits.straighten == -7.5 && edits.light == Edits())
        let data = try JSONEncoder().encode(edits)
        #expect(try JSONDecoder().decode(Edits.self, from: data) == edits)
        #expect(try JSONDecoder().decode(Edits.self, from: Data("{}".utf8)).straighten == 0)
        edits.showFullFrame(of: landscape)
        #expect(edits.straighten == 0 && edits.zoom == 1)
    }

    @Test(arguments: [-112.0, -45, -5, 0, 10, 45, 87, 181])
    func tiltedCropFillsEveryCorner(degrees: Double) {
        let source = CIImage(color: .white).cropped(to: CGRect(origin: .zero, size: landscape))
        var edits = Edits()
        edits.aspect = 2.39
        edits.zoom = 1.5
        edits.centreX = 0
        edits.centreY = 1
        edits.twist(by: degrees)
        let output = LookRenderer.apply(edits, to: source)
        #expect(output.extent.origin == .zero)
        let p = Pixels(output)
        for x in [0, p.width - 1] {
            for y in [0, p.height - 1] { #expect(p.rgb(x, y).r == 255) }
        }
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

    @Test func localLightRulersProtectTheOtherEndOfTheScale() {
        func ramp(_ shadows: Double, _ highlights: Double) -> [Float] {
            let table = LookRenderer.toneTable(brightness: 0, contrast: 0, warmth: 0,
                                                shadows: shadows, highlights: highlights)
            return table.withUnsafeBytes { bytes in
                let values = bytes.bindMemory(to: Float.self)
                return (0..<32).map { values[$0 * (32 * 32 + 32 + 1) * 4] }
            }
        }
        let normal = ramp(0, 0), opened = ramp(1, 0), held = ramp(0, -1)
        #expect(opened[6] > normal[6] + 0.10 && opened[25] == normal[25])
        #expect(held[25] < normal[25] - 0.10 && held[6] == normal[6])
        #expect(ramp(-1, 0)[6] < normal[6] - 0.06)
        #expect(ramp(0, 1)[25] > normal[25] + 0.06)
        for low in [-1.0, 1.0] {
            for high in [-1.0, 1.0] {
                let values = ramp(low, high)
                #expect(values.first == 0 && values.last == 1)
                #expect(zip(values, values.dropFirst()).allSatisfy { $0 < $1 })
            }
        }
    }

    @Test func lightRulersSurviveOldFilesCameraSettingsAndOverlappingEdits() throws {
        let old = try JSONDecoder().decode(Edits.self, from: Data(#"{"brightness":0.1}"#.utf8))
        #expect(old.shadows == 0 && old.highlights == 0)
        let settings = try JSONDecoder().decode(Edits.self, from: Data(#"{"shadows":2,"highlights":-2}"#.utf8))
        #expect(settings.shadows == 1 && settings.highlights == -1)
        #expect(settings.light == settings)
        let original = PhotoRecord(id: UUID(), capturedAt: .now, cameraID: "pink-compact",
                                   lookID: "pink-compact", flashFired: false, dateStampOn: false,
                                   originalFilename: "scene.heic", edits: old)
        var updated = original
        var first = old, second = old
        first.shadows = 0.65
        second.highlights = -0.4
        updated.applyEdits(first, from: original)
        updated.applyEdits(second, from: original)
        let data = try JSONEncoder().encode(updated)
        let saved = try JSONDecoder().decode(PhotoRecord.self, from: data)
        #expect(saved.edits?.shadows == 0.65 && saved.edits?.highlights == -0.4)
        #expect(saved.edits?.brightness == 0.1)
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
        var edits = Edits(); edits.brightness = 0.4; edits.quarterTurns = 3; edits.aspect = 1; edits.straighten = -3.5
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
        await model.loadPictureSize(for: record)
        await model.loadWhole(for: record)
        #expect(model.wholeImage(for: record) != nil)
        var panned = record
        panned.edits = Edits()
        panned.edits?.zoom = 2
        panned.edits?.centreX = 0.4
        #expect(model.wholeImage(for: panned) != nil)
        panned.edits?.quarterTurns = 1
        #expect(model.wholeImage(for: panned) == nil)
        var pending = record
        pending.lookID = "bw-rangefinder"
        #expect(model.wholeImage(for: pending) == nil)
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
        await model.toggleCaption(on: record.id)
        let hidden = try #require(await PhotoLibrary(directory: await library.originalURL(for: record).deletingLastPathComponent().deletingLastPathComponent()).all().first)
        #expect(!hidden.showsCaption && hidden.caption == "Mum's kitchen, Sunday")
        await model.toggleCaption(on: record.id)
        #expect(model.records.first?.showsCaption == true && model.records.first?.caption == hidden.caption)
        await model.write("   ", on: record.id)
        await model.toggleCaption(on: record.id)
        #expect(model.records.first?.showsCaption == false)
        #expect(model.records.first?.caption == nil, "writing nothing rubs it out")
    }
}
