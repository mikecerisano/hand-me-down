import SwiftUI

/// A row of labels that is never cut off: shorter words where it is narrow, and where even those do not fit,
/// as with very large text, a row to slide along. The pinned labels at its end stay in sight whatever slides.
struct Fitted<Full: View, Short: View, Pinned: View>: View {
    let spacing: CGFloat
    @ViewBuilder let full: () -> Full
    @ViewBuilder let short: () -> Short
    @ViewBuilder let pinned: () -> Pinned

    init(spacing: CGFloat, @ViewBuilder _ full: @escaping () -> Full, @ViewBuilder short: @escaping () -> Short,
         @ViewBuilder pinned: @escaping () -> Pinned) {
        self.spacing = spacing
        self.full = full
        self.short = short
        self.pinned = pinned
    }

    var body: some View {
        HStack(spacing: spacing) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: spacing) { full() }
                HStack(spacing: spacing * 0.6) { short() }
                ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: spacing) { short() } }
            }
            HStack(spacing: spacing) { pinned() }.fixedSize().layoutPriority(1)
        }
        .frame(minHeight: 44)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Out of sight, and out of the way of fingers and VoiceOver, but keeping its place.
struct PutAside: ViewModifier {
    let aside: Bool

    func body(content: Content) -> some View {
        content.opacity(aside ? 0 : 1).allowsHitTesting(!aside).accessibilityHidden(aside)
    }
}

/// The end of the negative the print was made from, showing from behind it.
struct Negative: View {
    let picture: CGImage?

    var body: some View {
        HStack(spacing: 8) {
            Color(red: 0.42, green: 0.24, blue: 0.12)
                .overlay {
                    if let picture { Image(decorative: picture, scale: 1).resizable().scaledToFill().colorInvert().opacity(0.75) }
                }
                .frame(width: 34, height: 21).clipped()
            Text("HOLD: ORIGINAL").font(.custom("AvenirNextCondensed-Heavy", size: 12)).tracking(1.6)
                .foregroundStyle(Color(red: 1, green: 0.78, blue: 0.5))
                .lineLimit(1).fixedSize()
        }
        .padding(.horizontal, 9).padding(.top, 9).padding(.bottom, 13)
        .background {
            ZStack(alignment: .top) {
                Color(red: 0.2, green: 0.1, blue: 0.05)
                Canvas { context, size in
                    var x: CGFloat = 5
                    while x < size.width - 5 {
                        context.fill(Path(roundedRect: CGRect(x: x, y: 2.5, width: 5, height: 3.5), cornerRadius: 0.8), with: .color(.black.opacity(0.75)))
                        x += 10
                    }
                }
            }
            .clipShape(UnevenRoundedRectangle(topLeadingRadius: 2, topTrailingRadius: 2))
        }
        .shadow(color: .black.opacity(0.4), radius: 2, y: 1)
    }
}
