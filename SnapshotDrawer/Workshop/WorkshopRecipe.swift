import Foundation

/// Validated, data-only input. Older drafts must be converted in the Workshop first.
struct WorkshopRecipe: Sendable {
    enum Failure: Error, Equatable {
        case invalidFormat, invalidFields, invalidFrame, invalidField(String)
    }
    enum GrainStyle: String, Sendable, CaseIterable {
        case medium = "Medium format", film35 = "35mm", film16 = "16mm", super8 = "Super 8"
        case pushed = "Pushed", silver = "Silver", digital = "Digital"
    }
    struct Darkroom: Sendable {
        enum Stock: String, Sendable { case neutral = "Neutral", portrait = "Portrait", tungsten = "Tungsten", chrome = "Chrome" }
        enum Paper: String, Sendable { case neutral = "Neutral", matte = "Matte", gloss = "Gloss", newsprint = "Newsprint" }
        enum Filter: String, Sendable { case clear = "Clear", yellow = "Yellow", red = "Red", green = "Green" }
        let stock: Stock
        let paper: Paper
        let filter: Filter
        let development, toe, rolloff, lowTone, highTone, reds, foliage, sky, grainBias: Double
        static let fields: Set<String> = ["stock","paper","filter","development","toe","rolloff",
                                          "lowTone","highTone","reds","foliage","sky","grainBias"]
    }
    let darkroom: Darkroom?
    let grainStyle: GrainStyle?
    let grainSize, roughness: Double
    let flare: String
    let streak, span: Double
    let name, body, finish, shell, accent, shutter, detail, frame, palette: String
    let exposure, contrast, shadows, highlights, warmth, tint, saturation: Double
    let fade, grain, bloom, halation, vignette: Double

    static let fields: Set<String> = [
        "format", "name", "body", "finish", "shell", "accent", "shutter", "detail", "frame", "palette",
        "exposure", "contrast", "shadows", "highlights", "warmth", "tint", "saturation", "fade",
        "grain", "bloom", "halation", "vignette"
    ]

    init(json: Data) throws {
        guard json.count <= 8192,
              let raw = try JSONSerialization.jsonObject(with: json) as? [String: Any],
              let version = raw["format"] as? String else { throw Failure.invalidFields }
        let advanced = version == "handmedown-workshop-7"
        let textured = version == "handmedown-workshop-6" || (advanced && raw["grainStyle"] != nil)
        let latest = advanced || textured || version == "handmedown-workshop-5"
        switch version {
        case "handmedown-workshop-3":
            guard Set(raw.keys) == Self.fields else { throw Failure.invalidFields }
        case "handmedown-workshop-4", "handmedown-workshop-5", "handmedown-workshop-6", "handmedown-workshop-7":
            var fields = Self.fields.union(["by","parts"])
            if latest { fields.formUnion(["flare","streak","span"]) }
            if advanced { fields.formUnion(Darkroom.fields) }
            if textured { fields.formUnion(["grainStyle","grainSize","roughness"]) }
            guard Set(raw.keys) == fields,
                  let by = raw["by"] as? String, by.unicodeScalars.count <= 32,
                  by.isEmpty || !by.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  by.unicodeScalars.allSatisfy({ s in
                      let v = s.value
                      return v >= 32 && v != 127 && !(0x202A...0x202E).contains(v) && !(0x2066...0x2069).contains(v)
                  }) else { throw Failure.invalidField("by") }
            try Self.validateParts(raw["parts"], latest:latest)
        default: throw Failure.invalidFormat
        }

        func choice(_ key: String, _ values: String...) throws -> String {
            guard let s = raw[key] as? String, values.contains(s) else { throw Failure.invalidField(key) }
            return s
        }
        func paint(_ key: String) throws -> String {
            guard let s = raw[key] as? String, s.utf8.count == 7, s.first == "#",
                  s.dropFirst().allSatisfy({ $0.isASCII && $0.isHexDigit }) else { throw Failure.invalidField(key) }
            return s
        }
        func knob(_ key: String, _ range: ClosedRange<Int> = -100...100) throws -> Double {
            guard let n = raw[key] as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
                  range.contains(n.intValue), n.doubleValue == Double(n.intValue) else {
                throw Failure.invalidField(key)
            }
            return n.doubleValue
        }
        guard let title = raw["name"] as? String, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              title.unicodeScalars.count <= 22, title.unicodeScalars.allSatisfy({ scalar in
                  let v = scalar.value
                  return v >= 32 && v != 127 && !(0x202A...0x202E).contains(v) && !(0x2066...0x2069).contains(v)
              }) else { throw Failure.invalidField("name") }
        if advanced {
            guard let stock = Darkroom.Stock(rawValue: raw["stock"] as? String ?? ""),
                  let paper = Darkroom.Paper(rawValue: raw["paper"] as? String ?? ""),
                  let filter = Darkroom.Filter(rawValue: raw["filter"] as? String ?? "") else {
                throw Failure.invalidFields
            }
            darkroom = try Darkroom(stock: stock, paper: paper, filter: filter,
                development: knob("development"), toe: knob("toe"), rolloff: knob("rolloff",0...100),
                lowTone: knob("lowTone"), highTone: knob("highTone"), reds: knob("reds"),
                foliage: knob("foliage"), sky: knob("sky"), grainBias: knob("grainBias"))
        } else { darkroom = nil }
        name = title
        body = try latest ? choice("body","Compact","Instant","Rangefinder","Cinema","Dive","Toy","Studio","VHS") : choice("body","Compact","Instant","Rangefinder")
        flare = try latest ? choice("flare","Blue","Amber","White") : "Blue"
        streak = try latest ? knob("streak", 0...100) : 0
        span = try latest ? knob("span", 10...100) : 55
        if textured {
            guard let key = raw["grainStyle"] as? String, let style = GrainStyle(rawValue: key)
            else { throw Failure.invalidField("grainStyle") }
            grainStyle = style
            grainSize = try knob("grainSize")
            roughness = try knob("roughness")
        } else {
            grainStyle = nil
            grainSize = 0
            roughness = 0
        }
        finish = try choice("finish", "Enamel", "Aluminium", "Rubber")
        shell = try paint("shell")
        accent = try paint("accent")
        shutter = try choice("shutter", "Round", "Pill", "Square")
        detail = try choice("detail", "Stripes", "Tape", "Plain")
        frame = try choice("frame", "4:3", "1:1", "2.39:1")
        palette = try choice("palette", "Colour", "Silver", "Sepia")
        exposure = try knob("exposure", -20...20)
        contrast = try knob("contrast")
        shadows = try knob("shadows")
        highlights = try knob("highlights")
        warmth = try knob("warmth")
        tint = try knob("tint")
        saturation = try knob("saturation")
        fade = try knob("fade", 0...100)
        grain = try knob("grain", 0...100)
        bloom = try knob("bloom", 0...100)
        halation = try knob("halation", version.hasSuffix("-4") || latest ? 0...200 : 0...100)
        vignette = try knob("vignette", 0...100)
    }
}

extension WorkshopRecipe {
    static let dimensions: [String:(Int,Int,Int,Int)] = [
        // Begin dimensions
        "Finder": (350, 265, 55, 135),
        "Shutter": (88, 88, 75, 165),
        "Badge": (192, 49, 65, 145),
        "Dial": (114, 114, 65, 140),
        "Zoom": (110, 43, 80, 140),
        "Flash": (92, 45, 80, 145),
        "Timer": (58, 58, 80, 150),
        "Flip": (58, 58, 80, 150),
        "Play": (58, 58, 80, 150),
        "Speaker": (36, 63, 70, 170),
        "Counter": (82, 47, 75, 155),
        "Grip": (61, 221, 65, 140),
        "Eyepiece": (94, 46, 70, 135),
        "Screw": (12, 12, 85, 145),
        "Slot": (226, 16, 65, 165),
        "Grid": (58, 58, 80, 150),
        "Wheel": (100, 45, 75, 150),
        "Lamp": (26, 26, 85, 165),
        "Meter": (122, 73, 68, 150),
        "Rewind": (80, 80, 70, 142),
        "Lever": (111, 46, 70, 160),
        "Shoe": (99, 71, 70, 135),
        "Latch": (44, 96, 70, 155),
        "Strap": (55, 66, 70, 145),
        "Level": (108, 35, 72, 150),
        "Grille": (90, 63, 70, 140),
        "Flashbulb": (116, 55, 70, 160),
        "Tally": (85, 27, 70, 180),
        "Record": (62, 62, 78, 145),
        "Focus": (77, 43, 75, 155),
        "Cassette": (150, 68, 70, 155),
        "Date": (111, 38, 75, 156),
        "ISO": (70, 70, 76, 150),
        "Rivet": (22, 22, 65, 160),
        // End dimensions
    ]

    static func validateParts(_ input: Any?, latest:Bool) throws {
        let error = Failure.invalidField("parts")
        guard let rows = input as? [[String:Any]], (2...(latest ? 24 : 18)).contains(rows.count) else { throw error }
        var seen = Set<String>()
        var boxes: [(x:Int,y:Int,w:Int,h:Int)] = []
        for row in rows {
            guard row.count == (row["shape"] == nil ? 4 : 5), let kind = row["kind"] as? String,
                  let (width,height,low,high) = dimensions[kind],
                  latest || ["Finder","Shutter","Badge","Dial","Zoom","Flash","Timer","Flip","Play","Speaker","Counter","Grip","Eyepiece","Screw","Slot","Grid","Wheel","Lamp"].contains(kind),
                  seen.insert(kind).inserted || kind == "Screw" || kind == "Rivet" else { throw error }
            var (w,h) = (width,height)
            if let shape = row["shape"] {
                guard kind == "Finder", let choice = shape as? String else { throw error }
                switch choice {
                case "Wide": h = 160
                case "Square": w = 265
                default: throw error
                }
            }
            func number(_ key: String,_ range: ClosedRange<Int>) throws -> Int {
                guard let value = row[key] as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID(),
                      range.contains(value.intValue), value.doubleValue == Double(value.intValue) else { throw error }
                return value.intValue
            }
            let size = try number("size",low...high)
            let dx = (w * size + 99)/100, dy = (h * size + 99)/100
            let x = try number("x",(20+dx)...(1180-dx))
            let y = try number("y",(20+dy)...(770-dy))
            guard boxes.allSatisfy({ abs($0.x-x) >= dx+$0.w+12 || abs($0.y-y) >= dy+$0.h+12 }) else { throw error }
            boxes.append((x,y,dx,dy))
        }
        guard seen.isSuperset(of:["Finder","Shutter"]) else { throw error }
    }
}
