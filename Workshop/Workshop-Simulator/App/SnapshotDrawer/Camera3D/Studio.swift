import Metal
import SceneKit
import UIKit

/// Shared pieces for bodies rendered as real 3D objects: a studio to reflect, materials, and bevelled shapes.
/// Scene units match the 2D bodies: one unit is a hundredth of the screen's height, x right, y up, origin at the centre.
@MainActor enum Studio {
    /// A photographer's studio as the six walls of a box round the camera: +x, -x, +y, -y, +z, -z.
    /// The +z wall is the one behind the photographer, which every surface facing the lens reflects. It holds
    /// one big softbox, up and to the left, where the lamp is: so gloss and metal brighten toward that corner
    /// and fall away from it, and bevels that face it light up while those that face away go dark.
    static let environment: [UIImage] = {
        func wall(_ draw: (CGContext, CGFloat) -> Void) -> UIImage {
            let side: CGFloat = 256
            let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
            return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { draw($0.cgContext, side) }
        }
        func flat(_ level: CGFloat) -> UIImage {
            wall { cg, side in cg.setFillColor(UIColor(white: level, alpha: 1).cgColor); cg.fill(CGRect(x: 0, y: 0, width: side, height: side)) }
        }
        func ramp(_ from: CGFloat, _ to: CGFloat, across: Bool) -> UIImage {
            wall { cg, side in
                let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                          colors: [UIColor(white: from, alpha: 1).cgColor, UIColor(white: to, alpha: 1).cgColor] as CFArray, locations: [0, 1])!
                cg.drawLinearGradient(gradient, start: .zero, end: across ? CGPoint(x: side, y: 0) : CGPoint(x: 0, y: side), options: [])
            }
        }
        let behind = wall { cg, side in
            cg.setFillColor(UIColor(white: 0.20, alpha: 1).cgColor)
            cg.fill(CGRect(x: 0, y: 0, width: side, height: side))
            // The softbox: a big pale rectangle with a soft edge, off toward one upper corner.
            let flip: CGFloat = knob("flip", 0) > 0 ? 1 : 0
            let box = CGRect(x: flip > 0 ? side * 0.50 : side * 0.06, y: side * 0.05, width: side * 0.44, height: side * 0.40)
            cg.setShadow(offset: .zero, blur: side * 0.16, color: UIColor(white: 0.5, alpha: 1).cgColor)
            cg.setFillColor(UIColor(white: knob("box", 0.5), alpha: 1).cgColor)
            cg.fill(box)
            cg.fill(box.insetBy(dx: side * 0.03, dy: side * 0.03))
        }
        return [ramp(0.5, 0.14, across: false), ramp(0.7, 0.2, across: false), ramp(0.95, 0.55, across: true), flat(0.06), behind, flat(0.1)]
    }()

    /// Makes a surface that faces the lens reflect a different part of the room depending on where it is on
    /// the body, as it does in any photograph taken from a real distance. Without it every flat face mirrors
    /// one single spot of the studio and comes out a single dead tone, corner to corner.
    static let perspective: [SCNShaderModifierEntryPoint: String] = [
        .surface: """
        #pragma body
        _surface.normal = normalize(_surface.normal + float3(_surface.position.x * 0.0042, _surface.position.y * 0.0042, 0.0));
        """
    ]

    /// Light diffused through a translucent key, brightest just above the bulb.
    static let backlight = lamp([
        UIColor(red: 1, green: 0.88, blue: 0.48, alpha: 1),
        UIColor(red: 1, green: 0.63, blue: 0.10, alpha: 1),
        UIColor(red: 0.78, green: 0.35, blue: 0.04, alpha: 1)
    ])
    static let cherryLight = lamp([
        UIColor(red: 1, green: 0.32, blue: 0.24, alpha: 1),
        UIColor(red: 1, green: 0.08, blue: 0.12, alpha: 1),
        UIColor(red: 0.68, green: 0.01, blue: 0.05, alpha: 1)
    ])

    private static func lamp(_ colors: [UIColor]) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64), format: format).image { renderer in
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors.map(\.cgColor) as CFArray, locations: [0, 0.58, 1])!
            let center = CGPoint(x: 32, y: 32)
            renderer.cgContext.drawRadialGradient(gradient, startCenter: center, startRadius: 0,
                                                  endCenter: center, endRadius: 40, options: .drawsAfterEndLocation)
        }
    }

    /// A normal map of a shallow dome, so a flat-topped part reflects like a gently curved one.
    static let dome: UIImage = {
        let size = 256
        var bytes = [UInt8](repeating: 255, count: size * size * 4)
        for y in 0..<size { for x in 0..<size {
            let dx = (Double(x) - 127.5) / 127.5, dy = (Double(y) - 127.5) / 127.5
            // Steeper toward the rim, flat in the middle.
            let r = min(1, sqrt(dx * dx + dy * dy)), slope = 0.55 * r * r
            let nx = dx * slope, ny = -dy * slope, nz = 1.0
            let length = sqrt(nx * nx + ny * ny + nz * nz)
            let i = (y * size + x) * 4
            bytes[i] = UInt8((nx / length * 0.5 + 0.5) * 255)
            bytes[i + 1] = UInt8((ny / length * 0.5 + 0.5) * 255)
            bytes[i + 2] = UInt8((nz / length * 0.5 + 0.5) * 255)
        } }
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        let image = CGImage(width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: size * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
        return UIImage(cgImage: image)
    }()

    private static func base(_ color: UIColor, metalness: CGFloat, roughness: CGFloat, relief: UIImage? = nil,
                             intensity: CGFloat = 1, repeats: Float = 12) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = metalness < 0.9 ? Surface.mottled(color) : color
        m.diffuse.mipFilter = .linear
        m.metalness.contents = metalness
        if metalness < 0.9 {
            // Nothing that has been handled is evenly glossy. Rougher and smoother patches make highlights
            // break up as the light crosses a face.
            // Metallic paint and high gloss show every patch, so they get much less of it.
            m.roughness.contents = Surface.worn(roughness, spread: metalness > 0.3 ? 0.04 : 0.07)
            m.roughness.mipFilter = .linear
            m.roughness.wrapS = .repeat; m.roughness.wrapT = .repeat
            m.roughness.contentsTransform = SCNMatrix4MakeScale(2.3, 2.3, 1)
        } else {
            m.roughness.contents = roughness
        }
        m.shaderModifiers = perspective
        if let relief {
            m.normal.contents = relief
            m.normal.intensity = intensity
            // Without this a fine pattern seen small breaks into stripes that crawl as the body leans.
            m.normal.mipFilter = .linear
            m.normal.maxAnisotropy = 4
            m.normal.wrapS = .repeat; m.normal.wrapT = .repeat
            m.normal.contentsTransform = SCNMatrix4MakeScale(repeats, repeats, 1)
        }
        return m
    }

    /// What each material is, in words a renderer outside the app can rebuild it from: "kind r g b extra...".
    static var recipes: [ObjectIdentifier: String] = [:]

    @discardableResult static func note(_ m: SCNMaterial, _ kind: String, _ color: UIColor = .black, _ extra: [CGFloat] = []) -> SCNMaterial {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        if !color.getRed(&r, green: &g, blue: &b, alpha: &a) { color.getWhite(&r, alpha: &a); g = r; b = r }
        recipes[ObjectIdentifier(m)] = ([kind] + ([r, g, b] + extra).map { String(format: "%.4f", $0) }).joined(separator: " ")
        return m
    }

    /// Metallic paint with flake in it, as on an anodised or sprayed compact.
    static func paint(_ color: UIColor, metalness: CGFloat = 0.55, roughness: CGFloat = 0.36) -> SCNMaterial {
        // Paint over metal mirrors the softbox only faintly; more than this and the lamp corner burns out to white.
        note(base(color, metalness: min(metalness, 0.38), roughness: roughness, relief: Surface.flake, intensity: 0.1, repeats: 18),
             "paint", color, [metalness, roughness])
    }

    /// Aluminium with a straight grain.
    static func brushed(_ color: UIColor = UIColor(white: 0.60, alpha: 1)) -> SCNMaterial {
        // The grain is in the metal's tone, faintly, and not in its surface relief. As relief on a mirror-like
        // metal it turned into hard lines that flickered whenever the light moved.
        var white: CGFloat = 0.6, alpha: CGFloat = 1
        color.getWhite(&white, alpha: &alpha)
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = Surface.grain(white)
        m.diffuse.wrapS = .repeat; m.diffuse.wrapT = .repeat
        m.diffuse.contentsTransform = SCNMatrix4MakeScale(3, 3, 1)
        m.diffuse.mipFilter = .linear
        m.metalness.contents = 0.7
        m.roughness.contents = 0.6
        m.shaderModifiers = perspective
        return note(m, "brushed", color)
    }

    /// Hard shiny plastic under a clear top coat: toys and pastel instant cameras.
    /// `lift` adds a little of the colour back as its own light, which keeps pale pastels from rendering grey.
    static func glossy(_ color: UIColor, lift: CGFloat = 0) -> SCNMaterial {
        let m = base(color, metalness: 0, roughness: 0.38, relief: Surface.fine, intensity: 0.24, repeats: 18)
        if lift > 0 {
            m.emission.contents = color
            m.emission.intensity = lift
        }
        // A clear top coat that mirrors the studio's one softbox. The softbox never moves, so it reads as the
        // shine of the plastic. (When reflections swung with the phone, this same coat was a wandering glare.)
        m.clearCoat.contents = knob("coat", 0.55)
        m.clearCoatRoughness.contents = 0.16
        return note(m, "glossy", color, [lift])
    }

    /// Moulded plastic with a fine tooth.
    static func matte(_ color: UIColor, roughness: CGFloat = 0.55) -> SCNMaterial {
        note(base(color, metalness: 0, roughness: roughness, relief: Surface.fine, intensity: 0.42, repeats: 22), "matte", color, [roughness])
    }

    static func rubber(_ color: UIColor = UIColor(white: 0.035, alpha: 1)) -> SCNMaterial {
        note(base(color, metalness: 0, roughness: 0.82, relief: Surface.rubber, intensity: 0.9, repeats: 16), "rubber", color)
    }

    /// Pebbled leatherette.
    static func leather(_ color: UIColor = UIColor(white: 0.045, alpha: 1)) -> SCNMaterial {
        note(base(color, metalness: 0, roughness: 0.5, relief: Surface.leather, intensity: 1.0, repeats: 9), "leather", color)
    }

    /// Printed card.
    static func card(_ color: UIColor) -> SCNMaterial {
        let m = base(color, metalness: 0, roughness: 0.62, relief: Surface.paper, intensity: 0.9, repeats: 6)
        // Ink on paper, not a flat tone: fibre and the press's dot screen show faintly.
        m.diffuse.contents = Surface.printed(color)
        m.diffuse.wrapS = .repeat; m.diffuse.wrapT = .repeat
        m.diffuse.contentsTransform = SCNMatrix4MakeScale(9, 9, 1)
        m.diffuse.mipFilter = .linear
        return note(m, "card", color)
    }

    /// The pale fibrous core that shows where card has been cut.
    static func cardEdge() -> SCNMaterial {
        note(base(UIColor(red: 0.93, green: 0.90, blue: 0.82, alpha: 1), metalness: 0, roughness: 0.9, relief: Surface.paper, intensity: 1.0, repeats: 20),
             "cardedge", UIColor(red: 0.93, green: 0.90, blue: 0.82, alpha: 1))
    }

    /// A paper sticker with a slight shine.
    static func sticker() -> SCNMaterial {
        let m = base(UIColor(white: 0.93, alpha: 1), metalness: 0, roughness: 0.38, relief: Surface.paper, intensity: 0.25, repeats: 4)
        m.clearCoat.contents = 0.4
        m.clearCoatRoughness.contents = 0.2
        return note(m, "sticker", UIColor(white: 0.93, alpha: 1))
    }

    /// The pale catch of light on the rim of a drilled hole.
    static let holeLip: SCNMaterial = {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = UIColor(white: 1, alpha: 0.5)
        m.blendMode = .alpha
        return m
    }()

    /// The inside of a drilled hole seen from straight on: black where the lamp cannot reach, a little lit
    /// on the wall facing it.
    static let holeWall: SCNMaterial = {
        let size = CGSize(width: 64, height: 64)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            let cg = context.cgContext
            let colors = [UIColor(white: 0.02, alpha: 1).cgColor, UIColor(white: 0.05, alpha: 1).cgColor, UIColor(white: 0.3, alpha: 1).cgColor] as CFArray
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.62, 1])!
            cg.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 64, y: 64), options: [])
        }
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = image
        return m
    }()

    /// A small machine screw with a slot.
    static func screwHead() -> SCNMaterial { note(base(UIColor(white: 0.55, alpha: 1), metalness: 1, roughness: 0.42), "screw", UIColor(white: 0.55, alpha: 1)) }

    /// Knurled rubber or metal grip.
    static func knurl(_ color: UIColor, metalness: CGFloat = 0) -> SCNMaterial {
        note(base(color, metalness: metalness, roughness: metalness > 0 ? 0.3 : 0.8, relief: Surface.diamond, intensity: 1.0, repeats: 10), "knurl", color, [metalness])
    }

    /// Absolute black that takes no light at all. The phone's camera hole is true black, so whatever covers
    /// it must be too: glossy "black" glass renders dark grey and leaves the hole showing inside it.
    static func void() -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = UIColor.black
        return note(m, "void")
    }

    /// Deep black with a mirror finish: screen bezels and glass.
    static func gloss(_ color: UIColor = UIColor(white: 0.015, alpha: 1), roughness: CGFloat = 0.07) -> SCNMaterial {
        let m = base(color, metalness: 0, roughness: roughness)
        // Glass is evenly smooth. The handled-plastic unevenness shows on a mirror as specks of dirt.
        m.roughness.contents = max(roughness, 0.12)
        m.diffuse.contents = color
        return note(m, "glass", color, [roughness])
    }

    /// The faint concentric rings a lathe leaves on a dial face, as a tone a few percent either side of the metal.
    /// As relief they broke into coarse ribs and moire at this size; as tone they stay quiet and still.
    static let turned: UIImage = {
        let size = CGSize(width: 512, height: 512)
        return UIGraphicsImageRenderer(size: size).image { context in
            let cg = context.cgContext
            cg.setFillColor(UIColor(white: 0.80, alpha: 1).cgColor)
            cg.fill(CGRect(origin: .zero, size: size))
            var state: UInt32 = 0x5EED_0002
            var r: CGFloat = 2
            while r < 370 {
                state = state &* 1_664_525 &+ 1_013_904_223
                let level = 0.80 + (CGFloat(state >> 24) / 255 - 0.5) * 0.045
                cg.setStrokeColor(UIColor(white: level, alpha: 1).cgColor)
                cg.setLineWidth(1.4)
                cg.strokeEllipse(in: CGRect(x: 256 - r, y: 256 - r, width: r * 2, height: r * 2))
                r += 1.2
            }
        }
    }()

    /// The fan of light a lathe-turned disc throws: two pale wedges opposite each other, fading into two
    /// darker ones. It is laid over spun metal and turned as the phone tilts, so a dial's shine swings round
    /// its centre the way a real turned knob's does in the hand.
    static let fan: UIImage = {
        let side = 256
        var pixels = [UInt8](repeating: 255, count: side * side * 4)
        for y in 0..<side { for x in 0..<side {
            let angle = atan2(Double(y) - 127.5, Double(x) - 127.5)
            // Two lobes a turn, sharpened a little so the pale wedges are narrower than the dark between them.
            let lobe = pow(0.5 + 0.5 * cos(angle * 2), 1.6)
            let level = UInt8((knob("fanDark", 0.70) + (1 - knob("fanDark", 0.70)) * lobe) * 255)
            let i = (y * side + x) * 4
            pixels[i] = level; pixels[i + 1] = level; pixels[i + 2] = level
        } }
        let provider = CGDataProvider(data: Data(pixels) as CFData)!
        let image = CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
        return UIImage(cgImage: image)
    }()

    /// Whether a material is bare metal: the only kind of surface whose shine moves when the phone tilts.
    static func isMetal(_ m: SCNMaterial) -> Bool {
        guard let recipe = recipes[ObjectIdentifier(m)] else { return false }
        return ["spun", "satin", "brushed", "screw"].contains { recipe.hasPrefix($0) }
    }

    /// A copy of a shell material whose surface rises and falls as `reliefs` say. The shape is real to the
    /// light: slopes that face the lamp brighten and those that face away darken, live, as on any moulding.
    /// (Nothing is drawn or painted on; the body's surface direction is what changes.)
    static func sculpted(_ shell: SCNMaterial, width: CGFloat, _ reliefs: [Part.Relief]) -> SCNMaterial {
        guard let device = MTLCreateSystemDefaultDevice(), let material = shell.copy() as? SCNMaterial else { return shell }
        let perUnit: CGFloat = 4
        let w = Int((width * perUnit).rounded()), h = Int(100 * perUnit)
        var height = [Float](repeating: 0, count: w * h)
        for relief in reliefs {
            let reach = max(abs(relief.from), abs(relief.to)) + 1
            let area = relief.frame.insetBy(dx: -reach, dy: -reach)
            let x0 = max(0, Int(area.minX * perUnit)), x1 = min(w - 1, Int(area.maxX * perUnit))
            let y0 = max(0, Int(area.minY * perUnit)), y1 = min(h - 1, Int(area.maxY * perUnit))
            guard x0 <= x1, y0 <= y1 else { continue }
            let half = CGSize(width: relief.frame.width / 2, height: relief.frame.height / 2)
            let corner = min(relief.corner, half.width, half.height)
            for y in y0...y1 { for x in x0...x1 {
                // Distance from the rounded outline: negative inside, positive outside.
                let px = abs((CGFloat(x) + 0.5) / perUnit - relief.frame.midX) - half.width + corner
                let py = abs((CGFloat(y) + 0.5) / perUnit - relief.frame.midY) - half.height + corner
                let outside = hypot(max(px, 0), max(py, 0)), inside = min(max(px, py), 0)
                let distance = outside + inside - corner
                let t = min(1, max(0, (distance - relief.from) / (relief.to - relief.from)))
                height[y * w + x] += Float(relief.height * t * t * (3 - 2 * t))
            } }
        }
        // Slopes, in units of rise per unit across, and how shut-in each spot is (hollows gather shade).
        var texels = [Float16](repeating: 0, count: w * h * 4)
        func at(_ x: Int, _ y: Int) -> Float { height[min(h - 1, max(0, y)) * w + min(w - 1, max(0, x))] }
        for y in 0..<h { for x in 0..<w {
            let i = (y * w + x) * 4
            texels[i] = Float16((at(x + 1, y) - at(x - 1, y)) * Float(perUnit) / 2)
            texels[i + 1] = Float16((at(x, y + 1) - at(x, y - 1)) * Float(perUnit) / 2)
            let r = 6
            let around = (at(x - r, y) + at(x + r, y) + at(x, y - r) + at(x, y + r) + at(x - r, y - r) + at(x + r, y + r) + at(x - r, y + r) + at(x + r, y - r)) / 8
            texels[i + 2] = Float16(around - at(x, y))
            texels[i + 3] = 1
        } }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: w, height: h, mipmapped: false)
        guard let texture = device.makeTexture(descriptor: descriptor) else { return shell }
        texels.withUnsafeBytes { texture.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: w * 8) }
        material.shaderModifiers = [.surface: """
        #pragma arguments
        texture2d<float> sculptMap;
        float sculptWidth;
        float sculptDepth;
        float sculptShade;
        #pragma body
        _surface.normal = normalize(_surface.normal + float3(_surface.position.x * 0.0042, _surface.position.y * 0.0042, 0.0));
        if (_surface.normal.z > 0.8) {
            constexpr sampler sculptSampler(coord::normalized, address::clamp_to_edge, filter::linear);
            float2 sculptAt = float2(_surface.position.x / sculptWidth + 0.5, 0.5 - _surface.position.y / 100.0);
            float4 sculpt = sculptMap.sample(sculptSampler, sculptAt);
            _surface.normal = normalize(_surface.normal + float3(-sculpt.x, sculpt.y, 0.0) * sculptDepth);
            _surface.diffuse.rgb *= clamp(1.0 - sculpt.z * sculptShade, 0.55, 1.12);
        }
        """]
        material.setValue(SCNMaterialProperty(contents: texture), forKey: "sculptMap")
        material.setValue(NSNumber(value: Float(width)), forKey: "sculptWidth")
        material.setValue(NSNumber(value: Float(knob("sculpt", 1))), forKey: "sculptDepth")
        material.setValue(NSNumber(value: Float(knob("sculptShade", 0.35))), forKey: "sculptShade")
        if let recipe = recipes[ObjectIdentifier(shell)] { recipes[ObjectIdentifier(material)] = recipe }
        return material
    }

    /// Whether a material came out of a mould: plastic, rubber or leatherette.
    static func isMoulded(_ m: SCNMaterial) -> Bool {
        guard let recipe = recipes[ObjectIdentifier(m)] else { return false }
        return ["glossy", "matte", "rubber", "leather", "paint"].contains { recipe.hasPrefix($0) }
    }

    /// The soft dark a raised part gathers round its foot, where it meets the body and the room's light
    /// cannot get in. `reach` is how far it spreads, in body units.
    static func seat(_ path: UIBezierPath, reach: CGFloat) -> SCNNode? {
        let scale: CGFloat = 5, box = path.bounds.insetBy(dx: -reach * 2, dy: -reach * 2)
        guard box.width > 0, box.height > 0, box.width * scale < 2000, box.height * scale < 2000 else { return nil }
        let size = CGSize(width: box.width * scale, height: box.height * scale)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = false
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            // Only the shadow is wanted, so the shape itself is drawn off the sheet and its shadow thrown back on.
            let away = size.width * 2
            cg.setShadow(offset: CGSize(width: away, height: 0), blur: reach * scale,
                         color: UIColor(white: 0, alpha: knob("seat", 0.7)).cgColor)
            cg.translateBy(x: -away - box.minX * scale, y: size.height + box.minY * scale)
            cg.scaleBy(x: scale, y: -scale)
            cg.addPath(path.cgPath)
            cg.setFillColor(UIColor.black.cgColor)
            cg.fillPath()
        }
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = image
        m.blendMode = .alpha
        m.writesToDepthBuffer = false
        let plane = SCNPlane(width: box.width, height: box.height)
        plane.materials = [m]
        let node = SCNNode(geometry: plane)
        node.castsShadow = false
        // Away from the lamp a little, which is up and to the left.
        node.position = SCNVector3(Float(box.midX + reach * 0.22), Float(box.midY - reach * 0.22), 0)
        return node
    }

    /// Turns the fan of light on a spun-metal material to a new angle, about the middle of the part.
    static func turnFan(_ m: SCNMaterial, to angle: Float) {
        var t = SCNMatrix4MakeTranslation(-0.5, -0.5, 0)
        t = SCNMatrix4Mult(t, SCNMatrix4MakeRotation(angle, 0, 0, 1))
        t = SCNMatrix4Mult(t, SCNMatrix4MakeTranslation(0.5, 0.5, 0))
        m.multiply.contentsTransform = t
    }

    /// Marks a material whose relief belongs to a part's face only, never its bevel or sides.
    static let faceOnly = "face-only"

    /// Bare metal controls. `spun` ones carry a lathe's faint rings; the others are satin.
    /// Every highlight on them comes from the one lamp and the room, never from a picture of a highlight.
    static func chrome(spun isSpun: Bool = true) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = isSpun ? turned : UIColor(white: 0.82, alpha: 1)
        m.diffuse.mipFilter = .linear
        m.metalness.contents = knob("metal", 0.85)
        // A slightly wider reflection keeps the moving light from bleaching the dial markings.
        m.roughness.contents = Surface.worn(isSpun ? 0.32 : 0.35, spread: 0.04)
        m.roughness.mipFilter = .linear
        // A very slight crown. With the softbox off to one side its reflection sits off-centre, toward the lamp.
        m.normal.contents = dome
        m.normal.intensity = knob("dome", 0.3)
        m.name = faceOnly
        m.shaderModifiers = perspective
        if isSpun {
            m.multiply.contents = fan
            m.multiply.wrapS = .clamp; m.multiply.wrapT = .clamp
            turnFan(m, to: 0.6)
        }
        return note(m, isSpun ? "spun" : "satin", UIColor(white: 0.8, alpha: 1))
    }

    /// A flat-topped part with a rounded-over front edge, standing on the body at z = 0.
    static func extruded(_ path: UIBezierPath, depth: CGFloat, chamfer: CGFloat, material: SCNMaterial, edge: SCNMaterial? = nil, simple: Bool = false) -> SCNNode {
        path.flatness = 0.02
        let shape = SCNShape(path: path, extrusionDepth: depth)
        // Machined metal, glass and card keep a small crisp bevel. Moulded plastic, rubber and leatherette are
        // rounded over generously, as anything that came out of a mould is.
        // Only plain discs and slabs: on a thin ring or a fine outline a wide round-over folds over itself.
        let moulded = simple && isMoulded(material)
        shape.chamferRadius = moulded && chamfer > 0.3 ? min(chamfer * knob("plush", 1.9), depth * 0.92, knob("round", 1.9))
                                                       : min(chamfer, depth * 0.9, knob("bevel", 0.55))
        shape.chamferMode = .front
        // A domed face's relief must not wrap onto the bevel and sides, where it shows as hatching.
        var rim = edge ?? material
        if edge == nil, material.name == faceOnly, let plain = material.copy() as? SCNMaterial {
            plain.normal.contents = nil
            plain.multiply.contents = UIColor.white
            plain.diffuse.contents = UIColor(white: 0.86, alpha: 1)
            rim = plain
        }
        shape.materials = [material, material, rim, rim, rim]
        let node = SCNNode(geometry: shape)
        node.position.z = Float(depth / 2)
        // Bare metal also answers to the light that swings with the phone; nothing else does.
        if isMetal(material) { node.categoryBitMask = 3 }
        return node
    }

    static func disc(radius: CGFloat, depth: CGFloat, chamfer: CGFloat, material: SCNMaterial, edge: SCNMaterial? = nil) -> SCNNode {
        extruded(UIBezierPath(ovalIn: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2)),
                 depth: depth, chamfer: chamfer, material: material, edge: edge, simple: true)
    }

    static func roundedRect(_ size: CGSize, corner: CGFloat, depth: CGFloat, chamfer: CGFloat, material: SCNMaterial, edge: SCNMaterial? = nil) -> SCNNode {
        extruded(UIBezierPath(roundedRect: CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height), cornerRadius: corner),
                 depth: depth, chamfer: chamfer, material: material, edge: edge, simple: true)
    }

    /// A disc with a toothed edge, for knurled dials.
    static func knurled(radius: CGFloat, teeth: Int, depth: CGFloat, material: SCNMaterial) -> SCNNode {
        let path = UIBezierPath()
        for index in 0..<(teeth * 2) {
            let a = CGFloat(index) / CGFloat(teeth * 2) * 2 * .pi
            let r = index.isMultiple(of: 2) ? radius : radius * 0.955
            let point = CGPoint(x: cos(a) * r, y: sin(a) * r)
            index == 0 ? path.move(to: point) : path.addLine(to: point)
        }
        path.close()
        return extruded(path, depth: depth, chamfer: 0.25, material: material)
    }

    /// A number that a debug launch argument of the same name can override (`-key 4000`), for tuning light by eye.
    static func knob(_ name: String, _ value: CGFloat) -> CGFloat {
        #if DEBUG
        if UserDefaults.standard.object(forKey: name) != nil { return UserDefaults.standard.double(forKey: name) }
        #endif
        return value
    }

    /// How much of each part's nominal recess margin is actually cut: a hairline.
    static let gap: CGFloat = 0.22

    /// A dark well for a part to sit in, so it reads as set into the body rather than stuck on it.
    static func well(_ path: UIBezierPath) -> SCNNode {
        let holder = SCNNode()
        // The far lip of the recess, the one that faces the lamp, catches a hairline of light.
        if let outline = path.copy() as? UIBezierPath {
            outline.apply(CGAffineTransform(translationX: 0.16, y: -0.16))
            let lip = extruded(outline, depth: 0.04, chamfer: 0, material: rimLight)
            lip.position.z = -0.03
            lip.castsShadow = false
            holder.addChildNode(lip)
        }
        let node = extruded(path, depth: 0.08, chamfer: 0, material: base(UIColor(white: 0.02, alpha: 1), metalness: 0, roughness: 0.9))
        node.castsShadow = false
        node.position.z = 0
        holder.addChildNode(node)
        return holder
    }

    /// A hairline of reflected light along an edge that faces the lamp.
    static let rimLight: SCNMaterial = {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = UIColor(white: 1, alpha: knob("rim", 0.22))
        m.blendMode = .alpha
        m.writesToDepthBuffer = false
        return m
    }()

    /// Camera, studio reflections and a soft key light for a body `width` units wide and 100 units tall.
    static func stage(_ scene: SCNScene) {
        scene.background.contents = UIColor.black
        scene.lightingEnvironment.contents = environment
        // Kept low: the reflected "room" is invented, and at full strength plastic and paint wore a moving glare.
        scene.lightingEnvironment.intensity = Studio.knob("env", 0.72)

        let camera = SCNCamera()
        camera.usesOrthographicProjection = true
        camera.orthographicScale = 50
        camera.zNear = 1; camera.zFar = 400
        // No film-style tone mapping: it turns pale pastels grey. Exposure is set by the lights instead.
        camera.wantsHDR = false
        // No screen-space ambient shading: at this scale it chewed every bevel into jagged steps. The lamp's own
        // shadows do the work.
        camera.screenSpaceAmbientOcclusionIntensity = Studio.knob("ssao", 0)
        camera.screenSpaceAmbientOcclusionRadius = 2.5
        camera.screenSpaceAmbientOcclusionBias = 0.03
        let eye = SCNNode()
        eye.name = "eye"
        eye.camera = camera
        eye.position = SCNVector3(0, 0, 200)
        scene.rootNode.addChildNode(eye)

        // One soft lamp, close, above and to the left: light is strongest near it and falls away across the
        // body, and shadows lengthen with distance from it, as under a real softbox. It never moves.
        let key = SCNLight()
        key.type = .spot
        key.intensity = Studio.knob("key", 330000)
        key.spotInnerAngle = 34
        key.spotOuterAngle = 44
        key.attenuationStartDistance = 120
        key.attenuationEndDistance = 1200
        key.attenuationFalloffExponent = 1.6
        key.castsShadow = true
        key.shadowRadius = Studio.knob("blur", 9)
        key.shadowBias = Studio.knob("bias", 5)
        key.shadowSampleCount = 24
        key.shadowColor = UIColor(white: 0, alpha: 0.6)
        key.shadowMapSize = CGSize(width: 2048, height: 2048)
        key.zNear = 20; key.zFar = 900
        let keyNode = SCNNode()
        keyNode.name = "key"
        keyNode.light = key
        let far = Float(Studio.knob("far", 3.2))
        keyNode.position = SCNVector3(-58 * far, 62 * far, 120 * far * Float(Studio.knob("rake", 0.55)))
        keyNode.look(at: SCNVector3(8, -10, 0))
        scene.rootNode.addChildNode(keyNode)

        // A second, shadowless light that swings with the phone. It lights bare metal only (category 2), so
        // chrome and brushed plates brighten and dim as they are turned in the hand while plastic, paint and
        // glass, which wore it as a wandering glare, never see it.
        let glint = SCNLight()
        glint.type = .directional
        glint.intensity = Studio.knob("glint", 68)
        glint.categoryBitMask = 2
        let glintNode = SCNNode()
        glintNode.name = "glint"
        glintNode.light = glint
        glintNode.eulerAngles = SCNVector3(-0.15, 0.25, 0)
        scene.rootNode.addChildNode(glintNode)

        // Soft fill from everywhere. It lifts paint and plastic, which scatter light, and leaves metal alone.
        let fill = SCNLight()
        fill.type = .ambient
        fill.intensity = Studio.knob("fill", 300)
        let fillNode = SCNNode()
        fillNode.light = fill
        scene.rootNode.addChildNode(fillNode)
    }
}
