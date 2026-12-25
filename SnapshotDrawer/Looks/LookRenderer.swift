import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import os

enum RenderError: Error { case unreadableOriginal, renderFailed }

/// Turns an original into a finished picture, or a live frame into what the camera's screen shows.
struct LookRenderer: Sendable {
    static let outputLongEdge: CGFloat = 3000

    /// Filters work on display-referred sRGB values, as a cheap camera's own processing did.
    static let context = CIContext(options: [
        .workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
        .cacheIntermediates: false,
    ])

    private static let rawExtensions: Set<String> = ["dng"]

    /// RAW development works in linear light, unlike the looks, so it gets a context of its own.
    private static let developing = CIContext(options: [.cacheIntermediates: false])

    enum Development: Equatable, Sendable {
        case standard
        /// How the first pack cameras were matched to their finders. Prints made then keep it.
        case pack(flash: Bool, light: FinderLight?)
        /// Exposed to match what the finder showed. `quiet` takes the sensor's own noise out first.
        case finder(FinderLight, quiet: Bool)
        /// The whole range of light, folded into a picture by `SceneLight`, for cameras on the film engine.
        case film(FinderLight?, flash: Bool)

        /// As the finder had it from its darkest tones to its brightest, with what was brighter still eased in
        /// under white. For every camera since the second engine.
        case matched(FinderLight?, flash: Bool, faces: Bool)

        // A processed photo without a finder reading decodes identically
        // for every camera. Reuse it across the entire look sheet.
        func forSource(_ url: URL) -> Self {
            guard !LookRenderer.rawExtensions.contains(url.pathExtension.lowercased()) else { return self }
            switch self {
            case .pack(_, nil): return .standard
            case .finder(let light, _): return light.levels.isEmpty ? .standard : .finder(light, quiet: false)
            default: return self
            }
        }

        func matchingFinder(_ developed: CIImage) -> CIImage {
            let reference: FinderLight
            switch self {
            case .pack(false, let light?), .finder(let light, _), .matched(let light?, false, _): reference = light
            default: return developed
            }
            guard let light = FinderLight.measure(developed) else { return developed }
            let power = reference.power(matching: light)
            guard abs(power - 1) > 0.015 else { return developed }
            return developed.applyingFilter("CIGammaAdjust", parameters: ["inputPower": power])
        }
    }

    /// Fully render RAW in linear light before handing it to the display-referred looks.
    /// `longEdge` asks for a smaller development when the full size is not needed (thumbnails, the review screen).
    func develop(originalAt url: URL, longEdge: CGFloat? = nil, development: Development = .standard) throws -> CIImage {
        if case .film(let light, let flash) = development {
            return try SceneLight.develop(url, isRAW: Self.rawExtensions.contains(url.pathExtension.lowercased()),
                                          longEdge: longEdge, light: light, flash: flash, in: Self.developing)
        }
        if case .matched(let light, let flash, let faces) = development {
            return try SceneLight.matched(url, isRAW: Self.rawExtensions.contains(url.pathExtension.lowercased()),
                                          longEdge: longEdge, light: light, flash: flash, faces: faces, in: Self.developing)
        }
        if Self.rawExtensions.contains(url.pathExtension.lowercased()), let raw = CIRAWFilter(imageURL: url) {
            raw.sharpnessAmount = 0
            switch development {
            case .standard, .film, .matched:
                raw.luminanceNoiseReductionAmount = 0
                raw.colorNoiseReductionAmount = 0
            case .pack(let flash, _):
                // The video feed already has noise reduction. Keep Bayer colour
                // speckles out of the grain laid on by the simulated camera.
                if raw.isLuminanceNoiseReductionSupported { raw.luminanceNoiseReductionAmount = 0.42 }
                if raw.isColorNoiseReductionSupported { raw.colorNoiseReductionAmount = 0.75 }
                // Leave room for the bright cores that drive lens effects before
                // converting to 8-bit sRGB. Never subtract the whole DNG baseline.
                if !flash {
                    let trim = min(0.72, max(0, raw.baselineExposure - 0.35) * 0.65)
                    raw.exposure -= trim
                    raw.boostShadowAmount *= 1 - 0.42 * trim
                }
            case .finder(let light, let quiet):
                raw.luminanceNoiseReductionAmount = quiet && raw.isLuminanceNoiseReductionSupported ? 0.42 : 0
                raw.colorNoiseReductionAmount = quiet && raw.isColorNoiseReductionSupported ? 0.75 : 0
                raw.exposure += Self.stops(for: raw, at: url, matching: light)
            }
            if let longEdge {
                let native = max(raw.nativeSize.width, raw.nativeSize.height)
                if native > 0 { raw.scaleFactor = Float(min(1, max(0.05, longEdge / native))) }
            }
            if let image = raw.outputImage,
               let rendered = Self.developing.createCGImage(image, from: image.extent.integral, format: .RGBA8,
                                                            colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!) {
                // A photo exposed to match needs no curve on top.
                if case .finder = development { return CIImage(cgImage: rendered) }
                return development.matchingFinder(CIImage(cgImage: rendered))
            }
        }
        guard let image = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) else {
            throw RenderError.unreadableOriginal
        }
        return development.matchingFinder(image)
    }

    /// How far a RAW may be moved to meet its finder, in stops. Every photo measured needed between a quarter
    /// and one and a quarter less, so a scene that changed as the shutter went cannot throw one far out.
    static let reach: ClosedRange<Float> = -1.5...0.25
    /// What a photo needs when its finder was not read: the middle of those measured.
    static let usualStops: Float = -0.85
    private struct Solved: Hashable { let file: String; let light: FinderLight }
    private static let solved = OSAllocatedUnfairLock(initialState: [Solved: Float]())

    /// Tries a few exposures on a very small development, until its middle tones are as bright as the finder's.
    /// Always at one small size, so a thumbnail and the saved print come out alike.
    private static func stops(for raw: CIRAWFilter, at url: URL, matching light: FinderLight) -> Float {
        guard light.levels.count == 5 else { return usualStops }
        let key = Solved(file: url.lastPathComponent, light: light)
        if let known = solved.withLock({ $0[key] }) { return known }
        let exposure = raw.exposure, scale = raw.scaleFactor
        defer { raw.exposure = exposure; raw.scaleFactor = scale }
        raw.scaleFactor = 0.05
        func middle(_ levels: [UInt8]) -> Int { levels[1...3].reduce(0) { $0 + Int($1) } }
        let wanted = middle(light.levels)
        var low = reach.lowerBound, high = reach.upperBound
        for _ in 0..<6 {
            let half = (low + high) / 2
            raw.exposure = exposure + half
            guard let image = raw.outputImage,
                  let drawn = developing.createCGImage(image, from: image.extent.integral, format: .RGBA8,
                                                       colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!),
                  let got = FinderLight.measure(CIImage(cgImage: drawn)) else { return usualStops }
            if middle(got.levels) > wanted { high = half } else { low = half }
        }
        let found = (low + high) / 2
        solved.withLock { if $0.count > 4000 { $0.removeAll() }; $0[key] = found }
        return found
    }

    /// The finished picture of a print, at the size it is saved.
    func print(of record: PhotoRecord, originalAt url: URL) throws -> CGImage {
        try finished(originalAt: url, look: record.printLook, request: record.renderRequest, edits: record.edits)
    }

    /// The same piece of the picture as a print shows, as the phone saw it: turned and cropped alike, with no
    /// look and no change of light. `shape` is the finished print's, which its camera may have trimmed further.
    func asShot(_ record: PhotoRecord, originalAt url: URL, shape: Double, longEdge: CGFloat) throws -> CGImage {
        let edits = (record.printLook as? WorkshopLook)?.applyingGate(record.edits) ?? record.edits ?? Edits()
        let framing = edits.framing
        let needed = longEdge * CGFloat(framing.zoom) * (framing.aspect == nil ? 1 : 1.4)
        var picture = Self.apply(framing, to: try develop(originalAt: url, longEdge: needed,
                                                                development: record.renderRequest.plainDevelopment.forSource(url)))
        if shape.isFinite, shape > 0 {
            // A camera trims what the crop left about its middle.
            var gate = Edits()
            gate.aspect = shape
            picture = Self.apply(gate, to: picture)
        }
        if max(picture.extent.width, picture.extent.height) > longEdge { picture = Self.resize(picture, longEdge: longEdge) }
        guard let image = Self.context.createCGImage(picture, from: picture.extent.integral) else { throw RenderError.renderFailed }
        return image
    }

    func jpeg(of record: PhotoRecord, originalAt url: URL) throws -> Data {
        let image = try print(of: record, originalAt: url)
        guard let data = Self.context.jpegRepresentation(of: CIImage(cgImage: image),
                                                         colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, options: [:]) else {
            throw RenderError.renderFailed
        }
        return data
    }

    func finished(originalAt url: URL, look: any Look, request: RenderRequest, edits: Edits? = nil) throws -> CGImage {
        // Lens tuning changes the treatment after development. Asking for
        // full-size RAW just for this control wastes memory and can change
        // the underlying detail between stops. A real crop still needs it.
        var corrections = (look as? WorkshopLook)?.applyingGate(edits) ?? edits
        if look.handlesEffect && !look.pixelated { corrections?.effect = 0 }
        var edge = corrections?.isUntouched == false ? nil : (look is WorkshopLook ? Self.outputLongEdge : look.workingLongEdge)
        let development = request.development(for: look)
        if edge == nil, case .film = development, let corrections {
            // Twice the memory a pixel, so no larger than what is left after the crop has to be.
            edge = look.workingLongEdge * corrections.zoom * (corrections.aspect == nil && corrections.straighten == 0 ? 1 : 1.6)
        }
        let developed = try develop(originalAt: url, longEdge: edge, development: development)
        let original = Self.apply(corrections, to: look.lens(developed, request), balanceBacklight: request.balanceBacklight)
        var request = request
        request.keepsShape = edits?.aspect != nil
        if let workshop = look as? WorkshopLook {
            let print = try workshop.finished(original)
            guard request.effect != 0 else { return print }
            let sensor = Self.resize(original, longEdge: Self.outputLongEdge)
            let result = Self.mix(CIImage(cgImage: print), sensor, look, request)
            guard let image = Self.context.createCGImage(result, from: result.extent) else { throw RenderError.renderFailed }
            return image
        }
        let sensor = Self.resize(original, longEdge: look.pixelated ? (look.workingLongEdge * request.detail).rounded() : look.workingLongEdge)
        let picture = look.frame(Self.treated(sensor, look, request), request)
        let output = Self.resize(picture, longEdge: Self.outputLongEdge, smooth: !look.pixelated)
        guard let image = Self.context.createCGImage(output, from: output.extent) else {
            throw RenderError.renderFailed
        }
        return image
    }

    /// The live view: the frame scaled to fill the screen size, wearing the look.
    func preview(frame: CIImage, look: any Look, lcdSize: CGSize, request: RenderRequest, live: Bool = true) -> CIImage {
        let extent = frame.extent
        let scale = max(lcdSize.width / extent.width, lcdSize.height / extent.height)
        let screenLongEdge = max(extent.width, extent.height) * scale
        // A camera whose sensor is smaller than the screen shows its own coarse pixels, enlarged.
        let working = min(screenLongEdge, look.pixelated ? (look.workingLongEdge * request.detail).rounded() : look.workingLongEdge)
        var request = request
        // A print in the drawer is a finished picture drawn small: it has whatever the saved one will have.
        request.isLive = live
        let picture = look.frame(Self.treated(Self.resize(frame, longEdge: working), look, request), request)
        guard working < screenLongEdge else { return picture }
        let pictureLongEdge = max(picture.extent.width, picture.extent.height)
        return Self.resize(picture, longEdge: pictureLongEdge * screenLongEdge / working, smooth: !look.pixelated)
    }

    /// The camera's treatment, laid on as lightly or heavily as the request asks.
    static func treated(_ sensor: CIImage, _ look: any Look, _ request: RenderRequest) -> CIImage {
        mix(look.treatment(sensor, request), sensor, look, request)
    }

    private static func mix(_ full: CIImage, _ sensor: CIImage, _ look: any Look, _ request: RenderRequest) -> CIImage {
        guard !look.handlesEffect, request.effect != 0, full.extent.size == sensor.extent.size else { return full }
        // Less than 1 lets the plain picture show through; more than 1 pushes further the way the look went.
        let amount = request.mix
        // A black-and-white camera stays black and white however lightly its look is laid on.
        let plain = look.id == "bw-rangefinder" ? Stage.monochrome(sensor) : sensor
        // Each half carries half the opacity and twice the colour, so the two add up to one opaque picture
        // of amount x treated + (1 - amount) x plain, for any amount, above 1 included.
        func share(_ image: CIImage, _ k: CGFloat) -> CIImage {
            image.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 2 * k, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 2 * k, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 2 * k, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0.5)])
        }
        let mixed = share(full, amount).applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: share(plain, 1 - amount)])
        let clamp = CIFilter.colorClamp()
        clamp.inputImage = mixed.cropped(to: sensor.extent)
        return clamp.outputImage!.cropped(to: sensor.extent)
    }

    /// Turns, crops and relights a developed picture, before its look goes on.
    static func apply(_ edits: Edits?, to source: CIImage, balanceBacklight: Bool = false) -> CIImage {
        // Meter before a crop or a manual correction so the exposure stays put as the ruler moves.
        let image = balanceBacklight ? Stage.balanceBacklight(source) : source
        guard let edits, !edits.isUntouched else { return image }
        var out = image
        let turns = ((edits.quarterTurns % 4) + 4) % 4
        if turns > 0 {
            out = out.transformed(by: CGAffineTransform(rotationAngle: -CGFloat(turns) * .pi / 2))
            out = out.transformed(by: CGAffineTransform(translationX: -out.extent.minX, y: -out.extent.minY))
        }
        // Crop rectangles are measured from the top-left; Core Image measures from the bottom-left.
        let extent = out.extent, rect = edits.cropRect(in: extent.size)
        let flipped = CGRect(x: extent.minX + rect.minX, y: extent.maxY - rect.maxY, width: rect.width, height: rect.height)
        if edits.straighten != 0 {
            // Turn around the crop, not the sensor centre. Compose before sampling
            // so an off-centre crop never reveals empty triangles at the corners.
            let scale = Edits.fillScale(degrees: edits.straighten, aspect: flipped.width / flipped.height)
            let transform = CGAffineTransform(translationX: flipped.midX, y: flipped.midY)
                .rotated(by: -edits.straighten * .pi / 180)
                .scaledBy(x: scale, y: scale)
                .translatedBy(x: -flipped.midX, y: -flipped.midY)
            out = out.clampedToExtent().transformed(by: transform)
        }
        if flipped != extent || edits.straighten != 0 {
            out = out.cropped(to: flipped).transformed(by: CGAffineTransform(translationX: -flipped.minX, y: -flipped.minY))
        }
        if edits.brightness != 0 || edits.contrast != 0 || edits.warmth != 0 || edits.shadows != 0 || edits.highlights != 0 {
            out = Stage.apply(cube: Self.toneTable(brightness: edits.brightness, contrast: edits.contrast,
                                                    warmth: edits.warmth, shadows: edits.shadows, highlights: edits.highlights), to: out)
        }
        return out
    }

    /// Brightness, punch and warmth as a darkroom would do them, never as a sum: brightening is more exposure
    /// with the highlights rolling off toward white and never slamming into it, darkening is less exposure
    /// with black left black, and punch is an S-shaped curve with a soft toe and shoulder, so neither end clips.
    static func toneTable(brightness: Double, contrast: Double, warmth: Double,
                          shadows: Double = 0, highlights: Double = 0) -> Data {
        let key = [brightness, contrast, warmth, shadows, highlights]
        if let kept = toneTables.withLock({ $0[key] }) { return kept }
        let gain = Float(pow(1.5, brightness)), punch = Float(contrast), shift = Float(warmth) * 0.16
        let knee: Float = 0.6, pivot: Float = 0.45
        func curve(_ value: Float, _ gain: Float) -> Float {
            var x = max(0, value) * gain
            // What more exposure pushes past the knee is folded back under white, smoothly from the knee on.
            let top = max(gain, 1.0001)
            if gain > 1, x > knee {
                let ratio = (top - knee) / (1 - knee), t = (x - knee) / (top - knee)
                x = knee + (1 - knee) * (ratio * t) / (1 + (ratio - 1) * t)
            }
            x = min(1, x)
            if punch > 0 {
                let k = 1 + 0.6 * punch
                x = x < pivot ? pivot * pow(x / pivot, k) : 1 - (1 - pivot) * pow((1 - x) / (1 - pivot), k)
            } else if punch < 0 {
                x = pivot + (x - pivot) * (1 + 0.45 * punch)
            }
            return x
        }
        // Warmth is more exposure for red and less for blue, so a warmed highlight rolls off like any other.
        // Dodge and burn in the same table. The two curves taper off through
        // the midtones. Both endpoints stay pinned, even with both dials up.
        let low = Float(shadows) * (shadows > 0 ? 1.40 : 0.94)
        let high = Float(highlights) * (highlights < 0 ? 1.35 : 0.94)
        func weight(_ x: Float) -> Float {
            let t = max(0, 1 - x / 0.64)
            return x * t * t
        }
        let table = Stage.cube { c in
            let toned: Stage.RGB = (curve(c.r, gain * (1 + shift)), curve(c.g, gain), curve(c.b, gain * (1 - shift)))
            guard low != 0 || high != 0 else { return toned }
            // Move all three channels together to preserve skin tone. Limit
            // the gain by the brightest channel so saturated colours survive.
            let y = Stage.luma(toned)
            guard y > 0 else { return toned }
            let delta = low * weight(y) + high * weight(1 - y)
            let scale = min(1 + delta / y, 1 / max(toned.r, toned.g, toned.b))
            return (toned.r * scale, toned.g * scale, toned.b * scale)
        }
        toneTables.withLock { tables in
            if tables.count > 40 { tables.removeAll() }
            tables[key] = table
        }
        return table
    }
    private static let toneTables = OSAllocatedUnfairLock<[[Double]: Data]>(initialState: [:])

    /// Scales so the long edge is exactly `longEdge` whole pixels, with the origin at zero.
    /// `smooth: false` keeps hard pixel edges when enlarging.
    static func resize(_ image: CIImage, longEdge: CGFloat, smooth: Bool = true) -> CIImage {
        let extent = image.extent
        let scale = longEdge / max(extent.width, extent.height)
        let target = CGRect(x: 0, y: 0,
                            width: (extent.width * scale).rounded(),
                            height: (extent.height * scale).rounded())
        let offset = CGAffineTransform(translationX: -extent.minX * scale, y: -extent.minY * scale)
        if !smooth, scale > 1 {
            return image.samplingNearest().clampedToExtent()
                .transformed(by: CGAffineTransform(scaleX: scale, y: scale)).transformed(by: offset).cropped(to: target)
        }
        let filter = CIFilter.lanczosScaleTransform()
        filter.inputImage = image.clampedToExtent()
        filter.scale = Float(scale)
        filter.aspectRatio = 1
        return filter.outputImage!.transformed(by: offset).cropped(to: target)
    }
}

/// Match the unfiltered sensor feed before the bag's light settings or a crop.
/// Five brightness readings, and a picture of the finder 64 dots across. Brightness alone could not say how
/// colourful the finder was, and photos came out grey.
struct FinderLight: Codable, Hashable, Sendable, CustomDebugStringConvertible {
    /// Empty when the finder could not be read in time.
    let levels: [UInt8]
    /// Set on photos taken since every camera has been matched by exposure. Without it, a print keeps the
    /// brightness it was made with.
    var match: Int? = nil
    /// What the finder showed, very small. See `FinderPicture`. It goes when the photo goes.
    var picture: Data? = nil
    /// Why there is nothing to go by, when there is not.
    var missed: String? = nil

    var solved: Bool { match != nil }
    /// This reading, for a photo being taken now.
    static func forCapture(_ image: CIImage?, missed: String? = nil) -> FinderLight {
        FinderLight(levels: image.flatMap { measure($0)?.levels } ?? [], match: 1,
                    picture: image.flatMap(FinderPicture.data(of:)), missed: image == nil ? missed : nil)
    }

    /// Part of the name a finished print is kept under, so what is written for an old reading must not change.
    var debugDescription: String {
        "SnapshotDrawer.FinderLight(levels: \(levels)" + (match.map { ", match: \($0)" + (picture == nil ? "" : ", pictured") + ")" } ?? ")")
    }

    static func measure(_ image: CIImage) -> FinderLight? {
        guard !image.extent.isEmpty, !image.extent.isInfinite else { return nil }
        let sample = LookRenderer.resize(image, longEdge: 64)
        let w = Int(sample.extent.width), h = Int(sample.extent.height)
        guard w > 0, h > 0 else { return nil }
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        LookRenderer.context.render(Stage.monochrome(sample), toBitmap: &rgba, rowBytes: w * 4,
                                    bounds: sample.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        let sorted = stride(from: 0, to: rgba.count, by: 4).map { rgba[$0] }.sorted()
        return FinderLight(levels: [10, 30, 50, 70, 90].map { sorted[sorted.count * $0 / 100] })
    }

    /// Fit a single gentle curve with fixed black and white. Ignore clipped
    /// highlights, noisy blacks and a scene that has changed since the press.
    func power(matching still: FinderLight) -> Float {
        guard levels.count == 5, still.levels.count == 5 else { return 1 }
        var powers = [Float]()
        for (target, source) in zip(levels, still.levels) {
            // Clipped tails cannot tell us whether the midtones changed scenes.
            guard (18...225).contains(source), (8...240).contains(target) else { continue }
            guard abs(Int(target) - Int(source)) < 72 else { return 1 }
            powers.append(log(Float(target) / 255) / log(Float(source) / 255))
        }
        guard powers.count >= 3 else { return 1 }
        powers.sort()
        let middle = powers.count / 2
        return min(1.36, max(0.84, (powers[middle] + powers[(powers.count - 1) / 2]) / 2))
    }
}
