import Foundation

extension PackHardware {
    /// A shoulder rig seen from the operator's side. The monitor bolts to a
    /// graphite cage, with a red anodised latch and a separate record grip.
    mutating func blockbuster() {
        let graphite = Finish.matte(0x393E43)
        let metal = Finish.brushed(0x52575B)
        let grip = CGRect(x: w - 37, y: 2, width: 35, height: 96)
        panel(grip, 5, .rubber(0x111317), 0.65)
        panel(CGRect(x: w - 34, y: 35, width: 29, height: 43), 2, graphite, 0.16, 0.65)
        for x in [w - 33, w - 6] {
            screw(x, 6, 0.65)
            screw(x, 94, 0.65)
        }
        // Recessed red square with a machined guard. The whole cap depresses.
        let seat = CGRect(x: s.x - 11.5, y: s.y - 12.7, width: 23, height: 25.4)
        panel(seat, 5, metal, 1.25, 0.65)
        panel(seat.insetBy(dx: 1.2, dy: 1.2), 4, .black, 0.48, 1.9)
        panel(seat.insetBy(dx: 3.15, dy: 3.15), 2.8, .enamel(accent), 2.5, 2.38, name: "shutter")
        text("REC", s.x, s.y, 14, 5.1, 0xFFF4DF)
        buttons(.matte(0x202326), 1.2)
        for key in design.keys {
            panel(CGRect(x: key.minX + 1.35, y: key.midY - 2.2, width: 0.7, height: 4.4),
                  0.25, .matte(0xBCC0BB), 0.1, 2.65)
        }
        // Modular mounting rails hug the monitor even on a short phone.
        let cage = b.insetBy(dx: -3.1, dy: -3.1)
        panel(cage, 3.3, graphite, 0.68)
        monitor(.brushed(0x62656A), corner: 2.3)
        for x in [b.minX + 2.05, b.maxX - 2.05] {
            screw(x, b.minY + 2.05, 2.98)
            screw(x, b.maxY - 2.05, 2.98)
        }
        let plate = CGRect(x: 22, y: 5.5, width: min(66, w - 90), height: 12.5)
        let gap = cage.minY - 33
        if gap > 6 {
            let slots = Int((cage.width - 10) / 6.5)
            for i in 0..<slots {
                let x = cage.midX + (CGFloat(i) - CGFloat(slots - 1) / 2) * 6.5
                panel(CGRect(x: x - 1.8, y: 32 + gap / 2, width: 3.6, height: 1.8), 0.8, .glass, 0.16)
            }
        }
        // A bolted channel between the operator's grip and the camera cage.
        panel(CGRect(x: w - 41.5, y: 5, width: 2, height: 90), 0.8, metal, 0.9)
        for y: CGFloat in [9, 49, 91] { screw(w - 40.5, y, 0.9) }
        panel(plate, 1, .black, 0.45)
        panel(CGRect(x: 23.2, y: 6.8, width: 2.2, height: 9.9), 0.2, .enamel(accent), 0.3, 0.45)
        text("MARQUEE X", plate.midX + 1.8, plate.midY, plate.width - 7, 8.1, 0xC9C7BB, lettering: .moulded)
        text("TAKE", design.counter.midX, 5.3, 18, 2.65, 0xC6C8CA, Self.mono)
        counterInk = 0xFA604B
        let rail = CGRect(x: cage.minX, y: 23.4, width: cage.width, height: 7)
        panel(rail, 1.5, .black, 0.65)
        for x in [rail.minX + 5, rail.maxX - 5] {
            disc(x, rail.midY, 2.25, metal, 0.5, 0.65)
            disc(x, rail.midY, 1.4, .glass, 0.12, 1.15)
        }
        let tape = CGPoint(x: rail.minX + 14.5, y: rail.midY)
        cameraTape(at: tape, lift: 0.65)
        text(design.plate, max(rail.midX, tape.x + 27), rail.midY, 36, 3.4, 0xE9E8E1, Self.mono)
        if cage.minX > 13 {
            let x = cage.minX / 2
            panel(CGRect(x: x - 4.5, y: 39, width: 9, height: 55), 2, graphite, 0.7)
            for y: CGFloat in [44, 55.25, 66.5, 77.75, 89] {
                disc(x, y, 2.7, metal, 0.38, 0.7)
                disc(x, y, 1.9, .glass, 0.12, 1.08)
            }
        }
    }

    /// Enamel over a brass casting, with a leatherette magazine door and
    /// an exposed metering sprocket in the top plate.
    mutating func storybook() {
        let pine = 0x154D46, cocoa = 0x482612
        panel(CGRect(x: -1, y: 22, width: w + 2, height: 62), 2, .brass, 0.32)
        panel(CGRect(x: -1, y: 23, width: w + 2, height: 60), 2, .leather(pine), 0.36, 0.32)
        let door = b.insetBy(dx: -3.6, dy: -2.3)
        panel(door, 6.6, .matte(0x0A322D), 0.4, 0.68)
        monitor(.brass, corner: 4.2, hood: true)
        for y in [door.minY + 1, door.maxY - 1.65] {
            panel(CGRect(x: b.minX + 6, y: y, width: b.width - 12, height: 0.65), 0.3, .brass, 0.26, 1.08)
        }
        for x in [door.minX + 2.2, door.maxX - 2.2] {
            screw(x, door.midY, 1.08, slot: true)
        }
        text("Storybook", w / 2, 91.3, min(w - 64, 65), 9.6, cocoa, lettering: .stamped)
        text("35 mm", 20, 91.5, 18, 3.8, cocoa)
        text("SERIES 65", w - 20, 91.5, 20, 3, cocoa, Self.narrow)
        let hub = w / 2 - 3
        sprocket(hub, 12, 7.8, .brass, .enamel(pine))
        let feed = hub - 17.5
        disc(feed, 12, 8.2, .black, 0.6)
        disc(feed, 12, 7.8, .brass, 1.5, 0.6, teeth: 38)
        disc(feed, 12, 6.4, .enamel(pine), 0.56, 2.1)
        disc(feed, 12, 2.15, .brass, 0.64, 2.66)
        screw(feed, 12, 3.3, slot: true)
        for i in 0..<5 {
            let a = CGFloat(i) * 2 * .pi / 5
            disc(feed + 4.5 * sin(a), 12 - 4.5 * cos(a), 1.1, .brass, 0.3, 2.66)
        }
        release(.brass, teeth: 54)
        keyInk = pine
        buttons(.ivory, 6, style: .underLabels)
        for i in 0..<3 {
            panel(CGRect(x: door.maxX + 0.4, y: 33 + CGFloat(i) * 11, width: 2.4, height: 10.6), 0.6, .brass, 1.1, 0.68)
        }
        screw(6, 93, slot: true)
        screw(w - 6, 93, slot: true)
    }

    mutating func midnight() {
        let frost = 0xC6DFF8
        panel(CGRect(x: -2, y: 60, width: w + 4, height: 42), 5, .rubber(0x111B2C), 0.65)
        panel(CGRect(x: 20, y: 60.4, width: w - 25, height: 0.6), 0.2, .brushed(0x8CABC4), 0.25, 0.65)
        release(.brushed(0x495A70), teeth: 64)
        buttons(.matte(0x313E54), 7, style: .icons)
        monitor(.brushed(0x93AACA), corner: 1.45)
        for x in [5.0, w - 5] { screw(x, 94, 0.65) }
        text("N O C T U R N E", w / 2 - 2, 69, min(w - 76, 62), 6.4, frost, lettering: .metal)
        counterInk = 0xFF9A5A
        text("500T   /   1.85", design.counter.midX, 92.5, 29, 3.1, frost, Self.narrow)
        // Locate the orange witness stripe above the display.
        panel(CGRect(x: b.minX, y: b.minY - 2.7, width: b.width, height: 0.65), 0.2, .matte(0x0B1422), 0.15)
        panel(CGRect(x: b.minX, y: b.minY - 2.7, width: 16, height: 0.65), 0.2, .enamel(accent), 0.25)
        if b.minX > 42 {
            for i in 0..<5 {
                panel(CGRect(x: b.minX - 14, y: b.midY - 9 + CGFloat(i) * 4.5, width: 9, height: 1.4), 0.7, .black, 0.4)
            }
        }
    }

    mutating func dreamscape() {
        let plum = 0x653755, pearl = Finish.enamel(0xF2DFE5)
        // Nested scallops and long chrome keys, like an opera glass.
        panel(CGRect(x: w - 34, y: 3, width: 28, height: 94), 14, pearl, 0.65)
        release(.chrome)
        // A scalloped thumb rest, cast into the pearlescent grip.
        for i in 0..<3 {
            let span = CGFloat(12 - 3 * i)
            panel(CGRect(x: s.x - span / 2, y: 42 + CGFloat(i) * 2.7, width: span, height: 1.3),
                  0.65, pearl, 1.15, 0.65)
        }
        monitor(.brushed(0xDEB6AE), corner: 6, hood: true)
        keyInk = plum
        switchInk = plum
        buttons(.enamel(0xEACAD6), 5)
        let width = w - 67
        text("Reverie S", 22 + width / 2, 11.4, width, 9.2, plum, lettering: .stamped)
        text(design.plate, b.midX, 93, 48, 4.45, plum)
        counterInk = 0xFCD5E7
        for side: CGFloat in [-1, 1] {
            for i in 0..<3 {
                let length = 10 - CGFloat(i) * 2.7
                let x = b.midX + side * (24 + length / 2)
                panel(CGRect(x: x - length / 2, y: 91 + CGFloat(i) * 1.65, width: length, height: 0.6),
                      0.3, .brushed(0xB68785), 0.24)
            }
            let x = b.midX + side * (b.width / 2 + 3)
            for dy: CGFloat in [-6, 0, 6] {
                disc(x, b.midY + dy, dy == 0 ? 1.7 : 0.85, .chrome, 0.6)
            }
        }
    }

    mutating func grindhouse() {
        let olive = Finish.matte(0x65634C), tin = Finish.brushed(0xA3997B)
        panel(CGRect(x: -3, y: -2, width: w + 6, height: 24), 2, olive, 0.68)
        panel(CGRect(x: b.midX - 33, y: 81.7, width: 66, height: 16), 3, .black, 0.65)
        monitor(tin, corner: 2.8, hood: true)
        release(.black, teeth: 38)
        buttons(olive, 1.2)
        let tag = CGRect(x: 23, y: 5, width: min(w - 84, 61), height: 13)
        panel(tag, 0.6, .matte(0xD6B56C), 0.28, 0.68)
        text("RIPCORD 16R", tag.midX, tag.midY, tag.width - 3, 5.4, 0x211F18, lettering: .stamped)
        // The spring motor sits beside the finder. A vertical film guide runs
        // along the feed edge of the removable magazine.
        let x = (b.minX - 9) / 2
        let radius = min(15.25, x - 6)
        sprocket(x, 46, radius, tin, .black)
        text(design.plate, x, 68, 34, 3.1, 0xFFE4AC)
        let strip = CGRect(x: b.minX - 9, y: 28, width: 6, height: 52)
        panel(strip, 0.6, .black, 0.38)
        for i in 0..<10 {
            panel(CGRect(x: strip.minX + 1.45, y: 30 + CGFloat(i) * 5, width: 3.1, height: 2.6), 0.3, tin, 0.18, 0.38)
        }
        counterInk = 0xFFE8A0
    }
}
