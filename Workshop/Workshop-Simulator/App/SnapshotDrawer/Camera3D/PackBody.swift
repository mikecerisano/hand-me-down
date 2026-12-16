import CoreText
import SceneKit
import SwiftUI

extension UIColor {
    convenience init(packRGB rgb: Int) {
        self.init(red: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                  blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
}

private extension PackBodyDesign.Finish {
    @MainActor func material() -> SCNMaterial {
        let color = UIColor(packRGB: rgb)
        switch self {
        case .matte: return Studio.matte(color, roughness: 0.61)
        case .enamel: return Studio.glossy(color)
        case .brushed:
            let metal = SCNMaterial()
            metal.lightingModel = .physicallyBased
            metal.diffuse.contents = Surface.alloy(rgb)
            metal.diffuse.wrapS = .repeat
            metal.diffuse.wrapT = .repeat
            metal.diffuse.mipFilter = .linear
            metal.diffuse.maxAnisotropy = 4
            metal.metalness.contents = 0.58
            metal.roughness.contents = Surface.worn(0.49, spread: 0.06)
            metal.roughness.mipFilter = .linear
            metal.shaderModifiers = Studio.perspective
            return Studio.note(metal, "brushed", color)
        case .leather: return Studio.leather(color)
        case .rubber: return Studio.rubber(color)
        case .paper: return Studio.card(color)
        case .chrome: return Studio.chrome()
        case .glass: return Studio.gloss()
        }
    }

    /// SceneKit maps a whole tile to every face. Keep the grain the same
    /// physical size on a tall grip, a narrow rail and the full camera back.
    @MainActor func fitted(to size: CGSize, button: Bool = false) -> SCNMaterial {
        let face = material()
        func tile(_ property: SCNMaterialProperty, every units: CGFloat) {
            property.contentsTransform = SCNMatrix4MakeScale(Float(size.width / units), Float(size.height / units), 1)
        }
        switch self {
        case .brushed:
            tile(face.diffuse, every: 37)
            // A satin finish on broad, pale plates keeps the softbox from
            // bleaching the grain above the eyepiece.
            if size.width > 35 && (rgb >> 8) & 255 > 150 {
                face.roughness.contents = Surface.worn(0.59, spread: 0.05)
            }
        case .rubber: tile(face.normal, every: 20)
        case .leather:
            tile(face.normal, every: 23)
            face.normal.intensity = 0.74
        case .matte: tile(face.normal, every: 27)
        case .enamel: tile(face.normal, every: 17)
        case .paper:
            tile(face.normal, every: 14)
            tile(face.diffuse, every: 14)
        case .glass, .chrome: break
        }
        if button {
            // A moulded cap has a convex face as well as rounded edges.
            face.normal.contents = Studio.dome
            face.normal.contentsTransform = SCNMatrix4Identity
            face.normal.intensity = 0.85
            face.normal.wrapS = .clamp
            face.normal.wrapT = .clamp
            switch self {
            case .enamel:
                face.roughness.contents = 0.28
                face.clearCoatNormal.contents = Studio.dome
                face.clearCoatNormal.intensity = 0.85
            case .brushed: face.roughness.contents = 0.42
            default: break
            }
        }
        return face
    }
}

extension PackHardware.Legend {
    /// Keep the typeface and spacing of the printed legends. One compound
    /// outline per name lets the studio light catch its bevel in a single part.
    @MainActor func letterOutline() -> UIBezierPath {
        let font = CTFontCreateWithName(self.font as CFString, size, nil)
        let string = NSAttributedString(string: text, attributes: [.font: font, .kern: size * 0.03])
        let line = CTLineCreateWithAttributedString(string)
        let path = CGMutablePath()
        for run in CTLineGetGlyphRuns(line) as! [CTRun] {
            let count = CTRunGetGlyphCount(run)
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(), &glyphs)
            CTRunGetPositions(run, CFRange(), &positions)
            for (glyph, position) in zip(glyphs, positions) {
                guard let letter = CTFontCreatePathForGlyph(font, glyph, nil) else { continue }
                path.addPath(letter, transform: CGAffineTransform(translationX: position.x, y: position.y))
            }
        }
        let box = path.boundingBoxOfPath
        let scale = min(1, width / box.width)
        let result = UIBezierPath(cgPath: path)
        result.apply(CGAffineTransform(scaleX: scale, y: scale).translatedBy(x: -box.midX, y: -box.midY))
        return result
    }

    @MainActor fileprivate func badge(_ style: PackHardware.Lettering, lift: CGFloat) -> Part {
        let path = letterOutline()
        let face: SCNMaterial
        let depth: CGFloat
        switch style {
        case .metal:
            face = PackBodyDesign.Finish.brushed(color).fitted(to: path.bounds.size)
            face.metalness.contents = 0.74
            face.roughness.contents = 0.44
            depth = 0.65
        case .moulded:
            face = PackBodyDesign.Finish.enamel(color).fitted(to: path.bounds.size)
            depth = 0.52
        case .stamped:
            face = PackBodyDesign.Finish.matte(color).fitted(to: path.bounds.size)
            depth = 0.045
        }
        var part = Part(name: "", shape: .path(path), at: centre, depth: depth,
                        chamfer: min(depth * 0.55, size * 0.043), material: face, lift: lift)
        if style == .stamped {
            part.lit = true
        } else {
            part.fineRelief = true
        }
        return part
    }
}

extension PackHardware {
    @MainActor func build(hole: CGRect, wear: Int) -> (SCNMaterial, [Part]) {
        var finishes: [Finish: SCNMaterial] = [:]
        func stock(_ finish: Finish) -> SCNMaterial {
            if let material = finishes[finish] { return material }
            let material = finish.material()
            finishes[finish] = material
            return material
        }
        var parts = moulding()
        for piece in pieces {
            let frame = piece.frame, radius = frame.width / 2
            let centre = CGPoint(x: frame.midX, y: frame.midY)
            let shape: Part.Shape
            switch piece.shape {
            case .tape: shape = .path(Self.tornTape(frame.size))
            case .disc: shape = .disc(radius)
            case .gear(let teeth): shape = .knurled(radius, teeth: teeth)
            case .panel(let corner): shape = .rect(frame.size, corner: corner)
            case .hood(let wall, let corner):
                parts.append(.hood(round: frame, wall: wall, corner: corner, depth: piece.height,
                                   chamfer: piece.bevel, stock(piece.finish), lift: piece.lift))
                continue
            case .screw(let slot, let angle):
                parts += Part.screw(at: centre, radius: radius, angle: angle, lift: piece.lift, slotted: slot)
                continue
            }
            let button = piece.name == "shutter" || PackBodyDesign.Key(rawValue: piece.name) != nil
            let broad = max(frame.width, frame.height) > 24
            let face: SCNMaterial
            if piece.name == "flashSlot" {
                face = SCNMaterial()
                face.lightingModel = .constant
                face.diffuse.contents = Surface.flashSlot(size: frame.size, inset: PackBodyDesign.flashInset)
                face.diffuse.mipFilter = .linear
            } else if case .paper = piece.finish {
                face = piece.finish.fitted(to: frame.size)
            } else if case .gear = piece.shape, case .brushed = piece.finish {
                // Turned on a lathe, so the brushed pattern radiates from the axle.
                face = Studio.chrome()
                face.diffuse.contents = UIColor(packRGB: piece.finish.rgb)
                face.metalness.contents = 0.62
                face.roughness.contents = 0.4
            } else {
                face = button || broad ? piece.finish.fitted(to: frame.size, button: button) : stock(piece.finish)
            }
            if piece.name == "shutter" {
                if case .disc = piece.shape {
                    face.normal.contents = Surface.releaseCup
                    face.clearCoatNormal.contents = Surface.releaseCup
                }
                face.clearCoat.contents = 0.52
                face.clearCoatRoughness.contents = 0.18
                face.roughness.contents = Surface.worn(0.38, spread: 0.08)
            }
            var part = Part(name: piece.name, shape: shape, at: centre, depth: piece.height,
                            chamfer: piece.bevel, material: face, well: nil, lift: piece.lift)
            if button { part.edge = stock(piece.finish) }
            part.ridged = design.track != nil && piece.name == PackBodyDesign.Key.flash.rawValue
            parts.append(part)
            if wear >= 2, design.camera == .grindhouse || design.camera == .sitter,
               case .gear(let teeth) = piece.shape {
                let rub = Self.brassing(radius: radius, teeth: teeth, wear: wear, shutter: centre == s)
                parts.append(Part(name: "", shape: .path(rub), at: centre, depth: 0.025,
                                  chamfer: 0, material: stock(.brass), lift: piece.lift + piece.height))
            }
        }
        for mark in legends {
            guard let style = mark.lettering else { continue }
            // A logo sits on the uppermost plate beneath it, or on the shell itself.
            let surface = pieces.lazy.filter { $0.frame.contains(mark.centre) }
                .map { $0.lift + $0.height }.max() ?? 0
            parts.append(mark.badge(style, lift: surface))
        }
        let finder = Finder(hole: hole, window: design.eyeWindow)
        // The eyepiece faces the brightest corner of the softbox. A satin
        // surround keeps the optical window distinct as the phone tilts.
        let surround: Finish = design.eyeWindow ? .brushed(0x8B9094) : .black
        parts += Part.finder(finder, housing: surround.fitted(to: finder.housing.size), lift: 0.7)
        return (design.shell.fitted(to: CGSize(width: w, height: 100)), parts)
    }

    /// Only the high points of two thumb-sized patches lose their plating.
    /// Follow the actual knurl pitch and extend the same patches as the body ages.
    @MainActor private static func brassing(radius: CGFloat, teeth: Int, wear: Int, shutter: Bool) -> UIBezierPath {
        let path = UIBezierPath()
        func point(_ step: Int, _ r: CGFloat) -> CGPoint {
            let angle = CGFloat(step) * .pi / CGFloat(teeth)
            return CGPoint(x: cos(angle) * r, y: sin(angle) * r)
        }
        let contact = shutter ? teeth / 3 : teeth / 2
        for (start, length) in [(contact, wear + 2), (contact + teeth / 2 - 3, wear)] {
            let first = start * 2, last = (start + length) * 2
            path.move(to: point(first, radius * 0.954))
            for step in (first + 1)..<last {
                path.addLine(to: point(step, radius * (step.isMultiple(of: 2) ? 0.985 : 0.94)))
            }
            path.addLine(to: point(last, radius * 0.96))
            for step in ((first + 1)..<last).reversed() {
                let edge = CGFloat(903 + (step * 13 % 33)) / 1000
                path.addLine(to: point(step, radius * edge))
            }
            path.close()
        }
        return path
    }

    @MainActor private static func tornTape(_ size: CGSize) -> UIBezierPath {
        // Keep the long edges straight and let a few fibres stick out at each tear.
        let path = UIBezierPath()
        let ends: [(CGFloat, CGFloat)] = [
            (-0.5, 0.37), (-0.46, 0.16), (-0.49, 0.12), (-0.45, -0.17), (-0.46, -0.5),
            (0.5, -0.37), (0.46, -0.11), (0.5, -0.04), (0.45, 0.2), (0.47, 0.5)
        ]
        for (i, end) in ends.enumerated() {
            let point = CGPoint(x: end.0 * size.width, y: end.1 * size.height)
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.close()
        return path
    }

    /// Slopes are part of the shell. Keep the machined plates square and
    /// shape the moulded backs around the release, cartridge and thumb rest.
    @MainActor private func moulding() -> [Part] {
        switch design.camera {
        case .peel, .dreamscape, .attic:
            var forms: [Part] = [.pillow(width: w, height: 1.6, crown: 12)]
            if design.camera == .dreamscape {
                forms.append(.swell(CGRect(x: w - 34, y: 3, width: 28, height: 94),
                                    corner: 14, height: 1.5, spread: 5))
            } else {
                forms.append(.dish(at: s, radius: design.radius + 5.2, depth: 1.5, slope: 4))
            }
            if design.camera == .peel {
                forms.append(.swell(CGRect(x: b.midX - 36, y: -4, width: 72, height: 99),
                                    corner: 6.5, height: 2, spread: 6))
            }
            return forms
        case .blockbuster, .ember:
            return [.swell(CGRect(x: w - 37, y: 3, width: 33, height: 94),
                           corner: 5, height: 1.5, spread: 4)]
        case .spark:
            return [.mound(CGRect(x: w - 50, y: -6, width: 56, height: 112),
                           corner: 8, height: 1.8, crown: 10)]
        case .storybook, .midnight, .sitter, .grindhouse:
            return []
        }
    }

    func poses(flashOn: Bool, count: Int) -> [String: CGPoint] {
        var poses: [String: CGPoint] = [:]
        poses[PackBodyDesign.Key.flash.rawValue] = design.flashTab(on: flashOn)
        if let axle {
            let turn = CGFloat(count % 12) * .pi / 6
            poses["index"] = CGPoint(x: axle.centre.x + sin(turn) * axle.radius,
                                     y: axle.centre.y - cos(turn) * axle.radius)
        }
        return poses
    }
}

struct PackBody: View {
    let camera: PackCamera
    let model: CameraModel
    @State private var handle = BodyHandle()
    @Environment(\.bodyIsActive) private var active
    @Environment(\.flashIsOn) private var flashIsOn

    private func controls(_ plan: PackBodyDesign) -> [Control] {
        var controls: [Control] = [.shutter(part: "shutter", at: plan.shutter, radius: plan.radius, model: model)]
        for (key, rect) in zip(plan.keyNames, plan.keys) {
            controls.append(Control(key.label, part: key.rawValue, frame: rect, click: key != .flash) {
                switch key {
                case .flip: Task { await model.flipCamera() }
                case .play: Task { await model.reviewLast() }
                case .timer: Task { await model.selfTimer(seconds: 10) }
                case .flash: model.setPackFlash(!model.flashOn, for: camera)
                case .date: model.dateStampOn.toggle()
                }
            })
        }
        if let track = plan.track {
            let flash = PackBodyDesign.Key.flash
            var control = Control(flash.label, part: flash.rawValue, frame: track.insetBy(dx: -3, dy: -4), click: false) {
                model.setPackFlash(!model.flashOn, for: camera)
            }
            control.slider = Control.SlideSwitch(isOn: flashIsOn, travel: plan.flashTravel)
            controls.append(control)
        }
        return controls
    }

    var body: some View {
        BodyStage { ctx in
            let design = PackBodyDesign(camera, width: ctx.size.width / ctx.unit)
            assembly(PackHardware(design), ctx: ctx)
        }
    }

    private func assembly(_ hardware: PackHardware, ctx: BodyContext) -> some View {
        let plan = hardware.design, spec = camera.spec, u = ctx.unit
        let count = model.exposures(on: spec.id)
        let style = ScreenStyle(logo: spec.name, tagline: plan.plate, badge: spec.era, symbols: .fine)
        return Body3D(ctx: ctx, id: spec.id, title: spec.name, font: plan.face, handle: handle,
                      turnAround: { Task { await model.flipCamera() } }, build: { _, hole in
            hardware.build(hole: hole, wear: Wear.level(for: spec.id))
        }, controls: controls(plan), poses: hardware.poses(flashOn: flashIsOn, count: count),
                      flashPart: spec.hasFlash ? PackBodyDesign.Key.flash.rawValue : nil) {
            ForEach(hardware.legends.indices.filter { hardware.legends[$0].lettering == nil }, id: \.self) { index in
                let mark = hardware.legends[index]
                let color = Color(uiColor: UIColor(packRGB: mark.color))
                if mark.symbol {
                    Mark.symbol(mark.text, at: mark.centre, size: mark.size, u: u, color: color)
                } else {
                    Text(mark.text)
                        .font(.custom(mark.font, fixedSize: mark.size * u))
                        .tracking(0.03 * mark.size * u)
                        .lineLimit(1).minimumScaleFactor(0.48)
                        .foregroundStyle(color)
                        .frame(width: mark.width * u)
                        .position(x: mark.centre.x * u, y: mark.centre.y * u)
                }
            }
        } live: {
            ScreenAt(model: model, frame: plan.lcd, u: u, style: style, bare: camera != .spark)
            if let window = Finder(hole: ctx.hole.applying(.init(scaleX: 1 / u, y: 1 / u)), window: plan.eyeWindow).window {
                FinderPeek(model: model, frame: window, u: u)
            }
            readout(hardware, count: count, u: u)
            if flashIsOn && camera != .spark && active && model.status == .ready {
                // The bolt lives on the finder glass, outside the image pipeline.
                Mark.symbol("bolt.fill", at: CGPoint(x: plan.lcd.maxX - 4.6, y: plan.lcd.minY + 4.7),
                            size: 5, u: u, color: Color(red: 1, green: 0.86, blue: 0.32))
                    .shadow(color: .black, radius: u * 0.38, x: 0, y: u * 0.15)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
            if let index = plan.keyNames.firstIndex(of: .flash), flashIsOn {
                let key = plan.keys[index]
                Mark.backlitBolt(at: CGPoint(x: key.midX, y: key.midY), size: 4.65, u: u, on: true)
            }
        }
    }

    private func readout(_ hardware: PackHardware, count: Int, u: CGFloat) -> some View {
        let box = hardware.design.counter
        let recording = active && model.status == .recording
        let digits = box.width > 15 ? 3 : 2
        let number = String(format: "%0*d", digits, count % (digits == 3 ? 1000 : 100))
        return Text(recording ? "REC" : number)
            .font(.custom(camera == .storybook ? "Georgia-Bold" : PackHardware.mono, fixedSize: 4.1 * u))
            .tracking(0.26 * u).lineLimit(1).minimumScaleFactor(0.7)
            .foregroundStyle(recording ? Color.red : Color(uiColor: UIColor(packRGB: hardware.counterInk)))
            .frame(width: (box.width - 1) * u)
            .position(x: box.midX * u, y: box.midY * u)
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}
