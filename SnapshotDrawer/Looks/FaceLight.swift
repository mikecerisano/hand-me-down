import CoreImage
import CoreImage.CIFilterBuiltins
import Vision

/// A little more light on a face that has the light behind it, as a printer in a darkroom would give it.
/// It goes by how the face is lit against what is around it and never by how dark the face is: all three
/// colours rise together, by the same small limit for everyone.
enum FaceLight {
    /// The most any face is given, in stops, and what one in even light gets.
    static let most: Float = 0.55, least: Float = 0.12

    struct Face: Codable, Hashable, Sendable {
        /// Fractions of the picture, measured from the bottom left as Core Image does.
        var x, y, width, height: Double
        var stops: Float
    }

    /// `picture` is the photo as the phone saw it, in ordinary display values.
    static func find(in picture: CGImage) -> [Face] {
        let request = VNDetectFaceRectanglesRequest()
        guard (try? VNImageRequestHandler(cgImage: picture).perform([request])) != nil else { return [] }
        let found = (request.results ?? []).filter { $0.confidence > 0.5 && $0.boundingBox.height > 0.035 }
        guard !found.isEmpty else { return [] }
        let side = 48
        var pixels = [UInt8](repeating: 0, count: side * side)
        guard let small = CGContext(data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return [] }
        small.interpolationQuality = .medium
        small.draw(picture, in: CGRect(x: 0, y: 0, width: side, height: side))
        /// Average light, in stops, of the cells whose centres pass.
        func light(_ inside: (Double, Double) -> Bool) -> Float? {
            var sum: Float = 0, count: Float = 0
            for row in 0..<side { for column in 0..<side {
                let x = (Double(column) + 0.5) / Double(side), y = 1 - (Double(row) + 0.5) / Double(side)
                guard inside(x, y) else { continue }
                sum += Film.decode(Float(pixels[row * side + column]) / 255); count += 1
            } }
            return count > 0 ? log2f(max(0.004, sum / count)) : nil
        }
        return found.prefix(8).map { face in
            let box = face.boundingBox
            let near = box.insetBy(dx: -box.width * 1.1, dy: -box.height * 0.9)
            let core = box.insetBy(dx: box.width * 0.15, dy: box.height * 0.1)
            let on = light { core.contains(CGPoint(x: $0, y: $1)) }
            let round = light { near.contains(CGPoint(x: $0, y: $1)) && !box.contains(CGPoint(x: $0, y: $1)) }
            // Nothing extra until what is around the face is a stop brighter; everything by three and a half.
            let behind = min(1, max(0, ((round ?? 0) - (on ?? 0) - 1) / 2.5))
            return Face(x: box.minX, y: box.minY, width: box.width, height: box.height,
                        stops: least + (most - least) * behind)
        }
    }

    /// `light` holds scene light, so this is exposure and not paint: no edge, and nothing goes grey.
    static func dodge(_ light: CIImage, faces: [Face]) -> CIImage {
        faces.reduce(light) { picture, face in
            let extent = picture.extent
            let w = face.width * extent.width, h = face.height * extent.height
            let gain = CGFloat(powf(2, face.stops)), radius = max(w, h) * 1.15
            guard radius > 1 else { return picture }
            // Eased in from the edge, so the hand that held back the light cannot be seen.
            let glow = CIFilter.gaussianGradient()
            glow.center = CGPoint(x: 0, y: 0)
            glow.radius = Float(radius)
            glow.color0 = CIColor(red: 1, green: 1, blue: 1, alpha: 1)
            glow.color1 = CIColor(red: 1, green: 1, blue: 1, alpha: 0)
            let mask = glow.outputImage!
                .transformed(by: CGAffineTransform(scaleX: w > h ? 1 : max(0.8, w / h), y: 1))
                .transformed(by: CGAffineTransform(translationX: extent.minX + (face.x + face.width / 2) * extent.width,
                                                   y: extent.minY + (face.y + face.height * 0.52) * extent.height))
            let blend = CIFilter.blendWithAlphaMask()
            blend.inputImage = Film.scale(picture, by: (gain, gain, gain))
            blend.backgroundImage = picture
            blend.maskImage = mask
            return blend.outputImage!.cropped(to: extent)
        }
    }
}
