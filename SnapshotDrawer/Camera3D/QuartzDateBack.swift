import SwiftUI

/// The six-digit reflective LCD in the Vesper's film door. The electrodes are still visible with the date off.
struct QuartzDateBack: View {
    let enabled: Bool

    var body: some View {
        TimelineView(.everyMinute) { tick in
            let parts = Calendar.current.dateComponents([.year, .month, .day], from: tick.date)
            let digits = enabled ? String(format: "%02d%02d%02d", (parts.year ?? 0) % 100, parts.month ?? 0, parts.day ?? 0) : "------"
            Canvas { context, size in
                let digitWidth = size.width / 8
                let h = size.height, w = digitWidth, inset = h * 0.09
                let strokes: [(CGPoint, CGPoint)] = [
                    (.init(x: inset, y: inset), .init(x: w - inset, y: inset)),
                    (.init(x: w, y: 2 * inset), .init(x: w, y: h / 2 - inset)),
                    (.init(x: w, y: h / 2 + inset), .init(x: w, y: h - 2 * inset)),
                    (.init(x: inset, y: h - inset), .init(x: w - inset, y: h - inset)),
                    (.init(x: 0, y: h / 2 + inset), .init(x: 0, y: h - 2 * inset)),
                    (.init(x: 0, y: 2 * inset), .init(x: 0, y: h / 2 - inset)),
                    (.init(x: inset, y: h / 2), .init(x: w - inset, y: h / 2)),
                ]
                for (index, digit) in digits.enumerated() {
                    var cell = context
                    let offset = CGFloat(index) * 1.22 + CGFloat(index / 2) * 0.33 + 0.12
                    cell.translateBy(x: offset * w, y: 0)
                    let lit = DateStamp.litSegments(for: digit)
                    for (segment, ends) in strokes.enumerated() {
                        var line = Path()
                        line.move(to: ends.0)
                        line.addLine(to: ends.1)
                        cell.stroke(line, with: .color(.black.opacity(lit.contains(segment) ? 0.86 : 0.08)),
                                    style: StrokeStyle(lineWidth: inset * 1.5, lineCap: .round))
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Film date display")
            .accessibilityValue(enabled ? tick.date.formatted(date: .long, time: .omitted) : "Off")
        }
    }
}
