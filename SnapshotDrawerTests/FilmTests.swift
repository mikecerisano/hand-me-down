import CoreImage
import Foundation
import Testing
@testable import SnapshotDrawer

/// The film engine, and that nothing taken before it changes.
@Suite struct FilmTests {
    private let renderer = LookRenderer()

    private func flat(_ r: Float, _ g: Float, _ b: Float) -> CIImage {
        let side = 32
        var pixels = [Float]()
        for _ in 0..<side * side { pixels += [r, g, b, 1] }
        return CIImage(bitmapData: pixels.withUnsafeBufferPointer { Data(buffer: $0) }, bytesPerRow: side * 16,
                       size: CGSize(width: side, height: side), format: .RGBAf, colorSpace: nil)
    }
    private func middle(_ image: CIImage) -> [Float] {
        var pixel = [Float](repeating: 0, count: 4)
        LookRenderer.context.render(image, toBitmap: &pixel, rowBytes: 16,
                                    bounds: CGRect(x: image.extent.midX.rounded(), y: image.extent.midY.rounded(), width: 1, height: 1),
                                    format: .RGBAf, colorSpace: nil)
        return pixel
    }
    private func request(film: Int?, flash: Bool = false, light: FinderLight? = nil) -> RenderRequest {
        var request = RenderRequest(flashFired: flash, seed: 7, finderLight: light)
        request.film = film
        return request
    }

    @Test(arguments: [Float(0.02), 0.18, 0.9, 4, 12])
    func lightSurvivesBeingFoldedIntoAPicture(_ light: Float) {
        let folded = SceneLight.fold(flat(light, light * 0.7, light * 0.4))
        let back = middle(SceneLight.unfold(folded))
        for (got, wanted) in zip(back, [light, light * 0.7, light * 0.4]) {
            #expect(abs(got - wanted) < max(0.004, wanted * 0.06), "\(wanted) came back as \(got)")
        }
    }

    /// Core Image once took one step of the unfolding for another, but only on a picture not yet drawn.
    @Test func unfoldingAnUndrawnPictureIsTheSame() throws {
        let picture = flat(0.8, 0.78, 0.74)
        let lazy = Stage.balanceBacklight(picture)
        let drawn = middle(lazy)
        let a = middle(SceneLight.unfold(lazy)), b = middle(SceneLight.unfold(flat(drawn[0], drawn[1], drawn[2])))
        for i in 0..<3 { #expect(abs(a[i] - b[i]) < 0.02) }
    }

    @Test func aBrighterLampIsNeverDarkerAndEndsNearWhite() {
        let film = Film()
        var last: Float = 0
        for stop in stride(from: Float(-6), through: 7, by: 0.5) {
            let out = film.print(film.negative(.init(repeating: 0.18 * powf(2, stop))))
            #expect(out.y >= last - 0.001)
            last = out.y
        }
        let lamp = film.print(film.negative(.init(12, 7, 0)))
        #expect(lamp.min() > 0.85, "a bright warm lamp is cream, not neon: \(lamp)")
    }

    @Test func photosFromBeforeTheFilmKeepTheirDevelopment() {
        let look = DisposableLook(), light = FinderLight(levels: [20, 60, 90, 120, 180], match: 1)
        #expect(request(film: nil, light: light).development(for: look) == .finder(light, quiet: false))
        #expect(request(film: nil, flash: true).development(for: look) == .standard)
        #expect(request(film: 1, light: light).development(for: look) == .film(light, flash: false))
        #expect(request(film: 1, light: light).development(for: PinkCompactLook()) == .finder(light, quiet: false))
        #expect(request(film: 1, light: light).development(for: InstantLook()) == .finder(light, quiet: false))
        #expect(request(film: 2, light: light).development(for: look) == .matched(light, flash: false, faces: true))
        #expect(request(film: 2, light: light).development(for: ToyLook()) == .matched(light, flash: false, faces: false))
    }

    @Test func onlyANewFilmPrintGetsANewName() {
        func key(_ look: String, _ film: Int?) -> String {
            var record = PhotoRecord(id: UUID(uuidString: "11111111-2222-3333-4444-555555555555")!, capturedAt: .distantPast,
                                     cameraID: look, lookID: look, flashFired: false, dateStampOn: false, originalFilename: "one.dng")
            record.film = film
            return PrintCache.drawing(record)
        }
        #expect(key("disposable", nil) != key("disposable", 1))
        #expect(key("toy", nil) == key("toy", 1))
        #expect(key("toy", 1) != key("toy", 2) && key("disposable", 1) != key("disposable", 2))
    }

    @Test func aNewPhotoIsMarkedAndAnOldRecordIsNot() async throws {
        let folder = tempDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = PhotoLibrary(directory: folder)
        let saved = try await library.add(original: Data(contentsOf: fixture("scene.heic")), fileExtension: "heic", capturedAt: .now,
                                          cameraID: "disposable", flashFired: false, dateStampOn: false)
        #expect(saved.film == SceneLight.engine && saved.renderRequest.film == SceneLight.engine)
        var fields = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(saved)) as? [String: Any])
        fields["film"] = nil
        let old = try JSONDecoder().decode(PhotoRecord.self, from: JSONSerialization.data(withJSONObject: fields))
        #expect(old.film == nil && old.renderRequest.film == nil)
    }

    @Test(arguments: [CGFloat(300), 1000])
    func theFilmIsExposedToMatchTheFinder(_ edge: CGFloat) throws {
        let shown = try #require(FinderLight.measure(FinderMatchTests.finder("portrait.dng", stops: -1.1)))
        let light = FinderLight(levels: shown.levels, match: 1)
        let picture = try renderer.develop(originalAt: fixture("portrait.dng"), longEdge: edge, development: .film(light, flash: false))
        let got = try #require(FinderLight.measure(picture))
        // The ends differ, as the film gets the light without the phone's contrast.
        #expect(abs(Int(got.levels[2]) - Int(shown.levels[2])) <= 14, "finder \(shown.levels), photo \(got.levels)")
    }

    @Test(arguments: ["portrait.dng", "scene.heic"], [false, true])
    func aPrintComesOutWholeWithAndWithoutEdits(_ name: String, _ flash: Bool) throws {
        var edits = Edits()
        edits.aspect = 1
        edits.zoom = 1.5
        edits.brightness = 0.2
        for change in [nil, edits] {
            let print = try renderer.finished(originalAt: fixture(name), look: DisposableLook(), request: request(film: 1, flash: flash), edits: change)
            #expect(max(print.width, print.height) == 3000)
            let levels = try #require(FinderLight.measure(CIImage(cgImage: print))).levels
            #expect(levels[4] > levels[0] + 30, "\(name) \(levels)")
            if change != nil { #expect(print.width == print.height) }
        }
    }

    @Test func aFaceIsNeverLiftedMoreThanALittle() {
        let face = FaceLight.Face(x: 0.25, y: 0.25, width: 0.5, height: 0.5, stops: FaceLight.most)
        let lit = middle(FaceLight.dodge(flat(0.1, 0.1, 0.1), faces: [face]))
        #expect(lit[0] > 0.11 && lit[0] <= 0.1 * powf(2, FaceLight.most) + 0.002)
        #expect(abs(lit[0] - lit[2]) < 0.001, "all three colours rise together")
    }

    // MARK: What the finder shows is what the photo is

    /// A finder as a phone draws one: from the light the sensor had, with the bright end held back. It is not made
    /// from the phone's development of the RAW, which has too much contrast and is what once burnt the photos out.
    private func finderPicture() throws -> CIImage {
        let raw = try #require(CIRAWFilter(imageURL: fixture("portrait.dng")))
        raw.sharpnessAmount = 0
        raw.boostAmount = 0
        raw.boostShadowAmount = 0
        raw.isGamutMappingEnabled = false
        raw.exposure -= 3
        let sensor = try #require(raw.outputImage)
        // The tone curve is a cube of display values, which are what the picture is once named so.
        let light = try #require(LookRenderer.context.createCGImage(sensor, from: sensor.extent, format: .RGBA16,
                                                                    colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!))
        let held = Stage.cube { c in
            func tone(_ v: Float) -> Float { 0.75 * (1 - expf(-6 * max(0, v))) }
            return (tone(c.r), tone(c.g), tone(c.b))
        }
        let picture = Stage.apply(cube: held, to: CIImage(cgImage: light))
        return CIImage(cgImage: try #require(LookRenderer.context.createCGImage(picture, from: picture.extent)))
    }

    /// From the shadows to the brightest twentieth, not only through the middle: a photo that agreed there
    /// still burnt out a television the finder had shown perfectly well.
    @Test(arguments: LookRegistry.all.map(\.id))
    func aPhotoIsItsFinderFromDarkToBright(_ id: String) throws {
        let look = LookRegistry.look(id: id), shown = try finderPicture()
        var request = request(film: SceneLight.engine, light: .forCapture(shown))
        request.balanceBacklight = true
        let live = LookRenderer.apply(nil, to: look.lens(shown, request), balanceBacklight: true)
        func tones(_ image: CIImage) -> [Int] {
            let p = Pixels(LookRenderer.resize(image, longEdge: 160))
            var all = [Double]()
            // Weighed as the eye and the finder's own meter weigh colours. Counting blue as much as green once
            // failed the toy camera for being colourful.
            for y in 1..<p.height - 1 { for x in 1..<p.width - 1 {
                var sum = 0.0
                for b in y - 1...y + 1 { for a in x - 1...x + 1 {
                    let c = p.rgb(a, b)
                    sum += 0.299 * Double(c.r) + 0.587 * Double(c.g) + 0.114 * Double(c.b)
                } }
                all.append(sum / 9)
            } }
            all.sort()
            return [5, 10, 50, 90, 95].map { Int(all[all.count * $0 / 100]) }
        }
        let finder = tones(renderer.preview(frame: live, look: look, lcdSize: CGSize(width: 1200, height: 900), request: request))
        let photo = tones(CIImage(cgImage: try renderer.finished(originalAt: fixture("portrait.dng"), look: look, request: request)))
        for (a, b) in zip(finder, photo) { #expect(abs(a - b) <= 14, "\(id): finder \(finder), photo \(photo)") }
    }

    /// The finder above, with colours of its own: stronger, and warmer. A photo whose brightness agreed at every
    /// tone still came out with grey walls where the finder's were yellow, and nothing here had noticed.
    private func warmFinder() throws -> CIImage {
        let warm = Stage.cube { c in
            let y = 0.299 * c.r + 0.587 * c.g + 0.114 * c.b
            return (min(1, max(0, (y + (c.r - y) * 1.5) * 1.06)), min(1, max(0, y + (c.g - y) * 1.5)), min(1, max(0, (y + (c.b - y) * 1.5) * 0.86)))
        }
        let picture = Stage.apply(cube: warm, to: try finderPicture())
        return CIImage(cgImage: try #require(LookRenderer.context.createCGImage(picture, from: picture.extent)))
    }

    /// Five steps from least to most of each: brightness, red less blue, and strength of colour. Each is put in
    /// order on its own, as two colours equally bright may trade places without either having changed.
    private func colours(_ image: CIImage) -> [[Double]] {
        let p = Pixels(LookRenderer.resize(image, longEdge: 64))
        var light = [Double](), warmth = [Double](), strength = [Double]()
        for y in 1..<p.height - 1 { for x in 1..<p.width - 1 {
            let c = p.rgb(x, y), r = Double(c.r), g = Double(c.g), b = Double(c.b)
            light.append(0.299 * r + 0.587 * g + 0.114 * b)
            warmth.append(r - b)
            strength.append(max(r, g, b) - min(r, g, b))
        } }
        return [light, warmth, strength].map { all in
            let sorted = all.sorted(), n = sorted.count / 5
            return (0..<5).map { (sorted[$0 * n..<($0 + 1) * n].reduce(0, +) / Double(n)).rounded() }
        }
    }
    private func furthest(_ a: [[Double]], _ b: [[Double]]) -> Double {
        zip(a.joined(), b.joined()).map { abs($0 - $1) }.max() ?? 0
    }

    @Test(arguments: LookRegistry.all.map(\.id))
    func aPhotoIsAsColourfulAsItsFinder(_ id: String) throws {
        let look = LookRegistry.look(id: id), shown = try warmFinder()
        var request = request(film: SceneLight.engine, light: .forCapture(shown))
        request.balanceBacklight = true
        func drawn(_ frame: CIImage) -> [[Double]] {
            let live = LookRenderer.apply(nil, to: look.lens(frame, request), balanceBacklight: true)
            return colours(renderer.preview(frame: live, look: look, lcdSize: CGSize(width: 1200, height: 900), request: request))
        }
        let finder = drawn(shown)
        // The film cameras turn a red nearly as strong as red gets to white within a few steps, so a photo a
        // hair off its finder there lands well off. What the look does with three steps in 255 is allowed for.
        let hair = Stage.cube { c in (max(0, c.r - 3 / 255), max(0, c.g - 3 / 255), max(0, c.b - 3 / 255)) }
        let swing = furthest(finder, drawn(Stage.apply(cube: hair, to: shown)))
        let photo = colours(CIImage(cgImage: try renderer.finished(originalAt: fixture("portrait.dng"), look: look, request: request)))
        #expect(furthest(finder, photo) <= 11 + max(3, swing), "\(id): finder \(finder), photo \(photo), swing \(swing)")
        #expect(swing <= 30, "\(id): \(swing)")
    }

    /// With only five readings to go by, as photos had for a while, a curve squeezed flat through the middle must
    /// not squeeze the colour out as well. These are the readings of a lamplit wall that came out grey.
    @Test func aFlatCurveKeepsTheColourOfAWall() {
        let developing = CIContext(options: [.cacheIntermediates: false]), linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
        let curve = ToneCurve([(0.05, 0.047), (0.13, 0.19), (0.27, 0.43), (0.36, 0.533), (0.5, 0.643)])
        let wall = CIImage(color: CIColor(red: 0.14, green: 0.08, blue: 0.03, colorSpace: linear)!).cropped(to: CGRect(x: 0, y: 0, width: 32, height: 32))
        var pixel = [Float](repeating: 0, count: 4)
        developing.render(curve.apply(to: wall, colour: 1), toBitmap: &pixel, rowBytes: 16,
                          bounds: CGRect(x: 16, y: 16, width: 1, height: 1), format: .RGBAf, colorSpace: linear)
        // The light itself has blue at half of red in display values.
        #expect(pixel[2] / pixel[0] < 0.6, "\(pixel)")
    }

    /// The finder may be a moment older than the photo, and the phone moves in between.
    @Test func aFinderALittleOutOfPlaceStillMatches() throws {
        let shown = try warmFinder(), e = shown.extent
        let moved = shown.cropped(to: e.insetBy(dx: e.width * 0.02, dy: e.height * 0.02).offsetBy(dx: e.width * 0.015, dy: -e.height * 0.015))
        let photo = colours(try renderer.develop(originalAt: fixture("portrait.dng"), longEdge: 900, development: .matched(.forCapture(moved), flash: false, faces: false)))
        #expect(furthest(colours(shown), photo) <= 14, "\(colours(shown)) \(photo)")
    }

    /// Detail in the bright end is what the highlights ruler has to work with.
    @Test func brightDetailIsThereToBringBack() throws {
        // A bright shade with a faint pattern, whose finder showed it as nearly one tone.
        let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!, w = 480, h = 360
        var light = [Float]()
        for y in 0..<h { for x in 0..<w {
            let inside = (160..<320).contains(x) && (90..<270).contains(y), v: Float = inside ? ((x / 4 + y / 4) % 2 == 0 ? 0.62 : 0.52) : 0.05
            light += [v, v * 0.85, v * 0.6, 1]
        } }
        let sensor = CIImage(bitmapData: light.withUnsafeBufferPointer { Data(buffer: $0) }, bytesPerRow: w * 16, size: CGSize(width: w, height: h), format: .RGBAf, colorSpace: linear)
        let flat = CIImage(color: CIColor(red: 0.9, green: 0.85, blue: 0.7)).cropped(to: sensor.extent)
        var out = [Float](repeating: 0, count: w * h * 4)
        CIContext(options: [.cacheIntermediates: false]).render(FinderMatch.detailed(flat, from: sensor), toBitmap: &out, rowBytes: w * 16, bounds: sensor.extent, format: .RGBAf, colorSpace: linear)
        let row = (200..<280).map { out[(180 * w + $0) * 4 + 1] }
        #expect(row.max()! - row.min()! > 0.02, "the pattern is there")
        #expect(row.max()! < 1 && row.min()! > 0.6, "and is only a pattern")
    }

    /// A dim wall the finder shows as a middle tone was covered in blotches, as it lay just above what counted as
    /// dark. What is noise by the RAW's own account is evened out; an edge and a faint pattern stay.
    @Test func aDimWallIsEvenAndEdgesStaySharp() {
        let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!, w = 1200, h = 300
        let noise = SensorNoise(strength: 1.1e-5)
        var random = SystemRandomNumberGenerator(), light = [Float]()
        light.reserveCapacity(w * h * 4)
        for y in 0..<h { for x in 0..<w {
            // Dim wall, a door twice as bright, and a lit part with a weave of a twentieth.
            let v: Float = x < 400 ? 0.0044 : x < 800 ? 0.0088 : (x / 3 + y / 3) % 2 == 0 ? 0.20 : 0.21
            let spread = sqrtf(1.1e-5 * v)
            let hiss = (0..<12).reduce(Float(-6)) { sum, _ in sum + Float.random(in: 0..<1, using: &random) } * spread
            light += [v + hiss, v + hiss, v + hiss, 1]
        } }
        let sensor = CIImage(bitmapData: light.withUnsafeBufferPointer { Data(buffer: $0) }, bytesPerRow: w * 16, size: CGSize(width: w, height: h), format: .RGBAf, colorSpace: linear)
        func drawn(_ image: CIImage) -> (Int, Int) -> Float {
            var out = [Float](repeating: 0, count: w * h * 4)
            CIContext(options: [.cacheIntermediates: false]).render(image, toBitmap: &out, rowBytes: w * 16, bounds: sensor.extent, format: .RGBAf, colorSpace: linear)
            return { out[($1 * w + $0) * 4 + 1] }
        }
        let before = drawn(sensor), after = drawn(noise.evened(sensor))
        func spread(_ at: (Int, Int) -> Float, _ columns: Range<Int>) -> Float {
            let all = columns.flatMap { x in (100..<200).map { at(x, $0) } }, mean = all.reduce(0, +) / Float(all.count)
            return sqrtf(all.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Float(all.count))
        }
        #expect(spread(after, 100..<300) < spread(before, 100..<300) / 3)
        #expect(spread(after, 900..<1100) > spread(before, 900..<1100) * 0.85, "a faint pattern in good light")
        func column(_ x: Int) -> Float { (100..<200).map { after(x, $0) }.reduce(0, +) / 100 }
        #expect(column(403) - column(396) > 0.0044 * 0.8, "the edge of the door: \(column(396)) \(column(403))")
    }

    /// Woods seen through a window in the morning vary hardly more than the noise does, and were once smeared away.
    @Test func faintDetailInDaylightIsNotTakenForNoise() {
        let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!, w = 600, h = 300, strength = 4.4e-5
        var random = SystemRandomNumberGenerator(), light = [Float]()
        for _ in 0..<w * h {
            let v = 0.025 + Float.random(in: -1.7...1.7, using: &random) * sqrtf(Float(strength) * 0.025)
            light += [v, v, v, 1]
        }
        let woods = CIImage(bitmapData: light.withUnsafeBufferPointer { Data(buffer: $0) }, bytesPerRow: w * 16, size: CGSize(width: w, height: h), format: .RGBAf, colorSpace: linear)
        func spread(_ image: CIImage) -> Float {
            var out = [Float](repeating: 0, count: w * h * 4)
            CIContext(options: [.cacheIntermediates: false]).render(image, toBitmap: &out, rowBytes: w * 16, bounds: woods.extent, format: .RGBAf, colorSpace: linear)
            let all = (0..<w * h).map { out[$0 * 4 + 1] }, mean = all.reduce(0, +) / Float(all.count)
            return sqrtf(all.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Float(all.count))
        }
        let before = spread(woods), after = spread(SensorNoise(strength: strength).evened(woods))
        #expect(after > before * 0.85, "\(before) \(after)")
    }

    /// Orange wood and a pink box under a kitchen light went to white on the film cameras, one before the other,
    /// where the red in them came near the top. A little more light may only make them a little paler.
    @Test(arguments: LookRegistry.all.filter { $0.onFilm && $0.id != "bw-rangefinder" }.map(\.id))
    func strongColoursDoNotFallOffIntoWhite(_ id: String) {
        let look = LookRegistry.look(id: id), request = request(film: SceneLight.engine)
        func strength(_ r: Float, _ g: Float, _ b: Float) -> Float {
            let seen = middle(renderer.preview(frame: flat(r, g, b), look: look, lcdSize: CGSize(width: 32, height: 32), request: request))
            return (seen.prefix(3).max()! - seen.prefix(3).min()!) * 255
        }
        for (name, c) in [("wood", (0.90, 0.62, 0.40)), ("box", (0.90, 0.30, 0.58))] as [(String, (Float, Float, Float))] {
            let before = strength(c.0, c.1, c.2), after = strength(c.0 * 1.09, c.1 * 1.09, c.2 * 1.09)
            #expect(after > before * 0.75, "\(id) \(name): \(before) to \(after)")
        }
    }

    /// A dark kitchen wall came out in olive and rust patches: the sensor had caught a trace of red there and no
    /// blue at all. A blue bottle in the shade has little light as the eye counts it, and is still blue.
    @Test func aTraceOfColourIsNotPaintedButABlueBottleIs() {
        let wall = FinderMatch.paint([0.00093, 0.00045, 0], 0.12), bottle = FinderMatch.paint([0.0008, 0.0015, 0.0065], 0.2)
        #expect(wall.max() - wall.min() < 0.05, "\(wall)")
        #expect(bottle.z - bottle.x > 0.15, "\(bottle)")
    }

    @Test func anotherSceneAltogetherIsNotFollowed() throws {
        let shown = try warmFinder(), url = fixture("portrait.dng")
        let turned = shown.transformed(by: CGAffineTransform(scaleX: -1, y: -1))
        let own = try levels(renderer.develop(originalAt: url, longEdge: 480, development: .matched(.forCapture(nil), flash: false, faces: false)))
        let print = try levels(renderer.develop(originalAt: url, longEdge: 480, development: .matched(.forCapture(turned.applyingFilter("CIColorInvert")), flash: false, faces: false)))
        #expect(FinderMatchTests.gap(own, print) < 60, "\(own.levels) \(print.levels)")
    }

    @Test func theFindersPictureIsKeptSmallAndASpoiltOneIsNoHarm() throws {
        let light = FinderLight.forCapture(try warmFinder(), missed: "never")
        let data = try #require(light.picture)
        #expect(data.count < 6000 && light.missed == nil)
        #expect(FinderPicture(data).map { max($0.width, $0.height) } == 64)
        #expect(try JSONDecoder().decode(FinderLight.self, from: JSONEncoder().encode(light)) == light)
        #expect(FinderLight.forCapture(nil, missed: "no frame").missed == "no frame")
        let spoilt = FinderLight(levels: light.levels, match: 1, picture: Data([1, 2, 3]))
        let five = FinderLight(levels: light.levels, match: 1)
        func print(_ l: FinderLight) throws -> [UInt8] { try levels(renderer.develop(originalAt: fixture("portrait.dng"), longEdge: 480, development: .matched(l, flash: false, faces: false))).levels }
        #expect(try print(spoilt) == print(five))
        #expect(String(describing: five) == "SnapshotDrawer.FinderLight(levels: \(five.levels), match: 1)")
    }

    @Test func theToneCurveOnlyEverRisesAndSavesWhiteForLamps() {
        for readings: [(x: Float, y: Float)] in [[(0.1, 0.05), (0.2, 0.2), (0.35, 0.4), (0.5, 0.55), (0.7, 0.7)], [(0.3, 0.3), (0.301, 0.31), (0.31, 0.3), (0.6, 0.9), (0.61, 0.5)], []] {
            let curve = ToneCurve(readings)
            var last: Float = -0.001
            for i in 0...200 {
                let y = curve.value(Float(i) / 100)
                #expect(y >= last - 0.0005 && y <= 1)
                last = y
            }
        }
        #expect(ToneCurve([(0.1, 0.05), (0.35, 0.4), (0.7, 0.7)]).value(0.9) < 0.9)
    }

    /// A dark bedroom with one lamp once came out purple and rust: near black a sensor sees a trace of red and
    /// blue and hardly any green, and lifting each on its own made a stain of it. Light as such a photo had it.
    @Test func whatIsNearlyBlackStaysGreyWhenItIsLifted() {
        // RAW light is developed in a context that works in linear light, unlike the one the looks use.
        let developing = CIContext(options: [.cacheIntermediates: false]), linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
        func toned(_ curve: ToneCurve, _ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> [Float] {
            let light = CIImage(color: CIColor(red: r, green: g, blue: b, colorSpace: linear)!).cropped(to: CGRect(x: 0, y: 0, width: 32, height: 32))
            var pixel = [Float](repeating: 0, count: 4)
            developing.render(curve.apply(to: light, colour: 1), toBitmap: &pixel, rowBytes: 16,
                              bounds: CGRect(x: 16, y: 16, width: 1, height: 1), format: .RGBAf, colorSpace: linear)
            return Array(pixel.prefix(3))
        }
        let bedroom = ToneCurve([(0.0135, 0.016), (0.0163, 0.043), (0.0226, 0.094), (0.0889, 0.29), (0.3265, 0.722)])
        for (r, g, b) in [(0.00007, 0.000002, 0.0002), (0.00016, 0.000002, 0.0003), (0.0003, 0.0001, 0.00045)] as [(CGFloat, CGFloat, CGFloat)] {
            let seen = toned(bedroom, r, g, b)
            #expect(seen.max()! - seen.min()! < 0.04, "\(r) \(g) \(b) became \(seen)")
        }
        // Greys come out where the curve puts them, all the way down.
        for light in [0.0002, 0.0005, 0.002, 0.01, 0.05, 0.3] as [Float] {
            let seen = toned(bedroom, CGFloat(light), CGFloat(light), CGFloat(light))[1], wanted = bedroom.value(powf(light, 1 / 2.2))
            #expect(abs(seen - wanted) < 0.01, "\(light): \(seen), not \(wanted)")
        }
        // Ordinary shadows are not touched: brown wood in the shade is still brown.
        let wood = toned(ToneCurve([(0.1, 0.1), (0.2, 0.3), (0.3, 0.5)]), 0.012, 0.007, 0.003)
        #expect(wood[0] - wood[2] > 0.05, "\(wood)")
    }

    // MARK: The cameras drawn afresh

    static let remade = ["pink-compact", "silver-brick", "disposable", "tough", "superzoom",
                         "cinema-blockbuster", "cinema-storybook", "cinema-midnight", "cinema-dreamscape", "cinema-grindhouse",
                         "instant", "bw-rangefinder", "professional-sitter", "analog-attic", "instant-peel"]

    private func levels(_ image: CIImage) throws -> FinderLight { try #require(FinderLight.measure(image)) }

    @Test(arguments: remade)
    func theFinderIsAsBrightAsThePhoto(_ id: String) throws {
        let look = LookRegistry.look(id: id), url = fixture("scene.heic")
        #expect(look.remade)
        var request = request(film: SceneLight.engine)
        request.balanceBacklight = true
        let scene = try renderer.develop(originalAt: url)
        let live = LookRenderer.apply(nil, to: look.lens(scene, request), balanceBacklight: true)
        let finder = try levels(renderer.preview(frame: live, look: look, lcdSize: CGSize(width: 640, height: 480), request: request))
        let print = try levels(CIImage(cgImage: renderer.finished(originalAt: url, look: look, request: request)))
        #expect(FinderMatchTests.gap(finder, print) <= 6, "\(id): finder \(finder.levels), photo \(print.levels)")
    }

    @Test(arguments: remade)
    func aFlashStillLiftsTheSubject(_ id: String) {
        let look = LookRegistry.look(id: id)
        func sample(_ value: CGFloat, flash: Bool) -> Double {
            let field = CIImage(color: CIColor(red: value, green: value * 0.82, blue: value * 0.70)).cropped(to: CGRect(x: 0, y: 0, width: 320, height: 240))
            var request = RenderRequest(flashFired: flash, seed: 42)
            request.film = SceneLight.engine
            return Pixels(look.treatment(field, request)).mean(xRange: 130..<190, yRange: 90..<150).g
        }
        #expect(sample(0.96, flash: true) > sample(0.60, flash: true) + 6)
        // Film gets the flash in the photo itself. The others add their little bulb's own.
        if !look.onFilm { #expect(sample(0.25, flash: true) > sample(0.25, flash: false) + 6) }
    }

    @Test func noTwoOfThemLookAlike() throws {
        var seen = [String: [Double]]()
        for id in Self.remade {
            let p = Pixels(try renderer.finished(originalAt: fixture("scene.heic"), look: LookRegistry.look(id: id), request: request(film: SceneLight.engine)))
            var colours = [Double]()
            for row in 1...3 { for column in 1...3 {
                let x = p.width * column / 4, y = p.height * row / 4
                let mean = p.mean(xRange: (x - 40)..<(x + 40), yRange: (y - 40)..<(y + 40))
                colours += [mean.r, mean.g, mean.b]
            } }
            for (other, theirs) in seen {
                let distance = zip(colours, theirs).map { abs($0 - $1) }.reduce(0, +)
                #expect(distance > 120, "\(id) looks too much like \(other): \(distance)")
            }
            seen[id] = colours
        }
    }

    @Test func theFisheyeBowsLinesAndKeepsTheCorners() throws {
        try #require(Fisheye.isReady)
        // Black below a line a quarter of the way up, white above it.
        let size = CGRect(x: 0, y: 0, width: 400, height: 300)
        let picture = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 400, height: 75))
            .composited(over: CIImage(color: .white).cropped(to: size))
        func edge(_ image: CIImage, x: Int) -> Int {
            let p = Pixels(image)
            return (2..<p.height - 2).first { p.brightness(aroundX: x, y: p.height - 1 - $0, half: 1) > 128 } ?? 0
        }
        let bent = Fisheye.bend(picture)
        #expect(bent.extent == size)
        #expect(edge(bent, x: 200) < edge(bent, x: 20) - 8, "the middle of a low line is pushed outward")
        let look = LookRegistry.look(id: "tough")
        #expect(edge(look.lens(picture, request(film: nil)), x: 200) == edge(picture, x: 200), "older photos stay straight")
    }

    @MainActor @Test func onlyTheFisheyeAsksForTheWidestLens() async throws {
        let folder = tempDirectory(), name = "wide-\(UUID())"
        let store = try #require(UserDefaults(suiteName: name))
        defer { store.removePersistentDomain(forName: name); try? FileManager.default.removeItem(at: folder) }
        let hardware = FakeCamera()
        let model = CameraModel(camera: hardware, library: PhotoLibrary(directory: folder), reviewDuration: .zero,
                                defaults: store, isolatedLineup: .beta)
        func settles(on wide: Bool) async throws -> Bool {
            for _ in 0..<200 { if await hardware.wide == wide { return true }; try await Task.sleep(for: .milliseconds(5)) }
            return false
        }
        model.select("tough")
        await model.appear()
        #expect(await hardware.wide, "opened with it in hand")
        model.select("disposable")
        #expect(try await settles(on: false))
        model.select("tough")
        #expect(try await settles(on: true))
        await model.disappear()
    }
}
