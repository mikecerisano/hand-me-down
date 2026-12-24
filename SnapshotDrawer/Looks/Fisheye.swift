import CoreImage
import Foundation

/// Bends a straight picture as a very wide lens draws one: the middle comes forward, lines away from it bow
/// outward, and the corners stay the corners, so the frame is always full.
enum Fisheye {
    /// Half the angle the picture is made to look as if it takes in, corner to corner.
    static let angle: Double = 56 * .pi / 180

    // Core Image's own displacement filter left the picture straight, so this is a kernel of ours.
    private static let kernel: CIWarpKernel? = {
        let source = """
        #include <CoreImage/CoreImage.h>
        using namespace metal;
        [[stitchable]] float2 fisheye(float2 middle, float reach, float angle, coreimage::destination dest) {
            float2 away = dest.coord() - middle;
            float r = length(away) / reach;
            float k = r > 0.0001 ? tan(min(r, 1.0) * angle) / (tan(angle) * r) : angle / tan(angle);
            return middle + away * k;
        }
        """
        return (try? CIKernel.kernels(withMetalString: source))?.first as? CIWarpKernel
    }()
    static var isReady: Bool { kernel != nil }

    static func bend(_ image: CIImage) -> CIImage {
        let extent = image.extent
        guard extent.width > 1, extent.height > 1, !extent.isInfinite, let kernel else { return image }
        let bent = kernel.apply(extent: extent, roiCallback: { _, _ in extent }, image: image.clampedToExtent(),
                                arguments: [CIVector(x: extent.midX, y: extent.midY), hypot(extent.width, extent.height) / 2, angle])
        return bent?.cropped(to: extent) ?? image
    }
}
