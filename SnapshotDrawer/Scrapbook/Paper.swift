import SwiftUI
import UIKit

/// The paper a camera's pictures come back on. Every camera had its own: thick instant card, a drugstore's
/// glossy print, a deckle-edged enlargement, a sticker, a strip torn off a thermal roll. All of it is drawn
/// here, live, from a few numbers: nothing is a picture of paper.
struct Paper: Equatable {
    enum Edge: Equatable {
        /// Guillotined square.
        case cut
        /// The scalloped edge of an old enlargement.
        case deckled
        /// Torn against a serrated bar, top and bottom, as a till roll or a thermal printer's paper is.
        case torn
    }

    var tint: Color
    /// Paper showing at the sides and along the top (and the bottom, when nothing is written there).
    var side: CGFloat = 7
    var top: CGFloat = 7
    var corner: CGFloat = 1.5
    var edge = Edge.cut
    /// How much of the paper's fibre shows: high on matte stock, next to nothing on gloss.
    var grain = 0.25
    /// The picture's own corners.
    var pictureCorner: CGFloat = 0
    /// True where the picture lies under the card's surface, in a window, and the card's edge shades it.
    var sunk = false
    /// A fine dark line printed round the picture.
    var keyline = false
    /// Faint bands across the picture from a printer's passes.
    var banding = 0.0
    /// What the caption is written or printed in.
    var font = "Noteworthy-Bold"
    var ink = Color(white: 0.25)
    /// Small type the lab or the printer put in the bottom margin, if any.
    var imprint: String?
    /// A strip of masking tape across the top edge, as on a print stuck in an album or to a wall.
    var taped = false
    /// How long it has knocked about: 0 fresh, 1 carried in a wallet for years. Yellowing, a crease, soft corners.
    var worn = 0.0

    /// The other ways a camera's print can come: the same stock, cut, kept or stuck differently.
    enum Finish: String, CaseIterable, Identifiable {
        case fresh, wide, black, taped, worn
        var id: String { rawValue }
        var name: String {
            switch self {
            case .fresh: "Fresh"
            case .wide: "Wide"
            case .black: "Black"
            case .taped: "Taped"
            case .worn: "Worn"
            }
        }
    }

    static func stock(for record: PhotoRecord) -> Paper {
        stock(for: record.lookID, finish: record.finish.flatMap(Finish.init(rawValue:)) ?? .fresh)
    }

    static func stock(for lookID: String, finish: Finish) -> Paper {
        var paper = stock(for: lookID)
        switch finish {
        case .fresh: break
        case .wide:
            // A broad margin all round, as a print made to be framed.
            paper.side = max(paper.side * 2.2, 16); paper.top = max(paper.top * 2.2, 16)
        case .black:
            // The same sheet in black: album card, or the black-bordered print a lab would do for a little more.
            paper.tint = Color(red: 0.085, green: 0.08, blue: 0.08)
            paper.ink = Color(white: 0.86)
            paper.grain = min(paper.grain, 0.2)
            paper.side = max(paper.side, 8); paper.top = max(paper.top, 8)
            paper.keyline = false
        case .taped:
            paper.taped = true
            paper.worn = 0.25
        case .worn:
            paper.worn = 1
        }
        return paper
    }

    static func stock(for lookID: String) -> Paper {
        if let camera = PackCamera(rawValue: lookID) { return packStock(camera) }
        return switch lookID {
        case "instant":
            // Thick instant card: the picture is a window in it.
            Paper(tint: Color(red: 0.965, green: 0.955, blue: 0.925), side: 9, top: 9, corner: 2.5, grain: 0.3, pictureCorner: 1, sunk: true)
        case "disposable":
            // A drugstore print, an hour later.
            Paper(tint: Color(red: 0.975, green: 0.965, blue: 0.94), side: 6, top: 6, corner: 1, grain: 0.08)
        case "bw-rangefinder":
            // A deckle-edged enlargement on warm fibre paper, with a broad margin.
            Paper(tint: Color(red: 0.945, green: 0.925, blue: 0.87), side: 11, top: 11, corner: 0, edge: .deckled, grain: 0.55, keyline: true,
                  font: "SnellRoundhand-Bold", ink: Color(red: 0.2, green: 0.17, blue: 0.14))
        case "pink-compact":
            // A print from the kiosk at the chemist's: brilliant white, narrow margin.
            Paper(tint: Color(red: 0.985, green: 0.985, blue: 0.98), side: 5, top: 5, corner: 0.6, grain: 0.05)
        case "silver-brick":
            // Printed at home on the office inkjet: plain paper, never quite centred, banded.
            Paper(tint: Color(red: 0.955, green: 0.955, blue: 0.945), side: 9, top: 6, corner: 0.4, grain: 0.45, banding: 0.05,
                  font: "Courier-Bold", ink: Color(white: 0.3))
        case "camcorder":
            // A video printer's still: a soft-cornered frame off the television.
            Paper(tint: Color(red: 0.96, green: 0.96, blue: 0.955), side: 9, top: 9, corner: 2, grain: 0.15, pictureCorner: 7,
                  font: "Courier-Bold", ink: Color(white: 0.32))
        case "toy":
            // A sticker, peeled off its sheet.
            Paper(tint: Color(red: 0.99, green: 0.99, blue: 0.985), side: 7, top: 7, corner: 11, grain: 0.04, pictureCorner: 6,
                  font: "ChalkboardSE-Bold", ink: Color(red: 0.1, green: 0.3, blue: 0.75))
        case "flip-phone":
            // A strip torn off the handheld's little thermal printer.
            Paper(tint: Color(red: 0.925, green: 0.92, blue: 0.895), side: 8, top: 13, corner: 0, edge: .torn, grain: 0.4,
                  font: "Courier-Bold", ink: Color(white: 0.38), imprint: "POCKETRON PRINTER")
        case "tough":
            // A lab print that has been in a wet pocket: cool white, a little margin.
            Paper(tint: Color(red: 0.965, green: 0.972, blue: 0.975), side: 6, top: 6, corner: 1, grain: 0.1)
        default:
            // The serious camera's pictures went to a proper lab: almost no margin at all.
            Paper(tint: Color(red: 0.975, green: 0.975, blue: 0.965), side: 3.5, top: 3.5, corner: 0.8, grain: 0.06)
        }
    }

    /// Stock follows the applied look, including reprints made after a camera leaves the bag.
    private static func packStock(_ camera: PackCamera) -> Paper {
        switch camera {
        case .blockbuster:
            // Black masking around a widescreen frame.
            Paper(tint: Color(white: 0.10), side: 6, top: 5, corner: 0.5, grain: 0.12,
                  font: "Courier-Bold", ink: Color(white: 0.88))
        case .storybook:
            Paper(tint: Color(red: 0.99, green: 0.955, blue: 0.875), side: 9, top: 9,
                  corner: 1, grain: 0.27, keyline: true, font: "Baskerville-Italic")
        case .midnight:
            Paper(tint: Color(red: 0.075, green: 0.105, blue: 0.15), side: 8, top: 8, corner: 1,
                  grain: 0.18, sunk: true, font: "Baskerville-Italic", ink: Color(white: 0.93))
        case .dreamscape:
            Paper(tint: Color(red: 0.99, green: 0.955, blue: 0.94), side: 10, top: 10, corner: 3,
                  edge: .deckled, grain: 0.31, pictureCorner: 3, font: "Baskerville-Italic")
        case .grindhouse:
            // A workprint with the amber lettering of a film can.
            Paper(tint: Color(red: 0.15, green: 0.13, blue: 0.11), side: 10, top: 5, corner: 0,
                  grain: 0.34, pictureCorner: 2, font: "Courier-Bold", ink: Color(red: 1, green: 0.78, blue: 0.45))
        case .sitter:
            // A portrait mounted on a broad, smooth ivory mat.
            Paper(tint: Color(red: 0.975, green: 0.963, blue: 0.93), side: 12, top: 12, corner: 0,
                  grain: 0.18, keyline: true, font: "Baskerville-Italic")
        case .spark:
            // Bright kiosk gloss with the faint passes of the dye printer.
            Paper(tint: Color(red: 0.965, green: 0.985, blue: 1), side: 4, top: 5, corner: 2,
                  grain: 0.04, pictureCorner: 1, banding: 0.025, font: "Courier-Bold")
        case .attic:
            Paper(tint: Color(red: 0.96, green: 0.906, blue: 0.79), side: 7, top: 7, corner: 4,
                  grain: 0.46, pictureCorner: 2.5, ink: Color(red: 0.31, green: 0.19, blue: 0.12))
        case .peel:
            Paper(tint: Color(red: 0.94, green: 0.958, blue: 0.92), side: 8, top: 12, corner: 1,
                  grain: 0.34, pictureCorner: 2, sunk: true, font: "Courier-Bold")
        case .ember:
            Paper(tint: Color(red: 0.19, green: 0.075, blue: 0.105), side: 7, top: 7, corner: 0,
                  grain: 0.24, font: "Courier-Bold", ink: Color(red: 1, green: 0.91, blue: 0.79))
        }
    }
}

/// The outline of a sheet: square-cut, deckled or torn.
struct PaperEdge: Shape {
    var paper: Paper
    /// Shifts the pattern so no two sheets are scalloped or torn alike.
    var seed: UInt8 = 0

    func path(in rect: CGRect) -> Path {
        // A print on its way in or out of the drawer can be asked for its edge before it has a size. An edge
        // with no size, or a size that is not a number, is no edge. (Counting scallops along it crashed the app.)
        guard rect.width.isFinite, rect.height.isFinite, rect.minX.isFinite, rect.minY.isFinite, rect.width > 4, rect.height > 4, rect.width < 20_000, rect.height < 20_000 else { return Path() }
        switch paper.edge {
        case .cut:
            return Path(roundedRect: rect, cornerRadius: paper.corner, style: .continuous)
        case .deckled:
            // Shallow scallops all the way round, each a little different in width.
            var path = Path()
            let depth: CGFloat = 1.5
            var state = UInt32(seed) &* 2_654_435_761 &+ 12345
            func next() -> CGFloat { state = state &* 1_664_525 &+ 1_013_904_223; return CGFloat(state >> 24) / 255 }
            func side(from a: CGPoint, to b: CGPoint) {
                let length = hypot(b.x - a.x, b.y - a.y), count = max(3, Int(length / 6.5))
                let along = CGPoint(x: (b.x - a.x) / length, y: (b.y - a.y) / length), inward = CGPoint(x: -along.y, y: along.x)
                var at: CGFloat = 0
                for index in 0..<count {
                    let step = index == count - 1 ? length - at : length / CGFloat(count) * (0.8 + next() * 0.4)
                    let end = min(length, at + step), middle = (at + end) / 2, bite = depth * (0.6 + next() * 0.6)
                    path.addQuadCurve(to: CGPoint(x: a.x + along.x * end, y: a.y + along.y * end),
                                      control: CGPoint(x: a.x + along.x * middle - inward.x * bite, y: a.y + along.y * middle - inward.y * bite))
                    at = end
                    if at >= length { break }
                }
            }
            let inset = rect.insetBy(dx: depth, dy: depth)
            path.move(to: CGPoint(x: inset.minX, y: inset.minY))
            side(from: CGPoint(x: inset.minX, y: inset.minY), to: CGPoint(x: inset.maxX, y: inset.minY))
            side(from: CGPoint(x: inset.maxX, y: inset.minY), to: CGPoint(x: inset.maxX, y: inset.maxY))
            side(from: CGPoint(x: inset.maxX, y: inset.maxY), to: CGPoint(x: inset.minX, y: inset.maxY))
            side(from: CGPoint(x: inset.minX, y: inset.maxY), to: CGPoint(x: inset.minX, y: inset.minY))
            path.closeSubpath()
            return path
        case .torn:
            // Fine teeth along the top and bottom; the sides are the roll's own straight edges.
            var path = Path()
            let tooth: CGFloat = 3.2, depth: CGFloat = 1.6
            let count = max(4, Int(rect.width / tooth)), width = rect.width / CGFloat(count)
            let shift = CGFloat(seed % 5) * 0.12
            path.move(to: CGPoint(x: rect.minX, y: rect.minY + depth))
            for index in 0..<count {
                let x = rect.minX + CGFloat(index) * width
                path.addLine(to: CGPoint(x: x + width * (0.5 + shift - 0.24), y: rect.minY))
                path.addLine(to: CGPoint(x: x + width, y: rect.minY + depth))
            }
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - depth))
            for index in (0..<count).reversed() {
                let x = rect.minX + CGFloat(index) * width
                path.addLine(to: CGPoint(x: x + width * (0.5 - shift + 0.24), y: rect.maxY))
                path.addLine(to: CGPoint(x: x, y: rect.maxY - depth))
            }
            path.closeSubpath()
            return path
        }
    }
}

/// A sheet of paper: its colour, its fibre, and a trace of how the light falls across it.
struct PaperSheet: View {
    var paper: Paper
    var seed: UInt8 = 0

    /// Paper fibre: a small tile of soft speckle, made once.
    static let fibre: UIImage = {
        let side = 96
        var state: UInt32 = 0x9E37_79B9
        var bytes = [UInt8](repeating: 255, count: side * side * 4)
        for i in 0..<(side * side) {
            state = state &* 1_664_525 &+ 1_013_904_223
            // Mostly the paper's own tone, with the odd darker fibre.
            let roll = Int(state >> 24)
            let level = UInt8(clamping: 232 + roll % 24 - (roll > 248 ? 46 : 0))
            bytes[i * 4] = level; bytes[i * 4 + 1] = level; bytes[i * 4 + 2] = level
        }
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        let image = CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
        return UIImage(cgImage: image, scale: 2, orientation: .up)
    }()

    var body: some View {
        let outline = PaperEdge(paper: paper, seed: seed)
        ZStack {
            outline.fill(paper.tint)
            if paper.grain > 0 {
                Image(uiImage: Self.fibre).resizable(resizingMode: .tile).blendMode(.multiply).opacity(paper.grain).clipShape(outline)
            }
            // The sheet is never perfectly flat: a breath lighter toward the lamp, darker away from it.
            outline.fill(LinearGradient(colors: [.white.opacity(0.10), .clear, .black.opacity(0.045)], startPoint: .topLeading, endPoint: .bottomTrailing))
            if paper.worn > 0 {
                // Years in a wallet: yellowed, most at the edges where the air got in.
                outline.fill(Color(red: 0.78, green: 0.62, blue: 0.30).opacity(0.16 * paper.worn)).blendMode(.multiply)
                outline.stroke(Color(red: 0.55, green: 0.40, blue: 0.18).opacity(0.5 * paper.worn), lineWidth: 10).blur(radius: 7)
                    .blendMode(.multiply).clipShape(outline)
            }
        }
    }
}

/// What lies over the picture itself because of the paper it is on: a window's shade, a printed keyline, a
/// printer's bands, and the fibre of matte stock showing through the ink.
struct PaperOverPicture: View {
    var paper: Paper

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: paper.pictureCorner, style: .continuous)
        ZStack {
            if paper.grain > 0.3 {
                Image(uiImage: PaperSheet.fibre).resizable(resizingMode: .tile).blendMode(.multiply).opacity(paper.grain * 0.45)
            }
            if paper.banding > 0 {
                Canvas { context, size in
                    var y: CGFloat = 3
                    while y < size.height {
                        context.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 1.2)), with: .color(.white.opacity(paper.banding)))
                        y += 7
                    }
                }
            }
            if paper.sunk {
                // The card's cut edge shades the picture beneath it along the top and the left, and catches
                // a little light along the bottom.
                shape.strokeBorder(LinearGradient(colors: [.black.opacity(0.38), .black.opacity(0.12), .white.opacity(0.25)],
                                                  startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.4)
                shape.strokeBorder(.black.opacity(0.08), lineWidth: 3).blur(radius: 1.5)
            }
            if paper.keyline {
                shape.strokeBorder(Color(white: 0.12).opacity(0.75), lineWidth: 0.7)
            }
        }
        .clipShape(shape)
        .allowsHitTesting(false)
    }
}

/// What handling leaves on the whole print, picture and paper alike: a fold that never came out, a ring
/// from a cup, the first fading. Each print's marks fall in their own places.
struct PaperWear: View {
    var paper: Paper
    var seed: UInt8

    var body: some View {
        if paper.worn > 0.5 {
            Canvas { context, size in
                var state = UInt32(seed) &* 2_654_435_761 &+ 77
                func next() -> CGFloat { state = state &* 1_664_525 &+ 1_013_904_223; return CGFloat(state >> 24) / 255 }
                // One fold, a little off the middle and not quite square: a pale ridge with a shadow beside it.
                let upright = next() > 0.45
                let at = 0.34 + next() * 0.32, lean = (next() - 0.5) * 0.05
                var fold = Path()
                if upright {
                    fold.move(to: CGPoint(x: size.width * (at - lean), y: 0)); fold.addLine(to: CGPoint(x: size.width * (at + lean), y: size.height))
                } else {
                    fold.move(to: CGPoint(x: 0, y: size.height * (at - lean))); fold.addLine(to: CGPoint(x: size.width, y: size.height * (at + lean)))
                }
                let shift = CGAffineTransform(translationX: upright ? 1 : 0, y: upright ? 0 : 1)
                context.stroke(fold.applying(shift), with: .color(.black.opacity(0.16)), lineWidth: 1.6)
                context.stroke(fold, with: .color(.white.opacity(0.5)), lineWidth: 0.8)
                // Where the emulsion has cracked along it.
                for _ in 0..<7 {
                    let t = next()
                    let p = upright ? CGPoint(x: size.width * (at - lean + 2 * lean * t), y: size.height * t)
                                    : CGPoint(x: size.width * t, y: size.height * (at - lean + 2 * lean * t))
                    context.fill(Path(ellipseIn: CGRect(x: p.x - 1.2, y: p.y - 0.8, width: 1.6 + next() * 2.4, height: 1 + next() * 1.4)), with: .color(.white.opacity(0.55)))
                }
                // Part of a ring where something stood on it.
                let centre = CGPoint(x: size.width * (0.15 + next() * 0.7), y: size.height * (0.15 + next() * 0.7))
                let radius = min(size.width, size.height) * (0.16 + next() * 0.1), from = next() * 360
                var ring = Path()
                ring.addArc(center: centre, radius: radius, startAngle: .degrees(from), endAngle: .degrees(from + 150 + next() * 120), clockwise: false)
                context.stroke(ring, with: .color(Color(red: 0.45, green: 0.30, blue: 0.12).opacity(0.13)), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                // Corners rubbed pale.
                for corner in [CGPoint(x: 0, y: 0), CGPoint(x: size.width, y: 0), CGPoint(x: 0, y: size.height), CGPoint(x: size.width, y: size.height)] {
                    let r = 5 + next() * 7
                    context.fill(Path(ellipseIn: CGRect(x: corner.x - r, y: corner.y - r, width: r * 2, height: r * 2)), with: .color(.white.opacity(0.35)))
                }
            }
            .allowsHitTesting(false)
        }
    }
}

/// A torn-off length of masking tape, laid across the top edge of a print.
struct MaskingTape: View {
    var seed: UInt8
    var large: Bool

    var body: some View {
        let width: CGFloat = large ? 92 : 46, height: CGFloat = large ? 26 : 13
        Canvas { context, size in
            var state = UInt32(seed) &* 2_246_822_519 &+ 5
            func next() -> CGFloat { state = state &* 1_664_525 &+ 1_013_904_223; return CGFloat(state >> 24) / 255 }
            // Straight along its length, ragged where it was torn at each end.
            var path = Path()
            let teeth = 6
            path.move(to: CGPoint(x: 2 + next() * 2, y: 0))
            path.addLine(to: CGPoint(x: size.width - 2 - next() * 2, y: 0))
            for i in 1...teeth { path.addLine(to: CGPoint(x: size.width - next() * 3.5, y: size.height * CGFloat(i) / CGFloat(teeth))) }
            path.addLine(to: CGPoint(x: 2 + next() * 2, y: size.height))
            for i in (0..<teeth).reversed() { path.addLine(to: CGPoint(x: next() * 3.5, y: size.height * CGFloat(i) / CGFloat(teeth))) }
            path.closeSubpath()
            context.fill(path, with: .color(Color(red: 0.89, green: 0.83, blue: 0.66).opacity(0.93)))
            // Crepe: fine ridges across it.
            context.clip(to: path)
            var x: CGFloat = 1
            while x < size.width {
                context.fill(Path(CGRect(x: x, y: 0, width: 0.6, height: size.height)), with: .color(.black.opacity(0.05)))
                x += 2.2 + next() * 0.8
            }
            context.fill(Path(CGRect(x: 0, y: 0, width: size.width, height: size.height * 0.4)), with: .color(.white.opacity(0.10)))
        }
        .frame(width: width, height: height)
        .shadow(color: .black.opacity(0.3), radius: 0.8, y: 0.8)
        .rotationEffect(.degrees(Double(seed % 9) - 4))
        .allowsHitTesting(false)
    }
}
