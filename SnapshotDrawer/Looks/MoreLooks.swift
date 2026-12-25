import CoreImage
import Foundation

// Each look is a short recipe built from `Stage`. `scale` shrinks pixel-sized effects so the
// live view, rendered small, matches the finished picture.
private func scale(of image: CIImage, for look: any Look) -> CGFloat {
    max(image.extent.width, image.extent.height) / look.workingLongEdge
}

/// A 2002 two-megapixel silver brick: cool, flat, noisy and blocky.
struct SilverBrickLook: Look {
    let id = "silver-brick"
    private static let bulb = Stage.flashTable(extra: (0.52, 0.63, 0.94))
    let workingLongEdge: CGFloat = 1600
    let remade = true
    // An early sensor and the first crude processing: a cool, slightly green white balance, primaries
    // turned right up (electric sky, neon grass), a steep curve that stops dead at white. Because red is
    // held back, things on their way to white pass through cyan first, as they did.
    private static let table = Stage.cube { c in
        var c: Stage.RGB = (c.r * 0.93, c.g * 1.02, c.b * 1.06)
        let l = Stage.luma(c)
        c = (l + (c.r - l) * 1.30, l + (c.g - l) * 1.38, l + (c.b - l) * 1.50)
        func tone(_ v: Float) -> Float {
            let x = min(1, max(0, v * 1.16))
            return powf(x + (x * x * (3 - 2 * x) - x) * 0.45, 1.05)
        }
        c = (tone(c.r), tone(c.g), tone(c.b))
        let dark = powf(1 - min(1, max(0, Stage.luma(c))), 3)
        // Black was never black on these: a cool grey, measured at about a tenth of the way up.
        return (0.060 + c.r * 0.94, 0.066 + c.g * 0.934 + 0.006 * dark, 0.070 + c.b * 0.93 + 0.035 * dark)
    }
    /// The same camera left at its factory white balance: icy blue in the light and the
    /// dark alike, a grey-blue black, and a top that gives out early.
    private static let cold = Stage.cube { c in
        var c: Stage.RGB = (c.r * 0.945, c.g * 0.965, c.b * 1.10)
        let l = Stage.luma(c)
        c = (l + (c.r - l) * 1.12, l + (c.g - l) * 0.98, l + (c.b - l) * 1.22)
        func tone(_ v: Float) -> Float {
            let x = min(1, max(0, v * 1.20))
            return x + (x * x * (3 - 2 * x) - x) * 0.22
        }
        c = (tone(c.r), tone(c.g), tone(c.b))
        return (0.078 + c.r * 0.912, 0.080 + c.g * 0.912, 0.112 + c.b * 0.888)
    }
    private func remade(_ image: CIImage, _ r: RenderRequest, _ s: CGFloat) -> CIImage {
        var out = Stage.cornerSmear(image, sigma: 4 * s, clear: 0.5)
        if r.flashFired { out = Stage.flash(out, bulb: Self.bulb, edgeLevel: 0.36) }
        out = Stage.falloff(out, inner: 0.6, outer: 1.05, edgeLevel: 0.80)
        out = Stage.apply(cube: Self.cold, to: out)
        out = PinkCompactLook.fringe(out, sigma: 5 * s)
        out = Stage.soften(out, sigma: 1.1 * s)
        out = Stage.falseColour(out, by: 1.2 * s)
        out = Stage.grain(out, seed: r.seed, base: 0.018, shadows: 0.026, size: max(1, (2 * s).rounded()), chroma: 0.08)
        out = Stage.smearColour(out, sigma: 3.0 * s)
        out = Stage.sharpen(out, radius: 2.4 * s, intensity: 1.7)
        out = Stage.blocks(out, size: 8 * s, strength: 0.32)
        return Stage.clamp(out)
    }
    func treatment(_ image: CIImage, _ r: RenderRequest) -> CIImage {
        let s = scale(of: image, for: self)
        if r.film != nil { return remade(image, r, s) }
        var out = Stage.cornerSmear(image, sigma: 3 * s, clear: 0.6)
        if r.flashFired { out = Stage.flash(out, bulb: Self.bulb, edgeLevel: 0.36) }
        out = Stage.falloff(out, inner: 0.6, outer: 1.05, edgeLevel: 0.80)
        out = Stage.apply(cube: Self.table, to: out)
        out = PinkCompactLook.fringe(out, sigma: 4.5 * s)
        // Two megapixels resolved less than they counted, and the colour along edges was guessed.
        out = Stage.soften(out, sigma: 0.8 * s)
        out = Stage.falseColour(out, by: 0.9 * s)
        // Noise in the blue of the shadows, colour that runs past its edges, and a thick pale line
        // round everything from the sharpening.
        out = Stage.grain(out, seed: r.seed, base: 0.02, shadows: 0.03, size: max(1, (2 * s).rounded()), chroma: 0.09)
        out = Stage.smearColour(out, sigma: 2.0 * s)
        out = Stage.sharpen(out, radius: 2.2 * s, intensity: 1.5)
        out = Stage.blocks(out, size: 8 * s, strength: 0.24)
        return Stage.clamp(out)
    }
    func frame(_ image: CIImage, _ r: RenderRequest) -> CIImage { Stage.stamped(image, r) }
}

/// A drugstore disposable, as the prints came back from the lab: a fixed plastic lens, ISO 400 colour
/// negative, and a minilab scanner deciding the colour. What makes it is how negative film takes light
/// (bright things go creamy and never hard white; dark things come back thin, grainy and a little green),
/// not a tint laid over a phone picture.
struct DisposableLook: Look {
    let id = "disposable"
    let workingLongEdge: CGFloat = 2400
    let onFilm = true
    private static let stock = Film(), tables = stock.tables

    private static func film(flash: Bool) -> Data {
        Stage.cube { c in
            // The lab's colour: reds and skin toward gold, blues toward cyan, greens a little yellow.
            var r = 1.05 * c.r + 0.03 * c.g - 0.08 * c.b
            var g = -0.04 * c.r + 0.98 * c.g + 0.06 * c.b
            var b = -0.02 * c.r + 0.06 * c.g + 0.96 * c.b
            (r, g, b) = Stage.saturate((r, g, b), 1.14)
            // Daylight on a fixed exposure is over, and negative film takes it: more light, steeper
            // middle, and a long soft shoulder in place of a hard white.
            func tone(_ v: Float) -> Float {
                var x = min(1.3, max(0, v)) * 1.22
                let mid = min(1, x)
                x += (mid * mid * (3 - 2 * mid) - mid) * 0.30
                if x > 0.68 { x = 0.68 + 0.30 * (1 - expf(-(x - 0.68) / 0.26)) }
                // The toe: the darkest part sinks, then the scan lifts what is left.
                return powf(max(0, x), 1.03)
            }
            r = tone(r); g = tone(g); b = tone(b)
            let l = min(1, max(0, Stage.luma((r, g, b))))
            let shadow = powf(1 - l, 3), bright = l * l
            // With no flash the dark is thin negative lifted by the scanner: milky and green-brown.
            // With flash the subject was properly exposed and the dark behind it stays dense.
            let lift: Float = flash ? 0.008 : 0.055
            return (r + shadow * lift * 0.85 + bright * 0.022,
                    g + shadow * lift * 1.15 + bright * 0.012,
                    b + shadow * lift * 0.80 - bright * 0.040)
        }
    }
    private static let daylight = film(flash: false), flashed = film(flash: true)

    func treatment(_ image: CIImage, _ r: RenderRequest) -> CIImage {
        let s = scale(of: image, for: self)
        if r.film != nil { return onFilm(image, r, s) }
        // The lens first: a touch soft all over, smeared at the corners, darker at the edges.
        var out = Stage.soften(image, sigma: 1.1 * s)
        out = Stage.cornerSmear(out, sigma: 7 * s, clear: 0.45)
        if r.flashFired { out = Stage.flash(out, bulb: Stage.neutralFlash, edgeLevel: 0.22) }
        out = Stage.falloff(out, inner: 0.40, outer: 1.10, edgeLevel: 0.66)
        // Then the film.
        out = Stage.apply(cube: r.flashFired ? Self.flashed : Self.daylight, to: out)
        out = Stage.halation(out, threshold: 0.80, sigma: 10 * s, amount: 0.55)
        out = Stage.bloom(out, threshold: 0.78, sigma: 5 * s, amount: 0.10)
        out = Stage.filmGrain(out, seed: r.seed, amount: 0.10, size: max(1, 1.4 * s), chroma: 0.02)
        // Stray light is rare: about one frame in twenty, either side.
        if r.seed % 20 == 3, !r.isLive { out = Stage.lightLeak(out, seed: r.seed) }
        return Stage.clamp(out)
    }
    /// The same camera in scene light, from the lens to the print.
    private func onFilm(_ image: CIImage, _ r: RenderRequest, _ s: CGFloat) -> CIImage {
        var light = SceneLight.unfold(image, r.fold)
        // A fixed shutter and fast film: over, if anything.
        let speed = r.flashFired ? 1.25 : 1.35
        light = Film.scale(light, by: (speed, speed, speed))
        light = Stage.soften(light, sigma: 1.0 * s)
        light = Stage.cornerSmear(light, sigma: 7 * s, clear: 0.45)
        // The little bulb does not reach the corners.
        if r.flashFired { light = Stage.falloff(light, inner: 0.24, outer: 1.05, edgeLevel: 0.22) }
        light = Stage.falloff(light, inner: 0.35, outer: 1.10, edgeLevel: 0.42)
        // Stray light is rare: about one frame in twenty. It falls on the film like any other.
        if r.seed % 20 == 3, !r.isLive { light = Film.leak(light, seed: r.seed) }
        return Stage.clamp(Self.stock.develop(light, tables: Self.tables, seed: r.seed))
    }
    func frame(_ image: CIImage, _ r: RenderRequest) -> CIImage { image }
}

/// An instant camera: square, soft, with milky blacks and a faint green-blue cast.
struct InstantLook: Look {
    let id = "instant"
    let workingLongEdge: CGFloat = 1300
    // Integral film holds only three or four stops and has no true black or white of its own: the dark
    // stops at a brown-green, the light at a cream, and everything between is steep.
    private static let table = Stage.cube { c in
        var c = Stage.saturate(c, 0.80)
        func tone(_ v: Float) -> Float {
            // Steep in the middle, so that light and dark both run out early.
            let x = min(1, max(0, (v - 0.5) * 1.35 + 0.58))
            return x + (x * x * (3 - 2 * x) - x) * 0.55
        }
        c = (tone(c.r), tone(c.g), tone(c.b))
        let l = min(1, max(0, Stage.luma(c))), shadow = (1 - l) * (1 - l), bright = l * l
        // Between the film's own dark and its own light; pink creeps into the highlights, green into the shade.
        // The film's whole range is about 45 to 1: its black is a deep grey, never black.
        return (0.118 + c.r * 0.822 + 0.022 * bright - 0.010 * shadow,
                0.122 + c.g * 0.798 + 0.004 * bright + 0.018 * shadow,
                0.106 + c.b * 0.732 - 0.020 * bright + 0.004 * shadow)
    }
    let onFilm = true, filmSince = 2
    /// Integral film again, in scene light: a short range, a cream for white, a deep green-grey for black, and
    /// colours that keep to themselves. A lamp goes to cream slowly instead of running out.
    private static let stock: Film = {
        var film = Film()
        film.gamma = .init(0.56, 0.56, 0.55)
        film.shoulder = 2.2
        film.restraint = [.init(0, 0.28, 0.14), .init(0.18, 0, 0.16), .init(0.06, 0.12, 0)]
        film.restraintFrom = -0.9
        film.paperGamma = .init(2.30, 2.22, 2.05)
        film.paperBlack = 1.75
        film.paperShoulder = 0.45
        film.greyDensity = 0.60
        film.timing = .init(-0.020, -0.012, 0.050)
        film.white = .init(0.970, 0.935, 0.825)
        film.veil = .init(0.007, 0.0085, 0.007)
        film.shade = .init(-0.012, 0.012, 0.002)
        film.glow = .init(0.020, -0.006, -0.010)
        film.halation = .init(0.045, 0.020, 0.008)
        film.halationSpread = 160
        film.grain = 0.020
        film.grainSize = 24
        return film
    }()
    private static let tables = stock.tables
    private func onFilm(_ image: CIImage, _ r: RenderRequest, _ s: CGFloat) -> CIImage {
        var light = SceneLight.unfold(image, r.fold)
        light = Film.scale(light, by: (1.30, 1.30, 1.30))
        light = Stage.soften(light, sigma: 1.2 * s)
        light = Stage.cornerSmear(light, sigma: 6 * s, clear: 0.5)
        if r.flashFired { light = Stage.falloff(light, inner: 0.28, outer: 1.05, edgeLevel: 0.28) }
        light = Stage.falloff(light, inner: 0.45, outer: 1.1, edgeLevel: 0.55)
        return Stage.clamp(Self.stock.develop(light, tables: Self.tables, seed: r.seed))
    }
    func treatment(_ image: CIImage, _ r: RenderRequest) -> CIImage {
        let s = scale(of: image, for: self)
        if r.isOnFilm(self) { return onFilm(image, r, s) }
        // One plastic element: soft everywhere, softer at the corners.
        var out = Stage.soften(image, sigma: 1.5 * s)
        out = Stage.cornerSmear(out, sigma: 6 * s, clear: 0.5)
        if r.flashFired { out = Stage.flash(out, bulb: Stage.neutralFlash, edgeLevel: 0.30) }
        out = Stage.falloff(out, inner: 0.45, outer: 1.1, edgeLevel: 0.70)
        out = Stage.apply(cube: Self.table, to: out)
        out = Stage.bloom(out, threshold: 0.72, sigma: 8 * s, amount: 0.22)
        out = Stage.grain(out, seed: r.seed, base: 0.03, shadows: 0.035, size: 1, chroma: 0.02)
        return Stage.clamp(out)
    }
    func frame(_ image: CIImage, _ r: RenderRequest) -> CIImage { r.keepsShape ? image : Stage.centreSquare(image) }
}

/// A handheld console's camera cartridge: a couple of hundred pixels across, four shades and no colour,
/// with every tone in between made of dots. The sensor sharpened edges hard, which is why faces came out
/// as outlines. Shown the way the console's own screen tinted it: pale olive down to near-black green.
struct HandheldLook: Look {
    let id = "flip-phone"
    let workingLongEdge: CGFloat = 240
    var pixelated: Bool { true }
    private static let table = Stage.cube { c in
        // The little sensor saw red and green far better than blue, so skies came out darker than skin.
        let seen = 0.5 * c.r + 0.42 * c.g + 0.08 * c.b
        let grey = Stage.contrast((seen, seen, seen), 0.35).r
        return (grey * 0.92 + 0.04, grey * 0.92 + 0.04, grey * 0.92 + 0.04)
    }
    /// Four greys become the four shades of the screen.
    private static let tint = Stage.cube { c in
        let v = min(1, max(0, c.g))
        return (0.07 + v * 0.77, 0.13 + v * 0.77, 0.10 + v * 0.60)
    }
    func treatment(_ image: CIImage, _ r: RenderRequest) -> CIImage {
        let edge = (workingLongEdge * r.detail).rounded()
        let small = max(image.extent.width, image.extent.height) > edge ? LookRenderer.resize(image, longEdge: edge) : image
        // The sensor itself drew round every edge before anything else happened, which is why faces came out as outlines.
        var out = Stage.apply(cube: Self.table, to: small)
        out = Stage.clamp(Stage.outlineEdges(out, amount: 1.0))
        out = Stage.fourShades(out)
        return Stage.clamp(Stage.apply(cube: Self.tint, to: out))
    }
    func frame(_ image: CIImage, _ r: RenderRequest) -> CIImage { image }
}

/// A tape camcorder's photo mode: soft, washed-out highlights and visible scan lines.
struct CamcorderLook: Look {
    let id = "camcorder"
    let workingLongEdge: CGFloat = 720
    // Digital tape: a cool white balance, colour a little hot, and video's own range, which sits just
    // off black and stops dead at white.
    private static let table = Stage.cube { c in
        var c = Stage.saturate((c.r * 0.97, c.g * 1.0, c.b * 1.05), 1.18)
        func tone(_ v: Float) -> Float {
            let x = min(1, max(0, v * 1.15))
            return 0.035 + 0.965 * (x + (x * x * (3 - 2 * x) - x) * 0.22)
        }
        c = (tone(c.r), tone(c.g), tone(c.b))
        return c
    }
    func treatment(_ image: CIImage, _ r: RenderRequest) -> CIImage {
        let s = scale(of: image, for: self)
        var out = Stage.soften(image, sigma: 0.9 * s)
        if r.flashFired { out = Stage.flash(out, edgeLevel: 0.5) }
        out = Stage.apply(cube: Self.table, to: out)
        // Lights too bright for the sensor draw a streak up and down through themselves, and glow.
        out = Stage.smearStreaks(out, threshold: 0.93, length: 70 * s, amount: 0.5)
        out = Stage.bloom(out, threshold: 0.8, sigma: 5 * s, amount: 0.22)
        // Tape kept a quarter of the colour detail: colour runs past its edges.
        out = Stage.smearColour(out, sigma: 2.2 * s)
        // And it arrives late, a little to the right of what it belongs to.
        out = Stage.lateColour(out, by: 2.5 * s, smear: 4 * s)
        // Fine noise in the brightness; in the colour, slow blotches several pixels across.
        out = Stage.noise(out, seed: r.seed, luminance: 0.03, chroma: 0.03, chromaBlur: 1.2)
        out = Stage.noise(out, seed: r.seed &+ 7, luminance: 0, chroma: 0.20, chromaBlur: 5 * s)
        out = Stage.ringAlongLines(out, amount: 1.0)
        out = Stage.scanLines(out, height: max(1, (2 * s).rounded()), level: 0.90)
        return Stage.clamp(out)
    }
    func frame(_ image: CIImage, _ r: RenderRequest) -> CIImage { Stage.stamped(image, r) }
}

/// A kids' toy camera: a tiny sensor, loud colour and big square pixels. Colours step in coarse bands, as
/// its cheap chip quantised them, but with enough steps that a face is still a face.
struct ToyLook: Look {
    let id = "toy"
    private static let bulb = Stage.flashTable(extra: (0.34, 0.38, 0.33))
    let workingLongEdge: CGFloat = 320
    var pixelated: Bool { true }
    // A sensor the size of a lentil behind a plastic bead: colour turned up as far as it goes, a cold
    // cast, and no range at all, so anything bright is simply white.
    private static let table = Stage.cube { c in
        var c = Stage.saturate((c.r * 0.96, c.g * 1.0, c.b * 1.08), 1.65)
        func tone(_ v: Float) -> Float {
            let x = min(1, max(0, v * 1.22 + 0.02))
            return x + (x * x * (3 - 2 * x) - x) * 0.5
        }
        c = (tone(c.r), tone(c.g), tone(c.b))
        return c
    }
    func treatment(_ image: CIImage, _ r: RenderRequest) -> CIImage {
        // Shrink to the toy's own pixel count first, so its pixels are the picture's pixels.
        let edge = (workingLongEdge * r.detail).rounded()
        let small = max(image.extent.width, image.extent.height) > edge ? LookRenderer.resize(image, longEdge: edge) : image
        // Pink in the middle and green at the corners, as these always were.
        var out = Stage.colourShading(small, centre: (1.07, 0.97, 1.04), corners: (0.88, 1.04, 0.92))
        if r.flashFired { out = Stage.flash(out, bulb: Self.bulb, edgeLevel: 0.55) }
        out = Stage.apply(cube: Self.table, to: out)
        out = Stage.noise(out, seed: r.seed, luminance: 0.03, chroma: 0.05, chromaBlur: 0.8)
        // Read out a row at a time, and every row a little different.
        out = Stage.rowNoise(out, seed: r.seed, amount: 0.035)
        out = Stage.sharpen(out, radius: 1.0, intensity: 0.9)
        return Stage.clamp(Stage.fewColours(out, levels: 10, dither: 0.05))
    }
    func frame(_ image: CIImage, _ r: RenderRequest) -> CIImage { image }
}

/// A black-and-white rangefinder: deep contrast and fine, even grain.
struct RangefinderLook: Look {
    let id = "bw-rangefinder"
    let workingLongEdge: CGFloat = 2600
    // Fast film pushed two stops: the shadows fall into the toe and block up, the middle is steep, and
    // the top rolls over gently and never clips.
    private static let table = Stage.cube { c in
        // How the film saw colour: skin and lips light, blue sky a little darker than the eye has it.
        let grey = 0.42 * c.r + 0.46 * c.g + 0.12 * c.b
        var x = min(1.2, max(0, grey)) * 1.12
        let mid = min(1, x)
        x += (mid * mid * (3 - 2 * mid) - mid) * 0.75
        if x > 0.70 { x = 0.70 + 0.28 * (1 - expf(-(x - 0.70) / 0.24)) }
        let v = powf(max(0, x), 1.25) + 0.012
        return (v, v, v)
    }
    let onFilm = true, filmSince = 2
    /// The same pushed film in scene light. All three layers see the one mixture, so there is no colour to print.
    private static let stock: Film = {
        var film = Film()
        film.sensitivity = Array(repeating: .init(0.38, 0.47, 0.15), count: 3)
        film.gamma = .init(repeating: 0.72)
        film.toe = -1.45
        film.shoulder = 2.1
        film.restraint = Array(repeating: .init(repeating: 0), count: 3)
        film.paperGamma = .init(repeating: 2.35)
        film.paperBlack = 2.2
        film.greyDensity = 0.66
        film.timing = .init(repeating: 0)
        film.white = .init(repeating: 0.975)
        film.veil = .init(repeating: 0.0025)
        film.halation = .init(repeating: 0.06)
        film.halationSpread = 90
        film.grain = 0.085
        film.grainSize = 14
        return film
    }()
    private static let tables = stock.tables
    private func onFilm(_ image: CIImage, _ r: RenderRequest, _ s: CGFloat) -> CIImage {
        var light = SceneLight.unfold(image, r.fold)
        light = Film.scale(light, by: (0.98, 0.98, 0.98))
        light = Stage.soften(light, sigma: 0.6 * s)
        if r.flashFired { light = Stage.falloff(light, inner: 0.30, outer: 1.08, edgeLevel: 0.30) }
        light = Stage.falloff(light, inner: 0.45, outer: 1.1, edgeLevel: 0.48)
        return Stage.clamp(Stage.monochrome(Self.stock.develop(light, tables: Self.tables, seed: r.seed)))
    }
    func treatment(_ image: CIImage, _ r: RenderRequest) -> CIImage {
        let s = scale(of: image, for: self)
        if r.isOnFilm(self) { return onFilm(image, r, s) }
        var out = image
        if r.flashFired { out = Stage.flash(out, bulb: Stage.neutralFlash, edgeLevel: 0.35) }
        out = Stage.falloff(out, inner: 0.5, outer: 1.1, edgeLevel: 0.68)
        out = Stage.apply(cube: Self.table, to: out)
        out = Stage.bloom(out, threshold: 0.78, sigma: 9 * s, amount: 0.22)
        // Grain is what the picture is made of, not something on top of it: the fine detail goes first.
        out = Stage.soften(out, sigma: 0.8 * s)
        out = Stage.filmGrain(out, seed: r.seed, amount: 0.13, size: max(1, 1.5 * s))
        return Stage.clamp(Stage.monochrome(out))
    }
    func frame(_ image: CIImage, _ r: RenderRequest) -> CIImage { image }
}

/// A rubber-armoured waterproof compact: loud blues and greens, crunchy sharpening.
struct ToughLook: Look {
    let id = "tough"
    let workingLongEdge: CGFloat = 2800
    let remade = true
    private static let table = Stage.cube { c in
        var c = Stage.saturate(c, 1.30)
        c = Stage.contrast(c, 0.30)
        // Warm, as these were: reds the strongest colour and pushed toward orange, skin a little orange with them.
        let red = min(1, max(0, (c.r - max(c.g, c.b)) * 2.5))
        // Blues and greens stay strong and a touch cool, so water is still water.
        let cool = min(1, max(0, (max(c.g, c.b) - c.r) * 2.5))
        // The flat window in front of the lens throws a thin veil over the dark.
        return (c.r * (1.04 + 0.05 * red) * 0.965 + 0.030, c.g * (1.0 + 0.07 * red + 0.03 * cool) * 0.965 + 0.032, c.b * (0.95 + 0.10 * cool) * 0.965 + 0.036)
    }
    /// Since the film engine it is the little box people strapped to helmets: everything in, and all of it bent.
    func lens(_ image: CIImage, _ r: RenderRequest) -> CIImage { r.film == nil ? image : Fisheye.bend(image) }

    /// Hard daylight colour: deep blue sky, green water, black blacks, and nothing done to flatter a face.
    private static let vivid = Stage.cube { c in
        var c = Stage.saturate(c, 1.16)
        let cool = min(1, max(0, (max(c.g, c.b) - c.r) * 2.5))
        func tone(_ v: Float) -> Float {
            let x = min(1, max(0, v * 1.24))
            return x + (x * x * (3 - 2 * x) - x) * 0.50
        }
        c = (tone(c.r * 0.985), tone(c.g * 1.01), tone(c.b * (1.02 + 0.08 * cool)))
        let dark = powf(1 - min(1, max(0, Stage.luma(c))), 3)
        return (c.r + 0.004 * dark, c.g + 0.012 * dark, c.b + 0.026 * dark)
    }
    private func remade(_ image: CIImage, _ r: RenderRequest, _ s: CGFloat) -> CIImage {
        var out = Stage.cornerSmear(image, sigma: 5 * s, clear: 0.55)
        if r.flashFired { out = Stage.flash(out, edgeLevel: 0.40) }
        // So wide a lens is darker toward its rim.
        out = Stage.falloff(out, inner: 0.45, outer: 1.05, edgeLevel: 0.62)
        out = Stage.apply(cube: Self.vivid, to: out)
        out = Stage.bloom(out, threshold: 0.80, sigma: 14 * s, amount: 0.12)
        out = Stage.soften(out, sigma: 0.7 * s)
        out = Stage.grain(out, seed: r.seed, base: 0.006, shadows: 0.018, size: max(1, (2 * s).rounded()), chroma: 0.05)
        out = Stage.sharpen(out, radius: 1.8 * s, intensity: 1.1)
        out = Stage.blocks(out, size: 8 * s, strength: 0.06)
        return Stage.clamp(out)
    }

    func treatment(_ image: CIImage, _ r: RenderRequest) -> CIImage {
        let s = scale(of: image, for: self)
        if r.film != nil { return remade(image, r, s) }
        // A folded lens behind glass: soft all over, and one corner (bottom left) much worse than the rest.
        var out = Stage.soften(image, sigma: 0.8 * s)
        out = Stage.cornerSmear(out, sigma: 7 * s, clear: 0.45, lean: 0.10)
        if r.flashFired { out = Stage.flash(out, edgeLevel: 0.45) }
        out = Stage.apply(cube: Self.table, to: out)
        out = Stage.clipHighlights(out, at: 0.93)
        out = Stage.bloom(out, threshold: 0.75, sigma: 12 * s, amount: 0.14)
        // Its noise reduction painted: detail smoothed to watercolour, splats of colour in the dark,
        // then the outlines drawn back in hard.
        out = Stage.soften(out, sigma: 1.7 * s)
        out = Stage.grain(out, seed: r.seed, base: 0, shadows: 0.015, size: max(1, (4 * s).rounded()), chroma: 0.085)
        out = Stage.sharpen(out, radius: 2.6 * s, intensity: 1.4)
        out = Stage.blocks(out, size: 8 * s, strength: 0.08)
        return Stage.clamp(out)
    }
    func frame(_ image: CIImage, _ r: RenderRequest) -> CIImage { Stage.stamped(image, r) }
}

/// A good pocket film camera on drugstore colour film: the one whose pictures just look right. A sharp
/// lens, so it is the film doing the work: gold in the light, skin warm and glowing, greens a little
/// olive, shadows that keep a soft brown instead of going cold. (Kept under the id of the camera it replaced.)
struct SuperzoomLook: Look {
    let id = "superzoom"
    let workingLongEdge: CGFloat = 3000
    let onFilm = true

    /// Slow, fine film and careful printing: gold in the light, brown in the shade, and a long gentle top.
    private static let stock: Film = {
        var film = Film()
        film.gamma = .init(0.62, 0.62, 0.62)
        film.shoulder = 2.3
        film.restraint = [.init(0, 0.52, 0.30), .init(0.40, 0, 0.30), .init(0.14, 0.36, 0)]
        film.restraintFrom = -0.75
        film.paperGamma = .init(2.16, 2.12, 1.98)
        film.paperBlack = 2.1
        film.greyDensity = 0.56
        film.timing = .init(-0.085, -0.004, 0.170)
        film.white = .init(1.0, 0.962, 0.850)
        film.veil = .init(0.0055, 0.0048, 0.0036)
        film.halation = .init(0.060, 0.018, 0.003)
        film.halationSpread = 45
        film.grain = 0.015
        film.grainSize = 9
        return film
    }()
    private static let tables = stock.tables

    private func onFilm(_ image: CIImage, _ r: RenderRequest, _ s: CGFloat) -> CIImage {
        var light = SceneLight.unfold(image, r.fold)
        // It had a meter, so it is only as far over as people were told to shoot this film.
        let speed = r.flashFired ? 1.15 : 1.35
        light = Film.scale(light, by: (speed, speed, speed))
        light = Stage.soften(light, sigma: 0.5 * s)
        light = Stage.cornerSmear(light, sigma: 2.5 * s, clear: 0.7)
        if r.flashFired { light = Stage.falloff(light, inner: 0.30, outer: 1.10, edgeLevel: 0.26) }
        light = Stage.falloff(light, inner: 0.5, outer: 1.15, edgeLevel: 0.62)
        return Stage.clamp(Self.stock.develop(light, tables: Self.tables, seed: r.seed))
    }

    private static func film(flash: Bool) -> Data {
        Stage.cube { c in
            // Warm film: reds toward orange, yellow in the greens, blue held back and leaning teal.
            var r = 1.07 * c.r + 0.03 * c.g - 0.10 * c.b
            var g = 0.02 * c.r + 0.99 * c.g - 0.01 * c.b
            var b = -0.03 * c.r + 0.09 * c.g + 0.90 * c.b
            (r, g, b) = Stage.saturate((r, g, b), 1.12)
            // Properly exposed negative: a generous middle and a long, soft top that never goes hard white.
            func tone(_ v: Float) -> Float {
                var x = min(1.3, max(0, v)) * 1.10
                let mid = min(1, x)
                x += (mid * mid * (3 - 2 * mid) - mid) * 0.26
                if x > 0.72 { x = 0.72 + 0.27 * (1 - expf(-(x - 0.72) / 0.24)) }
                return x
            }
            r = tone(r); g = tone(g); b = tone(b)
            let l = min(1, max(0, Stage.luma((r, g, b))))
            let shadow = powf(1 - l, 3), bright = l * l, middle = 4 * l * (1 - l)
            let lift: Float = flash ? 0.008 : 0.026
            // Gold in the highlights and the skin tones; the dark stays warm and a little open.
            return (r + shadow * lift * 1.15 + bright * 0.030 + middle * 0.012,
                    g + shadow * lift * 0.95 + bright * 0.016 + middle * 0.004,
                    b + shadow * lift * 0.70 - bright * 0.045 - middle * 0.012)
        }
    }
    private static let daylight = film(flash: false), flashed = film(flash: true)

    func treatment(_ image: CIImage, _ r: RenderRequest) -> CIImage {
        let s = scale(of: image, for: self)
        if r.film != nil { return onFilm(image, r, s) }
        // A real lens: sharp nearly to the corners, a little darker at the edges wide open.
        var out = Stage.cornerSmear(image, sigma: 2.5 * s, clear: 0.7)
        if r.flashFired { out = Stage.flash(out, bulb: Stage.neutralFlash, edgeLevel: 0.30) }
        out = Stage.falloff(out, inner: 0.5, outer: 1.15, edgeLevel: 0.78)
        out = Stage.apply(cube: r.flashFired ? Self.flashed : Self.daylight, to: out)
        out = Stage.halation(out, threshold: 0.82, sigma: 8 * s, amount: 0.40)
        out = Stage.bloom(out, threshold: 0.80, sigma: 5 * s, amount: 0.08)
        out = Stage.soften(out, sigma: 0.6 * s)
        out = Stage.filmGrain(out, seed: r.seed, amount: 0.085, size: max(1, 1.2 * s), chroma: 0.03)
        return Stage.clamp(out)
    }
    func frame(_ image: CIImage, _ r: RenderRequest) -> CIImage { Stage.stamped(image, r) }
}
