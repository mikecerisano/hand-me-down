import CoreImage
import Foundation
import Testing
@testable import SnapshotDrawer

private final class BundleToken {}

func fixture(_ name: String) -> URL {
    let parts = name.split(separator: ".")
    return Bundle(for: BundleToken.self).url(forResource: String(parts[0]), withExtension: String(parts[1]))!
}

/// RGBA8 pixels with row 0 at the top.
struct Pixels {
    let width: Int, height: Int
    let bytes: [UInt8]

    init(_ image: CGImage) {
        width = image.width; height = image.height
        var buffer = [UInt8](repeating: 0, count: width * height * 4)
        let context = CGContext(data: &buffer, width: width, height: height, bitsPerComponent: 8,
                                bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        bytes = buffer
    }

    init(_ image: CIImage) {
        self.init(LookRenderer.context.createCGImage(image, from: image.extent.integral)!)
    }

    func rgb(_ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int) {
        let i = (y * width + x) * 4
        return (Int(bytes[i]), Int(bytes[i + 1]), Int(bytes[i + 2]))
    }

    /// Mean brightness (0...255) of a square of the given half-size around a point.
    func brightness(aroundX cx: Int, y cy: Int, half: Int = 10) -> Double {
        var sum = 0, count = 0
        for y in (cy - half)...(cy + half) { for x in (cx - half)...(cx + half) {
            let p = rgb(x, y); sum += p.r + p.g + p.b; count += 3
        } }
        return Double(sum) / Double(count)
    }

    func mean(xRange: Range<Int>, yRange: Range<Int>) -> (r: Double, g: Double, b: Double) {
        var r = 0, g = 0, b = 0
        for y in yRange { for x in xRange { let p = rgb(x, y); r += p.r; g += p.g; b += p.b } }
        let n = Double(xRange.count * yRange.count)
        return (Double(r) / n, Double(g) / n, Double(b) / n)
    }

    func crop(x: Int, y: Int, size: Int) -> [UInt8] {
        (y..<(y + size)).flatMap { row in Array(bytes[((row * width + x) * 4)..<((row * width + x + size) * 4)]) }
    }

    /// Counts pixels within `tolerance` per channel of a colour, in the bottom-right corner region.
    func countNear(r: Int, g: Int, b: Int, tolerance: Int, widthFraction: Double, heightFraction: Double) -> Int {
        var count = 0
        for y in Int(Double(height) * (1 - heightFraction))..<height {
            for x in Int(Double(width) * (1 - widthFraction))..<width {
                let p = rgb(x, y)
                if abs(p.r - r) <= tolerance, abs(p.g - g) <= tolerance, abs(p.b - b) <= tolerance { count += 1 }
            }
        }
        return count
    }
}

private let renderer = LookRenderer()
private let look = PinkCompactLook()
private let stampDate = Date(timeIntervalSince1970: 1_199_188_800) // 1 Jan 2008, midday UTC
private func request(flash: Bool = false, stamp: Bool = false, seed: UInt64 = 7) -> RenderRequest {
    RenderRequest(flashFired: flash, dateStamp: stamp ? stampDate : nil, seed: seed)
}
private func grey(_ value: CGFloat = 0.5) -> CIImage {
    CIImage(color: CIColor(red: value, green: value, blue: value)).cropped(to: CGRect(x: 0, y: 0, width: 800, height: 600))
}

@Suite struct LookTests {
    @Test func backlightNeedsBothShadeAndABrightBackground() {
        let frame = CGRect(x: 0, y: 0, width: 400, height: 300)
        let wall = CIImage(color: CIColor(red: 0.9, green: 0.92, blue: 0.96)).cropped(to: frame)
        let shade = CIImage(color: CIColor(red: 0.35, green: 0.21, blue: 0.15)).cropped(to: frame)
        let lamp = wall.cropped(to: CGRect(x: 198, y: 148, width: 4, height: 4))
        for scene in [wall, shade, lamp.composited(over: shade)] {
            let p = Pixels(scene).rgb(150, 140)
            let q = Pixels(Stage.balanceBacklight(scene)).rgb(150, 140)
            #expect(abs(p.r - q.r) + abs(p.g - q.g) + abs(p.b - q.b) <= 3)
        }
        let subject = shade.cropped(to: CGRect(x: 100, y: 0, width: 200, height: 280))
        let scene = subject.composited(over: wall)
        let original = Pixels(scene)
        let filled = Pixels(LookRenderer.apply(nil, to: scene, balanceBacklight: true))
        let p = original.rgb(160, 140), q = filled.rgb(160, 140)
        #expect(q.g > p.g + 15)
        #expect(abs(Double(p.r) / Double(p.g) - Double(q.r) / Double(q.g)) < 0.05)
        #expect(filled.rgb(5, 140).b < original.rgb(5, 140).b)
        #expect(filled.rgb(99, 140).b == filled.rgb(5, 140).b)
    }

    @Test func backlightPreservesLegacyAndFlashExposures() throws {
        func photo(flash: Bool) -> PhotoRecord {
            PhotoRecord(id: UUID(), capturedAt: .now, cameraID: "pink-compact", lookID: "pink-compact",
                        flashFired: flash, dateStampOn: false, originalFilename: "fixture.heic")
        }
        let legacyData = try JSONEncoder().encode(photo(flash: false))
        let legacy = try JSONDecoder().decode(PhotoRecord.self, from: legacyData)
        #expect(!legacy.renderRequest.balanceBacklight)
        var lit = photo(flash: true)
        lit.balanceBacklight = true
        #expect(!lit.renderRequest.balanceBacklight)
    }

    @Test(arguments: ["portrait.dng", "scene.heic"])
    func finishedLongEdgeIs3000(name: String) throws {
        let url = fixture(name)
        let original = try renderer.develop(originalAt: url).extent
        let finished = try renderer.finished(originalAt: url, look: look, request: request())
        #expect(max(finished.width, finished.height) == 3000)
        let before = original.width / original.height
        let after = CGFloat(finished.width) / CGFloat(finished.height)
        #expect(abs(before - after) / before < 0.01)
    }

    @Test func sameSeedSamePixels() throws {
        let a = Pixels(try renderer.finished(originalAt: fixture("scene.heic"), look: look, request: request(seed: 7)))
        let b = Pixels(try renderer.finished(originalAt: fixture("scene.heic"), look: look, request: request(seed: 7)))
        #expect(a.crop(x: 400, y: 300, size: 64) == b.crop(x: 400, y: 300, size: 64))
    }

    @Test func differentSeedDifferentPixels() throws {
        let a = Pixels(try renderer.finished(originalAt: fixture("scene.heic"), look: look, request: request(seed: 7)))
        let b = Pixels(try renderer.finished(originalAt: fixture("scene.heic"), look: look, request: request(seed: 8)))
        #expect(a.crop(x: 400, y: 300, size: 64) != b.crop(x: 400, y: 300, size: 64))
    }

    @Test func highlightsClip() {
        // A horizontal ramp from black (x = 0) to white (x = 999).
        let ramp = CIFilter(name: "CILinearGradient", parameters: [
            "inputPoint0": CIVector(x: 0, y: 0), "inputPoint1": CIVector(x: 999, y: 0),
            "inputColor0": CIColor.black, "inputColor1": CIColor.white,
        ])!.outputImage!.cropped(to: CGRect(x: 0, y: 0, width: 1000, height: 20))
        let pixels = Pixels(PinkCompactLook.clipHighlights(ramp))
        // Everything that went in at 0.93 or brighter comes out pure white: no gentle roll-off.
        for x in 935..<1000 { #expect(pixels.rgb(x, 10).r == 255, "x=\(x)") }
        #expect(pixels.rgb(500, 10).r < 150)
        #expect(pixels.rgb(850, 10).r < 255)
    }

    @Test func stampOnPutsOrangeBottomRight() throws {
        let on = Pixels(try renderer.finished(originalAt: fixture("scene.heic"), look: look, request: request(stamp: true)))
        let off = Pixels(try renderer.finished(originalAt: fixture("scene.heic"), look: look, request: request(stamp: false)))
        #expect(on.countNear(r: 0xFF, g: 0x8A, b: 0x1F, tolerance: 12, widthFraction: 0.15, heightFraction: 0.08) > 200)
        #expect(off.countNear(r: 0xFF, g: 0x8A, b: 0x1F, tolerance: 12, widthFraction: 0.15, heightFraction: 0.08) == 0)
    }

    @Test func flashChangesCentreNotJustGlobally() {
        func ratio(flash: Bool) -> Double {
            let p = Pixels(look.treatment(grey(), request(flash: flash)))
            return p.brightness(aroundX: 400, y: 300) / p.brightness(aroundX: 30, y: 30)
        }
        #expect(ratio(flash: true) > ratio(flash: false) * 1.15)
    }

    @Test(arguments: ["portrait.dng", "scene.heic"])
    func rawAndProcessedBothRender(name: String) throws {
        let finished = Pixels(try renderer.finished(originalAt: fixture(name), look: look, request: request()))
        // Not blank: the picture has real variation in it.
        let centre = finished.brightness(aroundX: finished.width / 2, y: finished.height / 2)
        let corner = finished.brightness(aroundX: 40, y: 40)
        #expect(abs(centre - corner) > 5)
    }

    @Test func previewMatchesFinishedColour() throws {
        let url = fixture("scene.heic")
        let frame = try renderer.develop(originalAt: url)
        let preview = Pixels(renderer.preview(frame: frame, look: look, lcdSize: CGSize(width: 640, height: 480), request: request()))
        let finished = Pixels(try renderer.finished(originalAt: url, look: look, request: request()))
        // Compare the middle half of each, which avoids the stamp and the darkest vignette.
        let p = preview.mean(xRange: (preview.width / 4)..<(preview.width * 3 / 4), yRange: (preview.height / 4)..<(preview.height * 3 / 4))
        let f = finished.mean(xRange: (finished.width / 4)..<(finished.width * 3 / 4), yRange: (finished.height / 4)..<(finished.height * 3 / 4))
        #expect(abs(p.r - f.r) / 255 < 0.04)
        #expect(abs(p.g - f.g) / 255 < 0.04)
        #expect(abs(p.b - f.b) / 255 < 0.04)
    }

    @Test func unknownLookFallsBackToPinkCompact() {
        #expect(LookRegistry.look(id: "unknown").id == "pink-compact")
        #expect(LookRegistry.look(id: "pink-compact").id == "pink-compact")
    }

    /// Found on a real phone: RAW handed straight to the look pipeline came out yellow and blown out,
    /// because that pipeline works in display-referred colour and RAW development does not.
    /// The synthetic file does not trigger it (a real phone RAW carries extra tone data), so the bundled
    /// file guards the ordinary case and a real file can be checked by setting TEST_RUNNER_REAL_RAW to its path.
    @Test(arguments: [fixture("portrait.dng")] + (ProcessInfo.processInfo.environment["REAL_RAW"].map { [URL(fileURLWithPath: $0)] } ?? []))
    func developedRAWMatchesThePlainSystemDevelopment(url: URL) throws {
        let reference = CIRAWFilter(imageURL: url)!.outputImage!
        let scale = 600 / max(reference.extent.width, reference.extent.height)
        let small = reference.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let expected = Pixels(CIContext().createCGImage(small, from: small.extent.integral, format: .RGBA8,
                                                        colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)!)
        let developed = try renderer.develop(originalAt: url)
        let ourScale = 600 / max(developed.extent.width, developed.extent.height)
        let ours = Pixels(developed.transformed(by: CGAffineTransform(scaleX: ourScale, y: ourScale)))
        for (fx, fy) in [(0.2, 0.15), (0.5, 0.55), (0.2, 0.65), (0.75, 0.8), (0.5, 0.9)] {
            let ex = Int(Double(expected.width) * fx), ey = Int(Double(expected.height) * fy)
            let ox = Int(Double(ours.width) * fx), oy = Int(Double(ours.height) * fy)
            let e = expected.mean(xRange: (ex - 6)..<(ex + 6), yRange: (ey - 6)..<(ey + 6))
            let o = ours.mean(xRange: (ox - 6)..<(ox + 6), yRange: (oy - 6)..<(oy + 6))
            #expect(abs(e.r - o.r) < 14 && abs(e.g - o.g) < 14 && abs(e.b - o.b) < 14, "patch \(fx),\(fy): expected \(e), got \(o)")
        }
    }

    @Test func aSmallerDevelopmentCanBeAskedForToSaveWork() throws {
        let small = try renderer.develop(originalAt: fixture("portrait.dng"), longEdge: 200)
        #expect(max(small.extent.width, small.extent.height) <= 420)
        #expect(max(small.extent.width, small.extent.height) >= 190)
    }
}
