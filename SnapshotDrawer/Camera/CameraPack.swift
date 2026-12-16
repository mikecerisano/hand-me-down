import Foundation

/// The included cameras share a strength setting. Each prototype adjusts
/// a different property, so its number only makes sense on that camera.
enum LookRuler: Hashable, Sendable {
    case strength, pack(PackCamera)

    init(_ id: String) {
        if let camera = PackCamera(rawValue: id) { self = .pack(camera) }
        else { self = .strength }
    }
}

extension PhotoRecord {
    /// The part actually visible when a gesture starts. A wide gate can pan
    /// vertically even before the first pinch. Only commit it on a real edit.
    var framingEdits: Edits {
        var framing = edits ?? Edits()
        if framing.aspect == nil {
            framing.aspect = CameraCatalog.camera(id: lookID).fixedAspect
        }
        return framing
    }
}

/// Pack membership controls what can be picked up. Saved pictures always use the full catalogue.
enum CameraPack: String, CaseIterable, Sendable {
    case cinema, professional, digicam, analog, instant, experimental

    static func previews(in arguments: [String]) -> Set<Self> {
        guard let flag = arguments.firstIndex(of: "-cameraPacks"),
              let names = arguments.dropFirst(flag + 1).first else { return [] }
        if names == "all" { return Set(allCases) }
        return Set(names.split(separator: ",").compactMap { Self(rawValue: String($0)) })
    }
}

/// The app and the Lock Screen compile the same choice. A saved bag, a handoff
/// or an old print can name a camera but can never expand this lineup.
struct CameraLineup: Equatable, Sendable {
    let showsAllIncluded: Bool
    let packs: Set<CameraPack>
    let selection: CaptureContext.Selection

    static let standard = CameraLineup(showsAllIncluded: false, packs: [], selection: .camera)
    static let beta = CameraLineup(showsAllIncluded: true, packs: Set(CameraPack.allCases),
                                   selection: .betaCamera)

    static let current: CameraLineup = {
        #if HANDMEDOWN_CAMERA_BETA
        return .beta
        #elseif DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        #if HANDMEDOWN_ALL_PACKS
        let packs = Set(CameraPack.allCases)
        #else
        let packs = CameraPack.previews(in: arguments)
        #endif
        return CameraLineup(showsAllIncluded: arguments.contains("-camera"), packs: packs, selection: .camera)
        #else
        return .standard
        #endif
    }()
}

/// Stable storage keys, independent of the display names and the order on the shelf.
enum PackCamera: String, CaseIterable, Sendable {
    case blockbuster = "cinema-blockbuster"
    case storybook = "cinema-storybook"
    case midnight = "cinema-midnight"
    case dreamscape = "cinema-dreamscape"
    case grindhouse = "cinema-grindhouse"
    case sitter = "professional-sitter"
    case spark = "digicam-spark"
    case attic = "analog-attic"
    case peel = "instant-peel"
    case ember = "experimental-ember"

    var pack: CameraPack {
        switch self {
        case .blockbuster, .storybook, .midnight, .dreamscape, .grindhouse: .cinema
        case .sitter: .professional
        case .spark: .digicam
        case .attic: .analog
        case .peel: .instant
        case .ember: .experimental
        }
    }

    /// Only the bag and the editor adjust the look. Labels describe what
    /// happens to the picture when the ruler moves from left to right.
    var lookControl: (name: String, ends: (String, String)) {
        switch self {
        case .blockbuster: ("Blue streaks", ("fainter", "stronger"))
        case .storybook: ("Colour", ("rich", "muted"))
        case .midnight: ("Red glow", ("fainter", "stronger"))
        case .dreamscape: ("Soft focus", ("clear", "dreamy"))
        case .grindhouse: ("Grain", ("smooth", "coarse"))
        case .sitter: ("Fill light", ("less", "more"))
        case .spark: ("Star glints", ("fainter", "brighter"))
        case .attic: ("Colour drift", ("less", "more"))
        case .peel: ("Soft edges", ("sharp", "soft"))
        case .ember: ("Leaves", ("greener", "redder"))
        }
    }

    var aspect: CGFloat {
        switch self {
        case .blockbuster: 2.39
        case .midnight: 1.85
        case .dreamscape: 5.0 / 3
        case .sitter, .attic, .ember: 1.5
        case .peel: 1
        case .storybook, .grindhouse, .spark: 4.0 / 3
        }
    }

    var spec: CameraSpec {
        func camera(_ name: String, _ year: String, _ trait: String, _ clip: Clips.Clip,
                    _ volume: Float) -> CameraSpec {
            CameraSpec(body: .pack(self), look: PackLook(camera: self), name: name, era: year,
                       trait: trait, shutterSound: (clip, volume), hasDateStamp: self == .spark,
                       flashCharges: self == .spark)
        }
        return switch self {
        case .blockbuster:
            camera("Marquee X", "2007", "a wide frame and blue streaks from points of light", .marquee, 0.61)
        case .storybook:
            camera("Storybook 35", "1965", "warm pastels, pale blacks and very fine grain", .storybook, 0.53)
        case .midnight:
            camera("Nocturne 500T", "1998", "cool night film with red halos around lamps", .nocturne, 0.35)
        case .dreamscape:
            camera("Reverie S", "1978", "soft light spilling around bright edges", .reverie, 0.38)
        case .grindhouse:
            camera("Ripcord 16R", "1972", "rough 16 mm grain and restless movie frames", .ripcord, 0.54)
        case .sitter:
            camera("Sitter 400", "1998", "portrait film with gentle highlights and quiet greens", .sitter, 0.76)
        case .spark:
            camera("Spark S3", "2003", "icy flash and tiny four-point stars on bright lights", .spark, 0.37)
        case .attic:
            camera("Attic 36", "1983", "expired film with colour drift at the edges", .attic, 0.54)
        case .peel:
            camera("Peel 88", "1971", "a cool square print with soft, uneven corners", .peel, 0.55)
        case .ember:
            camera("Ember", "1991", "false colour with crimson leaves and deep blue skies", .ember, 0.48)
        }
    }
}
