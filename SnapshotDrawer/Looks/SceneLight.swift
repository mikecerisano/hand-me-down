import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import os

/// Scene light, where a lamp may be twenty times a white wall, folded into an ordinary-looking picture and
/// back out. Through the middle it is as any screen has it, and the last fifth holds the bright lights. So a
/// photo for a film camera can be cropped, turned and relit like every other, and the film still gets it all.
enum SceneLight {
    /// The film engine a photo is taken for now. A print keeps the one it was made with.
    static let engine = 2

    /// How much is held above white, and how suddenly it begins. A picture the phone has already finished has
    /// very little up there: its white is a white wall. With more, orange wood under a kitchen light went
    /// from orange to white within a few steps.
    struct Fold: Sendable { let extra: Float, power: Float }
    static let raw = Fold(extra: 23, power: 8), screen = Fold(extra: 0.3, power: 6)
    private static let gamma: Float = 2.2

    static func light(_ value: Float, _ fold: Fold = raw) -> Float {
        let base = powf(min(1, max(0, value)), gamma)
        return base + fold.extra * powf(base, fold.power)
    }

    static func value(_ light: Float) -> Float {
        guard light < 1 + raw.extra else { return 1 }
        var low: Float = 0, high: Float = 1
        for _ in 0..<22 {
            let half = (low + high) / 2
            if Self.light(half) < light { low = half } else { high = half }
        }
        return (low + high) / 2
    }

    /// The phone's own contrast has already lifted the middle of a picture it finished, in the finder and in a
    /// HEIC alike, so a little less light goes through to the film and all three come out as bright.
    private static let eased: Float = 0.875

    /// Folded picture to scene light.
    /// One look-up, and then a plain power. Doing it as a sum of two powers of the picture went wrong: Core
    /// Image took one for the other whenever the picture was itself still to be drawn.
    static func unfold(_ picture: CIImage, _ fold: Fold = raw) -> CIImage {
        let finished = fold.extra != raw.extra
        let k = CGFloat((1 + fold.extra) * (finished ? eased : 1))
        let opened = apply(finished ? openingScreen : opening, to: Stage.clamp(picture))
        return Film.scale(Film.gamma(opened, gamma), by: (k, k, k))
    }

    /// The picture as a screen would show it, with everything over white simply white, for finding lamps by.
    static func view(_ picture: CIImage, _ fold: Fold = raw) -> CIImage {
        fold.extra == raw.extra ? apply(viewing, to: Stage.clamp(picture)) : picture
    }

    /// Scene light to folded picture.
    static func fold(_ light: CIImage) -> CIImage {
        let k = CGFloat(1 / (1 + raw.extra))
        return apply(folding, to: Film.gamma(Stage.clamp(Film.scale(light, by: (k, k, k))), 0.25))
    }

    private static func apply(_ table: Data, to image: CIImage) -> CIImage {
        let filter = CIFilter.colorCube()
        filter.inputImage = image
        filter.cubeDimension = Float(side)
        filter.cubeData = table
        return filter.outputImage!.cropped(to: image.extent)
    }

    private static let side = 64
    private static let folding = table { value(powf($0, 4) * (1 + raw.extra)) }
    private static let viewing = table { min(1, powf(light($0), 1 / gamma)) }
    private static let opening = table { powf(light($0) / (1 + raw.extra), 1 / gamma) }
    private static let openingScreen = table { powf(light($0, screen) / (1 + screen.extra), 1 / gamma) }
    private static func table(_ curve: (Float) -> Float) -> Data {
        let values = (0..<side).map { curve(Float($0) / Float(side - 1)) }
        var table = [Float]()
        table.reserveCapacity(side * side * side * 4)
        for b in values { for g in values { for r in values { table += [r, g, b, 1] } } }
        return table.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    /// `value`, read off a curve: exact enough to meter by, and quick over a whole picture.
    private static let curve = (0...2048).map { value(powf(Float($0) / 2048, 4) * (1 + raw.extra)) }
    private static func metered(_ light: Float) -> Float {
        let root = min(1, max(0, light) / (1 + raw.extra)).squareRoot().squareRoot() * 2048
        let n = min(2047, Int(root)), part = root - Float(n)
        return curve[n] + (curve[n + 1] - curve[n]) * part
    }

    // MARK: Developing

    private static let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
    private static let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

    /// Straight sensor light, with none of the phone's own contrast. Three stops are set aside first, as
    /// anything over white is cut off on the way out of the converter.
    private static let kept: Float = 3
    /// Cleaned less, the dark is full of coloured specks once it is lifted. Cleaned all the way, near black loses
    /// its green and turns purple, though the curves now let what colour is left there fade.
    private static let lightly: Float = 0.75

    private static func plain(_ raw: CIRAWFilter, colourNoise: Float = 1) {
        raw.sharpnessAmount = 0
        raw.luminanceNoiseReductionAmount = raw.isLuminanceNoiseReductionSupported ? 0.3 : 0
        raw.colorNoiseReductionAmount = raw.isColorNoiseReductionSupported ? colourNoise : 0
        raw.boostAmount = 0
        raw.boostShadowAmount = 0
        raw.extendedDynamicRangeAmount = 2
        raw.exposure -= kept
    }

    static func develop(_ url: URL, isRAW: Bool, longEdge: CGFloat?, light: FinderLight?, flash: Bool,
                        in context: CIContext) throws -> CIImage {
        let picture: CIImage
        if isRAW, let raw = CIRAWFilter(imageURL: url) {
            plain(raw)
            let gain = CGFloat(exposure(of: url, light: light, flash: flash, in: context))
            if let longEdge {
                let native = max(raw.nativeSize.width, raw.nativeSize.height)
                if native > 0 { raw.scaleFactor = Float(min(1, max(0.05, longEdge / native))) }
            }
            guard let sensor = raw.outputImage else { throw RenderError.unreadableOriginal }
            // Folded where the numbers are still scene light, and only then called an sRGB picture. Sixteen
            // bits, because eight would show steps when the bright end is opened out again.
            let folded = fold(Film.scale(sensor, by: (gain, gain, gain)))
            guard let drawn = context.createCGImage(folded, from: folded.extent.integral, format: .RGBA16,
                                                    colorSpace: CGColorSpace(name: CGColorSpace.linearSRGB)!),
                  let named = drawn.copy(colorSpace: srgb) else { throw RenderError.renderFailed }
            picture = CIImage(cgImage: named)
        } else {
            // The phone finished this one itself, so only what it kept can be opened out.
            guard let image = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) else {
                throw RenderError.unreadableOriginal
            }
            let matched = flash || light?.levels.isEmpty != false ? image
                : LookRenderer.Development.finder(light!, quiet: false).matchingFinder(image)
            picture = fold(unfold(matched, screen))
        }
        let faces = faces(in: picture, of: url)
        return faces.isEmpty ? picture : fold(FaceLight.dodge(unfold(picture), faces: faces))
    }

    /// The photo with the tones its finder had. The phone holds back the bright parts of what it shows, far
    /// more than it says in the RAW, so matching the middle alone left lamps and screens burnt out.
    static func matched(_ url: URL, isRAW: Bool, longEdge: CGFloat?, light: FinderLight?, flash: Bool, faces wanted: Bool,
                        in context: CIContext) throws -> CIImage {
        let picture: CIImage
        if isRAW, let raw = CIRAWFilter(imageURL: url) {
            let match = flash ? nil : FinderMatch.solved(for: url, light: light, in: context) {
                guard let small = CIRAWFilter(imageURL: url) else { return nil }
                plain(small, colourNoise: Self.lightly)
                small.scaleFactor = Float(min(1, max(0.05, 480 / max(1, max(small.nativeSize.width, small.nativeSize.height)))))
                return small.outputImage.map(ToneCurve.steadied)
            }
            plain(raw, colourNoise: Self.lightly)
            if let longEdge {
                let native = max(raw.nativeSize.width, raw.nativeSize.height)
                if native > 0 { raw.scaleFactor = Float(min(1, max(0.05, longEdge / native))) }
            }
            guard let grainy = raw.outputImage else { throw RenderError.unreadableOriginal }
            let sensor = SensorNoise(of: url)?.evened(grainy) ?? grainy
            let toned: CIImage
            if let match {
                toned = match.apply(to: ToneCurve.steadied(sensor))
            } else {
                // Nothing to say what colours the finder had, only how bright it was, or not even that.
                let curve = ToneCurve.solved(for: url, light: light, flash: flash, in: context) { plain($0, colourNoise: Self.lightly) }
                toned = curve.apply(to: sensor, colour: wanted ? 1 : 1.04)
            }
            guard let drawn = context.createCGImage(toned, from: toned.extent.integral, format: .RGBA16,
                                                    colorSpace: CGColorSpace(name: CGColorSpace.linearSRGB)!),
                  let named = drawn.copy(colorSpace: srgb) else { throw RenderError.renderFailed }
            picture = CIImage(cgImage: named)
        } else {
            guard let image = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) else {
                throw RenderError.unreadableOriginal
            }
            // The phone's own finished picture, from a camera zoomed in, is matched the same way.
            let match = flash ? nil : FinderMatch.solved(for: url, light: light, in: context) { LookRenderer.resize(image, longEdge: 480) }
            if let match, let drawn = context.createCGImage(match.apply(to: image), from: image.extent.integral, format: .RGBA16,
                                                            colorSpace: CGColorSpace(name: CGColorSpace.linearSRGB)!),
               let named = drawn.copy(colorSpace: srgb) {
                picture = CIImage(cgImage: named)
            } else {
                picture = light?.levels.isEmpty != false ? image
                    : LookRenderer.Development.matched(light, flash: flash, faces: false).matchingFinder(image)
            }
        }
        guard wanted else { return picture }
        // In display values a change of exposure is still one multiplication, only a smaller one.
        let faces = faces(in: picture, of: url).map { face in
            var face = face
            face.stops /= gamma
            return face
        }
        return faces.isEmpty ? picture : Stage.clamp(FaceLight.dodge(picture, faces: faces))
    }

    private struct Shot: Hashable { let file: String, light: FinderLight?, flash: Bool }
    private static let exposures = OSAllocatedUnfairLock(initialState: [Shot: Float]())

    /// What to multiply a RAW's light by, so that its middle tones are as bright as the finder's were. A flash
    /// photo has no finder to go by, and is as bright as the phone would have made it.
    private static func exposure(of url: URL, light: FinderLight?, flash: Bool, in context: CIContext) -> Float {
        let shot = Shot(file: url.lastPathComponent, light: light, flash: flash)
        if let known = exposures.withLock({ $0[shot] }) { return known }
        // Opened once and drawn twice: as the phone would have it, and then as plain light.
        guard let raw = CIRAWFilter(imageURL: url) else { return powf(2, kept) }
        raw.scaleFactor = 0.05
        raw.sharpnessAmount = 0
        let baseline = raw.exposure
        func levels(_ set: (CIRAWFilter) -> Void) -> [Float]? {
            set(raw)
            guard let image = raw.outputImage else { return nil }
            let box = image.extent.integral, w = Int(box.width), h = Int(box.height)
            guard w > 0, h > 0 else { return nil }
            var pixels = [Float](repeating: 0, count: w * h * 4)
            context.render(image, toBitmap: &pixels, rowBytes: w * 16, bounds: box, format: .RGBAf, colorSpace: linear)
            return pixels
        }
        func middle(_ pixels: [Float], _ value: (Float) -> Float) -> Float {
            var tones = [Float]()
            for i in stride(from: 0, to: pixels.count - 3, by: 4 * 5) {
                tones.append(0.299 * value(pixels[i]) + 0.587 * value(pixels[i + 1]) + 0.114 * value(pixels[i + 2]))
            }
            tones.sort()
            return [30, 50, 70].reduce(0) { $0 + tones[tones.count * $1 / 100] }
        }
        guard let usual = levels({ $0.exposure = baseline + (flash ? 0 : LookRenderer.usualStops) }),
              let sensor = levels({ $0.exposure = baseline; plain($0) }) else { return powf(2, kept) }
        func solve(_ wanted: Float) -> Float {
            var low: Float = 0, high: Float = 9
            for _ in 0..<12 {
                let half = (low + high) / 2, gain = powf(2, half)
                if middle(sensor, { metered($0 * gain) }) > wanted { high = half } else { low = half }
            }
            return (low + high) / 2
        }
        let own = solve(middle(usual, Film.encode))
        var stops = own
        if !flash, let light, light.levels.count == 5 {
            let wanted = light.levels[1...3].reduce(Float(0)) { $0 + Float($1) / 255 }
            // A scene that changed as the shutter went cannot throw the photo far out.
            let reach = LookRenderer.reach, usual = LookRenderer.usualStops
            stops = min(own + reach.upperBound - usual, max(own + reach.lowerBound - usual, solve(wanted)))
        }
        let gain = powf(2, stops)
        exposures.withLock { if $0.count > 4000 { $0.removeAll() }; $0[shot] = gain }
        return gain
    }

    private static let found = OSAllocatedUnfairLock(initialState: [String: [FaceLight.Face]]())

    /// Looked for once, at one size, so a small print and the saved one agree.
    private static func faces(in picture: CIImage, of url: URL) -> [FaceLight.Face] {
        let file = url.lastPathComponent
        if let known = found.withLock({ $0[file] }) { return known }
        let edge = max(picture.extent.width, picture.extent.height)
        let small = edge > 1024 ? LookRenderer.resize(picture, longEdge: 1024) : picture
        guard let drawn = LookRenderer.context.createCGImage(small, from: small.extent.integral) else { return [] }
        let faces = FaceLight.find(in: drawn)
        // A very small print can miss a face the saved one will find.
        if edge >= 900 { found.withLock { if $0.count > 4000 { $0.removeAll() }; $0[file] = faces } }
        return faces
    }
}
