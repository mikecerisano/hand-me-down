import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import Testing
@testable import SnapshotDrawer

/// Test samples in the landscape camera's axes, in seconds and radians/s.
/// Use raw rates, never the smoothed lean that moves the body reflections.
private struct RotationSample {
    let time, x, y: Double

    static let sweep = (0...6).map { i in
        RotationSample(time: Double(i) / 60, x: 1.20, y: i < 3 ? 0.08 : 0.32)
    }

    /// Integrate back from the sharp flash at the end of a 100 ms exposure.
    /// Two segments are enough to see a turn without blurring the scene.
    static func path(_ samples: [RotationSample], mirrored: Bool = false) -> [CGPoint] {
        guard samples.count >= 3, let last = samples.last else { return [] }
        var points = [CGPoint.zero]
        var shift = CGPoint.zero
        var end = last
        for start in samples.dropLast().reversed() {
            let dt = end.time - start.time
            guard dt > 0, dt <= 0.04 else { return [] }
            let step = min(dt, 0.1 - (last.time - end.time))
            // Approximate focal length as 0.8 of the frame width.
            shift.x += (mirrored ? 1 : -1) * 0.4 * step * (start.x + end.x)
            shift.y -= 0.4 * step * (start.y + end.y)
            guard shift.x.isFinite, shift.y.isFinite else { return [] }
            if points.count == 1, last.time - start.time >= 0.05 { points.append(shift) }
            if last.time - start.time >= 0.1 { break }
            end = start
        }
        points.append(shift)
        let reach = points.map { hypot($0.x, $0.y) }.max() ?? 0
        guard reach >= 0.012 else { return [] }
        let scale = min(1, 0.11 / reach)
        return points.map { CGPoint(x: $0.x * scale, y: $0.y * scale) }
    }
}

/// Single-exposure experiments. Kept in the test target so a preview cannot
/// change an existing print, recording, camera bag or Lock Screen capture.
private enum PartyLight: String, CaseIterable {
    case drag, oval

    func apply(to original: CIImage, over print: CIImage, flash: Bool,
               motion: [RotationSample] = [], mirrored: Bool = false) -> CIImage {
        let path = self == .drag && flash ? RotationSample.path(motion, mirrored: mirrored) : []
        guard self != .drag || !path.isEmpty else { return print }
        let (mask, down) = PackLook.pointLights(original)
        let small = original.transformed(by: down)
        let area = mask.extent
        let width = area.width
        // Demand dark space around a glint. Suppress both the source and
        // the receiving area near a face, a window or light clothing.
        let surroundings = Stage.soften(Stage.monochrome(small), sigma: width * 0.024)
        let dark = Stage.scale(surroundings, by: (-5, -5, -5), plus: (2.55, 2.55, 2.55))
        func multiply(_ a: CIImage, _ b: CIImage) -> CIImage {
            a.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: b])
        }
        let colour = Stage.soften(small, sigma: max(1, width * 0.003))
        let glints = multiply(multiply(mask, dark), colour)
        func ray(_ angle: Float, length: CGFloat, offset: CGPoint = .zero) -> CIImage {
            let blur = CIFilter.motionBlur()
            blur.inputImage = glints.composited(over: CIImage(color: .black))
            blur.radius = Float(length * width)
            blur.angle = angle
            let shift = CGAffineTransform(translationX: offset.x * width, y: offset.y * width)
            return blur.outputImage!.transformed(by: shift).cropped(to: area)
        }
        func add(_ a: CIImage, _ b: CIImage) -> CIImage {
            a.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: b])
        }
        let light: CIImage
        switch self {
        case .oval:
            // Approximate a defocused light by checking support around
            // the peak. Thin signs and pinpoints should have none.
            let support = mask.applyingFilter("CIMorphologyMinimum", parameters: [kCIInputRadiusKey: width * 0.005])
            let disc = Stage.scale(support, by: (2, 2, 2), plus: (-0.48, -0.48, -0.48))
            let squeeze = CGAffineTransform(scaleX: 1, y: 0.45)
            let stretched = multiply(disc, small).transformed(by: squeeze)
                .applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: width * 0.0055])
                .transformed(by: squeeze.inverted()).cropped(to: area)
            let oval = multiply(Stage.soften(stretched, sigma: 0.85), dark)
            return oval.transformed(by: down.inverted()).applyingFilter("CIScreenBlendMode",
                parameters: [kCIInputBackgroundImageKey: print]).cropped(to: print.extent)
        case .drag:
            var trail = CIImage(color: .black).cropped(to: area)
            for (index, pair) in zip(path, path.dropFirst()).enumerated() {
                let (a, b) = pair
                let dx = b.x - a.x, dy = b.y - a.y
                let length = hypot(dx, dy)
                guard length * width > 1 else { continue }
                let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
                let segment = ray(Float(atan2(dy, dx)), length: length / 2, offset: mid)
                let gain = min(1, length / 0.04) * (index == 0 ? 4.5 : 2.2)
                trail = add(trail, Stage.scale(segment, by: (gain, gain, gain)))
            }
            light = trail
        }
        let trails = multiply(light, dark).transformed(by: down.inverted())
        return trails.applyingFilter("CIScreenBlendMode", parameters: [kCIInputBackgroundImageKey: print])
            .cropped(to: print.extent)
    }
}

@Suite struct PartyLightTests {
    private let area = CGRect(x: 0, y: 0, width: 480, height: 240)

    private func lit(_ rect: CGRect, background: CIColor = .black) -> CIImage {
        CIImage(color: .white).cropped(to: rect).composited(over: CIImage(color: background).cropped(to: area))
    }

    @Test func dragNeedsFlashAndLeavesTheBulbSharp() {
        let source = lit(CGRect(x: 237, y: 117, width: 6, height: 6))
        let off = PartyLight.drag.apply(to: source, over: source, flash: false, motion: RotationSample.sweep)
        let still = PartyLight.drag.apply(to: source, over: source, flash: true)
        #expect(Pixels(still).bytes == Pixels(source).bytes)
        #expect(Pixels(off).bytes == Pixels(source).bytes)
        let on = Pixels(PartyLight.drag.apply(to: source, over: source, flash: true, motion: RotationSample.sweep))
        let mirror = Pixels(PartyLight.drag.apply(to: source, over: source, flash: true,
                                                 motion: RotationSample.sweep, mirrored: true))
        #expect(mirror.rgb(258, 124).r > 20)
        #expect(mirror.rgb(222, 120).r < 3)
        #expect(on.rgb(240, 120).r == 255)
        #expect(on.rgb(222, 124).r > 20)
        #expect(on.rgb(258, 120).r < 3)
        let star = Pixels(PackLook.stars(source, over: source, strength: 1))
        let offStar = Pixels(PackLook.stars(source, over: source, strength: 0))
        #expect(offStar.bytes == Pixels(source).bytes)
        let finder = Pixels(PackLook.stars(source, over: source, strength: 1, live: true))
        #expect(finder.rgb(250, 113).r > 10)
        #expect(finder.rgb(233, 110).r > 10)
        #expect(star.rgb(250, 113).r > 20)
        #expect(star.rgb(233, 110).r > 20)
    }

    @Test func sparkMakesPointLightsTwinkleOnThePrintAndFinder() {
        let source = lit(CGRect(x: 237, y: 117, width: 6, height: 6))
        let spark = PackLook(camera: .spark)
        for live in [true, false] {
            func sample(_ effect: Double) -> Int {
                let request = RenderRequest(flashFired: false, seed: 42, isLive: live, effect: effect)
                return Pixels(spark.treatment(source, request)).rgb(250, 113).r
            }
            #expect(sample(0) > sample(-1) + 8)
        }
    }

    @Test func motionRejectsJitterAndGapsAndLimitsFastPans() {
        func path(_ speed: Double, interval: Double = 1.0 / 60) -> [CGPoint] {
            RotationSample.path((0...6).map { RotationSample(time: Double($0) * interval, x: speed, y: 0) })
        }
        #expect(path(0.01).isEmpty)
        #expect(path(2, interval: 0.1).isEmpty)
        #expect(path(.nan).isEmpty)
        #expect(path(2, interval: 0).isEmpty)
        #expect(path(40).count == 3)
        #expect(abs((path(40).last?.x ?? 0) + 0.11) < 0.0001)
        #expect(abs((path(0.5).last?.x ?? 0) + 0.04) < 0.0001)
    }

    @Test func noTrailsAcrossBrightSurfaces() {
        let window = lit(CGRect(x: 140, y: 52, width: 220, height: 124))
        let portrait = lit(CGRect(x: 235, y: 118, width: 10, height: 4),
                           background: CIColor(red: 0.79, green: 0.58, blue: 0.49))
        for source in [window, portrait] {
            let reference = Pixels(source)
            for live in [true, false] {
                let stars = Pixels(PackLook.stars(source, over: source, strength: 2, live: live))
                #expect(zip(reference.bytes, stars.bytes).allSatisfy { abs(Int($0) - Int($1)) < 3 })
            }
            for effect in PartyLight.allCases {
                let result = Pixels(effect.apply(to: source, over: source, flash: true, motion: RotationSample.sweep))
                let delta = zip(reference.bytes, result.bytes).map { abs(Int($0) - Int($1)) }
                #expect(delta.max()! < 3)
            }
        }
    }

    @Test func ovalOnlyExtendsLargeGlintsVertically() {
        let light = lit(CGRect(x: 235, y: 115, width: 10, height: 10))
        let oval = Pixels(PartyLight.oval.apply(to: light, over: light, flash: false))
        #expect(oval.rgb(240, 113).b > oval.rgb(246, 120).b + 12)
        let pin = lit(CGRect(x: 239, y: 119, width: 2, height: 2))
        let sharp = Pixels(PartyLight.oval.apply(to: pin, over: pin, flash: false))
        #expect(sharp.rgb(240, 117).b < 3)
    }

    /// Spark with its light effects dialled down, the production default,
    /// and two experiments over the same reference exposure.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PARTY_LIGHT_INPUT"] != nil))
    func exportExperiments() throws {
        let env = ProcessInfo.processInfo.environment
        let input = URL(fileURLWithPath: try #require(env["PARTY_LIGHT_INPUT"]))
        let folder = URL(fileURLWithPath: try #require(env["EXPORT_DIR"]))
        let look = PackLook(camera: .spark)
        let image = try LookRenderer().develop(originalAt: input, longEdge: look.workingLongEdge)
        let source = LookRenderer.resize(image, longEdge: look.workingLongEdge)
        let request = RenderRequest(flashFired: true, seed: 42)
        var plain = request
        plain.effect = -1
        let print = look.treatment(source, plain)
        func save(_ image: CIImage, _ suffix: String) throws {
            let frame = look.frame(image, request)
            let output = try #require(LookRenderer.context.createCGImage(frame, from: frame.extent))
            try writeComparison(output, to: folder.appending(path: "spark-" + suffix + ".jpg"))
        }
        try save(print, "reference")
        try save(look.treatment(source, request), "star")
        for experiment in PartyLight.allCases {
            try save(experiment.apply(to: source, over: print, flash: true, motion: RotationSample.sweep), experiment.rawValue)
        }
    }
}
