import SwiftUI

/// Miniatures of the camera backs, drawn at icon size so their controls stay legible.
struct CameraLookBadge: View {
    let camera: CameraSpec

    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 30, y: size.height / 20)
            let outline = Path(roundedRect: CGRect(x: 0.5, y: 0.5, width: 29, height: 19),
                               cornerRadius: 3)
            let ink = Color(white: 0.12), silver = Color(white: 0.78)
            let glass = Color(red: 0.23, green: 0.31, blue: 0.33)
            func panel(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: Color, radius: CGFloat = 1) {
                context.fill(Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: radius), with: .color(color))
            }
            func button(_ x: CGFloat, _ y: CGFloat, _ diameter: CGFloat, _ color: Color) {
                context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: diameter, height: diameter)), with: .color(color))
            }
            func shell(_ color: Color) { context.fill(outline, with: .color(color)) }
            func screen(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, tint: Color = glass) {
                panel(x, y, w, h, ink)
                panel(x + 1, y + 1, w - 2, h - 2, tint)
            }

            switch camera.body {
            case .pack(let prototype):
                let design = PackBodyDesign(prototype, width: 150)
                shell(Color(uiColor: UIColor(packRGB: design.shell.rgb)))
                let accent = Color(uiColor: UIColor(packRGB: design.accent))
                switch prototype {
                case .blockbuster: panel(22, 1, 7, 18, ink)
                case .storybook:
                    panel(0.7, 4.5, 28.6, 12, Color(uiColor: UIColor(packRGB: 0x154D46)))
                    for x: CGFloat in [9.2, 12.8] { button(x, 1.2, 2.9, ink) }
                case .sitter: panel(1, 0.8, 28, 4, silver)
                case .peel:
                    panel(7.8, 0.5, 14.4, 18.5, Color(uiColor: UIColor(packRGB: 0xFFF1CA)))
                    panel(10, 1.1, 10, 0.9, ink)
                    panel(10, 17.5, 10, 0.7, accent)
                case .attic:
                    panel(0.8, 12.5, 28.4, 6.5, ink)
                    panel(0.8, 12.5, 28.4, 1.6, accent)
                case .spark: button(22, 7, 7, silver)
                case .dreamscape: panel(23, 1, 5.8, 18, .white.opacity(0.7), radius: 2.8)
                case .grindhouse:
                    panel(5, 1, 9, 2.5, .yellow.opacity(0.72))
                    button(3, 5.4, 7.6, ink)
                    button(5.5, 7.9, 2.6, silver)
                case .ember: panel(design.bezel.maxX / 5 + 1, 7, 1, 11, accent)
                case .midnight: panel(0.8, 12, 28.4, 7, ink)
                }
                panel(1.8, 1.2, 3, 3, ink)
                let b = design.bezel
                screen(b.minX / 5, b.minY / 5, b.width / 5, b.height / 5)
                let x = design.shutter.x / 5, y = design.shutter.y / 5
                if prototype == .blockbuster { panel(x - 2, y - 2, 4, 4, accent) }
                else if prototype == .spark { panel(x - 2.6, y - 1.3, 5.2, 2.6, accent) }
                else { button(x - 2, y - 2, 4, accent) }
                for key in design.keys {
                    let dark = prototype == .spark || prototype == .peel
                    panel(key.minX / 5, key.minY / 5, key.width / 5, key.height / 5, dark ? ink : silver)
                }
            case .pinkCompact:
                shell(Color(red: 0.89, green: 0.56, blue: 0.67))
                screen(2.5, 5, 16, 13)
                button(21, 3, 6, silver)
                button(21, 12, 5, silver)
            case .silverBrick:
                shell(silver)
                screen(2.5, 7, 12, 9)
                for y in [7, 10, 13] { panel(16, CGFloat(y), 4, 1.6, ink) }
                panel(23, 2, 4, 15, Color(white: 0.62))
            case .disposable:
                shell(ink)
                panel(1, 7, 28, 12, Color(red: 0.04, green: 0.38, blue: 0.23), radius: 2)
                panel(1, 7, 28, 5, .yellow)
                panel(3, 2, 4, 3, glass)
                panel(20, 2, 5, 3, .gray)
                button(21, 13, 4, .red)
            case .instant:
                shell(Color(red: 0.56, green: 0.82, blue: 0.73))
                panel(7, 2, 13, 16, Color(red: 0.96, green: 0.91, blue: 0.78))
                screen(9, 4, 9, 9)
                panel(9, 14, 9, 1, .pink)
                button(22, 5, 5, .red)
            case .handheld:
                shell(Color(red: 0.34, green: 0.27, blue: 0.63))
                screen(8, 5, 14, 11, tint: Color(red: 0.56, green: 0.65, blue: 0.38))
                panel(2, 9, 5, 1.8, ink)
                panel(3.6, 7.4, 1.8, 5, ink)
                button(23, 11, 2.5, silver)
                button(26, 8, 2.5, silver)
            case .camcorder:
                shell(ink)
                panel(5, 2, 15, 14, silver)
                screen(6, 3, 13, 10)
                button(22, 6, 6, .red)
                button(23, 7, 4, silver)
            case .toy:
                shell(Color(red: 0.10, green: 0.38, blue: 0.94))
                for x in [2, 6] {
                    button(CGFloat(x), 2, 3.6, .yellow)
                    button(CGFloat(x) + 0.7, 2.7, 2.2, ink)
                }
                panel(10, 5, 11, 11, .yellow, radius: 2)
                screen(11, 6, 9, 9)
                button(22, 7, 6, .red)
            case .rangefinder:
                shell(ink)
                panel(1, 1, 28, 5, silver, radius: 2)
                panel(3, 2, 5, 2.5, ink)
                screen(7, 8, 15, 10, tint: .gray)
                button(23, 2, 3, .red)
            case .tough:
                shell(.yellow)
                panel(1, 1, 5, 4, ink)
                screen(4, 5, 15, 12)
                button(21, 3, 5, .orange)
                for y in [10, 14] { panel(21, CGFloat(y), 6, 2.4, ink) }
            case .pointAndShoot:
                shell(Color(red: 0.83, green: 0.72, blue: 0.55))
                screen(11, 2, 8, 5)
                panel(22, 8, 5, 10, ink, radius: 2)
                panel(4, 9, 2, 7, .brown)
                panel(10, 12, 8, 3, glass)
                button(24, 2, 3, silver)
            }
            context.stroke(outline, with: .color(.white.opacity(0.68)), lineWidth: 0.8)
        }
        .frame(width: 27, height: 18)
        .shadow(color: .black.opacity(0.55), radius: 1, y: 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Camera look: \(camera.name)")
        .accessibilityAddTraits(.isImage)
        .allowsHitTesting(false)
    }
}
