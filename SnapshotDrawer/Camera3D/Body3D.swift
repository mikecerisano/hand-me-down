import SceneKit
import SwiftUI

/// One solid piece of a camera body, positioned in body units from the top-left corner.
@MainActor struct Part {
    enum Shape {
        case disc(CGFloat)
        case rect(CGSize, corner: CGFloat)
        case knurled(CGFloat, teeth: Int)
        /// A ridged wheel on an upright axle, mostly sunk into the body, so its edge shows through a slot
        /// and rolls sideways under the thumb. `length` is how tall the wheel is; `radius` its true radius.
        case roller(length: CGFloat, radius: CGFloat)
        case bump(CGFloat)
        /// Any outline, with points measured from the part's position (y up).
        case path(UIBezierPath)
    }

    var name: String
    var shape: Shape
    var at: CGPoint
    var depth: CGFloat = 1.4
    var chamfer: CGFloat = 0.5
    var material: SCNMaterial
    /// Margin of the dark recess the part sits in, or nil for none.
    var well: CGFloat?
    /// Height of the part's base above the body, for stacking one part on another.
    var lift: CGFloat = 0
    /// What shows on the part's cut edge, if different from its face: the pale core of card, the backing of leatherette.
    var edge: SCNMaterial?
    /// Raised ribs move with the thumb slider.
    var ridged = false
    /// Smaller reliefs such as cast letters need a tighter shadow than a knob.
    var fineRelief = false

    /// A screw: a small metal head with a dark slot, turned to `angle`.
    /// A screw head: cross-head, as moulded plastic cameras used, or `slotted` for older metal ones.
    static func screw(at: CGPoint, radius: CGFloat = 1.15, angle: CGFloat = 0.5, lift: CGFloat = 0, slotted: Bool = false) -> [Part] {
        var parts: [Part] = [.disc("", at: at, radius: radius, depth: 0.45, chamfer: 0.25, Studio.screwHead(), well: 0.25, lift: lift)]
        let reach = slotted ? 0.78 : 0.56, breadth = slotted ? 0.14 : 0.13
        for turn in (slotted ? [CGFloat(0)] : [CGFloat(0), CGFloat.pi / 2]) {
            let slot = UIBezierPath(roundedRect: CGRect(x: -radius * reach, y: -radius * breadth, width: radius * reach * 2, height: radius * breadth * 2), cornerRadius: 0.05)
            slot.apply(CGAffineTransform(rotationAngle: angle + turn))
            parts.append(Part(name: "", shape: .path(slot), at: at, depth: 0.03, chamfer: 0, material: Studio.matte(UIColor(white: 0.02, alpha: 1), roughness: 0.9), lift: lift + 0.45))
        }
        return parts
    }

    /// A seam between two mouldings: a fine dark groove from one point to another (straight, level or upright).
    static func seam(from a: CGPoint, to b: CGPoint, width: CGFloat = 0.28, lift: CGFloat = 0) -> Part {
        let frame = CGRect(x: min(a.x, b.x) - width / 2, y: min(a.y, b.y) - width / 2, width: abs(b.x - a.x) + width, height: abs(b.y - a.y) + width)
        var part = Part.rect("", frame, corner: width / 2, depth: 0.05, chamfer: 0, Studio.matte(UIColor(white: 0.0, alpha: 1), roughness: 0.95), well: nil, lift: lift)
        part.castsShadow = false
        part.lit = true
        return part
    }
    var castsShadow = true
    /// Set on a part that is no separate piece at all but a rise or a hollow in the body itself.
    var relief: Relief?

    /// A rise or hollow modelled into the body: a grip that swells under the hand, a dish a button sits in.
    /// The surface is level where the outline's distance is `from` and has reached `height` (negative for a
    /// hollow) where it is `to`. Distances are in body units from the outline, negative inside it.
    struct Relief {
        var frame: CGRect
        var corner: CGFloat
        var height: CGFloat
        var from: CGFloat
        var to: CGFloat
    }

    private static func modelled(_ relief: Relief) -> Part {
        var part = Part(name: "", shape: .bump(0), at: CGPoint(x: relief.frame.midX, y: relief.frame.midY), material: Studio.holeWall)
        part.relief = relief
        return part
    }

    /// The body rising to a plateau the shape of `frame`, starting from level ground `spread` outside it.
    static func swell(_ frame: CGRect, corner: CGFloat, height: CGFloat, spread: CGFloat) -> Part {
        modelled(Relief(frame: frame, corner: corner, height: height, from: spread, to: 0))
    }

    /// A rounded mound over `frame`: level at its outline, full height `crown` units inside it.
    static func mound(_ frame: CGRect, corner: CGFloat, height: CGFloat, crown: CGFloat) -> Part {
        modelled(Relief(frame: frame, corner: corner, height: height, from: 0, to: -crown))
    }

    /// The whole back crowned like a cushion, as a moulded shell is: level in the middle, falling away to its edges.
    static func pillow(width: CGFloat, height: CGFloat, crown: CGFloat) -> Part {
        mound(CGRect(x: 0, y: 0, width: width, height: 100), corner: 10, height: height, crown: crown)
    }

    /// A round hollow about a point.
    static func dish(at centre: CGPoint, radius: CGFloat, depth: CGFloat, slope: CGFloat) -> Part {
        dish(CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2), corner: radius, depth: depth, slope: slope)
    }

    /// A hollow the shape of `frame`: level at its outline, down to `depth` once `slope` units inside it.
    static func dish(_ frame: CGRect, corner: CGFloat, depth: CGFloat, slope: CGFloat) -> Part {
        modelled(Relief(frame: frame, corner: corner, height: -depth, from: 0, to: -slope))
    }

    /// True for an outline thick enough everywhere to take a moulding's generous round-over.
    var soft = false

    /// A hood standing up round a finder or a screen: a thick rounded wall with the glass down inside it.
    /// `frame` is the opening, in body units.
    static func hood(_ name: String = "", round frame: CGRect, wall: CGFloat, corner: CGFloat, depth: CGFloat, chamfer: CGFloat = 1.2,
                     _ material: SCNMaterial, lift: CGFloat = 0) -> Part {
        let outer = CGRect(x: -frame.width / 2 - wall, y: -frame.height / 2 - wall, width: frame.width + wall * 2, height: frame.height + wall * 2)
        let path = UIBezierPath(roundedRect: outer, cornerRadius: corner + wall)
        path.append(UIBezierPath(roundedRect: outer.insetBy(dx: wall, dy: wall), cornerRadius: corner).reversing())
        var part = Part(name: name, shape: .path(path), at: CGPoint(x: frame.midX, y: frame.midY), depth: depth, chamfer: chamfer, material: material, well: nil, lift: lift)
        part.soft = true
        return part
    }
    /// A groove whose lower edge catches the lamp: a bright hairline beside the dark one.
    var lit = false

    static func disc(_ name: String, at: CGPoint, radius: CGFloat, depth: CGFloat = 1.4, chamfer: CGFloat = 0.5,
                     _ material: SCNMaterial, well: CGFloat? = 0.5, lift: CGFloat = 0) -> Part {
        Part(name: name, shape: .disc(radius), at: at, depth: depth, chamfer: chamfer, material: material, well: well, lift: lift)
    }

    static func rect(_ name: String, _ frame: CGRect, corner: CGFloat, depth: CGFloat = 1.4, chamfer: CGFloat = 0.5,
                     _ material: SCNMaterial, well: CGFloat? = 0.5, lift: CGFloat = 0) -> Part {
        Part(name: name, shape: .rect(frame.size, corner: corner), at: CGPoint(x: frame.midX, y: frame.midY),
             depth: depth, chamfer: chamfer, material: material, well: well, lift: lift)
    }

    /// A part shaped like a pill or circle: a rounded rectangle whose ends are fully round.
    static func pill(_ name: String, _ frame: CGRect, depth: CGFloat = 1.4, chamfer: CGFloat = 0.5,
                     _ material: SCNMaterial, well: CGFloat? = 0.5, lift: CGFloat = 0) -> Part {
        rect(name, frame, corner: min(frame.width, frame.height) / 2, depth: depth, chamfer: chamfer, material, well: well, lift: lift)
    }

    /// The block round the phone's camera hole: a housing, black glass over the hole, and glass for the
    /// little viewfinder window if the camera has one.
    static func finder(_ finder: Finder, housing: SCNMaterial, depth: CGFloat = 1.8, lift: CGFloat = 0) -> [Part] {
        var parts: [Part] = [
            .rect("", finder.housing, corner: min(4.2, finder.housing.width / 2), depth: depth, chamfer: 0.9, housing, well: 0.5, lift: lift),
            .pill("", finder.hole, depth: 0.5, chamfer: 0.2, Studio.void(), well: nil, lift: lift + depth),
        ]
        if let window = finder.window {
            parts.append(.rect("", window, corner: 1.4, depth: 0.5, chamfer: 0.2, Studio.gloss(), well: nil, lift: lift + depth))
        }
        return parts
    }

    /// A round button made of a collar and a raised centre.
    static func shutter(at: CGPoint, radius: CGFloat, collar: SCNMaterial, button: SCNMaterial) -> [Part] {
        [.disc("shutter-collar", at: at, radius: radius, depth: 1.6, chamfer: 0.6, collar, well: 0.6),
         .disc("shutter", at: at, radius: radius * 0.72, depth: 2.6, chamfer: 0.8, button, well: nil)]
    }
}

/// A touch target laid invisibly over a part.
struct Control {
    enum Kind { case press, dial, wheel }

    struct SlideSwitch {
        let isOn: Bool
        let travel: CGFloat
        var position: CGFloat { isOn ? travel : -travel }

        func position(offset: CGFloat) -> CGFloat {
            min(travel, max(-travel, position + offset))
        }
    }

    var slider: SlideSwitch?
    var kind = Kind.press
    /// The part that sinks when this is pressed, or turns when it is dragged.
    var part: String?
    var label: String
    var accessibilityValue = ""
    var at: CGPoint
    var size: CGSize
    var click = true
    var action: () -> Void
    /// Called when the finger goes down (true) and comes up (false), for a control that cares how long it is held.
    var held: ((Bool) -> Void)?
    /// For a wheel: told how far it is being turned, and answers whether it will move. A locked wheel stays put.
    var turned: ((CGFloat) -> Bool)?
    /// What a wheel or dial does at each click, in place of the usual tap.
    var clicked: (() -> Void)?
    /// The camera whose video this control starts and stops, for anyone who cannot hold a button down.
    var films: CameraModel?
    /// The piece of a cross pad this is, or nil for a button that stands alone.
    var padArea: PadArea?
    /// Left out of VoiceOver because another control already does the same thing.
    var unspoken = false

    init(_ label: String, part: String? = nil, at: CGPoint, radius: CGFloat, click: Bool = true, action: @escaping () -> Void) {
        self.part = part; self.label = label; self.at = at
        self.size = CGSize(width: radius * 2, height: radius * 2); self.click = click; self.action = action
    }

    init(_ label: String, part: String? = nil, frame: CGRect, click: Bool = true, action: @escaping () -> Void) {
        self.part = part; self.label = label; self.at = CGPoint(x: frame.midX, y: frame.midY)
        self.size = frame.size; self.click = click; self.action = action
    }

    /// The shutter: a quick press takes a picture, holding it records a video until it is let go.
    @MainActor static func shutter(part: String, at: CGPoint, radius: CGFloat, model: CameraModel) -> Control {
        // A very quick tap can finish without ever reporting "down", so a tap on its own also takes a picture.
        var control = Control("Shutter", part: part, at: at, radius: radius, click: false) {
            guard model.takesShutterTap() else { return }
            Task {
                // A video started by name has no finger to lift: a plain press ends it.
                if model.status == .recording { await model.toggleRecording() } else { await model.shutter() }
            }
        }
        control.films = model
        let count = model.exposures(on: model.camera.id)
        control.accessibilityValue = count == 1 ? "1 photo taken" : "\(count) photos taken"
        control.held = { down in
            if down { model.shutterDown() } else { Task { await model.shutterUp() } }
        }
        return control
    }

    /// The flash switch of a body whose knob slides in a `track`. The knob follows the thumb, and which way it is pushed counts.
    @MainActor static func flashSlide(track: CGRect, touch: CGRect, model: CameraModel) -> Control {
        var control = Control("Flash", part: "knob", frame: touch, click: false) {
            model.flashOn.toggle()
            Feedback.button()
        }
        // The knob's middle stops this far short of either end of its track.
        control.slider = SlideSwitch(isOn: model.flashOn, travel: track.width / 2 - 3.4)
        return control
    }

    /// Makes this a zoom button: a tap is one step, and the lens keeps moving for as long as it is held.
    @MainActor func zooms(_ way: ZoomGlide.Way, _ model: CameraModel) -> Control {
        var control = self
        // The click belongs to the button going down, when the lens starts.
        control.click = false
        control.held = { down in
            if down {
                Feedback.button()
                model.zoomPressed(way)
            } else {
                model.zoomReleased()
            }
        }
        control.action = { if model.zoomTapped(way) { Feedback.button() } }
        return control
    }

    /// The same control, left out of VoiceOver.
    var silent: Control {
        var control = self
        control.unspoken = true
        return control
    }

    /// A dial that turns under a circling finger, clicking at each eighth of a turn.
    static func dial(_ label: String, part: String, at: CGPoint, radius: CGFloat) -> Control {
        var control = Control(label, part: part, at: at, radius: radius) { }
        control.kind = .dial
        return control
    }

    /// A roller that spins under a sideways thumb.
    static func wheel(_ label: String, part: String, frame: CGRect, turned: ((CGFloat) -> Bool)? = nil,
                      clicked: (() -> Void)? = nil) -> Control {
        var control = Control(label, part: part, frame: frame) { }
        control.kind = .wheel
        control.turned = turned
        control.clicked = clicked
        return control
    }
}

/// A cross pad is one piece of plastic under one thumb, so its arms share one square between them and never
/// overlap: the arm pressed is whichever way the touch lies from the middle.
struct CrossPad {
    enum Arm: CaseIterable { case up, right, down, left }

    var centre: CGPoint
    /// How far out from the middle a touch still counts.
    var reach: CGFloat
    /// The radius of the middle, which is a button of its own or does nothing.
    var middle: CGFloat

    func arm(_ arm: Arm, _ label: String, part: String, action: @escaping () -> Void) -> Control {
        let x = centre.x, y = centre.y
        let frame = switch arm {
        case .up: CGRect(x: x - reach, y: y - reach, width: reach * 2, height: reach)
        case .down: CGRect(x: x - reach, y: y, width: reach * 2, height: reach)
        case .left: CGRect(x: x - reach, y: y - reach, width: reach, height: reach * 2)
        case .right: CGRect(x: x, y: y - reach, width: reach, height: reach * 2)
        }
        var control = Control(label, part: part, frame: frame, action: action)
        control.padArea = PadArea(arm: arm, middle: middle / reach)
        return control
    }

    func centreButton(_ label: String, part: String, action: @escaping () -> Void) -> Control {
        var control = Control(label, part: part, at: centre, radius: middle, action: action)
        control.padArea = PadArea(arm: nil, middle: 1)
        return control
    }
}

/// Where one arm of a cross pad can be pressed: a quarter of the square, short of the middle. No arm is the middle itself.
struct PadArea: Shape {
    var arm: CrossPad.Arm?
    /// The radius of the middle as a share of the pad's reach.
    var middle: CGFloat

    func path(in rect: CGRect) -> Path {
        guard let arm else { return Path(ellipseIn: rect) }
        let tip: CGPoint, a: CGPoint, b: CGPoint, reach: CGFloat
        switch arm {
        case .up:
            tip = CGPoint(x: rect.midX, y: rect.maxY); reach = rect.height
            a = CGPoint(x: rect.minX, y: rect.minY); b = CGPoint(x: rect.maxX, y: rect.minY)
        case .down:
            tip = CGPoint(x: rect.midX, y: rect.minY); reach = rect.height
            a = CGPoint(x: rect.maxX, y: rect.maxY); b = CGPoint(x: rect.minX, y: rect.maxY)
        case .left:
            tip = CGPoint(x: rect.maxX, y: rect.midY); reach = rect.width
            a = CGPoint(x: rect.minX, y: rect.maxY); b = CGPoint(x: rect.minX, y: rect.minY)
        case .right:
            tip = CGPoint(x: rect.minX, y: rect.midY); reach = rect.width
            a = CGPoint(x: rect.maxX, y: rect.minY); b = CGPoint(x: rect.maxX, y: rect.maxY)
        }
        let quarter = Path { p in
            p.move(to: tip); p.addLine(to: a); p.addLine(to: b); p.closeSubpath()
        }
        let r = middle * reach
        return quarter.subtracting(Path(ellipseIn: CGRect(x: tip.x - r, y: tip.y - r, width: r * 2, height: r * 2)))
    }
}

extension CameraModel {
    /// What a double tap on the shutter does now, and where filming is found by anyone who cannot hold it down.
    var shutterHint: String {
        status == .recording ? "Stops the video" : "Takes a picture. To film, choose Start a video from the actions."
    }

    /// What VoiceOver reads after the name of each control, so a press can be heard to have done something.
    var spokenValues: [String: String] {
        let zoomed = zoom == 1 ? "Not zoomed" : String(format: "%.1f times", zoom)
        return [
            "Date stamp": dateStampOn ? "On" : "Off",
            "Framing lines": showsGrid ? "On" : "Off",
            "Screen readouts": showsReadouts ? "On" : "Off",
            "Self-timer": timerRemaining.map { $0 == 1 ? "1 second left" : "\($0) seconds left" } ?? "Off",
            "W": zoomed, "T": zoomed,
        ]
    }
}

extension EnvironmentValues {
    /// What each control of the camera in hand is set to, by the control's label.
    @Entry var controlValues: [String: String] = [:]
}

/// Holding a button down is not something VoiceOver can do: a video is started and stopped by name.
/// The words follow the camera, so they are right even after a call has cut the video short.
private struct FilmsByName: ViewModifier {
    let model: CameraModel?

    func body(content: Content) -> some View {
        content.accessibilityHint(model?.shutterHint ?? "").accessibilityActions {
            if let model {
                Button(model.status == .recording ? "Stop the video" : "Start a video") {
                    Task { await model.toggleRecording() }
                }
            }
        }
    }
}

/// Lets the camera-swap swipe tell that a finger was busy turning a dial.
@MainActor enum TurnGuard {
    static var lastTurn = Date.distantPast
    static var recentlyTurning: Bool { Date().timeIntervalSince(lastTurn) < 0.4 }

    /// Where the dials and wheels of the camera in hand are on screen. A drag that starts on one of them
    /// turns it and never slides the camera away, however far sideways it goes.
    static var zones: [String: CGRect] = [:]
    /// Where the buttons of the camera in hand are. A finger that comes down on or just beside a button was
    /// going for the button: if it slips sideways, the camera stays put.
    static var buttons: [CGRect] = []
    /// Where the camera's top-left corner is on the screen: the corner itself on a Duo, further in on a plain phone.
    static var origin = CGPoint.zero
    static func isOnAControl(_ point: CGPoint) -> Bool {
        // Everything here is measured from the camera screen's own corner, so it holds wherever the camera
        // sits on the screen and whichever way it is turned.
        zones.values.contains { $0.insetBy(dx: -18, dy: -18).contains(point) }
            || buttons.contains { $0.insetBy(dx: -16, dy: -16).contains(point) }
    }
}

/// Lettering and symbols baked into a texture that is lit with the body, with a slightly engraved edge.
@MainActor enum Decal {
    static func image(_ view: some View, size: CGSize) -> CGImage? {
        let renderer = ImageRenderer(content: ZStack(alignment: .topLeading) { view }.frame(width: size.width, height: size.height, alignment: .topLeading))
        renderer.scale = UITraitCollection.current.displayScale
        renderer.isOpaque = false
        return renderer.cgImage
    }

    /// A normal map that sinks the inked areas a little below the surface, so their edges catch the light.
    nonisolated static func engraving(of image: CGImage) -> CGImage? {
        let width = image.width / 2, height = image.height / 2
        guard width > 2, height > 2 else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var out = [UInt8](repeating: 255, count: width * height * 4)
        func ink(_ x: Int, _ y: Int) -> Double { Double(pixels[(min(max(y, 0), height - 1) * width + min(max(x, 0), width - 1)) * 4 + 3]) / 255 }
        for y in 0..<height { for x in 0..<width {
            // Ink is lower than bare surface, so the slope runs downhill into it.
            let nx = (ink(x + 1, y) - ink(x - 1, y)) * 1.6, ny = (ink(x, y - 1) - ink(x, y + 1)) * 1.6
            let length = (nx * nx + ny * ny + 1).squareRoot()
            let i = (y * width + x) * 4
            out[i] = UInt8((nx / length * 0.5 + 0.5) * 255)
            out[i + 1] = UInt8((ny / length * 0.5 + 0.5) * 255)
            out[i + 2] = UInt8((1 / length * 0.5 + 0.5) * 255)
        } }
        guard let provider = CGDataProvider(data: Data(out) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

/// A camera body as a lit 3D scene.
@MainActor final class BodyScene {
    let scene = SCNScene()
    private let width: CGFloat
    private var holders: [String: SCNNode] = [:]
    /// Everything that is the camera itself, as opposed to the studio around it. It leans with the phone.
    private let body = SCNNode()

    private var flashFace: SCNMaterial?

    init(width: CGFloat, shell: SCNMaterial, parts: [Part], flashPart: String? = nil, backlight: UIImage = Studio.backlight) {
        self.width = width
        Studio.stage(scene)
        scene.rootNode.addChildNode(body)
        // The shell: a slab well bigger than the screen. Its edges stay out of sight even when the body leans;
        // an edge swinging into view along the bottom of the screen looked like a glitch.
        // The shell is the size of the screen and rolls away at its edges, so the phone's own edge is the
        // camera's edge and light falls off round it. (It was once far bigger than the screen, when the body
        // leaned and an edge swinging into view looked like a glitch. The body no longer leans.)
        let slab = SCNBox(width: width, height: 100, length: 24, chamferRadius: 4.5)
        slab.chamferSegmentCount = 14
        // Rises and hollows are modelled into the shell's own surface.
        let reliefs = parts.compactMap(\.relief)
        slab.materials = [reliefs.isEmpty ? shell : Studio.sculpted(shell, width: width, reliefs)]
        let shellNode = SCNNode(geometry: slab)
        shellNode.position.z = -12
        if Studio.isMetal(shell) { shellNode.categoryBitMask = 3 }
        body.addChildNode(shellNode)
        for part in parts where part.relief == nil { add(part) }
        // The cap moves and depresses with its switch. Its bevel and the other keys keep their shared finish.
        if let flashPart, let cap = holders[flashPart]?.childNodes.first?.geometry,
           let face = cap.firstMaterial?.copy() as? SCNMaterial {
            face.emission.contents = backlight
            face.emission.intensity = 0
            cap.firstMaterial = face
            flashFace = face
        }
    }

    func lightFlash(_ on: Bool, animated: Bool = true) {
        guard let flashFace else { return }
        SCNTransaction.begin()
        SCNTransaction.animationDuration = animated ? 0.14 : 0
        flashFace.diffuse.intensity = on ? 0.12 : 1
        flashFace.emission.intensity = on ? 0.92 : 0
        SCNTransaction.commit()
    }

    private func point(_ p: CGPoint, z: CGFloat = 0) -> SCNVector3 {
        SCNVector3(Float(p.x - width / 2), Float(50 - p.y), Float(z))
    }

    private func add(_ part: Part) {
        let node: SCNNode
        var outline: UIBezierPath?
        var foot: UIBezierPath?
        switch part.shape {
        case .disc(let radius):
            foot = UIBezierPath(ovalIn: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2))
            node = Studio.disc(radius: radius, depth: part.depth, chamfer: part.chamfer, material: part.material, edge: part.edge)
            if let well = part.well.map({ $0 * Studio.gap }) { outline = UIBezierPath(ovalIn: CGRect(x: -radius - well, y: -radius - well, width: (radius + well) * 2, height: (radius + well) * 2)) }
        case .rect(let size, let corner):
            node = Studio.roundedRect(size, corner: corner, depth: part.depth, chamfer: part.chamfer, material: part.material, edge: part.edge)
            foot = UIBezierPath(roundedRect: CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height), cornerRadius: corner)
            if let well = part.well.map({ $0 * Studio.gap }) {
                outline = UIBezierPath(roundedRect: CGRect(x: -size.width / 2 - well, y: -size.height / 2 - well, width: size.width + well * 2, height: size.height + well * 2),
                                       cornerRadius: corner + well)
            }
        case .knurled(let radius, let teeth):
            node = Studio.knurled(radius: radius, teeth: teeth, depth: part.depth, material: part.material)
            foot = UIBezierPath(ovalIn: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2))
            if let well = part.well.map({ $0 * Studio.gap }) { outline = UIBezierPath(ovalIn: CGRect(x: -radius - well, y: -radius - well, width: (radius + well) * 2, height: (radius + well) * 2)) }
        case .roller(let length, let radius):
            // A gear profile extruded along its axle. The axle is stood upright, and the gear turns about it.
            let teeth = max(24, Int(radius * 5))
            let path = UIBezierPath()
            for index in 0..<(teeth * 2) {
                let a = CGFloat(index) / CGFloat(teeth * 2) * 2 * .pi, r = index.isMultiple(of: 2) ? radius : radius * 0.955
                let p = CGPoint(x: cos(a) * r, y: sin(a) * r)
                index == 0 ? path.move(to: p) : path.addLine(to: p)
            }
            path.close()
            let shape = SCNShape(path: path, extrusionDepth: length)
            shape.materials = [part.material]
            let gear = SCNNode(geometry: shape)
            gear.name = "gear"
            let axle = SCNNode()
            axle.eulerAngles.x = .pi / 2          // the extrusion direction (z) becomes upright (y)
            axle.addChildNode(gear)
            // Sunk so that only a shallow arc of the rim stands proud of the body.
            let sink = radius * 0.86
            axle.position.z = Float(-sink)
            node = axle
            let exposed = 2 * (radius * radius - sink * sink).squareRoot()
            outline = UIBezierPath(roundedRect: CGRect(x: -exposed / 2 - 0.4, y: -length / 2 - 0.4, width: exposed + 0.8, height: length + 0.8), cornerRadius: 0.8)
        case .path(let path):
            node = Studio.extruded(path, depth: part.depth, chamfer: part.chamfer, material: part.material, edge: part.edge, simple: part.soft)
            foot = path
        case .bump(let radius):
            // A hole drilled through the shell, for a speaker: dark inside, with the far lip catching the lamp.
            node = SCNNode()
            // The wall nearest the lamp is in shadow; the far wall is lit, and its rim catches a line of light.
            let lip = Studio.disc(radius: radius * 0.92, depth: 0.03, chamfer: 0, material: Studio.holeLip)
            lip.position = SCNVector3(0.1 * Float(radius), -0.1 * Float(radius), 0.015)
            lip.castsShadow = false
            let dark = Studio.disc(radius: radius * 0.8, depth: 0.04, chamfer: 0, material: Studio.holeWall)
            dark.castsShadow = false
            node.addChildNode(lip)
            node.addChildNode(dark)
        }
        if part.ridged, case .rect(let size, _) = part.shape {
            for offset in [-1, 0, 1] {
                let rib = Studio.roundedRect(CGSize(width: 0.52, height: size.height * 0.6),
                                             corner: 0.25, depth: 0.42, chamfer: 0.19, material: part.material)
                rib.position.x = Float(offset) * 1.22
                rib.position.z += Float(part.depth / 2)
                node.addChildNode(rib)
            }
        }
        if !part.castsShadow { node.castsShadow = false }
        if part.lit, let geometry = node.geometry?.copy() as? SCNGeometry {
            geometry.materials = [Studio.rimLight]
            let lip = SCNNode(geometry: geometry)
            lip.position = SCNVector3(0.2, -0.2, -0.01)
            lip.castsShadow = false
            node.addChildNode(lip)
        }
        let holder = SCNNode()
        holder.position = point(part.at, z: part.lift)
        holder.addChildNode(node)
        body.addChildNode(holder)
        if !part.name.isEmpty { holders[part.name] = holder }
        // Anything that stands up off the body gathers a soft dark round its foot.
        if part.castsShadow, let foot, part.depth >= 0.8 || part.fineRelief {
            let reach = part.fineRelief ? part.depth * 1.1
                : min(Studio.knob("reachMax", 6), max(2.4, part.depth * Studio.knob("reach", 2.2)))
            if let seat = Studio.seat(foot, reach: reach) {
                if part.fineRelief {
                    // Follow the fixed key light. The shadow map misses relief this shallow.
                    seat.position.x += Float(part.depth * 0.6)
                    seat.position.y -= Float(part.depth * 0.8)
                }
                seat.position.z = 0.11
                holder.addChildNode(seat)
            }
        }
        if let outline {
            // A hairline gap, not an outline: a wide black ring round every part is what a drawing has.
            let well = Studio.well(outline)
            well.position = SCNVector3(holder.position.x, holder.position.y, Float(part.lift) + 0.04)
            body.addChildNode(well)
        }
    }

    private var decal: SCNMaterial?

    /// Lays the printed lettering over the body as a lit surface.
    func print(_ image: CGImage) {
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        material.diffuse.contents = image
        material.metalness.contents = 0.0
        material.roughness.contents = 0.42
        material.writesToDepthBuffer = false
        material.readsFromDepthBuffer = false
        let plane = SCNPlane(width: width, height: 100)
        plane.materials = [material]
        let node = SCNNode(geometry: plane)
        // It ignores depth and draws last, so print on buttons shows, while sitting low enough
        // that it stays put on the surface when the body leans.
        node.position.z = 1.2
        node.castsShadow = false
        node.renderingOrder = 100
        body.addChildNode(node)
        decal = material
    }

    func engrave(_ normals: CGImage) {
        decal?.normal.contents = normals
        decal?.normal.intensity = 1.0
    }

    /// Sinks or releases a part, as a finger would.
    func press(_ name: String, down: Bool) {
        guard let holder = holders[name] else { return }
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0.06
        holder.childNodes.first?.position.z += down ? -0.7 : 0.7
        SCNTransaction.commit()
    }

    /// Slides a part to a new place, for switches.
    func move(_ name: String, to p: CGPoint, animated: Bool = true) {
        guard let holder = holders[name] else { return }
        SCNTransaction.begin()
        SCNTransaction.animationDuration = animated && !UIAccessibility.isReduceMotionEnabled ? 0.12 : 0
        let target = point(p, z: CGFloat(holder.position.z))
        holder.position = target
        SCNTransaction.commit()
    }

    /// Turns a dial about the axis pointing out of the body, or rolls a wheel about its own upright axle.
    func turn(_ name: String, by angle: CGFloat, roller: Bool = false, animated: Bool = true) {
        guard let node = holders[name]?.childNodes.first else { return }
        SCNTransaction.begin()
        SCNTransaction.animationDuration = animated ? 0.15 : 0
        if roller {
            // Dragging right carries the wheel's near edge to the right.
            node.childNode(withName: "gear", recursively: false)?.eulerAngles.z -= Float(angle)
        } else {
            node.eulerAngles.z -= Float(angle)
        }
        SCNTransaction.commit()
    }

    /// Leans the camera and swings the studio around it as the phone is tilted (each lean from -1 to 1),
    /// so reflections sweep across the metal and the raised parts shift against the body.
    func tilt(x: Double, y: Double) {
        // The body itself stays square to the screen. Leaning it, even slightly, resampled every fine texture
        // and shadow each frame, and they crawled across the camera as moving pinstripes. Only the light moves.
        // The main light stays put too. It is the one that casts shadows, and swinging it made every shadow
        // edge and every fine surface pattern shimmer and crawl. Only the soft, shadowless lights move.
        scene.rootNode.childNode(withName: "glint", recursively: false)?.eulerAngles = SCNVector3(Float(-0.15 + y * 0.6), Float(0.25 + x * 0.8), 0)
        // And the fan of light on every turned dial and button swings round with it.
        if spun == nil {
            var found: [SCNMaterial] = []
            body.enumerateHierarchy { node, _ in
                for material in node.geometry?.materials ?? [] where material.multiply.contents is UIImage && !found.contains(where: { $0 === material }) {
                    found.append(material)
                }
            }
            spun = found
        }
        for (index, material) in (spun ?? []).enumerated() {
            // Each part was turned separately, so no two sit at quite the same angle.
            Studio.turnFan(material, to: Float(0.6 + Double(index) * 0.5 + x * 1.5 + y * 0.9))
        }
    }
    private var spun: [SCNMaterial]?
}

/// The first word in a body key is the camera ID. New geometry or wear replaces
/// the previous version. Only a handful of bodies around the current one stay hot.
struct RecentBodies<Value> {
    private let limit: Int
    private var entries: [(key: String, value: Value)] = []

    init(limit: Int) { self.limit = max(1, limit) }

    subscript(key: String) -> Value? {
        mutating get {
            guard let index = entries.firstIndex(where: { $0.key == key }) else { return nil }
            let hit = entries.remove(at: index)
            entries.append(hit)
            return hit.value
        }
        set {
            let camera = key.prefix { $0 != " " }
            entries.removeAll { $0.key.prefix { $0 != " " } == camera }
            guard let newValue else { return }
            entries.append((key, newValue))
            if entries.count > limit { entries.removeFirst() }
        }
    }

    mutating func removeAll() { entries.removeAll() }
}

/// Still pictures of the built bodies. A swipe slides these instead of the live 3D views and video feed,
/// which cannot be kept in step with each other while they move.
@MainActor enum BodyStills {
    private static var views: [String: () -> SCNView?] = [:]
    private static var stills = RecentBodies<UIImage>(limit: 3)

    static func releaseMemory() { stills.removeAll() }

    static func register(_ view: SCNView, for id: String) {
        views[id] = { [weak view] in view }
    }

    /// Takes a fresh picture of a body as it looks right now.
    @discardableResult static func capture(_ id: String) -> UIImage? {
        guard let view = views[id]?(), view.bounds.width > 10, view.window != nil else { return stills[id] }
        let image = view.snapshot()
        stills[id] = image
        return image
    }

    static func still(for id: String) -> UIImage? { stills[id] ?? capture(id) }

    /// A small, light picture of a body as it looks now, for handing to the lock-screen camera.
    static func small(_ id: String?) -> Data? {
        guard let id, let image = capture(id), image.size.width > image.size.height else { return nil }
        let size = CGSize(width: 560, height: 560 * image.size.height / image.size.width)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
            .jpegData(compressionQuality: 0.45)
    }

    /// The picture already taken, if there is one. Never draws: safe to call as a swipe begins.
    static func kept(_ id: String) -> UIImage? { stills[id] }

    /// Throws away a picture of a body that has been rebuilt for a different shape.
    static func forget(_ id: String) { stills[id] = nil }

    private static var scenes: [String: () -> BodyScene?] = [:]

    /// Whether a body on screen has been drawn at its present size and shape.
    static func hasDrawn(_ id: String) -> Bool {
        guard let view = views[id]?() as? SceneLayer.StageView, view.window != nil else { return false }
        return view.hasDrawn
    }

    static func note(_ scene: BodyScene, for id: String) {
        scenes[id] = { [weak scene] in scene }
    }

    /// A picture of a waiting body leaning exactly as the camera in hand leans now. A waiting body does not
    /// follow the phone, so an old picture of it would show a different lean and light from the body that
    /// replaces the picture when the swipe ends, and the camera would visibly change shape.
    @discardableResult static func matched(_ id: String) -> UIImage? {
        // A cached image alone doesn't mean the live camera underneath it is ready to take over.
        guard let scene = scenes[id]?(), let view = views[id]?(), view.scene === scene.scene,
              view.window != nil, view.bounds.width > 10, view.bounds.height > 10 else { return nil }
        let lean = Tilt.shared.current
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        scene.tilt(x: lean.x, y: lean.y)
        SCNTransaction.commit()
        SCNTransaction.flush()
        return capture(id)
    }
}

/// One bag thumbnail owns this intermediate image until it has composited
/// the lettering, finder and glass. Other thumbnails never wait on it.
@MainActor @Observable final class BodyFreezer {
    private(set) var readyKey: String?
    private var image: UIImage?
    @ObservationIgnored weak var view: SCNView?

    func still(for key: String) -> UIImage? { readyKey == key ? image : nil }

    /// Takes the still once the body is on screen and drawn. Returns whether it could.
    func freeze(_ key: String, scene: SCNScene) -> Bool {
        guard let view, view.scene === scene, view.bounds.width > 10, view.window != nil else { return false }
        image = view.snapshot()
        readyKey = key
        return true
    }
}

extension EnvironmentValues {
    @Entry var bodyFreezer: BodyFreezer? = nil
}

/// Told by a frozen body that it drew from its still, so whoever is making a picture of it knows the picture is whole.
final class BagPictureProbe { var found = false }

extension EnvironmentValues {
    @Entry var bagPictureProbe: BagPictureProbe? = nil
}

private struct SceneLayer: UIViewRepresentable {
    let scene: SCNScene
    let id: String
    @Environment(\.bodyFreezer) private var freezer
    @Environment(\.bodyOnShow) private var onShow

    /// A scene view that redraws when its size changes. It otherwise draws only when the scene changes, and
    /// after the phone was opened and closed it kept showing its last frame stretched to the new shape.
    final class StageView: SCNView, SCNSceneRendererDelegate {
        private var drawnSize = CGSize.zero
        /// False until SceneKit has drawn the scene as it now is. The camera screen lifts its curtain on this.
        private(set) var hasDrawn = false

        func awaitDrawing() {
            hasDrawn = false
            delegate = self
        }

        /// Called on SceneKit's own thread, for every frame while anyone is listening: once is enough.
        nonisolated func renderer(_ renderer: any SCNSceneRenderer, didRenderScene scene: SCNScene, atTime time: TimeInterval) {
            Task { @MainActor in
                self.hasDrawn = true
                self.delegate = nil
            }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard bounds.size != drawnSize else { return }
            drawnSize = bounds.size
            awaitDrawing()
            setNeedsDisplay()
            // Nudging the scene makes SceneKit render a fresh frame at the new size.
            let root = scene?.rootNode
            root?.opacity = 0.999
            root?.opacity = 1
        }
    }

    func makeUIView(context: Context) -> SCNView {
        let view = StageView()
        view.scene = scene
        view.backgroundColor = .black
        view.antialiasingMode = .multisampling4X
        view.isUserInteractionEnabled = false
        view.preferredFramesPerSecond = 60
        #if DEBUG
        // `-stats YES` shows frame rate and draw counts, for judging cost on a real phone.
        view.showsStatistics = UserDefaults.standard.bool(forKey: "stats")
        #endif
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        if view.scene !== scene {
            view.scene = scene
            (view as? StageView)?.awaitDrawing()
        }
        if let freezer { freezer.view = view }
        else if !onShow { BodyStills.register(view, for: id) }
    }
}

/// Handle a body uses to move its own parts (turn a dial, spin a wheel).
@MainActor final class BodyHandle {
    fileprivate(set) var scene: BodyScene?
    func turn(_ name: String, by angle: CGFloat, roller: Bool = false) { scene?.turn(name, by: angle, roller: roller) }
}

/// Built bodies, kept so that coming back to a camera (or sliding a neighbour in) does not rebuild it.
@MainActor enum BodySceneCache {
    // The three visible or waiting bodies, plus room to reverse a swipe.
    private static var scenes = RecentBodies<BodyScene>(limit: 5)
    static func scene(for key: String) -> BodyScene? { scenes[key] }
    static func keep(_ scene: BodyScene, for key: String) { scenes[key] = scene }

    static func releaseMemory() {
        scenes.removeAll()
        BodyStills.releaseMemory()
    }
}

/// A 3D-rendered body. Lettering is baked into the lit scene; the live screen and anything that changes
/// from moment to moment is laid over it, along with invisible touch targets.
struct Body3D<Print: View, Live: View>: View {
    let ctx: BodyContext
    /// Changes when the body must be rebuilt.
    let id: String
    /// The camera's name, announced to assistive technology independently of the visible lettering.
    let title: String
    /// The PostScript name of this maker's typeface.
    var font: String?
    let handle: BodyHandle
    /// Turns the camera round to face whoever is holding it. Offered on every body the same way, by tapping
    /// the lens, because almost no real camera had a button for it.
    var turnAround: (() -> Void)?
    /// Builds the shell material and parts for a body `width` units wide with the camera hole at `hole` (both in body units).
    let build: @MainActor (_ width: CGFloat, _ hole: CGRect) -> (shell: SCNMaterial, parts: [Part])
    let controls: [Control]
    /// Where movable parts currently are, in body units.
    var poses: [String: CGPoint] = [:]
    /// The sliding cap or dedicated key that lights up when flash is enabled.
    var flashPart: String? = nil
    var backlight: UIImage = Studio.backlight
    /// Lettering and symbols that never change: baked into the lit surface.
    @ViewBuilder var print: () -> Print
    /// The screen and anything else that changes while the camera is in use.
    @ViewBuilder var live: () -> Live
    @State private var stage: BodyScene?
    @State private var tiltToken: UUID?
    @Environment(\.bodyIsActive) private var isActive
    @Environment(\.flashIsOn) private var flashIsOn
    @Environment(\.controlValues) private var controlValues
    @Environment(\.bodyFreezer) private var freezer
    @Environment(\.bodyOnShow) private var onShow
    @Environment(\.bagPictureProbe) private var probe

    var body: some View {
        let u = ctx.unit
        let width = ctx.size.width / u
        let hole = ctx.hole.applying(CGAffineTransform(scaleX: 1 / u, y: 1 / u))
        let still = freezer?.still(for: key(width: width, hole: hole))
        ZStack(alignment: .topLeading) {
            if let still {
                let _ = probe?.found = true
                Image(uiImage: still).resizable().ignoresSafeArea()
            } else if let stage {
                SceneLayer(scene: stage.scene, id: id).ignoresSafeArea()
            }
            if stage != nil || still != nil { Finish().ignoresSafeArea() }
            live().environment(\.bodyFont, font)
            // Only the camera in hand has controls. Neighbours waiting off screen are pictures of cameras, nothing more.
            if isActive {
                Text(title).opacity(0.001).frame(width: 1, height: 1).accessibilityLabel(title)
                ForEach(Array(controls.enumerated()), id: \.offset) { _, control in
                    target(control, u: u)
                }
                if let turnAround {
                    target(Control("Turn camera around", frame: hole.insetBy(dx: -2, dy: -2), action: turnAround), u: u)
                }
            }
        }
        // Built for the screen's current shape (once: bodies are kept), and rebuilt if that changes.
        .task(id: key(width: width, hole: hole)) {
            let key = key(width: width, hole: hole)
            if let freezer {
                await freeze(key, into: freezer, width: width, hole: hole)
                return
            }
            let scene: BodyScene
            if !onShow, let kept = BodySceneCache.scene(for: key) {
                scene = kept
            } else {
                let made = build(width, hole)
                scene = BodyScene(width: width, shell: made.shell, parts: made.parts, flashPart: flashPart, backlight: backlight)
                // Ink spreads a hair on plastic and metal: never the knife edge a screen can draw.
                let lettering = Decal.image(ZStack(alignment: .topLeading) {
                    print()
                    Scuffs(camera: id, level: Wear.level(for: id), size: ctx.size)
                }.environment(\.bodyFont, font).blur(radius: 0.35), size: ctx.size)
                #if DEBUG
                BodyExport.write(id: id, width: width, hole: hole, shell: made.shell, parts: made.parts, lettering: lettering,
                                 movable: Array(poses.keys), points: ctx.size)
                #endif
                if let lettering {
                    scene.print(lettering)
                    Task.detached(priority: .utility) {
                        guard let normals = Decal.engraving(of: lettering) else { return }
                        await MainActor.run { scene.engrave(normals) }
                    }
                }
                if !onShow {
                    BodySceneCache.keep(scene, for: key)
                    BodyStills.forget(id)
                }
            }
            for (name, place) in poses { scene.move(name, to: place, animated: false) }
            scene.lightFlash(flashIsOn, animated: false)
            stage = scene
            handle.scene = scene
            follow(isActive || onShow)
            guard !onShow else { return }
            BodyStills.note(scene, for: id)
            #if DEBUG
            // `-tilt "0.6,0.3"` holds the light at a fixed lean, for checking reflections without a real phone.
            if let fixed = UserDefaults.standard.string(forKey: "tilt")?.split(separator: ",").compactMap({ Double($0) }), fixed.count == 2 {
                scene.tilt(x: fixed[0], y: fixed[1])
            }
            #endif
            // A fast swipe or resize can retire this view before it has drawn. Taking its picture holds up the
            // finder, so that waits until nothing is being taken. A swipe that comes first takes its own.
            repeat {
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            } while modelInUse?.handsFull == true
            BodyStills.capture(id)
        }
        .onChange(of: isActive) { _, active in follow(active) }
        // The camera fills the screen from its top-left corner, so its own measurements are the screen's.
        .task(id: "\(isActive) \(Int(u * 100)) \(controls.count)") {
            guard isActive else { return }
            TurnGuard.buttons = controls.filter { $0.kind == .press }.map {
                CGRect(x: ($0.at.x - $0.size.width / 2) * u, y: ($0.at.y - $0.size.height / 2) * u, width: $0.size.width * u, height: $0.size.height * u)
            }
        }
        .onChange(of: flashIsOn) { _, on in
            guard !onShow, flashPart != nil else { return }
            stage?.lightFlash(on)
            BodyStills.forget(id)
        }
        .onChange(of: poses) { _, new in
            guard !onShow else { return }
            BodyStills.forget(id)
            for (name, place) in new { stage?.move(name, to: place) }
        }
        .onDisappear {
            if let tiltToken { Tilt.shared.stopListening(tiltToken) }
            tiltToken = nil
        }
    }

    /// The camera at work behind this body, known by its shutter. Bodies with none are only for show.
    private var modelInUse: CameraModel? { controls.lazy.compactMap(\.films).first }

    /// Builds the body only long enough to take its picture. Nothing the camera in hand uses is touched.
    private func freeze(_ key: String, into freezer: BodyFreezer, width: CGFloat, hole: CGRect) async {
        guard !Task.isCancelled, freezer.still(for: key) == nil else { return }
        let made = build(width, hole)
        let scene = BodyScene(width: width, shell: made.shell, parts: made.parts)
        let lettering = Decal.image(ZStack(alignment: .topLeading) {
            print()
            Scuffs(camera: id, level: Wear.level(for: id), size: ctx.size)
        }.environment(\.bodyFont, font).blur(radius: 0.35), size: ctx.size)
        if let lettering {
            scene.print(lettering)
            // Waited for here, so the still has the lettering pressed into it.
            if let normals = await Task.detached(priority: .userInitiated, operation: { Decal.engraving(of: lettering) }).value {
                guard !Task.isCancelled else { return }
                scene.engrave(normals)
            }
        }
        guard !Task.isCancelled else { return }
        for (name, place) in poses { scene.move(name, to: place, animated: false) }
        stage = scene
        // Once it has had a moment to draw. Tried again if the view was not yet on screen.
        for _ in 0..<8 {
            try? await Task.sleep(for: .milliseconds(450))
            if Task.isCancelled { return }
            if freezer.freeze(key, scene: scene.scene) {
                stage = nil
                return
            }
        }
        // If the grid scrolled off screen before the snapshot, leave the
        // actual body visible until another appearance can take its picture.
    }

    private func key(width: CGFloat, hole: CGRect) -> String {
        // A camera that has reached its next stage of wear is built again with the new scuffs on it.
        "\(id) \(Int(width)) \(Int(hole.midX)) \(Int(hole.midY)) \(Int(hole.width)) \(Int(hole.height)) w\(Wear.level(for: id))"
    }

    /// Only the camera in hand follows the phone's motion; neighbours waiting off screen stay still and cost nothing.
    private func follow(_ active: Bool) {
        if let tiltToken { Tilt.shared.stopListening(tiltToken) }
        tiltToken = nil
        guard active, let scene = stage else { return }
        tiltToken = Tilt.shared.listen { [weak scene] x, y in scene?.tilt(x: x, y: y) }
    }

    @ViewBuilder private func target(_ control: Control, u: CGFloat) -> some View {
        // The touch is never smaller than a fingertip, however small the button is drawn. The arms of a
        // cross pad already divide a fingertip's worth between them, and must not grow over each other.
        let least: CGFloat = control.kind == .press && control.padArea == nil ? 44 : 0
        let frame = CGSize(width: max(least, control.size.width * u), height: max(least, control.size.height * u))
        if let slider = control.slider, let part = control.part {
            ThumbSwitch(control: control, slider: slider, unit: u) { offset, animated in
                let x = control.at.x + offset
                stage?.move(part, to: CGPoint(x: x, y: control.at.y), animated: animated)
            }
            .frame(width: frame.width, height: frame.height)
            .position(x: control.at.x * u, y: control.at.y * u)
        } else if control.kind == .press {
            Button {
                if control.click { Feedback.button() }
                control.action()
            } label: {
                Color.clear.contentShape(control.padArea.map { AnyShape($0) } ?? AnyShape(Rectangle()))
            }
            .buttonStyle(PressReporting { down in
                if let part = control.part { stage?.press(part, down: down) }
                control.held?(down)
            })
            .frame(width: frame.width, height: frame.height)
            .position(x: control.at.x * u, y: control.at.y * u)
            .accessibilityIdentifier(control.label)
            .accessibilityValue(control.label == "Flash" ? (flashIsOn ? "On" : "Off") : controlValues[control.label] ?? control.accessibilityValue)
            .accessibilityLabel(control.label == "W" ? "Zoom out" : control.label == "T" ? "Zoom in" : control.label)
            .modifier(FilmsByName(model: control.films))
            .accessibilityHidden(control.unspoken)
        } else {
            Turner(control: control, size: frame) { angle in
                if let part = control.part { stage?.turn(part, by: angle, roller: control.kind == .wheel, animated: false) }
            }
            .position(x: control.at.x * u, y: control.at.y * u)
        }
    }
}

/// The tab follows the thumb. Only releasing past halfway flips the switch.
private struct ThumbSwitch: View {
    let control: Control
    let slider: Control.SlideSwitch
    let unit: CGFloat
    let move: (CGFloat, Bool) -> Void
    @GestureState private var translation: CGFloat?

    var body: some View {
        Color.clear.contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 5).exclusively(before: TapGesture())
                .updating($translation) { event, offset, _ in
                    if case .first(let drag) = event { offset = drag.translation.width }
                }
                .onEnded { event in
                    switch event {
                    case .first(let drag):
                        guard abs(drag.translation.width) >= 5 else { return }
                        let stop = slider.position(offset: drag.translation.width / unit)
                        if (stop > 0) != slider.isOn { control.action() }
                    case .second: control.action()
                    }
                })
            .onChange(of: translation) { _, distance in
                if let distance {
                    move(slider.position(offset: distance / unit), false)
                } else {
                    move(slider.position, true)
                }
            }
            .onDisappear { if translation != nil { move(slider.position, false) } }
            .accessibilityElement()
            .accessibilityIdentifier(control.label)
            .accessibilityLabel(control.label)
            .accessibilityValue(slider.isOn ? "On" : "Off")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { control.action() }
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: if !slider.isOn { control.action() }
                case .decrement: if slider.isOn { control.action() }
                @unknown default: break
                }
            }
    }
}

/// Turns a dial or roller under the finger, clicking as it goes.
private struct Turner: View {
    let control: Control
    let size: CGSize
    let turn: (CGFloat) -> Void
    @State private var last: CGFloat?
    @State private var sinceClick: CGFloat = 0

    var body: some View {
        Color.clear
            .contentShape(Rectangle())
            .frame(width: size.width, height: size.height)
            .gesture(DragGesture(minimumDistance: 2)
                .onChanged { drag in
                    TurnGuard.lastTurn = Date()
                    let now: CGFloat
                    if control.kind == .dial {
                        now = atan2(drag.location.y - size.height / 2, drag.location.x - size.width / 2)
                    } else {
                        // A wheel's rim moves with the finger: angle is distance over the wheel's radius.
                        now = drag.location.x / max(1, size.width * 0.8)
                    }
                    defer { last = now }
                    guard let last else { return }
                    var delta = now - last
                    if control.kind == .dial {
                        // Crossing from just under a half turn to just over it is a small step, not a full circle.
                        if delta > .pi { delta -= 2 * .pi } else if delta < -.pi { delta += 2 * .pi }
                    }
                    // A wheel that has reached its stop does not move or click.
                    if let turned = control.turned, !turned(delta) { return }
                    turn(delta)
                    sinceClick += delta
                    if abs(sinceClick) > .pi / 4 {
                        sinceClick = 0
                        if let clicked = control.clicked { clicked() } else { Feedback.button() }
                    }
                }
                .onEnded { _ in
                    last = nil
                    TurnGuard.lastTurn = Date()
                })
            .background {
                GeometryReader { geometry in
                    Color.clear
                        .onChange(of: geometry.frame(in: .named("cameraScreen")), initial: true) { _, frame in TurnGuard.zones[control.label] = frame }
                        .onDisappear { TurnGuard.zones[control.label] = nil }
                }
            }
            .accessibilityElement()
            .accessibilityLabel(control.label)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(control.turned != nil ? "Winds the film on" : "Turns with a click")
            // Without a finger to drag it: one press is a full stroke of the thumb, as far as the wheel will go.
            .accessibilityAction {
                var clicks = 0
                repeat {
                    if let turned = control.turned, !turned(.pi / 4) { break }
                    turn(.pi / 4)
                    if let clicked = control.clicked { clicked() } else { Feedback.button() }
                    clicks += 1
                } while control.turned != nil && clicks < 12
                if control.turned != nil {
                    UIAccessibility.post(notification: .announcement, argument: clicks > 0 ? "Wound on" : "Already wound")
                }
            }
    }
}

/// A button style with no look of its own that reports when the finger goes down and comes up.
struct PressReporting: ButtonStyle {
    var onChange: (Bool) -> Void

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.onChange(of: configuration.isPressed) { _, down in onChange(down) }
    }
}

/// A small pool of light on the switch cap and the bolt engraved beside it.
struct FlashSwitchLight: View {
    let track: CGRect
    let u: CGFloat
    let on: Bool

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 0.65 * u)
                .fill(RadialGradient(colors: [Color(red: 1, green: 0.91, blue: 0.44), .orange],
                                     center: .center, startRadius: 0, endRadius: u * 2.4))
                .frame(width: 5.2 * u, height: 3.5 * u)
                .shadow(color: .orange, radius: 0.85 * u)
                .shadow(color: .orange.opacity(0.8), radius: 1.6 * u)
                .position(x: (track.maxX - 3.4) * u, y: track.midY * u)
            Mark.symbol("bolt.fill", at: CGPoint(x: track.maxX + 3.5, y: track.midY), size: 3.1, u: u,
                        color: Color(red: 1, green: 0.97, blue: 0.7))
                .shadow(color: .orange, radius: 0.6 * u)
        }
        .opacity(on ? 1 : 0)
        .animation(.easeOut(duration: 0.14), value: on)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Helpers for placing flat lettering and symbols over a 3D body, in body units.
struct Mark: View {
    enum Kind { case text(String), symbol(String) }
    var kind: Kind
    var at: CGPoint
    var size: CGFloat
    var u: CGFloat
    var weight: Font.Weight = .bold
    var color: Color = BodyPalette.ink.opacity(0.82)
    var turn: Angle = .zero

    static func text(_ s: String, at: CGPoint, size: CGFloat = 2.4, u: CGFloat, weight: Font.Weight = .bold,
                     color: Color = BodyPalette.ink.opacity(0.82), turn: Angle = .zero) -> Mark {
        Mark(kind: .text(s), at: at, size: size, u: u, weight: weight, color: color, turn: turn)
    }

    static func symbol(_ s: String, at: CGPoint, size: CGFloat = 3, u: CGFloat, color: Color = BodyPalette.ink.opacity(0.82)) -> Mark {
        Mark(kind: .symbol(s), at: at, size: size, u: u, color: color)
    }

    /// Dark ink on the lit cap keeps the bolt readable over the backlight.
    static func backlitBolt(at: CGPoint, size: CGFloat, u: CGFloat, on: Bool) -> some View {
        symbol("bolt.fill", at: at, size: size, u: u, color: Color(white: 0.1))
            .opacity(on ? 1 : 0)
            .animation(.easeOut(duration: 0.14), value: on)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// The typeface this camera's maker printed with. No two makers shared one.
    @Environment(\.bodyFont) private var face
    /// Printing on real cameras is small. Sizes are written at a comfortable drafting scale and reduced here.
    private static var reduction: CGFloat { 0.8 }

    var body: some View {
        let points = size * u * Self.reduction
        Group {
            switch kind {
            case .text(let s):
                Text(s).tracking(points * 0.06).fixedSize()
                    .font(face.map { .custom($0, fixedSize: points) } ?? .system(size: points, weight: weight))
            case .symbol(let s):
                PeriodIcon(name: s, size: points * 1.15)
            }
        }
        .foregroundStyle(color)
        .rotationEffect(turn)
        .position(x: at.x * u, y: at.y * u)
    }
}

private struct BodyFontKey: EnvironmentKey { static let defaultValue: String? = nil }

extension EnvironmentValues {
    /// The PostScript name of the typeface a camera body prints its lettering in.
    var bodyFont: String? {
        get { self[BodyFontKey.self] }
        set { self[BodyFontKey.self] = newValue }
    }
}

/// Small pictograms as they were printed on cameras: thin, plain and slightly crude, in the body's ink.
/// Drawn here rather than borrowed from the system's symbol set, which every app shares.
struct PeriodIcon: View {
    var name: String
    var size: CGFloat

    var body: some View {
        let line = max(0.8, size * 0.09)
        Group {
            switch name {
            case "bolt.fill", "bolt.slash.fill":
                ZStack {
                    Path { p in
                        p.move(to: pt(0.58, 0.04)); p.addLine(to: pt(0.24, 0.56)); p.addLine(to: pt(0.47, 0.56))
                        p.addLine(to: pt(0.40, 0.96)); p.addLine(to: pt(0.76, 0.42)); p.addLine(to: pt(0.53, 0.42)); p.closeSubpath()
                    }.fill()
                    if name == "bolt.slash.fill" {
                        Path { p in p.move(to: pt(0.12, 0.12)); p.addLine(to: pt(0.88, 0.88)) }.stroke(lineWidth: line)
                    }
                }
            case "timer":
                Path { p in
                    p.addEllipse(in: CGRect(x: size * 0.14, y: size * 0.2, width: size * 0.72, height: size * 0.72))
                    p.move(to: pt(0.5, 0.56)); p.addLine(to: pt(0.5, 0.34))
                    p.move(to: pt(0.5, 0.56)); p.addLine(to: pt(0.66, 0.62))
                    p.move(to: pt(0.4, 0.08)); p.addLine(to: pt(0.6, 0.08))
                }.stroke(style: StrokeStyle(lineWidth: line, lineCap: .round))
            case "play.fill":
                Path { p in p.move(to: pt(0.26, 0.16)); p.addLine(to: pt(0.84, 0.5)); p.addLine(to: pt(0.26, 0.84)); p.closeSubpath() }.fill()
            case "play.rectangle.fill":
                ZStack {
                    Path { p in p.addRoundedRect(in: CGRect(x: size * 0.08, y: size * 0.2, width: size * 0.84, height: size * 0.6), cornerSize: CGSize(width: size * 0.08, height: size * 0.08)) }
                        .stroke(lineWidth: line)
                    Path { p in p.move(to: pt(0.40, 0.36)); p.addLine(to: pt(0.66, 0.5)); p.addLine(to: pt(0.40, 0.64)); p.closeSubpath() }.fill()
                }
            case "calendar":
                // "DATE" was printed as a little page with a ruled top.
                Path { p in
                    p.addRect(CGRect(x: size * 0.16, y: size * 0.2, width: size * 0.68, height: size * 0.62))
                    p.move(to: pt(0.16, 0.38)); p.addLine(to: pt(0.84, 0.38))
                    p.move(to: pt(0.34, 0.12)); p.addLine(to: pt(0.34, 0.26))
                    p.move(to: pt(0.66, 0.12)); p.addLine(to: pt(0.66, 0.26))
                    p.move(to: pt(0.32, 0.56)); p.addLine(to: pt(0.68, 0.56))
                    p.move(to: pt(0.32, 0.68)); p.addLine(to: pt(0.56, 0.68))
                }.stroke(style: StrokeStyle(lineWidth: line, lineCap: .round))
            case "arrow.triangle.2.circlepath.camera.fill":
                // Self-portrait: a head and shoulders in a frame.
                Path { p in
                    p.addRoundedRect(in: CGRect(x: size * 0.1, y: size * 0.14, width: size * 0.8, height: size * 0.72), cornerSize: CGSize(width: size * 0.1, height: size * 0.1))
                    p.addEllipse(in: CGRect(x: size * 0.39, y: size * 0.27, width: size * 0.22, height: size * 0.22))
                    p.move(to: pt(0.28, 0.76)); p.addQuadCurve(to: pt(0.72, 0.76), control: pt(0.5, 0.42))
                }.stroke(style: StrokeStyle(lineWidth: line, lineCap: .round))
            case "plus.magnifyingglass", "minus.magnifyingglass":
                Path { p in
                    p.addEllipse(in: CGRect(x: size * 0.12, y: size * 0.12, width: size * 0.56, height: size * 0.56))
                    p.move(to: pt(0.62, 0.62)); p.addLine(to: pt(0.88, 0.88))
                    p.move(to: pt(0.28, 0.40)); p.addLine(to: pt(0.52, 0.40))
                    if name == "plus.magnifyingglass" { p.move(to: pt(0.40, 0.28)); p.addLine(to: pt(0.40, 0.52)) }
                }.stroke(style: StrokeStyle(lineWidth: line, lineCap: .round))
            case "sun.max.fill":
                Path { p in
                    p.addEllipse(in: CGRect(x: size * 0.34, y: size * 0.34, width: size * 0.32, height: size * 0.32))
                    for ray in 0..<8 {
                        let a = Double(ray) / 8 * 2 * .pi
                        p.move(to: pt(0.5 + cos(a) * 0.28, 0.5 + sin(a) * 0.28)); p.addLine(to: pt(0.5 + cos(a) * 0.42, 0.5 + sin(a) * 0.42))
                    }
                }.stroke(style: StrokeStyle(lineWidth: line, lineCap: .round))
            default:
                // Anything not drawn yet falls back to the system's symbol, kept small.
                Image(systemName: name).font(.system(size: size * 0.72, weight: .semibold))
            }
        }
        .frame(width: size, height: size)
    }

    private func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: size * x, y: size * y) }
}

/// The live screen placed in a frame given in body units.
struct ScreenAt: View {
    let model: CameraModel
    var frame: CGRect
    var u: CGFloat
    var style: ScreenStyle
    var bare = false

    var body: some View {
        LiveScreen(model: model, unit: u, style: style, bare: bare)
            .frame(width: frame.width * u, height: frame.height * u)
            .position(x: frame.midX * u, y: frame.midY * u)
            .allowsHitTesting(true)
    }
}

/// The view through a camera's little optical finder: the live picture, small, dim and bulged by cheap glass.
struct FinderPeek: View {
    let model: CameraModel
    var frame: CGRect
    var u: CGFloat
    /// How much of the picture's brightness survives the finder.
    var brightness = 0.42
    @Environment(\.bodyIsLive) private var isLive
    @State private var shown = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 1.2 * u)
        ZStack {
            Color.black
            LCDView(image: isLive ? bulged(model.lcdImage) : nil).opacity(shown ? 1 : 0)
            Color.black.opacity(1 - brightness)
            // Darker toward the edges, where a real finder vignettes.
            RadialGradient(colors: [.clear, .black.opacity(0.7)], center: .center, startRadius: frame.height * u * 0.25, endRadius: frame.width * u * 0.62)
            // A soft catch of light on the glass.
            LinearGradient(colors: [.white.opacity(0.16), .clear], startPoint: .top, endPoint: .center)
        }
        .clipShape(shape)
        .frame(width: (frame.width - 1.2) * u, height: (frame.height - 1.2) * u)
        .position(x: frame.midX * u, y: frame.midY * u)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .liveFade(model: model, isLive: isLive, shown: $shown)
    }

    private func bulged(_ image: CIImage?) -> CIImage? {
        guard let image, !image.extent.isEmpty else { return image }
        let extent = image.extent
        return image.clampedToExtent().applyingFilter("CIBumpDistortion", parameters: [
            kCIInputCenterKey: CIVector(x: extent.midX, y: extent.midY),
            kCIInputRadiusKey: max(extent.width, extent.height) * 0.7,
            kCIInputScaleKey: 0.6,
        ]).cropped(to: extent)
    }
}

/// What a lens and a sensor add to any photograph of an object: light falling away toward the corners and
/// a trace of grain. Laid over the rendered body, under its screen.
private struct Finish: View {
    private static let grain: UIImage = {
        let size = 256
        var bytes = [UInt8](repeating: 255, count: size * size * 4)
        var state: UInt32 = 0x1234_5678
        for i in 0..<(size * size) {
            state = state &* 1_664_525 &+ 1_013_904_223
            let v = UInt8(96 + (state >> 24) % 64)
            bytes[i * 4] = v; bytes[i * 4 + 1] = v; bytes[i * 4 + 2] = v
        }
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        let image = CGImage(width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: size * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        return UIImage(cgImage: image)
    }()

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Image(uiImage: Self.grain).resizable(resizingMode: .tile).blendMode(.overlay).opacity(0.10)
                RadialGradient(colors: [.clear, .black.opacity(0.22)], center: UnitPoint(x: 0.42, y: 0.4),
                               startRadius: geometry.size.height * 0.45, endRadius: geometry.size.width * 0.78)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
