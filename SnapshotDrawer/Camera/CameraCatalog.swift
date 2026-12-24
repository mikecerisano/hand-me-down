import Foundation

/// One camera in the drawer. All names are invented.
struct CameraSpec: Identifiable, Equatable, Sendable {
    enum Body: Sendable {
        case pack(PackCamera)
        case pinkCompact, silverBrick, disposable, instant, handheld, camcorder, toy, rangefinder, tough, pointAndShoot
    }

    var id: String { look.id }
    /// Membership stays the same when a camera is discovered, shelved or enabled for testing.
    var cameraPack: CameraPack? {
        if case .pack(let camera) = body { return camera.pack }
        return nil
    }

    /// The frame the camera shows before a person chooses their own crop.
    var fixedAspect: Double? {
        if let custom = look as? WorkshopLook {return custom.recipe.aspect}
        return switch body {
        case .instant: 1
        case .pack(let camera): Double(camera.aspect)
        default: nil
        }
    }

    let body: Body
    let look: any Look
    let name: String
    let era: String
    let trait: String
    let shutterSound: (clip: Clips.Clip, volume: Float)
    var zoomSound: (clip: Clips.Clip, volume: Float)? = nil
    /// Whether this kind of camera burned a date into the corner.
    let hasDateStamp: Bool
    /// Whether the film can be advanced with a thumb wheel.
    var windsOn = false
    /// Whether the flash lamp shows a charging cycle.
    var flashCharges = false
    /// Uses the phone's widest lens, where there is one.
    var takesItAllIn: Bool { look.id == "tough" }
    /// Whether it has a flash at all. A games console's camera cartridge never did.
    var hasFlash = true
    // Only the unlocked app installs these immutable, local revisions.
    var workshopRevision: RecipeRevision? = nil
    var workshopTile: Data? = nil

    static func == (lhs: CameraSpec, rhs: CameraSpec) -> Bool { lhs.id == rhs.id }
}

enum CameraCatalog {
    static let included: [CameraSpec] = [
        CameraSpec(body: .pinkCompact, look: PinkCompactLook(), name: "Pixie P80", era: "2008",
                   trait: "bright, clean colour and a hard little flash", shutterSound: (.digitalShutter, 0.6),
                   zoomSound: (.zoomMotor, 0.28), hasDateStamp: true),
        CameraSpec(body: .silverBrick, look: SilverBrickLook(), name: "Argenta 2.0", era: "2002",
                   trait: "two megapixels, cool and a touch soft", shutterSound: (.digitalShutter, 0.6),
                   zoomSound: (.zoomMotorLow, 0.28), hasDateStamp: true, flashCharges: true),
        CameraSpec(body: .disposable, look: DisposableLook(), name: "FunSnap 27", era: "1996",
                   trait: "warm film, grain and dark corners", shutterSound: (.plasticShutter, 0.6),
                   hasDateStamp: false, windsOn: true, flashCharges: true),
        CameraSpec(body: .instant, look: InstantLook(), name: "Popprint", era: "1999",
                   trait: "square, creamy and faded like a print left in the sun", shutterSound: (.instantEject, 0.55),
                   hasDateStamp: false),
        CameraSpec(body: .handheld, look: HandheldLook(), name: "Pocketron", era: "2001",
                   trait: "four shades of green in big even dots", shutterSound: (.phoneShutter, 0.6),
                   hasDateStamp: false, hasFlash: false),
        CameraSpec(body: .camcorder, look: CamcorderLook(), name: "TapeMate DV", era: "2001",
                   trait: "video stills, soft with scan lines", shutterSound: (.camcorderShutter, 0.6),
                   zoomSound: (.zoomMotorTape, 0.18), hasDateStamp: true),
        CameraSpec(body: .toy, look: ToyLook(), name: "Bloop Jr.", era: "2006",
                   trait: "loud colours in chunky pixels", shutterSound: (.plasticShutter, 0.6),
                   hasDateStamp: false),
        CameraSpec(body: .rangefinder, look: RangefinderLook(), name: "Kestrel II", era: "1957",
                   trait: "black and white film with real grain", shutterSound: (.plasticShutter, 0.6),
                   hasDateStamp: false),
        CameraSpec(body: .tough, look: ToughLook(), name: "Rhino WP", era: "2009",
                   trait: "takes it all in, and bends the edges", shutterSound: (.digitalShutter, 0.6),
                   zoomSound: (.zoomMotorHigh, 0.26), hasDateStamp: true),
        // Retains the "superzoom" look ID so older pictures still open.
        CameraSpec(body: .pointAndShoot, look: SuperzoomLook(), name: "Vesper 35", era: "1994",
                   trait: "golden film, sharp and kind to faces", shutterSound: (.motorShutter, 0.7),
                   hasDateStamp: true, flashCharges: true),
    ]

    static let all = included + PackCamera.allCases.map(\.spec)

    static func camera(id: String) -> CameraSpec { all.first { $0.id == id } ?? all[0] }

    /// The camera `offset` places along the drawer, wrapping at both ends.
    static func camera(after id: String, by offset: Int) -> CameraSpec {
        guard let index = all.firstIndex(where: { $0.id == id }) else { return all[0] }
        return all[((index + offset) % all.count + all.count) % all.count]
    }
}
