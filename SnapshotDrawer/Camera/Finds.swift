import Foundation
import Observation

/// Which cameras have been found. Three are in the drawer from the start, ready to shoot; the other seven
/// turn up among the prints, one for every few pictures taken. Nothing here ever stands between a person
/// and a picture: the camera in hand always works.
@MainActor @Observable final class Finds {
    static let shared = Finds()

    static let starting = ["pink-compact", "disposable", "instant"]
    /// The order the rest turn up in: the most different from what is already in hand first.
    static let hidden = ["flip-phone", "bw-rangefinder", "toy", "silver-brick", "camcorder", "tough", "superzoom"]
    /// How many pictures in the drawer it takes for each next camera to turn up.
    static let picturesEach = 3

    private(set) var found: Set<String>
    /// Cameras found but left on the shelf at home: kept, but not carried, so a swipe on the camera passes them by.
    private(set) var shelved: Set<String>
    private let defaults: UserDefaults
    /// Runs that name a camera on the command line are for looking at cameras: every one is to hand.
    private let everything: Bool
    private static let key = "camerasFound"
    private static let shelfKey = "camerasShelved"

    #if DEBUG
    private static let lookingAtCameras = ProcessInfo.processInfo.arguments.contains("-camera")
    #else
    private static let lookingAtCameras = false
    #endif

    init(defaults: UserDefaults = .shelf, everything: Bool = Finds.lookingAtCameras) {
        self.defaults = defaults
        self.everything = everything
        found = Set(defaults.stringArray(forKey: Self.key) ?? Self.starting)
        shelved = Set(defaults.stringArray(forKey: Self.shelfKey) ?? [])
        // The camera last in hand is found, however it got there (it may be from before cameras were hidden).
        if let inHand = defaults.string(forKey: "camera") { found.insert(CameraCatalog.camera(id: inHand).id) }
    }

    /// The cameras that can be swiped between, in the drawer's order.
    var cameras: [CameraSpec] {
        everything ? CameraCatalog.all : CameraCatalog.all.filter { found.contains($0.id) }
    }

    /// The cameras in the bag: found and not left on the shelf, in the drawer's order. Never empty: with
    /// everything shelved (which shelving itself refuses) every found camera is carried.
    var carried: [CameraSpec] {
        let row = cameras.filter { !shelved.contains($0.id) }
        return row.isEmpty ? cameras : row
    }

    func isCarried(_ id: String) -> Bool { carried.contains { $0.id == id } }

    /// The carried camera `offset` places along from this one, wrapping at both ends. From a camera that is
    /// not carried (just put on the shelf while in hand), the nearest carried one that way along the drawer.
    func camera(after id: String, by offset: Int) -> CameraSpec {
        let row = carried
        guard let first = row.first else { return CameraCatalog.all[0] }
        if let index = row.firstIndex(where: { $0.id == id }) {
            return row[((index + offset) % row.count + row.count) % row.count]
        }
        let all = CameraCatalog.all, direction = offset < 0 ? -1 : 1
        guard let start = all.firstIndex(where: { $0.id == id }) else { return first }
        for step in 1...all.count {
            let next = all[((start + step * direction) % all.count + all.count) % all.count]
            if row.contains(next) { return next }
        }
        return first
    }

    /// Leaves a camera at home. Refused for the last camera in the bag: there is always one to shoot with.
    @discardableResult func shelve(_ id: String) -> Bool {
        guard isCarried(id), carried.count > 1 else { return false }
        shelved.insert(id)
        defaults.set(Array(shelved).sorted(), forKey: Self.shelfKey)
        return true
    }

    /// Puts a camera back in the bag.
    func carry(_ id: String) {
        guard shelved.remove(id) != nil else { return }
        defaults.set(Array(shelved).sorted(), forKey: Self.shelfKey)
    }

    /// The camera lying among the prints waiting to be noticed, if enough pictures have been taken for one.
    func lying(pictures: Int) -> CameraSpec? {
        guard !everything, let next = Self.hidden.first(where: { !found.contains($0) }) else { return nil }
        let alreadyTurnedUp = Self.hidden.filter { found.contains($0) }.count
        return pictures >= Self.picturesEach * (alreadyTurnedUp + 1) ? CameraCatalog.camera(id: next) : nil
    }

    /// Keeps a camera: from now on it is in the row with the others.
    func keep(_ id: String) {
        // A run that has every camera to hand finds nothing, so it leaves no finds behind it.
        guard !everything, !found.contains(id) else { return }
        found.insert(id)
        defaults.set(Array(found).sorted(), forKey: Self.key)
    }
}
