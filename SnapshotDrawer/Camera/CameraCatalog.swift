import Foundation

/// One camera in the drawer. All names are invented.
struct CameraSpec: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    /// Whether this kind of camera burned a date into the corner.
    let hasDateStamp: Bool
    /// Whether the film has to be wound on by hand before the next picture.
    var windsOn = false
    /// Whether the flash takes a moment to charge, during which the shutter will not fire.
    var flashCharges = false
    /// Whether it has a flash at all. A games console's camera cartridge never did.
    var hasFlash = true
    /// The year this kind of camera belongs to.
    var era = "2008"

    /// What this camera does to a picture, in a few words.
    var trait: String {
        switch id {
        case "pink-compact": "bright, clean colour and a hard little flash"
        case "silver-brick": "two megapixels, cool and a touch soft"
        case "disposable": "warm film, grain and dark corners"
        case "instant": "square, creamy and faded like a print left in the sun"
        case "flip-phone": "four shades of green in big even dots"
        case "camcorder": "video stills, soft with scan lines"
        case "toy": "loud colours in chunky pixels"
        case "bw-rangefinder": "black and white film with real grain"
        case "tough": "punchy holiday colour, sharp to the corners"
        case "superzoom": "golden film, sharp and kind to faces"
        default: ""
        }
    }
}

enum CameraCatalog {
    static let all: [CameraSpec] = [
        CameraSpec(id: "pink-compact", name: "Pixie P80", hasDateStamp: true, era: "2008"),
        CameraSpec(id: "silver-brick", name: "Argenta 2.0", hasDateStamp: true, flashCharges: true, era: "2002"),
        CameraSpec(id: "disposable", name: "FunSnap 27", hasDateStamp: false, windsOn: true, flashCharges: true, era: "1996"),
        CameraSpec(id: "instant", name: "Popprint", hasDateStamp: false, era: "1999"),
        CameraSpec(id: "flip-phone", name: "Pocketron", hasDateStamp: false, hasFlash: false, era: "2001"),
        CameraSpec(id: "camcorder", name: "TapeMate DV", hasDateStamp: true, era: "2001"),
        CameraSpec(id: "toy", name: "Bloop Jr.", hasDateStamp: false, era: "2006"),
        CameraSpec(id: "bw-rangefinder", name: "Kestrel II", hasDateStamp: false, era: "1957"),
        CameraSpec(id: "tough", name: "Rhino WP", hasDateStamp: true, era: "2009"),
        // Kept under the id of the camera it replaced, so pictures taken with that one still open.
        CameraSpec(id: "superzoom", name: "Vesper 35", hasDateStamp: true, flashCharges: true, era: "1994"),
    ]

    static func camera(id: String) -> CameraSpec { all.first { $0.id == id } ?? all[0] }

    /// The camera `offset` places along the drawer, wrapping at both ends.
    static func camera(after id: String, by offset: Int) -> CameraSpec {
        guard let index = all.firstIndex(where: { $0.id == id }) else { return all[0] }
        return all[((index + offset) % all.count + all.count) % all.count]
    }
}
