import Foundation

enum LibraryError: Error, Equatable { case writeFailed }

extension Notification.Name {
    /// Posted whenever a photo is added to or deleted from a library.
    static let photoLibraryChanged = Notification.Name("app.snapshotdrawer.photoLibraryChanged")
}

/// Originals on disk plus a JSON index of their settings.
actor PhotoLibrary {

    private let directory: URL
    private var records: [PhotoRecord]
    private var indexAvailable: Bool
    private let files = FileManager.default

    private var originals: URL { directory.appending(path: "Originals") }
    private var indexURL: URL { directory.appending(path: "index.json") }

    init(directory: URL) {
        self.directory = directory
        let loaded = try? Self.load(from: directory)
        self.records = loaded ?? []
        self.indexAvailable = loaded != nil
    }

    static func shared() -> PhotoLibrary {
        PhotoLibrary(directory: URL.applicationSupportDirectory.appending(path: "Library"))
    }

    /// A temporarily unreadable index must be loaded before any change can replace it.
    private func ensureIndexAvailable() throws {
        guard !indexAvailable else { return }
        records = try Self.load(from: directory)
        indexAvailable = true
    }

    func add(original: Data, fileExtension: String, capturedAt: Date,
             cameraID: String, flashFired: Bool, dateStampOn: Bool, edits: Edits? = nil) throws -> PhotoRecord {
        try ensureIndexAvailable()
        let id = UUID()
        var record = PhotoRecord(id: id, capturedAt: capturedAt, cameraID: cameraID, lookID: cameraID,
                                 flashFired: flashFired, dateStampOn: dateStampOn,
                                 originalFilename: "\(id.uuidString).\(fileExtension)")
        record.edits = edits
        record.numberPending = true
        let url = originalURL(for: record)
        do {
            try files.createDirectory(at: originals, withIntermediateDirectories: true)
            try original.write(to: url, options: .atomic)
            try saveIndex(records + [record])
        } catch {
            try? files.removeItem(at: url)
            throw LibraryError.writeFailed
        }
        records.append(record)
        NotificationCenter.default.post(name: .photoLibraryChanged, object: nil)
        return record
    }

    /// Takes in a picture or video that another library already holds, as it stands: which camera took it,
    /// when, with what settings. Used for what the lock-screen camera took.
    @discardableResult func adopt(_ record: PhotoRecord, fileAt source: URL) throws -> Bool {
        try ensureIndexAvailable()
        let existing = records.first { $0.id == record.id }
        let url = originalURL(for: existing ?? record)
        if existing != nil, files.fileExists(atPath: url.path) { return false }

        // A retry can find an original left over from an interrupted copy or index write.
        // Stage outside Originals so recovery will only ever see a complete file.
        let staging = directory.appending(path: "import-\(UUID().uuidString).tmp")
        defer { try? files.removeItem(at: staging) }
        var record = record
        record.printNumber = nil
        record.numberPending = !record.isVideo
        do {
            try files.createDirectory(at: originals, withIntermediateDirectories: true)
            try files.copyItem(at: source, to: staging)
            if files.fileExists(atPath: url.path) {
                _ = try files.replaceItemAt(url, withItemAt: staging)
            } else {
                try files.moveItem(at: staging, to: url)
            }
            guard existing == nil else { return false }
            try saveIndex(records + [record])
        } catch {
            throw LibraryError.writeFailed
        }
        records.append(record)
        NotificationCenter.default.post(name: .photoLibraryChanged, object: nil)
        return true
    }

    /// Takes a finished movie into the library. A movie already wears its camera's look, so it has no settings to change.
    func add(movieAt source: URL, duration: Double, capturedAt: Date, cameraID: String) throws -> PhotoRecord {
        try ensureIndexAvailable()
        let id = UUID()
        var record = PhotoRecord(id: id, capturedAt: capturedAt, cameraID: cameraID, lookID: cameraID,
                                 flashFired: false, dateStampOn: false, originalFilename: "\(id.uuidString).mov")
        record.duration = duration
        let url = originalURL(for: record)
        do {
            try files.createDirectory(at: originals, withIntermediateDirectories: true)
            try files.moveItem(at: source, to: url)
            try saveIndex(records + [record])
        } catch {
            try? files.removeItem(at: url)
            throw LibraryError.writeFailed
        }
        records.append(record)
        NotificationCenter.default.post(name: .photoLibraryChanged, object: nil)
        return record
    }

    /// Saves changes to a photo's settings (its look and edits). The original file is untouched.
    func update(_ record: PhotoRecord) throws {
        try ensureIndexAvailable()
        guard let index = records.firstIndex(where: { $0.id == record.id }) else { return }
        var changed = records
        var edited = record
        // A drawer edit can have started before background facts arrived.
        edited.starred = records[index].starred
        edited.printNumber = records[index].printNumber
        edited.numberPending = records[index].numberPending
        edited.latitude = records[index].latitude
        edited.longitude = records[index].longitude
        edited.placeName = records[index].placeName
        edited.memoryTitle = records[index].memoryTitle
        edited.peopleCount = records[index].peopleCount
        edited.memoryComplete = records[index].memoryComplete
        changed[index] = edited
        do {
            try saveIndex(changed)
        } catch {
            throw LibraryError.writeFailed
        }
        records = changed
        NotificationCenter.default.post(name: .photoLibraryChanged, object: nil)
    }

    /// Adds facts to the current record, leaving any writing or edits made in the meantime alone.
    func addFacts(_ id: UUID, _ change: @Sendable (inout PhotoRecord) -> Void) throws {
        try ensureIndexAvailable()
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        var changed = records
        change(&changed[index])
        try saveIndex(changed)
        records = changed
        NotificationCenter.default.post(name: .photoLibraryChanged, object: nil)
    }

    /// Numbers are kept separately so deleting a print never reuses its number.
    func numberPrint(_ id: UUID) throws {
        try ensureIndexAvailable()
        guard let target = records.firstIndex(where: { $0.id == id }), records[target].numberPending == true else { return }
        let url = directory.appending(path: "camera-counts.json")
        var counts = (try? JSONDecoder().decode([String: Int].self, from: Data(contentsOf: url))) ?? [:]
        var changed = records
        // Work in save order, even if background tasks happen to arrive out of order.
        for index in changed.indices where index <= target && changed[index].numberPending == true {
            let camera = changed[index].cameraID
            let old = changed.filter { $0.cameraID == camera && !$0.isVideo && $0.printNumber == nil && $0.numberPending != true }.count
            let numbered = changed.filter { $0.cameraID == camera }.compactMap(\.printNumber).max() ?? 0
            let next = max(counts[camera] ?? 0, max(old, numbered)) + 1
            counts[camera] = next
            changed[index].printNumber = next
            changed[index].numberPending = nil
        }
        try JSONEncoder().encode(counts).write(to: url, options: .atomic)
        try saveIndex(changed)
        records = changed
        NotificationCenter.default.post(name: .photoLibraryChanged, object: nil)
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

    func tidyDirectory() -> URL { directory }

    func originalURL(for record: PhotoRecord) -> URL {
        originals.appending(path: record.originalFilename)
    }

    func delete(_ id: UUID) throws {
        _ = try delete([id], protectingStars: false)
    }

    /// Commit the whole selection to the index before removing its originals. Tidy checks
    /// stars here so a star added since the suggestions appeared still protects its print.
    func delete(_ ids: Set<UUID>, protectingStars: Bool) throws -> Set<UUID> {
        try ensureIndexAvailable()
        let removed = records.filter { ids.contains($0.id) && (!protectingStars || $0.starred != true) }
        guard !removed.isEmpty else { return [] }
        let removedIDs = Set(removed.map(\.id))
        let remaining = records.filter { !removedIDs.contains($0.id) }
        do {
            try saveIndex(remaining)
        } catch {
            throw LibraryError.writeFailed
        }
        records = remaining
        for record in removed { try? files.removeItem(at: originalURL(for: record)) }
        NotificationCenter.default.post(name: .photoLibraryChanged, object: nil)
        return removedIDs
    }

    func setStars(_ ids: Set<UUID>, to value: Bool) throws {
        try ensureIndexAvailable()
        var changed = records
        for index in changed.indices where ids.contains(changed[index].id) { changed[index].starred = value }
        try saveIndex(changed)
        records = changed
        NotificationCenter.default.post(name: .photoLibraryChanged, object: nil)
    }

    private func saveIndex(_ records: [PhotoRecord]) throws {
        try JSONEncoder().encode(records).write(to: indexURL, options: .atomic)
    }

    /// On a damaged index, decode each row independently so healthy prints keep their settings.
    private struct RecoverableEntry: Decodable {
        let record: PhotoRecord?
        let id: UUID?

        private enum CodingKeys: String, CodingKey { case id, originalFilename }

        init(from decoder: Decoder) throws {
            record = try? PhotoRecord(from: decoder)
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

    private static func load(from directory: URL) throws -> [PhotoRecord] {
        let data: Data
        do {
            data = try Data(contentsOf: directory.appending(path: "index.json"))
        } catch CocoaError.fileReadNoSuchFile {
            return try recoverOriginals(in: directory)
        }
        let decoder = JSONDecoder()
        do {
            return try decoder.decode([PhotoRecord].self, from: data)
        } catch is DecodingError {
            let entries = try? decoder.decode([RecoverableEntry].self, from: data)
            let originals = try recoverOriginals(in: directory)
            guard let entries else { return originals }
            var byID: [UUID: PhotoRecord] = [:]
            for original in originals { byID[original.id] = original }
            var recovered = entries.compactMap { entry in entry.record ?? entry.id.flatMap { byID[$0] } }
            if entries.contains(where: { $0.id == nil }) {
                let known = Set(recovered.map(\.id))
                recovered += originals.filter { !known.contains($0.id) }
            }
            return recovered
        }
    }

    private static func recoverOriginals(in directory: URL) throws -> [PhotoRecord] {
        let originals = directory.appending(path: "Originals")
        let found: [URL]
        do {
            found = try FileManager.default.contentsOfDirectory(at: originals, includingPropertiesForKeys: [.creationDateKey])
        } catch CocoaError.fileReadNoSuchFile {
            return []
        }
        return found.compactMap { url in
            guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent) else { return nil }
            let created = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .now
            return PhotoRecord(id: id, capturedAt: created, cameraID: "unknown", lookID: "unknown",
                               flashFired: false, dateStampOn: true, originalFilename: url.lastPathComponent)
        }
    }
}
