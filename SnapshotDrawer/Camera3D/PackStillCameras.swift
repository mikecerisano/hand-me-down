import Foundation

extension PackHardware {
    /// A studio camera with a removable film back and a satin metal bridge.
    mutating func sitter() {
        let aluminium = Finish.brushed(0xB8B8B8)
        panel(CGRect(x: -1, y: -2, width: w + 2, height: 22), 2, aluminium, 0.65)
        panel(CGRect(x: -2, y: 92, width: w + 4, height: 11), 1.5, aluminium, 0.6)
        let back = b.insetBy(dx: -4, dy: -1.8)
        panel(back, 3.8, .matte(0x271C19), 0.68)
        monitor(.chrome, corner: 2.6, hood: true)
        // Hinged dark slide and a catch at the opposite end.
        for i in 0..<3 {
            panel(CGRect(x: back.minX - 1.25, y: back.midY - 21 + CGFloat(i) * 14, width: 2.6, height: 13.6),
                  0.65, aluminium, 1.25, 0.68)
        }
        panel(CGRect(x: back.maxX - 2.5, y: b.midY - 6.5, width: 3.7, height: 13), 1.3, .chrome, 1.55, 0.68)
        sprocket(w - 21, 11, 7.9, .chrome, .black)
        release(.chrome, teeth: 44)
        keyInk = 0x221C19
        buttons(aluminium, 5, style: .icons)
        let span = w - 72
        text("Sitter 400", 34 + span / 2, 11, span, 7.4, 0x211E1A, lettering: .stamped)
        text("ASA 400", s.x, 95.5, 22, 3.2, 0x1A1815, Self.mono)
        for x in [7, w - 7] { screw(x, 96, 0.6, slot: true) }
    }

    /// A polished pocket CCD with a five-way cluster, curved grip and speaker.
    mutating func spark() {
        let blue = 0x103651
        panel(CGRect(x: w - 41, y: -2, width: 44, height: 104), 7.5, .brushed(0x92E1E6), 0.62)
        panel(CGRect(x: w - 42, y: 4, width: 0.65, height: 92), 0.3, .chrome, 0.4)
        let hood = b.insetBy(dx: -1.1, dy: -1.1)
        panel(hood, 4.5, .brushed(0x4B6979), 0.65)
        monitor(.chrome, corner: 3.5)
        let cap = CGRect(x: s.x - 15.5, y: s.y - 8.6, width: 31, height: 17.2)
        panel(cap, 8.6, .black, 0.55, 0.62)
        panel(cap.insetBy(dx: 0.65, dy: 0.65), 7.95, .chrome, 1.25, 1.17)
        panel(cap.insetBy(dx: 2.2, dy: 1.9), 6.7, .black, 0.4, 2.42)
        panel(cap.insetBy(dx: 3.1, dy: 2.8), 5.8, .enamel(accent), 2.45, 2.82, name: "shutter")
        disc(s.x, 52, 17.8, .brushed(0x48899F), 0.36, 0.62)
        disc(s.x, 52, 16.8, .chrome, 0.45, 0.98)
        // The four keys sit on a common plate, with a small iridescent hub.
        keyInk = blue
        buttons(.enamel(0xE9F6FA), 7, style: .icons)
        disc(s.x, 52, 2.9, .brushed(0x447B96), 0.32, 1.43)
        disc(s.x, 52, 2.25, .chrome, 0.35, 1.75)
        let span = w - 56
        text("SPARK S3", w / 2 - 19, 27.2, span, 8.2, blue, lettering: .moulded)
        // A foil megapixel badge like the ones left on early pocket digitals.
        let badge = CGRect(x: w / 2 - 36, y: 31.8, width: 34, height: 5.2)
        panel(badge, 0.55, .brushed(0xCFD7DC), 0.14)
        panel(CGRect(x: badge.minX + 0.6, y: badge.minY + 0.5, width: 1.5, height: 4.2),
              0.15, .enamel(accent), 0.06, 0.14)
        text(design.plate, badge.midX + 1, badge.midY, 30, 3.3, blue, Self.narrow)
        text("DIGITAL STILL CAMERA", b.midX + 7, 95, b.width - 33, 2.5, blue, Self.narrow)
        counterInk = 0x98EEFD
        for i in 0..<6 {
            disc(b.minX + 1 + CGFloat(i) * 3.3, 95, 0.65, .glass, 0.15)
        }
        // The curved ridge above the key cluster catches the thumb.
        for i in 0..<5 {
            let x = s.x - 6 + CGFloat(i) * 3
            panel(CGRect(x: x - 0.72, y: 23, width: 1.44, height: 4.5),
                  0.72, .brushed(0x80CCD8), 1.1, 0.62)
        }
        screw(w - 6, 94, 0.62)
    }

    /// A moulded family point-and-shoot with a wraparound sunset stripe.
    mutating func attic() {
        let coffee = Finish.rubber(0x412D23)
        panel(CGRect(x: -2, y: 62, width: w + 4, height: 40), 1.5, coffee, 0.57)
        let stripes = [0xB13620, 0xE96320, 0xF59A27, 0xF4D073]
        for (index, color) in stripes.enumerated() {
            let band = CGRect(x: -1, y: 62 + CGFloat(index) * 2.5, width: w + 2, height: 2.5)
            panel(band, 0, .matte(color), 0.09, 0.57)
        }
        monitor(.brushed(0xBFA682), corner: 2)
        release(coffee, teeth: 46)
        buttons(.matte(0x674E3B), 2.4, style: .underLabels)
        text("ATTIC", 11.5, 36, 18, 5.1, 0x502B1D, lettering: .stamped)
        text("36", 11.5, 45, 17, 9.1, 0x502B1D, lettering: .moulded)
        for x in [6, w - 6] { screw(x, 88, 0.57) }
        for x in [w / 2 - 48, w / 2 + 48] {
            for i in -1...1 {
                let offset = CGFloat(i) * 1.95
                panel(CGRect(x: x + offset, y: 76, width: 1.1, height: 16),
                      0.52, coffee, 0.87, 0.57)
            }
        }
        for i in 0..<3 {
            panel(CGRect(x: s.x - 8, y: 21 + CGFloat(i) * 2.6, width: 16, height: 1.2),
                  0.55, coffee, 0.32)
        }
    }

    /// A square peel-apart pack. The coloured ribs identify the pull edge of
    /// the cream cartridge, and the deep mouth above it is the print exit.
    mutating func peel() {
        let pine = 0x174136
        let x = b.midX
        let cartridge = CGRect(x: x - 36, y: -4, width: 72, height: 99)
        panel(cartridge, 6.5, .enamel(0xFFF1CA), 0.67)
        let slot = CGRect(x: x - 27, y: 5.5, width: 54, height: 3.5)
        panel(slot.insetBy(dx: -1, dy: -0.65), 2.2, .matte(0xC5B497), 0.4, 0.67)
        panel(slot, 1.5, .glass, 0.45, 1.07)
        // A folded paper leader rests over the lip of the slot. Repeat the
        // red end of the cartridge stripe so it reads against cream plastic.
        let tab = CGRect(x: x + 7, y: 1.3, width: 12, height: 6.1)
        panel(tab.offsetBy(dx: 0.3, dy: 0.35), 0.4, .matte(0xAFA085), 0.12, 1.52)
        panel(tab, 0.4, .paper(0xFFFCF2), 0.18, 1.64)
        panel(CGRect(x: tab.minX, y: tab.minY + 1.1, width: tab.width, height: 1),
              0, .paper(0xDD4930), 0.04, 1.82)
        monitor(.matte(0x675A4C), corner: 5, hood: true)
        let bands = [0xDD4930, 0xF09D2C, 0xE7C03C, 0x398875, 0x476FAA]
        for (i, color) in bands.enumerated() {
            panel(CGRect(x: x - 27 + CGFloat(i) * 10.8, y: 88.3, width: 10.8, height: 2.6),
                  0, .matte(color), 0.16, 0.67)
        }
        text("Peel 88", x, 82.5, 46, 6.1, pine, lettering: .moulded)
        release(.ivory)
        keyInk = pine
        buttons(.ivory, 6, style: .underLabels, labels: pine)
        text(design.plate, 17, 92.5, 22, 2.25, pine)
    }

    /// An infrared survey back. The stepped spectrum is a printed reference
    /// strip, repeated on the anodised collar of the red release.
    mutating func ember() {
        let pink = 0xFF90A9, plum = Finish.matte(0x562441)
        panel(CGRect(x: w - 37, y: 3, width: 32, height: 94), 5, plum, 0.61)
        for y: CGFloat in [7, 93] {
            for x in [w - 33, w - 9] { screw(x, y, 0.61) }
        }
        monitor(.brushed(0xB6375B), corner: 1.5)
        release(.brushed(0x555465), teeth: 48)
        buttons(.black, 2)
        let span = w - 91
        text("E M B E R", 23 + span / 2, 11.6, span, 7.6, 0xE2A9B9, lettering: .metal)
        text(design.plate, 23 + span / 2, 19.8, span, 2.5, pink)
        counterInk = 0xFF7786
        let colors = [0x395CCC, 0x297DC1, 0x24A3B5, 0x6FB49B, 0xDDCB80, 0xFC9A64, 0xF36648, 0xF73B4D, 0xBA2347, 0x7B214B]
        let step = b.height / CGFloat(colors.count)
        let x = b.maxX + 7
        for (i, color) in colors.enumerated() {
            let y = b.minY + CGFloat(i) * step
            panel(CGRect(x: x, y: y, width: 4, height: step - 0.5), 0.25, .enamel(color), 0.32)
        }
        text("VIS", x + 2, b.minY - 3, 10, 2.35, pink)
        text("IR", x + 2, b.maxY + 2.6, 10, 2.35, pink)
    }
}
