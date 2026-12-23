import Foundation
import Photos

enum CopyChoice: String, CaseIterable, Codable, Sendable {
    case off = "Off", original = "Original", print = "Finished print", both = "Both"
    static let key = "drawer.photos.v1"

    struct Consent: Codable, Sendable {
        let choice: CopyChoice
        let since: Date
        let generation: UUID
    }

    static var consent: Consent? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(Consent.self, from: data)
    }

    func set() {
        if self == .off { UserDefaults.standard.removeObject(forKey: Self.key) }
        else {
            // Changing between kinds of copy is the same permission. Shots already
            // waiting stay in the queue and are saved the new way.
            let earlier = Self.consent
            let consent = Consent(choice: self, since: earlier?.since ?? .now, generation: earlier?.generation ?? UUID())
            UserDefaults.standard.set(try? JSONEncoder().encode(consent), forKey: Self.key)
        }
    }
}

/// The kind of copy picked while Photos access was refused. It covers only the trip to
/// Settings, where a change of access can make iOS close the app. Access granted later for
/// some other reason must never turn copying on by itself.
struct PhotosRequest: Codable, Equatable, Sendable {
    static let key = "drawer.photos.asked.v1"
    let choice: CopyChoice
    let asked: Date

    func stands(at now: Date = .now) -> Bool { (0..<600).contains(now.timeIntervalSince(asked)) }
}

/// Freeze the capture-time look. The queue lives beside the index, never
/// in a locked extension or in a shared backup. Photos writes are add-only.
struct PhotoCopies: Sendable {
    struct Job: Codable, Sendable {
        let record: PhotoRecord
        let generation: UUID
        var submitted = false
    }
    let folder: URL
    private var files: FileManager { .default }

    init(in directory: URL) {
        folder = directory.appending(path: "PhotosQueue")
    }

    func enqueue(_ record: PhotoRecord, consent: CopyChoice.Consent) throws {
        guard consent.choice != .off, record.arrivedAt != nil, record.capturedAt >= consent.since else { return }
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(component: record.id.uuidString + ".json")
        guard !files.fileExists(atPath: url.path) else { return }
        try JSONEncoder().encode(Job(record: record, generation: consent.generation)).write(to: url, options: .atomic)
    }

    /// The person has looked in Photos. Forget only copies that were interrupted
    /// or can't be read; anything still waiting stays in the queue.
    func forgetInterrupted() throws {
        guard files.fileExists(atPath: folder.path) else { return }
        for url in try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) where url.pathExtension == "json" {
            let data = try Data(contentsOf: url)
            if (try? JSONDecoder().decode(Job.self, from: data))?.submitted != false { try files.removeItem(at: url) }
        }
    }

    func drain(library: PhotoLibrary, consent: CopyChoice.Consent?,
               choice: @escaping @Sendable () -> CopyChoice? = { CopyChoice.consent?.choice },
               current: @escaping @Sendable () -> UUID? = { CopyChoice.consent?.generation },
               send: (@Sendable (PhotoRecord, URL, CopyChoice) async -> PhotoSaveResult)? = nil) async throws -> String? {
        guard files.fileExists(atPath: folder.path) else { return nil }
        let records = try await library.checkedRecords()
        let ids = Set(records.map(\.id))
        var notice: String?
        for url in try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) where url.pathExtension == "json" {
            try Task.checkCancellation()
            guard var job = try? JSONDecoder().decode(Job.self, from: Data(contentsOf: url)),
                  url.lastPathComponent == job.record.id.uuidString + ".json" else {
                notice = "A copy couldn’t be read. Check Photos and save any missing shots manually."
                continue
            }
            guard let consent, job.generation == consent.generation, consent.choice != .off else {
                if current() == consent?.generation { try files.removeItem(at: url) }
                continue
            }
            guard current() == consent.generation else { break }
            guard ids.contains(job.record.id) else {
                // In the bin it may still be put back, and its copy is still wanted then.
                if try await library.deletion(of: job.record.id)?.action == .deleted { continue }
                // The queue can be enumerated between a new marker and its index write.
                if try await !library.checkedRecords().contains(where: { $0.id == job.record.id }) {
                    try files.removeItem(at: url)
                }
                continue
            }
            if job.submitted {
                notice = "A Photos copy was interrupted. Check Photos before saving it manually."
                continue
            }
            let record = job.record
            // The kind of copy can change while earlier shots are being saved.
            let mode = choice() ?? consent.choice
            job.submitted = true
            do {
                let ticket = try JSONEncoder().encode(job)
                let result = try await library.withExport(of: record.id) { source in
                    guard current() == consent.generation, !Task.isCancelled else { return PhotoSaveResult.busy }
                    let submit: @Sendable () -> Bool = {
                        guard !Task.isCancelled, current() == consent.generation, choice() ?? mode == mode else { return false }
                        do { try ticket.write(to: url, options: .atomic); return true } catch { return false }
                    }
                    if let send {
                        guard submit() else { return .failed }
                        return await send(record, source, mode)
                    }
                    return await Self.publish(record, source, mode, markSubmitted: submit)
                }
                if result == .saved {
                    try files.removeItem(at: url)
                } else {
                    job.submitted = false
                    try JSONEncoder().encode(job).write(to: url, options: .atomic)
                    if result == .noAccess { return result.message }
                    notice = result.message
                }
            } catch LibraryError.exportInProgress { notice = "A Photos copy is waiting. Retry when the export finishes." }
        }
        return notice
    }

    private static func publish(_ record: PhotoRecord, _ url: URL, _ choice: CopyChoice,
                                markSubmitted: @Sendable () -> Bool) async -> PhotoSaveResult {
        let access = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        guard access == .authorized || access == .limited else { return .noAccess }
        let print: Data?
        if !record.isVideo && choice != .original {
            guard let jpeg = try? LookRenderer().jpeg(of: record, originalAt: url) else { return .unreadable }
            print = jpeg
        } else { print = nil }
        // A crash during rendering is safe to retry. Once PhotoKit might have
        // received the request, an add-only client cannot prove it failed.
        guard markSubmitted() else { return .failed }
        do {
            // Both photos are created in one transaction. A clip is never duplicated.
            try await PHPhotoLibrary.shared().performChanges {
                if record.isVideo || choice != .print {
                    let original = PHAssetCreationRequest.forAsset()
                    original.creationDate = record.capturedAt
                    original.addResource(with: record.isVideo ? .video : .photo, fileURL: url, options: nil)
                }
                if let print {
                    let finished = PHAssetCreationRequest.forAsset()
                    finished.creationDate = record.capturedAt
                    finished.addResource(with: .photo, data: print, options: nil)
                }
            }
            return .saved
        } catch { return .failed }
    }
}
