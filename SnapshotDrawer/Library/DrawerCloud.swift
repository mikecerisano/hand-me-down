import Foundation

/// Opt-in is for one Apple Account. A different account must never inherit it.
struct DrawerCloud: Sendable, Equatable {
    let identity: Data
    static var current: Self? {
        guard let token = FileManager.default.ubiquityIdentityToken,
              let data = try? NSKeyedArchiver.archivedData(withRootObject: token, requiringSecureCoding: false)
        else { return nil }
        return Self(identity: data)
    }

    func check() throws {
        try Task.checkCancellation()
        guard let token = FileManager.default.ubiquityIdentityToken else { throw Problem.account }
        if self == Self.current { return }
        if let saved = try? NSKeyedUnarchiver.unarchivedObject(
            ofClasses: [type(of: token) as AnyClass, NSData.self, NSString.self, NSUUID.self], from: identity
        ), token.isEqual(saved) { return }
        throw Problem.account
    }

    enum Problem: Error { case account, unavailable, downloading }

    /// Called only on the archive actor. Keep backups in the app's private
    /// iCloud data area, separate from user-managed folders in Files.
    func folder() throws -> URL {
        try check()
        guard let root = FileManager.default.url(forUbiquityContainerIdentifier: "iCloud.app.snapshotdrawer")
        else { throw Problem.unavailable }
        try check()
        return root.appending(component: "Drawer-v1", directoryHint: .isDirectory)
    }

    struct Progress: Sendable, Equatable {
        let uploaded: Int
        let total: Int
        let indexUploaded: Bool
        var waitingForCloud = false

        var label: String {
            if waitingForCloud { return "\(uploaded) of \(total) · Waiting for iCloud" }
            if uploaded == total { return "Finishing backup…" }
            return "Backing up · \(uploaded) of \(total)"
        }

        var complete: Bool { uploaded == total && indexUploaded }
        // Count the edits/index as the final unit. Never fill the bar early.
        var fraction: Double { complete ? 1 : Double(uploaded) / Double(total + 1) }
    }

    struct Upload: Sendable {
        let created: Date
        let index: String
        let unreadable: Int
        let originals: [String]
        let extra: [String]
        let purges: [DrawerChange]
        private(set) var pending: [String]? = nil
        private var lastActivity: ContinuousClock.Instant?
        private var indexWasUploaded = false

        enum State { case queued, uploading, uploaded }

        init(created: Date, index: String, unreadable: Int = 0, originals: [String], extra: [String] = [], purges: [DrawerChange] = []) {
            self.created = created
            self.index = index
            self.unreadable = unreadable
            self.originals = originals
            self.extra = extra
            self.purges = purges
        }

        /// An index can arrive before the photos or long after them. Poll only
        /// outstanding originals, then recheck the entire snapshot before success.
        mutating func poll(in folder: URL, at now: ContinuousClock.Instant = .now,
                           status: (URL) throws -> State) rethrows -> Progress {
            var transferring = false
            func missing(_ name: String) throws -> Bool {
                let state = try status(folder.appending(component: name))
                if state == .uploading { transferring = true }
                return state != .uploaded
            }
            var hasIndex = try !missing(index)
            for name in extra where try missing(name) { hasIndex = false }
            let candidates = pending ?? originals
            var outstanding = try candidates.filter(missing)
            if hasIndex && outstanding.isEmpty && candidates.count < originals.count {
                outstanding = try originals.filter(missing)
            }
            // iCloud sometimes uploads in batches. Allow brief gaps between
            // files, and keep a large active transfer out of the waiting state.
            if lastActivity == nil || transferring || outstanding.count != candidates.count || hasIndex != indexWasUploaded {
                lastActivity = now
            }
            pending = outstanding
            indexWasUploaded = hasIndex
            let idle = (lastActivity ?? now).duration(to: now)
            return Progress(uploaded: originals.count - outstanding.count, total: originals.count,
                            indexUploaded: hasIndex, waitingForCloud: idle >= .seconds(15))
        }
    }

    func poll(_ upload: inout Upload, in folder: URL) throws -> Progress {
        try check()
        let progress = try upload.poll(in: folder) { url in
            try Task.checkCancellation()
            var fresh = url
            fresh.removeAllCachedResourceValues()
            let status = try fresh.resourceValues(forKeys: [
                .ubiquitousItemIsUploadedKey, .ubiquitousItemIsUploadingKey, .ubiquitousItemUploadingErrorKey
            ])
            if let error = status.ubiquitousItemUploadingError { throw error }
            if status.ubiquitousItemIsUploaded == true { return .uploaded }
            return status.ubiquitousItemIsUploading == true ? .uploading : .queued
        }
        try check()
        return progress
    }

    /// How a restore watches files come down from this account.
    var delivery: DrawerDelivery {
        DrawerDelivery(check: check) { url in
            try? FileManager.default.startDownloadingUbiquitousItem(at: url)
        } state: { url in
            var fresh = url
            fresh.removeAllCachedResourceValues()
            do {
                let values = try fresh.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey, .ubiquitousItemIsDownloadingKey])
                if values.ubiquitousItemDownloadingStatus == .current { return .here }
                return values.ubiquitousItemIsDownloading == true ? .moving : .waiting
            } catch CocoaError.fileReadNoSuchFile {
                let placeholder = url.deletingLastPathComponent().appending(component: "." + url.lastPathComponent + ".icloud")
                return FileManager.default.fileExists(atPath: placeholder.path) ? .waiting : .absent
            } catch { return .waiting }
        }
    }
}

/// How the files of a backup reach this phone.
struct DrawerDelivery: Sendable {
    enum State: Sendable { case here, moving, waiting, absent }
    /// Throws once the account has changed or the restore was stopped.
    let check: @Sendable () throws -> Void
    /// Starts a download without waiting for it.
    let request: @Sendable (URL) -> Void
    let state: @Sendable (URL) -> State
    /// The gap between looks.
    var pause: @Sendable () async throws -> Void = { try await Task.sleep(for: .seconds(1)) }

    /// How long a restore keeps hoping. It counts its own looks, not the clock, so a locked
    /// phone loses no time, and one slow video never shortens the wait for the next file.
    struct Patience {
        /// Looks with nothing arriving or on its way.
        var quiet = 120
        /// The same, when none of the files can even be seen in iCloud.
        var absent = 20
        /// Looks with something on its way that never lands. It carries on for the next try.
        var stalled = 900
        private(set) var idle = 0
        private(set) var sinceArrival = 0

        mutating func keepWaiting(arrived: Bool, moving: Bool, allAbsent: Bool) -> Bool {
            sinceArrival = arrived ? 0 : sinceArrival + 1
            idle = arrived || moving ? 0 : idle + 1
            return idle < (allAbsent ? absent : quiet) && sinceArrival < stalled
        }
    }
}
