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
        /// Prints this phone couldn't read during the pass. Never stored in the index.
        var unreadable = 0
        private enum CodingKeys: String, CodingKey { case version, created, items, trash, changes }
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
    }
    private let files = FileManager.default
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
        /// Purges already removed from those older indexes.
        var scrubbed: Set<String>?
    }
    private var cache = Cache()
    private var currentFolder: URL?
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

    private func checkFolder(_ url: URL) throws {
        guard url.isFileURL, try files.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType == .typeDirectory
        else { throw Failure.inaccessible }
    }

    private func size(_ url: URL) throws -> Int {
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

    private func read<T>(_ url: URL, _ operation: (URL) throws -> T) throws -> T {
        var error: NSError?
        var result: Result<T, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &error) { path in
            result = Result { try operation(path) }
        }
        if let error { throw error }
        guard let result else { throw Failure.inaccessible }
        return try result.get()
    }

    private func write(_ url: URL, _ operation: (URL) throws -> Void) throws {
        var error: NSError?
        var result: Result<Void, Error>?
        NSFileCoordinator().coordinate(writingItemAt: url, options: [], error: &error) { path in
            result = Result { try operation(path) }
        }
        if let error { throw error }
        guard let result else { throw Failure.inaccessible }
        try result.get()
    }

    func save(library: PhotoLibrary, bookmark: Data, name: String, verify: Bool) async throws -> Snapshot {
        let parent = try resolve(bookmark)
        defer { parent.stopAccessingSecurityScopedResource() }
        guard name.hasPrefix("HandMeDown-"), UUID(uuidString: String(name.dropFirst("HandMeDown-".count))) != nil
        else { throw Failure.damaged }
        let folder = parent.appending(component: name, directoryHint: .isDirectory)
        try write(folder) { path in
            if !files.fileExists(atPath: path.path) { try files.createDirectory(at: path, withIntermediateDirectories: false) }
            try checkFolder(path)
        }
        return try await save(library: library, in: folder, verify: verify)
    }

    func cloudVersions(_ account: DrawerCloud) throws -> [String] {
        let folder = try account.folder()
        guard files.fileExists(atPath: folder.path) else { return [] }
        try checkFolder(folder)
        let entries = try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.nameKey])
        try account.check()
        return entries.compactMap { entry -> String? in
            let name = (try? entry.resourceValues(forKeys: [.nameKey]).name) ?? entry.lastPathComponent
            return Self.indexName(name)
        }.sorted(by: >)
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

    func stage(_ account: DrawerCloud, library: PhotoLibrary, verify: Bool) async throws -> DrawerCloud.Upload {
        let folder = try account.folder()
        try write(folder) { path in
            try account.check()
            if !files.fileExists(atPath: path.path) { try files.createDirectory(at: path, withIntermediateDirectories: false) }
            try checkFolder(path)
        }
        let snapshot = try await save(library: library, in: folder, verify: verify, trackingChanges: true, check: account.check)
        guard let index = cache.index else { throw Failure.damaged }
        return DrawerCloud.Upload(created: snapshot.created, index: index, unreadable: snapshot.unreadable,
                                  originals: snapshot.items.map(\.name),
                                  extra: (snapshot.trash ?? []).map(\.name) + (snapshot.changes ?? []).map(\.marker),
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
        }
        return (next, progress)
    }

    /// Every edit writes a new index. Once the newest is safely in iCloud, keep the
    /// last ten this device wrote and one a day for a month, and take permanently
    /// deleted prints, with their captions and places, out of the ones that remain.
    func thin(_ folder: URL, purges: [DrawerChange] = [], now: Date = .now, check: () throws -> Void = {}) throws {
        guard currentFolder == folder, let newest = cache.index else { return }
        var days = Set<Int>(), kept = [String](), dropped = [String]()
        for (place, name) in Set(cache.written ?? []).filter(Self.isIndex).sorted(by: >).enumerated() {
            let time = Int(name.split(separator: "-")[1]) ?? 0
            let recent = Double(time) > now.timeIntervalSince1970 - 30 * 86_400
            let firstThatDay = days.insert(time / 86_400).inserted
            if name == newest || place < 10 || (recent && firstThatDay) { kept.append(name) } else { dropped.append(name) }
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
        cache.written = kept.filter { !emptied.contains($0) }
        try? JSONEncoder().encode(cache).write(to: Self.cacheFile(folder), options: .atomic)
    }

    private func delete(_ url: URL, check: () throws -> Void) throws {
        var error: NSError?
        var failure: Error?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forDeleting, error: &error) { path in
            do { try check(); try files.removeItem(at: path) } catch { failure = error }
        }
        if let error { throw error }
        if let failure { throw failure }
    }

    private func loadCache(_ folder: URL) {
        guard currentFolder != folder else { return }
        cache = (try? JSONDecoder().decode(Cache.self, from: Data(contentsOf: Self.cacheFile(folder)))) ?? Cache()
        currentFolder = folder
    }

    private static func cacheFile(_ folder: URL) -> URL {
        URL.cachesDirectory.appending(component: "drawer-" +
            SHA256.hash(data: Data(folder.path.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined() + ".json")
    }

    func restoreCloud(_ account: DrawerCloud, index: String, library: PhotoLibrary) async throws -> Int {
        try await restore(from: account.folder(), index: index, library: library, cloud: account, trackingChanges: true)
    }

    func save(library: PhotoLibrary, in folder: URL, verify: Bool,
              trackingChanges: Bool = false, check: @Sendable () throws -> Void = {}) async throws -> Snapshot {
        try check()
        try checkFolder(folder)
        // Receipts are a performance hint only. They live in our private cache,
        // never in the folder someone else can edit. Manual verification rehashes.
        let cacheFile = Self.cacheFile(folder)
        loadCache(folder)
        let began = Date()
        let records = try await library.checkedRecords()
        var bin: (prints: [DeletedPrint], changes: [DrawerChange], unreadable: Int)
        if trackingChanges { bin = try await library.binSnapshot() }
        else { bin = ([], [], 0) }
        let existing = try copies(in: folder)
        if trackingChanges {
            // Deleted here after the original was already gone: name the backup's own copies.
            for (id, when) in try await library.lostDeletions() {
                for name in existing[id] ?? [] {
                    guard let change = DrawerChange(asset: name, date: when, action: .deleted) else { continue }
                    // It may have been deleted and recovered before this. The newer decision counts.
                    if let earlier = bin.changes.first(where: { $0.asset == name }), earlier.time >= change.time { continue }
                    bin.changes.removeAll { $0.asset == name }
                    bin.changes.append(change.expiry <= Date() ? change.purging : change)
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
                                unreadable: unreadable)
        var bytes = try encoder.encode(items)
        if version == 2 {
            bytes.append(try encoder.encode(trash))
            bytes.append(try encoder.encode(bin.changes))
        }
        let fingerprint = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        if let name = cache.index, Self.isIndex(name), fingerprint == cache.fingerprint,
           let stamp = cache.indexStamp, (try? Stamp(folder.appending(component: name))) == stamp {
            snapshot = Snapshot(version: version, created: cache.created ?? stamp.modified, items: items,
                                trash: snapshot.trash, changes: snapshot.changes, unreadable: unreadable)
            return snapshot
        }
        let data = try encoder.encode(snapshot)
        guard data.count <= maxIndex else { throw Failure.damaged }
        let name = "Drawer-\(Int(snapshot.created.timeIntervalSince1970))-\(UUID()).json"
        try write(folder.appending(component: name)) { url in
            try check()
            try data.write(to: url, options: .atomic)
        }
        cache.fingerprint = fingerprint
        cache.index = name
        cache.written = (cache.written ?? []) + [name]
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

    func restore(_ bookmark: Data, index: String, library: PhotoLibrary) async throws -> Int {
        let folder = try resolve(bookmark)
        defer { folder.stopAccessingSecurityScopedResource() }
        return try await restore(from: folder, index: index, library: library)
    }

    /// An index read one row at a time, so a damaged row costs only itself.
    private struct Listing: Decodable {
        struct Row: Decodable {
            let item: Item?
            init(from decoder: Decoder) { item = (try? Item(from: decoder)).flatMap { (try? DrawerArchive.validate($0)) == nil ? nil : $0 } }
        }
        let version: Int
        let items: [Row]
        struct Change: Decodable {
            let change: DrawerChange?
            init(from decoder: Decoder) { change = (try? DrawerChange(from: decoder)).flatMap { $0.valid ? $0 : nil } }
        }
        let trash: [Row]?
        let changes: [Change]?
    }

    func restore(from folder: URL, index: String, library: PhotoLibrary, cloud: DrawerCloud? = nil, trackingChanges: Bool = false,
                 fetch: (@Sendable (URL) async throws -> Void)? = nil) async throws -> Int {
        try checkFolder(folder)
        guard Self.isIndex(index) else { throw Failure.damaged }
        try await cloud?.download(folder.appending(component: index))
        let snapshot = try read(folder.appending(component: index)) { url in
            guard try size(url) <= maxIndex else { throw Failure.damaged }
            return try JSONDecoder().decode(Listing.self, from: Data(contentsOf: url))
        }
        let rows = snapshot.items + (snapshot.trash ?? [])
        let all = rows.compactMap(\.item)
        guard (snapshot.version == 1 && !snapshot.items.isEmpty && snapshot.trash == nil && snapshot.changes == nil)
                || (trackingChanges && snapshot.version == 2 && snapshot.changes?.isEmpty == false),
              Set(all.map(\.record.id)).count == all.count else { throw Failure.damaged }
        // The same change is also a marker in the folder, so a damaged row here costs nothing.
        let intrinsic = (snapshot.changes ?? []).compactMap(\.change)
        let changes = trackingChanges ? try history(in: folder, including: intrinsic) : [:]
        let hidden = Set((snapshot.trash ?? []).compactMap(\.item?.name))
        loadCache(folder)
        var restored = 0
        var missing = rows.count - all.count
        var wanted = [Item]()
        for item in all {
            let change = changes[item.name]
            if let change, change.action == .purged || (change.action == .deleted && change.expiry <= Date()) { continue }
            if hidden.contains(item.name) && change == nil { missing += 1; continue }
            if let here = try? await library.deletion(of: item.record.id) {
                // In the bin it can be recovered from there. Once deleted for good, choosing a
                // folder backup brings it back, but iCloud needs a recovery made since.
                if here.action == .deleted { continue }
                if trackingChanges, change?.action != .recovered || change!.time <= here.time { continue }
            }
            wanted.append(item)
        }
        // Ask for everything first, so one slow video doesn't hold back the rest.
        if let cloud { for item in wanted { cloud.request(folder.appending(component: item.name)) } }
        var patience = Duration.seconds(60)
        for item in wanted {
            try Task.checkCancellation()
            let change = changes[item.name]
            do {
                do {
                    if let fetch { try await fetch(folder.appending(component: item.name)) }
                    else { try await cloud?.download(folder.appending(component: item.name), patience: patience) }
                } catch DrawerCloud.Problem.downloading {
                    // It has had its turn. Don't wait a full minute for each of the others.
                    patience = .seconds(5)
                    throw DrawerCloud.Problem.downloading
                }
                // Derive every path here. Never use a path supplied by an imported manifest.
                let source = folder.appending(component: item.name)
                let temp = files.temporaryDirectory.appending(component: UUID().uuidString + "." + source.pathExtension)
                defer { try? files.removeItem(at: temp) }
                try read(source) { url in
                    guard try size(url) == item.bytes else { throw Failure.damaged }
                    try files.copyItem(at: url, to: temp)
                }
                guard try size(temp) == item.bytes, try hash(temp) == item.digest else { throw Failure.damaged }
                try cloud?.check()
                if let change, change.action == .deleted {
                    if try await library.restoreDeleted(item.record, change: change, from: temp) { restored += 1 }
                } else if try await library.restoreMissing(item.record, from: temp,
                                                              known: cache.receipts[item.record.id]?.digest == item.digest) { restored += 1 }
            } catch is CancellationError { throw CancellationError() }
            catch DrawerCloud.Problem.account { throw DrawerCloud.Problem.account }
            catch { missing += 1 }
        }
        if missing > 0 { throw Failure.incomplete(restored: restored, missing: missing) }
        return restored
    }
}
