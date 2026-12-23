import CryptoKit
import Foundation
import ImageIO

/// The cameras a person built and how they have set up the rest, as one small dated file beside the
/// prints in a backup. It is a file of its own because older versions of the app read the drawer's
/// indexes strictly. They pass over a name they don't know.
struct CameraKeep: Codable, Sendable, Equatable {
    struct Design: Codable, Sendable, Equatable {
        let recipe: Data
        let date: Date
    }

    struct Draft: Codable, Sendable, Equatable {
        let slot: UUID
        let recipe: Data
        let date: Date
        /// The camera this draft started as, so that finishing it can still replace the right one.
        let from: Data?
        private enum CodingKeys: String, CodingKey { case slot, recipe, date, from }

        init(slot: UUID, recipe: Data, date: Date, from: Data?) {
            self.slot = slot
            self.recipe = recipe
            self.date = date
            self.from = from
        }

        /// Older backups have no `from`. It is only a hint, so a damaged one never costs the draft.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            slot = try c.decode(UUID.self, forKey: .slot)
            recipe = try c.decode(Data.self, forKey: .recipe)
            date = try c.decode(Date.self, forKey: .date)
            from = try? c.decode(Data.self, forKey: .from)
        }
    }

    private(set) var version = 1
    var created = Date()
    var device: String?
    var cameras = [Design]()
    var drafts = [Draft]()
    var memory = CameraMemory()
    /// Cameras and drafts listed here that couldn't be read. Never stored in the file.
    private(set) var damaged = 0
    private enum CodingKeys: String, CodingKey { case version, created, device, cameras, drafts, memory }

    init() {}

    /// Read one row at a time, so a damaged camera costs only itself. A later version may add to this.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version)
        created = (try? c.decode(Date.self, forKey: .created)) ?? .distantPast
        device = try? c.decode(String.self, forKey: .device)
        let designs = try? c.decode([Row<Design>].self, forKey: .cameras)
        let sketches = try? c.decode([Row<Draft>].self, forKey: .drafts)
        cameras = (designs ?? []).compactMap(\.value)
        drafts = (sketches ?? []).compactMap(\.value)
        memory = (try? c.decode(CameraMemory.self, forKey: .memory)) ?? CameraMemory()
        damaged = (designs ?? []).count - cameras.count + (sketches ?? []).count - drafts.count
        if designs == nil && c.contains(.cameras) { damaged += 1 }
        if sketches == nil && c.contains(.drafts) { damaged += 1 }
    }

    private struct Row<Value: Decodable>: Decodable {
        let value: Value?
        init(from decoder: Decoder) { value = try? Value(from: decoder) }
    }

    /// Everything in here, as the shelf remembers it.
    var marks: Set<String> {
        var marks = Set(memory.tuning.keys.map(CameraShelf.tuningMark))
        for design in cameras { if let id = try? RecipeRevision(design.recipe).id { marks.insert(CameraShelf.cameraMark(id)) } }
        for draft in drafts { if let id = try? RecipeRevision(draft.recipe).id { marks.insert(CameraShelf.draftMark(id)) } }
        return marks
    }

    var isEmpty: Bool { cameras.isEmpty && drafts.isEmpty && memory == CameraMemory() }

    /// Something here that can't be read just now must not vanish from the backup.
    mutating func carry(_ unreadable: Set<String>, from earlier: CameraKeep) {
        let held = Set(cameras.compactMap { try? RecipeRevision($0.recipe).id })
        cameras += earlier.cameras.filter { design in
            guard let id = try? RecipeRevision(design.recipe).id else { return false }
            return unreadable.contains(id) && !held.contains(id)
        }
        let slots = Set(drafts.map(\.slot))
        drafts += earlier.drafts.filter { unreadable.contains($0.slot.uuidString) && !slots.contains($0.slot) }
    }

    /// Without `counts`, taking a picture changes nothing.
    func fingerprint(counts: Bool) throws -> String {
        var copy = self
        copy.created = Date(timeIntervalSince1970: 0)
        if !counts {
            copy.memory.shots = [:]
            copy.memory.mostPrints = 0
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return SHA256.hash(data: try encoder.encode(copy)).map { String(format: "%02x", $0) }.joined()
    }
}

/// "Cameras-<seconds>-<who wrote it>.json". Each install of the app writes only its own.
struct CameraFile: Sendable, Hashable {
    let name: String
    let time: Int
    let owner: UUID

    init(time: Int, owner: UUID) {
        self.time = time
        self.owner = owner
        name = "Cameras-\(time)-\(owner.uuidString).json"
    }

    init?(_ listed: String) {
        // A file still in iCloud can appear as .<filename>.icloud.
        let candidate = listed.hasPrefix(".") && listed.hasSuffix(".icloud")
            ? String(listed.dropFirst().dropLast(7)) : listed
        guard candidate.hasPrefix("Cameras-"), candidate.hasSuffix(".json"), candidate.utf8.count <= 70 else { return nil }
        let middle = candidate.dropFirst(8).dropLast(5)
        guard let owner = UUID(uuidString: String(middle.suffix(36))),
              let time = Int(middle.dropLast(37)), (0..<253_402_300_800).contains(time) else { return nil }
        self.init(time: time, owner: owner)
        guard name == candidate else { return nil }
    }

    /// Which files to read, each group newest first: the first readable one in a group is enough.
    /// With no date, that is the latest from everyone, so a camera thrown away stays thrown away.
    /// With one, it is what everyone had then, and anything saved before the next dated backup.
    static func choose(_ files: [CameraFile], from time: Int?, until next: Int?) -> [[CameraFile]] {
        let sorted = Set(files).sorted { ($0.time, $0.name) > ($1.time, $1.name) }
        func latest(_ files: [CameraFile]) -> [[CameraFile]] { Array(Dictionary(grouping: files, by: \.owner).values) }
        var groups: [[CameraFile]]
        if let time, let next {
            groups = latest(sorted.filter { $0.time <= time })
            groups += sorted.filter { $0.time > time && $0.time < next }.map { [$0] }
        } else {
            groups = latest(sorted)
        }
        return groups.sorted { ($0[0].time, $0[0].name) > ($1[0].time, $1[0].name) }
    }
}

/// The folders where the Workshop keeps cameras, drafts and their small pictures.
struct CameraShelf: Sendable {
    let root: URL
    static var current: CameraShelf { CameraShelf(root: PhotoLibrary.scratchDirectory ?? .applicationSupportDirectory) }

    private var bag: URL { root.appending(path: "local.handmedown.workshop.desk/Bag") }
    private var drafts: URL { root.appending(path: "HandmadeDrafts") }
    private var tiles: URL { root.appending(path: "CameraTiles") }
    private static let limit = 8192

    // What this phone has already had, whether built here or brought back. If one of these is no longer
    // here, somebody threw it away, finished it or changed it, so restoring everything leaves it alone.
    // It lives beside the bag, so that a new phone set up from this one has both or neither.

    private var past: URL { root.appending(path: "CameraHistory.json") }
    /// Backups to iCloud and to a folder can both be adding to it.
    private static let pastLock = NSLock()

    static func cameraMark(_ id: String) -> String { "camera." + id }
    static func draftMark(_ id: String) -> String { "draft." + id }
    static func tuningMark(_ camera: String) -> String { "tuning." + camera }

    /// Empty if it can't be read. Bringing back too much is better than too little.
    func remembered() -> Set<String> {
        guard let data = try? Data(contentsOf: past) else { return [] }
        return Set((try? JSONDecoder().decode([String].self, from: data)) ?? [])
    }

    func remember(_ marks: Set<String>) {
        Self.pastLock.withLock {
            // Unreadable just now is not the same as empty.
            if FileManager.default.fileExists(atPath: past.path), (try? Data(contentsOf: past)) == nil { return }
            let before = remembered(), after = before.union(marks)
            guard after != before, let data = try? JSONEncoder().encode(after.sorted()) else { return }
            try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try? data.write(to: past, options: .atomic)
        }
    }

    private struct Entry {
        let name: String
        let revision: RecipeRevision?
        let date: Date
    }

    /// Fails if a folder can't be listed. An empty answer would look like an empty bag.
    private func entries(in folder: URL) throws -> [Entry] {
        let files = FileManager.default
        guard files.fileExists(atPath: folder.path) else { return [] }
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        return try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)
            .filter { $0.pathExtension == "json" }
            .map { url in
                let values = try? url.resourceValues(forKeys: keys)
                var revision: RecipeRevision?
                if values?.isRegularFile == true, let size = values?.fileSize, size <= Self.limit {
                    revision = try? RecipeRevision(Data(contentsOf: url))
                }
                return Entry(name: url.deletingPathExtension().lastPathComponent, revision: revision,
                             date: values?.contentModificationDate ?? .distantPast)
            }
            .sorted { ($0.date, $0.name) > ($1.date, $1.name) }
    }

    /// Kept beside the draft, as WorkshopDrafts keeps it.
    private func originURL(of draft: URL) -> URL { draft.deletingPathExtension().appendingPathExtension("from") }

    private func origin(of draft: URL) -> Data? {
        let url = originURL(of: draft)
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
              values.isRegularFile == true, let size = values.fileSize, size <= Self.limit,
              let data = try? Data(contentsOf: url) else { return nil }
        return try? RecipeRevision(data).data
    }

    func read() throws -> (cameras: [CameraKeep.Design], drafts: [CameraKeep.Draft], unreadable: Set<String>) {
        var cameras = [CameraKeep.Design](), sketches = [CameraKeep.Draft](), unreadable = Set<String>()
        for entry in try entries(in: bag) {
            if let revision = entry.revision, revision.id == entry.name {
                cameras.append(.init(recipe: revision.data, date: entry.date))
            } else { unreadable.insert(entry.name) }
        }
        for entry in try entries(in: drafts) {
            guard let slot = UUID(uuidString: entry.name) else { continue }
            if let revision = entry.revision {
                sketches.append(.init(slot: slot, recipe: revision.data, date: entry.date,
                                      from: origin(of: drafts.appending(component: entry.name + ".json"))))
            } else { unreadable.insert(slot.uuidString) }
        }
        return (cameras, sketches, unreadable)
    }

    struct Added: Sendable, Equatable {
        var cameras = Set<String>()
        var drafts = 0
        /// Couldn't be put here this time. Another try may work.
        var failed = 0
        /// Listed in the backup but can't be read. Another try won't help.
        var damaged = 0
        /// Every camera in the bag afterwards.
        var bag = Set<String>()
    }

    /// Adds what is missing. Nothing already here is written over: a different draft in the same
    /// place stays, and the one from the backup goes in beside it. Something this phone has had
    /// before and no longer has stays away unless `again`, but a damaged one is always repaired.
    func add(_ keeps: [CameraKeep], again: Bool = false) throws -> Added {
        let files = FileManager.default
        let had = again ? [] : remembered()
        var added = Added(), seen = Set<String>(), marks = Set<String>()
        added.damaged = keeps.reduce(0) { $0 + $1.damaged }
        added.bag = Set(try entries(in: bag).compactMap { $0.revision?.id == $0.name ? $0.name : nil })
        var held = added.bag.union(try entries(in: drafts).compactMap(\.revision?.id))
        for design in keeps.flatMap(\.cameras) {
            guard let revision = try? RecipeRevision(design.recipe) else {
                added.damaged += 1
                continue
            }
            guard seen.insert(revision.id).inserted else { continue }
            let target = bag.appending(component: revision.id + ".json"), mark = Self.cameraMark(revision.id)
            do {
                if files.fileExists(atPath: target.path) {
                    // A name here is a fingerprint of the camera, so other bytes under it are damage.
                    let bytes = try Data(contentsOf: target)
                    if (try? RecipeRevision(bytes))?.id == revision.id {
                        marks.insert(mark)
                        continue
                    }
                    try files.moveItem(at: target, to: bag.appending(component: "\(revision.id)-\(UUID().uuidString).damaged"))
                } else if had.contains(mark) { continue }
                try place(revision.data, at: target, date: design.date)
                added.cameras.insert(revision.id)
                added.bag.insert(revision.id)
                held.insert(revision.id)
                marks.insert(mark)
            } catch { added.failed += 1 }
        }
        for draft in keeps.flatMap(\.drafts) {
            guard let revision = try? RecipeRevision(draft.recipe) else {
                added.damaged += 1
                continue
            }
            let mark = Self.draftMark(revision.id)
            if held.contains(revision.id) {
                marks.insert(mark)
                continue
            }
            var target = drafts.appending(component: draft.slot.uuidString + ".json")
            do {
                // If it only can't be read just now, this fails and it is left as it is.
                let here: Data? = try files.fileExists(atPath: target.path) ? Data(contentsOf: target) : nil
                if let here, (try? RecipeRevision(here)) == nil {
                    try files.moveItem(at: target, to: drafts.appending(component: "\(draft.slot.uuidString)-\(UUID().uuidString).damaged"))
                } else {
                    // Finished as a camera and thrown away since counts too.
                    if had.contains(mark) || had.contains(Self.cameraMark(revision.id)) { continue }
                    if here != nil { target = drafts.appending(component: UUID().uuidString + ".json") }
                }
                try place(revision.data, at: target, date: draft.date)
                // One left from the damaged draft may name another camera. None at all is safe.
                try? files.removeItem(at: originURL(of: target))
                if let from = draft.from, let opened = try? RecipeRevision(from) {
                    try? place(opened.data, at: originURL(of: target), date: nil)
                }
                added.drafts += 1
                held.insert(revision.id)
                marks.insert(mark)
            } catch { added.failed += 1 }
        }
        remember(marks)
        return added
    }

    /// Moving into place fails if something is already there, which writing would not.
    /// The bag goes by date, so a camera keeps the one it had.
    private func place(_ data: Data, at target: URL, date: Date?) throws {
        guard data.count <= Self.limit || date == nil else { throw CocoaError(.fileWriteUnknown) }
        let files = FileManager.default
        let folder = target.deletingLastPathComponent()
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let temp = folder.appending(component: ".\(UUID().uuidString).partial")
        defer { try? files.removeItem(at: temp) }
        try data.write(to: temp)
        if let date, date.timeIntervalSince1970 > 0 {
            try? files.setAttributes([.modificationDate: min(date, .now)], ofItemAtPath: temp.path)
        }
        try files.moveItem(at: temp, to: target)
    }

    // The small picture of a camera in the bag. A camera works without one.

    func tile(_ id: String) -> Data? {
        guard let data = try? Data(contentsOf: tiles.appending(component: id)), Self.isTile(data) else { return nil }
        return data
    }

    /// Only ever takes the place of a missing or damaged one.
    func addTile(_ data: Data, for id: String) {
        guard Self.isTile(data), tile(id) == nil else { return }
        try? FileManager.default.createDirectory(at: tiles, withIntermediateDirectories: true)
        try? data.write(to: tiles.appending(component: id), options: .atomic)
    }

    static func isTile(_ data: Data) -> Bool {
        guard data.count < 300_000, let source = CGImageSourceCreateWithData(data as CFData, nil),
              let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] else { return false }
        return facts[kCGImagePropertyPixelWidth as String] as? Int == 360
            && facts[kCGImagePropertyPixelHeight as String] as? Int == 237
    }
}

/// Everything a pass needs to back up the cameras. The settings are read before it leaves the main actor.
struct CameraBackup: Sendable {
    let owner: UUID
    let memory: CameraMemory
    let shelf: CameraShelf

    /// Different after a reinstall and on a new phone that was set up from an old one. Neither may
    /// stand in for the other: a nearly empty bag must never pass for the latest word on a full one.
    static func owner(vendor: UUID, install: UUID) -> UUID {
        let hash = SHA256.hash(data: Data((vendor.uuidString + install.uuidString).utf8))
        return hash.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
    }
}

/// What a restore did for the camera bag.
struct BagRestore: Sendable, Equatable {
    var cameras = Set<String>()
    var drafts = 0
    var memories = [CameraMemory]()
    /// Tuning, finds, order or wear came back too.
    var settings = false
    /// Something hadn't arrived, or couldn't be reached or put here. Another try may bring it.
    var incomplete = false
    /// Something in the backup is damaged for good, so another try won't help.
    var damaged = false
    /// There was at least one list of cameras to read, even if it held nothing new.
    var found = false

    var changed: Bool { !cameras.isEmpty || drafts > 0 || settings }

    /// A sentence for the end of a restore. Nil when there is nothing to say.
    var words: String? {
        var parts = [String]()
        if !cameras.isEmpty { parts.append(cameras.count == 1 ? "1 camera" : "\(cameras.count) cameras") }
        if drafts > 0 { parts.append(drafts == 1 ? "1 draft" : "\(drafts) drafts") }
        var said = [String]()
        if !parts.isEmpty {
            said.append("\(parts.joined(separator: " and ")) \(cameras.count + drafts == 1 ? "is" : "are") back in your bag.")
        } else if settings { said.append("Your camera setups are back.") }
        if incomplete { said.append("Some cameras couldn’t be brought back yet. Try again later.") }
        if damaged { said.append("Part of your camera backup couldn’t be read, so a camera may still be missing.") }
        return said.isEmpty ? nil : said.joined(separator: " ")
    }
}

extension DrawerArchive {
    private struct Hint: Codable {
        let name: String
        let content: String
        let full: String
        let saved: Date
        /// How long the file was. Absent in hints from before this was kept.
        var bytes: Int?
    }

    private static let cameraLimit = 16 * 1024 * 1024
    private static func tileName(_ id: String) -> String { "CameraTile-\(id).png" }

    private func names(in folder: URL) throws -> [String] {
        try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.nameKey]).map {
            (try? $0.resourceValues(forKeys: [.nameKey]).name) ?? $0.lastPathComponent
        }
    }

    /// Newest first.
    func cameraFiles(in folder: URL) throws -> [CameraFile] {
        Set(try names(in: folder).compactMap(CameraFile.init)).sorted { ($0.time, $0.name) > ($1.time, $1.name) }
    }

    /// Everyone who has backed up cameras here.
    func cameraOwners(in folder: URL) throws -> Set<UUID> {
        guard files.fileExists(atPath: folder.path) else { return [] }
        return Set(try cameraFiles(in: folder).map(\.owner))
    }

    private func cameraKeep(_ name: String, in folder: URL) throws -> CameraKeep {
        try read(folder.appending(component: name)) { url in
            guard try size(url) <= Self.cameraLimit else { throw Failure.damaged }
            return try JSONDecoder().decode(CameraKeep.self, from: Data(contentsOf: url))
        }
    }

    /// Whether the file has changed length since it was written, which only damage does.
    private func cutShort(_ hint: Hint, in folder: URL) -> Bool {
        guard let bytes = hint.bytes,
              let attributes = try? files.attributesOfItem(atPath: folder.appending(component: hint.name).path),
              let size = attributes[.size] as? Int else { return false }
        return size != bytes
    }

    /// Writes a new file only when something has changed, and returns the one that holds it all.
    /// Shot counts alone wait a day, so that taking pictures doesn't write one each time.
    func saveCameras(_ backup: CameraBackup, in folder: URL, now: Date = .now,
                     check: () throws -> Void = {}) throws -> String? {
        try check()
        let found = try backup.shelf.read()
        let mine = try cameraFiles(in: folder).filter { $0.owner == backup.owner }
        var keep = CameraKeep()
        keep.created = now
        keep.device = device
        keep.cameras = found.cameras
        keep.drafts = found.drafts
        keep.memory = backup.memory
        var sound = true
        if !found.unreadable.isEmpty {
            // A damaged file is passed over for the one before it, or it would stop every backup from
            // now on. One that only can't be reached just now still ends this pass.
            for file in mine {
                do {
                    let earlier = try cameraKeep(file.name, in: folder)
                    keep.carry(found.unreadable, from: earlier)
                    break
                } catch let error where error is DecodingError || error as? Failure == .damaged { sound = false }
            }
        }
        // Nothing to keep yet. An emptied bag is still worth saying, or old cameras would come back.
        if keep.isEmpty && mine.isEmpty { return nil }
        saveTiles(for: keep, from: backup.shelf, in: folder)
        let content = try keep.fingerprint(counts: false), full = try keep.fingerprint(counts: true)
        let hints = Self.cacheFile(folder).appendingPathExtension("cameras")
        if sound, let hint = try? JSONDecoder().decode(Hint.self, from: Data(contentsOf: hints)),
           hint.name == mine.first?.name, hint.content == content, !cutShort(hint, in: folder),
           hint.full == full || (0..<86_400).contains(now.timeIntervalSince(hint.saved)) { return hint.name }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(keep)
        guard data.count <= Self.cameraLimit else { throw Failure.damaged }
        // Always later than the last one, even if the clock has gone back.
        let time = max(Int(now.timeIntervalSince1970), (mine.first?.time ?? 0) + 1)
        let file = CameraFile(time: time, owner: backup.owner)
        backup.shelf.remember(keep.marks)
        try write(folder.appending(component: file.name)) { url in
            try check()
            try data.write(to: url, options: .atomic)
        }
        try? encoder.encode(Hint(name: file.name, content: content, full: full, saved: now, bytes: data.count)).write(to: hints, options: .atomic)
        return file.name
    }

    private func saveTiles(for keep: CameraKeep, from shelf: CameraShelf, in folder: URL) {
        guard let there = try? Set(names(in: folder)) else { return }
        for id in keep.cameras.compactMap({ try? RecipeRevision($0.recipe).id }) {
            let name = Self.tileName(id)
            guard !there.contains(name), !there.contains(".\(name).icloud"), let data = shelf.tile(id) else { continue }
            try? write(folder.appending(component: name)) { try data.write(to: $0, options: .atomic) }
        }
    }

    /// Once the newest is safely in iCloud, keep the last ten this install wrote and one a day for a month.
    func thinCameras(keeping name: String, in folder: URL, now: Date = .now, check: () throws -> Void = {}) throws {
        guard let newest = CameraFile(name) else { return }
        var days = Set<Int>()
        for (place, file) in try cameraFiles(in: folder).filter({ $0.owner == newest.owner }).enumerated() {
            let recent = Double(file.time) > now.timeIntervalSince1970 - 30 * 86_400
            let lastThatDay = days.insert(file.time / 86_400).inserted
            if file == newest || place < 10 || (recent && lastThatDay) { continue }
            try check()
            let url = folder.appending(component: file.name)
            guard files.fileExists(atPath: url.path) else { continue }
            try delete(url, check: check)
        }
    }

    /// The files that apply to this date, or the latest from every device, and who wrote each.
    /// `incomplete` is worth another try. `damaged` isn't.
    func cameraKeeps(in folder: URL, index: String?,
                     delivery: DrawerDelivery? = nil) async throws
        -> (keeps: [(owner: UUID, keep: CameraKeep)], incomplete: Bool, damaged: Bool) {
        func time(_ name: String) -> Int? { Int(name.split(separator: "-")[1]) }
        var chosen: Int?, next: Int?
        if let index, Self.isIndex(index), let at = time(index) {
            chosen = at
            next = try names(in: folder).compactMap(Self.indexName).compactMap(time).filter { $0 > at }.min()
        }
        let groups = CameraFile.choose(try cameraFiles(in: folder), from: chosen, until: next)
        let late = try await wait(for: groups.map { $0[0].name }, in: folder, delivery: delivery,
                                  patience: DrawerDelivery.Patience(quiet: 45, stalled: 120))
        var keeps = [(owner: UUID, keep: CameraKeep)](), incomplete = false, damaged = false
        for group in groups {
            // Whether this group has been read, or what stopped it has been noted.
            var settled = false
            for file in group {
                try Task.checkCancellation()
                let url = folder.appending(component: file.name)
                if let delivery, late.contains(file.name) || delivery.state(url) != .here {
                    // Asked for now, so it is here for the next try.
                    delivery.request(url)
                    incomplete = true
                    settled = true
                    break
                }
                do {
                    let keep = try cameraKeep(file.name, in: folder)
                    keeps.append((owner: file.owner, keep: keep))
                    settled = true
                    break
                } catch let error where error is DecodingError || error as? Failure == .damaged {
                    // A damaged one is passed over for the one before it, which may not hold everything.
                    damaged = true
                    settled = true
                } catch {
                    // One that has gone was tidied away by the device that wrote it.
                    if (error as? CocoaError)?.code != .fileReadNoSuchFile { incomplete = true }
                }
            }
            if !settled { incomplete = true }
        }
        return (keeps, incomplete, damaged)
    }

    /// Asks for these and gives them a little time. Returns the ones that never came.
    private func wait(for names: [String], in folder: URL, delivery: DrawerDelivery?,
                      patience: DrawerDelivery.Patience) async throws -> Set<String> {
        guard let delivery, !names.isEmpty else { return [] }
        var patience = patience, late = Set(names)
        for name in names { delivery.request(folder.appending(component: name)) }
        while true {
            try delivery.check()
            try Task.checkCancellation()
            var waiting = Set<String>(), moving = false
            for name in late {
                switch delivery.state(folder.appending(component: name)) {
                case .here: break
                case .moving: moving = true; waiting.insert(name)
                case .waiting, .absent: waiting.insert(name)
                }
            }
            let arrived = waiting.count < late.count
            late = waiting
            guard !late.isEmpty, patience.keepWaiting(arrived: arrived, moving: moving, allAbsent: false) else { return late }
            try await delivery.pause()
        }
    }

    /// Puts back missing cameras and drafts, and hands over the settings for the main actor to add.
    /// With no date chosen, whatever this phone has had and let go of since stays gone. `own` is this
    /// install: its last file can only be older than what is here, so it does nothing but repairs.
    func restoreCameras(from folder: URL, index: String?, to shelf: CameraShelf, own: UUID? = nil,
                        delivery: DrawerDelivery? = nil) async throws -> BagRestore {
        guard files.fileExists(atPath: folder.path) else { return BagRestore() }
        let dated = index.map { Self.isIndex($0) } ?? false
        let (all, incomplete, damaged) = try await cameraKeeps(in: folder, index: index, delivery: delivery)
        var result = BagRestore(incomplete: incomplete, damaged: damaged, found: !all.isEmpty)
        guard !all.isEmpty else { return result }
        let mine = dated ? [] : all.filter { $0.owner == own }, others = dated ? all : all.filter { $0.owner != own }
        let had = dated ? [] : shelf.remembered()
        // This install knows best what a damaged draft held, so its own file goes first.
        let added = try shelf.add((mine + others).map { $0.keep }, again: dated)
        result.memories = others.map { other in
            var memory = other.keep.memory
            // Put back to how it came, or tuned again, since this phone last had it.
            memory.tuning = memory.tuning.filter { !had.contains(CameraShelf.tuningMark($0.key)) }
            // A camera that isn't here has no place in the order.
            memory.order = memory.order.filter { !$0.hasPrefix("workshop.") || added.bag.contains(String($0.dropFirst("workshop.".count))) }
            return memory
        }
        shelf.remember(Set(others.flatMap { $0.keep.memory.tuning.keys }.map(CameraShelf.tuningMark)))
        result.cameras = added.cameras
        result.drafts = added.drafts
        if added.failed > 0 { result.incomplete = true }
        if added.damaged > 0 { result.damaged = true }
        // The cameras are in. Neither a missing picture nor a Stop may lose track of that.
        try? await bringTiles(added.bag, from: folder, to: shelf, delivery: delivery)
        return result
    }

    private func bringTiles(_ ids: Set<String>, from folder: URL, to shelf: CameraShelf,
                            delivery: DrawerDelivery?) async throws {
        let there = Set(try names(in: folder))
        let wanted = ids.filter { id in
            let name = Self.tileName(id)
            return shelf.tile(id) == nil && (there.contains(name) || there.contains(".\(name).icloud"))
        }
        let late = try await wait(for: wanted.map(Self.tileName), in: folder, delivery: delivery,
                                  patience: DrawerDelivery.Patience(quiet: 10, stalled: 45))
        for id in wanted where !late.contains(Self.tileName(id)) {
            guard let data = try? read(folder.appending(component: Self.tileName(id)), { try Data(contentsOf: $0) }) else { continue }
            shelf.addTile(data, for: id)
        }
    }
}
