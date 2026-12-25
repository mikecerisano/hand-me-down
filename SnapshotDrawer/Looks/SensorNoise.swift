import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import ImageIO

/// The noise in a photo's sensor light, and how to even it out before the light is lifted.
///
/// A finder shows a dim wall as a middle tone, which can take thirty times the light the sensor had there, and
/// the noise is lifted with it. A fixed idea of what counts as dark left the wall just above it covered in
/// blotches. But every RAW says how noisy its sensor was. On a scale where noise is the same size at every
/// brightness, whatever varies no more than that is evened out, and an edge or a pattern, which varies more, is
/// left alone. darktable's profiled denoising works from the same idea; none of its code is used here.
struct SensorNoise: Sendable, Equatable {
    /// Variance of the light for each unit of light, in a development 1200 across.
    let strength: Double

    init(strength: Double) { self.strength = strength }

    /// From what the RAW says of itself: its noise profile, and how much its light is raised to be shown.
    init?(of url: URL) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let all = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let raw = all[kCGImagePropertyDNGDictionary] as? [CFString: Any],
              let shot = (raw[kCGImagePropertyDNGNoiseProfile] as? [Double])?.first, shot > 0, shot < 0.1 else { return nil }
        let raised = min(4, max(-2, raw[kCGImagePropertyDNGBaselineExposure] as? Double ?? 0))
        // Measured on photos from ISO 100 to 500: the converter averages most of it away, and always about as much.
        strength = 0.03 * shot * pow(2, raised)
    }

    /// Added before the square root, so that black, where the sensor's own hiss is all there is, counts too.
    private static let floor: CGFloat = 0.013
    /// Variance over what noise alone would have: evened out up to the first, left alone from the second.
    private static let noise: CGFloat = 2.5, picture: CGFloat = 8
    /// How much always stays. Trees behind a window vary hardly more than noise does, and turned to mush without it.
    private static let kept: CGFloat = 0.25
    /// Light that a finder lifts far enough for its noise to show, and light that it does not.
    private static let dim: CGFloat = 0.003, lit: CGFloat = 0.02
    /// Fine, middling and coarse, in dots of a picture 1200 across, and the share of the noise found in each.
    private static let sizes: [(radius: CGFloat, share: CGFloat)] = [(1, 0.55), (2.2, 0.30), (4.8, 0.20)]

    /// `light` is linear, from the converter, in a context that works in linear light.
    func evened(_ light: CIImage) -> CIImage {
        let extent = light.extent, edge = max(extent.width, extent.height)
        guard !extent.isInfinite, edge > 1 else { return light }
        // A larger development averages less of it away.
        let variance = CGFloat(strength) * pow(max(480, edge) / 1200, 0.7), unit = edge / 1200
        var level = Film.gamma(Self.scaled(light, 1, Self.floor), 0.5)
        let from = sqrt(Self.dim + Self.floor), room = sqrt(Self.lit + Self.floor) - from
        let least = Stage.clamp(Self.weighed(Self.soft(level, 5 * unit), 1 / room, Self.kept - from / room))
        for size in Self.sizes {
            let radius = size.radius * unit, coarse = Self.soft(level, radius)
            let apart = CIFilter.differenceBlendMode()
            apart.inputImage = level
            apart.backgroundImage = coarse
            // In quarters, as squares of anything far from noise grow large.
            let step = Self.weighed(apart.outputImage!.cropped(to: extent), 0.25 / (sqrt(variance * size.share) / 2), 0)
            let square = CIFilter.multiplyCompositing()
            square.inputImage = step
            square.backgroundImage = step
            let range = Self.picture - Self.noise
            let more = CIFilter.lightenBlendMode()
            more.inputImage = Stage.clamp(Self.scaled(Self.soft(square.outputImage!.cropped(to: extent), radius * 1.5),
                                                      16 / range, -Self.noise / range))
            more.backgroundImage = least
            let mix = CIFilter.blendWithMask()
            mix.inputImage = level
            mix.backgroundImage = coarse
            mix.maskImage = more.outputImage!.cropped(to: extent)
            level = mix.outputImage!.cropped(to: extent)
        }
        return Self.scaled(Film.gamma(level, 2), 1, -Self.floor)
    }

    private static func weighed(_ image: CIImage, _ k: CGFloat, _ bias: CGFloat) -> CIImage {
        let row = CIVector(x: 0.299 * k, y: 0.587 * k, z: 0.114 * k, w: 0)
        return matrix(image, row, row, row, bias)
    }
    private static func soft(_ image: CIImage, _ radius: CGFloat) -> CIImage {
        let blur = CIFilter.gaussianBlur()
        blur.inputImage = image.clampedToExtent()
        blur.radius = Float(radius)
        return blur.outputImage!.cropped(to: image.extent)
    }
    private static func scaled(_ image: CIImage, _ k: CGFloat, _ bias: CGFloat) -> CIImage {
        matrix(image, CIVector(x: k, y: 0, z: 0, w: 0), CIVector(x: 0, y: k, z: 0, w: 0), CIVector(x: 0, y: 0, z: k, w: 0), bias)
    }
    private static func matrix(_ image: CIImage, _ r: CIVector, _ g: CIVector, _ b: CIVector, _ bias: CGFloat) -> CIImage {
        let matrix = CIFilter.colorMatrix()
        matrix.inputImage = image
        matrix.rVector = r
        matrix.gVector = g
        matrix.bVector = b
        matrix.biasVector = CIVector(x: bias, y: bias, z: bias, w: 0)
        return matrix.outputImage!.cropped(to: image.extent)
    }
}
