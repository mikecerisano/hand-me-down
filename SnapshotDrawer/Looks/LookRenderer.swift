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

    /// Opens an original as an ordinary display-referred picture.
    /// RAW is developed with sharpening and noise reduction off so the look starts from an unprocessed picture,
    /// and is fully rendered here: handing un-rendered RAW to the look pipeline turns real phone files yellow.
    /// `longEdge` asks for a smaller development when the full size is not needed (thumbnails, the review screen).
    func develop(originalAt url: URL, longEdge: CGFloat? = nil) throws -> CIImage {
        if Self.rawExtensions.contains(url.pathExtension.lowercased()), let raw = CIRAWFilter(imageURL: url) {
            raw.sharpnessAmount = 0
            raw.luminanceNoiseReductionAmount = 0
            raw.colorNoiseReductionAmount = 0
            if let longEdge {
                let native = max(raw.nativeSize.width, raw.nativeSize.height)
                if native > 0 { raw.scaleFactor = Float(min(1, max(0.05, longEdge / native))) }
            }
            if let image = raw.outputImage,
               let rendered = Self.developing.createCGImage(image, from: image.extent.integral, format: .RGBA8,
                                                            colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!) {
                return CIImage(cgImage: rendered)
            }
        }
        guard let image = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) else {
            throw RenderError.unreadableOriginal
        }
        return image
    }

    func jpeg(of record: PhotoRecord, originalAt url: URL) throws -> Data {
        let image = try finished(originalAt: url, look: LookRegistry.look(id: record.lookID),
                                 request: record.renderRequest, edits: record.edits)
        guard let data = Self.context.jpegRepresentation(of: CIImage(cgImage: image),
                                                         colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, options: [:]) else {
            throw RenderError.renderFailed
        }
        return data
    }

    func finished(originalAt url: URL, look: any Look, request: RenderRequest, edits: Edits? = nil) throws -> CGImage {
        let original = Self.apply(edits, to: try develop(originalAt: url, longEdge: edits == nil ? look.workingLongEdge : nil))
        var request = request
        request.keepsShape = edits?.aspect != nil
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
        let full = look.treatment(sensor, request)
        guard !look.pixelated, request.effect != 0, full.extent.size == sensor.extent.size else { return full }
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
    static func apply(_ edits: Edits?, to image: CIImage) -> CIImage {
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
        if flipped != extent {
            out = out.cropped(to: flipped).transformed(by: CGAffineTransform(translationX: -flipped.minX, y: -flipped.minY))
        }
        if edits.brightness != 0 || edits.contrast != 0 || edits.warmth != 0 {
            out = Stage.apply(cube: Self.toneTable(brightness: edits.brightness, contrast: edits.contrast, warmth: edits.warmth), to: out)
        }
        return out
    }

    /// Brightness, punch and warmth as a darkroom would do them, never as a sum: brightening is more exposure
    /// with the highlights rolling off toward white and never slamming into it, darkening is less exposure
    /// with black left black, and punch is an S-shaped curve with a soft toe and shoulder, so neither end clips.
    static func toneTable(brightness: Double, contrast: Double, warmth: Double) -> Data {
        let key = "\(Int((brightness * 200).rounded())) \(Int((contrast * 200).rounded())) \(Int((warmth * 200).rounded()))"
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
        let table = Stage.cube { c in (curve(c.r, gain * (1 + shift)), curve(c.g, gain), curve(c.b, gain * (1 - shift))) }
        toneTables.withLock { tables in
            if tables.count > 40 { tables.removeAll() }
            tables[key] = table
        }
        return table
    }
    private static let toneTables = OSAllocatedUnfairLock<[String: Data]>(initialState: [:])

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
