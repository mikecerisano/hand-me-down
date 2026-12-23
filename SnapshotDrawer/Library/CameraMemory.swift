import Foundation

/// How a person has set up their cameras: tuning, finds, what is on the shelf, the swipe order and wear.
struct CameraMemory: Codable, Sendable, Equatable {
    var tuning = [String: Edits]()
    var found = [String]()
    var shelved = [String]()
    var order = [String]()
    var shots = [String: Int]()
    var mostPrints = 0
    /// The date stamp switch. Nil if nobody has touched it.
    var dateStampOn: Bool?

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tuning = (try? c.decode([String: Edits].self, forKey: .tuning)) ?? [:]
        found = (try? c.decode([String].self, forKey: .found)) ?? []
        shelved = (try? c.decode([String].self, forKey: .shelved)) ?? []
        order = (try? c.decode([String].self, forKey: .order)) ?? []
        shots = (try? c.decode([String: Int].self, forKey: .shots)) ?? [:]
        mostPrints = (try? c.decode(Int.self, forKey: .mostPrints)) ?? 0
        dateStampOn = try? c.decode(Bool.self, forKey: .dateStampOn)
    }

    // Finds keeps these names to itself.
    static let foundKey = "camerasFound"
    static let mostPrintsKey = "mostPrintsSeen"
    /// The order cameras come up in when swiping. Absent until somebody changes it.
    static let orderKey = "cameraOrder"
    static var handmadeShelfKey: String {
        "workshop.\(PhotoLibrary.scratchDirectory?.lastPathComponent ?? "app").shelf"
    }
    private static let sensible = 0...1_000_000

    @MainActor static func current(_ defaults: UserDefaults = .shelf) -> CameraMemory {
        var memory = CameraMemory()
        memory.tuning = tuning(in: defaults)
        memory.found = (defaults.stringArray(forKey: foundKey) ?? []).sorted()
        memory.shelved = ((defaults.stringArray(forKey: CaptureContext.shelfKey) ?? [])
                          + (defaults.stringArray(forKey: handmadeShelfKey) ?? [])).sorted()
        memory.order = defaults.stringArray(forKey: orderKey) ?? []
        memory.shots = Wear.counts(defaults: defaults)
        memory.mostPrints = defaults.integer(forKey: mostPrintsKey)
        memory.dateStampOn = defaults.object(forKey: UserDefaults.dateStampKey) as? Bool
        return memory
    }

    private static func tuning(in defaults: UserDefaults) -> [String: Edits] {
        guard let data = defaults.data(forKey: CaptureContext.tuningKey) else { return [:] }
        return (try? JSONDecoder().decode([String: Edits].self, from: data)) ?? [:]
    }

    /// Fills gaps only. A camera tuned, moved or put away on this phone stays as it is here.
    /// `arrived` are the handmade cameras this restore just added. Returns whether anything changed
    /// that a person would notice. The most prints ever seen is only a count kept behind the scenes.
    @MainActor func add(to defaults: UserDefaults = .shelf, arrived: Set<String> = []) -> Bool {
        var changed = false
        // A phone where nothing has been set up yet takes the old bag as it was.
        let fresh = defaults.object(forKey: CaptureContext.shelfKey) == nil && Wear.counts(defaults: defaults).isEmpty

        var tuned = Self.tuning(in: defaults)
        for (id, edits) in tuning where tuned[id] == nil && !edits.light.isUntouched {
            tuned[id] = edits.light
            changed = true
        }
        if changed, let data = try? JSONEncoder().encode(tuned) { defaults.set(data, forKey: CaptureContext.tuningKey) }

        let had = Set(defaults.stringArray(forKey: Self.foundKey) ?? []).union(Finds.starting)
        let turnedUp = Set(found).subtracting(had)
        if !turnedUp.isEmpty {
            defaults.set(had.union(turnedUp).sorted(), forKey: Self.foundKey)
            changed = true
        }

        let inHand = Set(["camera", "betaCamera"].compactMap { defaults.string(forKey: $0) })
        let designs = Set(arrived.map { "workshop." + $0 })
        let away = shelved.filter { id in
            !inHand.contains(id) && (designs.contains(id) || (!id.hasPrefix("workshop.") && (fresh || turnedUp.contains(id))))
        }
        for (key, ids) in [(CaptureContext.shelfKey, away.filter { !$0.hasPrefix("workshop.") }),
                           (Self.handmadeShelfKey, away.filter { $0.hasPrefix("workshop.") })] {
            let already = Set(defaults.stringArray(forKey: key) ?? [])
            guard !already.isSuperset(of: ids) else { continue }
            defaults.set(already.union(ids).sorted(), forKey: key)
            changed = true
        }

        let mine = defaults.stringArray(forKey: Self.orderKey) ?? []
        let merged = Self.merge(order, into: mine)
        if merged != mine {
            defaults.set(merged, forKey: Self.orderKey)
            changed = true
        }

        for (id, count) in shots where Self.sensible.contains(count) {
            if Wear.raise(id, to: count, defaults: defaults) { changed = true }
        }
        if Self.sensible.contains(mostPrints), mostPrints > defaults.integer(forKey: Self.mostPrintsKey) {
            defaults.set(mostPrints, forKey: Self.mostPrintsKey)
        }
        if let dateStampOn, defaults.object(forKey: UserDefaults.dateStampKey) == nil {
            defaults.set(dateStampOn, forKey: UserDefaults.dateStampKey)
            // It is on until somebody turns it off, so only Off makes a difference.
            if !dateStampOn { changed = true }
        }
        return changed
    }

    /// The order here wins. A camera it doesn't mention goes in after the one it used to follow.
    static func merge(_ saved: [String], into mine: [String]) -> [String] {
        var out = mine
        var previous: String?
        for id in saved {
            if !out.contains(id) {
                if let previous, let place = out.firstIndex(of: previous) { out.insert(id, at: place + 1) }
                else if mine.isEmpty { out.append(id) }
                else { out.insert(id, at: 0) }
            }
            previous = id
        }
        return out
    }
}
