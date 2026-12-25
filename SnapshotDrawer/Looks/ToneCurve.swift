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
    private static let steps = 2048
    private static let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!

    init(_ readings: [(x: Float, y: Float)]) {
        // Two readings of nearly the same light say nothing about the slope between them.
        var points: [(x: Float, y: Float)] = [(0, 0)]
        for p in readings where p.x > points.last!.x + max(0.003, points.last!.x * 0.025) {
            points.append((p.x, min(0.97, max(points.last!.y + 0.002, p.y))))
        }
        if points.count == 1 { points.append((0.5, 0.5)) }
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
        let curves = CIFilter.colorCurves()
        curves.inputImage = Film.gamma(Stage.clamp(sensor), 0.25)
        curves.curvesData = data
        curves.curvesDomain = CIVector(x: 0, y: 1)
        curves.colorSpace = Self.linear
        return Self.coloured(curves.outputImage!.cropped(to: sensor.extent), by: colour)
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
        func pixels(_ value: (Float) -> Float) -> Small? {
            guard let image = raw.outputImage else { return nil }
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
        guard let sensor = pixels({ powf(max(0, $0), 1 / 2.2) }) else { return ToneCurve([]) }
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
            let quick = curve.map { curve in (0...1024).map { curve.value(Float($0) / 1024) } }
            func shown(_ v: Float) -> Float { quick.map { $0[min(1024, max(0, Int(v * 1024 + 0.5)))] } ?? v }
            for y in 0..<height {
                let row = min(down - 1, Int(Float(y) / step)) * across
                for x in 0..<width {
                    let i = (y * width + x) * 4, cell = row + min(across - 1, Int(Float(x) / step))
                    sums[cell] += 0.299 * shown(values[i]) + 0.587 * shown(values[i + 1]) + 0.114 * shown(values[i + 2])
                    counts[cell] += 1
                }
            }
            let sorted = zip(sums, counts).map { $0 / max(1, $1) }.sorted()
            return [10, 30, 50, 70, 90].map { sorted[sorted.count * $0 / 100] }
        }
    }
}
