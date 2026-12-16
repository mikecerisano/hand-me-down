import Foundation

/// Validated, data-only input. Older drafts must be converted in the Workshop first.
struct WorkshopRecipe: Sendable {
    enum Failure: Error, Equatable {
        case invalidFormat, invalidFields, invalidFrame, invalidField(String)
    }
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
              Set(raw.keys) == Self.fields else { throw Failure.invalidFields }
        guard raw["format"] as? String == "handmedown-workshop-3" else { throw Failure.invalidFormat }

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
        name = title
        body = try choice("body", "Compact", "Instant", "Rangefinder")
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
        halation = try knob("halation", 0...100)
        vignette = try knob("vignette", 0...100)
    }
}
