import CoreImage
import Foundation

/// The cinema cameras in scene light. Each has a stock of its own and one thing its lens or its lab did, and
/// that is what its ruler turns.
enum CinemaFilm {
    struct Stock: Sendable {
        let film: Film, tables: Film.Tables
        /// More than 1 is overexposed.
        let speed: CGFloat
        /// Light left at the corners.
        let corners: CGFloat
        init(speed: CGFloat, corners: CGFloat, _ change: (inout Film) -> Void) {
            var film = Film()
            // A motion picture negative: long, gentle and very fine, for a print with real contrast.
            film.gamma = .init(0.55, 0.55, 0.55)
            film.shoulder = 2.4
            film.restraintFrom = -0.9
            film.white = .init(1, 0.985, 0.955)
            film.veil = .init(0.004, 0.0045, 0.005)
            film.timing = .init(0, 0, 0)
            film.halation = .init(0.05, 0.012, 0.002)
            film.grain = 0.022
            film.grainSize = 10
            change(&film)
            self.film = film
            tables = film.tables
            self.speed = speed
            self.corners = corners
        }
    }

    /// Each stock is made the first time its own camera is picked up, and never for the other four.
    static func stock(for camera: PackCamera) -> Stock? {
        switch camera {
        case .blockbuster: marquee
        case .storybook: storybook
        case .midnight: nocturne
        case .dreamscape: reverie
        case .grindhouse: ripcord
        default: nil
        }
    }
    static func has(_ camera: PackCamera) -> Bool { camera.pack == .cinema }

    /// Big-picture colour: faces and lamps stay warm, and everything behind them goes to teal.
    private static let marquee = Stock(speed: 1.15, corners: 0.60) {
        $0.paperGamma = .init(2.75, 2.65, 2.55)
        $0.paperBlack = 2.3
        $0.restraint = [.init(0, 0.42, 0.24), .init(0.34, 0, 0.20), .init(0.10, 0.22, 0)]
        $0.shade = .init(-0.105, 0.066, 0.048)
        $0.glow = .init(0.036, 0.006, -0.070)
    }
    /// Pale paint and old wallpaper: little contrast, pinks and creams, greens gone to sage.
    private static let storybook = Stock(speed: 1.35, corners: 0.88) {
        $0.gamma = .init(0.50, 0.50, 0.50)
        $0.restraint = [.init(0, 0.12, 0.06), .init(0.06, 0, 0.08), .init(0.04, 0.08, 0)]
        $0.sensitivity = [.init(0.84, 0.14, 0.02), .init(0.13, 0.79, 0.08), .init(0.02, 0.12, 0.86)]
        $0.paperGamma = .init(2.15, 2.15, 2.02)
        $0.paperBlack = 1.7
        $0.greyDensity = 0.52
        $0.timing = .init(-0.050, 0.010, 0.060)
        $0.white = .init(1, 0.965, 0.890)
        $0.veil = .init(0.015, 0.012, 0.010)
        $0.shade = .init(0.034, 0.014, -0.012)
        $0.glow = .init(0.030, -0.022, -0.014)
        $0.grain = 0.016
    }
    /// Lamplight film at night: the street goes blue, a bulb stays gold, and red creeps out round it.
    private static let nocturne = Stock(speed: 1.30, corners: 0.50) {
        $0.balance = .init(0.80, 0.98, 1.34)
        $0.restraint = [.init(0, 0.34, 0.20), .init(0.26, 0, 0.24), .init(0.12, 0.26, 0)]
        $0.paperGamma = .init(2.55, 2.50, 2.45)
        $0.paperBlack = 2.2
        $0.timing = .init(0.045, 0.012, -0.045)
        $0.shade = .init(-0.045, 0.012, 0.045)
        $0.glow = .init(0.020, 0.006, -0.020)
        $0.halation = .init(0.34, 0.045, 0.004)
        $0.halationSpread = 120
        $0.grain = 0.040
        $0.grainSize = 13
    }
    /// A stocking over the lens: every light spreads, and the dark fills with it.
    private static let reverie = Stock(speed: 1.30, corners: 0.66) {
        $0.gamma = .init(0.52, 0.52, 0.52)
        $0.restraint = [.init(0, 0.14, 0.10), .init(0.10, 0, 0.10), .init(0.06, 0.12, 0)]
        $0.paperGamma = .init(2.25, 2.25, 2.18)
        $0.paperBlack = 1.95
        $0.greyDensity = 0.55
        $0.timing = .init(-0.030, 0.012, 0.004)
        $0.white = .init(1, 0.972, 0.945)
        $0.veil = .init(0.006, 0.005, 0.008)
        $0.shade = .init(0.010, -0.022, 0.072)
        $0.glow = .init(0.004, 0.000, 0.016)
        $0.grain = 0.018
    }
    /// Reversal film, run hot: no second chance in the lab, so it is steep, loud and dirty.
    private static let ripcord = Stock(speed: 1.05, corners: 0.42) {
        $0.gamma = .init(0.66, 0.62, 0.60)
        $0.shoulder = 1.7
        $0.restraint = [.init(0, 0.46, 0.30), .init(0.30, 0, 0.22), .init(0.10, 0.18, 0)]
        $0.paperGamma = .init(2.75, 2.70, 2.60)
        $0.paperBlack = 2.0
        $0.timing = .init(-0.060, 0.000, 0.090)
        $0.white = .init(1, 0.950, 0.830)
        $0.veil = .init(0.013, 0.008, 0.006)
        $0.halation = .init(0.13, 0.035, 0.004)
        $0.grain = 0.080
        $0.grainSize = 21
    }

    static func shoot(_ image: CIImage, on stock: Stock, _ camera: PackCamera, _ request: RenderRequest,
                      scale: CGFloat, strength: CGFloat) -> CIImage {
        let fold = request.isLive ? SceneLight.screen : SceneLight.raw
        var light = SceneLight.unfold(image, fold), film = stock.film
        // Even a studio's flash falls away toward the corners.
        if request.flashFired { light = Stage.falloff(light, inner: 0.30, outer: 1.08, edgeLevel: 0.40) }
        light = Film.scale(light, by: (stock.speed, stock.speed, stock.speed))
        switch camera {
        case .dreamscape:
            light = diffused(light, by: 0.26 * strength, scale: scale)
            light = Stage.cornerSmear(light, sigma: 5 * scale * strength, clear: 0.48)
        case .grindhouse:
            light = Stage.cornerSmear(Stage.soften(light, sigma: 1.0 * scale), sigma: 3.5 * scale, clear: 0.57)
            film.grainSize *= 0.65 + 0.35 * strength
            film.grainPush = strength
        case .midnight:
            film.halation *= Float(strength)
        default: break
        }
        light = Stage.falloff(light, inner: 0.42, outer: 1.06, edgeLevel: stock.corners)
        var print = Stage.clamp(film.develop(light, tables: stock.tables, seed: request.seed))
        if camera == .blockbuster {
            // The streak is laid over the finished colours, so the teal cannot swallow its blue core.
            print = PackLook.streaks(SceneLight.view(image, fold), strength: strength, over: print)
        } else if camera == .storybook, strength != 1 {
            let pastel = CIFilter(name: "CIColorControls", parameters: [
                kCIInputImageKey: print, kCIInputSaturationKey: 1 - 0.30 * (strength - 1), kCIInputContrastKey: 1 - 0.10 * (strength - 1)])
            print = Stage.clamp(pastel?.outputImage ?? print)
        }
        return print
    }

    /// Diffusion takes a share of all the light and spreads it, near and far. A lamp has the most to give, so
    /// it blooms, and a face hardly changes.
    private static func diffused(_ light: CIImage, by share: CGFloat, scale: CGFloat) -> CIImage {
        guard share > 0 else { return light }
        func part(_ sigma: CGFloat, _ weight: CGFloat) -> CIImage {
            let k = share * weight
            return Film.scale(Stage.soften(light, sigma: sigma * scale), by: (k, k, k))
        }
        let rest = 1 - share
        return Film.add(Film.add(part(9, 0.45), to: part(34, 0.35)),
                        to: Film.add(part(110, 0.20), to: Film.scale(light, by: (rest, rest, rest))))
    }
}
