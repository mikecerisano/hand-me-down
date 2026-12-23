import Foundation
import Observation

/// The order the owner has put the cameras in, kept as a plain list of ids. An id nobody knows is passed
/// over, but stays in the list: it may be a handmade camera or a pack that has not come back yet.
enum CameraOrder {
    enum Side: Sendable { case before, after }

    /// The cameras there are, in the saved order. Any it does not mention follow at the end, as they were.
    static func arranged(_ natural: [String], by saved: [String]) -> [String] {
        let known = Set(natural)
        var placed = Set<String>()
        let kept = saved.filter { known.contains($0) && placed.insert($0).inserted }
        return kept + natural.filter { !placed.contains($0) }
    }

    /// The list to save once a camera has been put beside another.
    static func moving(_ id: String, _ side: Side, _ other: String, natural: [String], saved: [String]) -> [String] {
        var placed = Set<String>()
        var list = (saved + natural).filter { placed.insert($0).inserted }
        guard id != other, placed.contains(id), placed.contains(other) else { return saved }
        list.removeAll { $0 == id }
        guard let at = list.firstIndex(of: other) else { return saved }
        list.insert(id, at: side == .before ? at : at + 1)
        return list
    }
}

/// Which cameras have been found. Three are in the drawer from the start, ready to shoot; the other seven
/// turn up among the prints, one for every few pictures taken. Nothing here ever stands between a person
/// and a picture: the camera in hand always works.
@MainActor @Observable final class Finds {
    static let shared = Finds(lineup: .current)

    static let starting = ["pink-compact", "disposable", "instant"]
    /// The order the rest turn up in: the most different from what is already in hand first.
    static let hidden = ["flip-phone", "bw-rangefinder", "toy", "silver-brick", "camcorder", "tough", "superzoom"]
    /// How many pictures have to be taken for each next camera to turn up.
    static let picturesEach = 3

    private(set) var found: Set<String> = []
    /// Cameras found but left on the shelf at home: kept, but not carried, so a swipe on the camera passes them by.
    private(set) var shelved: Set<String> = []
    /// The owner's own order, or empty while nothing has been moved.
    private(set) var order: [String] = []
    private let defaults: UserDefaults
    private let lineup: CameraLineup
    private static let key = "camerasFound"
    private static let shelfKey = CaptureContext.shelfKey
    private static let mostPrintsKey = "mostPrintsSeen"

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
        let row = arranged(CameraCatalog.all)
        let start = row.firstIndex(of:last) ?? 0
        return (1...row.count).lazy.map { row[(start + $0) % row.count] }
            .first { self.cameras.contains($0) && !self.shelved.contains($0.id) } ?? cameras.first ?? last
    }

    private var pickKey: String { "lastPick." + lineup.selection.rawValue }

    /// What was last chosen on the Lock Screen, never set in the app. Each handoff takes the place of the one
    /// before, which the app may not have read yet, so both go every time.
    @ObservationIgnored private var lockedPick: Date?
    @ObservationIgnored private var lockedStamp: Date?

    func handoff(lockedPick: Date? = nil, lockedStamp: Date? = nil) -> CaptureContext {
        self.lockedPick = lockedPick ?? self.lockedPick
        self.lockedStamp = lockedStamp ?? self.lockedStamp
        var context = CaptureContext.snapshot(from: defaults, inHand: lastBuiltIn.id, selection: lineup.selection)
        context.pickedWhileLocked = self.lockedPick
        context.dateStampMoved = self.lockedStamp
        return context
    }

    /// Where the date switch was left on the Lock Screen, if that was after it was last moved in the app.
    func returningDateStamp(_ context: CaptureContext) -> Bool? {
        guard let moved = context.dateStampMoved,
              moved > (defaults.object(forKey: UserDefaults.dateStampMovedKey) as? Date ?? .distantPast) else { return nil }
        return context.dateStampOn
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
        let mine = lineup.selection == .betaCamera ? context.betaCamera : context.camera
        lockedPick = mine == nil ? nil : context.pickedWhileLocked
        lockedStamp = context.dateStampMoved
        reload()
    }

    func reload() {
        let included = Set(CameraCatalog.included.map(\.id))
        let saved = Set(defaults.stringArray(forKey: Self.key) ?? [])
        found = saved.intersection(included).union(Self.starting)
        shelved = Set(defaults.stringArray(forKey: Self.shelfKey) ?? [])
        shelved.formUnion(handmadeShelf)
        order = defaults.stringArray(forKey: CaptureContext.orderKey) ?? []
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

    /// The built-in cameras there are to pick up, in the catalogue's order.
    var cameras: [CameraSpec] {
        CameraCatalog.all.filter { camera in
            if camera.cameraPack != nil { return permits(camera) }
            return lineup.showsAllIncluded || found.contains(camera.id)
        }
    }

    private func arranged(_ row: [CameraSpec]) -> [CameraSpec] {
        guard !order.isEmpty else { return row }
        let byID = Dictionary(row.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return CameraOrder.arranged(row.map(\.id), by: order).compactMap { byID[$0] }
    }

    /// Every camera there is to pick up, handmade ones included, in the owner's order. Until something is
    /// moved, that is the handmade cameras first and then the catalogue.
    var owned: [CameraSpec] { arranged(Array(handmade.reversed()) + cameras) }

    /// The cameras in the bag, in the owner's order. Reload and shelving keep one available.
    var carried: [CameraSpec] { owned.filter { !shelved.contains($0.id) } }

    /// The cameras lying with this one, in the bag or on the shelf.
    func row(with id: String) -> [CameraSpec] {
        let away = shelved.contains(id)
        return owned.filter { shelved.contains($0.id) == away }
    }

    /// Puts a camera beside another. A swipe on the camera, here and on the Lock Screen, follows.
    /// Returns whether anything moved.
    @discardableResult func place(_ id: String, _ side: CameraOrder.Side, _ other: String) -> Bool {
        let now = owned.map(\.id)
        let next = CameraOrder.moving(id, side, other, natural: now, saved: order)
        guard CameraOrder.arranged(now, by: next) != now else { return false }
        order = next
        defaults.set(next, forKey: CaptureContext.orderKey)
        return true
    }

    /// A camera saved over an older one of itself takes that one's place in the order.
    func replace(_ old: String, with new: String) {
        guard old != new, order.contains(old) else { return }
        order = order.filter { $0 != new }.map { $0 == old ? new : $0 }
        defaults.set(order, forKey: CaptureContext.orderKey)
    }

    /// Moves a camera along its own row, for anyone not dragging it. It stops at the ends.
    @discardableResult func shift(_ id: String, by places: Int) -> Bool {
        let row = row(with: id).map(\.id)
        guard places != 0, let start = row.firstIndex(of: id) else { return false }
        let end = min(row.count - 1, max(0, start + places))
        return place(id, places < 0 ? .before : .after, row[end])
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
        let all = arranged(Array(handmade.reversed()) + CameraCatalog.all), direction = offset < 0 ? -1 : 1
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

    /// The most pictures known to have been taken, so throwing prints away never takes back a camera.
    /// The shot counts leave out videos, handmade cameras, imports and the Lock Screen. For those it goes by
    /// the most prints ever seen in the drawer at once.
    private func picturesTaken(inDrawer pictures: Int) -> Int {
        // A disposable UI-test drawer goes by its own prints, not by the pictures of earlier runs.
        guard PhotoLibrary.scratchDirectory == nil || defaults !== UserDefaults.shelf else { return pictures }
        let seen = defaults.integer(forKey: Self.mostPrintsKey)
        // Asked every time the drawer is drawn, so it is only written down when it grows.
        if pictures > seen { defaults.set(pictures, forKey: Self.mostPrintsKey) }
        let shots = CameraCatalog.all.reduce(0) { $0 + Wear.shots(for: $1.id, defaults: defaults) }
        return max(pictures, seen, shots)
    }

    /// The camera lying among the prints waiting to be noticed, if enough pictures have been taken for one.
    func lying(pictures: Int) -> CameraSpec? {
        guard !lineup.showsAllIncluded, let next = Self.hidden.first(where: { !found.contains($0) }) else { return nil }
        let alreadyTurnedUp = Self.hidden.filter { found.contains($0) }.count
        return picturesTaken(inDrawer: pictures) >= Self.picturesEach * (alreadyTurnedUp + 1) ? CameraCatalog.camera(id: next) : nil
    }

    /// Keeps a camera: from now on it is in the row with the others.
    func keep(_ id: String) {
        // A run that has every camera to hand finds nothing, so it leaves no finds behind it.
        guard !lineup.showsAllIncluded, !found.contains(id), CameraCatalog.included.contains(where: { $0.id == id }) else { return }
        found.insert(id)
        defaults.set(Array(found).sorted(), forKey: Self.key)
    }
}
