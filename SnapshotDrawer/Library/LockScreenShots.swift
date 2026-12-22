import CryptoKit
import Foundation
import os
import LockedCameraCapture


/// Each lock-screen session has its own little library. Keep the session until every
/// original has a durable copy in the drawer. A retry can encounter an earlier copy.
enum LockScreenShots {
    private static let log = Logger(subsystem: "app.snapshotdrawer", category: "Import")

    static func collect(into library: PhotoLibrary) async {
        let manager = LockedCameraCaptureManager.shared
        // Read existing sessions even if the update stream is slow to start or
        // delivers only new arrivals. Its initial snapshot also closes the gap.
        let existing = manager.sessionContentURLs
        await importBatch(existing, into: library) { folder in
            try await manager.invalidateSessionContent(at: folder)
        }
        for await update in manager.sessionContentUpdates {
            let folders: [URL]
            switch update {
            case .initial(let urls): folders = urls
            case .added(let url): folders = [url]
            case .removed: folders = []
            @unknown default: folders = []
            }
            await importBatch(folders, into: library) { folder in
                try await manager.invalidateSessionContent(at: folder)
            }
        }
    }

    /// A folder notification can precede its last write. Retry only unfinished
    /// folders, after importing all readable sessions. Leave persistent failures
    /// for the next activation instead of spinning on a corrupt file.
    static func importBatch(_ folders: [URL], into library: PhotoLibrary,
                            pause: () async throws -> Void = { try await Task.sleep(for: .milliseconds(600)) },
                            invalidate: @escaping (URL) async throws -> Void) async {
        var retry = [URL]()
        for folder in folders {
            guard !Task.isCancelled else { return }
            if await !take(from: folder, into: library, invalidate: { try await invalidate(folder) }) {
                retry.append(folder)
            }
        }
        guard !retry.isEmpty, !Task.isCancelled else { return }
        do { try await pause() } catch { return }
        for folder in retry {
            guard !Task.isCancelled else { return }
            let finished = await take(from: folder, into: library) { try await invalidate(folder) }
            if !finished && !Task.isCancelled {
                log.notice("Session retained for next unlock")
            }
        }
    }

    @discardableResult static func take(from folder: URL, into library: PhotoLibrary,
                                        invalidate: (() async throws -> Void)? = nil) async -> Bool {
        guard !Task.isCancelled else { return false }
        let session: Session
        do { session = try Session(folder) }
        catch {
            log.error("Session listing failed, code \((error as NSError).code)")
            return false
        }
        if await session.transfer(into: library, invalidate: invalidate) { return true }
        // The manager reports folders, not individual files. A last capture that
        // became readable during transfer may never get another notification.
        guard !Task.isCancelled, invalidate != nil, let latest = try? Session(folder),
              latest != session else { return false }
        return await latest.transfer(into: library, invalidate: invalidate)
    }

    /// Unlocking can expose another file while the first is being copied. A release
    /// applies to the whole folder, so verify the same set of files is still there.
    struct Session: Equatable {
        private let folder: URL
        private let pocket: URL?
        private let originals: Set<String>
        private var recordings: [URL] = []
        private let loose: [URL]
        private let hasOtherMedia: Bool
        private var stamps: [URL: Stamp] = [:]

        private struct Stamp: Equatable {
            let file: UInt64
            let size: UInt64
            let modified: Date
            let regular: Bool
        }

        // The extension writes Pending before moving the original into place.
        // Only a later pass over a quiet session may ignore an empty placeholder.
        // Never age out actual bytes, failed reads, links or unknown media.
        private var settled: Bool {
            let cutoff = Date.now.addingTimeInterval(-3600)
            return stamps.values.allSatisfy { $0.modified < cutoff }
        }

        init(_ folder: URL) throws {
            let files = FileManager.default
            func contents(of directory: URL) throws -> [URL] {
                guard try files.attributesOfItem(atPath: directory.path)[.type] as? FileAttributeType == .typeDirectory
                else { throw LibraryError.writeFailed }
                return try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            }
            self.folder = folder
            let found = try contents(of: folder)
            pocket = found.first { $0.lastPathComponent == "Library" }
            loose = found.filter { $0.pathExtension.lowercased() == "heic" }.sorted { $0.path < $1.path }
            // Even an old folder must be retained if it contains unknown data.
            var unknown = found.contains { $0.lastPathComponent != "Library" && $0.pathExtension.lowercased() != "heic" }
            var tracked = loose
            var names = Set<String>()
            if let pocket {
                for entry in try contents(of: pocket) {
                    switch entry.lastPathComponent {
                    case "Originals":
                        let items = try contents(of: entry)
                        names = Set(items.map(\.lastPathComponent))
                        tracked += items
                    case "Recordings":
                        recordings = try contents(of: entry)
                        tracked += recordings
                    case "Pending":
                        let markers = try contents(of: entry)
                        if markers.contains(where: { $0.pathExtension != "json" }) { unknown = true }
                        tracked += markers
                    case "index.json", "camera-counts.json": tracked.append(entry)
                    default: unknown = true
                    }
                }
            }
            hasOtherMedia = unknown
            originals = names
            // An empty set would pass allSatisfy immediately. Don't invalidate
            // a newly visible session before its first marker or original.
            if tracked.isEmpty { tracked = [folder] + (pocket.map { [$0] } ?? []) }
            for url in tracked {
                let info = try files.attributesOfItem(atPath: url.path)
                guard let file = info[.systemFileNumber] as? UInt64, let size = info[.size] as? UInt64,
                      let modified = info[.modificationDate] as? Date else { throw LibraryError.writeFailed }
                stamps[url] = Stamp(file: file, size: size, modified: modified,
                                    regular: info[.type] as? FileAttributeType == .typeRegular)
            }
        }

        func transfer(into library: PhotoLibrary, invalidate: (() async throws -> Void)?) async -> Bool {
            var transferred = Set<UUID>()
            var allKept = !hasOtherMedia
            let canReleaseEmpty = invalidate != nil && settled
            if let pocket {
                let theirs = PhotoLibrary(directory: pocket)
                guard let roll = try? await theirs.lockScreenRoll() else {
                    log.error("Session index unavailable")
                    return false
                }
                // Read staged movies in place. The extension may still be finishing
                // a move. A changed session must pass another snapshot before release.
                let staging = pocket.appending(path: "Recordings")
                var unmatched = Set(recordings.map(\.lastPathComponent))
                for marker in recordings where marker.pathExtension == "json" {
                    guard let ticket = try? PhotoLibrary.Recording.read(marker) else { continue }
                    let file = ticket.file(in: staging)
                    if !unmatched.contains(file.lastPathComponent) {
                        if canReleaseEmpty || originals.contains(file.lastPathComponent) {
                            unmatched.remove(marker.lastPathComponent)
                        }
                        continue
                    }
                    guard !originals.contains(file.lastPathComponent), !Task.isCancelled else { continue }
                    do {
                        let record = try await ticket.recovered(in: staging)
                        try await library.adopt(record, fileAt: file)
                        transferred.insert(record.id)
                        unmatched.remove(marker.lastPathComponent)
                        unmatched.remove(file.lastPathComponent)
                    } catch {
                        // Retain all unreadable or unfinished bytes at the source, except
                        // a day-old recording that has no movie in it to recover.
                        if canReleaseEmpty, ticket.isDead(in: staging) {
                            unmatched.remove(marker.lastPathComponent)
                            unmatched.remove(file.lastPathComponent)
                        } else { allKept = false }
                    }
                }
                if !unmatched.isEmpty { allKept = false }
                var unaccounted = originals
                for record in roll.records {
                    guard !Task.isCancelled else { return false }
                    do {
                        try await library.adopt(record, fileAt: await theirs.originalURL(for: record))
                        transferred.insert(record.id)
                        unaccounted.remove(record.originalFilename)
                    } catch {
                        log.error("Could not adopt original, code \((error as NSError).code)")
                        allKept = false
                    }
                }
                // Every existing original must be accounted for, however old.
                // A pending row alone can remain after an interrupted atomic write.
                if !unaccounted.isEmpty || (!canReleaseEmpty && !roll.pending.isSubset(of: transferred)) {
                    allKept = false
                }
            }

            // The earliest extension wrote loose HEICs. Let the system release its
            // own originals together. Standalone migrations remove verified files individually.
            let pictures = loose.map { ($0, (try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date.now) }
                .sorted { $0.1 < $1.1 }
            for (url, taken) in pictures {
                guard !Task.isCancelled else { return false }
                if canReleaseEmpty, let stamp = stamps[url], stamp.regular, stamp.size == 0 { continue }
                do {
                    let record = try legacyRecord(at: url, taken: taken)
                    try await library.adopt(record, fileAt: url)
                    transferred.insert(record.id)
                    if invalidate == nil {
                        try await library.confirmHandoff([record.id])
                        guard !Task.isCancelled, try legacyRecord(at: url, taken: taken).id == record.id else { return false }
                        try FileManager.default.removeItem(at: url)
                        await library.finishHandoff([record.id])
                    }
                } catch {
                    allKept = false
                }
            }
            // Number the whole roll in save order, even when one file has to wait.
            // Avoid a second full index rewrite for every imported photo.
            if !transferred.isEmpty { try? await library.finishPendingSaves() }
            guard allKept, !Task.isCancelled else { return false }
            if let invalidate {
                guard !transferred.isEmpty || settled else { return false }
                do {
                    try await library.confirmHandoff(transferred)
                    guard !Task.isCancelled, try Session(folder) == self else { return false }
                    try await invalidate()
                } catch {
                    log.error("Session release deferred, code \((error as NSError).code)")
                    return false
                }
                await library.finishHandoff(transferred)
            }
            return true
        }
    }

    private static func legacyRecord(at url: URL, taken: Date) throws -> PhotoRecord {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular, (attributes[.size] as? Int ?? 0) > 0
        else { throw LibraryError.writeFailed }
        // A crash between copying and unlinking must replay the same ID. The session's
        // parent path can change on relaunch, so leave it out of the fingerprint.
        var hash = SHA256()
        hash.update(data: Data("\(url.deletingLastPathComponent().lastPathComponent)/\(url.lastPathComponent)\0".utf8))
        hash.update(data: try Data(contentsOf: url, options: .mappedIfSafe))
        let id = hash.finalize().withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
        return PhotoRecord(id: id, capturedAt: taken, cameraID: "pink-compact", lookID: "pink-compact",
                           flashFired: false, dateStampOn: true, originalFilename: "\(id.uuidString).heic")
    }
}
