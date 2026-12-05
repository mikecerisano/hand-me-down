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
    private let files = FileManager.default

    private var originals: URL { directory.appending(path: "Originals") }
    private var indexURL: URL { directory.appending(path: "index.json") }

    init(directory: URL) {
        self.directory = directory
        self.records = Self.load(from: directory)
    }

    static func shared() throws -> PhotoLibrary {
        let files = FileManager.default
        // The app's own folder. Pictures taken from the lock screen are handed over by the system
        // (see `LockScreenShots`), so nothing needs a folder shared between the app and its extensions.
        let base = try files.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let directory = base.appending(path: "Library")
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        return PhotoLibrary(directory: directory)
    }

    func add(original: Data, fileExtension: String, capturedAt: Date,
             cameraID: String, flashFired: Bool, dateStampOn: Bool, edits: Edits? = nil) throws -> PhotoRecord {
        let id = UUID()
        var record = PhotoRecord(id: id, capturedAt: capturedAt, cameraID: cameraID, lookID: cameraID,
                                 flashFired: flashFired, dateStampOn: dateStampOn,
                                 originalFilename: "\(id.uuidString).\(fileExtension)")
        record.edits = edits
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
    func adopt(_ record: PhotoRecord, fileAt source: URL) throws {
        guard !records.contains(where: { $0.id == record.id }) else { return }
        let url = originalURL(for: record)
        do {
            try files.createDirectory(at: originals, withIntermediateDirectories: true)
            if !files.fileExists(atPath: url.path) { try files.copyItem(at: source, to: url) }
            try saveIndex(records + [record])
        } catch {
            throw LibraryError.writeFailed
        }
        records.append(record)
        NotificationCenter.default.post(name: .photoLibraryChanged, object: nil)
    }

    /// Takes a finished movie into the library. A movie already wears its camera's look, so it has no settings to change.
    func add(movieAt source: URL, duration: Double, capturedAt: Date, cameraID: String) throws -> PhotoRecord {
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
        guard let index = records.firstIndex(where: { $0.id == record.id }) else { return }
        var changed = records
        changed[index] = record
        do {
            try saveIndex(changed)
        } catch {
            throw LibraryError.writeFailed
        }
        records = changed
        NotificationCenter.default.post(name: .photoLibraryChanged, object: nil)
    }

    /// Newest first.
    func all() -> [PhotoRecord] {
        records.sorted { $0.capturedAt > $1.capturedAt }
    }

    func tidyDirectory() -> URL { directory }

    func originalURL(for record: PhotoRecord) -> URL {
        originals.appending(path: record.originalFilename)
    }

    func delete(_ id: UUID) throws {
        guard let record = records.first(where: { $0.id == id }) else { return }
        do {
            try saveIndex(records.filter { $0.id != id })
        } catch {
            throw LibraryError.writeFailed
        }
        records.removeAll { $0.id == id }
        try? files.removeItem(at: originalURL(for: record))
        NotificationCenter.default.post(name: .photoLibraryChanged, object: nil)
    }

    private func saveIndex(_ records: [PhotoRecord]) throws {
        try JSONEncoder().encode(records).write(to: indexURL, options: .atomic)
    }

    /// Reads the index; if it is missing or unreadable, rebuilds what it can from the original files.
    private static func load(from directory: URL) -> [PhotoRecord] {
        let files = FileManager.default
        if let data = try? Data(contentsOf: directory.appending(path: "index.json")),
           let records = try? JSONDecoder().decode([PhotoRecord].self, from: data) {
            return records
        }
        let originals = directory.appending(path: "Originals")
        let found = (try? files.contentsOfDirectory(at: originals, includingPropertiesForKeys: [.creationDateKey])) ?? []
        return found.compactMap { url in
            guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent) else { return nil }
            let created = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .now
            return PhotoRecord(id: id, capturedAt: created, cameraID: "unknown", lookID: "unknown",
                               flashFired: false, dateStampOn: true, originalFilename: url.lastPathComponent)
        }
    }
}
