import SwiftUI
import Photos
import UniformTypeIdentifiers

/// Keeps the phone from locking for as long as anything needs it. A restore and the camera can both
/// want that at once, so neither may let it lock on the other's behalf.
@MainActor enum ScreenAwake {
    enum Reason { case camera, restore }
    private(set) static var reasons = Set<Reason>()

    static func keep(_ wanted: Bool, for reason: Reason) {
        if wanted { reasons.insert(reason) } else { reasons.remove(reason) }
        UIApplication.shared.isIdleTimerDisabled = !reasons.isEmpty
    }
}

@MainActor @Observable
final class DrawerProtection {
    static let shared = DrawerProtection()
    private struct Destination: Codable {
        let bookmark: Data
        let folder: String
    }

    private let archive = DrawerArchive(device: UIDevice.current.model)
    private let defaults = UserDefaults.standard
    private let destinationKey = "drawer.backupFolder.v1"
    private let lastKey = "drawer.lastBackup.v1"
    private var destination: Destination?
    private var worker: Task<Void, Never>?
    private var again = false
    private var verify = false
    private var active = false
    private(set) var choice = CopyChoice.consent?.choice ?? .off
    private(set) var backupNote: String?
    private(set) var photosNote: String?
    /// Photos access is off. Only Settings can change that, so trying again is no help.
    private(set) var photosRefused = false
    private var wanted: CopyChoice?
    private(set) var lastBackup: Date?
    private(set) var restoring = false
    /// Nil while a restore is still working out what is missing.
    private(set) var restoreStep: DrawerArchive.Step?
    private var restoreTask: Task<Int, Error>?
    /// How the last restore went. Kept here because a fold replaces the sheet that asked for it.
    private(set) var restoreNote: String?

    /// Written down while a restore runs. If it is still there at launch, the app was closed halfway.
    private struct Unfinished: Codable {
        /// The folder it came from, or nil for iCloud.
        let bookmark: Data?
        let index: String?
    }
    private let unfinishedKey = "drawer.restoreUnfinished.v1"
    private var unfinished: Unfinished?
    var restoreUnfinished: Bool { unfinished != nil && !restoring }
    private(set) var requesting = false
    private(set) var busy = false
    private(set) var versions = [String]()
    private var summaries = [String: DrawerArchive.Summary]()
    private var source: Source?
    var enabled: Bool { destination != nil }
    /// A switch that couldn't be turned on explains itself in the sheet. Only something the
    /// person is relying on is worth a red label in the drawer.
    var needsAttention: Bool {
        photosNote != nil || (photosRefused && choice != .off) || backupNote != nil || folderGaps != nil
            || restoreUnfinished || (cloudEnabled && (cloudIssue != nil || cloudGaps != nil))
    }

    private enum Source {
        case folder(Data)
        case cloud(DrawerCloud)
    }
    private let cloud = DrawerArchive(device: UIDevice.current.model)
    private let accountKey = "drawer.cloudIdentity.v1"
    private let confirmedKey = "drawer.cloudConfirmed.v1"
    private var account: DrawerCloud?
    private var cloudWorker: Task<Void, Never>?
    private var confirmation: Task<Void, Never>?
    private var pendingCheck = false
    private var needsPass = false
    private(set) var lastCloudBackup: Date?
    enum BackupState: Equatable {
        case empty
        case working(DrawerCloud.Progress? = nil)
        case saved(Date)
    }

    private(set) var cloudStatus = BackupState.working()
    private(set) var cloudIssue: String?
    /// The backup finished, but some prints here couldn't be read.
    private(set) var cloudGaps: String?
    private(set) var folderGaps: String?

    private static func gaps(_ count: Int, cameras: Bool) -> String? {
        let bag = "Your cameras couldn’t be backed up this time. HandMeDown will try again."
        guard count > 0 else { return cameras ? bag : nil }
        if cameras { return (count == 1 ? "1 item" : "\(count) items") + " couldn’t be checked. " + bag }
        return count == 1 ? "1 item couldn’t be checked. Everything else is backed up. Restoring an earlier backup may repair it."
            : "\(count) items couldn’t be checked. Everything else is backed up. Restoring an earlier backup may repair them."
    }

    /// What the last restore did for the camera bag.
    private(set) var bagRestore: BagRestore?
    /// Goes up when cameras have been put back, so the bag in hand can take them in.
    private(set) var bagArrivals = 0
    private let installKey = "drawer.install.v1"

    /// Nil for a scratch drawer, which must never speak for the real bag.
    private func cameraBackup() -> CameraBackup? {
        guard PhotoLibrary.scratchDirectory == nil, let vendor = UIDevice.current.identifierForVendor else { return nil }
        let install = defaults.string(forKey: installKey).flatMap(UUID.init(uuidString:)) ?? UUID()
        defaults.set(install.uuidString, forKey: installKey)
        return CameraBackup(owner: CameraBackup.owner(vendor: vendor, install: install), memory: .current(), shelf: .current)
    }

    /// A camera was built or thrown away.
    func camerasChanged(_ library: PhotoLibrary) {
        settling?.cancel()
        backUpCloud(library)
        refresh(library)
    }

    private var settling: Task<Void, Never>?

    /// A draft was left, or a camera tuned or put away. Several changes in a row make one backup.
    func setupChanged(_ library: PhotoLibrary) {
        guard PhotoLibrary.scratchDirectory == nil else { return }
        settling?.cancel()
        settling = Task(priority: .utility) {
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            camerasChanged(library)
        }
    }
    var cloudEnabled: Bool { account != nil }
    var staging: Bool { cloudWorker != nil }

    func setCloud(_ enable: Bool, library: PhotoLibrary) {
        cloudWorker?.cancel()
        confirmation?.cancel()
        cloudStatus = .working()
        cloudIssue = nil
        cloudGaps = nil
        needsPass = false
        pendingCheck = false
        lastCloudBackup = nil
        defaults.removeObject(forKey: confirmedKey)
        account = enable ? DrawerCloud.current : nil
        defaults.set(account?.identity, forKey: accountKey)
        if enable {
            guard account != nil else {
                cloudIssue = "Sign in to iCloud and turn on iCloud Drive in Settings, then try again."
                return
            }
            backUpCloud(library)
        }
    }

    func identityChanged(_ library: PhotoLibrary) {
        cloudWorker?.cancel()
        confirmation?.cancel()
        cloudStatus = .working()
        cloudIssue = nil
        if account != nil { backUpCloud(library) }
    }

    private func cloudError(_ error: Error) {
        switch error {
        case DrawerArchive.Failure.empty: cloudStatus = .empty
        case DrawerCloud.Problem.account:
            cloudIssue = "Backup paused. Return to your previous Apple Account, or switch backup off and on to use this account."
        default: cloudIssue = "Backup paused. Check your connection and iCloud storage."
        }
    }

    // Keep a single visible progress state as the app moves between screens.
    // A new capture invalidates the old checkmark immediately.
    func backUpCloud(_ library: PhotoLibrary, verify: Bool = false, changed: Bool = false) {
        guard account != nil else { return }
        if changed || verify {
            confirmation?.cancel()
            switch cloudStatus {
            case .working: break
            case .empty, .saved: cloudStatus = .working()
            }
        }
        pendingCheck = pendingCheck || verify
        needsPass = true
        guard active, !restoring, cloudWorker == nil else { return }
        cloudWorker = Task(priority: .utility) {
            defer {
                cloudWorker = nil
                if needsPass && active && !restoring { backUpCloud(library) }
            }
            while needsPass && active && !restoring && !Task.isCancelled, let account {
                confirmation?.cancel()
                cloudIssue = nil
                var check = false
                do {
                    try await Task.sleep(for: .milliseconds(650))
                    guard active && !restoring else { break }
                    // Changes during the debounce are included in this snapshot.
                    needsPass = false
                    check = pendingCheck
                    pendingCheck = false
                    let upload = try await cloud.stage(account, library: library, verify: check, cameras: cameraBackup())
                    let missed = await cloud.camerasMissed
                    try Task.checkCancellation()
                    guard !needsPass, active, !restoring else { continue }
                    cloudGaps = Self.gaps(upload.unreadable, cameras: missed)
                    watchUpload(upload, account: account)
                } catch {
                    // A full check cut short by stopping a restore is still owed.
                    if Task.isCancelled && restoring { pendingCheck = pendingCheck || check }
                    if !Task.isCancelled && !needsPass { cloudError(error) }
                }
            }
        }
    }

    private func watchUpload(_ snapshot: DrawerCloud.Upload, account: DrawerCloud) {
        confirmation = Task(priority: .utility) {
            var upload = snapshot
            var unchanged = 0
            do {
                while active && !Task.isCancelled {
                    let (next, progress) = try await cloud.progress(upload, account: account)
                    try Task.checkCancellation()
                    guard active else { return }
                    if progress.complete {
                        lastCloudBackup = upload.created
                        defaults.set(upload.created, forKey: confirmedKey)
                        cloudStatus = .saved(upload.created)
                        return
                    }
                    upload = next
                    if cloudStatus == .working(progress) {
                        unchanged += 1
                    } else {
                        cloudStatus = .working(progress)
                        unchanged = 0
                    }
                    // Large videos and offline devices can take a while. Keep
                    // checking while active, backing off if nothing has changed.
                    try await Task.sleep(for: .seconds(unchanged < 5 ? 3 : (unchanged < 10 ? 10 : 30)))
                }
            } catch {
                if !Task.isCancelled { cloudError(error) }
            }
        }
    }

    func cloudVersions() async throws -> (DrawerCloud, [String]) {
        guard let current = DrawerCloud.current else { throw DrawerCloud.Problem.account }
        return (current, try await cloud.cloudVersions(current))
    }

    /// Cameras can be backed up before there are any prints, here or on another device.
    func cloudCameras(_ account: DrawerCloud) async -> (found: Bool, others: Bool) {
        guard let owners = try? await cloud.cameraOwners(account) else { return (false, false) }
        let own = cameraBackup()?.owner
        return (!owners.isEmpty, owners.contains { $0 != own })
    }

    func includesOthers(_ versions: [String]) async -> Bool { await cloud.includesOthers(versions) }

    /// When it was made and what it holds. Nil if that backup hasn't arrived or can't be read.
    func summary(for name: String) async -> DrawerArchive.Summary? {
        if let known = summaries[name] { return known }
        let summary: DrawerArchive.Summary?
        switch source {
        case .folder(let bookmark): summary = try? await archive.summary(bookmark, index: name)
        case .cloud(let account): summary = try? await cloud.summary(account, index: name)
        case nil: summary = nil
        }
        summaries[name] = summary
        return summary
    }

    func browseCloud(_ account: DrawerCloud, versions: [String]) {
        source = .cloud(account)
        self.versions = versions
    }

    private init() {
        account = defaults.data(forKey: accountKey).map(DrawerCloud.init(identity:))
        lastCloudBackup = defaults.object(forKey: confirmedKey) as? Date
        if let data = defaults.data(forKey: destinationKey) {
            destination = try? JSONDecoder().decode(Destination.self, from: data)
            if destination == nil { backupNote = "Choose your backup folder again." }
        }
        lastBackup = defaults.object(forKey: lastKey) as? Date
        unfinished = defaults.data(forKey: unfinishedKey).flatMap { try? JSONDecoder().decode(Unfinished.self, from: $0) }
    }

    private var expiryTask: Task<Void, Never>?

    private func scheduleExpiry(_ library: PhotoLibrary) {
        expiryTask?.cancel()
        guard active else { return }
        expiryTask = Task(priority: .utility) {
            // Let a burst of shots finish. Each change restarts this wait.
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            while !Task.isCancelled && active {
                do {
                    let contents = try await library.recentlyDeleted()
                    guard let oldest = contents.last else { return }
                    // One past its time is only still here because the phone's date can't be believed yet.
                    let left = oldest.change.expiry.timeIntervalSinceNow
                    try await Task.sleep(for: .seconds(left > 0 ? max(1, left) : 3600))
                    try Task.checkCancellation()
                    _ = try await library.recentlyDeleted()
                    backUpCloud(library, changed: true)
                } catch { return }
            }
        }
    }

    func observe(_ library: PhotoLibrary) async {
        let changes = await library.changes()
        for await _ in changes {
            scheduleExpiry(library)
            backUpCloud(library, changed: true)
            refresh(library)
        }
    }

    func foreground(_ isActive: Bool, library: PhotoLibrary) {
        active = isActive
        scheduleExpiry(library)
        if active {
            settlePhotos()
            backUpCloud(library)
            refresh(library)
        } else {
            confirmation?.cancel()
        }
    }

    /// One worker across folds and repeated activations. Changes during a pass
    /// schedule one more pass. The camera never waits for the cloud or PhotoKit.
    func refresh(_ library: PhotoLibrary, verifyFiles: Bool = false) {
        verify = verify || verifyFiles
        again = true
        guard active, worker == nil, !restoring else { return }
        worker = Task(priority: .utility) {
            defer {
                worker = nil
                busy = false
                if again && active && !restoring { refresh(library) }
            }
            while again && active && !restoring && !Task.isCancelled {
                again = false
                try? await Task.sleep(for: .milliseconds(550))
                guard active, !Task.isCancelled else { break }
                busy = true
                let queue = PhotoCopies(in: await library.tidyDirectory())
                do {
                    let note = try await queue.drain(library: library, consent: CopyChoice.consent)
                    let refused = note == PhotoSaveResult.noAccess.message
                    photosRefused = refused || (photosRefused && choice == .off)
                    photosNote = refused ? nil : note
                }
                catch is CancellationError {}
                catch { photosNote = "Some Photos copies are waiting. Try again." }
                if defaults.bool(forKey: "drawer.photos.queueError") {
                    photosNote = "A Photos copy couldn’t be queued. Check your recent shots and save any missing copies manually."
                }
                guard let destination, active, !Task.isCancelled else { continue }
                let check = verify
                verify = false
                do {
                    let saved = try await archive.save(library: library, bookmark: destination.bookmark,
                                                       name: destination.folder, verify: check,
                                                       cameras: cameraBackup())
                    let missed = await archive.camerasMissed
                    guard self.destination?.folder == destination.folder else { continue }
                    lastBackup = .now
                    defaults.set(lastBackup, forKey: lastKey)
                    backupNote = nil
                    folderGaps = Self.gaps(saved.unreadable, cameras: missed)
                } catch {
                    let missed = await archive.camerasMissed
                    guard self.destination?.folder == destination.folder else { continue }
                    // Cut short by stopping a restore, which starts another pass.
                    if Task.isCancelled { verify = verify || check; continue }
                    if let failure = error as? DrawerArchive.Failure, failure == .empty {
                        backupNote = nil
                        // Somebody can build a camera before taking a picture.
                        folderGaps = Self.gaps(0, cameras: missed)
                    } else {
                        backupNote = "Backup paused. Check folder access, connection and free space, then try again."
                    }
                }
            }
        }
    }

    func setPhotos(_ value: CopyChoice, library: PhotoLibrary) async {
        guard !requesting, value != choice else { return }
        requesting = true
        defer { requesting = false }
        if value != .off {
            let access = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard access == .authorized || access == .limited else {
                wanted = value
                photosRefused = true
                return
            }
        }
        turnPhotos(value)
        photosNote = nil
        defaults.removeObject(forKey: "drawer.photos.queueError")
        refresh(library)
    }

    private func turnPhotos(_ value: CopyChoice) {
        value.set()
        choice = value
        wanted = nil
        photosRefused = false
        defaults.removeObject(forKey: PhotosRequest.key)
    }

    func openPhotosSettings() {
        if let wanted {
            defaults.set(try? JSONEncoder().encode(PhotosRequest(choice: wanted, asked: .now)), forKey: PhotosRequest.key)
        }
        OrientationLock.openSettings()
    }

    /// Back from Settings with access allowed: turn on what was asked for before leaving.
    private func settlePhotos() {
        guard let data = defaults.data(forKey: PhotosRequest.key) else { return }
        guard let request = try? JSONDecoder().decode(PhotosRequest.self, from: data), request.stands() else {
            defaults.removeObject(forKey: PhotosRequest.key)
            return
        }
        let access = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        if access == .authorized || access == .limited { turnPhotos(request.choice) }
    }

    /// The sheet has closed with these switches still off. There is nothing left to warn about.
    func forgetRefusals() {
        if !cloudEnabled { cloudIssue = nil }
        if choice == .off { photosRefused = false }
        if !restoring { restoreNote = nil }
        wanted = nil
    }

    /// The person has checked Photos. Clear the warning without touching copies still waiting.
    func dismissPhotosNote(_ library: PhotoLibrary) async {
        let queue = PhotoCopies(in: await library.tidyDirectory())
        guard !busy else { return }
        do {
            try queue.forgetInterrupted()
            defaults.removeObject(forKey: "drawer.photos.queueError")
            photosNote = nil
        } catch { photosNote = "Couldn’t clear that yet. Try again." }
        refresh(library)
    }

    func connect(_ url: URL, library: PhotoLibrary) async throws {
        let bookmark = try await archive.connect(url)
        let new = Destination(bookmark: bookmark, folder: "HandMeDown-" + UUID().uuidString)
        defaults.set(try JSONEncoder().encode(new), forKey: destinationKey)
        destination = new
        lastBackup = nil
        defaults.removeObject(forKey: lastKey)
        backupNote = nil
        refresh(library, verifyFiles: true)
    }

    func stop() {
        destination = nil
        defaults.removeObject(forKey: destinationKey)
        defaults.removeObject(forKey: lastKey)
        lastBackup = nil
        backupNote = nil
        folderGaps = nil
        if busy { worker?.cancel() }
    }

    func browse(_ url: URL) async throws {
        let bookmark = try await archive.connect(url)
        let found: [String]
        do { found = try await archive.versions(bookmark) }
        catch DrawerArchive.Failure.empty {
            guard try await archive.hasCameras(bookmark) else { throw DrawerArchive.Failure.empty }
            found = []
        }
        source = .folder(bookmark)
        versions = found
    }

    /// With no date chosen: everything in iCloud, or the newest backup in a folder. A folder
    /// keeps no record of deletions, so combining its dates would bring back deleted prints.
    func restore(_ name: String?, library: PhotoLibrary) async throws -> Int {
        guard let source, !restoring else { throw DrawerArchive.Failure.inaccessible }
        restoring = true
        restoreStep = nil
        bagRestore = nil
        restoreNote = nil
        switch source {
        case .folder(let bookmark): setUnfinished(Unfinished(bookmark: bookmark, index: name ?? versions.first))
        case .cloud: setUnfinished(Unfinished(bookmark: nil, index: name))
        }
        // A locked phone stops the restore until it is opened again.
        ScreenAwake.keep(true, for: .restore)
        confirmation?.cancel()
        defer {
            ScreenAwake.keep(false, for: .restore)
            setUnfinished(nil)
            restoring = false
            restoreStep = nil
            restoreTask = nil
            backUpCloud(library, changed: true)
            refresh(library)
        }
        let report: @Sendable (DrawerArchive.Step) async -> Void = { [weak self] step in await self?.show(step) }
        // Kept here, so that a fold, which replaces the sheet, can't leave it without its Stop button.
        let work = Task<Int, Error> {
            // Let a backup pass finish first. Stopping ends that pass too, so it never has to wait.
            await worker?.value
            await cloudWorker?.value
            try Task.checkCancellation()
            // Cameras come first. They are tiny, and a long wait for videos must not cost them.
            let bag = try await bringCameras(from: source, index: name)
            do {
                switch source {
                case .folder(let bookmark):
                    guard let index = name ?? versions.first else { throw DrawerArchive.Failure.empty }
                    return try await archive.restore(bookmark, index: index, library: library, progress: report)
                case .cloud(let account):
                    return try await cloud.restoreCloud(account, index: name, library: library, progress: report)
                }
            } catch DrawerArchive.Failure.empty where bag {
                return 0
            }
        }
        restoreTask = work
        let result = await work.result
        // Whatever arrived, even if some didn't, the cameras that took it should look it.
        if PhotoLibrary.scratchDirectory == nil, let records = try? await library.checkedRecords() {
            Wear.catchUp(taken: Wear.taken(in: records))
        }
        if PhotoLibrary.scratchDirectory == nil {
            switch source {
            case .folder: Wear.catchUp(taken: await archive.picturesTaken)
            case .cloud: Wear.catchUp(taken: await cloud.picturesTaken)
            }
        }
        return try result.get()
    }

    private func setUnfinished(_ value: Unfinished?) {
        unfinished = value
        if let value, let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: unfinishedKey) }
        else { defaults.removeObject(forKey: unfinishedKey) }
    }

    func forgetUnfinished() { if !restoring { setUnfinished(nil) } }

    /// Carries on with a restore the app was closed in the middle of. What is already here is passed over.
    func continueRestore(_ library: PhotoLibrary) async {
        guard let unfinished, !restoring else { return }
        do {
            if let bookmark = unfinished.bookmark {
                source = .folder(bookmark)
                versions = unfinished.index.map { [$0] } ?? []
            } else {
                let (account, names) = try await cloudVersions()
                browseCloud(account, versions: names)
            }
        } catch {
            restoreNote = "Couldn’t reach your backup. Try again when you’re online and signed in to iCloud."
            return
        }
        await restoreAndSay(unfinished.index, library: library)
    }

    /// Restores, and leaves word of how it went.
    func restoreAndSay(_ name: String?, library: PhotoLibrary) async {
        var note: String?
        do {
            let added = try await restore(name, library: library)
            note = added == 0 ? "Nothing to restore. Items you deleted in the last 30 days are in Recently Deleted."
                : "Restored \(added) missing \(added == 1 ? "item" : "items")."
            if added == 0, bagRestore?.words != nil { note = nil }
        } catch DrawerArchive.Failure.full(let added) {
            note = "Your \(UIDevice.current.model) is full. Restored \(added) \(added == 1 ? "item" : "items"). Free up space, then restore again to get the rest."
        } catch DrawerArchive.Failure.incomplete(let added, let missing) {
            note = "Restored \(added) \(added == 1 ? "item" : "items"). \(missing) \(missing == 1 ? "wasn’t" : "weren’t") available. Large videos can take a while to download. Try again later to get the rest."
        } catch DrawerArchive.Failure.unread(let added, let missing) {
            let late = missing == 0 ? "" : "\(missing) \(missing == 1 ? "wasn’t" : "weren’t") available yet. "
            note = "Restored \(added) \(added == 1 ? "item" : "items"). \(late)Some older backups are still coming down from iCloud. Try again later in case there’s more."
        } catch DrawerArchive.Failure.skipped(let added, let missing) {
            let late = missing == 0 ? "" : "\(missing) \(missing == 1 ? "wasn’t" : "weren’t") available yet. Try again later to get the rest. "
            note = "Restored \(added) \(added == 1 ? "item" : "items"). \(late)One of your backups couldn’t be read, so something may still be missing."
        } catch DrawerCloud.Problem.downloading {
            note = "Your backup is still coming down from iCloud. Try again in a few minutes."
        } catch is CancellationError {
            note = "Restore stopped. What arrived is in your drawer, and you can get the rest any time."
        } catch {
            note = "Restore stopped. Check the files and available space. Items already restored are safe to retry."
        }
        if let bag = bagRestore?.words { note = note.map { $0 + " " + bag } ?? bag }
        restoreNote = note
    }

    /// Whether this backup had anything to say about cameras. Trouble here never stops the prints.
    private func bringCameras(from source: Source, index: String?) async throws -> Bool {
        let shelf = CameraShelf.current, own = cameraBackup()?.owner
        var report: BagRestore
        do {
            switch source {
            case .folder(let bookmark): report = try await archive.restoreCameras(bookmark, index: index, to: shelf, own: own)
            case .cloud(let account): report = try await cloud.restoreCameras(account, index: index, to: shelf, own: own)
            }
        } catch is CancellationError { throw CancellationError() }
        catch DrawerCloud.Problem.account { throw DrawerCloud.Problem.account }
        catch {
            bagRestore = BagRestore(incomplete: true)
            return false
        }
        // A scratch drawer has a bag of its own but shares its settings with the real one.
        if PhotoLibrary.scratchDirectory == nil {
            for memory in report.memories where memory.add(arrived: report.cameras) { report.settings = true }
            Finds.shared.reload()
            CameraDefaults.shared.reload()
        }
        bagRestore = report
        if report.changed { bagArrivals += 1 }
        return report.found
    }

    /// What has already arrived stays.
    func stopRestoring() {
        guard restoring else { return }
        restoreTask?.cancel()
        // A restore may still be waiting for these. They start again once it has ended.
        worker?.cancel()
        cloudWorker?.cancel()
    }

    private func show(_ step: DrawerArchive.Step) { restoreStep = step }
}

struct DrawerProtectionSheet: View {
    let library: PhotoLibrary
    let count: Int
    let welcome: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var selecting = false
    @State private var browsing = false
    @State private var loading = false
    @State private var choosingVersion = false
    @State private var version: String?
    @State private var checking = false
    @State private var found: (DrawerCloud, [String])?
    @State private var discoveryNote: String?
    @State private var refreshID = 0
    /// iCloud holds backups from another device, or from before the app was reinstalled.
    @State private var elsewhere = false
    @State private var confirmingAll = false

    private func checkCloud() async {
        checking = true
        // A newer check may have taken over by the time a cancelled one ends.
        defer { if !Task.isCancelled { checking = false } }
        discoveryNote = nil
        do {
            // A new phone can take a moment to hear about files already in iCloud.
            // One with prints in its drawer has most likely been here a while.
            let looks = count == 0 ? 5 : 2
            for look in 1...looks {
                let result = try await center.cloudVersions()
                let others = await center.includesOthers(result.1)
                let cameras = await center.cloudCameras(result.0)
                try Task.checkCancellation()
                if !result.1.isEmpty || cameras.found {
                    found = result
                    elsewhere = others || cameras.others
                    return
                }
                found = nil
                elsewhere = false
                if look < looks { try await Task.sleep(for: .seconds(2)) }
            }
            discoveryNote = "No iCloud backup found yet. If you’ve made one before, it can take a few minutes to appear."
        } catch {
            guard !Task.isCancelled else { return }
            found = nil
            elsewhere = false
            if case DrawerCloud.Problem.account = error {
                discoveryNote = "Sign in to iCloud and turn on iCloud Drive to look for a backup."
            } else {
                discoveryNote = "Couldn’t check iCloud. Try again when you’re online."
            }
        }
    }

    /// Someone who may be on a new phone should never have to go looking for this.
    private var showsSearch: Bool { count == 0 || center.lastCloudBackup == nil || elsewhere }

    private static func date(of version: String) -> Date {
        Date(timeIntervalSince1970: Double(version.split(separator: "-")[1]) ?? 0)
    }

    @ViewBuilder private var searchRows: some View {
        if let (account, versions) = found {
            VStack(alignment: .leading, spacing: 4) {
                Button("Restore everything") {
                    center.browseCloud(account, versions: versions)
                    confirmingAll = true
                }
                .buttonStyle(.borderless)
                .fontWeight(.semibold)
                // A phone whose date was wrong can have dated a backup in the future. Better to say nothing.
                if let newest = versions.first, Self.date(of: newest) < Date.now.addingTimeInterval(86_400) {
                    Text("Last iCloud backup \(Self.date(of: newest).formatted(date: .abbreviated, time: .shortened))")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
        } else if checking {
            HStack(spacing: 10) {
                ProgressView()
                Text("Looking for your backup…").foregroundStyle(.secondary)
            }
        } else if let discoveryNote {
            Text(discoveryNote).font(.subheadline).foregroundStyle(.secondary)
            Button("Check again") { refreshID += 1 }
        }
    }

    private func restore(_ name: String?) {
        message = nil
        Task { await center.restoreAndSay(name, library: library) }
    }

    private func icon(_ symbol: String, color: Color) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 19, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: 38, height: 38)
            .background(color.gradient, in: RoundedRectangle(cornerRadius: 10))
            .accessibilityHidden(true)
    }

    @ViewBuilder private var backupLabel: some View {
        if !center.cloudEnabled {
            Text("Keep a copy of your prints, videos and cameras.")
        } else if center.cloudIssue == nil {
            switch center.cloudStatus {
            case .empty:
                Text("Ready for your first shot.")
            case .working(let progress):
                if let progress {
                    Text(progress.label).monospacedDigit()
                    ProgressView(value: progress.fraction)
                        .tint(.blue)
                        .accessibilityLabel("Drawer backup")
                        .accessibilityValue("\(progress.uploaded) of \(progress.total) items uploaded")
                } else {
                    Text("Backing up…")
                    ProgressView().progressViewStyle(.linear).tint(.blue)
                }
            case .saved(let date):
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        savedLabel
                        Text(date, format: .relative(presentation: .named))
                    }
                    savedLabel
                }
            }
        }
    }

    private var savedLabel: some View {
        Label("Backed up", systemImage: "checkmark.circle.fill")
            .labelStyle(.titleAndIcon)
            .fontWeight(.semibold)
            .foregroundStyle(.green)
    }

    private var iCloudSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Toggle(isOn: Binding(
                    get: { center.cloudEnabled },
                    set: { center.setCloud($0, library: library) }
                )) {
                    HStack(spacing: 12) {
                        icon("icloud.fill", color: .blue)
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Back up to iCloud").font(.headline)
                            backupLabel.font(.subheadline).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .accessibilityLabel("Back up to iCloud")
                .accessibilityHint(backupLabelText)
                if let gaps = center.cloudGaps { Text(gaps).font(.subheadline).foregroundStyle(.orange) }
                if let issue = center.cloudIssue {
                    Text(issue).font(.subheadline).foregroundStyle(.orange)
                    if center.cloudEnabled {
                        Button("Try again") { center.backUpCloud(library) }.buttonStyle(.borderless)
                    }
                }
            }
            .padding(.vertical, 6)
        } footer: {
            Text("Includes cameras you built and unfinished drafts.")
        }
    }

    private var backupLabelText: String {
        guard center.cloudEnabled else { return "Keep a copy of your prints, videos and cameras." }
        if let issue = center.cloudIssue { return issue }
        switch center.cloudStatus {
        case .empty: return "Ready for your first shot."
        case .saved: return "Backed up"
        case .working(let progress):
            guard let progress else { return "Backing up" }
            return progress.label
        }
    }

    private var photosSection: some View {
        Section {
            Picker(selection: Binding(get: { center.choice }, set: { value in
                Task { await center.setPhotos(value, library: library) }
            })) {
                ForEach(CopyChoice.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            } label: {
                HStack(spacing: 12) {
                    icon("photo.stack.fill", color: .indigo)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Save to Photos").font(.headline)
                        Text("New shots only").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }
            .pickerStyle(.menu)
            if center.photosRefused {
                Text("HandMeDown can’t add to Photos yet. Allow it in Settings.").foregroundStyle(.orange)
                Button("Open Settings") { center.openPhotosSettings() }
            }
            if let note = center.photosNote {
                Text(note).foregroundStyle(.orange)
                Button("Retry Photos copies") { center.refresh(library) }.disabled(center.busy)
                Button("I’ve checked Photos") { Task { await center.dismissPhotosNote(library) } }.disabled(center.busy)
            }
        }
    }

    @ViewBuilder private var activity: some View {
        if waiting || message != nil || center.restoreNote != nil || center.restoreUnfinished {
            Section {
                if center.restoring {
                    VStack(alignment: .leading, spacing: 8) {
                        if let step = center.restoreStep {
                            Text("Restoring · \(step.done) of \(step.total)").monospacedDigit()
                            ProgressView(value: Double(step.done), total: Double(max(1, step.total)))
                                .accessibilityLabel("Restore")
                                .accessibilityValue("\(step.done) of \(step.total)")
                        } else {
                            Text("Finding what’s missing…")
                            ProgressView().progressViewStyle(.linear)
                        }
                        Text("Keep HandMeDown open. The screen stays on.").font(.subheadline).foregroundStyle(.secondary)
                    }
                    Button("Stop") { center.stopRestoring() }
                } else if waiting {
                    HStack {
                        ProgressView()
                        Text("Checking copies…")
                    }
                }
                if let words = message ?? center.restoreNote { Text(words) }
                if center.restoreUnfinished {
                    Text("Your restore didn’t finish. What arrived is in your drawer.")
                    Button("Continue") {
                        message = nil
                        loading = true
                        Task {
                            await center.continueRestore(library)
                            loading = false
                        }
                    }
                    .disabled(waiting)
                    Button("Leave it") { center.forgetUnfinished() }.disabled(waiting)
                }
            }
        }
    }

    private var options: some View {
        Form {
            activity
            Group { optionRows }.disabled(waiting)
        }
        .navigationTitle("Restore & options")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private var optionRows: some View {
        Section {
            NavigationLink {
                RecentlyDeletedView(library: library)
            } label: {
                Label("Recently Deleted", systemImage: "trash")
            }
        } footer: {
            Text("Recover photos and videos for 30 days, even without iCloud.")
        }
        Section {
            if let last = center.lastCloudBackup {
                LabeledContent("Last backup", value: last.formatted(date: .abbreviated, time: .shortened))
            }
            if center.cloudEnabled {
                Button("Back up now") { center.backUpCloud(library, verify: true) }
                    .disabled(center.staging)
            }
            searchRows
            if let (account, versions) = found {
                if !versions.isEmpty {
                    Button("Choose an earlier date…") {
                        center.browseCloud(account, versions: versions)
                        choosingVersion = true
                    }
                }
                Button("Check for newer backups") { refreshID += 1 }.disabled(checking)
            }
        } header: {
            Text("iCloud")
        } footer: {
            Text("While HandMeDown is open, it backs up originals, videos, edits and locations. It also keeps cameras you built, unfinished drafts, how you’ve set up your cameras and the ones you’ve found. This uses your iCloud storage. Deleted items stay recoverable for 30 days. If you turn backup off, what’s already in iCloud stays there, even photos you delete later.")
        }
        Section {
            DisclosureGroup(center.enabled ? "Folder backups · On" : "Folder backups") {
                if center.enabled {
                    if let last = center.lastBackup {
                        LabeledContent("Last folder check", value: last.formatted(date: .abbreviated, time: .shortened))
                    }
                    Button("Back up to folder now") { center.refresh(library, verifyFiles: true) }
                        .disabled(center.busy)
                    if center.backupNote != nil {
                        Button("Choose another folder…") { browsing = false; selecting = true }
                    }
                    Button("Stop folder backups", role: .destructive) { center.stop() }
                } else {
                    Button("Choose a backup folder…") { browsing = false; selecting = true }
                }
                if let gaps = center.folderGaps { Text(gaps).foregroundStyle(.orange) }
                if let note = center.backupNote { Text(note).foregroundStyle(.orange) }
                Button("Restore from a folder…") { browsing = true; selecting = true }
                Text("Choose a private folder in Files for a separate automatic copy. Older versions stay there. To restore, select the HandMeDown folder inside it.").font(.footnote).foregroundStyle(.secondary)
            }
        } header: { Text("Advanced") }
        Section {
            Text("Photos saves a copy when you shoot. Later edits stay in your drawer. Choose Both for the original and a finished JPEG. Videos save once.")
            Text("Originals can include location and other metadata. Lock Screen shots copy after unlock. Photos may sync through iCloud.")
        } header: { Text("Apple Photos") }
        .font(.subheadline)
    }

    @State private var message: String?
    private let center = DrawerProtection.shared
    private var waiting: Bool { loading || center.restoring || center.requesting }
    @Environment(\.dynamicTypeSize) private var typeSize

    @ViewBuilder private var frontRows: some View {
        if welcome {
            Section {
                Text(count > 0 ? "Your drawer already has \(count) \(count == 1 ? "item" : "items"). Keep a second copy in case you lose your phone or delete the app." :
                     "Your prints live inside HandMeDown. Deleting the app removes its drawer.")
                    .font(.subheadline)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
            }
        }
        if showsSearch { Section { searchRows } }
        iCloudSection
        photosSection
        Section {
            NavigationLink(value: true) {
                HStack {
                    Text("Restore & options")
                    Spacer()
                    if center.backupNote != nil || center.folderGaps != nil {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                            .accessibilityLabel("Folder backup needs attention")
                    } else if center.enabled {
                        Text("Folder backup on").font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                activity
                Group { frontRows }.disabled(waiting)
            }
            .listSectionSpacing(16)
            .navigationDestination(for: Bool.self) { _ in options }
            .navigationTitle(welcome ? "Keep your prints safe" : "Backups & Photos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(welcome && !center.cloudEnabled && !center.enabled && center.choice == .off ? "Not now" : "Done") { dismiss() }
                        .disabled(waiting)
                }
            }
        }
        .task(id: refreshID) { await checkCloud() }
        .onDisappear { center.forgetRefusals() }
        .alert("Restore everything?", isPresented: $confirmingAll) {
            Button("Restore") { restore(nil) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This adds every photo, video and camera you built that’s missing here, from all your devices, and mends any that are damaged. Your edits here stay as they are. Items still in their recovery period go to Recently Deleted.")
        }
        .onChange(of: center.lastCloudBackup) { refreshID += 1 }
        .onReceive(NotificationCenter.default.publisher(for: .NSUbiquityIdentityDidChange)) { _ in refreshID += 1 }
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.height(welcome ? 520 : 440), .large])
        .interactiveDismissDisabled(waiting)
        .fileImporter(isPresented: $selecting, allowedContentTypes: [.folder]) { result in
            guard case .success(let url) = result else { message = "Couldn’t open that folder."; return }
            loading = true
            Task {
                defer { loading = false }
                do {
                    message = nil
                    if browsing {
                        try await center.browse(url)
                        // A folder can hold cameras and no prints yet, so there is no date to choose.
                        if center.versions.isEmpty { restore(nil) } else { choosingVersion = true }
                    } else {
                        try await center.connect(url, library: library)
                    }
                } catch {
                    message = browsing ? "Choose the HandMeDown folder containing the dated backups." : "That folder isn’t available. Try another private folder."
                }
            }
        }
        .sheet(isPresented: $choosingVersion) {
            NavigationStack {
                List(center.versions, id: \.self) { name in
                    Button {
                        version = name
                    } label: {
                        BackupDateRow(date: Self.date(of: name), version: name)
                    }
                }
                .navigationTitle("Restore missing items")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Cancel") { choosingVersion = false } }
                .alert("Restore from this date?", isPresented: Binding(get: { version != nil }, set: { if !$0 { version = nil } })) {
                    Button("Restore") {
                        guard let name = version else { return }
                        choosingVersion = false
                        restore(name)
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("This adds missing items and cameras without replacing current edits. Items still in their recovery period go to Recently Deleted.")
                }
            }
        }
    }
}

/// One dated backup, with what it holds once that has been read.
private struct BackupDateRow: View {
    let date: Date
    let version: String
    @State private var summary: DrawerArchive.Summary?
    @State private var read = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            // After a spell with the clock ahead, the name can say a day that hasn't come yet.
            if read || date <= .now {
                Text((summary?.created ?? date).formatted(date: .abbreviated, time: .shortened))
            } else {
                Text("Checking the date…")
            }
            if let summary { Text(summary.label).font(.subheadline).foregroundStyle(.secondary) }
        }
        .task {
            summary = await DrawerProtection.shared.summary(for: version)
            read = true
        }
    }
}
