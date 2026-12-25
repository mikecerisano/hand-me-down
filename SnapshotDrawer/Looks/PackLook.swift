import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

struct PackLook: Look {
    let camera: PackCamera
    var id: String { camera.rawValue }
    var handlesEffect: Bool { true }
    var onFilm: Bool { CinemaFilm.has(camera) || PackFilm.has(camera) }
    var filmSince: Int { PackFilm.has(camera) ? 2 : 1 }
    var workingLongEdge: CGFloat {
        switch camera {
        case .spark: 2048
        case .grindhouse, .peel: 1800
        case .attic: 2200
        default: 3000
        }
    }

    func treatment(_ image: CIImage, _ request: RenderRequest) -> CIImage {
        let edge = max(image.extent.width, image.extent.height)
        let scale = edge / 2000
        let strength = CGFloat(max(0, min(2, 1 + request.effect)))
        if request.isOnFilm(self), let picture = PackFilm.shoot(image, camera, request, scale: scale, strength: strength) { return picture }
        if request.film != nil, let stock = CinemaFilm.stock(for: camera) {
            return CinemaFilm.shoot(image, on: stock, camera, request, scale: scale, strength: strength)
        }
        var light = image
        // Lens softness precedes the negative. Coloured light returns use
        // the original sources and are laid over the dye colours below.
        switch camera {
        case .blockbuster, .midnight: break
        case .dreamscape:
            light = Self.scatter(image, strength: strength, halation: false)
            light = Stage.cornerSmear(light, sigma: 6 * scale * strength, clear: 0.48)
        case .grindhouse:
            light = Stage.cornerSmear(Stage.soften(image, sigma: 1.1 * scale), sigma: 3.5 * scale, clear: 0.57)
        case .sitter:
            if request.flashFired { light = Stage.flash(image, bulb: PackColour.fillFlash, edgeLevel: 0.84) }
        case .spark:
            if request.flashFired {
                light = Stage.falloff(Stage.apply(cube: PackColour.directFlash, to: image),
                                      inner: 0.32, outer: 1, edgeLevel: 0.42)
            }
            light = Stage.smearColour(light, sigma: 2.4 * scale)
            if strength > 0 {
                light = Stage.smearStreaks(light, threshold: 0.91, length: 54 * scale * strength, amount: 0.23 * strength)
            }
        case .attic, .peel:
            if request.flashFired {
                light = Stage.falloff(Stage.apply(cube: PackColour.printFlash, to: image),
                                      inner: 0.28, outer: 1, edgeLevel: camera == .peel ? 0.8 : 0.5)
            }
        case .ember:
            // A little chroma averaging before the foliage key keeps red
            // speckles off fine edges without blurring the luminance detail.
            light = Stage.smearColour(image, sigma: max(0.72, 2.2 * scale))
        case .storybook: break
        }
        let print = grade(light, adjustment: strength - 1)
        let finderGrain = request.isLive || edge <= 1200
        func stock(_ picture: CIImage, _ grain: CGFloat, _ size: CGFloat, _ edgeLevel: CGFloat) -> CIImage {
            let shaded = Stage.falloff(picture, inner: 0.46, outer: 1.04, edgeLevel: edgeLevel)
            guard grain > 0 else { return shaded }
            // Use the same grain on a finder-size review as on the moving LCD.
            if finderGrain {
                return Stage.noise(shaded, seed: request.seed, luminance: grain * 0.52,
                                   chroma: 0, grainSize: max(1, size * scale))
            }
            let amount = camera == .grindhouse ? grain : grain * 0.62
            return Stage.filmGrain(shaded, seed: request.seed, amount: amount, size: max(1, size * scale),
                                   chroma: amount * 0.16)
        }
        switch camera {
        case .blockbuster:
            // Meter the original light. Lay the streak over the finished dye
            // colours so the teal shadow curve cannot swallow its blue core.
            let flared = Self.streaks(image, strength: strength, over: print)
            return stock(flared, 0.034, 0.85, 0.86)
        case .storybook:
            guard strength != 1 else { return stock(print, 0.046, 0.9, 0.97) }
            let pastel = CIFilter.colorControls()
            pastel.inputImage = print
            pastel.saturation = 1 - 0.22 * Float(strength - 1)
            pastel.contrast = 1 - 0.10 * Float(strength - 1)
            return stock(Stage.clamp(pastel.outputImage ?? print), 0.046, 0.9, 0.97)
        case .midnight:
            let exposed = Self.scatter(image, strength: strength, halation: true, over: print)
            return stock(exposed, 0.074, 1.27, 0.73)
        case .dreamscape: return stock(print, 0.032, 0.85, 0.79)
        case .grindhouse:
            // Coarser clumps already have more contrast after resampling.
            // Keep faces visible at the default, even on a full-size print.
            let size = 1.9 + 1.1 * strength
            let pitch = max(1, size * scale)
            let amount = 0.124 * strength / (finderGrain ? 1 : max(1, pitch * 0.85))
            return stock(print, amount, size, 0.72)
        case .sitter: return stock(print, 0.034, 0.92, 0.93)
        case .spark:
            // The small CCD runs out of headroom early. Keep the lavender rim
            // close to blown detail and most of the colour noise in the shadows.
            let clipped = Stage.clipHighlights(print, at: 0.94)
            let rim = PinkCompactLook.fringe(clipped, sigma: 2.8 * scale)
            let lit = Self.stars(image, over: rim, strength: strength, live: request.isLive)
            let noisy = Stage.grain(lit, seed: request.seed, base: 0.009, shadows: 0.043,
                                    size: max(1, 1.9 * scale), chroma: 0.071)
            let crisp = Stage.sharpen(noisy, radius: 1.85 * scale, intensity: 1.15)
            return Stage.blocks(Stage.clamp(crisp), size: 8 * edge / workingLongEdge, strength: 0.13)
        case .attic:
            let tint = (1 + 0.11 * strength, 1 - 0.085 * strength, 1 + 0.05 * strength)
            let faded = strength == 0 ? print : Stage.colourShading(print, centre: (1, 1, 1), corners: tint)
            return stock(faded, 0.078, 1.15, 0.82)
        case .peel:
            let soft = strength == 0 ? print : Stage.cornerSmear(print, sigma: 10 * scale * strength, clear: 0.29, lean: 0.11)
            return stock(soft, 0.074, 1.23, 0.68)
        case .ember: return stock(print, 0.083, 1.1, 0.78)
        }
    }

    /// Interpolate the two grades before adding grain. Keep the normal
    /// finder and both end stops to a single colour lookup.
    private func grade(_ light: CIImage, adjustment: CGFloat) -> CIImage {
        guard adjustment != 0, let end = PackColour.endTable(for: camera, right: adjustment > 0) else {
            return Stage.apply(cube: PackColour.table(for: camera), to: light)
        }
        let target = Stage.apply(cube: end, to: light)
        guard abs(adjustment) < 1 else { return target }
        let mix = CIFilter.dissolveTransition()
        mix.inputImage = Stage.apply(cube: PackColour.table(for: camera), to: light)
        mix.targetImage = target
        mix.time = Float(abs(adjustment))
        return mix.outputImage?.cropped(to: light.extent) ?? target
    }

    func frame(_ image: CIImage, _ request: RenderRequest) -> CIImage {
        var out = image
        if !request.keepsShape {
            var crop = Edits()
            crop.aspect = Double(camera.aspect)
            out = LookRenderer.apply(crop, to: image)
        }
        // Some gates (notably 1.85 at 960 px) round to an odd number of
        // lines. Trim one pixel for the video encoder, never for a print.
        if request.movieFrame != nil {
            let w = floor(out.extent.width / 2) * 2
            let h = floor(out.extent.height / 2) * 2
            if w >= 2, h >= 2 { out = out.cropped(to: CGRect(origin: out.extent.origin, size: CGSize(width: w, height: h))) }
        }
        if camera == .grindhouse, let frame = request.movieFrame {
            // A slightly loose gate. The finder stays steady while composing a still.
            let t = CGFloat(frame % 120) * .pi / 60
            let dx = out.extent.width * 0.0014 * sin(t * 13)
            let dy = out.extent.height * 0.002 * cos(t * 23)
            out = out.clampedToExtent().transformed(by: CGAffineTransform(translationX: dx, y: dy)).cropped(to: out.extent)
        }
        return camera == .spark ? Stage.stamped(out, request) : out
    }

    /// Both effects start with neutral highlight energy before grading and
    /// grain. Scatter is soft and broad. The red return only reaches pixels
    /// darker than their neighbours, so a white wall does not turn pink.
    static func scatter(_ image: CIImage, strength: CGFloat, halation: Bool, over picture: CIImage? = nil) -> CIImage {
        let base = picture ?? image
        guard strength > 0 else { return base }
        let rect = image.extent
        let scale = max(rect.width, rect.height) / 2000
        let linear = image.applyingFilter("CISRGBToneCurveToLinear")
        let light = Stage.monochrome(linear)
        let threshold: CGFloat = halation ? 0.62 : 0.39
        let gain = 1 / (1 - threshold), bias = -threshold * gain
        let hot = Stage.scale(light, by: (gain, gain, gain), plus: (bias, bias, bias))
        let near = Stage.soften(hot, sigma: (halation ? 6.0 : 10) * scale)
        let far = Stage.soften(hot, sigma: (halation ? 13 : 39) * scale)
        let mix: CGFloat = halation ? 0.84 : 0.52
        let spread = Stage.scale(near, by: (mix, mix, mix)).applyingFilter("CIAdditionCompositing", parameters: [
            kCIInputBackgroundImageKey: Stage.scale(far, by: (1 - mix, 1 - mix, 1 - mix))])
        if halation {
            // Returning light is extra exposure. Add in linear light so
            // the faint outer rim survives in dark blue surroundings and
            // rolls away against a bright subject. Keep white cores neutral.
            let rim = hot.applyingFilter("CISubtractBlendMode", parameters: [kCIInputBackgroundImageKey: spread])
            let energy = Stage.scale(rim, by: (strength * 0.46, strength * 0.038, 0))
            let linearPrint = base.applyingFilter("CISRGBToneCurveToLinear")
            // Linear dodge adds RGB while retaining opaque alpha through
            // the following tone conversion.
            let exposed = energy.applyingFilter("CILinearDodgeBlendMode", parameters: [kCIInputBackgroundImageKey: linearPrint])
            return Stage.clamp(exposed.applyingFilter("CILinearToSRGBToneCurve")).cropped(to: rect)
        }
        let haze = strength * 0.58
        let glow = Stage.scale(spread, by: (haze, haze, haze))
        return glow.applyingFilter("CIScreenBlendMode", parameters: [kCIInputBackgroundImageKey: base])
            .cropped(to: rect)
    }

    /// A street light is bright on both axes. Meter its surroundings with
    /// soft samples so one spoke of a starburst can't veto the whole lamp.
    static func pointLights(_ image: CIImage, limit: CGFloat = 640, streak: Bool = false) -> (mask: CIImage, scale: CGAffineTransform) {
        let rect = image.extent
        let luma = Stage.monochrome(image)
        // Extract before shrinking. Pinpoint reflections can be smaller than
        // a pixel in the working mask. The full-resolution image stays sharp.
        // Thin lights lose peak brightness in a developed still. Roll into
        // Marquee's flare sooner, retaining the stricter cut for Spark's stars.
        let bright = streak
            ? Stage.scale(luma, by: (4, 4, 4), plus: (-2.6, -2.6, -2.6))
            : Stage.scale(luma, by: (6, 6, 6), plus: (-4.8, -4.8, -4.8))
        let scale = min(1, limit / rect.width)
        let smaller = CGAffineTransform(scaleX: scale, y: scale)
        let small = luma.transformed(by: smaller)
        let area = small.extent
        let reach = max(3, area.width * 0.038)
        let source = Stage.soften(small, sigma: reach * 0.19).clampedToExtent()
        func neighbour(_ x: CGFloat, _ y: CGFloat) -> CIImage {
            source.transformed(by: CGAffineTransform(translationX: x, y: y)).cropped(to: area)
        }
        func brighter(_ a: CIImage, _ b: CIImage) -> CIImage {
            a.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: b])
        }
        let across = brighter(neighbour(reach, 0), neighbour(-reach, 0))
        let along = brighter(neighbour(0, reach), neighbour(0, -reach))
        // At a window corner the axis samples can both land half off the
        // glass. One diagonal still sees the bright interior.
        let d = reach * 0.707
        let rising = brighter(neighbour(d, d), neighbour(-d, -d))
        let falling = brighter(neighbour(d, -d), neighbour(-d, d))
        let surround = brighter(brighter(across, along), brighter(rising, falling))
        let isolated = Stage.scale(surround, by: (-3, -3, -3), plus: (2.1, 2.1, 2.1))
        let highlights = Stage.soften(bright, sigma: max(0.5, rect.width * 0.0012)).transformed(by: smaller)
        let mask = highlights.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: isolated])
        return (mask, smaller)
    }

    /// A four-point filter. Measure the original, before the CCD clips or
    /// adds its own streaks. Keep all four rays on the same glass axis.
    static func stars(_ original: CIImage, over print: CIImage, strength: CGFloat, live: Bool = false) -> CIImage {
        guard strength > 0 else { return print }
        let (mask, down) = pointLights(original, limit: live ? 320 : 640)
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
        func ray(_ angle: Float, length: CGFloat) -> CIImage {
            let blur = CIFilter.motionBlur()
            blur.inputImage = glints.composited(over: CIImage(color: .black))
            blur.radius = Float(length * width)
            blur.angle = angle
            return blur.outputImage!.cropped(to: area)
        }
        func add(_ a: CIImage, _ b: CIImage) -> CIImage {
            a.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: b])
        }
        func cross(_ length: CGFloat) -> CIImage {
            add(ray(0.60, length: length), ray(0.60 + .pi / 2, length: length))
        }
        // One pass per axis for the small moving screen. The still adds
        // a brighter core while keeping the same reach and orientation.
        let wing = (live ? 3.8 : 2.8) * strength
        var light = Stage.scale(cross(0.038), by: (wing, wing, wing))
        if !live {
            let core = 1.5 * strength
            light = add(light, Stage.scale(cross(0.017), by: (core, core, core)))
        }
        let rays = multiply(light, dark).transformed(by: down.inverted())
        return rays.applyingFilter("CIScreenBlendMode", parameters: [kCIInputBackgroundImageKey: print])
            .cropped(to: print.extent)
    }

    static func streaks(_ image: CIImage, strength: CGFloat = 1, over picture: CIImage? = nil) -> CIImage {
        let base = picture ?? image
        guard strength > 0 else { return base }
        let rect = image.extent
        let (mask, smaller) = pointLights(image, streak: true)
        let area = mask.extent
        func sweep(_ input: CIImage, _ span: CGFloat) -> CIImage {
            let blur = CIFilter.motionBlur()
            blur.inputImage = input.composited(over: CIImage(color: .black))
            blur.angle = 0
            blur.radius = Float(area.width * span)
            return blur.outputImage!.cropped(to: area)
        }
        // Concentrate the flare on the brightest row of each source. A large
        // bulb otherwise paints a thick band as tall as the entire light.
        let smooth = Stage.soften(mask, sigma: max(1, area.width * 0.0045))
        let step = max(1.3, area.width * 0.003)
        let above = smooth.clampedToExtent().transformed(by: CGAffineTransform(translationX: 0, y: step))
        let below = smooth.clampedToExtent().transformed(by: CGAffineTransform(translationX: 0, y: -step))
        let neighbours = above.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: below])
        let crest = neighbours.applyingFilter("CISubtractBlendMode",
            parameters: [kCIInputBackgroundImageKey: smooth]).cropped(to: area)
        let hot = Stage.scale(crest, by: (17, 17, 17))
        // Two overlapping sweeps taper the ends. Leave a little scattered
        // light near the filament, with a sharper line at longer distances.
        let core = sweep(hot, 0.031)
        // Limit each source before spreading it. Compressing the finished
        // wing turns adjacent bright lamps into one flat stripe.
        let source = Stage.apply(cube: flareResponse, to: Stage.scale(core, by: (11, 11, 11)))
        let wing = sweep(sweep(source, 0.050), 0.050)
        let haze = Stage.soften(core, sigma: max(1, area.width * 0.004))
        let energy = Stage.scale(haze, by: (5, 5, 5))
            .applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: wing])
        let line = Stage.scale(energy, by: (0.18 * strength, 0.48 * strength, strength))
            .transformed(by: smaller.inverted())
        return line.applyingFilter("CIScreenBlendMode", parameters: [kCIInputBackgroundImageKey: base]).cropped(to: rect)
    }

    private static let flareResponse = Stage.cube { c in
        let intensity = c.r / (0.045 + c.r)
        return (intensity, intensity, intensity)
    }
}
