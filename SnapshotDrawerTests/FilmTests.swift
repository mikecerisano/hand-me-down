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
        var request = request(film: SceneLight.engine, light: FinderLight(levels: try levels(shown).levels, match: 1))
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
