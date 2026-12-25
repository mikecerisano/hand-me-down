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
    /// The phone's own curve for this photo, which has a say in the colours of one that is matched to its finder.
    private let like: [Float]?
    private static let steepest: Float = 3
    private static let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!

    init(_ readings: [(x: Float, y: Float)], like: [Float]? = nil) {
        self.like = like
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
    }

    /// What a colour of the sensor's light, to the power 1 / 2.2, becomes when its brightness is to be `y`.
    ///
    /// The curve moves brightness only, and red, green and blue follow in the proportions the sensor saw. A
    /// finder squeezes the middle tones together, so the curve is nearly flat there, and a flat curve laid on
    /// each colour separately pulled the three together: a grey wall with pink and green patches.
    private static func placed(_ c: SIMD3<Float>, _ x: Float, _ y: Float) -> SIMD3<Float> {
        // Where the sensor saw next to nothing, what colour it has is only noise. It fades to grey, as in the finder.
        let t = min(1, max(0, (x - 0.010) / 0.020)), colour = t * t * (3 - 2 * t)
        let grey = SIMD3<Float>(repeating: y)
        let out = grey + (c * (y / max(x, 0.001)) - grey) * colour
        // A coloured light can need more of one colour than a screen has. How much of the room under white it
        // asks for, and how much it gets: all of it up to about two thirds, and never more than there is.
        let most = out.max(), asked = (most - y) / max(1 - y, 0.0001)
        guard asked > 0.3 else { return out }
        let share = 1 / powf(1 + asked * asked * asked * asked, 0.25)
        // Partly it goes paler and stays as bright, as a bulb does. Mostly it stays as yellow and is a little
        // less bright, as a lampshade does.
        let paler = grey + (out - grey) * share
        let dimmer = out * ((y + (most - y) * share) / most)
        return paler + (dimmer - paler) * kept
    }
    /// `tones` is this curve as a list, and `phone` the phone's own.
    private func placed(_ c: SIMD3<Float>, _ tones: [Float], _ phone: [Float]) -> SIMD3<Float> {
        let x = 0.299 * c.x + 0.587 * c.y + 0.114 * c.z, y = Self.read(tones, x)
        guard x > 0.03 else { return Self.placed(c, x, y) }
        let t = min(1, (x - 0.03) / 0.05), own = t * t * (3 - 2 * t)
        let each = SIMD3(Self.read(phone, c.x), Self.read(phone, c.y), Self.read(phone, c.z))
        // With no finder to match, the curve is the phone's own, and is laid on as the phone lays it.
        guard like != nil else { return own == 1 ? each : c * (y / x) * (1 - own) + each * own }
        let bright = 0.299 * each.x + 0.587 * each.y + 0.114 * each.z, part = own * Self.phoned
        return Self.placed(c * (1 - part) + each * (part * x / max(bright, 0.001)), x, y)
    }
    /// How much say the phone's own way with colour has against what the sensor saw. A finder is somewhere between.
    private static let phoned: Float = 0.3
    private static let kept: Float = 0.7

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
        let cube = CIFilter.colorCube()
        cube.inputImage = Film.gamma(Stage.clamp(Self.steadied(sensor)), 0.25)
        cube.cubeDimension = Float(Self.side)
        cube.cubeData = table()
        return Self.coloured(cube.outputImage!.cropped(to: sensor.extent), by: colour)
    }

    /// Every colour of light and what becomes of it, laid out by the fourth root, which gives the dark its share.
    private static let side = 64
    private func table() -> Data {
        let steps = (0..<Self.side).map { powf(Float($0) / Float(Self.side - 1), 4 / 2.2) }
        let values = tones(), phone = like ?? values
        var table = [Float]()
        table.reserveCapacity(Self.side * Self.side * Self.side * 4)
        for b in steps {
            for g in steps {
                for r in steps {
                    let c = placed(SIMD3(r, g, b), values, phone)
                    table += [min(1, max(0, c.x)), min(1, max(0, c.y)), min(1, max(0, c.z)), 1]
                }
            }
        }
        return table.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    /// The curve as a list, finely spaced, as the darkest tones all lie within a hundredth of black.
    private func tones() -> [Float] { (0...4096).map { value(Float($0) / 4096) } }
    private static func read(_ tones: [Float], _ x: Float) -> Float {
        let at = min(4095.99, max(0, x) * 4096), n = Int(at)
        return tones[n] + (tones[n + 1] - tones[n]) * (at - Float(n))
    }

    /// Next to black there is more noise than picture. Averaged over a few points before it is lifted, it is an
    /// even dark; lifted first, it is specks and hard-edged patches. Anything brighter is left as sharp as it was.
    static func steadied(_ sensor: CIImage) -> CIImage {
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

    private static func weighed(_ image: CIImage) -> CIImage {
        let weights = CIVector(x: 0.299, y: 0.587, z: 0.114, w: 0)
        return matrix(image, weights, weights, weights)
    }

    private static func matrix(_ image: CIImage, _ r: CIVector, _ g: CIVector, _ b: CIVector) -> CIImage {
        let matrix = CIFilter.colorMatrix()
        matrix.inputImage = image
        matrix.rVector = r
        matrix.gVector = g
        matrix.bVector = b
        return matrix.outputImage!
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
        let phone = read == nil ? nil : ToneCurve(Array(zip(places, usual)).map { (x: $0, y: $1) }).tones()
        var aims = wanted, curve = ToneCurve(Array(zip(places, wanted)).map { (x: $0, y: $1) }, like: phone)
        var best = curve, least = Float.infinity
        for _ in 0..<12 {
            let got = sensor.tones(through: curve)
            let miss = zip(wanted, got).map { abs($0 - $1) }.reduce(0, +)
            if miss < least { least = miss; best = curve }
            if miss < 0.01 { break }
            for i in aims.indices { aims[i] = min(0.97, max(0.001, aims[i] + (wanted[i] - got[i]) * 0.8)) }
            curve = ToneCurve(Array(zip(places, aims)).map { (x: $0, y: $1) }, like: phone)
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
            let values = curve?.tones(), phone = curve?.like ?? values
            for y in 0..<height {
                let row = min(down - 1, Int(Float(y) / step)) * across
                for x in 0..<width {
                    let i = (y * width + x) * 4, cell = row + min(across - 1, Int(Float(x) / step))
                    let (r, g, b) = (self.values[i], self.values[i + 1], self.values[i + 2])
                    var seen = 0.299 * r + 0.587 * g + 0.114 * b
                    if let curve, let values, let phone {
                        let c = curve.placed(SIMD3(r, g, b), values, phone)
                        seen = 0.299 * c.x + 0.587 * c.y + 0.114 * c.z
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
