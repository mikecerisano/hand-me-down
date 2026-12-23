import SwiftUI

/// The four sides of the bench where there is not room to have them all out at once.
enum BenchTab: String, CaseIterable, Identifiable {
    case look, light, paper, shape
    var id: String { rawValue }
    var name: String { rawValue.capitalized }
}

/// How the print and the bench share a screen. Everything is out at once where that fits without scrolling,
/// as on the inside of a Duo and on an iPad. Elsewhere the bench has four tabs.
struct BenchPlan: Equatable {
    /// The bench beside the print, not under it.
    let beside: Bool
    let tabbed: Bool
    /// The shapes lie in a mat of their own under the print, beside the other prints.
    let shapeUnderPrint: Bool
    /// Room for every label in one row above the print. An upright phone keeps the main ones under it.
    let oneRow: Bool

    /// The bench under the print, tabs and all. The same for every tab, so the print stays put: tall enough for
    /// twenty test prints six across, or a ruler to a row. A short phone puts them seven across.
    let tabbedHeight: CGFloat

    /// The row of tabs, and what is above and round the test prints on the mat under it.
    static let tabRow: CGFloat = 44, matEdge: CGFloat = 10, matSide: CGFloat = 14, sideHeader: CGFloat = 34, sideGap: CGFloat = 8

    init(room: CGSize, largeText: Bool = false) {
        beside = room.width > room.height
        tabbed = largeText || (beside ? room.height < 560 : room.width < 600)
        shapeUnderPrint = beside && !tabbed
        oneRow = beside || room.width >= 600
        let share = room.height * 0.48
        tabbedHeight = room.height < 700 ? max(250, share) : max(364, largeText ? share : min(392, share))
    }

    /// How many test prints go across. A sixth, before the sheet needs a fifth row; on a wide mat, ten.
    static func across(_ count: Int, wide: Bool) -> Int { wide ? 10 : count > 20 ? 6 : 5 }
}

/// As tall as what is in it, up to a limit. (A frame with a greatest height takes all of it.)
struct AtMost: Layout {
    var height: CGFloat

    private func offer(_ proposal: ProposedViewSize) -> ProposedViewSize {
        ProposedViewSize(width: proposal.width, height: min(height, proposal.height ?? height))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(offer(proposal)) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: offer(proposal))
    }
}

/// A cutting mat: deep green, ruled in a fine grid.
struct CuttingMat: View {
    var body: some View {
        ZStack {
            Color(red: 0.07, green: 0.27, blue: 0.22)
            Canvas { context, size in
                var x: CGFloat = 0, column = 0
                while x < size.width {
                    context.fill(Path(CGRect(x: x, y: 0, width: 0.7, height: size.height)), with: .color(.white.opacity(column % 5 == 0 ? 0.09 : 0.04)))
                    x += 14; column += 1
                }
                var y: CGFloat = 0, row = 0
                while y < size.height {
                    context.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 0.7)), with: .color(.white.opacity(row % 5 == 0 ? 0.09 : 0.04)))
                    y += 14; row += 1
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .shadow(color: .black.opacity(0.5), radius: 10, y: 6)
        .accessibilityHidden(true)
    }
}

/// Tabs cut along the top of the mat.
struct BenchTabs: View {
    @Binding var tab: BenchTab
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 3) {
            ForEach(BenchTab.allCases) { side in
                let chosen = side == tab
                Button {
                    guard !chosen else { return }
                    UISelectionFeedbackGenerator().selectionChanged()
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { tab = side }
                } label: {
                    Text(side.name).textCase(.uppercase)
                        .font(.custom("AvenirNextCondensed-Heavy", size: 13)).tracking(2)
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .foregroundStyle(chosen ? Color(red: 1, green: 0.86, blue: 0.45) : .white.opacity(0.75))
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(chosen ? Color(red: 0.07, green: 0.27, blue: 0.22) : Color(red: 0.04, green: 0.17, blue: 0.14),
                                    in: UnevenRoundedRectangle(topLeadingRadius: 7, topTrailingRadius: 7))
                        // The tab is as tall as it looks. The area that answers a finger reaches above it.
                        .contentShape(Rectangle().inset(by: -4))
                }
                .buttonStyle(.plain)
                .accessibilityShowsLargeContentViewer { Text(side.name) }
                .accessibilityIdentifier("bench-\(side.rawValue)")
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
        .padding(.leading, 8)
        // Four words in a row have only so much room. Pressing one shows it large.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}
