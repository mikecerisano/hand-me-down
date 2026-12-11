import CoreGraphics
import CoreImage
import Foundation

/// The orange date burned into the corner of the picture, drawn as seven-segment digits.
enum DateStamp {
    static let color = CGColor(srgbRed: 1.0, green: 0x8A / 255.0, blue: 0x1F / 255.0, alpha: 1)

    /// "2008 1 1": year, month, day, no leading zeros.
    static func text(for date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return "\(parts.year ?? 0) \(parts.month ?? 0) \(parts.day ?? 0)"
    }

    /// The stamp on its own, with nothing behind it: laid over a picture that is being moved about under it.
    @MainActor static func alone(for date: Date, digitHeight: CGFloat) -> CGImage? {
        let words = text(for: date)
        // Asked for on every frame of a drag: drawn once.
        if let kept, kept.words == words { return kept.image }
        guard digitHeight >= 4, let stamp = render(words, digitHeight: digitHeight.rounded()),
              let image = LookRenderer.context.createCGImage(stamp, from: stamp.extent) else { return nil }
        kept = (words, image)
        return image
    }
    @MainActor private static var kept: (words: String, image: CGImage)?

    /// Draws the stamp over the bottom-right corner of the image.
    static func apply(to image: CIImage, date: Date) -> CIImage {
        let extent = image.extent
        let digitHeight = (extent.height * 0.034).rounded()
        guard digitHeight >= 4, let stamp = render(text(for: date), digitHeight: digitHeight) else { return image }
        let x = extent.maxX - extent.width * 0.04 - stamp.extent.width
        let y = extent.minY + extent.height * 0.04
        return stamp.transformed(by: CGAffineTransform(translationX: x.rounded(), y: y.rounded()))
            .composited(over: image)
    }

    // Segments: 0 top, 1 top-right, 2 bottom-right, 3 bottom, 4 bottom-left, 5 top-left, 6 middle.
    static func litSegments(for character: Character) -> [Int] {
        character == "-" ? [6] : segments[character] ?? []
    }

    private static let segments: [Character: [Int]] = [
        "0": [0, 1, 2, 3, 4, 5], "1": [1, 2], "2": [0, 1, 6, 4, 3], "3": [0, 1, 6, 2, 3],
        "4": [5, 6, 1, 2], "5": [0, 5, 6, 2, 3], "6": [0, 5, 4, 3, 2, 6], "7": [0, 1, 2],
        "8": [0, 1, 2, 3, 4, 5, 6], "9": [0, 1, 2, 3, 5, 6],
    ]

    private static func render(_ text: String, digitHeight h: CGFloat) -> CIImage? {
        let digitWidth = (h * 0.55).rounded(), thick = max(1, (h * 0.14).rounded())
        let gap = (h * 0.22).rounded(), space = (h * 0.45).rounded()
        var width: CGFloat = 0
        for character in text { width += (character == " " ? space : digitWidth + gap) }
        width = max(1, width - gap)
        guard let context = CGContext(data: nil, width: Int(width), height: Int(h), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(color)
        let half = (h / 2).rounded()
        var x: CGFloat = 0
        for character in text {
            guard character != " " else { x += space; continue }
            // CoreGraphics origin is bottom-left.
            let rects: [CGRect] = [
                CGRect(x: x, y: h - thick, width: digitWidth, height: thick),
                CGRect(x: x + digitWidth - thick, y: half, width: thick, height: h - half),
                CGRect(x: x + digitWidth - thick, y: 0, width: thick, height: half),
                CGRect(x: x, y: 0, width: digitWidth, height: thick),
                CGRect(x: x, y: 0, width: thick, height: half),
                CGRect(x: x, y: half, width: thick, height: h - half),
                CGRect(x: x, y: half - thick / 2, width: digitWidth, height: thick),
            ]
            for index in segments[character] ?? [] { context.fill(rects[index]) }
            x += digitWidth + gap
        }
        return context.makeImage().map { CIImage(cgImage: $0) }
    }
}
