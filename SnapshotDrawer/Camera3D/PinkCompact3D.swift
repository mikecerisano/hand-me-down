import SceneKit
import SwiftUI

/// The pink 2008 compact, "PIXIE P80", as a lit 3D object. Proportions follow late-2000s slim compacts:
/// a screen filling most of the back, a mode dial over a four-way pad, zoom and shutter on the top right.
struct PinkCompact3DBody: View {
    let model: CameraModel
    @State private var handle = BodyHandle()
    private static let screenStyle = ScreenStyle(logo: "PIXIE", tagline: "8.1 MEGA PIXELS", badge: "8M", font: "AvenirNext-Bold")

    var body: some View {
        BodyStage { ctx in
            let u = ctx.unit, W = ctx.size.width / u
            let hole = ctx.hole.applying(CGAffineTransform(scaleX: 1 / u, y: 1 / u))
            let finder = Finder(hole: hole, window: true)
            let bezel = CGRect(x: 4, y: max(22, finder.housing.maxY + 1), width: 93, height: 74.5 - max(0, finder.housing.maxY + 1 - 22))
            let lcdHeight = bezel.height - 10
            let lcd = CGRect(x: bezel.midX - lcdHeight * 2 / 3, y: bezel.minY + 3.5, width: lcdHeight * 4 / 3, height: lcdHeight)
            let cx = (bezel.maxX + W - 8) / 2
            // Kept clear of the bottom edge and the screen's rounded corners.
            let dial = CGPoint(x: cx, y: 33.5), pad = CGPoint(x: cx, y: 68.5), arm = 7.6
            let menu = CGPoint(x: cx - 9.5, y: 51.5), home = CGPoint(x: cx + 9.5, y: 51.5)
            let trash = CGPoint(x: cx, y: 87)
            let shutter = CGPoint(x: W - 12, y: 10.5)
            let wide = CGRect(x: W - 44.5, y: 6.7, width: 10.5, height: 7.6), tele = wide.offsetBy(dx: 11.5, dy: 0)

            Body3D(ctx: ctx, id: "pink-compact", title: "PIXIE P80", font: "AvenirNext-DemiBold", handle: handle, turnAround: { Task { await model.flipCamera() } }, build: { W, hole in
                let chrome = Studio.chrome(), polished = Studio.chrome(spun: false)
                let pink = Studio.paint(UIColor(red: 0.90, green: 0.52, blue: 0.64, alpha: 1), roughness: 0.5)
                var parts: [Part] = Part.finder(Finder(hole: hole, window: true), housing: Studio.brushed(UIColor(white: 0.5, alpha: 1)))
                parts += [
                    .rect("", CGRect(x: 5, y: 20.4, width: W - 10, height: 0.28), corner: 0, depth: 0.05, chamfer: 0, Studio.rubber(), well: nil),
                    .rect("bezel", bezel, corner: 3.6, depth: 1.1, chamfer: 0.55, Studio.gloss()),
                    Part(name: "dial", shape: .knurled(11.3, teeth: 72), at: dial, depth: 2.6, material: polished, well: 0.7),
                    .disc("dial-face", at: dial, radius: 9.7, depth: 3.0, chamfer: 0.4, chrome, well: nil),
                    .disc("dial-cap", at: dial, radius: 3.2, depth: 4.4, chamfer: 0.7, chrome, well: nil),
                    .disc("pad", at: pad, radius: 11.3, depth: 1.5, chamfer: 0.9, chrome, well: 0.7),
                    .disc("ok", at: pad, radius: 4.1, depth: 2.4, chamfer: 0.6, chrome, well: nil),
                    .disc("menu", at: menu, radius: 3.2, chrome), .disc("home", at: home, radius: 3.2, chrome),
                    .disc("trash", at: trash, radius: 3.2, chrome),
                    .rect("", wide.union(tele).insetBy(dx: -0.7, dy: -0.7), corner: 4.5, depth: 0.05, chamfer: 0, Studio.rubber(), well: 0.3),
                    .rect("wide", wide, corner: 3.8, depth: 1.5, chamfer: 0.7, polished, well: nil),
                    .rect("tele", tele, corner: 3.8, depth: 1.5, chamfer: 0.7, polished, well: nil),
                ]
                // A long oval release, as slim compacts had.
                parts += [.pill("shutter-collar", CGRect(x: shutter.x - 7.4, y: shutter.y - 4.9, width: 14.8, height: 9.8), depth: 1.5, chamfer: 0.6, polished, well: 0.6),
                          .pill("shutter", CGRect(x: shutter.x - 5.6, y: shutter.y - 3.2, width: 11.2, height: 6.4), depth: 2.4, chamfer: 0.8, Studio.chrome(spun: false), well: nil)]
                for row in 0..<9 { for column in 0..<2 {
                    let x = W - 11 + CGFloat(column) * 3 + (row.isMultiple(of: 2) ? 0 : 1.5)
                    parts.append(Part(name: "", shape: .bump(0.7), at: CGPoint(x: x, y: 40 + CGFloat(row) * 3), material: Studio.matte(UIColor(red: 0.62, green: 0.30, blue: 0.42, alpha: 1))))
                } }
                                // Two case screws along the bottom edge.
                parts += Part.screw(at: CGPoint(x: 101, y: 96), radius: 0.9, angle: 0.3) + Part.screw(at: CGPoint(x: W - 4.5, y: 96), radius: 0.9, angle: 1.2)
                // A slim metal shell is nearly flat: only a shallow tray for the thumb's controls and a faint crown.
                parts += [
                    .dish(CGRect(x: cx - 14.5, y: 19, width: 29, height: 64), corner: 13, depth: 0.9, slope: 5),
                    .pillow(width: W, height: 1.3, crown: 10),
                ]
                return (pink, parts)
            }, controls: [
                .shutter(part: "shutter", at: shutter, radius: 6, model: model),
                Control("W", part: "wide", frame: wide) { model.zoom -= 0.5 },
                Control("T", part: "tele", frame: tele) { model.zoom += 0.5 },
                Control("Framing lines", part: "menu", at: menu, radius: 4.5) { model.showsGrid.toggle() },
                Control("Reset settings", part: "home", at: home, radius: 4.5) { Task { await model.resetSettings() } },
                Control("Flash", part: "pad", at: CGPoint(x: pad.x, y: pad.y - arm), radius: 4.2) { model.flashOn.toggle() },
                Control("Date stamp", part: "pad", at: CGPoint(x: pad.x, y: pad.y + arm), radius: 4.2) { model.dateStampOn.toggle() },
                Control("Review last picture", part: "pad", at: CGPoint(x: pad.x - arm, y: pad.y), radius: 4.2) { Task { await model.reviewLast() } },
                Control("Self-timer", part: "pad", at: CGPoint(x: pad.x + arm, y: pad.y), radius: 4.2) { Task { await model.selfTimer(seconds: 10) } },
                Control("Screen readouts", part: "ok", at: pad, radius: 4.2) { model.showsReadouts.toggle() },
                Control("Front camera", part: "trash", at: trash, radius: 4.5) { Task { await model.flipCamera() } },
                .dial("Mode dial", part: "dial-face", at: dial, radius: 11.3),
            ]) {
                Mark.text("PIXIE P80", at: CGPoint(x: finder.housing.maxX + 14, y: 10.5), size: 3.2, u: u, color: BodyPalette.legend)
                Mark.text("8.1 MEGA PIXELS", at: CGPoint(x: finder.housing.maxX + 37, y: 10.9), size: 2.2, u: u, color: BodyPalette.legend)
                Mark.text("PIXIE", at: CGPoint(x: bezel.midX, y: bezel.maxY - 3.3), size: 3, u: u, weight: .heavy, color: Color(white: 0.75))
                Mark.text("GRID", at: CGPoint(x: menu.x, y: menu.y - 6), u: u, color: BodyPalette.legend)
                Mark.text("RESET", at: CGPoint(x: home.x, y: home.y - 6), u: u, color: BodyPalette.legend)
                Mark.text("W", at: CGPoint(x: wide.midX, y: wide.midY), size: 3.2, u: u)
                Mark.text("T", at: CGPoint(x: tele.midX, y: tele.midY), size: 3.2, u: u)
                Mark.symbol("bolt.fill", at: CGPoint(x: pad.x, y: pad.y - arm), u: u)
                Mark.symbol("calendar", at: CGPoint(x: pad.x, y: pad.y + arm), u: u)
                Mark.symbol("play.rectangle.fill", at: CGPoint(x: pad.x - arm, y: pad.y), u: u)
                Mark.symbol("timer", at: CGPoint(x: pad.x + arm, y: pad.y), u: u)
                Mark.symbol("arrow.triangle.2.circlepath.camera.fill", at: trash, size: 2.1, u: u)
                DialMarks(marks: ["camera.fill", "P", "video.fill", "moon.stars.fill", "person.fill", "mountain.2.fill", "SCN", "heart.fill"],
                          centre: dial, radius: 6.9, u: u)
                Mark.symbol("arrowtriangle.right.fill", at: CGPoint(x: dial.x - 13.4, y: dial.y), size: 1.5, u: u, color: BodyPalette.legend)
            } live: {
                ScreenAt(model: model, frame: lcd, u: u, style: Self.screenStyle)
                // Only the bolt lights up on the shared four-way pad.
                Mark.symbol("bolt.fill", at: CGPoint(x: pad.x, y: pad.y - arm), size: 3.6, u: u,
                            color: Color(red: 1, green: 0.97, blue: 0.68))
                    .shadow(color: .orange, radius: u * 0.35)
                    .shadow(color: .orange, radius: u * 0.9)
                    .opacity(model.flashOn ? 1 : 0)
                    .animation(.easeOut(duration: 0.14), value: model.flashOn)
                    .allowsHitTesting(false).accessibilityHidden(true)
                if let window = finder.window { FinderPeek(model: model, frame: window, u: u) }
            }
        }
    }
}

/// Things printed in a ring on a dial face.
struct DialMarks: View {
    var marks: [String]
    var centre: CGPoint
    var radius: CGFloat
    var u: CGFloat
    var color: Color = BodyPalette.ink.opacity(0.85)

    var body: some View {
        ForEach(Array(marks.enumerated()), id: \.offset) { index, mark in
            let a = Double(index) / Double(marks.count) * 2 * .pi - .pi / 2
            let at = CGPoint(x: centre.x + cos(a) * radius, y: centre.y + sin(a) * radius)
            // Longer marks are set smaller so neighbours on the ring never run together.
            if mark.count <= 4, !mark.contains(".") {
                Mark.text(mark, at: at, size: mark.count >= 3 ? 1.35 : 1.9, u: u, weight: .heavy, color: color)
            } else {
                Mark.symbol(mark, at: at, size: 1.9, u: u, color: color)
            }
        }
    }
}
