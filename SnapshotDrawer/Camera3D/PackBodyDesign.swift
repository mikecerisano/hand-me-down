import Foundation

/// Dimensions are hundredths of body height. The finder, moving parts, ink,
/// hit targets and miniature in the drawer all use the same drawing.
struct PackBodyDesign {
    enum Finish: Hashable {
        case matte(Int), enamel(Int), brushed(Int), leather(Int), rubber(Int), paper(Int), chrome, glass

        var rgb: Int {
            switch self {
            case .matte(let color), .enamel(let color), .brushed(let color),
                 .leather(let color), .rubber(let color), .paper(let color): color
            case .chrome: 0xB9BBBD
            case .glass: 0x101115
            }
        }

        static let black = Self.rubber(0x161719)
        static let brass = Self.brushed(0xCBA367)
        static let ivory = Self.enamel(0xFFF0CD)
    }

    enum Key: String {
        case flip = "FLIP", play = "PLAY", timer = "TIMER", flash = "FLASH", date = "DATE"
        var label: String {
            switch self {
            case .flip: "Front camera"
            case .play: "Review last picture"
            case .timer: "Self-timer"
            case .flash: "Flash"
            case .date: "Date stamp"
            }
        }
        var icon: String {
            switch self {
            case .flip: "arrow.triangle.2.circlepath.camera.fill"
            case .play: "play.fill"
            case .timer: "timer"
            case .flash: "bolt.fill"
            case .date: "calendar"
            }
        }
    }

    let camera: PackCamera
    let width: CGFloat
    let shell: Finish
    let accent: Int
    let face: String
    let plate: String
    let lcd: CGRect
    let border: CGFloat
    let shutter: CGPoint
    let radius: CGFloat
    let keyNames: [Key]
    let keys: [CGRect]
    let track: CGRect?
    let counter: CGRect
    var bezel: CGRect { lcd.insetBy(dx: -border, dy: -border) }
    var eyeWindow: Bool { camera == .sitter || camera == .spark }
    static let flashInset: CGFloat = 4.9
    static let tabWidth: CGFloat = 8.6
    var flashTravel: CGFloat { max(0, (track?.width ?? 0) / 2 - Self.flashInset) }

    func flashTab(on: Bool) -> CGPoint? {
        guard let track else { return nil }
        return CGPoint(x: track.midX + (on ? flashTravel : -flashTravel), y: track.midY)
    }

    init(_ camera: PackCamera, width w: CGFloat) {
        self.camera = camera
        width = w
        // The grip follows the right edge. Only the monitor bay stretches.
        func key(_ dx: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect {
            CGRect(x: w - dx - width / 2, y: y - height / 2, width: width, height: height)
        }
        func row(_ dx: CGFloat, _ y: CGFloat, _ pitch: CGFloat, _ width: CGFloat, _ height: CGFloat, _ count: Int) -> [CGRect] {
            (0..<count).map { key(dx, y + CGFloat($0) * pitch, width, height) }
        }
        // Sizes are limited by the available bay and the real photo gate.
        // Anchor to a specific edge, or float between a pair of controls.
        func screen(_ left: CGFloat, _ right: CGFloat, _ height: CGFloat,
                    centreY: CGFloat? = nil, bottom: CGFloat? = nil, alignment: CGFloat = 0.5) -> CGRect {
            let width = min(right - left, height * camera.aspect)
            let h = width / camera.aspect
            let x = left + (right - left - width) * alignment
            let y = bottom.map { $0 - h } ?? ((centreY ?? 0) - h / 2)
            return CGRect(x: x, y: y, width: width, height: h)
        }
        func bank(_ x: CGFloat, _ y: CGFloat, _ pitch: CGFloat, _ width: CGFloat, _ height: CGFloat, _ count: Int) -> [CGRect] {
            (0..<count).map { key(w - x - (CGFloat($0) - CGFloat(count - 1) / 2) * pitch, y, width, height) }
        }
        switch camera {
        case .blockbuster:
            shell = .matte(0x26292D); accent = 0xEB3427
            face = "DINCondensed-Bold"; plate = "SCOPE   /   2.39"
            lcd = screen(10, w - 49, 50, bottom: 90); border = 4.4
            shutter = CGPoint(x: w - 19.5, y: 20); radius = 11.6
            keys = row(19.5, 42, 14.6, 23, 9.7, 3)
            track = key(19.5, 89, 23, 7.4)
            counter = key(53, 12.5, 21, 8)
        case .storybook:
            shell = .brushed(0xE4BB70); accent = 0xB42D26
            face = "Georgia-BoldItalic"; plate = "35 mm   /   SERIES 65"
            lcd = screen(38, w - 38, 48, centreY: 53); border = 3.6
            shutter = CGPoint(x: w - 19, y: 16.5); radius = 10.6
            keys = row(w - 17, 38, 24, 11.6, 11.6, 2) + [key(18, 44, 11.6, 11.6)]
            track = key(18, 72, 21, 7.4)
            counter = key(44, 12, 13, 7.5)
        case .midnight:
            shell = .brushed(0x293958); accent = 0xFF693D
            face = "AvenirNextCondensed-DemiBold"; plate = "500 T   /   1.85"
            lcd = screen(26, w - 9, 47, centreY: 31); border = 3
            shutter = CGPoint(x: w - 21, y: 79); radius = 12
            keys = row(w - 12, 33, 17, 13, 12, 2) + [key(w - 12, 71, 13, 12)]
            track = key(w - 28, 89, 25, 7.4)
            counter = key(53, 84, 18, 7)
        case .dreamscape:
            shell = .enamel(0xE4CDD9); accent = 0xC75277
            face = "Baskerville-Italic"; plate = "Soft Focus    •    1.66"
            lcd = screen(25, w - 45, 43, centreY: 46, alignment: 0.72); border = 4.2
            shutter = CGPoint(x: w - 20, y: 26); radius = 11.2
            keys = bank(lcd.midX, 81, 23, 19, 9.2, 3)
            track = key(20, 62, 21, 7.4)
            counter = key(20, 84, 15, 7)
        case .grindhouse:
            shell = .leather(0x454735); accent = 0xEE9D20
            face = "AmericanTypewriter-Bold"; plate = "16 mm   •   TYPE R"
            lcd = screen(49, w - 10, 47.5, centreY: 54.25, alignment: 1); border = 3.2
            shutter = CGPoint(x: w - 20, y: 15); radius = 10.8
            keys = bank(lcd.midX, 90, 21, 18, 10, 3)
            track = key(w - 25, 86, 23, 7.4)
            counter = key(47, 13, 16, 8)
        case .sitter:
            shell = .leather(0x533427); accent = 0xCE3627
            face = "Baskerville-SemiBold"; plate = "PORTRAIT    /    ASA 400"
            lcd = screen(12, w - 47, 44.5, centreY: 63.7); border = 3.2
            shutter = CGPoint(x: w - 21, y: 48); radius = 11.2
            keys = bank(lcd.midX, 28.5, 19, 10.5, 10.5, 4)
            track = nil
            counter = key(21, 76, 13, 7)
        case .spark:
            shell = .brushed(0x66C8D5); accent = 0xEB285F
            face = "AvenirNext-Heavy"; plate = "3.2 MEGA PIXELS"
            lcd = screen(10, w - 50, 44, bottom: 87, alignment: 0); border = 3.2
            shutter = CGPoint(x: w - 21.5, y: 13); radius = 12.5
            keys = [key(21.5, 85, 19, 9), key(31, 52, 13, 12), key(12, 52, 13, 12),
                    key(21.5, 35.5, 13, 12), key(21.5, 68.5, 13, 12)]
            track = nil
            counter = key(57, 12, 17, 6.7)
        case .attic:
            shell = .matte(0xE2CAA4); accent = 0xE75824
            face = "Courier-Bold"; plate = "AUTO 36   •   1983"
            lcd = screen(26, w - 43, 49, centreY: 32); border = 3.4
            shutter = CGPoint(x: w - 21, y: 43); radius = 12.5
            keys = bank(w / 2, 82, 23, 17, 12, 4)
            track = nil
            counter = key(21, 13, 14, 8)
        case .peel:
            shell = .enamel(0xBAD1B2); accent = 0xE84C34
            face = "Futura-Bold"; plate = "TYPE 88"
            lcd = screen(37, w - 37, 56, centreY: 44); border = 4.1
            shutter = CGPoint(x: w - 19, y: 21); radius = 12.2
            keys = row(w - 17, 38, 24, 12, 12, 2) + row(17, 48, 24, 12, 12, 2)
            track = nil
            counter = key(w - 17, 86, 14, 7)
        case .ember:
            shell = .rubber(0x311B31); accent = 0xFF4555
            face = "Menlo-Bold"; plate = "IR   /   FALSE COLOR"
            lcd = screen(10, w - 58, 56, bottom: 90, alignment: 0.14); border = 3
            shutter = CGPoint(x: w - 21, y: 20); radius = 13.5
            keys = row(21, 43, 14.4, 22, 10.4, 4)
            track = nil
            counter = key(55, 14, 19, 7.5)
        }
        keyNames = [.flip, .play, .timer] + (track == nil ? [.flash] : []) + (camera.spec.hasDateStamp ? [.date] : [])
    }
}
