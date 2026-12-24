import AVFoundation
import CryptoKit
import Darwin
import Foundation
import ImageIO

enum LibraryError: Error, Equatable { case writeFailed, keeperUnavailable, exportInProgress }

/// Originals on disk plus a JSON index of their settings.
actor PhotoLibrary {

    private let directory: URL
    private let personalDrawer: Bool
    private var records: [PhotoRecord]
    private var indexAvailable: Bool
    /// Captures with their own durable record awaiting the next successful index write.
    private var pending: Set<UUID>
    private var exporting: Set<UUID> = []
    private let files = FileManager.default
    private var listeners: [UUID: AsyncStream<Void>.Continuation] = [:]

    private var originals: URL { directory.appending(path: "Originals") }
    private var indexURL: URL { directory.appending(path: "index.json") }

    /// `readsLater` leaves the index for whoever asks first, on this actor and off the main thread.
    init(directory: URL, personalDrawer: Bool = false, readsLater: Bool = false) {
        self.personalDrawer = personalDrawer
        self.directory = directory
        guard !readsLater else {
            records = []
            pending = []
            indexAvailable = false
            return
        }
        let loaded = try? Self.load(from: directory)
        self.records = loaded?.records ?? []
        self.pending = loaded?.pending ?? []
        self.indexAvailable = loaded != nil
    }

    /// Made before the camera can start, so it must not hold that up by reading thousands of prints.
    static func shared() -> PhotoLibrary {
        PhotoLibrary(directory: URL.applicationSupportDirectory.appending(path: "Library"), personalDrawer: true, readsLater: true)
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
             coordinate: (Double, Double)? = nil, finderLight: FinderLight? = nil, workshopData: Data? = nil,
             imported: Bool = false) throws -> PhotoRecord {
        try ensureIndexAvailable()
        guard !original.isEmpty, !fileExtension.isEmpty,
              fileExtension.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }) else {
            throw LibraryError.writeFailed
        }
        let id = UUID()
        var record = PhotoRecord(id: id, capturedAt: capturedAt, cameraID: cameraID, lookID: cameraID,
                                 flashFired: flashFired, dateStampOn: dateStampOn,
                                 originalFilename: "\(id.uuidString).\(fileExtension)")
        // A photo brought in from Photos still lands on its original day.
        // Where it was taken is only known for a shot, so only a shot keeps its own time zone.
        if !imported {
            record.arrivedAt = .now
            record.captureZone = TimeZone.current.secondsFromGMT(for: capturedAt)
        }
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
        record.film = SceneLight.engine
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
            incoming.arrivedAt = .now
            _ = try storeCapture(incoming) { target in
                if !hasBytes { try copyOriginal(record.id, from: source, to: target) }
            }
            #if !LOCKSCREEN
            // The Lock Screen camera keeps its own counts and loses them. It is the same camera, so it wears here.
            if personalDrawer, let camera = Wear.taken(in: [incoming]).keys.first {
                Task { @MainActor in Wear.tookPicture(with: camera) }
            }
            #endif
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
            restored.arrivedAt = current.arrivedAt ?? current.capturedAt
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

    /// A large movie can take seconds to read. Do it away from this actor, which
    /// the next shot needs in order to be saved.
    private static func digestAway(_ url: URL) async throws -> Data {
        try await Task.detached(priority: .userInitiated) { try digest(url) }.value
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

    /// The writer owns this path from before its first frame. No finished movie
    /// relies on the temporary directory or a successful *second* metadata write.
    struct Recording: Codable, Sendable {
        let id: UUID
        let capturedAt: Date
        let cameraID: String
        /// A handmade camera's recipe, so that its clip still knows it if the camera is thrown away.
        var workshopData: Data? = nil

        func file(in folder: URL) -> URL { folder.appending(path: "\(id).mov") }
        func ticket(in folder: URL) -> URL { folder.appending(path: "\(id).json") }

        func record(duration: Double) -> PhotoRecord {
            var record = PhotoRecord(id: id, capturedAt: capturedAt, cameraID: cameraID, lookID: cameraID,
                                     flashFired: false, dateStampOn: false, originalFilename: "\(id).mov")
            record.duration = duration
            record.workshopData = workshopData
            record.arrivedAt = .now
            return record
        }

        static func read(_ url: URL) throws -> Recording {
            guard PhotoLibrary.hasOriginal(at: url) else { throw LibraryError.writeFailed }
            let ticket = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
            guard url.lastPathComponent == "\(ticket.id).json" else { throw LibraryError.writeFailed }
            return ticket
        }

        /// AVAssetWriter can leave a partial container if the process exits.
        /// Never trust a duration from a ticket or import a loose, unrelated file.
        func recovered(in folder: URL) async throws -> PhotoRecord {
            let url = file(in: folder)
            guard PhotoLibrary.hasOriginal(at: url) else { throw LibraryError.writeFailed }
            let asset = AVURLAsset(url: url)
            let (duration, playable) = try await asset.load(.duration, .isPlayable)
            guard playable, duration.isNumeric, duration.seconds > 0,
                  try await !asset.loadTracks(withMediaType: .video).isEmpty else { throw LibraryError.writeFailed }
            return record(duration: duration.seconds)
        }

        /// No movie header anywhere in a file nobody has written to for a day: it can
        /// never be opened. Judge the bytes themselves, never one failed attempt to
        /// play them, which can just mean the phone was busy or locked.
        func isDead(in folder: URL) -> Bool {
            let url = file(in: folder)
            guard capturedAt < Date.now.addingTimeInterval(-86_400), let size = PhotoLibrary.regularFileSize(at: url),
                  let handle = try? FileHandle(forReadingFrom: url) else { return false }
            defer { try? handle.close() }
            var offset: UInt64 = 0
            do {
                while offset + 8 <= UInt64(size) {
                    try handle.seek(toOffset: offset)
                    guard let head = try handle.read(upToCount: 16), head.count >= 8 else { return false }
                    let bytes = [UInt8](head)
                    if bytes[4..<8].elementsEqual("moov".utf8) { return false }
                    var length = bytes[0..<4].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
                    if length == 1 {
                        guard bytes.count == 16 else { return true }
                        length = bytes[8..<16].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
                    }
                    // Zero means "to the end of the file"; anything under eight is not a box.
                    guard length >= 8, length <= UInt64(size) - offset else { return true }
                    offset += length
                }
            } catch { return false }
            return true
        }
    }

    private var recordings: URL { directory.appending(path: "Recordings") }
    private var activeMovies: [URL: Recording] = [:]

    func reserveMovie(cameraID: String, capturedAt: Date, workshopData: Data? = nil) throws -> URL {
        try ensureIndexAvailable()
        var ticket = Recording(id: UUID(), capturedAt: capturedAt, cameraID: cameraID)
        if let workshopData {
            let revision = try RecipeRevision(workshopData)
            guard cameraID == "workshop." + revision.id else { throw LibraryError.writeFailed }
            ticket.workshopData = revision.data
        }
        try files.createDirectory(at: recordings, withIntermediateDirectories: true)
        try JSONEncoder().encode(ticket).write(to: ticket.ticket(in: recordings), options: .atomic)
        let url = ticket.file(in: recordings)
        activeMovies[url] = ticket
        return url
    }

    /// Only called for cancellation, an empty recording or an encoder failure.
    func abandonMovie(at url: URL) {
        guard let ticket = activeMovies.removeValue(forKey: url) else { return }
        if Self.regularFileSize(at: url) != nil { try? files.removeItem(at: url) }
        try? files.removeItem(at: ticket.ticket(in: recordings))
    }

    func hasStagedMovie(at url: URL) -> Bool {
        guard url.deletingLastPathComponent().standardizedFileURL.path == recordings.standardizedFileURL.path,
              let ticket = try? Recording.read(url.deletingPathExtension().appendingPathExtension("json")),
              ticket.file(in: recordings) == url else { return false }
        return Self.hasOriginal(at: url)
    }

    /// With no length to go by, it only lets go of the file, which is looked at again later and never thrown away here.
    func finishMovie(at url: URL, duration: Double) throws {
        guard let ticket = activeMovies.removeValue(forKey: url), duration.isFinite, duration > 0,
              Self.hasOriginal(at: url) else { throw LibraryError.writeFailed }
        try commitMovie(ticket.record(duration: duration), ticket: ticket)
    }

    private func commitMovie(_ record: PhotoRecord, ticket: Recording) throws {
        let source = ticket.file(in: recordings)
        _ = try storeCapture(record) { try files.moveItem(at: source, to: $0) }
        // From the move onward the ordinary Pending/index recovery owns the file.
        try? files.removeItem(at: ticket.ticket(in: recordings))
    }

    func recoverMovies() async {
        guard (try? ensureIndexAvailable()) != nil,
              let entries = try? files.contentsOfDirectory(at: recordings, includingPropertiesForKeys: nil) else { return }
        for marker in entries where marker.pathExtension == "json" {
            guard let ticket = try? Recording.read(marker) else { continue }
            let file = ticket.file(in: recordings)
            guard activeMovies[file] == nil else { continue }
            do {
                _ = try files.attributesOfItem(atPath: file.path)
            } catch CocoaError.fileReadNoSuchFile {
                // Interrupted setup or cleanup after a completed move.
                try? files.removeItem(at: marker)
                continue
            } catch { continue }
            guard let record = try? await ticket.recovered(in: recordings) else {
                if ticket.isDead(in: recordings) {
                    try? files.removeItem(at: file)
                    try? files.removeItem(at: marker)
                }
                continue
            }
            guard !records.contains(where: { $0.id == ticket.id }), Self.hasOriginal(at: file) else { continue }
            try? commitMovie(record, ticket: ticket)
        }
    }

    /// Import a movie already owned by a caller. On failure it stays with the caller.
    func add(movieAt source: URL, duration: Double, capturedAt: Date, cameraID: String) throws -> PhotoRecord {
        try ensureIndexAvailable()
        guard Self.hasOriginal(at: source), duration.isFinite, duration > 0 else { throw LibraryError.writeFailed }
        let record = Recording(id: UUID(), capturedAt: capturedAt, cameraID: cameraID).record(duration: duration)
        return try storeCapture(record) { url in try files.moveItem(at: source, to: url) }
    }

    private func pendingURL(_ id: UUID) -> URL {
        directory.appending(path: "Pending/\(id.uuidString).json")
    }

    #if !LOCKSCREEN
    /// Called on foreground, on the expiry timer, and before a snapshot. A
    /// committed journal is retried before examining either side of a move.
    /// One damaged entry is counted and left alone. It never hides the others.
    /// Without a date it goes by the phone's clock, once that can be believed.
    func binSnapshot(now given: Date? = nil) throws -> (prints: [DeletedPrint], changes: [DrawerChange], unreadable: Int) {
        try ensureIndexAvailable()
        let blocked = try Self.retryRemovals(in: directory)
        var unreadable = blocked.filter { files.fileExists(atPath: originals.appending(component: $0).path) }.count
        let urls: [URL]
        do { urls = try files.contentsOfDirectory(at: BinReceipt.folder(directory), includingPropertiesForKeys: nil) }
        catch CocoaError.fileReadNoSuchFile { return ([], [], unreadable) }
        var prints = [DeletedPrint]()
        var changes = [DrawerChange]()
        let now = given ?? .now
        let believed = given != nil || urls.isEmpty || trustsClock(now: now)
        let live = Set(records.map(\.id))
        for url in urls where url.pathExtension == "json" {
            guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent),
                  url.lastPathComponent == id.uuidString + ".json" else { continue }
            let found: BinReceipt?
            do { found = try BinReceipt.read(directory, id: id) } catch { unreadable += 1; continue }
            guard let receipt = found else { continue }
            let media = receipt.media(directory)
            var change = receipt.change
            // A recovery can commit the active index just before interruption.
            // An active record always wins over a stale deletion receipt.
            if live.contains(id), change.action != .recovered {
                change = change.changing(to: .recovered, at: now)
            } else if change.action == .deleted, believed, now >= change.expiry {
                change = change.purging
            }
            if change != receipt.change {
                try BinReceipt(change: change, record: nil).write(directory)
            }
            if change.action == .deleted {
                if let record = receipt.record, record.id == id, Self.ownsFilename(record), Self.hasOriginal(at: media) {
                    prints.append(DeletedPrint(record: record, change: change, url: media))
                } else { unreadable += 1 }
            } else if Self.regularFileSize(at: media) != nil {
                try files.removeItem(at: media)
            }
            changes.append(change)
        }
        return (prints.sorted { $0.change.time > $1.change.time }, changes.sorted { $0.asset < $1.asset }, unreadable)
    }

    /// Whether the date can be believed enough to throw a print away for good. It can't for a day
    /// after a leap forward, such as someone moving the date on for a game.
    func trustsClock(now: Date = .now, uptime: TimeInterval = BinClock.uptime) -> Bool {
        let url = directory.appending(path: "BinClock.json")
        var clock: BinClock
        do { clock = try JSONDecoder().decode(BinClock.self, from: Data(contentsOf: url)) }
        catch CocoaError.fileReadNoSuchFile { clock = BinClock(seen: now, uptime: uptime) }
        catch is DecodingError { clock = BinClock(seen: now, uptime: uptime, doubted: now) }
        catch { return false }
        let trusted = clock.trusts(now, uptime: uptime)
        try? JSONEncoder().encode(clock).write(to: url, options: .atomic)
        return trusted
    }

    private var lostFolder: URL { directory.appending(path: "RecentlyDeleted/Lost") }

    /// Prints deleted after their original had already gone. There are no bytes
    /// to name a deletion with, so the backup matches these against its own copies.
    func lostDeletions() throws -> [UUID: Date] {
        try ensureIndexAvailable()
        let urls: [URL]
        do { urls = try files.contentsOfDirectory(at: lostFolder, includingPropertiesForKeys: nil) }
        catch CocoaError.fileReadNoSuchFile { return [:] }
        let live = Set(records.map(\.id))
        var lost = [UUID: Date]()
        for url in urls {
            guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent),
                  let when = try? JSONDecoder().decode(Date.self, from: Data(contentsOf: url)) else { continue }
            // The deletion never finished, or the photo has since been restored.
            if live.contains(id) { try? files.removeItem(at: url) } else { lost[id] = when }
        }
        return lost
    }

    func recentlyDeleted(now: Date? = nil) throws -> [DeletedPrint] {
        try binSnapshot(now: now).prints
    }

    /// Use deletion generations so an old selection cannot purge a print that
    /// was recovered and deleted again while the sheet was open.
    func resolveDeleted(_ selected: [DrawerChange], permanently: Bool, now given: Date? = nil) async throws {
        let now = given ?? .now
        let pending = try recentlyDeleted(now: given).filter { selected.contains($0.change) }
        guard pending.count == selected.count else { throw LibraryError.writeFailed }
        defer { notifyListeners() }
        if permanently {
            for item in pending {
                // Another choice may have been made while an earlier item was being read.
                guard try BinReceipt.read(directory, id: item.id)?.change == item.change else { throw LibraryError.writeFailed }
                let receipt = BinReceipt(change: item.change.purging, record: nil)
                try receipt.write(directory)
                try files.removeItem(at: item.url)
            }
            return
        }
        // Put every file back first, each with its own recovery marker, then write the index once for
        // all of them. Writing it for each print made a large PUT BACK take minutes.
        var back = [DeletedPrint]()
        var failure: (any Error)?
        for item in pending {
            do {
                guard try await Self.hex(Self.digestAway(item.url)) == item.change.digest,
                      try BinReceipt.read(directory, id: item.id)?.change == item.change,
                      try await restoreMissing(item.record, from: item.url, recovering: true)
                else { throw LibraryError.writeFailed }
                back.append(item)
            } catch {
                failure = error
                break
            }
        }
        if !back.isEmpty { try? saveIndex(records) }
        let live = Set(records.map(\.id))
        for item in back where live.contains(item.id) {
            // It may have been deleted again meanwhile. That is the newer choice.
            guard try BinReceipt.read(directory, id: item.id)?.change == item.change else { continue }
            try BinReceipt(change: item.change.changing(to: .recovered, at: now), record: nil).write(directory)
        }
        if let failure { throw failure }
    }

    private static func hex(_ digest: Data) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Restoring a backup never makes a previously deleted item active.
    func restoreDeleted(_ record: PhotoRecord, change: DrawerChange, from source: URL) async throws -> Bool {
        try ensureIndexAvailable()
        let kept = BinReceipt.folder(directory).appending(component: change.asset)
        let earlier = files.fileExists(atPath: kept.path) ? try await Self.hex(Self.digestAway(kept)) : nil
        guard change.action == .deleted, change.valid, change.id == record.id, change.expiry > Date(),
              !records.contains(where: { $0.id == record.id }), try BinReceipt.read(directory, id: record.id) == nil
        else { return false }
        let receipt = BinReceipt(change: change, record: record.restored(filename: record.id.uuidString + "." + change.ext))
        try files.createDirectory(at: BinReceipt.folder(directory), withIntermediateDirectories: true)
        let target = receipt.media(directory)
        if files.fileExists(atPath: target.path) {
            guard earlier == change.digest else { throw LibraryError.writeFailed }
        } else {
            try files.moveItem(at: source, to: target)
        }
        try receipt.write(directory)
        notifyListeners()
        return true
    }

    /// What was last decided here about a deleted print, unless it was recovered.
    func deletion(of id: UUID) throws -> DrawerChange? {
        guard let change = try BinReceipt.read(directory, id: id)?.change, change.action != .recovered else { return nil }
        return change
    }

    /// Merge a verified file into a missing slot only. Never replace a local edit,
    /// reuse a path from the manifest, or export a restore as a new capture.
    /// A print still in the bin stays there. The caller decides about one deleted for good.
    /// `recovering` is one of a batch from the bin, whose caller writes the index once at the end.
    func restoreMissing(_ record: PhotoRecord, from source: URL, recovering: Bool = false, known: Bool = false) async throws -> Bool {
        try ensureIndexAvailable()
        if !recovering, try deletion(of: record.id)?.action == .deleted { return false }
        if let existing = records.first(where: { $0.id == record.id }) {
            let repaired = try await repair(existing, from: source, known: known)
            return try restoreDetails(record) || repaired
        }
        let name = record.id.uuidString + "." + source.pathExtension.lowercased()
        let url = originals.appending(component: name)
        guard !files.fileExists(atPath: url.path), Self.hasOriginal(at: source) else { throw LibraryError.writeFailed }
        let restored = record.restored(filename: name)
        _ = try storeCapture(restored, indexing: !recovering) { target in
            try files.moveItem(at: source, to: target)
        }
        return true
    }

    /// A drawer rebuilt without its index knows its originals but not their camera, edits or
    /// writing. Give those back. The caller has checked that the backup holds the same original.
    func restoreDetails(_ backup: PhotoRecord) throws -> Bool {
        try ensureIndexAvailable()
        guard let existing = records.first(where: { $0.id == backup.id }),
              Self.filling(existing, from: backup) != existing else { return false }
        try addFacts(backup.id) { $0 = Self.filling($0, from: backup) }
        return true
    }

    /// The backup's details under anything changed since the rebuild. A print that still
    /// knows its camera is returned as it is.
    static func filling(_ current: PhotoRecord, from backup: PhotoRecord) -> PhotoRecord {
        guard current.id == backup.id, current.cameraID == "unknown", backup.cameraID != "unknown" else { return current }
        var filled = backup.restored(filename: current.originalFilename, arrived: current.arrivedAt)
        var bare = current
        bare.lookID = "unknown"
        bare.edits = nil
        filled.applyEdits(current.edits, from: bare, choosing: current.lookID)
        if !current.dateStampOn { filled.dateStampOn = false }
        filled.caption = current.caption ?? backup.caption
        filled.captionHidden = current.captionHidden ?? backup.captionHidden
        if current.finish != nil || current.finishSeed != nil {
            filled.finish = current.finish
            filled.finishSeed = current.finishSeed
        }
        filled.starred = current.starred ?? backup.starred
        filled.tidyKept = current.tidyKept ?? backup.tidyKept
        filled.peopleCount = current.peopleCount ?? backup.peopleCount
        filled.editedAt = [current.editedAt, backup.editedAt].compactMap { $0 }.max()
        return filled
    }

    /// Put verified bytes back under a print whose own original is missing, empty
    /// or cut short. Its caption and edits stay. Different bytes are replaced only when
    /// `known`: this device recorded the backup's contents as this print's own original.
    private func repair(_ existing: PhotoRecord, from source: URL, known: Bool) async throws -> Bool {
        let url = originalURL(for: existing)
        guard Self.ownsFilename(existing), url.pathExtension.lowercased() == source.pathExtension.lowercased(),
              Self.hasOriginal(at: source) else { throw LibraryError.writeFailed }
        let present = files.fileExists(atPath: url.path)
        if present {
            guard let size = Self.regularFileSize(at: url) else { throw LibraryError.writeFailed }
            if size > 0 {
                let same = try await Task.detached(priority: .utility) {
                    if try Self.isPartialCopy(url, of: source) { return false }
                    if try Self.digest(url) == Self.digest(source) { return true }
                    guard known else { throw LibraryError.writeFailed }
                    return false
                }.value
                if same { return false }
            }
        }
        // It may have been deleted while the files were being compared.
        guard records.contains(where: { $0.id == existing.id }), !exporting.contains(existing.id),
              files.fileExists(atPath: url.path) == present else { throw LibraryError.writeFailed }
        try files.createDirectory(at: originals, withIntermediateDirectories: true)
        if present { _ = try files.replaceItemAt(url, withItemAt: source) }
        else { try files.moveItem(at: source, to: url) }
        notifyListeners()
        return true
    }
    #endif

    /// Write the small record first. A crash before the atomic write or move leaves no
    /// original to recover. Afterwards both the bytes and their settings are on disk.
    private func storeCapture(_ record: PhotoRecord, indexing: Bool = true, write: (URL) throws -> Void) throws -> PhotoRecord {
        let marker = pendingURL(record.id)
        do {
            try files.createDirectory(at: originals, withIntermediateDirectories: true)
            try files.createDirectory(at: marker.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(record).write(to: marker, options: .atomic)
            #if !LOCKSCREEN
            if personalDrawer, let consent = CopyChoice.consent {
                do { try PhotoCopies(in: directory).enqueue(record, consent: consent) }
                catch { UserDefaults.standard.set(true, forKey: "drawer.photos.queueError") }
            }
            #endif
            try write(originalURL(for: record))
        } catch {
            try? files.removeItem(at: marker)
            throw LibraryError.writeFailed
        }
        records.append(record)
        pending.insert(record.id)
        guard indexing else { return record }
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
            let earlier = current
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
            if current != earlier { current.markEdited() }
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
    func finishPendingSaves() async throws {
        try ensureIndexAvailable()
        await recoverMovies()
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

    /// Read the cutoff on the same actor as the index. A save can finish before
    /// the main thread displays this snapshot and must still count as new.
    func drawerSnapshot() throws -> (records: [PhotoRecord], asOf: Date) {
        let all = try checkedRecords()
        return (all, .now)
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
        try ensureIndexAvailable()
        guard let record = records.first(where: { $0.id == id }) else { throw LibraryError.writeFailed }
        guard exporting.insert(id).inserted else { throw LibraryError.exportInProgress }
        defer { exporting.remove(id) }
        return await perform(originalURL(for: record))
    }

    func delete(_ id: UUID) async throws {
        _ = try await delete([id])
    }

    func delete(_ ids: Set<UUID>) async throws -> Set<UUID> {
        try ensureIndexAvailable()
        let prints = await fingerprints(records.filter { ids.contains($0.id) })
        return try commitRemoval(records.filter { ids.contains($0.id) }, keeping: [], fingerprints: prints)
    }

    private struct Fingerprint: Sendable {
        let inode: UInt64
        let size: Int
        let digest: Data

        /// The digest, if that file is still the one it was read from.
        func matching(_ url: URL) -> Data? {
            guard let info = try? FileManager.default.attributesOfItem(atPath: url.path),
                  info[.systemFileNumber] as? UInt64 == inode, info[.size] as? Int == size else { return nil }
            return digest
        }
    }

    /// Read every original before the removal starts, so that shots can still be
    /// saved meanwhile. The removal itself then only moves files.
    private func fingerprints(_ removed: [PhotoRecord]) async -> [UUID: Fingerprint] {
        let files = removed.map { ($0.id, originalURL(for: $0)) }
        return await Task.detached(priority: .userInitiated) {
            var found = [UUID: Fingerprint]()
            for (id, url) in files {
                guard let info = try? FileManager.default.attributesOfItem(atPath: url.path),
                      info[.type] as? FileAttributeType == .typeRegular,
                      let inode = info[.systemFileNumber] as? UInt64, let size = info[.size] as? Int,
                      let digest = try? Self.digest(url) else { continue }
                found[id] = Fingerprint(inode: inode, size: size, digest: digest)
            }
            return found
        }.value
    }

    /// Only remove prints still eligible when the user confirms, even with an old suggestion.
    func resolveTidy(removing ids: Set<UUID>, keeping keepers: Set<UUID>) async throws -> Set<UUID> {
        try ensureIndexAvailable()
        let prints = await fingerprints(records.filter { ids.contains($0.id) && !keepers.contains($0.id) && $0.canTidy })
        let removed = records.filter { ids.contains($0.id) && !keepers.contains($0.id) && $0.canTidy }
        return try commitRemoval(removed, keeping: keepers, fingerprints: prints)
    }

    private func commitRemoval(_ removed: [PhotoRecord], keeping keepers: Set<UUID>,
                               fingerprints: [UUID: Fingerprint]) throws -> Set<UUID> {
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
                    try (fingerprints[record.id]?.matching(original) ?? Self.digest(original)).write(to: receipt, options: .atomic)
                }
            }
            try commitIndex(remaining, removing: removed, fingerprints: fingerprints)
        } catch {
            throw LibraryError.writeFailed
        }
        records = remaining
        for record in removed {
            try? files.removeItem(at: directory.appending(path: "Tidy/\(record.id.uuidString).json"))
        }
        notifyListeners()
        return removedIDs
    }

    func setStars(_ ids: Set<UUID>, to value: Bool) throws {
        try ensureIndexAvailable()
        var changed = records
        for index in changed.indices where ids.contains(changed[index].id) && changed[index].starred != value {
            changed[index].starred = value
            changed[index].markEdited()
        }
        guard changed != records else { return }
        try saveIndex(changed)
        records = changed
        notifyListeners()
    }

    /// Removing a row and unlinking its bytes cannot be one filesystem operation.
    /// Rename the prepared index over index.json as the commit point. While the
    /// prepared file still exists the deletion is uncommitted, even after a crash.
    private struct Removal: Codable {
        let id: UUID
        let filename: String
        let inode: UInt64
        #if !LOCKSCREEN
        let receipt: BinReceipt?
        #endif

        init?(_ record: PhotoRecord, url: URL, known: Fingerprint?) throws {
            guard PhotoLibrary.ownsFilename(record) else { throw LibraryError.writeFailed }
            let info: [FileAttributeKey: Any]
            do { info = try FileManager.default.attributesOfItem(atPath: url.path) }
            catch CocoaError.fileReadNoSuchFile { return nil }
            guard info[.type] as? FileAttributeType == .typeRegular,
                  let number = info[.systemFileNumber] as? UInt64 else { throw LibraryError.writeFailed }
            id = record.id
            filename = record.originalFilename
            inode = number
            #if !LOCKSCREEN
            // Only trust the earlier reading if this is still the same file.
            let digest = known.flatMap { $0.inode == number && $0.size == info[.size] as? Int ? $0.digest : nil }
            let change = DrawerChange(id: id, digest: PhotoLibrary.hex(try digest ?? PhotoLibrary.digest(url)),
                                      ext: url.pathExtension.lowercased(), date: .now, action: .deleted)
            guard change.valid else { throw LibraryError.writeFailed }
            receipt = BinReceipt(change: change, record: record)
            #endif
        }

        func clean(in directory: URL) throws {
            guard PhotoLibrary.ownsFilename(filename, id: id) else { throw LibraryError.writeFailed }
            let url = directory.appending(path: "Originals").appending(component: filename)
            let info: [FileAttributeKey: Any]
            do { info = try FileManager.default.attributesOfItem(atPath: url.path) }
            catch CocoaError.fileReadNoSuchFile { return }
            // A subsequent import may have installed a different file here.
            guard info[.type] as? FileAttributeType == .typeRegular,
                  info[.systemFileNumber] as? UInt64 == inode else { return }
            #if !LOCKSCREEN
            if let receipt {
                guard receipt.change.id == id, receipt.record?.id == id, receipt.record?.originalFilename == filename
                else { throw LibraryError.writeFailed }
                try receipt.write(directory)
                try FileManager.default.moveItem(at: url, to: receipt.media(directory))
                return
            }
            #endif
            // Legacy journals predate Recently Deleted.
            try FileManager.default.removeItem(at: url)
        }
    }

    private func commitIndex(_ remaining: [PhotoRecord], removing removed: [PhotoRecord],
                             fingerprints: [UUID: Fingerprint]) throws {
        let removals = try removed.compactMap { try Removal($0, url: originalURL(for: $0), known: fingerprints[$0.id]) }
        #if !LOCKSCREEN
        // A backup may still hold a print whose original is gone from here. Note the
        // deletion first; it only counts once the print has really left the index.
        for record in removed where !removals.contains(where: { $0.id == record.id }) {
            try files.createDirectory(at: lostFolder, withIntermediateDirectories: true)
            try JSONEncoder().encode(Date.now).write(to: lostFolder.appending(component: record.id.uuidString + ".json"), options: .atomic)
        }
        #endif
        guard !removals.isEmpty else { return try saveIndex(remaining) }
        let folder = directory.appending(path: "Removals")
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let key = UUID().uuidString
        let staged = folder.appending(path: key + ".index")
        let journal = folder.appending(path: key + ".json")
        try JSONEncoder().encode(remaining).write(to: staged, options: .atomic)
        do {
            try JSONEncoder().encode(removals).write(to: journal, options: .atomic)
            guard rename(staged.path, indexURL.path) == 0 else { throw LibraryError.writeFailed }
        } catch {
            // Never leave a journal looking committed if its rename failed.
            Self.discardPreparation(staged, journal)
            throw error
        }
        clearPending()
        Self.clean(removals, in: directory, journal: journal)
    }

    private static func discardPreparation(_ staged: URL, _ journal: URL) {
        do { try FileManager.default.removeItem(at: journal) }
        catch CocoaError.fileNoSuchFile {}
        catch { return }
        try? FileManager.default.removeItem(at: staged)
    }

    private static func clean(_ removals: [Removal], in directory: URL, journal: URL) {
        var complete = true
        for removal in removals {
            do { try removal.clean(in: directory) } catch { complete = false }
        }
        if complete { try? FileManager.default.removeItem(at: journal) }
    }

    /// Even if cleanup is still blocked, exclude committed deletions from
    /// index repair. An unrelated original without an index remains recoverable.
    private static func retryRemovals(in directory: URL) throws -> Set<String> {
        let folder = directory.appending(path: "Removals")
        let entries: [URL]
        do { entries = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) }
        catch CocoaError.fileReadNoSuchFile { return [] }
        let names = Set(entries.map(\.lastPathComponent))
        var deleted = Set<String>()
        for entry in entries {
            let key = entry.deletingPathExtension().lastPathComponent
            guard UUID(uuidString: key)?.uuidString == key, regularFileSize(at: entry) != nil else { continue }
            if entry.pathExtension == "index" {
                discardPreparation(entry, folder.appending(path: key + ".json"))
            } else if entry.pathExtension == "json", !names.contains(key + ".index") {
                let data = try Data(contentsOf: entry)
                guard let removals = try? JSONDecoder().decode([Removal].self, from: data) else {
                    // The index was already replaced, so the drawer itself is intact.
                    // Set the damaged log aside instead of refusing to open anything.
                    try? FileManager.default.moveItem(at: entry, to: entry.appendingPathExtension("damaged"))
                    continue
                }
                for removal in removals where ownsFilename(removal.filename, id: removal.id) {
                    deleted.insert(removal.filename)
                }
                clean(removals, in: directory, journal: entry)
            }
        }
        return deleted
    }

    private func saveIndex(_ records: [PhotoRecord]) throws {
        try JSONEncoder().encode(records).write(to: indexURL, options: .atomic)
        clearPending()
    }

    private func clearPending() {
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
        ownsFilename(record.originalFilename, id: record.id)
    }

    private static func ownsFilename(_ name: String, id: UUID) -> Bool {
        guard !name.isEmpty, !name.hasPrefix("."), !name.contains("/"), !name.contains("\0") else { return false }
        // Older imports can have a plain filename. UUID filenames always belong to that ID.
        guard let owner = UUID(uuidString: (name as NSString).deletingPathExtension) else { return true }
        return owner == id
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
        let filenameID: UUID?

        private enum CodingKeys: String, CodingKey { case id, originalFilename }

        init(from decoder: Decoder) throws {
            record = (try? PhotoRecord(from: decoder)).flatMap { PhotoLibrary.ownsFilename($0) ? $0 : nil }
            if let record { id = record.id; filenameID = nil; return }
            let row = try? decoder.container(keyedBy: CodingKeys.self)
            if let filename = try? row?.decode(String.self, forKey: .originalFilename) {
                filenameID = UUID(uuidString: (filename as NSString).deletingPathExtension)
            } else {
                filenameID = nil
            }
            id = (try? row?.decode(UUID.self, forKey: .id)) ?? filenameID
        }
    }

    private static func load(from directory: URL) throws -> (records: [PhotoRecord], pending: Set<UUID>) {
        let deleted = try retryRemovals(in: directory)
        let (records, committed) = try loadIndex(from: directory, excluding: deleted)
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

    private static func loadIndex(from directory: URL, excluding deleted: Set<String>) throws -> (records: [PhotoRecord], committed: Set<UUID>) {
        let data: Data
        do {
            data = try Data(contentsOf: directory.appending(path: "index.json"))
        } catch CocoaError.fileReadNoSuchFile {
            return (try recoverOriginals(in: directory, excluding: deleted), [])
        }
        guard let entries = try? JSONDecoder().decode([RecoverableEntry].self, from: data) else {
            return (try recoverOriginals(in: directory, excluding: deleted), [])
        }
        var ids = Set<UUID>(), names = Set<String>()
        var healthy: [UUID: PhotoRecord] = [:]
        for entry in entries {
            guard let record = entry.record, healthy[record.id] == nil,
                  names.insert(record.originalFilename.lowercased()).inserted else { continue }
            healthy[record.id] = record
        }
        let committed = Set(healthy.keys)
        let originals = healthy.count < entries.count ? try recoverOriginals(in: directory, excluding: deleted) : []
        for original in originals where healthy[original.id] == nil { healthy[original.id] = original }
        // Preserve save order, preferring a complete row over a damaged duplicate.
        var recovered = entries.compactMap { entry -> PhotoRecord? in
            guard let id = entry.id, ids.insert(id).inserted else { return nil }
            return healthy[id]
        }
        if !originals.isEmpty {
            // Either side of a UUID/filename mismatch may be damaged. Only recover
            // original bytes under their own identity, never the conflicting edits.
            let unidentifiable = entries.contains { $0.id == nil }
            let named = Set(entries.compactMap(\.filenameID))
            recovered += originals.filter { !ids.contains($0.id) && (unidentifiable || named.contains($0.id)) }
        }
        return (recovered, committed)
    }

    private static func recoverOriginals(in directory: URL, excluding deleted: Set<String> = []) throws -> [PhotoRecord] {
        let originals = directory.appending(path: "Originals")
        let found: [URL]
        do {
            found = try FileManager.default.contentsOfDirectory(at: originals, includingPropertiesForKeys: [.creationDateKey])
        } catch CocoaError.fileReadNoSuchFile {
            return []
        }
        var seen = Set<UUID>()
        return try found.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { url in
            guard !deleted.contains(url.lastPathComponent), let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent) else { return nil }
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
