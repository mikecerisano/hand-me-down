import SceneKit
import SwiftUI

private func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
private func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect { CGRect(x: x, y: y, width: w, height: h) }
private func grey(_ w: CGFloat) -> UIColor { UIColor(white: w, alpha: 1) }
private func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> UIColor { UIColor(red: r, green: g, blue: b, alpha: 1) }

/// "Argenta 2.0": an early-2000s two-megapixel compact in brushed aluminium. Proportions follow the AA-powered
/// bricks of the time: a small screen, an optical finder, a column of rectangular keys and a fat battery grip.
struct SilverBrick3DBody: View {
    let model: CameraModel
    @State private var handle = BodyHandle()
    private static let style = ScreenStyle(logo: "ARGENTA", tagline: "2.0 MEGA PIXEL", badge: "2M", counterPrefix: "100-", corner: 0.4, symbols: .blocky)

    var body: some View {
        BodyStage { ctx in
            let u = ctx.unit, W = ctx.size.width / u
            let hole = ctx.hole.applying(CGAffineTransform(scaleX: 1 / u, y: 1 / u))
            let finder = Finder(hole: hole, window: true)
            let bezel = box(9, 36, 62, 48.25), lcd = box(12.5, 39.5, 55, 41.25)
            let keys = (0..<4).map { box(78, 38 + CGFloat($0) * 12, 13, 6.5) }
            let grip = W - 31
            let shutter = pt(grip + 15.5, 17), wide = box(grip + 5, 31, 9.5, 9.5), tele = box(grip + 16.5, 31, 9.5, 9.5)
            let track = box(83, 8, 13, 4.8)
            let knobOff = pt(track.minX + 3.4, track.midY), knobOn = pt(track.maxX - 3.4, track.midY)

            Body3D(ctx: ctx, id: "silver-brick", title: "ARGENTA 2.0", font: "DINCondensed-Bold", handle: handle, turnAround: { Task { await model.flipCamera() } }, build: { W, hole in
                let alu = Studio.brushed(), polished = Studio.chrome(spun: false)
                var parts = Part.finder(Finder(hole: hole, window: true), housing: Studio.rubber())
                parts += [
                    // The battery grip swells out of the body.
                    .rect("", box(grip, -3, 36, 106), corner: 7, depth: 3.2, chamfer: 2.6, alu, well: nil),
                    .rect("bezel", bezel, corner: 2.6, depth: 1.0, chamfer: 0.5, Studio.gloss(grey(0.05))),
                    .rect("", track, corner: 2.4, depth: 0.05, chamfer: 0, Studio.rubber(), well: 0.3),
                    .rect("knob", box(knobOff.x - 2.8, knobOff.y - 1.9, 5.6, 3.8), corner: 0.8, depth: 1.3, chamfer: 0.4, polished, well: nil),
                    .rect("wide", wide, corner: 1.3, depth: 1.3, chamfer: 0.5, Studio.brushed(grey(0.74)), lift: 3.2),
                    .rect("tele", tele, corner: 1.3, depth: 1.3, chamfer: 0.5, Studio.brushed(grey(0.74)), lift: 3.2),
                ]
                for (index, key) in keys.enumerated() {
                    parts.append(.rect("key\(index)", key, corner: 1.3, depth: 1.3, chamfer: 0.5, Studio.brushed(grey(0.74))))
                }
                // A broad rectangular release on top of the grip.
                parts += [.rect("shutter-collar", box(shutter.x - 8.6, shutter.y - 6.2, 17.2, 12.4), corner: 3, depth: 1.5, chamfer: 0.6, polished, well: 0.6, lift: 3.2),
                          .rect("shutter", box(shutter.x - 6.6, shutter.y - 4.3, 13.2, 8.6), corner: 2.2, depth: 2.4, chamfer: 0.8, Studio.chrome(spun: false), well: nil, lift: 3.2)]
                // Finger ridges moulded into the grip.
                for ridge in 0..<9 {
                    parts.append(.rect("", box(grip + 7 + CGFloat(ridge) * 2.2, 52, 0.7, 24), corner: 0.35, depth: 0.5, chamfer: 0.2, alu, well: nil, lift: 3.2))
                }
                                // The battery door in the grip: a fine gap round three sides, and case screws on the body.
                parts += [.seam(from: CGPoint(x: grip + 5, y: 79), to: CGPoint(x: W - 4, y: 79), width: 0.2, lift: 3.2),
                          .seam(from: CGPoint(x: grip + 5, y: 79), to: CGPoint(x: grip + 5, y: 103), width: 0.2, lift: 3.2),
                          .seam(from: CGPoint(x: W - 4, y: 79), to: CGPoint(x: W - 4, y: 103), width: 0.2, lift: 3.2)]
                parts += Part.screw(at: CGPoint(x: 5, y: 95), angle: 0.2) + Part.screw(at: CGPoint(x: grip - 5, y: 95), angle: 1.4)
                // Pressed aluminium: the screen stands on a low plinth and the keys sit in a shallow tray.
                parts += [
                    .swell(bezel.insetBy(dx: -1.5, dy: -1.5), corner: 3.5, height: 0.9, spread: 5),
                    .dish(keys[0].union(keys[3]).insetBy(dx: -3.5, dy: -3.5), corner: 4, depth: 0.8, slope: 3),
                ]
                return (alu, parts)
            }, controls: [
                .shutter(part: "shutter", at: shutter, radius: 7.5, model: model),
                Control("W", part: "wide", frame: wide) {}.zooms(.wider, model),
                Control("T", part: "tele", frame: tele) {}.zooms(.closer, model),
                Control("Front camera", part: "key0", frame: keys[0]) { Task { await model.flipCamera() } },
                Control("Review last picture", part: "key1", frame: keys[1]) { Task { await model.reviewLast() } },
                Control("Date stamp", part: "key2", frame: keys[2]) { model.dateStampOn.toggle() },
                Control("Self-timer", part: "key3", frame: keys[3]) { Task { await model.selfTimer(seconds: 10) } },
                .flashSlide(track: track, touch: track.insetBy(dx: -4, dy: -3), model: model),
            ], poses: ["knob": model.flashOn ? knobOn : knobOff], flashPart: "knob") {
                let navy = Color(red: 0.12, green: 0.16, blue: 0.32)
                Mark.text("ARGENTA 2.0", at: pt(finder.housing.maxX + 20, 9), size: 4.2, u: u, weight: .heavy, color: navy)
                Mark.text("DIGITAL STILL CAMERA", at: pt(finder.housing.maxX + 19, 13.7), size: 2, u: u, color: navy)
                Mark.symbol("bolt.slash.fill", at: pt(track.minX - 3.5, track.midY), size: 2.6, u: u)
                Mark.symbol("bolt.fill", at: pt(track.maxX + 3.5, track.midY), size: 2.6, u: u)
                ForEach(Array(zip(["FLIP", "PLAY", "DATE", "TIMER"], keys)), id: \.0) { caption, key in
                    Mark.text(caption, at: pt(key.maxX + 7, key.midY), size: 3.1, u: u, weight: .heavy, color: navy)
                }
                Mark.symbol("arrow.triangle.2.circlepath.camera.fill", at: pt(keys[0].midX, keys[0].midY), size: 3.5, u: u, color: navy)
                Mark.symbol("play.fill", at: pt(keys[1].midX, keys[1].midY), size: 3.5, u: u, color: navy)
                Mark.symbol("calendar", at: pt(keys[2].midX, keys[2].midY), size: 3.5, u: u, color: navy)
                Mark.symbol("timer", at: pt(keys[3].midX, keys[3].midY), size: 3.5, u: u, color: navy)
                Mark.symbol("minus.magnifyingglass", at: pt(wide.midX, wide.midY), size: 3.5, u: u, color: navy)
                Mark.symbol("plus.magnifyingglass", at: pt(tele.midX, tele.midY), size: 3.5, u: u, color: navy)
                Mark.text("W", at: pt(wide.midX, wide.maxY + 2.8), size: 2.6, u: u, weight: .heavy, color: BodyPalette.ink)
                Mark.text("T", at: pt(tele.midX, tele.maxY + 2.8), size: 2.6, u: u, weight: .heavy, color: BodyPalette.ink)
                Mark.text("4 × AA", at: pt(grip + 15.5, 83), size: 2.6, u: u, color: BodyPalette.ink.opacity(0.75))
            } live: {
                ScreenAt(model: model, frame: lcd, u: u, style: Self.style)
                if let window = finder.window { FinderPeek(model: model, frame: window, u: u) }
                // The flash-ready lamp blinks while the flash charges.
                ChargeLamp(on: model.flashOn, charging: model.flashIsCharging, size: u * 2.2)
                    .position(x: (track.maxX + 9) * u, y: track.midY * u)
            }
        }
    }
}

/// An orange lamp that blinks while a flash charges, then stays lit.
struct ChargeLamp: View {
    var on: Bool
    var charging: Bool
    var size: CGFloat

    var body: some View {
        Group {
            if on && charging {
                TimelineView(.periodic(from: .now, by: 0.22)) { tick in
                    lamp(lit: Int(tick.date.timeIntervalSinceReferenceDate / 0.22).isMultiple(of: 2))
                }
            } else {
                lamp(lit: on)
            }
        }
        .accessibilityLabel(!on ? "Flash off" : charging ? "Flash charging" : "Flash ready")
    }

    private func lamp(lit: Bool) -> some View {
        let face = lit ? [Color.yellow, .orange, .brown] : [Color(white: 0.28), Color(white: 0.12), .black]
        return Circle()
            .fill(RadialGradient(colors: face, center: .topLeading, startRadius: 0, endRadius: size))
            .overlay(Circle().strokeBorder(.black.opacity(0.45), lineWidth: size * 0.07))
            .shadow(color: lit ? .orange : .clear, radius: size * 0.55)
            .frame(width: size, height: size)
    }
}

/// "FunSnap 27": a single-use camera. Printed card wrapped round black plastic, a peephole finder,
/// a film wheel and a flash button. No screen, no review, no zoom.
struct Disposable3DBody: View {
    let model: CameraModel
    @State private var handle = BodyHandle()
    private static let finder = ScreenStyle(logo: "", tagline: "", badge: "", corner: 0.5)
    private static let windTravel: CGFloat = 1.9
    private static let red = Color(red: 0.82, green: 0.10, blue: 0.08), green = Color(red: 0.05, green: 0.50, blue: 0.30)

    var body: some View {
        BodyStage { ctx in
            let u = ctx.unit, W = ctx.size.width / u
            // The body is black plastic. A printed card sleeve is wrapped over it, cut away along the top.
            let strip: CGFloat = 31, top: CGFloat = 0, card: CGFloat = 0.75
            let wheel = pt(W - 35, 12.5), shutter = pt(W - 11.5, 12.5)
            // Clear of the wheel's slot, which is about 23 units wide.
            let counter = box(wheel.x - 22.5, 9, 9.5, 6.8)
            let finderX = min(57, counter.minX - 37)
            let frame = box(finderX, 3.2, 33, 25.2), view = box(finderX + 1.5, 4.6, 30, 22.5)
            let flash = pt(100, 76), timer = box(W - 22, 71.5, 9, 9), flip = box(W - 34, 71.5, 9, 9)
            let label = box(61, 86.5, 21, 9.5)

            Body3D(ctx: ctx, id: "disposable", title: "FunSnap 27", font: "ArialRoundedMTBold", handle: handle, turnAround: { Task { await model.flipCamera() } }, build: { W, hole in
                let plastic = Studio.matte(grey(0.05), roughness: 0.5)
                var sleeve = Part.rect("", box(-4, strip, W + 8, 100 - strip + 6), corner: 0.6, depth: card, chamfer: 0.3,
                                       Studio.card(rgb(0.99, 0.80, 0.10)), well: nil)
                sleeve.edge = Studio.cardEdge()
                return (plastic, [
                    // The black plastic is scooped where the thumb reaches the wheel and dished under the shutter.
                    .dish(box(wheel.x - 15.5, 1.5, 31, 22.5), corner: 8, depth: 2.0, slope: 5),
                    .dish(at: shutter, radius: 9.5, depth: 1.6, slope: 4),
                    .pillow(width: W, height: 1.6, crown: 9),
                    sleeve,
                    // Where the sleeve's two ends overlap and are glued: a second thickness of card down one side.
                    .seam(from: pt(W - 9, strip + 0.6), to: pt(W - 9, 103), width: 0.22, lift: card),
                    // A price label someone stuck on, not quite straight in spirit.
                    .rect("", label, corner: 0.5, depth: 0.1, chamfer: 0.04, Studio.sticker(), well: nil, lift: card),
                    // A band of green ink across the card. Scene y runs upward, so the outline is drawn that way.
                    Part(name: "", shape: .path({
                        let path = UIBezierPath()
                        path.move(to: CGPoint(x: -W / 2 - 2, y: -16))
                        path.addCurve(to: CGPoint(x: W / 2 + 2, y: 0), controlPoint1: CGPoint(x: -W * 0.2, y: 2), controlPoint2: CGPoint(x: W * 0.1, y: -26))
                        path.addLine(to: CGPoint(x: W / 2 + 2, y: -52)); path.addLine(to: CGPoint(x: -W / 2 - 2, y: -52)); path.close()
                        return path
                    }()), at: pt(W / 2, 50), depth: 0.04, chamfer: 0, material: Studio.card(rgb(0.05, 0.46, 0.27)), lift: card),
                    // The camera hole reads as the cap of the film spool.
                    .pill("", hole.insetBy(dx: -2, dy: -2), depth: 0.9, chamfer: 0.45, Studio.matte(grey(0.10), roughness: 0.4), well: nil, lift: top),
                    // A bright bezel round the glass, so the hole reads as a lens and not a gap.
                    .pill("", hole.insetBy(dx: -0.7, dy: -0.7), depth: 0.35, chamfer: 0.15, Studio.chrome(spun: false), well: nil, lift: top + 0.9),
                    .pill("", hole, depth: 0.5, chamfer: 0.2, Studio.void(), well: nil, lift: top + 0.9),
                    .rect("", frame, corner: 1.2, depth: 0.9, chamfer: 0.4, Studio.gloss(), well: nil, lift: top),
                    // The moulded hood round the finder.
                    .hood(round: frame, wall: 2.2, corner: 1.2, depth: 2.4, chamfer: 1.1, Studio.matte(grey(0.06), roughness: 0.6), lift: top),
                    .rect("", counter, corner: 1, depth: 0.5, chamfer: 0.25, Studio.gloss(), lift: top),
                    Part(name: "wheel", shape: .roller(length: 7.5, radius: 22), at: wheel, material: Studio.matte(grey(0.26), roughness: 0.4), lift: top),
                    .disc("shutter", at: shutter, radius: 5.6, depth: 2.2, chamfer: 1.0, Studio.matte(grey(0.62), roughness: 0.45), lift: top),
                    // The buttons are part of the plastic body and poke through holes punched in the card.
                    .disc("flash", at: flash, radius: 6.6, depth: 2.2, chamfer: 1.2, Studio.glossy(rgb(0.82, 0.08, 0.06)), well: 0.9, lift: card),
                    .disc("timer", at: pt(timer.midX, timer.midY), radius: 4.3, depth: 1.6, chamfer: 1.0, Studio.rubber(grey(0.10)), well: 0.7, lift: card),
                    .disc("flip", at: pt(flip.midX, flip.midY), radius: 4.3, depth: 1.6, chamfer: 1.0, Studio.rubber(grey(0.10)), well: 0.7, lift: card),
                ])
            }, controls: [
                .shutter(part: "shutter", at: shutter, radius: 6.5, model: model),
                Control("Flash", part: "flash", at: flash, radius: 7) { model.flashOn.toggle() },
                Control("Self-timer", part: "timer", frame: timer) { Task { await model.selfTimer(seconds: 10) } },
                Control("Front camera", part: "flip", frame: flip) { Task { await model.flipCamera() } },
                // Winding the film on: about a thumb-stroke and a half, clicking as it goes, until it stops.
                .wheel("Film wheel", part: "wheel", frame: box(wheel.x - 12, wheel.y - 5.5, 24, 11),
                       turned: { model.wind(by: Double(abs($0) / Self.windTravel)) }, clicked: { Feedback.windClick() }),
            ], flashPart: "flash") {
                Mark.text("EXP.", at: pt(counter.midX, wheel.y + 7.6), size: 1.8, u: u, color: Color(white: 0.5))

                Text("FunSnap").font(.system(size: u * 13, weight: .black, design: .rounded).italic()).fixedSize()
                    .foregroundStyle(Self.red)
                    .position(x: 35 * u, y: 46 * u)
                Text("27").font(.system(size: u * 17, weight: .black, design: .rounded)).foregroundStyle(.white)
                    .position(x: 18 * u, y: 79 * u)
                Mark.text("EXPOSURES", at: pt(43, 76), size: 3.6, u: u, weight: .heavy, color: .white)
                Mark.text("WITH FLASH · ISO 400", at: pt(44.3, 81.5), size: 2.3, u: u, color: .white)
                VStack(alignment: .leading, spacing: u * 1.3) {
                    Text("HOW TO USE").font(.system(size: u * 2.4, weight: .heavy))
                    Text("1  Frame your picture.")
                    Text("2  Indoors? Press the flash button.")
                    Text("3  Wind by hand or just press to shoot.")
                }
                .font(.system(size: u * 2.2, weight: .semibold)).foregroundStyle(Color(white: 0.1)).fixedSize()
                .position(x: (W - 40) * u, y: 49 * u)
                Barcode(u: u).position(x: label.midX * u, y: label.midY * u)
                Mark.symbol("bolt.fill", at: flash, size: 5, u: u, color: .white)
                Mark.symbol("timer", at: pt(timer.midX, timer.midY), size: 3, u: u, color: .white)
                Mark.symbol("arrow.triangle.2.circlepath.camera.fill", at: pt(flip.midX, flip.midY), size: 2.6, u: u, color: .white)
            } live: {
                ScreenAt(model: model, frame: view, u: u, style: Self.finder, bare: true)
                Mark.backlitBolt(at: flash, size: 5, u: u, on: model.flashOn)
                let remaining = 27 - model.exposures(on: "disposable") % 28
                Text("\(remaining)")
                    .font(.system(size: u * 4, weight: .heavy, design: .rounded)).monospacedDigit()
                    .foregroundStyle(Color(white: 0.12))
                    .contentTransition(.numericText(countsDown: true))
                    .animation(.snappy(duration: 0.3), value: remaining)
                    .frame(width: (counter.width - 1) * u, height: (counter.height - 1) * u)
                    .background(LinearGradient(colors: [Color(white: 0.45), Color(white: 0.93), Color(white: 0.74)],
                                               startPoint: .top, endPoint: .bottom))
                    .clipShape(RoundedRectangle(cornerRadius: u * 0.6))
                    .position(x: counter.midX * u, y: counter.midY * u)
                    .accessibilityLabel("\(remaining) exposures remaining")
                ChargeLamp(on: model.flashOn, charging: model.flashIsCharging, size: u * 2.6)
                    .position(x: flash.x * u, y: (flash.y - 10) * u)
                Mark.text(!model.flashOn ? "PUSH FOR FLASH" : model.flashIsCharging ? "CHARGING" : "FLASH READY",
                          at: pt(flash.x, flash.y + 10.5), size: 1.9, u: u, weight: .heavy, color: .white)
                // The wheel's label lights up when the film needs winding on.
                Mark.text("‹ WIND", at: pt(wheel.x, wheel.y + 7.8), size: 2.2, u: u, weight: .heavy,
                          color: model.needsWinding ? Color(red: 1.0, green: 0.35, blue: 0.2) : Color(white: 0.5))
            }
            .onChange(of: model.automaticWinding) { old, new in
                handle.turn("wheel", by: -Self.windTravel * CGFloat(new - old), roller: true)
                Feedback.windClick()
            }
        }
    }
}

/// A printed bar code with its digits, for a stuck-on label.
private struct Barcode: View {
    var u: CGFloat
    private static let bars: [CGFloat] = [1, 1, 2, 1, 3, 1, 1, 2, 2, 1, 1, 3, 1, 2, 1, 1, 3, 2, 1, 1, 2, 1, 1, 3, 1, 1, 2, 1, 2, 1, 1]

    var body: some View {
        VStack(spacing: u * 0.5) {
            HStack(spacing: 0) {
                ForEach(Array(Self.bars.enumerated()), id: \.offset) { index, width in
                    Rectangle().fill(index.isMultiple(of: 2) ? Color(white: 0.08) : .clear).frame(width: width * u * 0.34)
                }
            }
            .frame(height: u * 4.6)
            Text("0 27400 19960 3").font(.custom("Courier-Bold", fixedSize: u * 1.5)).foregroundStyle(Color(white: 0.1))
        }
    }
}

/// "Popprint": an instant-print camera in glossy pastel plastic, with a square finder in the film door.
struct Instant3DBody: View {
    let model: CameraModel
    @State private var handle = BodyHandle()
    private static let finder = ScreenStyle(logo: "", tagline: "", badge: "", corner: 1)
    private static let coral = Color(red: 0.98, green: 0.45, blue: 0.42), mintDark = Color(red: 0.13, green: 0.33, blue: 0.30)

    var body: some View {
        BodyStage { ctx in
            let u = ctx.unit, W = ctx.size.width / u
            let door = box(29, 8, 64, 86), frame = box(39.2, 20, 43.6, 43.6), view = box(41, 21.8, 40, 40)
            let counter = box(77, 78, 9.5, 6.8)
            let rx = W - 27, shutter = pt(rx, 31), timer = pt(rx - 7.5, 78), flip = pt(rx + 7.5, 78)
            let track = box(rx - 6.5, 55, 13, 4.8)
            let knobOff = pt(track.minX + 3.4, track.midY), knobOn = pt(track.maxX - 3.4, track.midY)

            Body3D(ctx: ctx, id: "instant", title: "Popprint", font: "ArialRoundedMTBold", handle: handle, turnAround: { Task { await model.flipCamera() } }, build: { W, hole in
                let cream = Studio.glossy(rgb(0.97, 0.94, 0.84)), mint = Studio.glossy(rgb(0.60, 0.86, 0.78))
                var parts = Part.finder(Finder(hole: hole, window: false), housing: cream)
                parts += [
                    // The slot the print comes out of: a raised lip with a dark mouth, not a line drawn on the body.
                    .rect("", box(W * 0.42 - 33, 0.8, 66, 5.2), corner: 2.4, depth: 1.0, chamfer: 0.7, mint, well: 0.3),
                    .rect("", box(W * 0.42 - 31, 2.4, 62, 2.0), corner: 1.0, depth: 0.05, chamfer: 0, Studio.matte(grey(0.0), roughness: 0.95), well: nil, lift: 1.0),
                    .rect("", door, corner: 5, depth: 2.2, chamfer: 0.9, cream, well: 0.4),
                    .rect("", frame, corner: 1.6, depth: 0.8, chamfer: 0.4, Studio.gloss(), well: nil, lift: 2.2),
                    // The finder's hood: a deep soft wall to shade the glass, as these cameras had.
                    .hood(round: frame, wall: 3.6, corner: 1.6, depth: 3.0, chamfer: 1.5, Studio.matte(rgb(0.17, 0.16, 0.15), roughness: 0.7), lift: 2.2),
                    .rect("", counter, corner: 1, depth: 0.5, chamfer: 0.25, Studio.gloss(), well: nil, lift: 2.2),
                    .disc("shutter-ring", at: shutter, radius: 12.5, depth: 1.6, chamfer: 0.9, cream, well: 0.6),
                    .disc("shutter", at: shutter, radius: 9.6, depth: 3.6, chamfer: 2.2, Studio.glossy(rgb(0.98, 0.42, 0.40)), well: nil),
                    .rect("", track, corner: 2.4, depth: 0.05, chamfer: 0, Studio.rubber(), well: 0.3),
                    .rect("knob", box(knobOff.x - 2.8, knobOff.y - 1.9, 5.6, 3.8), corner: 0.9, depth: 1.4, chamfer: 0.5, cream, well: nil),
                    .disc("timer", at: timer, radius: 4.6, depth: 1.5, chamfer: 0.8, cream),
                    .disc("flip", at: flip, radius: 4.6, depth: 1.5, chamfer: 0.8, cream),
                    // Two bands of colour moulded across the film door, and the catch that holds it shut.
                    .rect("", box(door.minX + 7, 68.6, door.width - 14, 1.3), corner: 0.3, depth: 0.12, chamfer: 0.05, Studio.glossy(rgb(0.98, 0.42, 0.40)), well: nil, lift: 2.2),
                    .rect("", box(door.minX + 7, 70.5, door.width - 14, 1.3), corner: 0.3, depth: 0.12, chamfer: 0.05, Studio.glossy(rgb(0.30, 0.62, 0.55)), well: nil, lift: 2.2),
                    .rect("", box(door.maxX - 1.2, 44, 4.4, 12), corner: 1.6, depth: 1.9, chamfer: 0.9, cream, well: 0.3),
                ]
                // The body's own shape: a hollow the shutter sits in, a swell under the film door, and a thumb rest.
                parts += [
                    .dish(box(shutter.x - 19, shutter.y - 19, 38, 38), corner: 19, depth: 2.2, slope: 7),
                    .swell(door.insetBy(dx: 1.5, dy: 1.5), corner: 5, height: 1.6, spread: 6),
                    .mound(box(rx - 16, 68, 32, 21), corner: 9, height: 1.2, crown: 7),
                    .pillow(width: W, height: 2.4, crown: 13),
                ]
                // A patch of raised dots where the right hand grips.
                for row in 0..<14 {
                    for column in 0..<3 {
                        parts.append(Part(name: "", shape: .bump(0.8), at: pt(W - 9.5 + CGFloat(column) * 2.6 + (row.isMultiple(of: 2) ? 0 : 1.3), 22 + CGFloat(row) * 2.6),
                                          material: Studio.matte(rgb(0.50, 0.78, 0.70))))
                    }
                }
                _ = 0
                for rib in 0..<3 {
                    parts.append(.rect("", box(door.minX + 14, door.minY + 4.5 + CGFloat(rib) * 1.9, door.width - 28, 0.55), corner: 0.25, depth: 0.4, chamfer: 0.15, cream, well: nil, lift: 2.2))
                }
                                parts += Part.screw(at: CGPoint(x: 10, y: 94), radius: 1.0, angle: 0.9) + Part.screw(at: CGPoint(x: W - 10, y: 94), radius: 1.0, angle: 0.1)
                return (mint, parts)
            }, controls: [
                .shutter(part: "shutter", at: shutter, radius: 12, model: model),
                .flashSlide(track: track, touch: track.insetBy(dx: -5, dy: -4), model: model),
                Control("Self-timer", part: "timer", at: timer, radius: 6) { Task { await model.selfTimer(seconds: 10) } },
                Control("Front camera", part: "flip", at: flip, radius: 6) { Task { await model.flipCamera() } },
            ], poses: ["knob": model.flashOn ? knobOn : knobOff], flashPart: "knob") {
                Text("Popprint").font(.system(size: u * 6, weight: .black, design: .rounded).italic()).fixedSize()
                    .foregroundStyle(Self.coral).position(x: (door.minX + 20) * u, y: (door.maxY - 8.5) * u)
                Mark.text("PRINTS LEFT", at: pt(counter.midX, counter.maxY + 2.7), size: 2.0, u: u, color: Color(white: 0.3))
                Mark.symbol("sun.max.fill", at: pt(track.minX - 3.5, track.midY), size: 2.6, u: u, color: Self.mintDark)
                Mark.symbol("bolt.fill", at: pt(track.maxX + 3.5, track.midY), size: 2.6, u: u, color: Self.mintDark)
                Mark.text("OUTDOORS · INDOORS", at: pt(rx, track.maxY + 3.6), size: 2.1, u: u, weight: .heavy, color: Self.mintDark)
                Mark.symbol("timer", at: timer, size: 3.2, u: u, color: Self.mintDark)
                Mark.symbol("arrow.triangle.2.circlepath.camera.fill", at: flip, size: 2.7, u: u, color: Self.mintDark)
            } live: {
                FlashSwitchLight(track: track, u: u, on: model.flashOn)
                ScreenAt(model: model, frame: view, u: u, style: Self.finder, bare: true)
                Mark.text("\(10 - model.exposures(on: "instant") % 11)", at: pt(counter.midX, counter.midY), size: 4, u: u, weight: .heavy, color: Color(white: 0.92))
                    .contentTransition(.numericText(countsDown: true))
                    .animation(.snappy(duration: 0.35), value: model.frameCount)
            }
        }
    }
}

/// "Pocketron": a turn-of-the-century handheld games console with its camera cartridge plugged in, the
/// kind that took tiny four-shade pictures. Held sideways as it always was: a screen in the middle, a
/// cross pad under the left thumb, two round buttons under the right, and the cartridge's swivelling
/// eyeball lens poking out of the top. A takes the picture and B looks at the last one, as on the real
/// thing; Select swings the eyeball round to face you. It has no flash, because it never did.
/// (The id is an old one, kept so that pictures already taken in this slot still know their camera.)
struct Handheld3DBody: View {
    let model: CameraModel
    @State private var handle = BodyHandle()
    private static let style = ScreenStyle(logo: "pocketron", tagline: "SNAPCART", badge: "2BIT", counterPrefix: "PHOTO ",
                                           ink: Color(red: 0.86, green: 0.92, blue: 0.72), corner: 0.2, extra: "30 SHOTS", font: "Courier-Bold", symbols: .blocky)
    private static let legend = Color(red: 0.80, green: 0.78, blue: 0.92)

    var body: some View {
        BodyStage { ctx in
            let u = ctx.unit, W = ctx.size.width / u
            let hole = ctx.hole.applying(CGAffineTransform(scaleX: 1 / u, y: 1 / u))
            let lcd = box(W / 2 - 30, 29.5, 60, 45), bezel = lcd.insetBy(dx: -6, dy: -5.5)
            // The thumbs fall half way between the screen and each end.
            let lx = max(17, bezel.minX / 2), rx = min(W - 17, (bezel.maxX + W) / 2)
            let pad = pt(lx, 55), arm: CGFloat = 8.6, thick: CGFloat = 5.6
            let cross = CrossPad(centre: pad, reach: arm + 3, middle: 1.2)
            let a = pt(rx + 6.2, 49.5), b = pt(rx - 6.2, 57.5)
            let select = box(lx - 9.5, 80, 8, 3.4), start = box(lx + 1.5, 80, 8, 3.4)
            let eye = pt(hole.midX, hole.midY), eyeRadius = max(hole.width, hole.height) / 2 + 2.6
            // The cartridge stops short of the screen's surround; it never lies over it.
            let cart = box(eye.x - eyeRadius - 3, -4, eyeRadius * 2 + 30, eye.y + eyeRadius + 2.5)

            Body3D(ctx: ctx, id: "flip-phone", title: "Pocketron", font: "Futura-Bold", handle: handle, turnAround: { Task { await model.flipCamera() } }, build: { W, hole in
                let shell = Studio.glossy(rgb(0.33, 0.27, 0.62))
                let grey = Studio.matte(rgb(0.56, 0.56, 0.60), roughness: 0.6)
                let button = Studio.glossy(rgb(0.66, 0.64, 0.74))
                let dark = Studio.matte(rgb(0.13, 0.13, 0.16), roughness: 0.65)
                var parts: [Part] = [
                    // The cartridge standing out of the slot in the top edge, and its eyeball.
                    .rect("", cart, corner: 3, depth: 1.6, chamfer: 0.7, grey, well: 0.4),
                    .disc("", at: eye, radius: eyeRadius, depth: 1.2, chamfer: 0.9, Studio.matte(rgb(0.20, 0.20, 0.23), roughness: 0.5), well: 0.5, lift: 1.6),
                    .pill("", hole, depth: 0.4, chamfer: 0.2, Studio.void(), well: nil, lift: 2.8),
                    // The right shoulder button, peeping over the top edge.
                    .rect("", box(W - 34, -4, 28, 7), corner: 2.5, depth: 1.0, chamfer: 0.6, grey, well: 0.3),
                    .rect("", bezel, corner: 4, depth: 0.9, chamfer: 0.5, Studio.gloss(rgb(0.03, 0.03, 0.05), roughness: 0.2), well: 0.4),
                    // The cross pad: one moulding, two bars.
                    .rect("pad", box(pad.x - arm, pad.y - thick / 2, arm * 2, thick), corner: 1.1, depth: 1.5, chamfer: 0.6, dark, well: 0.45),
                    .rect("pad-up", box(pad.x - thick / 2, pad.y - arm, thick, arm * 2), corner: 1.1, depth: 1.5, chamfer: 0.6, dark, well: 0.45),
                    .disc("a", at: a, radius: 5.2, depth: 1.5, chamfer: 0.8, button, well: 0.5),
                    .disc("b", at: b, radius: 5.2, depth: 1.5, chamfer: 0.8, button, well: 0.5),
                    .pill("select", select, depth: 0.8, chamfer: 0.4, Studio.rubber(rgb(0.30, 0.30, 0.34)), well: 0.35),
                    .pill("start", start, depth: 0.8, chamfer: 0.4, Studio.rubber(rgb(0.30, 0.30, 0.34)), well: 0.35),
                    // The power lamp.
                    .disc("", at: pt(bezel.minX - 4, bezel.minY + 5), radius: 0.9, depth: 0.3, chamfer: 0.2, Studio.glossy(rgb(0.25, 0.85, 0.30), lift: 0.3), well: 0.2),
                ]
                // The speaker: slanted rows of holes under the right thumb.
                for row in 0..<4 { for column in 0..<4 where !(row == 0 && column == 3) && !(row == 3 && column == 0) {
                    parts.append(Part(name: "", shape: .bump(0.75), at: pt(rx - 4.5 + CGFloat(column) * 3 + CGFloat(row) * 0.8, 70 + CGFloat(row) * 3), material: dark))
                } }
                parts += Part.screw(at: pt(4, 95), radius: 0.8, angle: 0.6) + Part.screw(at: pt(W - 4, 95), radius: 0.8, angle: 2.0)
                // A handheld's shell: the cross and the buttons sit in dishes, the screen on a rise, and the
                // ends are full where the hands close round them.
                parts += [
                    .dish(at: pad, radius: 14, depth: 1.8, slope: 5),
                    .dish(box(min(a.x, b.x) - 9.5, min(a.y, b.y) - 9.5, abs(a.x - b.x) + 19, abs(a.y - b.y) + 19), corner: 10, depth: 1.6, slope: 5),
                    .swell(bezel, corner: 4.5, height: 1.3, spread: 6),
                    .pillow(width: W, height: 3.0, crown: 16),
                ]
                return (shell, parts)
            }, controls: [
                .shutter(part: "a", at: a, radius: 6.2, model: model),
                Control("Review last picture", part: "b", at: b, radius: 6.2) { Task { await model.reviewLast() } },
                cross.arm(.up, "T", part: "pad-up") {}.zooms(.closer, model),
                cross.arm(.down, "W", part: "pad-up") {}.zooms(.wider, model),
                // Left and right do the same again, and are said only once.
                cross.arm(.left, "Zoom out", part: "pad") {}.zooms(.wider, model).silent,
                cross.arm(.right, "Zoom in", part: "pad") {}.zooms(.closer, model).silent,
                Control("Front camera", part: "select", frame: select.insetBy(dx: -1, dy: -2.5)) { Task { await model.flipCamera() } },
                Control("Self-timer", part: "start", frame: start.insetBy(dx: -1, dy: -2.5)) { Task { await model.selfTimer(seconds: 10) } },
            ]) {
                Mark.text("POCKETRON", at: pt(bezel.midX, bezel.maxY - 2.6), size: 2.3, u: u, weight: .heavy, color: Color(white: 0.72))
                Mark.text("SNAPCART", at: pt(cart.maxX - 13, cart.maxY - 5), size: 2.6, u: u, weight: .black, color: Color(white: 0.16))
                Mark.text("POCKET CAMERA", at: pt(cart.maxX - 13, cart.maxY - 9.5), size: 1.5, u: u, weight: .bold, color: Color(white: 0.2))
                Mark.text("A", at: pt(a.x + 7.4, a.y + 4.6), size: 3, u: u, weight: .heavy, color: Self.legend)
                Mark.symbol("camera.fill", at: a, size: 3.2, u: u, color: Color(white: 0.2).opacity(0.75))
                Mark.symbol("play.fill", at: b, size: 2.6, u: u, color: Color(white: 0.2).opacity(0.75))
                Mark.text("B", at: pt(b.x + 7.4, b.y + 4.6), size: 3, u: u, weight: .heavy, color: Self.legend)
                Mark.text("SELECT", at: pt(select.midX, select.maxY + 2.6), size: 1.6, u: u, weight: .bold, color: Self.legend)
                Mark.text("START", at: pt(start.midX, start.maxY + 2.6), size: 1.6, u: u, weight: .bold, color: Self.legend)
                Mark.text("POWER", at: pt(bezel.minX - 4, bezel.minY + 8.2), size: 1.3, u: u, weight: .bold, color: Self.legend)
            } live: {
                ScreenAt(model: model, frame: lcd, u: u, style: Self.style)
            }
        }
    }
}

/// "TapeMate DV": a tape camcorder in photo mode. A fold-out screen on hinges, a deep rubber eyecup,
/// and a tall zoom rocker beside a big photo button.
struct Camcorder3DBody: View {
    let model: CameraModel
    @State private var handle = BodyHandle()

    private var style: ScreenStyle {
        ScreenStyle(logo: "TAPEMATE", tagline: "DIGITAL TAPE · PHOTO MODE", badge: model.status == .recording ? "DV" : "PHOTO", counterPrefix: "DV-", corner: 0.5,
                    extra: String(format: "0:%02d:%02d", (model.frameCount * 7) / 60, (model.frameCount * 7) % 60), font: "Courier-Bold", symbols: .tape)
    }

    var body: some View {
        BodyStage { ctx in
            let u = ctx.unit, W = ctx.size.width / u
            let panel = box(27, 7, 74, 64), lcd = box(31.5, 11.5, 65, 48.75)
            let keys = (0..<5).map { box(panel.minX + CGFloat($0) * (panel.width - 12.4) / 4, 77, 12.4, 6.4) }
            let rx = (panel.maxX + W - 4) / 2
            let tele = box(rx - 15, 26, 10.5, 14), wide = box(rx - 15, 41, 10.5, 14)
            let photo = pt(rx + 8, 40.5)

            Body3D(ctx: ctx, id: "camcorder", title: "TapeMate DV", font: "Futura-Medium", handle: handle, turnAround: { Task { await model.flipCamera() } }, build: { W, hole in
                let body = Studio.matte(grey(0.13), roughness: 0.5), polished = Studio.chrome(spun: false)
                var parts: [Part] = [
                    // A deep rubber eyecup.
                    .pill("", hole.insetBy(dx: -4.5, dy: -4.5), depth: 3.2, chamfer: 2.4, Studio.rubber(), well: 0.5),
                    .pill("", hole.insetBy(dx: -0.7, dy: -0.7), depth: 0.4, chamfer: 0.15, Studio.chrome(spun: false), well: nil, lift: 3.2),
                    .pill("", hole, depth: 0.6, chamfer: 0.2, Studio.void(), well: nil, lift: 3.2),
                    // The fold-out screen panel and its hinge barrels.
                    .rect("", box(panel.minX - 3.4, 17, 3.4, 13), corner: 1.2, depth: 2.6, chamfer: 1.1, Studio.brushed(grey(0.72)), well: nil),
                    .rect("", box(panel.minX - 3.4, 47, 3.4, 13), corner: 1.2, depth: 2.6, chamfer: 1.1, Studio.brushed(grey(0.72)), well: nil),
                    .rect("", panel, corner: 3, depth: 2.0, chamfer: 1.0, Studio.brushed(grey(0.72)), well: 0.4),
                    .rect("", lcd.insetBy(dx: -1, dy: -1), corner: 1, depth: 0.3, chamfer: 0.1, Studio.gloss(), well: nil, lift: 2.0),
                    .rect("", tele.union(wide).insetBy(dx: -0.8, dy: -0.8), corner: 5.5, depth: 0.05, chamfer: 0, Studio.rubber(), well: 0.3),
                    .rect("tele", tele, corner: 3.2, depth: 1.8, chamfer: 0.7, Studio.brushed(grey(0.8)), well: nil, lift: 0.1),
                    .rect("wide", wide, corner: 3.2, depth: 1.8, chamfer: 0.7, Studio.brushed(grey(0.8)), well: nil, lift: 0.1),
                ]
                parts += Part.shutter(at: photo, radius: 8.2, collar: polished, button: Studio.chrome())
                for (index, key) in keys.enumerated() { parts.append(.rect("key\(index)", key, corner: 1.6, depth: 1.2, chamfer: 0.6, Studio.rubber(grey(0.07)))) }
                for row in 0..<4 { for column in 0..<7 {
                    parts.append(.disc("", at: pt(rx - 7 + CGFloat(column) * 2.4, 66 + CGFloat(row) * 2.4), radius: 0.55, depth: 0.05, chamfer: 0, Studio.rubber(), well: nil))
                } }
                                parts += Part.screw(at: CGPoint(x: 8, y: 93), angle: 0.3) + Part.screw(at: CGPoint(x: W - 8, y: 93), angle: 1.7)
                // The zoom rocker and the photo button share a hollow for the thumb; the shell is crowned.
                parts += [
                    .dish(box(rx - 19.5, 21, 40, 39), corner: 11, depth: 1.6, slope: 5),
                    .swell(keys[0].union(keys[4]).insetBy(dx: -2, dy: -2), corner: 4, height: 0.8, spread: 4),
                    .pillow(width: W, height: 2.2, crown: 13),
                ]
                return (body, parts)
            }, controls: [
                .shutter(part: "shutter", at: photo, radius: 8.5, model: model),
                Control("T", part: "tele", frame: tele) {}.zooms(.closer, model),
                Control("W", part: "wide", frame: wide) {}.zooms(.wider, model),
                Control("Flash", part: "key0", frame: keys[0]) { model.toggleLight() },
                Control("Date stamp", part: "key1", frame: keys[1]) { model.dateStampOn.toggle() },
                Control("Review last picture", part: "key2", frame: keys[2]) { Task { await model.reviewLast() } },
                Control("Self-timer", part: "key3", frame: keys[3]) { Task { await model.selfTimer(seconds: 10) } },
                Control("Front camera", part: "key4", frame: keys[4]) { Task { await model.flipCamera() } },
            ], flashPart: "key0") {
                let pale = Color(white: 0.78)
                Mark.text("TAPEMATE", at: pt(panel.midX, panel.maxY - 4.6), size: 3, u: u, weight: .heavy, color: Color(white: 0.2))
                Mark.text("TapeMate DV", at: pt(rx, 13), size: 3.2, u: u, weight: .heavy, color: pale)
                Mark.text("T", at: pt(tele.midX, tele.midY), size: 3.2, u: u)
                Mark.text("W", at: pt(wide.midX, wide.midY), size: 3.2, u: u)
                Circle().strokeBorder(Color(red: 0.85, green: 0.1, blue: 0.1), lineWidth: u * 0.8)
                    .frame(width: 13.4 * u, height: 13.4 * u).position(x: photo.x * u, y: photo.y * u)
                Mark.text("PHOTO", at: pt(photo.x, photo.y + 12), size: 2.3, u: u, weight: .heavy, color: pale)
                Mark.text("REC", at: pt(rx - 1, 61), size: 2.2, u: u, weight: .heavy, color: pale)
                ForEach(Array(zip(["LIGHT", "DATE", "PLAY", "TIMER", "FLIP"], zip(["bolt.fill", "calendar", "play.fill", "timer", "arrow.triangle.2.circlepath.camera.fill"], keys))), id: \.0) { caption, pair in
                    Mark.symbol(pair.0, at: pt(pair.1.midX, pair.1.midY), size: 3.5, u: u, color: Color(white: 0.94))
                    Mark.text(caption, at: pt(pair.1.midX, pair.1.maxY + 3.2), size: 2.8, u: u, weight: .heavy, color: Color(white: 0.88))
                }
            } live: {
                ScreenAt(model: model, frame: lcd, u: u, style: style)
                Mark.backlitBolt(at: pt(keys[0].midX, keys[0].midY), size: 3.5, u: u, on: model.flashOn)
                let recording = model.status == .recording
                Circle()
                    .fill(recording ? Color(red: 1, green: 0.15, blue: 0.06) : Color(white: 0.19))
                    .overlay { Circle().strokeBorder(.black.opacity(0.5), lineWidth: u * 0.18) }
                    .frame(width: 2.5 * u, height: 2.5 * u)
                    .shadow(color: recording ? .red.opacity(0.85) : .clear, radius: u * 0.95)
                    .position(x: (rx - 6) * u, y: 61 * u)
                    .accessibilityHidden(true)
            }
        }
    }
}
