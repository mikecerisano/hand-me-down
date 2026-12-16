import Foundation

/// A plan of the raised parts and printed legends, independent of SceneKit.
/// Heights are measured from the shell, so a rail can carry its own fasteners.
struct PackHardware {
    typealias Finish = PackBodyDesign.Finish
    enum Shape {
        case panel(CGFloat), tape, disc, gear(Int), screw(Bool, CGFloat), hood(CGFloat, CGFloat)
    }
    struct Piece {
        let name: String
        let frame: CGRect
        let shape: Shape
        let finish: Finish
        let height: CGFloat
        let lift: CGFloat
        let bevel: CGFloat
    }
    enum Lettering { case metal, moulded, stamped }
    struct Legend {
        let text: String
        let centre: CGPoint
        let width: CGFloat
        let size: CGFloat
        let font: String
        let color: Int
        var symbol = false
        var lettering: Lettering?
    }
    let design: PackBodyDesign
    private(set) var pieces: [Piece] = []
    private(set) var legends: [Legend] = []
    private(set) var axle: (centre: CGPoint, radius: CGFloat)?
    var w: CGFloat { design.width }
    var b: CGRect { design.bezel }
    var s: CGPoint { design.shutter }
    var accent: Int { design.accent }
    var keyInk = 0xF7F4E9
    var switchInk = 0xF7F4E9
    var counterInk = 0xFFF2C5
    var switchFinish: Finish {
        switch design.camera {
        case .storybook: .brass
        case .dreamscape: .enamel(0xCAA1B1)
        case .midnight: .brushed(0x788EA7)
        default: .matte(0x767778)
        }
    }
    static let narrow = "AvenirNextCondensed-Bold"
    static let mono = "Menlo-Bold"

    init(_ design: PackBodyDesign) {
        self.design = design
        switch design.camera {
        case .blockbuster: blockbuster()
        case .storybook: storybook()
        case .midnight: midnight()
        case .dreamscape: dreamscape()
        case .grindhouse: grindhouse()
        case .sitter: sitter()
        case .spark: spark()
        case .attic: attic()
        case .peel: peel()
        case .ember: ember()
        }
        let count = design.counter
        panel(count.insetBy(dx: -0.8, dy: -0.8), 1.5, .black, 0.72, 0.65)
        panel(count, 0.9, .glass, 0.35, 1.37)
        if let track = design.track, let off = design.flashTab(on: false) {
            panel(track.insetBy(dx: -0.85, dy: -0.85), 3.7, .brushed(0x6A6966), 0.52, 0.66)
            panel(track, 2.8, .glass, 0.25, 1.18, name: "flashSlot")
            let width = PackBodyDesign.tabWidth
            let tab = CGRect(x: off.x - width / 2, y: track.minY + 0.4, width: width, height: track.height - 0.8)
            panel(tab, 1.45, switchFinish, 1.65, 1.43, name: PackBodyDesign.Key.flash.rawValue)
            text("FLASH", track.midX + 2, track.minY - 4.5, 14, 3.9, switchInk, Self.narrow)
            legends.append(Legend(text: "bolt.fill", centre: CGPoint(x: track.midX - 6.0, y: track.minY - 4.5),
                                  width: 4, size: 3.6, font: Self.narrow, color: switchInk, symbol: true))
        }
    }

    mutating func panel(_ r: CGRect, _ corner: CGFloat, _ finish: Finish, _ depth: CGFloat = 0.55,
                        _ lift: CGFloat = 0, name: String = "") {
        let radius = min(corner, r.width / 2, r.height / 2)
        let bevel = min(depth * 0.42, radius * 0.85, 0.8)
        pieces.append(Piece(name: name, frame: r, shape: .panel(radius), finish: finish,
                            height: depth, lift: lift, bevel: bevel))
    }

    /// A strip torn across the roll with a camera letter in grease pencil.
    mutating func cameraTape(at centre: CGPoint, lift: CGFloat) {
        let frame = CGRect(x: centre.x - 5.5, y: centre.y - 3.4, width: 11, height: 6.8)
        pieces.append(Piece(name: "", frame: frame, shape: .tape, finish: .paper(0xC62E21),
                            height: 0.16, lift: lift, bevel: 0.025))
        text("A", centre.x, centre.y, 7, 5.1, 0xFFFAE6, "MarkerFelt-Wide")
    }

    mutating func disc(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ finish: Finish, _ depth: CGFloat,
                       _ lift: CGFloat = 0, name: String = "", teeth: Int = 0) {
        let frame = CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)
        pieces.append(Piece(name: name, frame: frame, shape: teeth == 0 ? .disc : .gear(teeth),
                            finish: finish, height: depth, lift: lift, bevel: min(depth * 0.39, r / 3)))
    }

    mutating func screw(_ x: CGFloat, _ y: CGFloat, _ lift: CGFloat = 0, slot: Bool = false) {
        let r = CGRect(x: x - 1.05, y: y - 1.05, width: 2.1, height: 2.1)
        pieces.append(Piece(name: "", frame: r, shape: .screw(slot, (x + y) * 0.27), finish: .chrome,
                            height: 0.45, lift: lift, bevel: 0.2))
    }

    /// Metal inner edge and a deep rubber eyecup around the visible gate.
    mutating func monitor(_ rim: Finish, corner: CGFloat = 2, hood: Bool = false) {
        panel(b.insetBy(dx: -0.8, dy: -0.8), corner + 0.8, rim, 0.9, 0.68)
        panel(b, corner, .black, 1.4, 1.58, name: "bezel")
        if hood {
            pieces.append(Piece(name: "", frame: design.lcd.insetBy(dx: -0.35, dy: -0.35),
                                shape: .hood(design.border - 0.6, 1.2), finish: .black,
                                height: 2.1, lift: 2.98, bevel: 0.94))
        } else {
            panel(design.lcd.insetBy(dx: -0.8, dy: -0.8), 1.4, .glass, 0.26, 2.98)
        }
    }

    mutating func release(_ rim: Finish, cap: Finish? = nil, teeth: Int = 0) {
        let r = design.radius
        disc(s.x, s.y, r + 0.65, .black, 0.64, 0.7)
        disc(s.x, s.y, r, rim, 1.55, 1.34, teeth: teeth)
        // The lip catches light outside a recessed gasket. Leave enough
        // clearance that the red cap reads as a separate moving part.
        disc(s.x, s.y, r * 0.89, .black, 0.16, 2.89)
        disc(s.x, s.y, r * 0.86, .brushed(0xBBB6A8), 0.24, 3.05)
        disc(s.x, s.y, r * 0.81, .black, 0.22, 3.29)
        disc(s.x, s.y, r * 0.70, cap ?? .enamel(accent), 2.25, 3.51, name: "shutter")
    }

    enum KeyStyle { case text, icons, sideLabels, underLabels }
    mutating func buttons(_ finish: Finish, _ corner: CGFloat, style: KeyStyle = .text, labels: Int = 0xFFF8DB) {
        for (key, r) in zip(design.keyNames, design.keys) {
            let base: CGFloat = design.camera == .spark && key != .flip ? 1.43 : 0.68
            if design.camera == .midnight {
                panel(r.insetBy(dx: -0.88, dy: -0.88), corner + 0.88, .brushed(0x8BA3BD), 0.24, base - 0.24)
            }
            panel(r.insetBy(dx: -0.52, dy: -0.52), corner + 0.52, .black, 0.42, base)
            panel(r, corner, finish, 1.55, base + 0.42, name: key.rawValue)
            if style == .text && key != .flash {
                text(key.rawValue, r.midX, r.midY, r.width - 2, 3.65, keyInk, Self.narrow)
            } else {
                legends.append(Legend(text: key.icon, centre: CGPoint(x: r.midX, y: r.midY), width: r.width,
                                      size: 4.65, font: Self.narrow, color: keyInk, symbol: true))
                if style == .sideLabels {
                    text(key.rawValue, r.minX - 9, r.midY, 13, 2.7, labels, Self.narrow)
                } else if style == .underLabels {
                    text(key.rawValue, r.midX, r.maxY + 3.2, r.width + 2, 3.1, labels, Self.narrow)
                }
            }
        }
    }

    mutating func text(_ word: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat,
                       _ size: CGFloat, _ color: Int, _ face: String? = nil, lettering: Lettering? = nil) {
        legends.append(Legend(text: word, centre: CGPoint(x: x, y: y), width: width, size: size,
                              font: face ?? design.face, color: color, lettering: lettering))
    }

    /// A knurled film transport with a witness mark that advances on each exposure.
    mutating func sprocket(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ alloy: Finish, _ core: Finish) {
        axle = (CGPoint(x: x, y: y), radius * 0.57)
        disc(x, y, radius + 0.4, .black, 0.6, 0.72)
        disc(x, y, radius, alloy, 1.5, 1.32, teeth: 38)
        disc(x, y, radius * 0.8, core, 0.56, 2.82)
        disc(x, y, radius * 0.32, alloy, 0.64, 3.38)
        screw(x, y, 4.02, slot: true)
        if radius > 10 {
            // Twelve clock positions along the edge of the rotating index.
            for i in 0..<12 {
                let a = CGFloat(i) * .pi / 6
                disc(x + radius * 0.71 * sin(a), y - radius * 0.71 * cos(a),
                     i.isMultiple(of: 3) ? 0.56 : 0.29, alloy, 0.13, 3.38)
            }
        }
        disc(x, y - radius * 0.57, 0.85, alloy, 0.26, 3.38, name: "index")
    }
}
