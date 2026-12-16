import UIKit

/// Surface relief for materials, generated once. Each is a normal map made from a height pattern,
/// so light catches the pebbles of leatherette or the streaks of brushed metal the way it would in the hand.
@MainActor enum Surface {
    static let flake = bump(strength: 1.6) { x, y in hash(x, y) }
    static let fine = bump(strength: 1.0) { x, y in smooth(x, y, cell: 3) }
    static let rubber = bump(strength: 2.2) { x, y in smooth(x, y, cell: 5) * 0.7 + hash(x, y) * 0.3 }
    static let leather = bump(strength: 5.0) { x, y in
        // Pebbles: rounded cells with creases between them.
        let cell = 11.0
        let gx = (Double(x) / cell).rounded(.down), gy = (Double(y) / cell).rounded(.down)
        var nearest = 9.0
        for oy in -1...1 { for ox in -1...1 {
            let cx = gx + Double(ox), cy = gy + Double(oy)
            let px = (cx + hash(Int(cx) & 255, Int(cy) & 255)) * cell, py = (cy + hash(Int(cy) & 255, Int(cx + 31) & 255)) * cell
            nearest = min(nearest, hypot(Double(x) - px, Double(y) - py) / cell)
        } }
        return 1 - min(1, nearest * 1.5)
    }
    static let brushed = bump(strength: 1.6) { x, y in smooth(0, y * 3, cell: 3) * 0.7 + hash(x / 40, y) * 0.3 }
    static let paper = bump(strength: 1.4) { x, y in smooth(x, y, cell: 9) * 0.6 + smooth(x + 40, y * 3, cell: 4) * 0.4 }
    static let diamond = bump(strength: 4.0) { x, y in
        let a = Double(x + y) / 8 * .pi, b = Double(x - y) / 8 * .pi
        return abs(sin(a)) * abs(sin(b))
    }

    /// Markings printed in the bottom of a sliding switch. The actual
    /// moving cap covers one word, including while it travels between stops.
    static func flashSlot(size slot: CGSize, inset: CGFloat) -> UIImage {
        let scale: CGFloat = 12
        let size = CGSize(width: slot.width * scale, height: slot.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            cg.setFillColor(UIColor(white: 0.045, alpha: 1).cgColor)
            cg.fill(CGRect(origin: .zero, size: size))
            for on in [false, true] {
                let x = (on ? inset : slot.width - inset) * scale
                let text: NSString = on ? "ON" : "OFF"
                let ink = on ? UIColor(red: 1, green: 0.81, blue: 0.32, alpha: 1) : UIColor(white: 0.87, alpha: 1)
                let font = UIFont.monospacedSystemFont(ofSize: scale * 3.6, weight: .bold)
                let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: ink]
                let measured = text.size(withAttributes: attributes)
                text.draw(at: CGPoint(x: x - measured.width / 2, y: (size.height - measured.height) / 2),
                          withAttributes: attributes)
            }
        }
    }

    /// Thumb cup inside a rounded lip. The two slopes reflect opposite
    /// sides of the room, with a narrow polished edge and a satin centre.
    static let releaseCup = pixels { x, y in
        let dx = (Double(x) - 127.5) / 127.5
        let dy = (Double(y) - 127.5) / 127.5
        let r = hypot(dx, dy)
        let edge = min(1, max(0, (r - 0.68) / 0.29))
        let slope = -0.38 + 1.22 * edge * edge * (3 - 2 * edge)
        let nx = dx * slope, ny = -dy * slope
        let z = 0.5 / sqrt(1 + nx * nx + ny * ny)
        return (0.5 + nx * z, 0.5 + ny * z, 0.5 + z)
    }

    private static var wornCache: [Int: UIImage] = [:]
    private static var printedCache: [String: UIImage] = [:]

    /// How rough a handled surface is from place to place: mostly `base`, with soft patches where fingers have
    /// polished it or left it dull. With this, a highlight breaks up as it crosses a face instead of sliding
    /// over it evenly, which is most of what makes plastic and paint look like something that has been held.
    static func worn(_ base: CGFloat, spread: Double = 0.2) -> UIImage {
        let key = Int(base * 100) * 1000 + Int(spread * 100)
        if let kept = wornCache[key] { return kept }
        let image = pixels { x, y in
            // Busy and fine, like the tooth of a mould: no broad patches, which read as smudges.
            let patch = (smooth(x + 91, y + 17, cell: 8) - 0.5) * spread * 0.45 + (smooth(x, y, cell: 4) - 0.5) * spread * 0.6
                + (hash(x, y) - 0.5) * spread * 0.35
            let v = min(1, max(0.03, Double(base) + patch))
            return (v, v, v)
        }
        wornCache[key] = image
        return image
    }

    /// A colour as offset printing lays it on card: paper fibre showing faintly through, and the fine dot
    /// screen of the press, rather than one perfectly even tone.
    static func printed(_ color: UIColor) -> UIImage {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        let key = "\(Int(r * 255)) \(Int(g * 255)) \(Int(b * 255))"
        if let kept = printedCache[key] { return kept }
        let image = pixels { x, y in
            let fibre = (smooth(x, y * 4, cell: 4) - 0.5) * 0.07 + (smooth(x, y, cell: 32) - 0.5) * 0.06 + (hash(x, y) - 0.5) * 0.04
            // The dot screen, turned 45 degrees. 256 / 8 keeps it tiling.
            let u = Double(x + y) * .pi / 4, v = Double(x - y) * .pi / 4
            let dots = sin(u) * sin(v) * 0.012
            let k = 1 + fibre + dots
            return (min(1, Double(r) * k), min(1, Double(g) * k), min(1, Double(b) * k))
        }
        printedCache[key] = image
        return image
    }

    private static var mottledCache: [String: UIImage] = [:]

    /// A colour as moulded plastic or sprayed paint really carries it: a few percent lighter and darker in
    /// broad soft patches, with a finer unevenness inside them. A perfectly even tone is what a drawing has.
    static func mottled(_ color: UIColor) -> UIImage {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        let key = "\(Int(r * 255)) \(Int(g * 255)) \(Int(b * 255))"
        if let kept = mottledCache[key] { return kept }
        let image = pixels { x, y in
            // Fine only. Broad soft patches looked airbrushed, or like dirt.
            let k = 1 + (smooth(x + 11, y + 71, cell: 4) - 0.5) * 0.022 + (hash(x, y) - 0.5) * 0.012
            return (min(1, Double(r) * k), min(1, Double(g) * k), min(1, Double(b) * k))
        }
        mottledCache[key] = image
        return image
    }

    private static var grainCache: [Int: UIImage] = [:]

    /// Brushed metal as a tone: soft, long streaks a few percent lighter and darker than the metal.
    static func grain(_ base: CGFloat) -> UIImage {
        let key = Int(base * 100)
        if let kept = grainCache[key] { return kept }
        let image = pixels { x, y in
            let v = Double(base) + (smooth(0, y * 3, cell: 3) - 0.5) * 0.05 + (smooth(x / 6, y * 2, cell: 4) - 0.5) * 0.03
            return (v, v, v)
        }
        grainCache[key] = image
        return image
    }

    /// The streaks run through the dye on an anodised face. Keep them in the
    /// albedo so a moving light never makes the brushing flicker.
    private static var alloyCache: [Int: UIImage] = [:]

    static func alloy(_ rgb: Int) -> UIImage {
        if let image = alloyCache[rgb] { return image }
        let red = Double(rgb >> 16) / 255
        let green = Double((rgb >> 8) & 255) / 255
        let blue = Double(rgb & 255) / 255
        let tile = pixels { x, y in
            let grain = (smooth(0, y, cell: 2) - 0.5) * 0.047
                + (smooth(x / 6, y, cell: 3) - 0.5) * 0.047
                + (hash(x / 18, y) - 0.5) * 0.045
            return (red + grain, green + grain, blue + grain)
        }
        alloyCache[rgb] = tile
        return tile
    }

    private static func pixels(_ value: (Int, Int) -> (Double, Double, Double)) -> UIImage {
        let size = 256
        var bytes = [UInt8](repeating: 255, count: size * size * 4)
        for y in 0..<size { for x in 0..<size {
            let c = value(x, y), i = (y * size + x) * 4
            bytes[i] = UInt8(max(0, min(1, c.0)) * 255); bytes[i + 1] = UInt8(max(0, min(1, c.1)) * 255); bytes[i + 2] = UInt8(max(0, min(1, c.2)) * 255)
        } }
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        let image = CGImage(width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: size * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
        return UIImage(cgImage: image)
    }

    private static func hash(_ x: Int, _ y: Int) -> Double {
        var h = UInt32(truncatingIfNeeded: x &* 374_761_393 &+ y &* 668_265_263)
        h = (h ^ (h >> 13)) &* 1_274_126_177
        return Double((h ^ (h >> 16)) & 0xFFFF) / 65535
    }

    /// Noise that changes gradually over `cell` pixels and tiles at 256.
    private static func smooth(_ x: Int, _ y: Int, cell: Int) -> Double {
        let period = 256 / cell
        let fx = Double(x) / Double(cell), fy = Double(y) / Double(cell)
        let x0 = Int(fx.rounded(.down)), y0 = Int(fy.rounded(.down))
        let tx = fx - Double(x0), ty = fy - Double(y0)
        func corner(_ cx: Int, _ cy: Int) -> Double { hash(((cx % period) + period) % period, ((cy % period) + period) % period) }
        let sx = tx * tx * (3 - 2 * tx), sy = ty * ty * (3 - 2 * ty)
        let top = corner(x0, y0) + (corner(x0 + 1, y0) - corner(x0, y0)) * sx
        let bottom = corner(x0, y0 + 1) + (corner(x0 + 1, y0 + 1) - corner(x0, y0 + 1)) * sx
        return top + (bottom - top) * sy
    }

    /// Turns a height pattern (0...1) into a tiling 256-pixel normal map.
    private static func bump(strength: Double, height: (Int, Int) -> Double) -> UIImage {
        let size = 256
        var heights = [Double](repeating: 0, count: size * size)
        for y in 0..<size { for x in 0..<size { heights[y * size + x] = height(x, y) } }
        func h(_ x: Int, _ y: Int) -> Double { heights[((y + size) % size) * size + (x + size) % size] }
        var bytes = [UInt8](repeating: 255, count: size * size * 4)
        for y in 0..<size { for x in 0..<size {
            let nx = (h(x - 1, y) - h(x + 1, y)) * strength, ny = (h(x, y + 1) - h(x, y - 1)) * strength
            let length = (nx * nx + ny * ny + 1).squareRoot()
            let i = (y * size + x) * 4
            bytes[i] = UInt8((nx / length * 0.5 + 0.5) * 255)
            bytes[i + 1] = UInt8((ny / length * 0.5 + 0.5) * 255)
            bytes[i + 2] = UInt8((1 / length * 0.5 + 0.5) * 255)
        } }
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        let image = CGImage(width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: size * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
        return UIImage(cgImage: image)
    }
}
