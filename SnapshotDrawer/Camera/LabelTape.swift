import SwiftUI

/// A strip of embossed label tape with a word punched into it. Every button in the drawer is one of these.
struct LabelTape: ButtonStyle {
    enum Tape { case black, green, red, blue
        var color: Color {
            switch self {
            case .black: Color(white: 0.09)
            case .green: Color(red: 0.07, green: 0.36, blue: 0.24)
            case .red: Color(red: 0.70, green: 0.10, blue: 0.09)
            case .blue: Color(red: 0.08, green: 0.22, blue: 0.52)
            }
        }
    }
    var tape = Tape.black
    var size: CGFloat = 16
    var lean = 0.0
    /// The tape keeps its size. The area that answers a finger is never smaller than this.
    var minimumHitHeight: CGFloat? = 44

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .modifier(Taped(tape: tape, size: size, lean: lean))
            .frame(minWidth: minimumHitHeight, minHeight: minimumHitHeight)
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(.spring(duration: 0.2, bounce: 0.4), value: configuration.isPressed)
    }
}

/// The look of embossed label tape, for buttons and for headings.
struct Taped: ViewModifier {
    var tape = LabelTape.Tape.black
    var size: CGFloat = 16
    var lean = 0.0

    func body(content: Content) -> some View {
        content
            .font(.custom("AvenirNextCondensed-Heavy", size: size)).tracking(size * 0.15)
            .lineLimit(1).fixedSize()
            .foregroundStyle(.white)
            // Raised letters: lit from above, shaded below.
            .shadow(color: .black.opacity(0.7), radius: 0, y: 1)
            .padding(.horizontal, size * 0.7).padding(.vertical, size * 0.4)
            .background {
                ZStack {
                    tape.color
                    LinearGradient(colors: [.white.opacity(0.22), .clear, .black.opacity(0.18)], startPoint: .top, endPoint: .bottom)
                }
                .clipShape(RoundedRectangle(cornerRadius: 2))
            }
            .shadow(color: .black.opacity(0.4), radius: 2, y: 1.5)
            .rotationEffect(.degrees(lean))
    }
}
