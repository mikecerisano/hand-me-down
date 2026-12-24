import Accelerate
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

/// Colour negative film and the paper it is printed on.
///
/// Light goes through the stages it went through in life, in the order it did: it scatters in the emulsion and
/// comes back off the base, three layers record it on their own curves and hold each other back, grain forms in
/// the negative, and the negative is printed. Everything up to the negative works on scene light, where 0.18 is
/// a grey card and a lamp may be 10 or more.
///
/// The order of the stages follows published work on film (see docs/CREDITS.md). The numbers are our own.
struct Film: Sendable {
    typealias RGB = SIMD3<Float>

    /// The light it was made for. A film for lamplight sees daylight as blue.
    var balance = RGB(1, 1, 1)
    /// How much of each colour of light reaches each layer. Every row adds up to one, so grey stays grey.
    var sensitivity: [RGB] = [RGB(0.90, 0.10, 0.00), RGB(0.09, 0.85, 0.06), RGB(0.00, 0.06, 0.94)]
    /// Density gained for each tenfold rise in light, on the straight part of each layer's curve.
    var gamma = RGB(0.60, 0.62, 0.65)
    /// Where the curves begin and end, in powers of ten from a grey card, and how softly they turn.
    var toe: Float = -1.75, toeWidth: Float = 0.30
    var shoulder: Float = 2.05, shoulderWidth: Float = 0.34
    /// How far a layer with more density holds back each of the others: the colour of colour negative film.
    /// Rows are the layer doing it. A grey is unchanged, as all three layers agree about it.
    var restraint: [RGB] = [RGB(0, 0.34, 0.19), RGB(0.26, 0, 0.26), RGB(0.12, 0.22, 0)]
    /// Below this, in powers of ten from a grey card, the layers leave each other alone. A richly coloured film
    /// would otherwise turn the sensor's noise in the dark into coloured speckle.
    var restraintFrom: Float = -9
    /// What the paper sees of each dye, which none of them keeps to its own colour.
    var dyes: [RGB] = [RGB(1.00, 0.05, 0.01), RGB(0.06, 1.00, 0.07), RGB(0.02, 0.09, 1.00)]

    /// The paper's contrast, its deepest black, and how softly it reaches black and white.
    var paperGamma = RGB(2.30, 2.30, 2.20)
    var paperBlack: Float = 2.0, paperToe: Float = 0.20, paperShoulder: Float = 0.36
    /// The paper's own dyes, each taking a little of the colours beside it.
    var paperDyes: [RGB] = [RGB(1.00, 0.09, 0.02), RGB(0.08, 1.00, 0.12), RGB(0.01, 0.07, 1.00)]
    /// Print density of a grey card, and the lab's colour: more of a channel is less of that colour in the print.
    var greyDensity: Float = 0.62
    var timing = RGB(-0.030, 0.004, 0.048)
    /// Colour in the paper's white and in the thinnest black the scan would give.
    var white = RGB(0.985, 0.965, 0.915)
    /// Colour the lab leans the dark and the bright parts of the print toward. Black and white stay clear of it.
    var shade = RGB(0, 0, 0), glow = RGB(0, 0, 0)
    var veil = RGB(0.006, 0.0075, 0.007)

    /// Light coming back off the base, by layer, as a share of what arrived. The red layer is nearest the base.
    var halation = RGB(0.115, 0.030, 0.004)
    /// How far it lands from where it went in, in thousandths of a millimetre on a 36 mm frame.
    var halationSpread: CGFloat = 70
    /// Unevenness of a mid-grey, in density, and the size of a clump in thousandths of a millimetre.
    var grain: CGFloat = 0.050, grainSize: CGFloat = 13
    /// Turned by a camera's own ruler, on top of `grain`, without making its tables again.
    var grainPush: CGFloat = 1

    // MARK: Curves

    /// Straight in the middle and softly bent at both ends.
    static func bend(_ x: Float, from low: Float, _ lowWidth: Float, to high: Float, _ highWidth: Float) -> Float {
        func soft(_ u: Float, _ w: Float) -> Float { u / w > 30 ? u : w * log1pf(expf(u / w)) }
        let rise = soft(x - low, lowWidth)
        return rise - soft(rise - (high - low), highWidth)
    }

    private func layer(_ exposure: Float, _ i: Int) -> Float {
        gamma[i] * Self.bend(exposure, from: toe, toeWidth, to: shoulder, shoulderWidth)
    }

    /// Scene light to the density of the three dyes in the negative.
    func negative(_ scene: RGB) -> RGB {
        let light = Self.paled(scene) * balance
        var exposure = RGB(repeating: 0)
        for i in 0..<3 { exposure[i] = log10f(max(1e-5, (sensitivity[i] * light).sum()) / 0.18) }
        let first = RGB(layer(exposure.x, 0), layer(exposure.y, 1), layer(exposure.z, 2))
        // Compared per unit of contrast, so that a grey, where the layers differ only by their contrast, is left alone.
        let level = first / gamma
        for to in 0..<3 {
            var held: Float = 0
            for from in 0..<3 where from != to { held += restraint[from][to] * (level[from] - level[to]) }
            // The couplers run out as a layer fills up, which is why bright lights go pale on film and not neon.
            if restraintFrom > -9 { held /= 1 + expf((restraintFrom - log10f(max(1e-5, light.sum() / 3) / 0.18)) * 6) }
            exposure[to] -= held / (1 + expf((exposure[to] - 0.55) * 7))
        }
        return RGB(layer(exposure.x, 0), layer(exposure.y, 1), layer(exposure.z, 2))
    }

    /// Past the point where a sensor fills up, its colours are guesses, and a lamp can come out neon. Ease
    /// them toward a warm white there, and leave everything dimmer exactly as it was.
    static func paled(_ light: RGB) -> RGB {
        let peak = light.max()
        guard peak > 1.4 else { return light }
        let t = min(1, log2f(peak / 1.4) / 2.4), ease = t * t * (3 - 2 * t) * 0.85
        let warmth = light.x >= light.z ? RGB(1, 0.84, 0.58) : RGB(0.80, 0.92, 1)
        return light + (peak * warmth - light) * ease
    }

    /// Density in the negative to the finished print, as sRGB values.
    func print(_ density: RGB) -> RGB { print(density, grey: greyCard) }

    private func seen(_ d: RGB) -> RGB { dyes[0] * d.x + dyes[1] * d.y + dyes[2] * d.z }
    /// What the paper sees of a grey card, which every print is timed by.
    private var greyCard: RGB { seen(negative(RGB(repeating: 0.18) / balance)) }

    private func print(_ density: RGB, grey: RGB) -> RGB {
        let through = seen(density)
        var paper = RGB(repeating: 0)
        for i in 0..<3 {
            let light = grey[i] - through[i]
            let straight = greyDensity + timing[i] + paperGamma[i] * light
            paper[i] = Self.bend(straight, from: 0, paperToe, to: paperBlack, paperShoulder)
        }
        // A grey card in the paper keeps its density whatever the dyes take from each other.
        var out = RGB(repeating: 0)
        for i in 0..<3 {
            var d: Float = 0, whole: Float = 0
            for dye in 0..<3 { d += paperDyes[dye][i] * paper[dye]; whole += paperDyes[dye][i] }
            let light = powf(10, -d / whole)
            out[i] = Self.encode((veil[i] + (1 - veil[i]) * light) * white[i])
        }
        let l = (out * RGB(0.299, 0.587, 0.114)).sum()
        out += shade * ((1 - l) * (1 - l) * min(1, l * 5)) + glow * (l * l * min(1, (1 - l) * 5))
        return out.clamped(lowerBound: RGB(repeating: 0), upperBound: RGB(repeating: 1))
    }

    static func encode(_ v: Float) -> Float {
        let x = min(1, max(0, v))
        return x <= 0.0031308 ? 12.92 * x : 1.055 * powf(x, 1 / 2.4) - 0.055
    }
    static func decode(_ v: Float) -> Float {
        let x = max(0, v)
        return x <= 0.04045 ? x / 12.92 : powf((x + 0.055) / 1.055, 2.4)
    }

    // MARK: Tables

    /// The brightest light the tables hold, and the densest negative.
    static let top: Float = 24, densest: Float = 2.6
    static let side = 40

    /// The film's two halves as colour tables. Built once for each stock; a frame then costs two look-ups.
    struct Tables: Sendable { let negative: Data, print: Data, grain: Data }

    var tables: Tables {
        let sigma = Float(grain), grey = greyCard
        return Tables(
            negative: Self.table { negative($0 * $0 * $0 * $0 * Self.top) / Self.densest },
            print: Self.table { print($0 * Self.densest, grey: grey) },
            // Grain shows most where about half the crystals have developed. The thin parts of the negative
            // keep some: they hold only the largest, fastest crystals.
            grain: Self.table { d in
                let share = d * Self.densest / (gamma * (shoulder - toe))
                var out = RGB(repeating: 0)
                for i in 0..<3 {
                    let p = min(1, max(0, share[i]))
                    out[i] = sigma / Self.densest * (0.42 + 1.55 * sqrtf(p * (1 - p)) * (1 - 0.45 * p))
                }
                return out
            })
    }

    /// Every core takes a slice, because the first picture from a camera waits for this.
    private static func table(_ transform: @Sendable (RGB) -> RGB) -> Data {
        let last = Float(side - 1), slice = side * side * 4
        let values = [Float](unsafeUninitializedCapacity: slice * side) { buffer, count in
            nonisolated(unsafe) let out = buffer.baseAddress!
            DispatchQueue.concurrentPerform(iterations: side) { b in
                var at = out + b * slice
                for g in 0..<side { for r in 0..<side {
                    let c = transform(RGB(Float(r), Float(g), Float(b)) / last)
                    at[0] = c.x; at[1] = c.y; at[2] = c.z; at[3] = 1
                    at += 4
                } }
            }
            count = slice * side
        }
        return values.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    // MARK: The picture

    /// `light` holds scene light, not display values. `scale` is pixels to the millimetre on a 36 mm frame.
    func develop(_ light: CIImage, tables: Tables, seed: UInt64) -> CIImage {
        let extent = light.extent
        let scale = max(extent.width, extent.height) / 36
        var out = halated(light, scale: scale)
        // The fourth root spreads the dark end out over the table, as the eye and the film both do.
        out = Self.gamma(Film.scale(out, by: Self.even(1 / CGFloat(Self.top))), 0.25)
        out = Self.apply(tables.negative, to: out)
        if grain > 0, grainPush > 0 { out = grained(out, strength: tables.grain, scale: scale, seed: seed) }
        return Self.apply(tables.print, to: out)
    }

    /// Every bit of light sends a little back, so a lamp glows because it is bright and a white shirt hardly does.
    /// Three bounces, each wider and half as strong. What is added is taken off again, so the exposure holds.
    private func halated(_ light: CIImage, scale: CGFloat) -> CIImage {
        let sigma = halationSpread / 1000 * scale
        guard sigma > 0.4 else { return light }
        var glow: CIImage?
        for (width, weight) in [(1.0, 0.57), (1.41, 0.29), (1.73, 0.14)] {
            let bounce = Film.scale(Stage.soften(light, sigma: sigma * width), by: Self.even(weight))
            glow = glow.map { Self.add(bounce, to: $0) } ?? bounce
        }
        func each(_ f: (CGFloat) -> CGFloat) -> (CGFloat, CGFloat, CGFloat) {
            (f(CGFloat(halation.x)), f(CGFloat(halation.y)), f(CGFloat(halation.z)))
        }
        return Self.add(Film.scale(glow!, by: each { $0 / (1 + $0) }), to: Film.scale(light, by: each { 1 / (1 + $0) }))
    }

    /// Clumps in the negative itself, so the paper prints them like any other detail: they take the picture's
    /// colour, vanish into paper white, and can never be brighter than the paper.
    private func grained(_ negative: CIImage, strength: Data, scale: CGFloat, seed: UInt64) -> CIImage {
        // The tile's clumps are 2 pixels across.
        let size = max(0.5, grainSize / 1000 * scale / 2)
        // Finer than a pixel, clumps average out.
        let fade = min(1, grainSize / 1000 * scale)
        let shift = CGAffineTransform(translationX: -CGFloat(seed % 1021), y: -CGFloat((seed / 1021) % 1019))
        let clumps = FilmGrain.tile.transformed(by: shift.concatenating(CGAffineTransform(scaleX: size, y: size)))
            .cropped(to: negative.extent)
        let multiply = CIFilter.multiplyCompositing()
        multiply.inputImage = clumps
        multiply.backgroundImage = Film.scale(Self.apply(strength, to: negative), by: Self.even(fade * grainPush))
        return Self.add(multiply.outputImage!, to: negative)
    }

    private static func even(_ v: CGFloat) -> (CGFloat, CGFloat, CGFloat) { (v, v, v) }

    static func gamma(_ image: CIImage, _ power: Float) -> CIImage {
        let filter = CIFilter.gammaAdjust()
        filter.inputImage = image
        filter.power = power
        return filter.outputImage!.cropped(to: image.extent)
    }

    /// More or less light. `Stage.scale` stops at white, which is right for a finished picture and would throw
    /// away every lamp here.
    static func scale(_ image: CIImage, by gain: (CGFloat, CGFloat, CGFloat)) -> CIImage {
        let matrix = CIFilter.colorMatrix()
        matrix.inputImage = image
        matrix.rVector = CIVector(x: gain.0, y: 0, z: 0, w: 0)
        matrix.gVector = CIVector(x: 0, y: gain.1, z: 0, w: 0)
        matrix.bVector = CIVector(x: 0, y: 0, z: gain.2, w: 0)
        return matrix.outputImage!.cropped(to: image.extent)
    }

    /// Daylight through a loose seam in the back, warm because it came through the base. Placed by the seed.
    static func leak(_ light: CIImage, seed: UInt64) -> CIImage {
        let extent = light.extent, fromLeft = (seed / 1009) % 2 == 0
        let glow = CIFilter.gaussianGradient()
        glow.center = CGPoint(x: fromLeft ? extent.minX : extent.maxX,
                              y: extent.minY + extent.height * CGFloat((seed / 7919) % 100) / 100)
        glow.radius = Float(extent.width * 0.24)
        glow.color0 = CIColor(red: 1, green: 0.30, blue: 0.05)
        glow.color1 = CIColor(red: 0, green: 0, blue: 0)
        return add(scale(glow.outputImage!.cropped(to: extent), by: (1.6, 1.6, 1.6)), to: light)
    }

    /// A plain sum, brighter than white where it comes to that. Each half carries twice the colour at half the
    /// opacity, so the two add up to one opaque picture.
    static func add(_ image: CIImage, to base: CIImage) -> CIImage {
        func half(_ image: CIImage) -> CIImage {
            let matrix = CIFilter.colorMatrix()
            matrix.inputImage = image
            matrix.rVector = CIVector(x: 2, y: 0, z: 0, w: 0)
            matrix.gVector = CIVector(x: 0, y: 2, z: 0, w: 0)
            matrix.bVector = CIVector(x: 0, y: 0, z: 2, w: 0)
            matrix.aVector = CIVector(x: 0, y: 0, z: 0, w: 0.5)
            return matrix.outputImage!
        }
        let sum = CIFilter.additionCompositing()
        sum.inputImage = half(image)
        sum.backgroundImage = half(base)
        return sum.outputImage!.cropped(to: base.extent)
    }

    private static func apply(_ data: Data, to image: CIImage) -> CIImage {
        let filter = CIFilter.colorCube()
        filter.inputImage = image
        filter.cubeDimension = Float(side)
        filter.cubeData = data
        return filter.outputImage!.cropped(to: image.extent)
    }
}

/// Film grain, made once: crystals of three sizes, with most of their pattern shared by the three layers and
/// the rest each layer's own. Mean zero, spread one.
enum FilmGrain {
    static let tile: CIImage = {
        let side = 512, count = side * side
        // Twelve patterns, four layers of three sizes, each from its own stretch of one random sequence. Drawn
        // side by side, because the first film picture of the day waits for them.
        let sizes: [Float] = [0.8, 1.4, 2.6]
        var patterns = [Float](repeating: 0, count: count * 12)
        patterns.withUnsafeMutableBufferPointer { buffer in
            nonisolated(unsafe) let out = buffer.baseAddress!
            DispatchQueue.concurrentPerform(iterations: 12) { n in
                clumps(sizes[n % 3], side: side, from: UInt64(n * count * 3), into: out + n * count)
            }
        }
        func layer(_ n: Int) -> [Float] {
            func pattern(_ size: Int) -> ArraySlice<Float> { patterns[(n * 3 + size) * count..<(n * 3 + size + 1) * count] }
            return vDSP.add(vDSP.add(multiplication: (pattern(0), 0.70), multiplication: (pattern(1), 0.60)),
                            vDSP.multiply(0.39, pattern(2)))
        }
        let shared = layer(0), own = [layer(1), layer(2), layer(3)]
        // The blue layer is the fastest and coarsest, and sits on top.
        let mine: [Float] = [0.55, 0.50, 0.75]
        var pixels = [Float](repeating: 1, count: side * side * 4)
        for c in 0..<3 {
            let mixed = vDSP.add(multiplication: (shared, sqrtf(1 - mine[c] * mine[c])), multiplication: (own[c], mine[c]))
            pixels.withUnsafeMutableBufferPointer { cblas_scopy(Int32(count), mixed, 1, $0.baseAddress! + c, 4) }
        }
        let image = CIImage(bitmapData: pixels.withUnsafeBufferPointer { Data(buffer: $0) }, bytesPerRow: side * 16,
                            size: CGSize(width: side, height: side), format: .RGBAf, colorSpace: nil)
        let tile = CIFilter.affineTile()
        tile.inputImage = image
        tile.transform = .identity
        return tile.outputImage!
    }()

    /// Noise with clumps of one size, wrapping at the edges so the tile has no seam.
    private static func clumps(_ sigma: Float, side: Int, from start: UInt64, into out: UnsafeMutablePointer<Float>) {
        let count = side * side
        for i in 0..<count {
            var sum: Float = 0
            for k in 0..<3 {
                var z = 0xF11A &+ (start + UInt64(i * 3 + k) + 1) &* 0x9E37_79B9_7F4A_7C15
                z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
                z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
                sum += Float((z ^ (z >> 31)) >> 40) / Float(1 << 24)
            }
            out[i] = sum - 1.5
        }
        let reach = Int((sigma * 3).rounded(.up))
        let weights = (-reach...reach).map { expf(-Float($0 * $0) / (2 * sigma * sigma)) }
        // Along each row, then down each column.
        var row = [Float](repeating: 0, count: side + 2 * reach)
        for y in 0..<side {
            let line = out + y * side
            row.withUnsafeMutableBufferPointer { padded in
                let p = padded.baseAddress!
                p.update(from: line + side - reach, count: reach)
                (p + reach).update(from: line, count: side)
                (p + reach + side).update(from: line, count: reach)
                vDSP_conv(p, 1, weights, 1, line, 1, vDSP_Length(side), vDSP_Length(weights.count))
            }
        }
        let across = Array(UnsafeBufferPointer(start: out, count: count))
        vDSP_vclr(out, 1, vDSP_Length(count))
        across.withUnsafeBufferPointer { from in
            for y in 0..<side { for (n, w) in weights.enumerated() {
                var w = w
                let line = out + y * side
                vDSP_vsma(from.baseAddress! + (y + n - reach + side) % side * side, 1, &w, line, 1, line, 1, vDSP_Length(side))
            } }
        }
        var spread: Float = 0
        vDSP_rmsqv(out, 1, &spread, vDSP_Length(count))
        vDSP_vsdiv(out, 1, &spread, out, 1, vDSP_Length(count))
    }
}
