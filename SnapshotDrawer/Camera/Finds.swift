import Foundation
import Observation

/// Which cameras have been found. Three are in the drawer from the start, ready to shoot; the other seven
/// turn up among the prints, one for every few pictures taken. Nothing here ever stands between a person
/// and a picture: the camera in hand always works.
@MainActor @Observable final class Finds {
    static let shared = Finds(lineup: .current)

    static let starting = ["pink-compact", "disposable", "instant"]
    /// The order the rest turn up in: the most different from what is already in hand first.
    static let hidden = ["flip-phone", "bw-rangefinder", "toy", "silver-brick", "camcorder", "tough", "superzoom"]
    /// How many pictures in the drawer it takes for each next camera to turn up.
    static let picturesEach = 3

    private(set) var found: Set<String> = []
    /// Cameras found but left on the shelf at home: kept, but not carried, so a swipe on the camera passes them by.
    private(set) var shelved: Set<String> = []
    private let defaults: UserDefaults
    private let lineup: CameraLineup
    private static let key = "camerasFound"
    private static let shelfKey = CaptureContext.shelfKey

    init(defaults: UserDefaults = .shelf, lineup: CameraLineup) {
        self.defaults = defaults
        self.lineup = lineup
        reload()
    }

    convenience init(defaults: UserDefaults, everything: Bool, packs: Set<CameraPack> = []) {
        self.init(defaults: defaults, lineup: CameraLineup(showsAllIncluded: everything, packs: packs, selection: .camera))
    }

    // Keep private designs out of the system Lock Screen handoff. It continues
    // to remember the last stock camera, even when a handmade one is in use.
    private(set) var handmade: [CameraSpec] = []
    private var workshopScope: String {
        "workshop." + (PhotoLibrary.scratchDirectory?.lastPathComponent ?? "app")
    }
    private var workshopKey: String { workshopScope + "." + lineup.selection.rawValue }
    private var shelf: String { workshopScope + ".shelf" }

    // The last camera in hand is build-specific, but a design put away in
    // TestFlight should stay put in the store build. An empty shared shelf
    // is authoritative too, so carrying a design again survives a relaunch.
    private var handmadeShelf: Set<String> {
        if let saved = defaults.stringArray(forKey: shelf) { return Set(saved) }
        let lanes: [CaptureContext.Selection] = [.camera, .betaCamera]
        return Set(lanes.flatMap { lane in
            defaults.stringArray(forKey: workshopScope + "." + lane.rawValue + ".shelf") ?? []
        }.filter { $0.hasPrefix("workshop.") })
    }

    func installHandmade(_ saved: [CameraSpec]) {
        handmade = saved
        let installed = Set(saved.map(\.id))
        let away = handmadeShelf.intersection(installed)
        // Drop the temporary launch fallback when the bag contains only handmade cameras.
        shelved = Set(defaults.stringArray(forKey: Self.shelfKey) ?? []).union(away)
        if let id = defaults.string(forKey: workshopKey), !installed.contains(id) {
            defaults.removeObject(forKey: workshopKey)
        }
        if carried.isEmpty, let first = cameras.first { shelved.remove(first.id) }
        defaults.set(away.sorted(), forKey: shelf)
    }

    func resolve(_ id: String) -> CameraSpec? {
        handmade.first { $0.id == id } ?? CameraCatalog.all.first { $0.id == id }
    }

    var lastCamera: CameraSpec {
        if let id = defaults.string(forKey: workshopKey),
           let saved = handmade.first(where: { $0.id == id }), !shelved.contains(id) { return saved }
        let stock = lastBuiltIn
        return isCarried(stock.id) ? stock : carried.first ?? stock
    }

    var lastBuiltIn: CameraSpec {
        let id = defaults.string(forKey: lineup.selection.rawValue) ?? defaults.string(forKey: CaptureContext.Selection.camera.rawValue)
        let last = CameraCatalog.camera(id: id ?? "")
        if isCarried(last.id) { return last }
        let row = CameraCatalog.all
        let start = row.firstIndex(of:last) ?? 0
        return (1...row.count).lazy.map { row[(start + $0) % row.count] }
            .first { self.cameras.contains($0) && !self.shelved.contains($0.id) } ?? cameras.first ?? last
    }

    private var pickKey: String { "lastPick." + lineup.selection.rawValue }

    func handoff(lockedPick: Date? = nil) -> CaptureContext {
        var context = CaptureContext.snapshot(from: defaults, inHand: lastBuiltIn.id, selection: lineup.selection)
        context.pickedWhileLocked = lockedPick
        return context
    }

    /// Only import the selection. The app owns its bag, tuning and unlocks.
    func returningCamera(_ context: CaptureContext) -> String? {
        guard let date = context.pickedWhileLocked,
              date > (defaults.object(forKey: pickKey) as? Date ?? .distantPast),
              let id = lineup.selection == .betaCamera ? context.betaCamera : context.camera,
              cameras.contains(where: { $0.id == id }), isCarried(id) else { return nil }
        return id
    }

    func pickedUp(_ camera: CameraSpec, at date: Date? = .now) {
        guard permits(camera) else { return }
        if let date { defaults.set(date, forKey: pickKey) }
        if camera.workshopRevision != nil {
            defaults.set(camera.id, forKey: workshopKey)
            carry(camera.id)
            return
        }
        defaults.removeObject(forKey: workshopKey)
        defaults.set(camera.id, forKey: lineup.selection.rawValue)
        keep(camera.id)
        carry(camera.id)
    }

    func install(_ context: CaptureContext) {
        context.install(in: defaults, selection: lineup.selection)
        reload()
    }

    func reload() {
        let included = Set(CameraCatalog.included.map(\.id))
        let saved = Set(defaults.stringArray(forKey: Self.key) ?? [])
        found = saved.intersection(included).union(Self.starting)
        shelved = Set(defaults.stringArray(forKey: Self.shelfKey) ?? [])
        shelved.formUnion(handmadeShelf)
        // The camera last in hand is found, however it got there (it may be from before cameras were hidden).
        if let inHand = defaults.string(forKey: CaptureContext.Selection.camera.rawValue), included.contains(inHand) { found.insert(inHand) }
        // A pack can be the only thing in the bag, and the capture extension
        // might not have it. Lend it one camera without rewriting the shelf.
        let available = cameras
        if let fallback = available.first, carried.isEmpty {
            shelved.remove(fallback.id)
        }
    }

    func permits(_ camera: CameraSpec) -> Bool {
        if camera.workshopRevision != nil { return handmade.contains(camera) }
        return camera.cameraPack.map { lineup.packs.contains($0) } ?? true
    }

    /// Stock bodies in the bag UI. Saved designs have their own Handmade section.
    var cameras: [CameraSpec] {
        CameraCatalog.all.filter { camera in
            if camera.cameraPack != nil { return permits(camera) }
            return lineup.showsAllIncluded || found.contains(camera.id)
        }
    }

    /// The cameras in the bag, in the drawer's order. Reload and shelving keep one available.
    var carried: [CameraSpec] {
        (Array(handmade.reversed()) + cameras).filter { !shelved.contains($0.id) }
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
        let all = Array(handmade.reversed()) + CameraCatalog.all, direction = offset < 0 ? -1 : 1
        guard let start = all.firstIndex(where: { $0.id == id }) else { return first }
        for step in 1...all.count {
            let next = all[((start + step * direction) % all.count + all.count) % all.count]
            if row.contains(next) { return next }
        }
        return first
    }

    private func saveShelf() {
        defaults.set(shelved.filter { !$0.hasPrefix("workshop.") }.sorted(), forKey: Self.shelfKey)
        defaults.set(shelved.filter { $0.hasPrefix("workshop.") }.sorted(), forKey: shelf)
    }

    /// Leaves a camera at home. Refused for the last camera in the bag: there is always one to shoot with.
    @discardableResult func shelve(_ id: String) -> Bool {
        guard isCarried(id), carried.count > 1 else { return false }
        shelved.insert(id)
        saveShelf()
        return true
    }

    /// Puts a camera back in the bag.
    func carry(_ id: String) {
        guard shelved.remove(id) != nil else { return }
        saveShelf()
    }

    /// The camera lying among the prints waiting to be noticed, if enough pictures have been taken for one.
    func lying(pictures: Int) -> CameraSpec? {
        guard !lineup.showsAllIncluded, let next = Self.hidden.first(where: { !found.contains($0) }) else { return nil }
        let alreadyTurnedUp = Self.hidden.filter { found.contains($0) }.count
        return pictures >= Self.picturesEach * (alreadyTurnedUp + 1) ? CameraCatalog.camera(id: next) : nil
    }

    /// Keeps a camera: from now on it is in the row with the others.
    func keep(_ id: String) {
        // A run that has every camera to hand finds nothing, so it leaves no finds behind it.
        guard !lineup.showsAllIncluded, !found.contains(id), CameraCatalog.included.contains(where: { $0.id == id }) else { return }
        found.insert(id)
        defaults.set(Array(found).sorted(), forKey: Self.key)
    }
}
