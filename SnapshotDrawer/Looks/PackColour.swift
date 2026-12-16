import Foundation

/// Original grades for display-referred inputs. The negative and paper responses are
/// baked into a small colour cube once per camera, never computed per pixel in the finder.
enum PackColour {
    typealias RGB = Stage.RGB

    // Each static is lazy. Opening one camera shouldn't build tables for the other nine.
    static func table(for camera: PackCamera) -> Data {
        switch camera {
        case .blockbuster: wide
        case .storybook: pastel
        case .midnight: tungsten
        case .dreamscape: pearl
        case .grindhouse: reversal
        case .sitter: portrait
        case .spark: compact
        case .attic: expired
        case .peel: peel
        case .ember: infrared
        }
    }

    /// Only the two colour rulers need alternative tables. Each end is
    /// built once, on first use, even while the ruler is moving.
    static func endTable(for camera: PackCamera, right: Bool) -> Data? {
        switch camera {
        case .sitter: right ? lifted : deep
        case .ember: right ? crimson : green
        default: nil
        }
    }

    /// Two bounded responses. Exposure builds dye density in the negative, which
    /// reduces light reaching the paper. Normalise both endpoints before tinting
    /// the paper. This is a stylisation of an already developed phone picture.
    static func printValue(_ value: Float, negative: Float, paper: Float) -> Float {
        func response(_ exposure: Float, _ slope: Float) -> Float {
            1 / (1 + exp(-slope * exposure))
        }
        let black = response(-0.5, negative)
        let density = (response(value - 0.5, negative) - black) / (1 - 2 * black)
        let clear = response(-0.5, paper)
        return 1 - (response(0.5 - density, paper) - clear) / (1 - 2 * clear)
    }

    /// Scale colour differences as dye densities. Neutrals stay neutral and
    /// colour eases away as the paper approaches white.
    private static func film(_ input: RGB, _ negative: Float, _ paper: Float, _ dye: Float) -> RGB {
        let reference = max(0.001, Stage.luma(input))
        let strength = 1 + (dye - 1) * (1 - reference * reference)
        func channel(_ x: Float) -> Float {
            let transmission = reference * pow(max(0, x) / reference, strength)
            return printValue(transmission, negative: negative, paper: paper)
        }
        return (channel(input.r), channel(input.g), channel(input.b))
    }

    // Warm colours in midtones include faces and lit interiors. Ease off
    // the split tone there without having to find or track people.
    private static func warmth(_ c: RGB) -> Float {
        Stage.ramp(c.r - c.b, from: 0, to: 0.13) * Stage.ramp(c.r - c.g, from: -0.02, to: 0.06)
    }

    private static let wide = Stage.cube { input in
        let c = film(input, 3.1, 2.55, 1.06)
        let l = Stage.luma(c)
        let warm = warmth(input)
        let cool = (1 - warm) * (1 - l)
        let teal = cool * Stage.ramp(c.b - c.r, from: -0.06, to: 0.26)
        let high = Stage.ramp(l, from: 0.48, to: 0.93)
        return (c.r - 0.076 * cool + 0.035 * warm,
                c.g + 0.05 * cool + 0.10 * teal,
                c.b + 0.053 * cool - 0.085 * high - 0.045 * teal)
    }

    private static let pastel = Stage.cube { input in
        let c = film(input, 1.35, 1.2, 0.73)
        let leaf = max(0, c.g - max(c.r, c.b))
        let sky = max(0, c.b - max(c.r, c.g))
        return (0.14 + 0.88 * c.r + 0.25 * leaf,
                0.112 + 0.866 * c.g + 0.20 * sky,
                0.088 + 0.744 * c.b + 0.12 * leaf)
    }

    private static let tungsten = Stage.cube { input in
        let c = film(input, 2.8, 2.4, 1.06)
        let l = Stage.luma(c)
        let blue = (1 - warmth(input)) * (1 - l)
        let cyan = Stage.ramp(l, from: 0.06, to: 0.46) * blue
        // Keep the bottom of the curve dark. Cool the room, not a lamp filament.
        return (c.r * (1 - 0.58 * blue),
                c.g + 0.079 * cyan - 0.02 * blue,
                c.b + 0.152 * cyan + 0.022 * blue)
    }

    private static let pearl = Stage.cube { input in
        let c = film(input, 1.12, 1.05, 0.82)
        let warm = warmth(input)
        let veil = (1 - warm) * (1 - Stage.luma(c))
        return (0.088 + 0.896 * c.r + 0.029 * veil,
                0.062 + 0.896 * c.g + 0.012 * warm,
                0.077 + 0.889 * c.b + 0.096 * veil - 0.036 * warm)
    }

    // Reversal is a positive viewed directly. Use one steep curve instead
    // of passing the negative through the softer print response.
    private static let reversal = Stage.cube { input in
        let c = Stage.contrast(Stage.saturate(input, 1.14 - 0.25 * warmth(input)), 0.39)
        return (0.032 + c.r, 0.021 + 1.008 * c.g, 0.008 + 0.903 * c.b)
    }

    private static let portrait = Stage.cube { portraitPrint($0, shadows: 0) }
    private static let deep = Stage.cube { portraitPrint($0, shadows: -0.52) }
    private static let lifted = Stage.cube { portraitPrint($0, shadows: 0.95) }

    private static func portraitPrint(_ input: RGB, shadows: Float) -> RGB {
        // Share one exposure change across the shaded face. Keep the
        // original colour key and leave the window behind it alone.
        let y = Stage.luma(input)
        let shade = Stage.ramp(y, from: 0, to: 0.085) * (1 - Stage.ramp(y, from: 0.08, to: 0.64))
        let gain = min(1 + shadows * shade, 1 / max(0.001, input.r, input.g, input.b))
        let c = film((input.r * gain, input.g * gain, input.b * gain), 1.75, 1.6, 0.96)
        let leaf = max(0, c.g - c.r)
        let cool = (1 - warmth(input)) * (1 - Stage.luma(c))
        return (0.016 + 0.966 * c.r + 0.115 * leaf,
                0.021 + 0.945 * c.g + 0.031 * cool,
                0.018 + 0.936 * c.b + 0.13 * leaf + 0.032 * cool)
    }
    static let directFlash = Stage.flashTable(extra: (0.84, 0.94, 1.18))
    static let printFlash = Stage.flashTable(extra: (0.60, 0.66, 0.74))
    static let fillFlash = Stage.flashTable(extra: (0.28, 0.23, 0.16))

    private static let compact = Stage.cube { input in
        let warm = warmth(input) * Stage.ramp(Stage.luma(input), from: 0.32, to: 0.76)
        let c = Stage.contrast(Stage.saturate(input, 1.26 - 0.18 * warm), 0.29)
        return (c.r * (1.04 - 0.09 * warm), c.g * (1.09 - 0.12 * warm), c.b * (1.18 - 0.15 * warm))
    }
    private static let expired = Stage.cube { input in
        let c = film(input, 1.52, 1.95, 0.88)
        // Keep the old roll's pink fog in deep shadows, off faces and skies.
        let fog = 1 - Stage.ramp(Stage.luma(c), from: 0.04, to: 0.36)
        return (0.119 + 0.88 * c.r + 0.020 * fog,
                0.078 + 0.87 * c.g + 0.009 * fog,
                0.115 + 0.71 * c.b + 0.020 * fog)
    }
    private static let peel = Stage.cube { input in
        let c = film(input, 2.55, 2.65, 0.76)
        let warm = warmth(input)
        return (0.037 + 0.88 * c.r + 0.063 * warm, 0.085 + 0.87 * c.g, 0.10 + 0.815 * c.b - 0.02 * warm)
    }
    // False colour only. A phone RGB image does not contain a measured infrared channel.
    private static let infrared = Stage.cube { foliagePrint($0, intensity: 1) }
    private static let green = Stage.cube { foliagePrint($0, intensity: 0) }
    private static let crimson = Stage.cube { foliagePrint($0, intensity: 1.55) }

    private static func foliagePrint(_ input: RGB, intensity: Float) -> RGB {
        let c = Stage.contrast(input, 0.32)
        // Grass can be a little yellower than green. Require both separation
        // from blue and a small red-green difference to exclude peach and tan.
        let leaves = Stage.ramp(input.g - input.b, from: 0.018, to: 0.18)
            * Stage.ramp(input.g - input.r, from: -0.105, to: 0.064) * (1 - warmth(input)) * intensity
        let sky = Stage.ramp(input.b - max(input.r, input.g), from: 0.015, to: 0.20)
        return (c.r + (0.195 + 0.42 * c.g) * leaves - 0.20 * sky,
                c.g * (1 - 0.59 * leaves - 0.24 * sky),
                c.b * (1 - 0.12 * sky) + 0.078 * leaves)
    }
}
