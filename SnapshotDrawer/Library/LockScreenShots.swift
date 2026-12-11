import Foundation
import LockedCameraCapture

/// Pictures taken from the lock screen wait in folders the phone keeps for them. This brings them into the
/// drawer as PIXIE P80 prints and hands the folders back.
enum LockScreenShots {
    /// Posted on the main thread whenever pictures from the lock screen have been put in the library.
    static let arrived = Notification.Name("LockScreenShotsArrived")
    /// How many pictures have been brought in, and how many could not be read, since the app was installed:
    /// shown in the About note, because nothing else can say whether the lock-screen camera is working.
    static var tally: (kept: Int, lost: Int) {
        (UserDefaults.standard.integer(forKey: "lockShotsKept"), UserDefaults.standard.integer(forKey: "lockShotsLost"))
    }

    /// Runs for as long as the app does: what is waiting now, and whatever arrives later.
    static func collect(into library: PhotoLibrary) async {
        let manager = LockedCameraCaptureManager.shared
        for await update in manager.sessionContentUpdates {
            let folders: [URL]
            switch update {
            case .initial(let urls): folders = urls
            case .added(let url): folders = [url]
            case .removed: folders = []
            @unknown default: folders = []
            }
            for folder in folders {
                // The folder is only handed back once every picture in it is safely in the drawer.
                if await take(from: folder, into: library) { try? await manager.invalidateSessionContent(at: folder) }
            }
            // The drawer may already be open and have looked before these were in: tell it to look again.
            // Without this they sat unseen until the drawer was next closed and opened.
            if !folders.isEmpty { await MainActor.run { NotificationCenter.default.post(name: arrived, object: nil) } }
        }
    }

    /// Moves every picture in a folder into the library, oldest first. False if any could not be kept,
    /// in which case those are left where they are for another try.
    @discardableResult static func take(from folder: URL, into library: PhotoLibrary) async -> Bool {
        let files = FileManager.default
        var allKept = true
        // The lock-screen camera is the real one, and keeps a small library of its own in the folder.
        let pocket = folder.appending(path: "Library")
        guard let found = try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey]) else { return false }
        if found.contains(where: { $0.lastPathComponent == "Library" }) {
            let theirs = PhotoLibrary(directory: pocket)
            guard let records = try? await theirs.checkedRecords() else { return false }
            // Files that the little library cannot account for are not thrown away with the folder: it is
            // kept for another try, as it is if the list itself could not be read.
            guard let contents = try? files.contentsOfDirectory(atPath: pocket.path) else { return false }
            if contents.contains("Originals") {
                guard let names = try? files.contentsOfDirectory(atPath: pocket.appending(path: "Originals").path) else { return false }
                let indexed = Set(records.map(\.originalFilename))
                if !Set(names).isSubset(of: indexed) { allKept = false }
            }
            for record in records.reversed() {
                do {
                    let added = try await library.adopt(record, fileAt: await theirs.originalURL(for: record))
                    try? await library.numberPrint(record.id)
                    if added { UserDefaults.standard.set(tally.kept + 1, forKey: "lockShotsKept") }
                } catch {
                    allKept = false
                    UserDefaults.standard.set(tally.lost + 1, forKey: "lockShotsLost")
                }
            }
        }
        let pictures = found.filter { $0.pathExtension.lowercased() == "heic" }
            .map { ($0, (try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date.now) }
            .sorted { $0.1 < $1.1 }
        for (url, taken) in pictures {
            guard let data = try? Data(contentsOf: url),
                  let record = try? await library.add(original: data, fileExtension: "heic", capturedAt: taken,
                                          cameraID: "pink-compact", flashFired: false, dateStampOn: true) else {
                allKept = false
                UserDefaults.standard.set(tally.lost + 1, forKey: "lockShotsLost")
                continue
            }
            try? await library.numberPrint(record.id)
            UserDefaults.standard.set(tally.kept + 1, forKey: "lockShotsKept")
            try? files.removeItem(at: url)
        }
        return allKept
    }
}
