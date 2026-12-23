import SceneKit
import SwiftUI

private func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
private func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect { CGRect(x: x, y: y, width: w, height: h) }
private func grey(_ w: CGFloat) -> UIColor { UIColor(white: w, alpha: 1) }
private func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> UIColor { UIColor(red: r, green: g, blue: b, alpha: 1) }

/// "Bloop Jr.": a kids' toy camera in thick glossy plastic. Chunky proportions, oversized buttons, and a face
/// whose left eye is the phone's real camera hole.
struct Toy3DBody: View {
    let model: CameraModel
    @State private var handle = BodyHandle()
    private static let style = ScreenStyle(logo: "BLOOP!", tagline: "SAY CHEESE", badge: "FUN", counterPrefix: "PIC ",
                                           ink: Color(red: 1.0, green: 0.95, blue: 0.3), corner: 1.2, font: "ChalkboardSE-Bold", symbols: .chunky)

    var body: some View {
        BodyStage { ctx in
            let u = ctx.unit, W = ctx.size.width / u
            let hole = ctx.hole.applying(CGAffineTransform(scaleX: 1 / u, y: 1 / u))
            // Both eyes take the hole's shape: tall ovals.
            // Narrow enough that the left eye sits wholly on the body, not against its edge.
            let ring = hole.insetBy(dx: -2.3, dy: -2.3), stride = ring.width + 3
            let second = pt(hole.midX + stride, hole.midY)
            let frame = box(50, 24, 58, 49.5), lcd = box(55, 29, 48, 36)
            let shutter = pt(W - 20, 49)
            let buttons: [(String, String, UIColor, CGPoint)] = [
                ("Review last picture", "play.fill", rgb(0.10, 0.72, 0.28), pt(14, 64)), ("Flash", "bolt.fill", rgb(1.0, 0.80, 0.05), pt(32, 64)),
                ("Self-timer", "timer", rgb(1.0, 0.48, 0.05), pt(14, 82)), ("Front camera", "arrow.triangle.2.circlepath.camera.fill", rgb(0.56, 0.28, 0.85), pt(32, 82)),
            ]

            Body3D(ctx: ctx, id: "toy", title: "Bloop Jr.", font: "ChalkboardSE-Bold", handle: handle, turnAround: { Task { await model.flipCamera() } }, build: { W, hole in
                let yellow = Studio.glossy(rgb(1.0, 0.80, 0.06)), white = Studio.glossy(grey(0.97))
                var parts: [Part] = []
                for dx in [0, stride] {
                    parts += [.pill("", ring.offsetBy(dx: dx, dy: 0), depth: 1.6, chamfer: 0.9, yellow, well: 0.4),
                              .pill("", ring.insetBy(dx: 1.3, dy: 1.3).offsetBy(dx: dx, dy: 0), depth: 2.0, chamfer: 0.6, white, well: nil),
                              .pill("", hole.offsetBy(dx: dx, dy: 0), depth: 2.3, chamfer: 0.3, Studio.void(), well: nil)]
                }
                parts += [
                    .rect("", frame, corner: 6, depth: 2.6, chamfer: 1.6, yellow, well: 0.5),
                    .rect("", lcd.insetBy(dx: -1.2, dy: -1.2), corner: 1.6, depth: 0.4, chamfer: 0.2, Studio.gloss(), well: nil, lift: 2.6),
                    .disc("shutter-ring", at: shutter, radius: 15, depth: 2.0, chamfer: 1.2, yellow, well: 0.6),
                    .disc("shutter", at: shutter, radius: 12, depth: 4.2, chamfer: 2.6, Studio.glossy(rgb(0.92, 0.10, 0.10)), well: nil),
                ]
                for (index, button) in buttons.enumerated() {
                    parts.append(.disc("b\(index)", at: button.3, radius: 7.2, depth: 2.6, chamfer: 1.6, Studio.glossy(button.2), well: 0.5))
                }
                                // Toys keep their screws deep in the plastic.
                parts += Part.screw(at: CGPoint(x: W - 8, y: 93), radius: 1.4, angle: 0.5) + Part.screw(at: CGPoint(x: W - 8, y: 8), radius: 1.4, angle: 1.3)
                // The battery door, held shut by a screw so small hands cannot open it.
                let door = CGRect(x: 66, y: 5, width: 48, height: 13.5)
                parts += [.seam(from: CGPoint(x: door.minX, y: door.minY), to: CGPoint(x: door.maxX, y: door.minY)),
                          .seam(from: CGPoint(x: door.minX, y: door.maxY), to: CGPoint(x: door.maxX, y: door.maxY)),
                          .seam(from: CGPoint(x: door.minX, y: door.minY), to: CGPoint(x: door.minX, y: door.maxY)),
                          .seam(from: CGPoint(x: door.maxX, y: door.minY), to: CGPoint(x: door.maxX, y: door.maxY))]
                parts += Part.screw(at: CGPoint(x: door.maxX - 4.5, y: door.midY), radius: 1.2, angle: 0.9)
                for rib in 0..<4 { parts.append(.seam(from: CGPoint(x: door.minX + 5 + CGFloat(rib) * 1.6, y: door.midY - 2.6), to: CGPoint(x: door.minX + 5 + CGFloat(rib) * 1.6, y: door.midY + 2.6))) }
                // A toy is all cushion: fat round edges, a deep dish for the big button, a dimple under each small one.
                parts += [
                    .dish(at: shutter, radius: 21, depth: 2.8, slope: 8),
                    .swell(frame.insetBy(dx: 1, dy: 1), corner: 8, height: 1.8, spread: 8),
                    .pillow(width: W, height: 4.0, crown: 20),
                ]
                for button in buttons { parts.append(.dish(at: button.3, radius: 9.6, depth: 1.3, slope: 4)) }
                return (Studio.glossy(rgb(0.08, 0.42, 0.95)), parts)
            }, controls: [
                .shutter(part: "shutter", at: shutter, radius: 13, model: model),
                Control("Review last picture", part: "b0", at: buttons[0].3, radius: 7.5) { Task { await model.reviewLast() } },
                Control("Flash", part: "b1", at: buttons[1].3, radius: 7.5) { model.flashOn.toggle() },
                Control("Self-timer", part: "b2", at: buttons[2].3, radius: 7.5) { Task { await model.selfTimer(seconds: 10) } },
                Control("Front camera", part: "b3", at: buttons[3].3, radius: 7.5) { Task { await model.flipCamera() } },
            ], flashPart: "b1", backlight: Studio.cherryLight) {
                Text("Bloop Jr.").font(.system(size: u * 7, weight: .black, design: .rounded)).foregroundStyle(.white)
                    .rotationEffect(.degrees(-6)).fixedSize().position(x: 24 * u, y: 46 * u)
                ForEach(Array(buttons.enumerated()), id: \.offset) { _, button in
                    Mark.symbol(button.1, at: button.3, size: 5, u: u, color: button.0 == "Flash" ? Color(white: 0.12) : .white)
                }
                Mark.symbol("camera.fill", at: shutter, size: 8, u: u, color: .white.opacity(0.9))
            } live: {
                // Reverse the dark bolt to white when the yellow key lights red.
                Mark.symbol("bolt.fill", at: buttons[1].3, size: 5.4, u: u, color: .white)
                    .opacity(model.flashOn ? 1 : 0)
                    .animation(.easeOut(duration: 0.14), value: model.flashOn)
                    .allowsHitTesting(false).accessibilityHidden(true)
                ScreenAt(model: model, frame: lcd, u: u, style: Self.style)
                // The face is alive: it grins wider for a moment every time you take a picture.
                Circle().fill(.white.opacity(0.9)).frame(width: 2 * u, height: 2 * u).position(x: (second.x - 1.6) * u, y: (second.y - 3.4) * u)
                ToySmile(left: (hole.midX + 1) * u, right: (second.x - 1) * u, y: (ring.maxY + 3.5) * u,
                         u: u, shots: model.exposures(on: "toy"),
                         countingDown: model.camera.id == "toy" && (model.timerRemaining.map { $0 <= 3 } ?? false))
            }
        }
    }
}

/// The toy holds its breath for the last three beats of the timer and grins when the photo lands.
private struct ToySmile: View {
    var left: CGFloat, right: CGFloat, y: CGFloat, u: CGFloat
    var shots: Int
    var countingDown: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let width = right - left, height = u * 5
        Group {
            if countingDown {
                Ellipse()
                    .strokeBorder(.white, lineWidth: u * 1.4)
                    .frame(width: u * 3.8, height: u * 4.8)
            } else {
                Path { path in
                    path.move(to: .zero)
                    path.addQuadCurve(to: CGPoint(x: width, y: 0),
                                      control: CGPoint(x: width / 2, y: height * 2))
                }
                .stroke(.white, style: StrokeStyle(lineWidth: u * 1.6, lineCap: .round))
                .frame(width: width, height: height)
            }
        }
        .keyframeAnimator(initialValue: CGFloat.zero, trigger: shots) { [reduceMotion] mouth, grin in
            mouth.scaleEffect(x: reduceMotion ? 1 : 1 + grin * 0.22,
                              y: reduceMotion ? 1 : 1 + grin * 0.42, anchor: .top)
        } keyframes: { _ in
            CubicKeyframe(1, duration: 0.16)
            LinearKeyframe(1, duration: 0.35)
            CubicKeyframe(0, duration: 0.22)
        }
        .position(x: (left + right) / 2, y: y + height / 2)
        .accessibilityHidden(true)
    }
}

/// "Kestrel II": a black-and-white film rangefinder. A brushed chrome top plate over pebbled leatherette,
/// a round eyepiece, a bright-line finder, and dials where a digital camera would have menus.
struct Rangefinder3DBody: View {
    let model: CameraModel
    @State private var handle = BodyHandle()
    private static let finder = ScreenStyle(logo: "", tagline: "", badge: "", corner: 0.4)

    var body: some View {
        BodyStage { ctx in
            let u = ctx.unit, W = ctx.size.width / u
            let hole = ctx.hole.applying(CGAffineTransform(scaleX: 1 / u, y: 1 / u))
            let finder = Finder(hole: hole, window: true)
            let plate: CGFloat = max(22, finder.housing.maxY + 2.5), top: CGFloat = 1.8
            let counter = box(W - 55, hole.midY - 3.4, 9.5, 6.8)
            let dial = pt(W - 32, hole.midY), shutter = pt(W - 12, hole.midY)
            let frame = box(32, plate + 9, 80, 56.3), view = box(35, plate + 12, 74, 50.3)
            let track = box(8.5, plate + 34, 13, 4.8)
            let knobOff = pt(track.minX + 3.4, track.midY), knobOn = pt(track.maxX - 3.4, track.midY)
            let asa = pt(W - 16, plate + 19), timer = pt(W - 16, plate + 38), flip = pt(W - 16, plate + 55)

            Body3D(ctx: ctx, id: "bw-rangefinder", title: "Kestrel II", font: "Copperplate", handle: handle, turnAround: { Task { await model.flipCamera() } }, build: { W, hole in
                let chrome = Studio.chrome(), satin = Studio.chrome(spun: false), plateMetal = Studio.brushed(grey(0.62))
                var parts: [Part] = [.rect("", box(-3, -3, W + 6, plate + 3), corner: 2.5, depth: top, chamfer: 1.0, plateMetal, well: nil)]
                parts += Part.finder(Finder(hole: hole, window: true), housing: plateMetal, depth: 1.2, lift: top).map { var p = $0; p.well = nil; return p }
                parts += [
                    .rect("", counter, corner: 1, depth: 0.5, chamfer: 0.25, Studio.gloss(), well: 0.3, lift: top),
                    Part(name: "dial", shape: .knurled(8.6, teeth: 56), at: dial, depth: 3.0, material: satin, well: 0.5, lift: top),
                    .disc("dial-face", at: dial, radius: 7.3, depth: 3.4, chamfer: 0.4, chrome, well: nil, lift: top),
                    .rect("", frame, corner: 2, depth: 1.4, chamfer: 0.7, satin, well: 0.5),
                    .rect("", view.insetBy(dx: -0.8, dy: -0.8), corner: 0.8, depth: 0.3, chamfer: 0.1, Studio.gloss(), well: nil, lift: 1.4),
                    .rect("", track, corner: 2.4, depth: 0.05, chamfer: 0, Studio.rubber(), well: 0.3),
                    .rect("knob", box(knobOff.x - 2.8, knobOff.y - 1.9, 5.6, 3.8), corner: 0.8, depth: 1.3, chamfer: 0.4, satin, well: nil),
                    .disc("asa", at: asa, radius: 8.2, depth: 1.4, chamfer: 0.7, satin, well: 0.5),
                    .disc("timer", at: timer, radius: 4.2, depth: 1.5, chamfer: 0.6, chrome, well: 0.5),
                    .disc("flip", at: flip, radius: 4.2, depth: 1.5, chamfer: 0.6, chrome, well: 0.5),
                ]
                // A small release in a knurled collar, with the threaded socket for a cable release in its middle.
                parts += [Part(name: "shutter-collar", shape: .knurled(6.2, teeth: 44), at: shutter, depth: 1.8, material: satin, well: 0.5, lift: top),
                          .disc("shutter", at: shutter, radius: 4.0, depth: 3.2, chamfer: 1.2, Studio.glossy(rgb(0.78, 0.10, 0.08)), well: nil, lift: top),
                          .disc("", at: shutter, radius: 0.9, depth: 0.05, chamfer: 0, Studio.matte(grey(0.02), roughness: 0.9), well: nil, lift: top + 3.0)]
                                parts += Part.screw(at: CGPoint(x: 68, y: plate - 3.5), radius: 0.95, angle: 0.2, lift: top, slotted: true) + Part.screw(at: CGPoint(x: W - 60, y: plate - 3.5), radius: 0.95, angle: 1.1, lift: top, slotted: true)
                return (Studio.leather(), parts)
            }, controls: [
                .shutter(part: "shutter", at: shutter, radius: 6.6, model: model),
                .flashSlide(track: track, touch: track.insetBy(dx: -5, dy: -4), model: model),
                Control("Self-timer", part: "timer", at: timer, radius: 5.5) { Task { await model.selfTimer(seconds: 10) } },
                Control("Front camera", part: "flip", at: flip, radius: 5.5) { Task { await model.flipCamera() } },
                .dial("Shutter speed dial", part: "dial-face", at: dial, radius: 9),
            ], poses: ["knob": model.flashOn ? knobOn : knobOff], flashPart: "knob") {
                let engraved = Color(white: 0.82)
                Text("Kestrel II").font(.system(size: u * 6, design: .serif).italic()).foregroundStyle(BodyPalette.ink.opacity(0.85)).fixedSize()
                    .position(x: (finder.housing.maxX + 19) * u, y: (hole.midY - 1) * u)
                Mark.text("No. 204817", at: pt(finder.housing.maxX + 14, hole.midY + 4.6), size: 1.9, u: u, weight: .semibold)
                DialMarks(marks: ["B", "1", "4", "15", "60", "125", "500", "1000"], centre: dial, radius: 5.2, u: u)
                Mark.symbol("arrowtriangle.right.fill", at: pt(dial.x - 10.6, dial.y), size: 1.5, u: u, color: engraved)
                Mark.symbol("bolt.slash.fill", at: pt(track.minX - 3.5, track.midY), size: 2.6, u: u, color: engraved)
                Mark.symbol("bolt.fill", at: pt(track.maxX + 3.5, track.midY), size: 2.6, u: u, color: engraved)
                Mark.text("FLASH SYNC", at: pt(track.midX, track.maxY + 3.8), size: 2.5, u: u, color: engraved)
                Mark.text("ASA", at: pt(asa.x, asa.y - 4.2), size: 2, u: u)
                Mark.text("400", at: asa, size: 4.2, u: u, weight: .heavy)
                Mark.text("B/W", at: pt(asa.x, asa.y + 4.2), size: 2, u: u)
                Mark.symbol("timer", at: timer, size: 3, u: u)
                Mark.text("SELF TIMER", at: pt(timer.x, timer.y + 7.4), size: 2.5, u: u, color: engraved)
                Mark.symbol("arrow.triangle.2.circlepath.camera.fill", at: flip, size: 2.5, u: u)
                Mark.text("FLIP", at: pt(flip.x, flip.y + 7.4), size: 2.5, u: u, color: engraved)
            } live: {
                FlashSwitchLight(track: track, u: u, on: model.flashOn)
                ScreenAt(model: model, frame: view, u: u, style: Self.finder, bare: true)
                if let window = finder.window { FinderPeek(model: model, frame: window, u: u) }
                // Bright-line frame corners floating in the finder.
                Path { path in
                    let r = view.insetBy(dx: 3, dy: 3), arm: CGFloat = 6
                    for (x, y, dx, dy) in [(r.minX, r.minY, 1.0, 1.0), (r.maxX, r.minY, -1.0, 1.0), (r.minX, r.maxY, 1.0, -1.0), (r.maxX, r.maxY, -1.0, -1.0)] {
                        path.move(to: CGPoint(x: (x + arm * dx) * u, y: y * u))
                        path.addLine(to: CGPoint(x: x * u, y: y * u))
                        path.addLine(to: CGPoint(x: x * u, y: (y + arm * dy) * u))
                    }
                }
                .stroke(Color.white.opacity(0.9), lineWidth: 0.45 * u)
                Mark.text("\(model.exposures(on: "bw-rangefinder") % 37)", at: pt(counter.midX, counter.midY), size: 4, u: u, weight: .heavy, color: Color(white: 0.92))
            }
        }
    }
}

/// "Rhino WP": a waterproof, drop-proof compact. Painted metal faceplate, thick rubber bumpers,
/// exposed bolts and keys big enough for gloves.
struct Tough3DBody: View {
    let model: CameraModel
    @State private var handle = BodyHandle()
    private static let style = ScreenStyle(logo: "RHINO", tagline: "WATERPROOF 10m", badge: "10M", counterPrefix: "P", corner: 0.5, symbols: .rugged)
    private static let yellow = Color(red: 1.0, green: 0.80, blue: 0.08)

    var body: some View {
        BodyStage { ctx in
            let u = ctx.unit, W = ctx.size.width / u
            let hole = ctx.hole.applying(CGAffineTransform(scaleX: 1 / u, y: 1 / u))
            let port = hole.insetBy(dx: -3.6, dy: -3.6)
            let frame = box(max(22, port.maxX + 2.5), 17, 72, 62), lcd = box(frame.minX + 4, 21, 64, 48)
            let kx = (frame.maxX + W - 8) / 2
            let shutter = pt(kx, 31)
            let keys = (0..<6).map { box(kx - 16 + CGFloat($0 % 2) * 16.6, 46 + CGFloat($0 / 2) * 13, 15.4, 11.4) }
            let flip = box(kx - 16, 85.4, 32, 7)
            let glyphs: [(String?, String?, String)] = [("W", nil, "W"), ("T", nil, "T"), (nil, "bolt.fill", "Flash"), (nil, "timer", "Self-timer"),
                                                         (nil, "play.fill", "Review last picture"), (nil, "calendar", "Date stamp")]

            Body3D(ctx: ctx, id: "tough", title: "Rhino WP", font: "DINAlternate-Bold", handle: handle, turnAround: { Task { await model.flipCamera() } }, build: { W, hole in
                let rubber = Studio.rubber(grey(0.05))
                var parts: [Part] = [
                    // A rubber guard wrapped round each corner, as on anything built to be dropped.
                    .rect("", box(-6, -6, 30, 24), corner: 7, depth: 2.0, chamfer: 1.2, rubber, well: nil),
                    .rect("", box(W - 15, -6, 21, 19), corner: 7, depth: 2.0, chamfer: 1.2, rubber, well: nil),
                    .rect("", box(-6, 90, 18, 16), corner: 7, depth: 2.0, chamfer: 1.2, rubber, well: nil),
                    .rect("", box(W - 12, 90, 18, 16), corner: 7, depth: 2.0, chamfer: 1.2, rubber, well: nil),
                    // The camera hole is a sealed port held down by four bolts.
                    .pill("", port, depth: 2.6, chamfer: 1.2, rubber, well: 0.5),
                    .pill("", hole.insetBy(dx: -0.7, dy: -0.7), depth: 0.35, chamfer: 0.15, Studio.chrome(spun: false), well: nil, lift: 2.6),
                    .pill("", hole, depth: 0.5, chamfer: 0.2, Studio.void(), well: nil, lift: 2.6),
                    .rect("", frame, corner: 3, depth: 1.9, chamfer: 1.0, rubber, well: 0.5),
                    .rect("", lcd.insetBy(dx: -1, dy: -1), corner: 1, depth: 0.3, chamfer: 0.1, Studio.gloss(), well: nil, lift: 1.9),
                    .disc("shutter-ring", at: shutter, radius: 9.5, depth: 1.8, chamfer: 1.0, rubber, well: 0.5),
                    // A domed button you can find through a glove.
                    .disc("shutter", at: shutter, radius: 7.6, depth: 4.0, chamfer: 3.2, Studio.glossy(rgb(0.95, 0.36, 0.04)), well: nil),
                ]
                for index in 0..<4 {
                    // A bolt at each end of both long sides of the port.
                    let corner = pt(index % 2 == 0 ? max(port.minX + 1.5, 2.4) : port.maxX - 1.5, index < 2 ? port.minY + 3.6 : port.maxY - 3.6)
                    parts += Part.screw(at: corner, radius: 0.85, angle: CGFloat(index) * 0.9 + 0.3, lift: 2.6)
                    parts += Part.screw(at: pt(index % 2 == 0 ? frame.minX + 2 : frame.maxX - 2, index < 2 ? frame.minY + 2 : frame.maxY - 2),
                                        radius: 1.1, angle: CGFloat(index) * 1.3 + 0.8, lift: 1.9)
                }
                for (index, key) in keys.enumerated() { parts.append(.rect("key\(index)", key, corner: 2.2, depth: 1.8, chamfer: 1.0, rubber, well: 0.4)) }
                parts.append(.rect("flip", flip, corner: 2.2, depth: 1.8, chamfer: 1.0, rubber, well: 0.4))
                // Armour: the screen and the keys stand on plinths, and the shutter is sunk where a glove finds it.
                parts += [
                    .swell(frame.insetBy(dx: -1, dy: -1), corner: 4, height: 1.6, spread: 5),
                    .swell(keys[0].union(keys[5]).union(flip).insetBy(dx: -2.2, dy: -2.2), corner: 4, height: 1.2, spread: 4),
                    .dish(at: shutter, radius: 14.5, depth: 2.4, slope: 6),
                    .pillow(width: W, height: 2.6, crown: 12),
                ]
                return (Studio.paint(rgb(0.99, 0.74, 0.04), metalness: 0.25, roughness: 0.42), parts)
            }, controls: [
                .shutter(part: "shutter", at: shutter, radius: 9, model: model),
                Control("W", part: "key0", frame: keys[0]) {}.zooms(.wider, model),
                Control("T", part: "key1", frame: keys[1]) {}.zooms(.closer, model),
                Control("Flash", part: "key2", frame: keys[2]) { model.flashOn.toggle() },
                Control("Self-timer", part: "key3", frame: keys[3]) { Task { await model.selfTimer(seconds: 10) } },
                Control("Review last picture", part: "key4", frame: keys[4]) { Task { await model.reviewLast() } },
                Control("Date stamp", part: "key5", frame: keys[5]) { model.dateStampOn.toggle() },
                Control("Front camera", part: "flip", frame: flip) { Task { await model.flipCamera() } },
            ], flashPart: "key2") {
                Text("RHINO WP").font(.custom("DINCondensed-Bold", fixedSize: u * 6.2)).tracking(u * 0.9)
                    .foregroundStyle(Color(white: 0.08)).fixedSize().position(x: kx * u, y: 14.5 * u)
                Mark.text("WATERPROOF 10m / 33ft  ·  SHOCKPROOF 1.5m  ·  FREEZEPROOF", at: pt(frame.midX, frame.maxY + 4.5), size: 2.1, u: u, weight: .heavy,
                          color: Color(white: 0.05))
                Mark.symbol("arrow.triangle.2.circlepath.camera.fill", at: pt(flip.midX, flip.midY), size: 3.6, u: u, color: Self.yellow)
                ForEach(Array(keys.enumerated()), id: \.offset) { index, key in
                    if let text = glyphs[index].0 { Mark.text(text, at: pt(key.midX, key.midY), size: 5, u: u, weight: .black, color: Self.yellow) }
                    if let symbol = glyphs[index].1 { Mark.symbol(symbol, at: pt(key.midX, key.midY), size: 4.4, u: u, color: Self.yellow) }
                }
            } live: {
                Mark.backlitBolt(at: pt(keys[2].midX, keys[2].midY), size: 4.4, u: u, on: model.flashOn)
                ScreenAt(model: model, frame: lcd, u: u, style: Self.style)
            }
        }
    }
}

/// "Vesper 35": the pocket film camera people saved up for in the nineties. A champagne metal shell, a
/// bright finder, a window in the back door onto the roll inside, a little date clock, and almost no
/// buttons. No screen: the picture is a surprise until it is printed.
struct PointAndShoot3DBody: View {
    let model: CameraModel
    @State private var handle = BodyHandle()
    private static let finder = ScreenStyle(logo: "", tagline: "", badge: "", corner: 0.5)
    private static let ink = Color(white: 0.04)

    var body: some View {
        BodyStage { ctx in
            let u = ctx.unit, W = ctx.size.width / u
            let frame = box(57, 3.2, 33, 25.2), view = box(58.5, 4.6, 30, 22.5)
            let shutter = pt(W - 13, 12.5), flash = pt(W - 33, 12.5)
            // The back door, with a slot of clear plastic over the film and a small clock for the date.
            let door = box(6, 34, 88, 60), film = box(15, 46, 9, 30)
            let clock = box(42, 58, 36, 12)
            let date = pt(48, 79), timer = pt(60, 79), flip = pt(72, 79)
            let grip = box(W - 27, 30, 21, 58)
            let counter = box(W - 46, 30, 12, 8)

            Body3D(ctx: ctx, id: "superzoom", title: "Vesper 35", font: "Didot-Bold", handle: handle, turnAround: { Task { await model.flipCamera() } }, build: { W, hole in
                // Brushed metal takes only a lightness; the champagne is laid over it.
                let shell = Studio.brushed(grey(0.78)), satin = Studio.chrome(spun: false)
                shell.multiply.contents = rgb(1.0, 0.89, 0.70)
                let dark = Studio.matte(grey(0.07), roughness: 0.5)
                var parts: [Part] = [
                    .pillow(width: W, height: 1.6, crown: 11),
                    // The door stands a hair proud of the shell, with its seam all round.
                    .rect("", door, corner: 4, depth: 0.5, chamfer: 0.3, { let m = Studio.brushed(grey(0.74)); m.multiply.contents = rgb(1.0, 0.88, 0.68); return m }(), well: nil),
                    // The film window: dark glass over a slot, the roll's label showing through.
                    .rect("", film.insetBy(dx: -1.2, dy: -1.2), corner: 2, depth: 0.5, chamfer: 0.25, dark, well: nil, lift: 0.5),
                    .rect("", film, corner: 1.2, depth: 0.25, chamfer: 0.1, Studio.gloss(rgb(0.16, 0.11, 0.03)), well: nil, lift: 1.0),
                    .rect("", clock.insetBy(dx: -1.5, dy: -1.5), corner: 1.6, depth: 0.5, chamfer: 0.25, dark, well: nil, lift: 0.5),
                    .rect("", clock, corner: 0.8, depth: 0.25, chamfer: 0.1, Studio.gloss(rgb(0.54, 0.58, 0.45), roughness: 0.2), well: nil, lift: 1.0),
                    // The finder: a bright bezel round the camera hole and the window beside it.
                    .pill("", hole.insetBy(dx: -2, dy: -2), depth: 0.9, chamfer: 0.45, dark, well: nil),
                    .pill("", hole.insetBy(dx: -0.7, dy: -0.7), depth: 0.35, chamfer: 0.15, satin, well: nil, lift: 0.9),
                    .pill("", hole, depth: 0.5, chamfer: 0.2, Studio.void(), well: nil, lift: 0.9),
                    .rect("", frame, corner: 1.2, depth: 0.9, chamfer: 0.4, Studio.gloss(), well: nil),
                    .hood(round: frame, wall: 1.8, corner: 1.6, depth: 1.8, chamfer: 0.8, dark),
                    .rect("", counter, corner: 1, depth: 0.4, chamfer: 0.2, Studio.gloss(), well: nil),
                    // A polished release in a satin collar, and a small flash button beside it.
                    .disc("shutter-ring", at: shutter, radius: 7.2, depth: 1.2, chamfer: 0.5, satin, well: 0.5),
                    .disc("shutter", at: shutter, radius: 5.4, depth: 2.2, chamfer: 0.9, Studio.chrome(), well: nil),
                    .disc("flash", at: flash, radius: 4.2, depth: 1.5, chamfer: 0.7, satin, well: 0.5),
                    .disc("date", at: date, radius: 2.6, depth: 1.0, chamfer: 0.5, dark, well: 0.4, lift: 0.5),
                    .disc("timer", at: timer, radius: 2.6, depth: 1.0, chamfer: 0.5, dark, well: 0.4, lift: 0.5),
                    .disc("flip", at: flip, radius: 2.6, depth: 1.0, chamfer: 0.5, dark, well: 0.4, lift: 0.5),
                    // Rubber under the thumb.
                    .rect("", grip, corner: 5, depth: 1.2, chamfer: 0.8, Studio.knurl(grey(0.10)), well: nil),
                ]
                parts += Part.screw(at: CGPoint(x: 9, y: 96.5), radius: 0.8, angle: 0.4) + Part.screw(at: CGPoint(x: W - 8, y: 96.5), radius: 0.8, angle: 1.7)
                return (shell, parts)
            }, controls: [
                .shutter(part: "shutter", at: shutter, radius: 7, model: model),
                Control("Flash", part: "flash", at: flash, radius: 5.5) { model.flashOn.toggle() },
                Control("Date stamp", part: "date", at: date, radius: 4.2) { model.dateStampOn.toggle() },
                Control("Self-timer", part: "timer", at: timer, radius: 4.2) { Task { await model.selfTimer(seconds: 10) } },
                Control("Front camera", part: "flip", at: flip, radius: 4.2) { Task { await model.flipCamera() } },
            ], flashPart: "flash") {
                Mark.text("Vesper 35", at: pt(32, 16), size: 5.1, u: u, weight: .heavy, color: Self.ink)
                Mark.text("35mm  ·  f/2.8", at: pt(32, 22), size: 2.7, u: u, color: Self.ink.opacity(0.75))
                // The roll inside, read through the window.
                Text("SUNNY 200").font(.system(size: u * 2.3, weight: .heavy)).foregroundStyle(Color(red: 0.98, green: 0.76, blue: 0.16))
                    .fixedSize().rotationEffect(.degrees(-90)).position(x: film.midX * u, y: film.midY * u)
                Mark.text("DATE", at: pt(date.x, date.y + 6.0), size: 3.0, u: u, weight: .heavy, color: Self.ink)
                Mark.symbol("timer", at: pt(timer.x, timer.y + 6.0), size: 3.3, u: u, color: Self.ink)
                Mark.symbol("arrow.triangle.2.circlepath.camera.fill", at: pt(flip.x, flip.y + 6.0), size: 3.3, u: u, color: Self.ink)
                Mark.symbol("bolt.fill", at: pt(flash.x, flash.y + 7.2), size: 3.3, u: u, color: Self.ink)
                Mark.text("EXP.", at: pt(counter.midX, counter.maxY + 3.2), size: 2.4, u: u, color: Self.ink.opacity(0.8))
            } live: {
                ScreenAt(model: model, frame: view, u: u, style: Self.finder, bare: true)
                // Thirty-six on a roll; the counter climbs.
                Mark.text("\(model.exposures(on: "superzoom") % 37)", at: pt(counter.midX, counter.midY), size: 3.6, u: u, weight: .heavy, color: Color(white: 0.92))
                    .contentTransition(.numericText())
                    .animation(.snappy(duration: 0.35), value: model.frameCount)
                // The date clock: what will be burnt into the corner, or dashes when it is off.
                QuartzDateBack(enabled: model.dateStampOn)
                    .frame(width: (clock.width - 5) * u, height: (clock.height - 5.2) * u)
                    .position(x: clock.midX * u, y: clock.midY * u)
                ChargeLamp(on: model.flashOn, charging: model.flashIsCharging, size: u * 1.8)
                    .position(x: (flash.x - 8) * u, y: flash.y * u)
            }
        }
    }
}
