import SwiftUI
import UIKit

enum AppMode: Equatable { case camera, scrapbook }

enum HingeReading: Equatable { case closed, partiallyOpen, fullyOpen, absent }

/// Keep a single landscape canvas even while the host passes through a square
/// shape during a rotation. Only the outer view turns with the lock screen.
struct LockedCameraLayout {
    let size: CGSize
    let upright: Bool

    /// `ends` is kept clear at both ends of the camera, for the way to the drawer.
    init(in bounds: CGSize, ends: CGFloat = 0) {
        upright = bounds.height > bounds.width
        let long = max(bounds.width, bounds.height) - ends * 2
        let short = min(bounds.width, bounds.height)
        let width = max(1, min(long, short * 678 / 466))
        size = CGSize(width: width, height: width * 466 / 678)
    }
}

/// Only a real fold transition can trigger authentication. A camera launched
/// already open stays usable, and cancelling authentication requires a new
/// tap or fold. UIKit can briefly lose the hinge while changing screens.
struct LockScreenDrawer {
    private var wasClosed = false
    private(set) var inside = false
    private(set) var pending = false

    mutating func observe(_ reading: HingeReading) {
        switch reading {
        case .absent: return
        case .closed:
            wasClosed = true
            inside = false
            pending = false
        case .partiallyOpen, .fullyOpen:
            inside = true
            if wasClosed { pending = true }
            wasClosed = false
        }
    }

    /// A device with no hinge cannot be opened, so once a picture is safe it is offered a button instead.
    func isOffered(hasHinge: Bool, saved: Int) -> Bool { inside || (!hasHinge && saved > 0) }

    mutating func consumeRequest() -> Bool {
        guard pending else { return false }
        pending = false
        return true
    }
}

/// On a Duo, closing the phone makes it a camera and opening it shows the drawer. A phone with no hinge
/// does the same thing by turning: sideways is the camera, upright is the drawer.
func appMode(for reading: HingeReading, sideways: Bool) -> AppMode {
    switch reading {
    case .closed: .camera
    case .partiallyOpen, .fullyOpen: .scrapbook
    case .absent: sideways ? .camera : .scrapbook
    }
}

/// What kind of phone this is, once known. Bodies and the camera screen lay themselves out differently on
/// a phone with no hinge, which has no cover screen and no camera hole where a Duo's is.
@MainActor enum Device {
    static var hasHinge = true
    /// An iPad is too big to turn about like a phone: it has a label to press for the drawer and one for the camera.
    static let isPad = UIDevice.current.userInterfaceIdiom == .pad
    /// True while an iPad is held upright. The camera on the screen stays a landscape camera, so a picture
    /// taken then is trimmed to what its finder showed.
    static var padUpright = false

    /// The maker's own name for this model, such as "iPhone18,3".
    nonisolated static let model: String = {
        #if targetEnvironment(simulator)
        return ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? "simulator"
        #else
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        #endif
    }()

    /// The same instruction, said for the device in hand.
    static func say(duo: String, phone: String, pad: String) -> String {
        hasHinge ? duo : isPad ? pad : phone
    }
}

/// A phone never gains or loses a hinge, so the answer is kept and the next launch need not wait for it.
/// It is kept beside the phone's model, because settings can be restored onto a different phone.
struct HingeMemory {
    private static let key = "phoneHasHinge"
    var defaults = UserDefaults.standard
    var phone = Device.model

    /// Nil until this phone has been heard from.
    var hasHinge: Bool? { defaults.dictionary(forKey: Self.key)?[phone] as? Bool }

    /// A Duo can lose sight of its hinge while it changes screens, so a hinge once seen is never forgotten.
    func learn(_ reading: HingeReading) {
        let has = reading != .absent
        guard hasHinge != true, hasHinge != has else { return }
        var known = defaults.dictionary(forKey: Self.key) ?? [:]
        known[phone] = has
        defaults.set(known, forKey: Self.key)
    }
}

/// When the black curtain over a camera may lift: once the screen has stopped turning and the camera is drawn,
/// and has stayed that way for a few frames in case the layout is still settling. A camera slow to draw is not
/// waited for past the ceiling, nor a turn past the longest any should take. The shutter works all the while.
struct CurtainCue {
    static let ceiling: Duration = .milliseconds(500)
    static let longest: Duration = .seconds(1)
    private var steady = 0
    /// How long it had waited when the screen was last seen turning.
    private var turned = Duration.zero

    /// Asked once a frame.
    mutating func lifts(turning: Bool, drawn: Bool, waited: Duration) -> Bool {
        steady = drawn && !turning ? steady + 1 : 0
        if turning { turned = waited }
        // After a late turn, long enough for the camera to be drawn at its new shape.
        let limit = max(Self.ceiling, turned + .milliseconds(100))
        return steady >= 3 || waited >= min(Self.longest, limit)
    }
}

/// How long the camera may keep the phone from locking itself.
enum StayAwake: Equatable {
    case no, forAWhile, throughout

    /// Long enough to wait for a child to look up; short enough that a forgotten camera does not drain the phone.
    static let framing: Duration = .seconds(180)

    init(active: Bool, status: CameraModel.Status, counting: Bool) {
        guard active else { self = .no; return }
        switch status {
        case .recording: self = .throughout
        case .permissionNeeded, .failed: self = .no
        default: self = counting ? .throughout : .forAWhile
        }
    }

    /// Changes with every use of the camera in hand, and each change starts the wait again.
    @MainActor static func use(of model: CameraModel) -> String {
        "\(model.status) \(model.camera.id) \(model.zoom) \(model.flashOn) \(model.isFront) \(model.dateStampOn) "
            + "\(model.showsGrid) \(model.showsReadouts) \(model.focusLocked) \(model.automaticWinding) \(model.needsWinding)"
    }
}

/// Holding the shutter to film is said on tape after a few early pictures, until the first video is made.
enum FilmTip {
    static func shows(after pictures: Int, hasFilmed: Bool) -> Bool {
        !hasFilmed && [3, 10, 30].contains(pictures)
    }

    /// A slow press on the shutter starts a video too, and ends as a picture. Only a longer hold was meant as film.
    static func learned(from start: Date?, to end: Date = .now) -> Bool {
        guard let start else { return false }
        return end.timeIntervalSince(start) > 1.5
    }
}

extension EnvironmentValues {
    /// On an iPad, goes from the drawer back to the camera. Nil where the device itself does that.
    @Entry var backToCamera: (() -> Void)? = nil
}

@available(iOS 27.1, *)
extension HingeReading {
    /// A nil hinge means the device has no hinge. Apple recommends treating an unknown status as fully open.
    @MainActor init(_ hinge: UIHinge?) {
        guard let hinge else { self = .absent; return }
        switch hinge.status {
        case .closed: self = .closed
        case .partiallyOpen: self = .partiallyOpen
        default: self = .fullyOpen
        }
    }
}
