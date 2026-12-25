import CoreImage
import Foundation

/// The other packs' film cameras in scene light. Like the cinema ones, each has a stock of its own.
enum PackFilm {
    typealias Stock = CinemaFilm.Stock
    static func has(_ camera: PackCamera) -> Bool { [.sitter, .attic, .peel].contains(camera) }

    /// A portrait studio's film: very fine, gentle in the middle, and skin a little rosier than life.
    private static let sitter = Stock(speed: 1.10, corners: 0.72) {
        $0.gamma = .init(0.54, 0.54, 0.54)
        $0.restraint = [.init(0, 0.20, 0.12), .init(0.12, 0, 0.14), .init(0.05, 0.12, 0)]
        $0.paperGamma = .init(2.25, 2.25, 2.18)
        $0.paperBlack = 2.0
        $0.greyDensity = 0.56
        $0.timing = .init(-0.030, 0.012, 0.024)
        $0.white = .init(1, 0.980, 0.945)
        $0.veil = .init(0.006, 0.006, 0.0065)
        $0.shade = .init(0.004, 0.000, 0.010)
        $0.halation = .init(0.035, 0.012, 0.003)
        $0.grain = 0.013
        $0.grainSize = 9
    }
    /// A roll found in a drawer: fogged, faded, gone to magenta in the dark and to yellow in the light.
    private static let attic = Stock(speed: 1.15, corners: 0.55) {
        $0.gamma = .init(0.52, 0.47, 0.50)
        $0.restraint = [.init(0, 0.16, 0.08), .init(0.10, 0, 0.12), .init(0.04, 0.10, 0)]
        $0.paperGamma = .init(2.10, 2.10, 1.95)
        $0.paperBlack = 1.5
        $0.greyDensity = 0.54
        $0.timing = .init(-0.060, 0.028, 0.060)
        $0.white = .init(1, 0.945, 0.810)
        $0.veil = .init(0.018, 0.010, 0.014)
        $0.shade = .init(0.034, -0.008, 0.018)
        $0.halation = .init(0.14, 0.035, 0.010)
        $0.grain = 0.036
        $0.grainSize = 15
    }
    /// Peel-apart film: deep and glossy, a cold green-blue in the shade under warm skin.
    private static let peel = Stock(speed: 1.10, corners: 0.42) {
        $0.gamma = .init(0.62, 0.62, 0.62)
        $0.restraint = [.init(0, 0.24, 0.12), .init(0.16, 0, 0.14), .init(0.08, 0.16, 0)]
        $0.paperGamma = .init(2.50, 2.42, 2.30)
        $0.paperBlack = 1.75
        $0.greyDensity = 0.60
        $0.timing = .init(-0.024, -0.008, 0.020)
        $0.white = .init(0.985, 0.970, 0.900)
        $0.veil = .init(0.0045, 0.0065, 0.0075)
        $0.shade = .init(-0.026, 0.014, 0.026)
        $0.glow = .init(0.028, 0.004, -0.030)
        $0.halation = .init(0.050, 0.020, 0.008)
        $0.grain = 0.030
        $0.grainSize = 18
    }

    static func shoot(_ image: CIImage, _ camera: PackCamera, _ request: RenderRequest, scale: CGFloat, strength: CGFloat) -> CIImage? {
        let stock: Stock
        switch camera {
        case .sitter: stock = sitter
        case .attic: stock = attic
        case .peel: stock = peel
        default: return nil
        }
        var picture = image
        // The studio's ruler is its fill light: more or less of it in the shade, and none on what is lit.
        if camera == .sitter, strength != 1 { picture = filled(image, by: strength - 1) }
        var light = SceneLight.unfold(picture, request.fold), film = stock.film
        if request.flashFired { light = Stage.falloff(light, inner: 0.30, outer: 1.08, edgeLevel: camera == .sitter ? 0.60 : 0.34) }
        light = Film.scale(light, by: (stock.speed, stock.speed, stock.speed))
        switch camera {
        case .attic:
            light = Stage.soften(light, sigma: 0.9 * scale)
            film.grainPush = 0.5 + 0.5 * strength
        case .peel where strength > 0:
            light = Stage.cornerSmear(light, sigma: 10 * scale * strength, clear: 0.29, lean: 0.11)
        default: break
        }
        light = Stage.falloff(light, inner: 0.42, outer: 1.06, edgeLevel: stock.corners)
        let print = Stage.clamp(film.develop(light, tables: stock.tables, seed: request.seed))
        guard camera == .attic, strength > 0 else { return print }
        return Stage.colourShading(print, centre: (1, 1, 1), corners: (1 + 0.11 * strength, 1 - 0.085 * strength, 1 + 0.05 * strength))
    }

    private static let more = fill(0.95), less = fill(-0.52)
    private static func fill(_ amount: Float) -> Data {
        Stage.cube { c in
            let y = Stage.luma(c)
            let shade = Stage.ramp(y, from: 0, to: 0.085) * (1 - Stage.ramp(y, from: 0.10, to: 0.64))
            let gain = min(1 + amount * shade, 1 / max(0.001, c.r, c.g, c.b))
            return (c.r * gain, c.g * gain, c.b * gain)
        }
    }
    private static func filled(_ image: CIImage, by amount: CGFloat) -> CIImage {
        let mix = CIFilter(name: "CIDissolveTransition", parameters: [
            kCIInputImageKey: image, kCIInputTargetImageKey: Stage.apply(cube: amount > 0 ? more : less, to: image),
            kCIInputTimeKey: abs(amount)])
        return mix?.outputImage?.cropped(to: image.extent) ?? image
    }
}
