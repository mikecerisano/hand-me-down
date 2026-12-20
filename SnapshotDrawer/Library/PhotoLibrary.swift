import CryptoKit
import Foundation
import ImageIO

enum LibraryError: Error, Equatable { case writeFailed, keeperUnavailable, exportInProgress }

/// Originals on disk plus a JSON index of their settings.
actor PhotoLibrary {

    private let directory: URL
    private var records: [PhotoRecord]
    private var indexAvailable: Bool
    /// Captures with their own durable record awaiting the next successful index write.
    private var pending: Set<UUID>
    private var exporting: Set<UUID> = []
    private let files = FileManager.default
    private var listeners: [UUID: AsyncStream<Void>.Continuation] = [:]

    private var originals: URL { directory.appending(path: "Originals") }
    private var indexURL: URL { directory.appending(path: "index.json") }

    init(directory: URL) {
        self.directory = directory
        let loaded = try? Self.load(from: directory)
        self.records = loaded?.records ?? []
        self.pending = loaded?.pending ?? []
        self.indexAvailable = loaded != nil
    }

    static func shared() -> PhotoLibrary {
        PhotoLibrary(directory: URL.applicationSupportDirectory.appending(path: "Library"))
    }

    /// Debug launches with -library get a private drawer and thumbnail cache.
    static let scratchDirectory: URL? = {
        #if DEBUG
        if let name = UserDefaults.standard.string(forKey: "library") {
            return FileManager.default.temporaryDirectory.appending(component: "Library-\(name)")
        }
        #endif
        return nil
    }()

    /// Subscribe before loading the drawer so a shot landing during that first read cannot be missed.
    /// One pending refresh is enough, even if a whole batch of imports finishes at once.
    func changes() -> AsyncStream<Void> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        listeners[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeListener(id) }
        }
        return stream
    }

    private func removeListener(_ id: UUID) { listeners[id] = nil }

    private func notifyListeners() {
        for listener in listeners.values { listener.yield(()) }
    }

    /// A temporarily unreadable index must be loaded before any change can replace it.
    private func ensureIndexAvailable() throws {
        guard !indexAvailable else { return }
        let loaded = try Self.load(from: directory)
        records = loaded.records
        pending = loaded.pending
        indexAvailable = true
    }

    func add(original: Data, fileExtension: String, capturedAt: Date,
             cameraID: String, flashFired: Bool, dateStampOn: Bool, edits: Edits? = nil,
             coordinate: (Double, Double)? = nil, finderLight: FinderLight? = nil, workshopData: Data? = nil) throws -> PhotoRecord {
        try ensureIndexAvailable()
        guard !original.isEmpty, !fileExtension.isEmpty,
              fileExtension.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }) else {
            throw LibraryError.writeFailed
        }
        let id = UUID()
        var record = PhotoRecord(id: id, capturedAt: capturedAt, cameraID: cameraID, lookID: cameraID,
                                 flashFired: flashFired, dateStampOn: dateStampOn,
                                 originalFilename: "\(id.uuidString).\(fileExtension)")
        record.edits = edits
        record.captureAspect = edits?.aspect
        record.captureDateStamp = dateStampOn
        if let workshopData {
            let revision = try RecipeRevision(workshopData)
            guard cameraID == "workshop." + revision.id else { throw LibraryError.writeFailed }
            record.workshopData = revision.data
        }
        record.balanceBacklight = workshopData == nil && !flashFired
        record.finderLight = finderLight
        record.latitude = coordinate?.0
        record.longitude = coordinate?.1
        record.numberPending = true
        return try storeCapture(record) { url in try original.write(to: url, options: .atomic) }
    }

    /// Takes in a picture or video that another library already holds, as it stands: which camera took it,
    /// when, with what settings. Used for what the lock-screen camera took.
    @discardableResult func adopt(_ record: PhotoRecord, fileAt source: URL) throws -> Bool {
        try ensureIndexAvailable()
        guard Self.ownsFilename(record), Self.hasOriginal(at: source) else { throw LibraryError.writeFailed }
        let existing = records.first { $0.id == record.id }
        // A recovered file can have the right UUID but the wrong media type.
        // Never repair a missing photo by copying a movie into its place.
        if let existing, existing.originalFilename != record.originalFilename { throw LibraryError.writeFailed }
        let url = originalURL(for: record)
        guard !records.contains(where: { $0.id != record.id && $0.originalFilename.lowercased() == record.originalFilename.lowercased() })
        else { throw LibraryError.writeFailed }
        let hasBytes = (Self.regularFileSize(at: url) ?? 0) > 0
        let alreadyCopied = hasBytes && files.contentsEqual(atPath: source.path, andPath: url.path)
        if hasBytes && !alreadyCopied {
            // The old importer wrote directly to Originals. Only a verified, truncated
            // prefix without an index entry can be safely replaced by the full file.
            guard existing == nil, try Self.isPartialCopy(url, of: source) else { throw LibraryError.writeFailed }
        }
        let receipt = handoffURL(record.id)
        if !files.fileExists(atPath: receipt.path) {
            try files.createDirectory(at: receipt.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: receipt, options: .atomic)
        } else if existing == nil {
            let removed = try Data(contentsOf: receipt)
            if !removed.isEmpty {
                // The user deleted this print while a different item held the session open.
                guard try Self.digest(source) == removed else { throw LibraryError.writeFailed }
                return false
            }
        }
        var incoming = record
        incoming.printNumber = nil
        incoming.numberPending = !record.isVideo
        if alreadyCopied, let existing {
            try restoreCaptureDetails(incoming, for: existing)
            return false
        }
        do {
            // A recovery marker must never point at a truncated file. Finish that
            // repair first. The session still owns a full copy until we confirm it.
            if !alreadyCopied && (hasBytes || existing != nil) {
                try copyOriginal(record.id, from: source, to: url)
            }
            if let existing {
                try restoreCaptureDetails(incoming, for: existing)
                notifyListeners()
                return false
            }
            _ = try storeCapture(incoming) { target in
                if !hasBytes { try copyOriginal(record.id, from: source, to: target) }
            }
            return true
        } catch {
            throw LibraryError.writeFailed
        }
    }

    /// Stage outside Originals so a crash cannot leave a partial photo there.
    /// A retry can discard its own unfinished staging file, even for a large movie.
    private func copyOriginal(_ id: UUID, from source: URL, to target: URL) throws {
        try files.createDirectory(at: originals, withIntermediateDirectories: true)
        let staging = handoffURL(id).appendingPathExtension("part")
        if Self.regularFileSize(at: staging) != nil { try files.removeItem(at: staging) }
        defer {
            if Self.regularFileSize(at: staging) != nil { try? files.removeItem(at: staging) }
        }
        try files.copyItem(at: source, to: staging)
        if files.fileExists(atPath: target.path) {
            guard Self.regularFileSize(at: target) != nil else { throw LibraryError.writeFailed }
            _ = try files.replaceItemAt(target, withItemAt: staging)
        } else {
            try files.moveItem(at: staging, to: target)
        }
    }

    /// A missing index can leave a bare original in the drawer before the phone
    /// offers the same session again. Restore capture facts without undoing edits.
    private func restoreCaptureDetails(_ incoming: PhotoRecord, for existing: PhotoRecord) throws {
        guard existing.cameraID == "unknown", incoming.cameraID != "unknown" else { return }
        try addFacts(existing.id) { current in
            var restored = incoming
            // The bare original started with no edits. Keep only the changes
            // made since then over the recovered crop and bag settings. A
            // different look has its own ruler, including a centre stop of zero.
            var bare = current
            bare.lookID = "unknown"
            bare.edits = nil
            restored.applyEdits(current.edits, from: bare, choosing: current.lookID)
            if !current.dateStampOn { restored.dateStampOn = false }
            restored.caption = current.caption ?? incoming.caption
            restored.captionHidden = current.captionHidden ?? incoming.captionHidden
            restored.finish = current.finish
            restored.finishSeed = current.finishSeed
            restored.starred = current.starred
            restored.tidyKept = current.tidyKept
            restored.peopleCount = current.peopleCount
            // A title written from the file's creation date can describe the wrong time of day.
            // Keep the person's caption and let the next flip use the restored capture facts.
            if current.capturedAt == incoming.capturedAt, current.latitude == incoming.latitude,
               current.longitude == incoming.longitude {
                restored.placeName = current.placeName ?? incoming.placeName
                restored.memoryTitle = current.memoryTitle ?? incoming.memoryTitle
                restored.memoryComplete = current.memoryComplete ?? incoming.memoryComplete
            }
            current = restored
        }
    }

    private static func isPartialCopy(_ copy: URL, of source: URL) throws -> Bool {
        guard let size = regularFileSize(at: copy), size > 0,
              let fullSize = regularFileSize(at: source), size < fullSize else { return false }
        let partial = try FileHandle(forReadingFrom: copy)
        defer { try? partial.close() }
        let full = try FileHandle(forReadingFrom: source)
        defer { try? full.close() }
        var remaining = size
        while remaining > 0 {
            guard let bytes = try partial.read(upToCount: min(256 * 1024, remaining)), !bytes.isEmpty,
                  try full.read(upToCount: bytes.count) == bytes else { return false }
            remaining -= bytes.count
        }
        return true
    }

    /// An empty receipt marks a transfer that the system hasn't released yet. Only
    /// a deliberate deletion during that window needs a fingerprint of the original.
    private func handoffURL(_ id: UUID) -> URL {
        directory.appending(path: "Handoffs/\(id.uuidString)")
    }

    /// A local capture can wait for a later index write. Before releasing the
    /// phone's copy of an import, require the drawer's index to be current too.
    func confirmHandoff(_ ids: Set<UUID>) throws {
        try ensureIndexAvailable()
        if !pending.isDisjoint(with: ids) { try saveIndex(records) }
    }

    func finishHandoff(_ ids: Set<UUID>) {
        for id in ids { try? files.removeItem(at: handoffURL(id)) }
    }

    private static func digest(_ url: URL) throws -> Data {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var hash = SHA256()
        while let bytes = try file.read(upToCount: 256 * 1024), !bytes.isEmpty {
            hash.update(data: bytes)
        }
        return Data(hash.finalize())
    }

    /// Takes a finished movie into the library. A movie already wears its camera's look, so it has no settings to change.
    func add(movieAt source: URL, duration: Double, capturedAt: Date, cameraID: String) throws -> PhotoRecord {
        try ensureIndexAvailable()
        guard Self.hasOriginal(at: source), duration.isFinite, duration > 0 else { throw LibraryError.writeFailed }
        let id = UUID()
        var record = PhotoRecord(id: id, capturedAt: capturedAt, cameraID: cameraID, lookID: cameraID,
                                 flashFired: false, dateStampOn: false, originalFilename: "\(id.uuidString).mov")
        record.duration = duration
        return try storeCapture(record) { url in try files.moveItem(at: source, to: url) }
    }

    private func pendingURL(_ id: UUID) -> URL {
        directory.appending(path: "Pending/\(id.uuidString).json")
    }

    /// Write the small record first. A crash before the atomic write or move leaves no
    /// original to recover. Afterwards both the bytes and their settings are on disk.
    private func storeCapture(_ record: PhotoRecord, write: (URL) throws -> Void) throws -> PhotoRecord {
        let marker = pendingURL(record.id)
        do {
            try files.createDirectory(at: originals, withIntermediateDirectories: true)
            try files.createDirectory(at: marker.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(record).write(to: marker, options: .atomic)
            try write(originalURL(for: record))
        } catch {
            try? files.removeItem(at: marker)
            throw LibraryError.writeFailed
        }
        records.append(record)
        pending.insert(record.id)
        // A failed index rewrite can be retried. Never discard a finished photo or movie.
        try? saveIndex(records)
        notifyListeners()
        return record
    }

    /// Merge only the fields changed at the bench into the latest record. Another task may
    /// have saved a caption, a star or a different choice of paper while the edit was in flight.
    func update(_ edited: PhotoRecord, from before: PhotoRecord) throws {
        guard before.id == edited.id else { throw LibraryError.writeFailed }
        try addFacts(edited.id) { current in
            if edited.lookID != before.lookID || edited.edits != before.edits {
                current.applyEdits(edited.edits, from: before, choosing: edited.lookID)
            }
            if edited.dateStampOn != before.dateStampOn {
                // For older prints remember the state before the first change.
                if current.captureDateStamp == nil { current.captureDateStamp = current.dateStampOn }
                current.dateStampOn = edited.dateStampOn
            }
            if edited.finish != before.finish || edited.finishSeed != before.finishSeed {
                current.finish = edited.finish
                current.finishSeed = edited.finishSeed
            }
            if edited.captionHidden != before.captionHidden { current.captionHidden = edited.captionHidden }
            if edited.caption != before.caption {
                current.caption = edited.caption
                if current.caption == nil && current.memoryTitle == nil { current.memoryComplete = nil }
            }
        }
    }

    /// Adds facts to the current record, leaving any writing or edits made in the meantime alone.
    func addFacts(_ id: UUID, _ change: @Sendable (inout PhotoRecord) -> Void) throws {
        try ensureIndexAvailable()
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        var changed = records
        change(&changed[index])
        guard changed[index] != records[index] else { return }
        try saveIndex(changed)
        records = changed
        notifyListeners()
    }

    /// Numbers are kept separately so deleting a print never reuses its number.
    func numberPrint(_ id: UUID) throws {
        try ensureIndexAvailable()
        guard let target = records.firstIndex(where: { $0.id == id }), records[target].numberPending == true else { return }
        // A blocked index should not advance the counter on every retry.
        if !pending.isEmpty { try saveIndex(records) }
        let url = directory.appending(path: "camera-counts.json")
        var counts: [String: Int]
        do {
            counts = try JSONDecoder().decode([String: Int].self, from: Data(contentsOf: url))
        } catch CocoaError.fileReadNoSuchFile {
            counts = [:]
        } catch is DecodingError {
            // Rebuild from surviving prints below. A read error (e.g. while
            // protected) must still propagate so we never replace a valid file.
            counts = [:]
        }
        // Count the old unnumbered prints once, even when catching up a whole roll.
        var legacy: [String: Int] = [:]
        for record in records where !record.isVideo {
            let camera = record.cameraID
            if let number = record.printNumber {
                counts[camera] = max(counts[camera] ?? 0, number)
            } else if record.numberPending != true {
                legacy[camera, default: 0] += 1
            }
        }
        var changed = records
        // Work in save order, even if background tasks happen to arrive out of order.
        for index in 0...target where changed[index].numberPending == true && !changed[index].isVideo {
            let camera = changed[index].cameraID
            let previous = max(counts[camera] ?? 0, legacy[camera] ?? 0)
            guard previous < Int.max else { throw LibraryError.writeFailed }
            let next = previous + 1
            counts[camera] = next
            changed[index].printNumber = next
            changed[index].numberPending = nil
        }
        try JSONEncoder().encode(counts).write(to: url, options: .atomic)
        try saveIndex(changed)
        records = changed
        notifyListeners()
    }

    /// A capture can finish just before the process exits, leaving numbering or indexing unfinished.
    func finishPendingSaves() throws {
        try ensureIndexAvailable()
        if let last = records.last(where: { $0.numberPending == true && !$0.isVideo }) {
            try numberPrint(last.id)
        } else if !pending.isEmpty {
            try saveIndex(records)
        }
    }

    /// Newest first.
    func all() -> [PhotoRecord] {
        (try? checkedRecords()) ?? []
    }

    /// A lock-screen handoff must distinguish an empty session from one it cannot read yet.
    func checkedRecords() throws -> [PhotoRecord] {
        try ensureIndexAvailable()
        return records.sorted { $0.capturedAt > $1.capturedAt }
    }

    /// Older lock-screen sessions could stop between saving an original and updating a valid
    /// index. Only the capture extension has no deletions, so only its handoff can sweep for these.
    func lockScreenRoll() throws -> (records: [PhotoRecord], pending: Set<UUID>) {
        try ensureIndexAvailable()
        let indexed = Set(records.map(\.id))
        let extra = try Self.recoverOriginals(in: directory).filter { !indexed.contains($0.id) }
        let captures = (records + extra).filter {
            ["heic", "dng", "mov", "png"].contains(($0.originalFilename as NSString).pathExtension.lowercased())
        }.sorted { $0.capturedAt < $1.capturedAt }
        return (captures, pending)
    }

    func tidyDirectory() -> URL { directory }

    func originalURL(for record: PhotoRecord) -> URL {
        originals.appending(path: record.originalFilename)
    }

    /// Photos can keep reading a video after the viewer has closed. Reserve its
    /// original until the caller actually finishes, even across drawer instances.
    func withExport<T: Sendable>(of id: UUID, _ perform: @Sendable (URL) async -> T) async throws -> T {
        guard let record = records.first(where: { $0.id == id }) else { throw LibraryError.writeFailed }
        guard exporting.insert(id).inserted else { throw LibraryError.exportInProgress }
        defer { exporting.remove(id) }
        return await perform(originalURL(for: record))
    }

    func delete(_ id: UUID) throws {
        _ = try delete([id])
    }

    func delete(_ ids: Set<UUID>) throws -> Set<UUID> {
        try ensureIndexAvailable()
        return try commitRemoval(records.filter { ids.contains($0.id) }, keeping: [])
    }

    /// Only remove prints still eligible when the user confirms, even with an old suggestion.
    func resolveTidy(removing ids: Set<UUID>, keeping keepers: Set<UUID>) throws -> Set<UUID> {
        try ensureIndexAvailable()
        let removed = records.filter { ids.contains($0.id) && !keepers.contains($0.id) && $0.canTidy }
        return try commitRemoval(removed, keeping: keepers)
    }

    private func commitRemoval(_ removed: [PhotoRecord], keeping keepers: Set<UUID>) throws -> Set<UUID> {
        guard !removed.isEmpty || !keepers.isEmpty else { return [] }
        let removedIDs = Set(removed.map(\.id))
        guard exporting.isDisjoint(with: removedIDs) else { throw LibraryError.exportInProgress }
        var remaining = records.filter { !removedIDs.contains($0.id) }
        // Dismissal only records preferences. A missing file mustn't erase the
        // other choices. When deleting alternatives every keeper is required.
        var found = 0
        for index in remaining.indices where keepers.contains(remaining[index].id) {
            let record = remaining[index]
            let url = originalURL(for: record)
            guard !record.isVideo, Self.hasOriginal(at: url) else { continue }
            // A cached score or thumbnail can outlive a damaged original.
            // Decode from the actual file before deleting its alternatives.
            if !removed.isEmpty, !Self.canReadKeeper(at: url) { throw LibraryError.keeperUnavailable }
            remaining[index].tidyKept = true
            found += 1
        }
        guard removed.isEmpty || found == keepers.count else { throw LibraryError.keeperUnavailable }
        guard !removed.isEmpty || found > 0 else { return [] }
        // One atomic index write for both halves of "keep one, remove the rest".
        do {
            // Clear any recovery markers first so an interrupted deletion cannot revive a print.
            if !pending.isDisjoint(with: removedIDs) {
                try saveIndex(records)
                guard pending.isDisjoint(with: removedIDs) else { throw LibraryError.writeFailed }
            }
            for record in removed {
                let receipt = handoffURL(record.id)
                let original = originalURL(for: record)
                if files.fileExists(atPath: receipt.path), Self.hasOriginal(at: original) {
                    try Self.digest(original).write(to: receipt, options: .atomic)
                }
            }
            try saveIndex(remaining)
        } catch {
            throw LibraryError.writeFailed
        }
        records = remaining
        for record in removed {
            let url = originalURL(for: record)
            if Self.regularFileSize(at: url) != nil { try? files.removeItem(at: url) }
            try? files.removeItem(at: directory.appending(path: "Tidy/\(record.id.uuidString).json"))
        }
        notifyListeners()
        return removedIDs
    }

    func setStars(_ ids: Set<UUID>, to value: Bool) throws {
        try ensureIndexAvailable()
        var changed = records
        for index in changed.indices where ids.contains(changed[index].id) { changed[index].starred = value }
        guard changed != records else { return }
        try saveIndex(changed)
        records = changed
        notifyListeners()
    }

    private func saveIndex(_ records: [PhotoRecord]) throws {
        try JSONEncoder().encode(records).write(to: indexURL, options: .atomic)
        for id in pending {
            do {
                try files.removeItem(at: pendingURL(id))
                pending.remove(id)
            } catch CocoaError.fileNoSuchFile {
                pending.remove(id)
            } catch {
                // The index is already committed. Cleanup can retry on the next write.
            }
        }
    }

    /// A bad row must never claim a neighbour's original or name a path outside Originals.
    private static func ownsFilename(_ record: PhotoRecord) -> Bool {
        let name = record.originalFilename
        guard !name.isEmpty, !name.hasPrefix("."), !name.contains("/"), !name.contains("\0") else { return false }
        // Older imports can have a plain filename. UUID filenames always belong to that ID.
        guard let owner = UUID(uuidString: (name as NSString).deletingPathExtension) else { return true }
        return owner == record.id
    }

    private static func regularFileSize(at url: URL) -> Int? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeRegular else { return nil }
        return attributes[.size] as? Int
    }

    private static func canReadKeeper(at url: URL) -> Bool {
        autoreleasepool {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 256,
                kCGImageSourceShouldCacheImmediately: true
            ]
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  CGImageSourceGetStatus(source) == .statusComplete,
                  CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) != nil else { return false }
            return CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete
        }
    }

    private static func hasOriginal(at url: URL) -> Bool {
        (regularFileSize(at: url) ?? 0) > 0 && FileManager.default.isReadableFile(atPath: url.path)
    }

    /// On a damaged index, decode each row independently so healthy prints keep their settings.
    private struct RecoverableEntry: Decodable {
        let record: PhotoRecord?
        let id: UUID?

        private enum CodingKeys: String, CodingKey { case id, originalFilename }

        init(from decoder: Decoder) throws {
            record = (try? PhotoRecord(from: decoder)).flatMap { PhotoLibrary.ownsFilename($0) ? $0 : nil }
            if let record { id = record.id; return }
            let row = try? decoder.container(keyedBy: CodingKeys.self)
            if let known = try? row?.decode(UUID.self, forKey: .id) {
                id = known
            } else if let filename = try? row?.decode(String.self, forKey: .originalFilename) {
                id = UUID(uuidString: (filename as NSString).deletingPathExtension)
            } else {
                id = nil
            }
        }
    }

    private static func load(from directory: URL) throws -> (records: [PhotoRecord], pending: Set<UUID>) {
        let (records, committed) = try loadIndex(from: directory)
        let markers: [URL]
        do {
            markers = try FileManager.default.contentsOfDirectory(at: directory.appending(path: "Pending"),
                                                                  includingPropertiesForKeys: nil)
        } catch CocoaError.fileReadNoSuchFile {
            return (records, [])
        }
        guard !markers.isEmpty else { return (records, []) }
        let indexed = Dictionary(uniqueKeysWithValues: records.map { ($0.id, $0.originalFilename) })
        var claimed = Set(indexed.values.map { $0.lowercased() })
        var pending = Set<UUID>()
        var restored: [UUID: PhotoRecord] = [:]
        for marker in markers where marker.pathExtension == "json" {
            guard let id = UUID(uuidString: marker.deletingPathExtension().lastPathComponent),
                  marker.lastPathComponent == "\(id.uuidString).json" else { continue }
            let info = try FileManager.default.attributesOfItem(atPath: marker.path)
            guard info[.type] as? FileAttributeType == .typeRegular else { continue }
            let data = try Data(contentsOf: marker)
            guard let record = try? JSONDecoder().decode(PhotoRecord.self, from: data),
                  record.id == id, ownsFilename(record) else { continue }
            pending.insert(id)
            // A committed row always wins, including edits made to a print with an unknown camera.
            guard !committed.contains(id) else { continue }
            let original = directory.appending(path: "Originals/\(record.originalFilename)")
            let attributes: [FileAttributeKey: Any]
            do { attributes = try FileManager.default.attributesOfItem(atPath: original.path) }
            catch CocoaError.fileReadNoSuchFile { continue }
            guard attributes[.type] as? FileAttributeType == .typeRegular,
                  (attributes[.size] as? Int ?? 0) > 0 else { continue }
            if let filename = indexed[id] {
                guard filename == record.originalFilename else { continue }
            } else if !claimed.insert(record.originalFilename.lowercased()).inserted { continue }
            restored[id] = record
        }
        // With no first index, bare originals were discovered in filename order.
        // Replace those placeholders and number the recovered roll in capture order.
        let kept = records.filter { restored[$0.id] == nil }
        return (kept + restored.values.sorted { $0.capturedAt < $1.capturedAt }, pending)
    }

    private static func loadIndex(from directory: URL) throws -> (records: [PhotoRecord], committed: Set<UUID>) {
        let data: Data
        do {
            data = try Data(contentsOf: directory.appending(path: "index.json"))
        } catch CocoaError.fileReadNoSuchFile {
            return (try recoverOriginals(in: directory), [])
        }
        guard let entries = try? JSONDecoder().decode([RecoverableEntry].self, from: data) else {
            return (try recoverOriginals(in: directory), [])
        }
        var ids = Set<UUID>(), names = Set<String>()
        var healthy: [UUID: PhotoRecord] = [:]
        for entry in entries {
            guard let record = entry.record, healthy[record.id] == nil,
                  names.insert(record.originalFilename.lowercased()).inserted else { continue }
            healthy[record.id] = record
        }
        let committed = Set(healthy.keys)
        let originals = healthy.count < entries.count ? try recoverOriginals(in: directory) : []
        for original in originals where healthy[original.id] == nil { healthy[original.id] = original }
        // Preserve save order, preferring a complete row over a damaged duplicate.
        var recovered = entries.compactMap { entry -> PhotoRecord? in
            guard let id = entry.id, ids.insert(id).inserted else { return nil }
            return healthy[id]
        }
        if entries.contains(where: { $0.id == nil }) {
            recovered += originals.filter { !ids.contains($0.id) }
        }
        return (recovered, committed)
    }

    private static func recoverOriginals(in directory: URL) throws -> [PhotoRecord] {
        let originals = directory.appending(path: "Originals")
        let found: [URL]
        do {
            found = try FileManager.default.contentsOfDirectory(at: originals, includingPropertiesForKeys: [.creationDateKey])
        } catch CocoaError.fileReadNoSuchFile {
            return []
        }
        var seen = Set<UUID>()
        return try found.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { url in
            guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent) else { return nil }
            // A protected file can be listed before its contents are readable. If even its
            // attributes are unavailable, retry later instead of committing a partial recovery.
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            guard attributes[.type] as? FileAttributeType == .typeRegular,
                  (attributes[.size] as? Int ?? 0) > 0, seen.insert(id).inserted else { return nil }
            let created = attributes[.creationDate] as? Date ?? .now
            return PhotoRecord(id: id, capturedAt: created, cameraID: "unknown", lookID: "unknown",
                               flashFired: false, dateStampOn: true, originalFilename: url.lastPathComponent)
        }
    }
}
