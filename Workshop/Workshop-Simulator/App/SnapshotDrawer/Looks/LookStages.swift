import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

/// The building blocks every camera's look is assembled from.
enum Stage {
    typealias RGB = (r: Float, g: Float, b: Float)

    /// Builds a colour table from a function on display-referred RGB (0...1).
    static func cube(_ transform: (RGB) -> RGB) -> Data {
        let size = 32, last = Float(size - 1)
        var values = [Float]()
        values.reserveCapacity(size * size * size * 4)
        for blue in 0..<size { for green in 0..<size { for red in 0..<size {
            let out = transform((Float(red) / last, Float(green) / last, Float(blue) / last))
            values += [min(1, max(0, out.r)), min(1, max(0, out.g)), min(1, max(0, out.b)), 1]
        } } }
        return values.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    static func luma(_ c: RGB) -> Float { 0.299 * c.r + 0.587 * c.g + 0.114 * c.b }

    static func saturate(_ c: RGB, _ amount: Float) -> RGB {
        let l = luma(c)
        return (l + (c.r - l) * amount, l + (c.g - l) * amount, l + (c.b - l) * amount)
    }

    /// An S-curve. `amount` 0 leaves the value alone; negative flattens contrast.
    static func contrast(_ c: RGB, _ amount: Float) -> RGB {
        func curve(_ v: Float) -> Float {
            let x = min(1, max(0, v))
            return x + (x * x * (3 - 2 * x) - x) * amount
        }
        return (curve(c.r), curve(c.g), curve(c.b))
    }

    static func apply(cube data: Data, to image: CIImage) -> CIImage {
        let filter = CIFilter.colorCube()
        filter.inputImage = image
        filter.cubeDimension = 32
        filter.cubeData = data
        return filter.outputImage!.cropped(to: image.extent)
    }

    /// Meter a small copy of the whole frame. A dark room alone or a few
    /// pinlights at night should never turn on the fill. Leave the single
    /// coverage pixel on the GPU and use it as a constant mask, so there are
    /// no halos at a window edge and no synchronous readback in the finder.
    static func balanceBacklight(_ image: CIImage) -> CIImage {
        let rect = image.extent
        guard rect.width > 1, rect.height > 1, !rect.isInfinite else { return image }
        let scale = min(1, 96 / max(rect.width, rect.height))
        let small = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let meter = CIFilter.areaAverage()
        meter.inputImage = apply(cube: coverage, to: small)
        meter.extent = small.extent
        guard let reading = meter.outputImage else { return image }
        let amount = apply(cube: fillAmount, to: reading).clampedToExtent().cropped(to: rect)
        let blend = CIFilter.blendWithMask()
        blend.maskImage = amount
        blend.inputImage = apply(cube: fillLight, to: image)
        blend.backgroundImage = image
        return blend.outputImage?.cropped(to: rect) ?? image
    }

    static func ramp(_ x: Float, from a: Float, to b: Float) -> Float {
        let t = min(1, max(0, (x - a) / (b - a)))
        return t * t * (3 - 2 * t)
    }

    // R counts recoverable shadows, G counts bright background. Pure black
    // letterboxing and clipped channels in saturated objects are poor cues.
    private static let coverage = cube { c in
        let y = luma(c)
        let shade = ramp(y, from: 0.025, to: 0.12) * (1 - ramp(y, from: 0.27, to: 0.46))
        return (shade, ramp(y, from: 0.67, to: 0.87), 0)
    }
    private static let fillAmount = cube { c in
        let mix = ramp(c.r, from: 0.065, to: 0.27) * ramp(c.g, from: 0.055, to: 0.24)
        return (mix, mix, mix)
    }
    private static let fillLight = cube { c in
        let y = luma(c)
        // Share a gain across channels to leave the hue of a shaded face alone.
        let toe = max(0, 1 - y / 0.63)
        let lift = 1.15 * toe * toe * ramp(y, from: 0, to: 0.12)
        let shoulder = ramp(y, from: 0.56, to: 0.83) * (1 - ramp(y, from: 0.83, to: 1))
        let gain = min(1 + lift - 0.09 * shoulder, 1 / max(0.001, c.r, c.g, c.b))
        return (c.r * gain, c.g * gain, c.b * gain)
    }

    /// Multiplies colour, adds a constant, and clamps. Used for clipping, lifting blacks and tints.
    static func scale(_ image: CIImage, by gain: (CGFloat, CGFloat, CGFloat), plus bias: (CGFloat, CGFloat, CGFloat) = (0, 0, 0)) -> CIImage {
        let matrix = CIFilter.colorMatrix()
        matrix.inputImage = image
        matrix.rVector = CIVector(x: gain.0, y: 0, z: 0, w: 0)
        matrix.gVector = CIVector(x: 0, y: gain.1, z: 0, w: 0)
        matrix.bVector = CIVector(x: 0, y: 0, z: gain.2, w: 0)
        matrix.biasVector = CIVector(x: bias.0, y: bias.1, z: bias.2, w: 0)
        return clamp(matrix.outputImage!.cropped(to: image.extent))
    }

    static func clamp(_ image: CIImage) -> CIImage {
        let clamp = CIFilter.colorClamp()
        clamp.inputImage = image
        return clamp.outputImage!.cropped(to: image.extent)
    }

    /// Anything brighter than `point` becomes pure white, with no gentle roll-off.
    static func clipHighlights(_ image: CIImage, at point: CGFloat) -> CIImage {
        scale(image, by: (1 / point, 1 / point, 1 / point))
    }

    /// Fine brightness speckle plus softer colour blotches. Amounts are fractions of full range.
    static func noise(_ image: CIImage, seed: UInt64, luminance: CGFloat, chroma: CGFloat, chromaBlur: CGFloat = 1.4, grainSize: CGFloat = 1) -> CIImage {
        let extent = image.extent
        let offsetX = CGFloat(seed % 509), offsetY = CGFloat((seed / 509) % 503)

        func layer(_ tile: CIImage, amount: CGFloat, blur: CGFloat, shift: CGFloat) -> CIImage {
            var noise = tile.transformed(by: CGAffineTransform(translationX: -offsetX - shift, y: -offsetY - shift * 2))
            if grainSize != 1 { noise = noise.samplingNearest().transformed(by: CGAffineTransform(scaleX: grainSize, y: grainSize)) }
            if blur > 0 { noise = noise.applyingGaussianBlur(sigma: blur) }
            // Pull the noise toward mid grey; linear-light blending then adds 2 x (noise - 0.5).
            let matrix = CIFilter.colorMatrix()
            matrix.inputImage = noise
            matrix.rVector = CIVector(x: amount, y: 0, z: 0, w: 0)
            matrix.gVector = CIVector(x: 0, y: amount, z: 0, w: 0)
            matrix.bVector = CIVector(x: 0, y: 0, z: amount, w: 0)
            let bias = 0.5 - amount / 2
            matrix.biasVector = CIVector(x: bias, y: bias, z: bias, w: 0)
            return matrix.outputImage!.cropped(to: extent)
        }
        func blend(_ noise: CIImage, over base: CIImage) -> CIImage {
            let filter = CIFilter.linearLightBlendMode()
            filter.inputImage = noise
            filter.backgroundImage = base
            return filter.outputImage!.cropped(to: extent)
        }
        var result = image
        if luminance > 0 { result = blend(layer(NoiseTile.grey, amount: luminance, blur: 0, shift: 0), over: result) }
        if chroma > 0 { result = blend(layer(NoiseTile.colour, amount: chroma, blur: chromaBlur, shift: 97), over: result) }
        return result
    }

    static func sharpen(_ image: CIImage, radius: CGFloat, intensity: CGFloat) -> CIImage {
        let filter = CIFilter.unsharpMask()
        filter.inputImage = image
        filter.radius = Float(radius)
        filter.intensity = Float(intensity)
        return filter.outputImage!.cropped(to: image.extent)
    }

    static func soften(_ image: CIImage, sigma: CGFloat) -> CIImage {
        guard sigma > 0.05 else { return image }
        return image.clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: image.extent)
    }

    /// A wash of square blocks, as heavy JPEG compression left behind.
    static func blocks(_ image: CIImage, size: CGFloat, strength: CGFloat) -> CIImage {
        let pixellate = CIFilter.pixellate()
        pixellate.inputImage = image.clampedToExtent()
        pixellate.scale = Float(max(2, size))
        pixellate.center = .zero
        let fade = CIFilter.colorMatrix()
        fade.inputImage = pixellate.outputImage!.cropped(to: image.extent)
        fade.aVector = CIVector(x: 0, y: 0, z: 0, w: strength)
        return fade.outputImage!.composited(over: image).cropped(to: image.extent)
    }

    /// Darkens toward the corners. Radii are fractions of the half-diagonal.
    static func falloff(_ image: CIImage, inner: CGFloat, outer: CGFloat, edgeLevel: CGFloat) -> CIImage {
        let extent = image.extent
        let halfDiagonal = hypot(extent.width, extent.height) / 2
        let gradient = CIFilter.radialGradient()
        gradient.center = CGPoint(x: extent.midX, y: extent.midY)
        gradient.radius0 = Float(halfDiagonal * inner)
        gradient.radius1 = Float(halfDiagonal * outer)
        gradient.color0 = .white
        gradient.color1 = CIColor(red: edgeLevel, green: edgeLevel, blue: edgeLevel)
        let multiply = CIFilter.multiplyCompositing()
        multiply.inputImage = gradient.outputImage!.cropped(to: extent)
        multiply.backgroundImage = image
        return multiply.outputImage!.cropped(to: extent)
    }

    /// The original already contains the real flash exposure. A shared
    /// gain based on the brightest channel keeps warm highlights coloured.
    /// Build once per bulb, outside the frame loop.
    static func flashTable(extra: RGB) -> Data {
        cube { c in
            let room = 1 - max(c.r, c.g, c.b)
            let gain = room * (0.46 + 0.54 * room)
            return (c.r * (1 + gain * extra.r), c.g * (1 + gain * extra.g), c.b * (1 + gain * extra.b))
        }
    }

    static let compactFlash = flashTable(extra: (0.72, 0.80, 0.96))
    static let neutralFlash = flashTable(extra: (0.65, 0.65, 0.68))

    static func flash(_ image: CIImage, bulb: Data = compactFlash, edgeLevel: CGFloat) -> CIImage {
        falloff(apply(cube: bulb, to: image), inner: 0.24, outer: 1, edgeLevel: edgeLevel)
    }

    static func monochrome(_ image: CIImage) -> CIImage {
        let matrix = CIFilter.colorMatrix()
        matrix.inputImage = image
        let weights = CIVector(x: 0.299, y: 0.587, z: 0.114, w: 0)
        matrix.rVector = weights; matrix.gVector = weights; matrix.bVector = weights
        return matrix.outputImage!.cropped(to: image.extent)
    }

    /// Blurs colour while leaving brightness sharp: the smeared colour of cheap sensors.
    static func smearColour(_ image: CIImage, sigma: CGFloat) -> CIImage {
        let blend = CIFilter.luminosityBlendMode()
        blend.inputImage = image
        blend.backgroundImage = soften(image, sigma: sigma)
        return blend.outputImage!.cropped(to: image.extent)
    }

    /// Darkens every other band of rows, as interlaced video stills showed.
    static func scanLines(_ image: CIImage, height: CGFloat, level: CGFloat) -> CIImage {
        let stripes = CIFilter.stripesGenerator()
        stripes.color0 = .white
        stripes.color1 = CIColor(red: level, green: level, blue: level)
        stripes.width = Float(max(1, height))
        stripes.sharpness = 1
        let rows = stripes.outputImage!.transformed(by: CGAffineTransform(rotationAngle: .pi / 2)).cropped(to: image.extent)
        let multiply = CIFilter.multiplyCompositing()
        multiply.inputImage = rows
        multiply.backgroundImage = image
        return multiply.outputImage!.cropped(to: image.extent)
    }

    /// The glow that spreads from bright things on film and old sensors: highlights above `threshold`,
    /// blurred wide and laid back over the picture.
    static func bloom(_ image: CIImage, threshold: CGFloat, sigma: CGFloat, amount: CGFloat) -> CIImage {
        let k = amount / (1 - threshold)
        let bright = clamp(scale(image, by: (k, k, k), plus: (-threshold * k, -threshold * k, -threshold * k)))
        let glow = soften(bright, sigma: sigma)
        let screen = CIFilter.screenBlendMode()
        screen.inputImage = glow
        screen.backgroundImage = image
        return screen.outputImage!.cropped(to: image.extent)
    }

    /// Video's edge enhancement, which worked along each line only: a pale and a dark ghost either side
    /// of every upright edge.
    static func ringAlongLines(_ image: CIImage, amount: CGFloat) -> CIImage {
        // Sharpening along the line alone: weights that add up to one, with a dip either side of the middle.
        let a = amount
        let weights: [CGFloat] = [-0.05 * a, -0.12 * a, -0.18 * a, 0, 1 + 0.70 * a, 0, -0.18 * a, -0.12 * a, -0.05 * a]
        let filter = CIFilter.convolution9Horizontal()
        filter.inputImage = image.clampedToExtent()
        filter.weights = CIVector(values: weights, count: 9)
        filter.bias = 0
        return clamp(filter.outputImage!.cropped(to: image.extent))
    }

    /// The upright streak a video sensor drew through any light too bright for it.
    static func smearStreaks(_ image: CIImage, threshold: CGFloat, length: CGFloat, amount: CGFloat) -> CIImage {
        let k = 1 / (1 - threshold)
        let bright = clamp(scale(image, by: (k, k, k), plus: (-threshold * k, -threshold * k, -threshold * k)))
        let blur = CIFilter.motionBlur()
        blur.inputImage = bright.clampedToExtent()
        blur.radius = Float(length)
        blur.angle = .pi / 2
        let screen = CIFilter.screenBlendMode()
        screen.inputImage = scale(blur.outputImage!.cropped(to: image.extent), by: (amount, amount, amount))
        screen.backgroundImage = image
        return screen.outputImage!.cropped(to: image.extent)
    }

    /// The colour a cheap little lens and sensor put across the frame: one tint in the middle, another
    /// toward the corners.
    static func colourShading(_ image: CIImage, centre: (CGFloat, CGFloat, CGFloat), corners: (CGFloat, CGFloat, CGFloat)) -> CIImage {
        let extent = image.extent
        let halfDiagonal = hypot(extent.width, extent.height) / 2
        let gradient = CIFilter.radialGradient()
        gradient.center = CGPoint(x: extent.midX, y: extent.midY)
        gradient.radius0 = Float(halfDiagonal * 0.2)
        gradient.radius1 = Float(halfDiagonal)
        // Halved, so that tints above one can be carried in a colour, and doubled back afterwards.
        gradient.color0 = CIColor(red: centre.0 / 2, green: centre.1 / 2, blue: centre.2 / 2)
        gradient.color1 = CIColor(red: corners.0 / 2, green: corners.1 / 2, blue: corners.2 / 2)
        let multiply = CIFilter.multiplyCompositing()
        multiply.inputImage = gradient.outputImage!.cropped(to: extent)
        multiply.backgroundImage = image
        return scale(multiply.outputImage!.cropped(to: extent), by: (2, 2, 2))
    }

    /// Film's own glow: light that goes through the film, bounces off the back and comes up again as a
    /// red-orange rim round the brightest things, clearest where they meet the dark.
    static func halation(_ image: CIImage, threshold: CGFloat, sigma: CGFloat, amount: CGFloat) -> CIImage {
        let k = 1 / (1 - threshold)
        let bright = clamp(scale(image, by: (k, k, k), plus: (-threshold * k, -threshold * k, -threshold * k)))
        // Light that went through the film, bounced off its back and came up again, three times over: each
        // bounce spreads wider and is half as strong. It comes back through the red layer first and the
        // green a little, and never reaches the blue: so the glow is red-orange, with no white in it.
        var glow = scale(soften(bright, sigma: sigma), by: (0.57, 0.57, 0.57))
        for (width, weight) in [(1.41, 0.29), (1.73, 0.14)] {
            let add = CIFilter.additionCompositing()
            add.inputImage = scale(soften(bright, sigma: sigma * width), by: (weight, weight, weight))
            add.backgroundImage = glow
            glow = add.outputImage!.cropped(to: image.extent)
        }
        glow = scale(glow, by: (amount, amount * 0.30, 0))
        let screen = CIFilter.screenBlendMode()
        screen.inputImage = glow
        screen.backgroundImage = image
        return screen.outputImage!.cropped(to: image.extent)
    }

    /// Film grain as film has it. Three sizes of clump at once, the finest the strongest, in the proportions
    /// measured from scans of real film; strongest in the middle tones and fading toward black and toward
    /// white, where there is either no silver to see or nothing but silver. `chroma` gives each colour layer
    /// its own grain, coarser than the rest, as the blue layer's was.
    static func filmGrain(_ image: CIImage, seed: UInt64, amount: CGFloat, size: CGFloat, chroma: CGFloat = 0) -> CIImage {
        let extent = image.extent
        func clumps(_ tile: CIImage, scale: CGFloat, strength: CGFloat, shift: CGFloat) -> CIImage {
            let x = CGFloat(seed % 509) + shift, y = CGFloat((seed / 509) % 503) + shift * 2
            var noise = tile.transformed(by: CGAffineTransform(translationX: -x, y: -y))
            if scale > 1.05 {
                noise = noise.transformed(by: CGAffineTransform(scaleX: scale, y: scale)).applyingGaussianBlur(sigma: scale * 0.45)
                // Blurring flattens it; brought back up to the strength asked for.
                }
            let gain = strength * (scale > 1.05 ? min(4, scale * 1.15) : 1)
            let matrix = CIFilter.colorMatrix()
            matrix.inputImage = noise
            matrix.rVector = CIVector(x: gain, y: 0, z: 0, w: 0)
            matrix.gVector = CIVector(x: 0, y: gain, z: 0, w: 0)
            matrix.bVector = CIVector(x: 0, y: 0, z: gain, w: 0)
            let bias = 0.5 - gain / 2
            matrix.biasVector = CIVector(x: bias, y: bias, z: bias, w: 0)
            return matrix.outputImage!.cropped(to: extent)
        }
        func laid(_ noise: CIImage, over base: CIImage) -> CIImage {
            let filter = CIFilter.linearLightBlendMode()
            filter.inputImage = noise
            filter.backgroundImage = base
            return filter.outputImage!.cropped(to: extent)
        }
        var grainy = image
        // Fine, middling and coarse: 1.215, 0.785 and 0.234 of the whole, at about 1, 1.8 and 3.5 times the size.
        for (scale, share, shift) in [(1.0, 0.62, 0.0), (1.83, 0.40, 131.0), (3.5, 0.16, 263.0)] {
            grainy = laid(clumps(NoiseTile.grey, scale: size * scale, strength: amount * share, shift: shift), over: grainy)
        }
        if chroma > 0 { grainy = laid(clumps(NoiseTile.colour, scale: max(1.5, size * 1.8), strength: chroma, shift: 97), over: grainy) }
        // How much of it shows at each brightness.
        let blend = CIFilter.blendWithMask()
        blend.inputImage = grainy
        blend.backgroundImage = image
        blend.maskImage = apply(cube: grainShows, to: monochrome(image))
        return blend.outputImage!.cropped(to: extent)
    }
    /// Full in the middle tones, a third at black and at white.
    private static let grainShows = cube { c in
        let l = min(1, max(0, c.g)), v = 0.30 + 0.70 * (4 * l * (1 - l))
        return (v, v, v)
    }

    /// Noise that runs in rows, as a cheap sensor read out a line at a time made it: each row a little
    /// lighter or darker than the next, on top of whatever else is there.
    static func rowNoise(_ image: CIImage, seed: UInt64, amount: CGFloat) -> CIImage {
        let extent = image.extent
        let rows = NoiseTile.grey.samplingNearest()
            .transformed(by: CGAffineTransform(translationX: 0, y: -CGFloat(seed % 401)))
            .transformed(by: CGAffineTransform(scaleX: 96, y: 1))
        let level = rows.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: amount, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: amount, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: amount, w: 0),
            "inputBiasVector": CIVector(x: 0.5 - amount / 2, y: 0.5 - amount / 2, z: 0.5 - amount / 2, w: 0)]).cropped(to: extent)
        let blend = CIFilter.linearLightBlendMode()
        blend.inputImage = level
        blend.backgroundImage = image
        return blend.outputImage!.cropped(to: extent)
    }

    /// Colour that was never there, along sharp edges: early cameras guessed two of every pixel's three
    /// colours from its neighbours, and guessed wrong wherever the picture changed quickly. Red is taken
    /// from a little to one side and blue from a little to the other, so edges get a magenta and a
    /// yellow-green side and flat areas are untouched.
    static func falseColour(_ image: CIImage, by shift: CGFloat) -> CIImage {
        let extent = image.extent
        func channel(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, dx: CGFloat, dy: CGFloat) -> CIImage {
            image.clampedToExtent().transformed(by: CGAffineTransform(translationX: dx, y: dy)).applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 3 * r, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 3 * g, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 3 * b, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1.0 / 3)]).cropped(to: extent)
        }
        // A third of the opacity and three times the value each: the three add to one opaque picture.
        let red = channel(1, 0, 0, dx: shift, dy: shift * 0.5), green = channel(0, 1, 0, dx: 0, dy: 0), blue = channel(0, 0, 1, dx: -shift, dy: -shift * 0.5)
        let two = red.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: green])
        return blue.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: two]).cropped(to: extent)
    }

    /// Colour that arrives late: tape carried colour on a slower signal than brightness, so it sits a little
    /// to the right of the thing it belongs to, and smeared along the line.
    static func lateColour(_ image: CIImage, by shift: CGFloat, smear: CGFloat) -> CIImage {
        let colour = image.clampedToExtent()
            .applyingFilter("CIMotionBlur", parameters: [kCIInputRadiusKey: smear, kCIInputAngleKey: 0])
            .transformed(by: CGAffineTransform(translationX: shift, y: 0)).cropped(to: image.extent)
        let blend = CIFilter.luminosityBlendMode()
        blend.inputImage = image
        blend.backgroundImage = colour
        return blend.outputImage!.cropped(to: image.extent)
    }

    /// The handheld camera's own way of making four shades: every pixel is tested against three thresholds
    /// that change from pixel to pixel in a fixed 4 x 4 pattern. The dark and the light ends switch over
    /// quickly, and nearly everything between is a weave of the two middle greys.
    static func fourShades(_ image: CIImage) -> CIImage {
        let extent = image.extent
        let pattern = handheldPattern.cropped(to: extent)
        var total: CIImage?
        // Each threshold runs from `low` to `high` across the sixteen places of the pattern.
        for (low, high) in [(0.0, 0.147), (0.147, 0.784), (0.784, 1.0)] {
            let gain = 1 / (high - low)
            // Half the opacity and twice the value each, so the two add to one opaque picture.
            let value = image.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 2 * gain, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 2 * gain, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 2 * gain, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0.5),
                "inputBiasVector": CIVector(x: -2 * low * gain, y: -2 * low * gain, z: -2 * low * gain, w: 0)])
            let against = pattern.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: -2, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: -2, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: -2, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0.5)])
            let over = against.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: value]).cropped(to: extent)
            // Above the threshold or not: nothing between. A third of the opacity each, which is a third of the light.
            let passed = clamp(over.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 4000, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 4000, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 4000, w: 0)]))
            let third = passed.applyingFilter("CIColorMatrix", parameters: [
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1.0 / 3)])
            total = total.map { third.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: $0]).cropped(to: extent) } ?? third
        }
        return total!.cropped(to: extent)
    }
    /// The order the handheld's camera filled its 4 x 4 pattern in.
    private static let handheldPattern: CIImage = {
        let order: [UInt8] = [0, 12, 3, 15, 8, 4, 11, 7, 2, 14, 1, 13, 10, 6, 9, 5]
        var pixels = [UInt8]()
        for value in order { let v = UInt8((Double(value) + 0.5) / 16 * 255); pixels += [v, v, v, 255] }
        let tile = CIImage(bitmapData: Data(pixels), bytesPerRow: 16, size: CGSize(width: 4, height: 4),
                           format: .RGBA8, colorSpace: nil).samplingNearest()
        return tile.applyingFilter("CIAffineTile", parameters: [kCIInputTransformKey: NSValue(cgAffineTransform: .identity)])
    }()

    /// The handheld's sensor drew round every edge itself, before the picture was ever made into shades:
    /// each pixel pushed away from its four neighbours.
    static func outlineEdges(_ image: CIImage, amount: CGFloat) -> CIImage {
        let a = amount
        return image.clampedToExtent().applyingFilter("CIConvolution3X3", parameters: [
            "inputWeights": CIVector(values: [0, -a, 0, -a, 1 + 4 * a, -a, 0, -a, 0], count: 9), "inputBias": 0]).cropped(to: image.extent)
    }

    /// A cheap lens: sharp enough in the middle, smeared toward the corners. `clear` is how much of the
    /// half-diagonal stays sharp.
    /// `lean` moves the sharp middle off centre (in fractions of the picture, up and to the right), as a
    /// lens that was not quite square to its sensor did: one corner is then much worse than the others.
    static func cornerSmear(_ image: CIImage, sigma: CGFloat, clear: CGFloat, lean: CGFloat = 0) -> CIImage {
        let extent = image.extent
        let halfDiagonal = hypot(extent.width, extent.height) / 2 * (1 + lean)
        let gradient = CIFilter.radialGradient()
        gradient.center = CGPoint(x: extent.midX + extent.width * lean, y: extent.midY + extent.height * lean)
        gradient.radius0 = Float(halfDiagonal * clear)
        gradient.radius1 = Float(halfDiagonal)
        gradient.color0 = .black
        gradient.color1 = .white
        let blur = CIFilter.maskedVariableBlur()
        blur.inputImage = image.clampedToExtent()
        blur.mask = gradient.outputImage!.cropped(to: extent)
        blur.radius = Float(sigma)
        return blur.outputImage!.cropped(to: extent)
    }

    /// Film grain, which belongs to the thin parts of the negative: heavy in the shadows, lighter in the
    /// middle, nearly gone in the highlights. `base` is laid everywhere, `shadows` is added in the dark.
    static func grain(_ image: CIImage, seed: UInt64, base: CGFloat, shadows: CGFloat, size: CGFloat, chroma: CGFloat = 0) -> CIImage {
        let light = noise(image, seed: seed, luminance: base, chroma: chroma * 0.4, chromaBlur: size, grainSize: size)
        let heavy = noise(image, seed: seed &+ 31, luminance: base + shadows, chroma: chroma, chromaBlur: size, grainSize: size)
        let invert = CIFilter.colorInvert()
        invert.inputImage = monochrome(image)
        let blend = CIFilter.blendWithMask()
        blend.inputImage = heavy
        blend.backgroundImage = light
        blend.maskImage = invert.outputImage!
        return blend.outputImage!.cropped(to: image.extent)
    }

    /// A glow of stray light creeping in from one edge, placed by the seed.
    static func lightLeak(_ image: CIImage, seed: UInt64) -> CIImage {
        let extent = image.extent
        // Side and height come from different parts of the seed. (They used to come from the same part
        // that decided whether there was a leak at all, so every leak was on the left.)
        let fromLeft = (seed / 1009) % 2 == 0
        let y = extent.minY + extent.height * CGFloat((seed / 7919) % 100) / 100
        let gradient = CIFilter.radialGradient()
        gradient.center = CGPoint(x: fromLeft ? extent.minX : extent.maxX, y: y)
        gradient.radius0 = Float(extent.width * 0.04)
        // Small and soft: an accident at the edge of the frame, not a quarter of the picture.
        gradient.radius1 = Float(extent.width * 0.2)
        gradient.color0 = CIColor(red: 0.45, green: 0.2, blue: 0.05)
        gradient.color1 = .black
        let screen = CIFilter.screenBlendMode()
        screen.inputImage = gradient.outputImage!.cropped(to: extent)
        screen.backgroundImage = image
        return screen.outputImage!.cropped(to: extent)
    }

    /// Reduces the picture to a few levels per channel, with a dither pattern between them.
    static func fewColours(_ image: CIImage, levels: CGFloat, dither: CGFloat) -> CIImage {
        let dithered = CIFilter.dither()
        dithered.inputImage = image
        dithered.intensity = Float(dither)
        let posterize = CIFilter.colorPosterize()
        posterize.inputImage = dithered.outputImage!.cropped(to: image.extent)
        posterize.levels = Float(levels)
        return posterize.outputImage!.cropped(to: image.extent)
    }

    /// The 4 x 4 ordered-dither pattern old handhelds and printers used, tiled over everything.
    private static let bayer: CIImage = {
        let order: [UInt8] = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5]
        var pixels = [UInt8]()
        for value in order { let v = UInt8((Double(value) + 0.5) / 16 * 255); pixels += [v, v, v, 255] }
        let tile = CIImage(bitmapData: Data(pixels), bytesPerRow: 16, size: CGSize(width: 4, height: 4),
                           format: .RGBA8, colorSpace: nil).samplingNearest()
        return tile.applyingFilter("CIAffineTile", parameters: [kCIInputTransformKey: NSValue(cgAffineTransform: .identity)])
    }()

    /// Reduces the picture to a few levels per channel with an even, regular dot pattern between them:
    /// the same pattern every time, as a handheld's camera made, where random speckle looks like dirt.
    static func orderedColours(_ image: CIImage, levels: CGFloat, spread: CGFloat) -> CIImage {
        // Each of the two carries half the opacity and twice the colour, so they add to one opaque picture.
        // (A pattern with no opacity of its own is thrown away before it is ever added.)
        let pattern = bayer.cropped(to: image.extent).applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 2 * spread, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 2 * spread, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: 2 * spread, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0.5),
            "inputBiasVector": CIVector(x: -spread, y: -spread, z: -spread, w: 0)])
        let half = image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 2, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 2, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: 2, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0.5)])
        let nudged = pattern.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: half]).cropped(to: image.extent)
        let posterize = CIFilter.colorPosterize()
        posterize.inputImage = clamp(nudged)
        posterize.levels = Float(levels)
        return posterize.outputImage!.cropped(to: image.extent)
    }

    /// The largest centred square, moved to the origin.
    static func centreSquare(_ image: CIImage) -> CIImage {
        let extent = image.extent
        let side = min(extent.width, extent.height).rounded(.down)
        let square = CGRect(x: (extent.midX - side / 2).rounded(), y: (extent.midY - side / 2).rounded(), width: side, height: side)
        return image.cropped(to: square).transformed(by: CGAffineTransform(translationX: -square.minX, y: -square.minY))
    }

    static func stamped(_ image: CIImage, _ request: RenderRequest) -> CIImage {
        guard let date = request.dateStamp else { return image }
        return DateStamp.apply(to: image, date: date).cropped(to: image.extent)
    }
}
