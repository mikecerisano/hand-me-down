import CoreImage
import Foundation
import Testing
@testable import SnapshotDrawer

private let renderer = LookRenderer()
private let stamp = Date(timeIntervalSince1970: 1_199_188_800)
private func finished(_ id: String, stamped: Bool = false, seed: UInt64 = 7) throws -> Pixels {
    Pixels(try renderer.finished(originalAt: fixture("scene.heic"), look: LookRegistry.look(id: id),
                                 request: RenderRequest(flashFired: false, dateStamp: stamped ? stamp : nil, seed: seed)))
}
private let allIDs = CameraCatalog.all.map(\.id)

@Suite struct AllLooksTests {
    /// Use the same exposure, framing and seed on both paths. Compare patches
    /// rather than individual pixels because grain changes with resolution.
    @Test func finderAndFinishedPrintKeepTheSameFramingAndColour() throws {
        let url = fixture("scene.heic")
        let scene = try renderer.develop(originalAt: url)
        let live = LookRenderer.apply(nil, to: scene, balanceBacklight: true)
        let request = RenderRequest(flashFired: false, seed: 7, balanceBacklight: true)
        for camera in CameraCatalog.all {
            try autoreleasepool {
                let finder = Pixels(renderer.preview(frame: live, look: camera.look,
                    lcdSize: CGSize(width: 640, height: 480), request: request))
                let print = Pixels(try renderer.finished(originalAt: url, look: camera.look, request: request))
                let ratio = Double(finder.width * print.height) / Double(finder.height * print.width)
                #expect(abs(ratio - 1) < 0.015, "Framing changed on \(camera.name)")
                func patch(_ image: Pixels, _ x: Int, _ y: Int) -> [Double] {
                    let w = image.width, h = image.height
                    let mean = image.mean(xRange: ((x-1)*w/12)..<((x+1)*w/12),
                                          yRange: ((y-1)*h/12)..<((y+1)*h/12))
                    return [mean.r, mean.g, mean.b]
                }
                var differences = [Double]()
                for y in [2,6,10] {
                    for x in [2,6,10] {
                        let a = patch(finder, x, y), b = patch(print, x, y)
                        differences += zip(a,b).map { abs($0 - $1) }
                    }
                }
                let mean = differences.reduce(0,+) / Double(differences.count)
                Swift.print("Finder match", camera.id, "mean", mean, "peak", differences.max() ?? 0, "aspect ratio", ratio)
                #expect(mean < 5, "Colour shifted on \(camera.name)")
            }
        }
    }


    @Test(arguments: CameraCatalog.included.filter(\.hasFlash).map(\.id))
    func flashLiftsDimFacesAndKeepsBrightTonesSeparate(id: String) {
        let look = LookRegistry.look(id: id)
        func sample(_ value: CGFloat, flash: Bool) -> Double {
            let colour = CIColor(red: value, green: value * 0.82, blue: value * 0.70)
            let field = CIImage(color: colour).cropped(to: CGRect(x: 0, y: 0, width: 320, height: 240))
            let print = look.treatment(field, RenderRequest(flashFired: flash, seed: 42))
            return Pixels(print).mean(xRange: 130..<190, yRange: 90..<150).g
        }
        #expect(sample(0.25, flash: true) > sample(0.25, flash: false) + 6)
        #expect(sample(0.96, flash: true) > sample(0.80, flash: true) + 6)
    }

    @Test(arguments: allIDs)
    func everyLookRendersAFullSizeRepeatablePicture(id: String) throws {
        let a = try finished(id), b = try finished(id)
        #expect(max(a.width, a.height) == 3000)
        #expect(a.crop(x: 1400, y: 1000, size: 48) == b.crop(x: 1400, y: 1000, size: 48))
        // Not blank: sky and ground differ. (Patches wide enough to average over a coarse look's dither dots.)
        #expect(abs(a.brightness(aroundX: a.width / 2, y: 100, half: 90) - a.brightness(aroundX: a.width / 5, y: a.height - 100, half: 90)) > 4)
    }

    @Test func noTwoLooksProduceTheSamePicture() throws {
        var seen: [String: [Int]] = [:]
        for id in allIDs {
            let p = try finished(id)
            // A coarse signature: the mean colour of a 3x3 grid of patches.
            var signature: [Int] = []
            for row in 1...3 { for column in 1...3 {
                let x = p.width * column / 4, y = p.height * row / 4
                let m = p.mean(xRange: (x - 20)..<(x + 20), yRange: (y - 20)..<(y + 20))
                signature += [Int(m.r), Int(m.g), Int(m.b)]
            } }
            for (other, otherSignature) in seen {
                let distance = zip(signature, otherSignature).map { abs($0 - $1) }.reduce(0, +)
                #expect(distance > 40, "\(id) looks too much like \(other)")
            }
            seen[id] = signature
        }
    }

    @Test func theInstantCameraMakesSquarePictures() throws {
        let p = try finished("instant")
        #expect(p.width == 3000 && p.height == 3000)
    }

    @Test func theRangefinderIsBlackAndWhite() throws {
        let p = try finished("bw-rangefinder")
        for (x, y) in [(300, 300), (1500, 1100), (2600, 1900), (700, 1700)] {
            let c = p.rgb(x, y)
            #expect(abs(c.r - c.g) <= 2 && abs(c.g - c.b) <= 2, "\(x),\(y)")
        }
    }

    @Test func theToyCameraUsesOnlyAHandfulOfColoursInChunkyPixels() throws {
        let p = try finished("toy")
        var colours = Set<Int>()
        for y in stride(from: 5, to: p.height, by: 37) { for x in stride(from: 5, to: p.width, by: 41) {
            let c = p.rgb(x, y); colours.insert(c.r << 16 | c.g << 8 | c.b)
        } }
        // Colour steps in coarse bands, but with enough steps that a face is a face. (Five levels a channel
        // turned skin green and people into blobs.)
        #expect(colours.count <= 400)
        // Chunky: most neighbouring pixels along a row are identical, because they share a block.
        var same = 0, pairs = 0
        for x in 200..<600 {
            let a = p.rgb(x, 300), b = p.rgb(x + 1, 300)
            pairs += 1
            if a.r == b.r && a.g == b.g && a.b == b.b { same += 1 }
        }
        #expect(Double(same) / Double(pairs) > 0.6)
    }

    @Test func oldLowResolutionCamerasWorkAtTheirOwnResolution() {
        #expect(LookRegistry.look(id: "flip-phone").workingLongEdge <= 240)
        #expect(LookRegistry.look(id: "silver-brick").workingLongEdge == 1600)
        #expect(LookRegistry.look(id: "toy").workingLongEdge <= 320)
    }

    @Test(arguments: ["disposable", "instant", "flip-phone", "toy", "bw-rangefinder"])
    func camerasWithoutADateStampNeverDrawOne(id: String) throws {
        let p = try finished(id, stamped: true)
        #expect(p.countNear(r: 0xFF, g: 0x8A, b: 0x1F, tolerance: 6, widthFraction: 0.15, heightFraction: 0.08) < 50)
    }

    @Test(arguments: allIDs)
    func theLiveViewWorksForEveryLook(id: String) throws {
        let frame = try renderer.develop(originalAt: fixture("scene.heic"))
        let preview = renderer.preview(frame: frame, look: LookRegistry.look(id: id), lcdSize: CGSize(width: 480, height: 360),
                                       request: RenderRequest(flashFired: false, dateStamp: nil, seed: 3))
        let p = Pixels(preview)
        if let camera = PackCamera(rawValue: id) {
            // The 4:3 source fills a 480 x 360 LCD before the film gate.
            // In particular Marquee's 2.39 gate leaves about 201 lines.
            let width = min(480, 360 * camera.aspect)
            #expect(abs(CGFloat(p.width) - width) <= 1)
            #expect(abs(CGFloat(p.height) - width / camera.aspect) <= 1)
        } else {
            #expect(p.width >= 300 && p.height >= 300)
        }
    }

    /// Stray light belongs on the odd finished print. In the viewfinder it would flash on and off from frame to frame.
    @Test func theDisposablesViewfinderNeverShowsStrayLight() throws {
        let frame = try renderer.develop(originalAt: fixture("scene.heic"))
        func edgeBrightness(seed: UInt64) -> Double {
            let preview = renderer.preview(frame: frame, look: LookRegistry.look(id: "disposable"), lcdSize: CGSize(width: 480, height: 360),
                                           request: RenderRequest(flashFired: false, dateStamp: nil, seed: seed))
            let p = Pixels(preview)
            // Brightest patch down either edge, which is where a leak would glow.
            return (0..<8).flatMap { row in [12, p.width - 13].map { p.brightness(aroundX: $0, y: 12 + row * (p.height - 24) / 7, half: 8) } }.max() ?? 0
        }
        // Seeds divisible by three are the ones that put a leak on a finished photo.
        let leaky = [0, 3, 6, 9, 21].map { edgeBrightness(seed: $0) }, clean = [1, 2, 4, 5, 22].map { edgeBrightness(seed: $0) }
        #expect(abs((leaky.max() ?? 0) - (clean.max() ?? 0)) < 0.04 * max(1, clean.max() ?? 1))
    }
}
