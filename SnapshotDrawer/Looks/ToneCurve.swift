import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import os

/// From a sensor's light to the tones the finder showed: through the five readings taken as the shutter went,
/// and from the brightest of them on, an easy climb that reaches white only for a lamp.
struct ToneCurve: Sendable {
    /// Sensor light to the power 1 / 2.2, and the display value it should have.
    private let points: [(x: Float, y: Float)]
    private let slopes: [Float]
    private let data: Data
    /// By the brightness of the sensor's light: what to multiply its colours by, how much plain grey to add,
    /// and how much of the picture made one colour at a time to let through. See `Shade`.
    private let held: Data
    private let most: Float
    private static let steps = 2048
    private static let steepest: Float = 3
    private static let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!

    init(_ readings: [(x: Float, y: Float)]) {
        // Two readings of nearly the same light say nothing about the slope between them.
        var points: [(x: Float, y: Float)] = [(0, 0)]
        for p in readings where p.x > points.last!.x + max(0.003, points.last!.x * 0.025) {
            points.append((p.x, min(0.97, max(points.last!.y + 0.002, p.y))))
        }
        if points.count == 1 { points.append((0.5, 0.5)) }
        // Near black the sensor's readings differ by little more than its noise, and a cliff between two of them
        // draws that noise as hard-edged patches. So there is a limit to how fast the dark end may fall away.
        for i in points.indices.dropFirst().dropLast().reversed() where points[i].x < 0.1 {
            let ratio = points[i].x / points[i + 1].x
            points[i].y = max(points[i].y, points[i + 1].y * powf(ratio, Self.steepest))
        }
        // Slopes that never overshoot, so the curve only ever rises.
        let between = zip(points, points.dropFirst()).map { ($1.y - $0.y) / ($1.x - $0.x) }
        var slopes = [between[0]]
        for (a, b) in zip(between, between.dropFirst()) { slopes.append(2 * a * b / (a + b)) }
        let last = points.last!
        slopes.append(0.6 * min(max(between.last!, 0.45 * last.y / last.x), 1.1 * last.y / last.x))
        self.points = points
        self.slopes = slopes
        var table = [Float]()
        table.reserveCapacity(Self.steps * 3)
        for i in 0..<Self.steps {
            // The table is laid out by the fourth root of light, which gives the dark end its share.
            let root = Float(i) / Float(Self.steps - 1)
            let y = Self.value(powf(root, 4 / 2.2), points, slopes)
            table += [y, y, y]
        }
        data = table.withUnsafeBufferPointer { Data(buffer: $0) }
        let shades = (0..<Self.steps).map { i -> Shade in
            let x = powf(Float(i) / Float(Self.steps - 1), 4 / 2.2)
            return Shade(x, Self.value(x, points, slopes))
        }
        let most = max(0.001, shades.map(\.times).max()!)
        self.most = most
        held = shades.flatMap { [$0.times / most, $0.grey, $0.own] }.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    /// Lifting dark light one colour at a time turns a trace of colour into a stain, so in the shadows all
    /// three are lifted alike, by brightness. And where the sensor saw next to nothing, what colour it has is
    /// only noise, so that fades to grey, as it does in the finder.
    private struct Shade {
        let times: Float, grey: Float, own: Float

        init(_ x: Float, _ y: Float) {
            func ease(_ from: Float, _ to: Float) -> Float {
                let t = min(1, max(0, (x - from) / (to - from)))
                return t * t * (3 - 2 * t)
            }
            own = ease(0.03, 0.08)
            let colour = ease(0.010, 0.030)
            times = (1 - own) * colour * y / max(x, 0.001)
            grey = (1 - own) * (1 - colour) * y
        }
    }

    func value(_ x: Float) -> Float { Self.value(x, points, slopes) }

    private static func value(_ x: Float, _ points: [(x: Float, y: Float)], _ slopes: [Float]) -> Float {
        let last = points.last!
        guard x < last.x else {
            let room = 1 - last.y
            return last.y + room * (1 - expf(-slopes.last! * (x - last.x) / room))
        }
        let i = max(1, points.firstIndex { $0.x > x } ?? 1) - 1
        let a = points[i], b = points[i + 1], h = b.x - a.x, t = max(0, x - a.x) / h
        let t2 = t * t, t3 = t2 * t
        return (2 * t3 - 3 * t2 + 1) * a.y + (t3 - 2 * t2 + t) * h * slopes[i]
            + (3 * t2 - 2 * t3) * b.y + (t3 - t2) * h * slopes[i + 1]
    }

    /// `sensor` is linear light from the converter, where 1 is as bright as the sensor goes.
    /// `colour` brings back what the phone's own development adds. A film camera has its own ideas about that.
    func apply(to sensor: CIImage, colour: CGFloat) -> CIImage {
        let extent = sensor.extent, sensor = Self.steadied(sensor)
        let folded = Film.gamma(Stage.clamp(sensor), 0.25)
        let own = Self.look(data, up: folded)
        // The brightness of the light as displayed, on the scale the tables are laid out by.
        let grey = Film.gamma(Self.weighed(Film.gamma(Stage.clamp(sensor), 1 / 2.2)), 2.2 / 4)
        let shade = Self.look(held, up: grey)
        let lifted = Self.matrix(Self.times(Film.gamma(Stage.clamp(sensor), 1 / 2.2), Self.only(0, of: shade)), scale: CGFloat(most))
        let bright = Self.times(own, Self.only(2, of: shade))
        let sum = Self.plus(Self.plus(lifted, Self.only(1, of: shade)), bright)
        return Self.coloured(sum.cropped(to: extent), by: colour)
    }

    /// Next to black there is more noise than picture. Averaged over a few points before it is lifted, it is an
    /// even dark; lifted first, it is specks and hard-edged patches. Anything brighter is left as sharp as it was.
    private static func steadied(_ sensor: CIImage) -> CIImage {
        // Averaged with the noise that falls below nothing still in it, or black would come out grey.
        let extent = sensor.extent
        let blur = CIFilter.gaussianBlur()
        blur.inputImage = sensor.clampedToExtent()
        blur.radius = Float(max(extent.width, extent.height) / 400)
        let soft = Stage.clamp(blur.outputImage!.cropped(to: extent))
        let shown = weighed(Film.gamma(soft, 1 / 2.2)), k: CGFloat = 1 / 0.05
        let ramp = CIFilter.colorMatrix()
        ramp.inputImage = shown
        ramp.rVector = CIVector(x: k, y: 0, z: 0, w: 0)
        ramp.gVector = CIVector(x: 0, y: k, z: 0, w: 0)
        ramp.bVector = CIVector(x: 0, y: 0, z: k, w: 0)
        ramp.biasVector = CIVector(x: -0.02 * k, y: -0.02 * k, z: -0.02 * k, w: 0)
        let mix = CIFilter.blendWithMask()
        mix.inputImage = Stage.clamp(sensor)
        mix.backgroundImage = soft
        mix.maskImage = Stage.clamp(ramp.outputImage!)
        return mix.outputImage!.cropped(to: extent)
    }

    private static func look(_ table: Data, up image: CIImage) -> CIImage {
        let curves = CIFilter.colorCurves()
        curves.inputImage = image
        curves.curvesData = table
        curves.curvesDomain = CIVector(x: 0, y: 1)
        curves.colorSpace = linear
        return curves.outputImage!
    }

    private static func weighed(_ image: CIImage) -> CIImage {
        let weights = CIVector(x: 0.299, y: 0.587, z: 0.114, w: 0)
        return matrix(image, weights, weights, weights)
    }

    /// One of a picture's three channels, as grey.
    private static func only(_ channel: Int, of image: CIImage) -> CIImage {
        let v = CIVector(x: channel == 0 ? 1 : 0, y: channel == 1 ? 1 : 0, z: channel == 2 ? 1 : 0, w: 0)
        return matrix(image, v, v, v)
    }

    private static func matrix(_ image: CIImage, scale: CGFloat) -> CIImage {
        matrix(image, CIVector(x: scale, y: 0, z: 0, w: 0), CIVector(x: 0, y: scale, z: 0, w: 0), CIVector(x: 0, y: 0, z: scale, w: 0))
    }

    private static func matrix(_ image: CIImage, _ r: CIVector, _ g: CIVector, _ b: CIVector) -> CIImage {
        let matrix = CIFilter.colorMatrix()
        matrix.inputImage = image
        matrix.rVector = r
        matrix.gVector = g
        matrix.bVector = b
        return matrix.outputImage!
    }

    private static func times(_ a: CIImage, _ b: CIImage) -> CIImage {
        let filter = CIFilter.multiplyCompositing()
        filter.inputImage = a
        filter.backgroundImage = b
        return filter.outputImage!
    }

    /// Light on light. Not addition compositing, which adds the alphas too and so halves the picture.
    private static func plus(_ a: CIImage, _ b: CIImage) -> CIImage {
        let filter = CIFilter.linearDodgeBlendMode()
        filter.inputImage = a
        filter.backgroundImage = b
        return filter.outputImage!
    }

    private static func coloured(_ image: CIImage, by colour: CGFloat) -> CIImage {
        guard colour != 1 else { return image }
        let k = colour, r = 0.299 * (1 - k), g = 0.587 * (1 - k), b = 0.114 * (1 - k)
        let matrix = CIFilter.colorMatrix()
        matrix.inputImage = image
        matrix.rVector = CIVector(x: r + k, y: g, z: b, w: 0)
        matrix.gVector = CIVector(x: r, y: g + k, z: b, w: 0)
        matrix.bVector = CIVector(x: r, y: g, z: b + k, w: 0)
        return Stage.clamp(matrix.outputImage!).cropped(to: image.extent)
    }

    // MARK: Reading a photo

    private struct Shot: Hashable { let file: String, light: FinderLight?, flash: Bool }
    private static let known = OSAllocatedUnfairLock(initialState: [Shot: ToneCurve]())

    /// Worked out from a very small development, always the same size, so every print of a photo agrees.
    static func solved(for url: URL, light: FinderLight?, flash: Bool, in context: CIContext,
                       plain: (CIRAWFilter) -> Void) -> ToneCurve {
        let shot = Shot(file: url.lastPathComponent, light: light, flash: flash)
        if let curve = known.withLock({ $0[shot] }) { return curve }
        guard let raw = CIRAWFilter(imageURL: url) else { return ToneCurve([]) }
        // Large enough to hold the fine detail a finder averages over, which a smaller one would blur first.
        let native = max(raw.nativeSize.width, raw.nativeSize.height)
        raw.scaleFactor = Float(min(1, max(0.05, 480 / max(1, native))))
        raw.sharpnessAmount = 0
        let baseline = raw.exposure
        /// The small development in display values, each colour on its own.
        func pixels(steady: Bool = false, _ value: (Float) -> Float) -> Small? {
            guard let image = raw.outputImage.map({ steady ? steadied($0) : $0 }) else { return nil }
            let box = image.extent.integral, w = Int(box.width), h = Int(box.height)
            guard w > 0, h > 0 else { return nil }
            var all = [Float](repeating: 0, count: w * h * 4)
            context.render(image, toBitmap: &all, rowBytes: w * 16, bounds: box, format: .RGBAf, colorSpace: linear)
            return Small(values: all.map(value), width: w, height: h)
        }
        raw.exposure = baseline + (flash ? 0 : LookRenderer.usualStops)
        guard let usual = pixels(Film.encode)?.tones() else { return ToneCurve([]) }
        raw.exposure = baseline
        plain(raw)
        guard let sensor = pixels(steady: true, { powf(max(0, $0), 1 / 2.2) }) else { return ToneCurve([]) }
        let read = !flash && light?.levels.count == 5 ? light!.levels.map { Float($0) / 255 } : nil
        let wanted = usual.indices.map { i -> Float in
            // With no finder to go by, what finders were found to do: hold the bright end back.
            guard let read else { return usual[i] < 0.5 ? usual[i] : 0.5 + (usual[i] - 0.5) * 0.76 }
            // A scene that changed as the shutter went cannot throw the photo far out.
            return min(usual[i] * 1.4 + 0.06, max(usual[i] * 0.62 - 0.02, read[i]))
        }
        // The finder's readings are averages over patches, and a patch may be a hundred tiny lights in the dark.
        // So look at what the curve really gives, read the same way, and put right what is left.
        let places = sensor.tones()
        var aims = wanted, curve = ToneCurve(Array(zip(places, wanted)).map { (x: $0, y: $1) })
        var best = curve, least = Float.infinity
        for _ in 0..<12 {
            let got = sensor.tones(through: curve)
            let miss = zip(wanted, got).map { abs($0 - $1) }.reduce(0, +)
            if miss < least { least = miss; best = curve }
            if miss < 0.01 { break }
            for i in aims.indices { aims[i] = min(0.97, max(0.001, aims[i] + (wanted[i] - got[i]) * 0.8)) }
            curve = ToneCurve(Array(zip(places, aims)).map { (x: $0, y: $1) })
        }
        let solved = best
        known.withLock { if $0.count > 1000 { $0.removeAll() }; $0[shot] = solved }
        return solved
    }

    /// A photo small enough to read tones from again and again.
    private struct Small {
        let values: [Float], width: Int, height: Int

        /// The finder's five readings, taken as `FinderLight.measure` takes them: from 64 patches across.
        func tones(through curve: ToneCurve? = nil) -> [Float] {
            let step = max(1, Float(max(width, height)) / 64)
            let across = max(1, Int(Float(width) / step)), down = max(1, Int(Float(height) / step))
            var sums = [Float](repeating: 0, count: across * down), counts = sums
            // Finely spaced, as the darkest tones all lie within a hundredth of black.
            let values = curve.map { curve in (0...4096).map { curve.value(Float($0) / 4096) } }
            let shares = curve.map { curve in (0...4096).map { Shade(Float($0) / 4096, curve.value(Float($0) / 4096)).own } }
            func at(_ v: Float) -> Int { min(4096, max(0, Int(v * 4096 + 0.5))) }
            for y in 0..<height {
                let row = min(down - 1, Int(Float(y) / step)) * across
                for x in 0..<width {
                    let i = (y * width + x) * 4, cell = row + min(across - 1, Int(Float(x) / step))
                    let (r, g, b) = (self.values[i], self.values[i + 1], self.values[i + 2])
                    var seen = 0.299 * r + 0.587 * g + 0.114 * b
                    if let values, let shares {
                        // In the shadows the brightness alone decides, and further up each colour goes its own way.
                        let own = shares[at(seen)]
                        let apart = 0.299 * values[at(r)] + 0.587 * values[at(g)] + 0.114 * values[at(b)]
                        seen = (1 - own) * values[at(seen)] + own * apart
                    }
                    sums[cell] += seen
                    counts[cell] += 1
                }
            }
            let sorted = zip(sums, counts).map { $0 / max(1, $1) }.sorted()
            return [10, 30, 50, 70, 90].map { sorted[sorted.count * $0 / 100] }
        }
    }
}
