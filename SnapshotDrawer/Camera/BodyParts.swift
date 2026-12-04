import SwiftUI

/// Ink colours for lettering printed on camera bodies.
enum BodyPalette {
    static let legend = Color(red: 0.30, green: 0.14, blue: 0.20)
    static let ink = Color(white: 0.13)
}

/// Edge shading and faint pixel rows that make the screen look like a panel set behind glass.
struct LCDGlass: View {
    var cornerRadius: CGFloat

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                // Darkening toward the edges, as the panel sits a little below the glass.
                RoundedRectangle(cornerRadius: cornerRadius).strokeBorder(Color.black.opacity(0.75), lineWidth: 3).blur(radius: 2)
                // The panel sits a step below its surround, and the lamp is up and to the left: so the surround
                // shades the panel along its top and left edges and nowhere else.
                LinearGradient(colors: [.black.opacity(0.55), .clear], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.07))
                LinearGradient(colors: [.black.opacity(0.45), .clear], startPoint: .leading, endPoint: UnitPoint(x: 0.045, y: 0.5))
                // The cover glass picks up a little of the room toward the lamp: a haze with no edge to it,
                // never a drawn stripe.
                LinearGradient(colors: [.white.opacity(0.05), .clear], startPoint: .topLeading, endPoint: UnitPoint(x: 0.55, y: 0.6))
                // And the glass's own edge, lit where it faces the lamp.
                RoundedRectangle(cornerRadius: cornerRadius)
                    .strokeBorder(LinearGradient(colors: [.clear, .clear, .white.opacity(0.3)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.8)
                // Faint pixel rows.
                Canvas { context, size in
                    var y: CGFloat = 0
                    while y < size.height {
                        context.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 0.5)), with: .color(.black.opacity(0.10)))
                        y += 2
                    }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
        .allowsHitTesting(false)
    }
}
