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

    /// Start a download without waiting for it.
    func request(_ url: URL) { try? FileManager.default.startDownloadingUbiquitousItem(at: url) }

    /// `patience` is how long to wait with nothing arriving. A large video that is still
    /// downloading gets ten times that, then carries on in the background for the next try.
    func download(_ url: URL, patience: Duration = .seconds(60)) async throws {
        try check()
        let files = FileManager.default
        var moving = false
        func ready() throws -> Bool {
            var fresh = url
            fresh.removeAllCachedResourceValues()
            let values = try fresh.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey, .ubiquitousItemDownloadingErrorKey,
                                                              .ubiquitousItemIsDownloadingKey])
            if let error = values.ubiquitousItemDownloadingError { throw error }
            moving = values.ubiquitousItemIsDownloading == true
            return values.ubiquitousItemDownloadingStatus == .current
        }
        if try ready() { return }
        try files.startDownloadingUbiquitousItem(at: url)
        let clock = ContinuousClock(), start = clock.now
        var active = start
        while clock.now - active < patience, clock.now - start < patience * 10 {
            try await Task.sleep(for: .milliseconds(500))
            try check()
            if try ready() { return }
            if moving { active = clock.now }
        }
        throw Problem.downloading
    }
}
