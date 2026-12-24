import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

/// A 2008 eight-megapixel CCD compact: warm colour, hard highlights, speckled shadows,
/// over-sharpened edges, and a blunt on-camera flash.
struct PinkCompactLook: Look {
    let id = "pink-compact"
    let workingLongEdge: CGFloat = 3264
    let remade = true

    static let highlightClip: CGFloat = 0.92

    func treatment(_ image: CIImage, _ request: RenderRequest) -> CIImage {
        let extent = image.extent
        // Pixel-sized effects shrink with the picture so the live view matches the finished photo.
        let scale = max(extent.width, extent.height) / workingLongEdge

        if request.film != nil { return bright(image, request, scale) }

        // In the order the camera did it. The lens: a small zoom, soft in the corners.
        var result = Stage.cornerSmear(image, sigma: 4 * scale, clear: 0.6)
        result = Self.radialFalloff(result, innerRadius: 0.55, outerRadius: 1.1, edgeLevel: 0.84)
        // Keep the flash cool and concentrated. The sensor still clips the hottest highlights.
        if request.flashFired { result = Stage.flash(result, edgeLevel: 0.32) }
        // The sensor and its colour: a steep curve that runs out of range abruptly, crude strong colour.
        result = Self.colourResponse(result)
        // Bright things spill a violet edge into the dark beside them.
        result = Self.fringe(result, sigma: 3.5 * scale)
        // The camera's own tidying-up: noise smoothed away with the fine detail, colour blotches left
        // in the dark, then everything sharpened hard enough to leave a pale line round edges.
        result = Stage.soften(result, sigma: 0.9 * scale)
        // It smoothed colour far wider than brightness: hair and shade run together into one flat colour.
        result = Stage.smearColour(result, sigma: 3 * scale)
        result = Stage.grain(result, seed: request.seed, base: 0, shadows: 0.012, size: max(1, (3 * scale).rounded()), chroma: 0.075)
        result = Stage.noise(result, seed: request.seed, luminance: 0.028, chroma: 0)
        result = Stage.sharpen(result, radius: 1.8 * scale, intensity: 1.15)
        result = Self.compressionBlocks(result, blockSize: max(1, 8 * scale))

        let clamp = CIFilter.colorClamp()
        clamp.inputImage = result
        return clamp.outputImage!.cropped(to: extent)
    }

    /// The night-out camera: a stop of light too many, skin gone to porcelain with pink in it, lips and red
    /// things loud, and the dark clean and inky.
    private static let porcelain = Stage.cube { c in
        let l = Stage.luma(c)
        var c: Stage.RGB = (l + (c.r - l) * 1.22, l + (c.g - l) * 1.10, l + (c.b - l) * 1.20)
        func tone(_ v: Float) -> Float {
            let x = min(1, max(0, v * 1.22))
            return x + (x * x * (3 - 2 * x) - x) * 0.60
        }
        c = (tone(c.r * 1.03), tone(c.g * 0.985), tone(c.b * 1.045))
        let y = min(1, max(0, Stage.luma(c))), dark = powf(1 - y, 3), middle = 4 * y * (1 - y)
        return (c.r + 0.022 * middle - 0.004 * dark, c.g - 0.012 * middle, c.b + 0.016 * middle + 0.022 * dark)
    }
    private func bright(_ image: CIImage, _ request: RenderRequest, _ scale: CGFloat) -> CIImage {
        var out = Stage.cornerSmear(image, sigma: 4 * scale, clear: 0.6)
        out = Self.radialFalloff(out, innerRadius: 0.6, outerRadius: 1.1, edgeLevel: 0.88)
        if request.flashFired { out = Stage.flash(out, edgeLevel: 0.30) }
        out = Stage.apply(cube: Self.porcelain, to: out)
        out = Self.fringe(out, sigma: 3.5 * scale)
        out = Stage.bloom(out, threshold: 0.86, sigma: 16 * scale, amount: 0.12)
        out = Stage.soften(out, sigma: 0.8 * scale)
        out = Stage.smearColour(out, sigma: 3 * scale)
        out = Stage.grain(out, seed: request.seed, base: 0, shadows: 0.012, size: max(1, (3 * scale).rounded()), chroma: 0.05)
        out = Stage.noise(out, seed: request.seed, luminance: 0.018, chroma: 0)
        out = Stage.sharpen(out, radius: 1.8 * scale, intensity: 1.0)
        return Stage.clamp(Self.compressionBlocks(out, blockSize: max(1, 8 * scale)))
    }

    func frame(_ image: CIImage, _ request: RenderRequest) -> CIImage {
        guard let date = request.dateStamp else { return image }
        return DateStamp.apply(to: image, date: date).cropped(to: image.extent)
    }

    // MARK: Stages

    /// Warm, saturated, slightly contrasty colour with a green lean in the shadows.
    static func colourResponse(_ image: CIImage) -> CIImage {
        let cube = CIFilter.colorCube()
        cube.inputImage = image
        cube.cubeDimension = Float(cubeSize)
        cube.cubeData = cubeData
        return cube.outputImage!.cropped(to: image.extent)
    }

    /// Small sensors ran out of range abruptly: anything brighter than the clip point is pure white.
    static func clipHighlights(_ image: CIImage) -> CIImage {
        let gain = 1 / highlightClip
        let matrix = CIFilter.colorMatrix()
        matrix.inputImage = image
        matrix.rVector = CIVector(x: gain, y: 0, z: 0, w: 0)
        matrix.gVector = CIVector(x: 0, y: gain, z: 0, w: 0)
        matrix.bVector = CIVector(x: 0, y: 0, z: gain, w: 0)
        let clamp = CIFilter.colorClamp()
        clamp.inputImage = matrix.outputImage
        return clamp.outputImage!.cropped(to: image.extent)
    }

    /// Fine brightness speckle plus softer colour blotches.
    static func addNoise(_ image: CIImage, seed: UInt64) -> CIImage {
        let extent = image.extent
        let offsetX = CGFloat(seed % 509), offsetY = CGFloat((seed / 509) % 503)

        func layer(_ tile: CIImage, amount: CGFloat, blur: CGFloat, shift: CGFloat) -> CIImage {
            var noise = tile.transformed(by: CGAffineTransform(translationX: -offsetX - shift, y: -offsetY - shift * 2))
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

        let withLuminance = blend(layer(NoiseTile.grey, amount: 0.055, blur: 0, shift: 0), over: image)
        return blend(layer(NoiseTile.colour, amount: 0.05, blur: 1.4, shift: 97), over: withLuminance)
    }

    /// A light wash of 8x8 blocks, as heavy JPEG compression left behind.
    static func compressionBlocks(_ image: CIImage, blockSize: CGFloat) -> CIImage {
        let pixellate = CIFilter.pixellate()
        pixellate.inputImage = image.clampedToExtent()
        pixellate.scale = Float(blockSize)
        pixellate.center = .zero
        let fade = CIFilter.colorMatrix()
        fade.inputImage = pixellate.outputImage!.cropped(to: image.extent)
        fade.aVector = CIVector(x: 0, y: 0, z: 0, w: 0.12)
        return fade.outputImage!.composited(over: image).cropped(to: image.extent)
    }

    /// Darkens toward the corners. Radii are fractions of the half-diagonal.
    static func radialFalloff(_ image: CIImage, innerRadius: CGFloat, outerRadius: CGFloat, edgeLevel: CGFloat) -> CIImage {
        let extent = image.extent
        let halfDiagonal = hypot(extent.width, extent.height) / 2
        let gradient = CIFilter.radialGradient()
        gradient.center = CGPoint(x: extent.midX, y: extent.midY)
        gradient.radius0 = Float(halfDiagonal * innerRadius)
        gradient.radius1 = Float(halfDiagonal * outerRadius)
        gradient.color0 = .white
        gradient.color1 = CIColor(red: edgeLevel, green: edgeLevel, blue: edgeLevel)
        let multiply = CIFilter.multiplyCompositing()
        multiply.inputImage = gradient.outputImage!.cropped(to: extent)
        multiply.backgroundImage = image
        return multiply.outputImage!.cropped(to: extent)
    }

    /// The violet rim a small sensor and lens put round anything blown out.
    static func fringe(_ image: CIImage, sigma: CGFloat) -> CIImage {
        let k: CGFloat = 1 / (1 - 0.88)
        let bright = Stage.clamp(Stage.scale(image, by: (k, k, k), plus: (-0.88 * k, -0.88 * k, -0.88 * k)))
        let glow = Stage.scale(Stage.soften(bright, sigma: sigma), by: (0.30, 0.10, 0.50))
        let screen = CIFilter.screenBlendMode()
        screen.inputImage = glow
        screen.backgroundImage = image
        return screen.outputImage!.cropped(to: image.extent)
    }

    // MARK: Colour table

    private static let cubeSize = 32

    private static let cubeData: Data = {
        var values = [Float]()
        values.reserveCapacity(cubeSize * cubeSize * cubeSize * 4)
        let last = Float(cubeSize - 1)
        for blue in 0..<cubeSize { for green in 0..<cubeSize { for red in 0..<cubeSize {
            var r = Float(red) / last, g = Float(green) / last, b = Float(blue) / last
            let luma = 0.299 * r + 0.587 * g + 0.114 * b
            // Crude, strong colour, as measured on these cameras: reds most of all, greens next, blues least.
            r = luma + (r - luma) * 1.34; g = luma + (g - luma) * 1.30; b = luma + (b - luma) * 1.22
            // Cyan is pushed toward blue and orange toward yellow.
            g -= 0.10 * max(0, min(g, b) - r)
            g += 0.05 * max(0, r - max(g, b))
            // Auto white balance leaves things a little warm.
            r *= 1.04; b *= 0.965
            // A steep curve on a little too much exposure. Nothing eases the top: past the sensor's
            // range a channel is simply full, so skies and foreheads burn to flat white.
            func curve(_ c: Float) -> Float {
                let x = min(1, max(0, c * 1.10))
                let s = x + (x * x * (3 - 2 * x) - x) * 0.55
                // Solid blacks: nothing lifted, nothing faded.
                return powf(s, 1.06)
            }
            r = curve(r); g = curve(g); b = curve(b)
            // Shadows lean cool and blue; the brightest tones a touch pink.
            let shadow = powf(1 - min(1, max(0, luma)), 3), bright = powf(min(1, max(0, luma)), 4)
            r += 0.012 * bright - 0.010 * shadow; g -= 0.010 * bright; b += 0.028 * shadow
            values += [min(1, max(0, r)), min(1, max(0, g)), min(1, max(0, b)), 1]
        } } }
        return values.withUnsafeBufferPointer { Data(buffer: $0) }
    }()
}

/// Repeating opaque noise textures, generated once from a fixed sequence so renders are repeatable.
enum NoiseTile {
    static let grey = make(colour: false, seed: 0x5EED)
    static let colour = make(colour: true, seed: 0xC0FFEE)

    private static func make(colour: Bool, seed: UInt64) -> CIImage {
        let size = 512
        var state = seed
        func next() -> UInt8 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return UInt8(truncatingIfNeeded: (z ^ (z >> 31)) >> 24)
        }
        var bytes = [UInt8](repeating: 255, count: size * size * 4)
        for pixel in 0..<(size * size) {
            let first = next()
            bytes[pixel * 4] = first
            bytes[pixel * 4 + 1] = colour ? next() : first
            bytes[pixel * 4 + 2] = colour ? next() : first
        }
        let image = CIImage(bitmapData: Data(bytes), bytesPerRow: size * 4,
                            size: CGSize(width: size, height: size),
                            format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        let tile = CIFilter.affineTile()
        tile.inputImage = image
        tile.transform = .identity
        return tile.outputImage!
    }
}
