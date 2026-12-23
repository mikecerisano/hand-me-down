import CryptoKit
import Foundation

/// An append-only set of originals and dated indexes in iCloud or a
/// user-selected Files folder. A completed write here is not a receipt from iCloud's servers.
actor DrawerArchive {
    struct Snapshot: Codable, Sendable, Equatable {
        let version: Int
        let created: Date
        var items: [Item]
        var trash: [Item]?
        var changes: [DrawerChange]?
        /// The kind of device that wrote it. Only for telling dates apart.
        var device: String?
        /// Prints this phone couldn't read during the pass. Never stored in the index.
        var unreadable = 0
        private enum CodingKeys: String, CodingKey { case version, created, items, trash, changes, device }
    }

    struct Item: Codable, Sendable, Equatable {
        let record: PhotoRecord
        let digest: String
        let bytes: Int
        var name: String {
            let ext = (record.originalFilename as NSString).pathExtension.lowercased()
            return "\(record.id.uuidString)-\(digest).\(ext)"
        }
    }

    enum Failure: Error, Equatable {
        case damaged, expired, empty, inaccessible
        /// Everything available was restored. These items weren't.
        case incomplete(restored: Int, missing: Int)
        /// The same, but some older backups hadn't come down from iCloud, so there may be more.
        case unread(restored: Int, missing: Int)
        /// The same, but one of several backups was damaged. The others may not hold everything it did.
        case skipped(restored: Int, missing: Int)
        /// This device ran out of space. Trying again only helps once there is some.
        case full(restored: Int)
    }

    /// How far a restore has got.
    struct Step: Sendable, Equatable {
        let done: Int
        let total: Int
    }

    /// What one dated backup holds.
    struct Summary: Sendable, Equatable {
        let device: String?
        let mine: Bool
        let photos: Int
        let videos: Int
        /// When it was really made. The name can say later, because names only ever go up.
        var created: Date? = nil

        var label: String {
            var counts = [String]()
            if photos > 0 || videos == 0 { counts.append("\(photos) \(photos == 1 ? "photo" : "photos")") }
            if videos > 0 { counts.append("\(videos) \(videos == 1 ? "video" : "videos")") }
            let holds = counts.joined(separator: ", ")
            guard let device else { return holds }
            return (mine ? "This \(device)" : device) + " · " + holds
        }
    }

    let device: String?
    private let room: @Sendable () -> Int?
    init(device: String? = nil, room: @escaping @Sendable () -> Int? = { DrawerArchive.freeRoom() }) {
        self.device = device
        self.room = room
    }

    /// Bytes free here, counting what the system would clear to make way. Nil if it won't say.
    static func freeRoom() -> Int? {
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]
        guard let values = try? URL.applicationSupportDirectory.resourceValues(forKeys: keys) else { return nil }
        if let bytes = values.volumeAvailableCapacityForImportantUsage, bytes > 0 { return Int(bytes) }
        return values.volumeAvailableCapacity
    }

    /// The system needs a little to spare as well.
    private func lacksRoom(for bytes: Int) -> Bool {
        room().map { $0 < bytes + 20_000_000 } ?? false
    }

    let files = FileManager.default
    /// The last pass couldn't back up the cameras. The prints went ahead without them.
    private(set) var camerasMissed = false
    /// How many pictures each built-in camera took, going by the backups the last restore read and
    /// counting only prints that are here now. A print that comes back no longer says whether a camera
    /// took it or it was brought in from Photos.
    private(set) var picturesTaken = [String: Int]()
    private struct Stamp: Codable, Equatable {
        let modified: Date
        let inode: UInt64
        let size: Int
        init(_ url: URL) throws {
            let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
            guard attrs[.type] as? FileAttributeType == .typeRegular,
                  let modified = attrs[.modificationDate] as? Date,
                  let inode = attrs[.systemFileNumber] as? UInt64, let size = attrs[.size] as? Int,
                  size > 0 else { throw Failure.damaged }
            self.modified = modified
            self.inode = inode
            self.size = size
        }
    }

    private struct Receipt: Codable {
        let source: Stamp
        let destination: Stamp
        let digest: String
    }
    private struct Cache: Codable {
        var receipts = [UUID: Receipt]()
        var index: String?
        var fingerprint: String?
        var indexStamp: Stamp?
        var created: Date?
        /// Indexes this device wrote. Another device's are never thinned out or rewritten.
        var written: [String]?
        /// When those were really made, for any named later than that to keep them in order.
        var dates: [String: Date]?
        /// Purges already removed from those older indexes.
        var scrubbed: Set<String>?
    }
    private var cache = Cache()
    private var currentFolder: URL?
    private var swept: URL?
    private let maxIndex = 64 * 1024 * 1024

    func connect(_ folder: URL) throws -> Data {
        guard folder.startAccessingSecurityScopedResource() else { throw Failure.inaccessible }
        defer { folder.stopAccessingSecurityScopedResource() }
        try checkFolder(folder)
        return try folder.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    private func resolve(_ bookmark: Data) throws -> URL {
        var stale = false
        let url = try URL(resolvingBookmarkData: bookmark, options: .withoutUI, relativeTo: nil, bookmarkDataIsStale: &stale)
        guard !stale, url.startAccessingSecurityScopedResource() else { throw Failure.expired }
        return url
    }

    func checkFolder(_ url: URL) throws {
        guard url.isFileURL, try files.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType == .typeDirectory
        else { throw Failure.inaccessible }
    }

    func size(_ url: URL) throws -> Int {
        let attributes = try files.attributesOfItem(atPath: url.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              let value = attributes[.size] as? Int, value > 0 else { throw Failure.damaged }
        return value
    }

    private func hash(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var digest = SHA256()
        while let block = try handle.read(upToCount: 512 * 1024), !block.isEmpty {
            try Task.checkCancellation()
            digest.update(data: block)
        }
        return digest.finalize().map { String(format: "%02x", $0) }.joined()
    }

    func read<T>(_ url: URL, _ operation: (URL) throws -> T) throws -> T {
        var error: NSError?
        var result: Result<T, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &error) { path in
            result = Result { try operation(path) }
        }
        if let error { throw error }
        guard let result else { throw Failure.inaccessible }
        return try result.get()
    }

    func write(_ url: URL, _ operation: (URL) throws -> Void) throws {
        var error: NSError?
        var result: Result<Void, Error>?
        NSFileCoordinator().coordinate(writingItemAt: url, options: [], error: &error) { path in
            result = Result { try operation(path) }
        }
        if let error { throw error }
        guard let result else { throw Failure.inaccessible }
        try result.get()
    }

    func save(library: PhotoLibrary, bookmark: Data, name: String, verify: Bool,
              cameras: CameraBackup? = nil) async throws -> Snapshot {
        let parent = try resolve(bookmark)
        defer { parent.stopAccessingSecurityScopedResource() }
        guard name.hasPrefix("HandMeDown-"), UUID(uuidString: String(name.dropFirst("HandMeDown-".count))) != nil
        else { throw Failure.damaged }
        let folder = parent.appending(component: name, directoryHint: .isDirectory)
        try write(folder) { path in
            if !files.fileExists(atPath: path.path) { try files.createDirectory(at: path, withIntermediateDirectories: false) }
            try checkFolder(path)
        }
        _ = try keepCameras(cameras, in: folder)
        return try await save(library: library, in: folder, verify: verify)
    }

    /// Trouble with a camera must never hold up the prints, only losing the account or the folder.
    private func keepCameras(_ cameras: CameraBackup?, in folder: URL, check: () throws -> Void = {}) throws -> String? {
        camerasMissed = false
        guard let cameras else { return nil }
        do { return try saveCameras(cameras, in: folder, check: check) }
        catch {
            try check()
            try Task.checkCancellation()
            try checkFolder(folder)
            camerasMissed = true
            return nil
        }
    }

    func cloudVersions(_ account: DrawerCloud) throws -> [String] {
        let folder = try account.folder()
        guard files.fileExists(atPath: folder.path) else { return [] }
        try checkFolder(folder)
        loadCache(folder)
        let entries = try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.nameKey])
        try account.check()
        return entries.compactMap { entry -> String? in
            let name = (try? entry.resourceValues(forKeys: [.nameKey]).name) ?? entry.lastPathComponent
            return Self.indexName(name)
        }.sorted(by: >)
    }

    /// Whether any of these came from another device, or from before the app was reinstalled.
    func includesOthers(_ names: [String]) -> Bool {
        !Set(names).isSubset(of: cache.written ?? [])
    }

    static func indexName(_ name: String) -> String? {
        // A non-local iCloud file can appear as .<filename>.icloud.
        let candidate = name.hasPrefix(".") && name.hasSuffix(".icloud")
            ? String(name.dropFirst().dropLast(7)) : name
        return isIndex(candidate) ? candidate : nil
    }

    /// Copies already in the backup, by print. Used when the original here can't be read.
    private func copies(in folder: URL) throws -> [UUID: [String]] {
        var found = [UUID: [String]]()
        for entry in try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.nameKey]) {
            let name = (try? entry.resourceValues(forKeys: [.nameKey]).name) ?? entry.lastPathComponent
            guard let id = UUID(uuidString: String(name.prefix(36))),
                  DrawerChange(asset: name, date: .now, action: .deleted)?.asset == name else { continue }
            found[id, default: []].append(name)
        }
        return found
    }

    /// Tiny, immutable change markers apply even to older snapshots. No media
    /// or caption is in a marker. Unknown files never become removal targets.
    private func history(in folder: URL, including changes: [DrawerChange]) throws -> [String: DrawerChange] {
        var latest = [String: DrawerChange]()
        func include(_ change: DrawerChange) {
            if let old = latest[change.asset],
               old.time > change.time || (old.time == change.time && (old.action == .recovered || change.action != .recovered)) { return }
            latest[change.asset] = change
        }
        for change in changes {
            guard change.valid else { throw Failure.damaged }
            include(change)
        }
        for entry in try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.nameKey]) {
            let name = (try? entry.resourceValues(forKeys: [.nameKey]).name) ?? entry.lastPathComponent
            let candidate = name.hasPrefix(".") && name.hasSuffix(".icloud") ? String(name.dropFirst().dropLast(7)) : name
            if let change = DrawerChange(marker: candidate) { include(change) }
        }
        return latest
    }

    /// Only local, committed purge decisions may remove bytes. A remote
    /// recovery supersedes an older deletion. Never sweep unlisted originals.
    func retire(_ purges: [DrawerChange], in folder: URL, check: () throws -> Void = {}) throws {
        guard !purges.isEmpty else { return }
        try checkFolder(folder)
        let latest = try history(in: folder, including: [])
        for change in purges where change.valid && change.action == .purged && latest[change.asset] == change {
            try check()
            let url = folder.appending(component: change.asset)
            guard files.fileExists(atPath: url.path) || files.fileExists(atPath: folder.appending(component: "." + change.asset + ".icloud").path) else { continue }
            var error: NSError?
            var failure: Error?
            NSFileCoordinator().coordinate(writingItemAt: url, options: .forDeleting, error: &error) { path in
                do {
                    try check()
                    guard path.lastPathComponent == change.asset,
                          try files.attributesOfItem(atPath: path.path)[.type] as? FileAttributeType == .typeRegular
                    else { throw Failure.damaged }
                    try files.removeItem(at: path)
                } catch { failure = error }
            }
            if let error { throw error }
            if let failure { throw failure }
        }
    }

    func stage(_ account: DrawerCloud, library: PhotoLibrary, verify: Bool,
               cameras: CameraBackup? = nil) async throws -> DrawerCloud.Upload {
        let folder = try account.folder()
        try write(folder) { path in
            try account.check()
            if !files.fileExists(atPath: path.path) { try files.createDirectory(at: path, withIntermediateDirectories: false) }
            try checkFolder(path)
        }
        let kept = try keepCameras(cameras, in: folder, check: account.check)
        let snapshot: Snapshot
        do {
            snapshot = try await save(library: library, in: folder, verify: verify, trackingChanges: true, check: account.check)
        } catch Failure.empty {
            // Somebody can build a camera before taking a picture.
            guard !camerasMissed else { throw Failure.inaccessible }
            guard let kept else { throw Failure.empty }
            return DrawerCloud.Upload(created: .now, index: kept, originals: [])
        }
        guard let index = cache.index else { throw Failure.damaged }
        return DrawerCloud.Upload(created: snapshot.created, index: index, unreadable: snapshot.unreadable,
                                  originals: snapshot.items.map(\.name),
                                  extra: (snapshot.trash ?? []).map(\.name) + (snapshot.changes ?? []).map(\.marker)
                                      + (kept.map { [$0] } ?? []),
                                  purges: (snapshot.changes ?? []).filter { $0.action == .purged })
    }

    func progress(_ upload: DrawerCloud.Upload, account: DrawerCloud) throws -> (DrawerCloud.Upload, DrawerCloud.Progress) {
        var next = upload
        let folder = try account.folder()
        let progress = try account.poll(&next, in: folder)
        if progress.complete {
            try retire(upload.purges, in: folder, check: account.check)
            // Tidying old indexes can wait. The backup itself is complete.
            try? thin(folder, purges: upload.purges, check: account.check)
            if let cameras = ([upload.index] + upload.extra).first(where: { CameraFile($0) != nil }) {
                try? thinCameras(keeping: cameras, in: folder, check: account.check)
            }
        }
        return (next, progress)
    }

    /// Every edit writes a new index. Once the newest is safely in iCloud, keep the
    /// last ten this device wrote and one for each of the last thirty days it backed up,
    /// and take permanently deleted prints, with their captions and places, out of the ones that remain.
    func thin(_ folder: URL, purges: [DrawerChange] = [], check: () throws -> Void = {}) throws {
        guard currentFolder == folder, let newest = cache.index else { return }
        var days = Set<Int>(), kept = [String](), dropped = [String]()
        for (place, name) in Set(cache.written ?? []).filter(Self.isIndex).sorted(by: >).enumerated() {
            let time = Int(name.split(separator: "-")[1]) ?? 0
            let made = cache.dates?[name].map { Int($0.timeIntervalSince1970) } ?? time
            // Counted, not measured from now: a clock set ahead for an hour would make every day look old.
            let firstThatDay = days.insert(made / 86_400).inserted
            if name == newest || place < 10 || (days.count <= 30 && firstThatDay) { kept.append(name) } else { dropped.append(name) }
        }
        for name in dropped {
            try check()
            let url = folder.appending(component: name)
            guard files.fileExists(atPath: url.path) else { continue }
            try delete(url, check: check)
        }
        var emptied = Set<String>()
        let latest = try history(in: folder, including: [])
        let fresh = purges.filter { latest[$0.asset] == $0 && cache.scrubbed?.contains($0.marker) != true }
        if !fresh.isEmpty {
            let gone = Set(fresh.map(\.asset))
            for name in kept where name != newest {
                try check()
                let url = folder.appending(component: name)
                guard files.fileExists(atPath: url.path) else { continue }
                var old = try read(url) { try JSONDecoder().decode(Snapshot.self, from: Data(contentsOf: $0)) }
                let before = old
                old.items.removeAll { gone.contains($0.name) }
                old.trash?.removeAll { gone.contains($0.name) }
                guard old != before else { continue }
                if old.items.isEmpty && old.trash?.isEmpty != false {
                    try delete(url, check: check)
                    emptied.insert(name)
                } else {
                    let encoder = JSONEncoder()
                    encoder.outputFormatting = [.sortedKeys]
                    let data = try encoder.encode(old)
                    try write(url) { path in try check(); try data.write(to: path, options: .atomic) }
                }
            }
            cache.scrubbed = (cache.scrubbed ?? []).union(fresh.map(\.marker))
        }
        guard !dropped.isEmpty || !fresh.isEmpty else { return }
        let left = kept.filter { !emptied.contains($0) }
        cache.written = left
        cache.dates = cache.dates?.filter { left.contains($0.key) }
        try? JSONEncoder().encode(cache).write(to: Self.cacheFile(folder), options: .atomic)
    }

    func delete(_ url: URL, check: () throws -> Void) throws {
        var error: NSError?
        var failure: Error?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forDeleting, error: &error) { path in
            do { try check(); try files.removeItem(at: path) } catch { failure = error }
        }
        if let error { throw error }
        if let failure { throw failure }
    }

    /// An app closed in the middle of a copy leaves it behind, hidden and as large as the original.
    /// Only our own exact names go, and only once nothing can still be writing them.
    func sweepPartials(in folder: URL, now: Date = .now, check: () throws -> Void = {}) throws {
        let keys: Set<URLResourceKey> = [.attributeModificationDateKey, .isRegularFileKey]
        for entry in try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys)) {
            let name = entry.lastPathComponent
            // A copy keeps its original's dates, so go by when the file itself was last touched.
            guard name.hasPrefix("."), name.hasSuffix(".partial"),
                  UUID(uuidString: String(name.dropFirst().dropLast(8))) != nil,
                  let values = try? entry.resourceValues(forKeys: keys), values.isRegularFile == true,
                  let touched = values.attributeModificationDate, touched < now.addingTimeInterval(-86_400) else { continue }
            try check()
            try? delete(entry, check: check)
        }
    }

    private func loadCache(_ folder: URL) {
        guard currentFolder != folder else { return }
        cache = (try? JSONDecoder().decode(Cache.self, from: Data(contentsOf: Self.cacheFile(folder)))) ?? Cache()
        currentFolder = folder
    }

    /// Whether this device wrote it. Only looks, because a backup to another folder may be using the cache.
    private func wrote(_ index: String, in folder: URL) -> Bool {
        if currentFolder?.path == folder.path { return cache.written?.contains(index) == true }
        let kept = try? JSONDecoder().decode(Cache.self, from: Data(contentsOf: Self.cacheFile(folder)))
        return kept?.written?.contains(index) == true
    }

    static func cacheFile(_ folder: URL) -> URL {
        URL.cachesDirectory.appending(component: "drawer-" +
            SHA256.hash(data: Data(folder.path.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined() + ".json")
    }

    /// With no index chosen, everything every device has backed up here.
    func restoreCloud(_ account: DrawerCloud, index: String?, library: PhotoLibrary,
                      progress: (@Sendable (Step) async -> Void)? = nil) async throws -> Int {
        let indexes = if let index { [index] } else { try cloudVersions(account) }
        return try await restore(from: account.folder(), indexes: indexes, library: library, trackingChanges: true,
                                 delivery: account.delivery, progress: progress)
    }

    func cameraOwners(_ account: DrawerCloud) throws -> Set<UUID> { try cameraOwners(in: account.folder()) }

    func hasCameras(_ bookmark: Data) throws -> Bool {
        let folder = try resolve(bookmark)
        defer { folder.stopAccessingSecurityScopedResource() }
        return try !cameraFiles(in: folder).isEmpty
    }

    func restoreCameras(_ account: DrawerCloud, index: String?, to shelf: CameraShelf, own: UUID?) async throws -> BagRestore {
        try await restoreCameras(from: account.folder(), index: index, to: shelf, own: own, delivery: account.delivery)
    }

    func restoreCameras(_ bookmark: Data, index: String?, to shelf: CameraShelf, own: UUID?) async throws -> BagRestore {
        let folder = try resolve(bookmark)
        defer { folder.stopAccessingSecurityScopedResource() }
        return try await restoreCameras(from: folder, index: index, to: shelf, own: own)
    }

    func summary(_ account: DrawerCloud, index: String) async throws -> Summary {
        try await summary(of: index, in: account.folder(), trackingChanges: true, delivery: account.delivery)
    }

    func summary(_ bookmark: Data, index: String) async throws -> Summary {
        let folder = try resolve(bookmark)
        defer { folder.stopAccessingSecurityScopedResource() }
        return try await summary(of: index, in: folder)
    }

    func summary(of index: String, in folder: URL, trackingChanges: Bool = false,
                 delivery: DrawerDelivery? = nil) async throws -> Summary {
        guard let listing = try await listings([index], in: folder, trackingChanges: trackingChanges, delivery: delivery).found.first
        else { throw Failure.empty }
        let items = listing.items.compactMap(\.item)
        let videos = items.count { $0.record.isVideo }
        return Summary(device: listing.device?.text, mine: wrote(index, in: folder),
                       photos: items.count - videos, videos: videos, created: listing.created?.date)
    }

    func save(library: PhotoLibrary, in folder: URL, verify: Bool,
              trackingChanges: Bool = false, check: @Sendable () throws -> Void = {}) async throws -> Snapshot {
        try check()
        try checkFolder(folder)
        // Receipts are a performance hint only. They live in our private cache,
        // never in the folder someone else can edit. Manual verification rehashes.
        let cacheFile = Self.cacheFile(folder)
        loadCache(folder)
        if swept != folder {
            try sweepPartials(in: folder, check: check)
            swept = folder
        }
        let began = Date()
        let records = try await library.checkedRecords()
        var bin: (prints: [DeletedPrint], changes: [DrawerChange], unreadable: Int)
        if trackingChanges { bin = try await library.binSnapshot() }
        else { bin = ([], [], 0) }
        let existing = try copies(in: folder)
        if trackingChanges {
            // Deleted here after the original was already gone: name the backup's own copies.
            let lost = try await library.lostDeletions()
            let believed = await library.trustsClock()
            for (id, when) in lost {
                for name in existing[id] ?? [] {
                    guard let change = DrawerChange(asset: name, date: when, action: .deleted) else { continue }
                    // It may have been deleted and recovered before this. The newer decision counts.
                    if let earlier = bin.changes.first(where: { $0.asset == name }), earlier.time >= change.time { continue }
                    bin.changes.removeAll { $0.asset == name }
                    bin.changes.append(believed && change.expiry <= Date() ? change.purging : change)
                }
            }
        }
        guard !records.isEmpty || !bin.changes.isEmpty else { throw Failure.empty }
        let deleted = Dictionary(uniqueKeysWithValues: bin.prints.map { ($0.id, $0) })
        guard records.allSatisfy({ deleted[$0.id] == nil }) else { throw Failure.damaged }
        var items = [Item]()
        var trash = [Item]()
        var unreadable = bin.unreadable
        for record in records + bin.prints.map(\.record) {
            try check()
            try Task.checkCancellation()
            let source: URL
            if let prior = deleted[record.id] { source = prior.url }
            else { source = await library.originalURL(for: record) }
            let cached = cache.receipts[record.id]
            let stamp: Stamp, item: Item, reusable: Bool
            do {
                stamp = try Stamp(source)
                reusable = !verify && cached?.source == stamp
                item = Item(record: record, digest: try (reusable ? cached?.digest : nil) ?? hash(source), bytes: stamp.size)
                try Self.validate(item)
                if let prior = deleted[record.id], prior.change.asset != item.name { throw Failure.damaged }
                // Originals never change. Different bytes under the same name mean this one is damaged.
                if let cached, cached.digest != item.digest { throw Failure.damaged }
            } catch is CancellationError { throw CancellationError() }
            catch {
                // One unreadable print must not stop the rest. If the backup already
                // has it, keep it listed so that a restore can bring it back.
                unreadable += 1
                let names = existing[record.id] ?? []
                let name = names.first { name in cached.map { name.contains($0.digest) } ?? false } ?? (names.count == 1 ? names[0] : nil)
                if let name, let copy = DrawerChange(asset: name, date: .now, action: .deleted),
                   let bytes = try? size(folder.appending(component: name)) {
                    let earlier = Item(record: record.restored(filename: record.id.uuidString + "." + copy.ext, arrived: record.arrivedAt),
                                       digest: copy.digest, bytes: bytes)
                    if (try? Self.validate(earlier)) != nil, earlier.name == name,
                       deleted[record.id].map({ $0.change.asset == name }) ?? true {
                        if deleted[record.id] != nil { trash.append(earlier) } else { items.append(earlier) }
                    }
                }
                continue
            }
            let bytes = item.bytes, digest = item.digest
            let target = folder.appending(component: item.name)
            var sound = reusable && (try? Stamp(target)) == cached?.destination
            if !sound, (try? size(target)) == bytes {
                do { sound = try read(target) { try hash($0) } == digest }
                catch is CancellationError { throw CancellationError() }
                catch {
                    // A copy is there but can't be opened just now, perhaps because it is
                    // offline. Leave it alone, say so, and carry on with the rest.
                    unreadable += 1
                    if deleted[record.id] != nil { trash.append(item) } else { items.append(item) }
                    continue
                }
            }
            do {
                if !sound {
                    try write(target) { path in
                        try check()
                        // Only a missing copy, or one just proven wrong, gets here.
                        let temp = folder.appending(component: ".\(UUID()).partial")
                        defer { try? files.removeItem(at: temp) }
                        try files.copyItem(at: source, to: temp)
                        guard try size(temp) == bytes, try hash(temp) == digest else { throw Failure.damaged }
                        try check()
                        if files.fileExists(atPath: path.path) { _ = try files.replaceItemAt(path, withItemAt: temp) }
                        else { try files.moveItem(at: temp, to: path) }
                    }
                }
                cache.receipts[record.id] = Receipt(source: stamp, destination: try Stamp(target), digest: digest)
            } catch is CancellationError { throw CancellationError() }
            catch {
                // Losing the folder, the account or the space stops every copy, so say so.
                // Anything else is this print's own trouble. It is tried again next time.
                try check()
                try checkFolder(folder)
                if (error as? CocoaError)?.code == .fileWriteOutOfSpace { throw error }
                unreadable += 1
                continue
            }
            if deleted[record.id] != nil { trash.append(item) }
            else { items.append(item) }
        }
        try Task.checkCancellation()
        var known = [String: DrawerChange]()
        if trackingChanges {
            // Another device may have deleted a print that is still in this drawer.
            // Say so with a newer change, or a restore would skip a photo we just
            // reported as backed up, and that device could remove the shared copy.
            // Date the claim from when the drawer was read, and drop anything deleted since:
            // a deletion made during this pass is the person's newer decision.
            let live = Set(try await library.checkedRecords().map(\.id))
            known = try history(in: folder, including: [])
            let latest = try history(in: folder, including: bin.changes)
            for item in items {
                guard live.contains(item.record.id), let last = latest[item.name] else { continue }
                bin.changes.removeAll { $0.asset == item.name }
                bin.changes.append(last.action == .recovered ? last : last.changing(to: .recovered, at: began))
            }
            bin.changes.sort { $0.asset < $1.asset }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        for change in bin.changes where known[change.asset] != change {
            try check()
            let marker = folder.appending(component: change.marker)
            if !files.fileExists(atPath: marker.path) {
                try write(marker) { url in
                    try check()
                    try encoder.encode(change).write(to: url, options: .atomic)
                }
            }
        }
        // An index listing nothing can't be restored from, so never present one as a backup.
        guard !items.isEmpty || !bin.changes.isEmpty else { throw Failure.damaged }
        let version = bin.changes.isEmpty ? 1 : 2
        var snapshot = Snapshot(version: version, created: Date(), items: items,
                                trash: trash.isEmpty ? nil : trash, changes: bin.changes.isEmpty ? nil : bin.changes,
                                device: device, unreadable: unreadable)
        var bytes = try encoder.encode(items)
        if version == 2 {
            bytes.append(try encoder.encode(trash))
            bytes.append(try encoder.encode(bin.changes))
        }
        let fingerprint = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        if let name = cache.index, Self.isIndex(name), fingerprint == cache.fingerprint,
           let stamp = cache.indexStamp, (try? Stamp(folder.appending(component: name))) == stamp {
            snapshot = Snapshot(version: version, created: cache.created ?? stamp.modified, items: items,
                                trash: snapshot.trash, changes: snapshot.changes, device: device, unreadable: unreadable)
            return snapshot
        }
        let data = try encoder.encode(snapshot)
        guard data.count <= maxIndex else { throw Failure.damaged }
        // Always later than the last one from here, even if the clock was ahead then and has gone back.
        // The name is the order, and a restore takes details from the newest.
        let last = (cache.written ?? []).filter(Self.isIndex).compactMap { Int($0.split(separator: "-")[1]) }.max() ?? 0
        let made = Int(snapshot.created.timeIntervalSince1970), time = max(made, last + 1)
        let name = "Drawer-\(time)-\(UUID()).json"
        try write(folder.appending(component: name)) { url in
            try check()
            try data.write(to: url, options: .atomic)
        }
        cache.fingerprint = fingerprint
        cache.index = name
        cache.written = (cache.written ?? []) + [name]
        if time != made { cache.dates = (cache.dates ?? [:]).merging([name: snapshot.created]) { $1 } }
        cache.created = snapshot.created
        cache.indexStamp = try Stamp(folder.appending(component: name))
        try? encoder.encode(cache).write(to: cacheFile, options: .atomic)
        return snapshot
    }

    static func validate(_ item: Item) throws {
        let r = item.record
        let ext = (r.originalFilename as NSString).pathExtension.lowercased()
        guard item.digest.utf8.count == 64, item.digest.allSatisfy({ $0.isASCII && $0.isHexDigit }),
              // Anything that can be brought in can be backed up. The name is built from
              // this, so it stays plain letters and numbers.
              item.bytes > 0, (1...16).contains(ext.utf8.count), ext.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }),
              r.isVideo == (ext == "mov"), r.cameraID.utf8.count <= 256, r.lookID.utf8.count <= 256,
              abs(r.capturedAt.timeIntervalSince1970) < 253402300800,
              (0...1_000_000_000).contains(r.printNumber ?? 0), (0...100000).contains(r.peopleCount ?? 0),
              (-90...90).contains(r.latitude ?? 0), (-180...180).contains(r.longitude ?? 0),
              (0...864000).contains(r.duration ?? 0), (0.01...100).contains(r.captureAspect ?? 1),
              (0.01...100).contains(r.edits?.aspect ?? 1),
              [r.caption,r.memoryTitle,r.placeName,r.finish].allSatisfy({ ($0?.utf8.count ?? 0) <= 65536 }),
              (r.workshopData?.count ?? 0) <= 512 * 1024 else { throw Failure.damaged }
        if let data = r.workshopData {
            let revision = try RecipeRevision(data)
            guard r.cameraID == "workshop." + revision.id else { throw Failure.damaged }
        }
    }

    func versions(_ bookmark: Data) throws -> [String] {
        let folder = try resolve(bookmark)
        defer { folder.stopAccessingSecurityScopedResource() }
        try checkFolder(folder)
        let names = try read(folder) { try files.contentsOfDirectory(atPath: $0.path) }
        let indexes = names.filter(Self.isIndex).sorted(by: >)
        guard !indexes.isEmpty else { throw Failure.empty }
        return indexes
    }

    static func isIndex(_ name: String) -> Bool {
        guard name.hasPrefix("Drawer-"), name.hasSuffix(".json"), name.utf8.count <= 70,
              let split = name.dropFirst(7).dropLast(5).firstIndex(of: "-"),
              Int(name[name.index(name.startIndex, offsetBy: 7)..<split]) != nil else { return false }
        return UUID(uuidString: String(name[name.index(after: split)...].dropLast(5))) != nil
    }

    func restore(_ bookmark: Data, index: String, library: PhotoLibrary,
                 progress: (@Sendable (Step) async -> Void)? = nil) async throws -> Int {
        let folder = try resolve(bookmark)
        defer { folder.stopAccessingSecurityScopedResource() }
        return try await restore(from: folder, index: index, library: library, progress: progress)
    }

    /// An index read one row at a time, so a damaged row costs only itself.
    private struct Listing: Decodable {
        struct Row: Decodable {
            let item: Item?
            /// Whose row it is, even when the rest of it is damaged.
            let id: UUID?
            private struct Owner: Decodable {
                struct Print: Decodable { let id: UUID }
                let record: Print
            }
            init(from decoder: Decoder) {
                item = (try? Item(from: decoder)).flatMap { (try? DrawerArchive.validate($0)) == nil ? nil : $0 }
                id = item?.record.id ?? (try? Owner(from: decoder))?.record.id
            }
        }
        let version: Int
        let items: [Row]
        struct Change: Decodable {
            let change: DrawerChange?
            init(from decoder: Decoder) { change = (try? DrawerChange(from: decoder)).flatMap { $0.valid ? $0 : nil } }
        }
        let trash: [Row]?
        let changes: [Change]?
        struct Device: Decodable {
            let text: String?
            init(from decoder: Decoder) { text = try? decoder.singleValueContainer().decode(String.self) }
        }
        let device: Device?
        struct Made: Decodable {
            let date: Date?
            init(from decoder: Decoder) { date = try? decoder.singleValueContainer().decode(Date.self) }
        }
        let created: Made?
    }

    private func listing(_ name: String, in folder: URL, trackingChanges: Bool) throws -> Listing {
        let listing = try read(folder.appending(component: name)) { url in
            guard try size(url) <= maxIndex else { throw Failure.damaged }
            return try JSONDecoder().decode(Listing.self, from: Data(contentsOf: url))
        }
        let ids = (listing.items + (listing.trash ?? [])).compactMap(\.item?.record.id)
        guard (listing.version == 1 && !listing.items.isEmpty && listing.trash == nil && listing.changes == nil)
                || (trackingChanges && listing.version == 2 && listing.changes?.isEmpty == false),
              Set(ids).count == ids.count else { throw Failure.damaged }
        return listing
    }

    /// Newest first. Reading stops at the first index that hasn't arrived, because an older
    /// one could bring a print back with captions and edits that have since been changed.
    /// Among several, a damaged one is passed over: the others may still hold everything.
    /// Its captions or prints may be in no other, though, so `damaged` says that it happened.
    private func listings(_ indexes: [String], in folder: URL, trackingChanges: Bool,
                          delivery: DrawerDelivery?) async throws -> (found: [Listing], complete: Bool, damaged: Bool) {
        guard !indexes.isEmpty else { throw Failure.empty }
        guard indexes.allSatisfy(Self.isIndex) else { throw Failure.damaged }
        let names = indexes.sorted(by: >)
        var late = names
        if let delivery {
            var patience = DrawerDelivery.Patience(stalled: 180)
            for name in names { delivery.request(folder.appending(component: name)) }
            while true {
                try delivery.check()
                var moving = false, waiting = [String]()
                for name in late {
                    switch delivery.state(folder.appending(component: name)) {
                    // One that has gone was tidied away by the device that wrote it.
                    case .here, .absent: break
                    case .moving: moving = true; waiting.append(name)
                    case .waiting: waiting.append(name)
                    }
                }
                let arrived = waiting.count < late.count
                late = waiting
                guard !late.isEmpty, patience.keepWaiting(arrived: arrived, moving: moving, allAbsent: false) else { break }
                try await delivery.pause()
            }
        } else { late = [] }
        var found = [Listing](), damaged = false
        for name in names {
            try Task.checkCancellation()
            if late.contains(name) {
                guard !found.isEmpty else { throw DrawerCloud.Problem.downloading }
                return (found, false, damaged)
            }
            do { found.append(try listing(name, in: folder, trackingChanges: trackingChanges)) }
            catch {
                guard names.count > 1 else { throw error }
                let gone = (error as? CocoaError)?.code == .fileReadNoSuchFile
                if gone { continue }
                if error is DecodingError || error as? Failure == .damaged { damaged = true; continue }
                guard !found.isEmpty else { throw error }
                return (found, false, damaged)
            }
        }
        guard !found.isEmpty else { throw Failure.damaged }
        return (found, true, damaged)
    }

    /// Whether the print here already has these exact bytes. A receipt spares reading them again.
    private func holds(_ item: Item, at url: URL) throws -> Bool {
        guard let stamp = try? Stamp(url), stamp.size == item.bytes else { return false }
        if let receipt = cache.receipts[item.record.id], receipt.source == stamp { return receipt.digest == item.digest }
        do { return try hash(url) == item.digest }
        catch is CancellationError { throw CancellationError() }
        catch { return false }
    }

    func restore(from folder: URL, index: String, library: PhotoLibrary, trackingChanges: Bool = false,
                 delivery: DrawerDelivery? = nil, fetch: (@Sendable (URL) async throws -> Void)? = nil,
                 progress: (@Sendable (Step) async -> Void)? = nil) async throws -> Int {
        try await restore(from: folder, indexes: [index], library: library, trackingChanges: trackingChanges,
                          delivery: delivery, fetch: fetch, progress: progress)
    }

    /// Several indexes are combined print by print. The device that last changed a print decides its
    /// details, or the newest index when none says. An idle device lists its old copy of every print
    /// each time it backs up, so being newest alone means little. A print missing from a newer index is only ever treated as deleted when
    /// there is a deletion to say so. Never infer one from another device's smaller drawer.
    func restore(from folder: URL, indexes: [String], library: PhotoLibrary, trackingChanges: Bool = false,
                 delivery: DrawerDelivery? = nil, fetch: (@Sendable (URL) async throws -> Void)? = nil,
                 progress: (@Sendable (Step) async -> Void)? = nil) async throws -> Int {
        picturesTaken = [:]
        try checkFolder(folder)
        let (found, complete, skipped) = try await listings(indexes, in: folder, trackingChanges: trackingChanges, delivery: delivery)
        var order = [UUID](), chosen = [UUID: Item](), hidden = Set<String>()
        var damaged = Set<UUID>(), nameless = 0, shot = Set<UUID>()
        // Prints from these backups that are in this drawer or its bin, even if the rest is stopped.
        var present = Set<UUID>()
        defer { picturesTaken = Wear.taken(in: chosen.values.map(\.record).filter { present.contains($0.id) }, shot: shot) }
        for listing in found {
            for (rows, binned) in [(listing.items, false), (listing.trash ?? [], true)] {
                for item in rows.compactMap(\.item) {
                    let id = item.record.id
                    if item.record.arrivedAt != nil { shot.insert(id) }
                    if let newer = chosen[id] {
                        // A drawer rebuilt after damage backs up bare prints. An earlier
                        // index still knows their camera, edits and writing.
                        guard newer.name == item.name else { continue }
                        let changed = (item.record.editedAt ?? .distantPast) > (newer.record.editedAt ?? .distantPast)
                        let (best, other) = changed ? (item.record, newer.record) : (newer.record, item.record)
                        chosen[id] = Item(record: PhotoLibrary.filling(best, from: other),
                                          digest: newer.digest, bytes: newer.bytes)
                    } else {
                        chosen[id] = item
                        order.append(id)
                        if binned { hidden.insert(item.name) }
                    }
                }
            }
            let bad = (listing.items + (listing.trash ?? [])).filter { $0.item == nil }
            damaged.formUnion(bad.compactMap(\.id))
            // Successive indexes repeat the same rows, so don't add these up.
            nameless = max(nameless, bad.count { $0.id == nil })
        }
        // The same change is also a marker in the folder, so a damaged row here costs nothing.
        let intrinsic = found.flatMap { ($0.changes ?? []).compactMap(\.change) }
        let changes = trackingChanges ? try history(in: folder, including: intrinsic) : [:]
        loadCache(folder)
        let local = Dictionary(try await library.checkedRecords().map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var restored = 0
        var missing = nameless
        func over(_ change: DrawerChange) -> Bool {
            change.action == .purged || (change.action == .deleted && change.expiry <= Date())
        }
        // A damaged row is only a loss if its print isn't here and wasn't deleted for good.
        for id in damaged.subtracting(chosen.keys) {
            if let here = local[id], (try? Stamp(await library.originalURL(for: here))) != nil { continue }
            if let last = changes.values.filter({ $0.id == id }).max(by: { $0.time < $1.time }), over(last) { continue }
            if (try? await library.deletion(of: id))?.action == .deleted { continue }
            missing += 1
        }
        var wanted = [Item]()
        for item in order.compactMap({ chosen[$0] }) {
            try delivery?.check()
            let change = changes[item.name]
            if let change, over(change) { continue }
            // Nothing to fetch for a print that is here and whole. At most it needs its details.
            if let here = local[item.record.id], try await holds(item, at: library.originalURL(for: here)) {
                present.insert(item.record.id)
                if (try? await library.restoreDetails(item.record)) == true { restored += 1 }
                continue
            }
            if hidden.contains(item.name) && change == nil { missing += 1; continue }
            if let here = try? await library.deletion(of: item.record.id) {
                // In the bin it can be recovered from there. Once deleted for good, choosing a
                // folder backup brings it back, but iCloud needs a recovery made since.
                if here.action == .deleted {
                    present.insert(item.record.id)
                    continue
                }
                if trackingChanges, change?.action != .recovered || change!.time <= here.time { continue }
            }
            wanted.append(item)
        }
        // Ask for everything first, then take whatever has arrived in any order, so
        // one slow video doesn't hold back the rest.
        for item in wanted { delivery?.request(folder.appending(component: item.name)) }
        var outstanding = wanted, done = 0, full = false
        var patience = DrawerDelivery.Patience()
        if !wanted.isEmpty { await progress?(Step(done: 0, total: wanted.count)) }
        while !outstanding.isEmpty {
            try delivery?.check()
            var waiting = [Item](), moving = false, allAbsent = true
            for item in outstanding {
                try Task.checkCancellation()
                switch delivery?.state(folder.appending(component: item.name)) ?? .here {
                case .moving: moving = true; allAbsent = false; waiting.append(item); continue
                case .waiting: allAbsent = false; waiting.append(item); continue
                case .absent: waiting.append(item); continue
                case .here: break
                }
                do {
                    if try await bring(item, change: changes[item.name], live: local[item.record.id] != nil, from: folder,
                                       library: library, delivery: delivery, fetch: fetch) { restored += 1 }
                    present.insert(item.record.id)
                } catch is CancellationError { throw CancellationError() }
                catch DrawerCloud.Problem.account { throw DrawerCloud.Problem.account }
                catch {
                    missing += 1
                    if error as? Failure != .damaged, lacksRoom(for: item.bytes) { full = true }
                }
                done += 1
                await progress?(Step(done: done, total: wanted.count))
            }
            let arrived = waiting.count < outstanding.count
            outstanding = waiting
            // Nothing more is coming if even the smallest won't fit. One already on its way may yet finish.
            if patience.sinceArrival >= (moving ? 60 : 5), let least = outstanding.map(\.bytes).min(), lacksRoom(for: least) { break }
            guard let delivery, !outstanding.isEmpty,
                  patience.keepWaiting(arrived: arrived, moving: moving, allAbsent: allAbsent) else { break }
            // A lost connection can drop a request. Ask again now and then.
            if patience.idle > 0, patience.idle.isMultiple(of: 30) {
                for item in outstanding { delivery.request(folder.appending(component: item.name)) }
            }
            try await delivery.pause()
        }
        missing += outstanding.count
        if let least = outstanding.map(\.bytes).min(), lacksRoom(for: least) { full = true }
        if full { throw Failure.full(restored: restored) }
        if !complete { throw Failure.unread(restored: restored, missing: missing) }
        if skipped { throw Failure.skipped(restored: restored, missing: missing) }
        if missing > 0 { throw Failure.incomplete(restored: restored, missing: missing) }
        return restored
    }

    /// Checks one arrived original and puts it where it belongs.
    private func bring(_ item: Item, change: DrawerChange?, live: Bool, from folder: URL, library: PhotoLibrary,
                       delivery: DrawerDelivery?, fetch: (@Sendable (URL) async throws -> Void)?) async throws -> Bool {
        // Derive every path here. Never use a path supplied by an imported manifest.
        let source = folder.appending(component: item.name)
        try await fetch?(source)
        let temp = files.temporaryDirectory.appending(component: UUID().uuidString + "." + source.pathExtension)
        defer { try? files.removeItem(at: temp) }
        try read(source) { url in
            guard try size(url) == item.bytes else { throw Failure.damaged }
            try files.copyItem(at: url, to: temp)
        }
        guard try size(temp) == item.bytes, try hash(temp) == item.digest else { throw Failure.damaged }
        try delivery?.check()
        // A print still in this drawer is repaired there, whatever another device deleted.
        if let change, change.action == .deleted, !live {
            return try await library.restoreDeleted(item.record, change: change, from: temp)
        }
        return try await library.restoreMissing(item.record, from: temp,
                                                known: cache.receipts[item.record.id]?.digest == item.digest)
    }
}
