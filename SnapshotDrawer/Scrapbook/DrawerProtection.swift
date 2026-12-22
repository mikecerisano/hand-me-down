import SwiftUI
import Photos
import UniformTypeIdentifiers

@MainActor @Observable
final class DrawerProtection {
    static let shared = DrawerProtection()
    private struct Destination: Codable {
        let bookmark: Data
        let folder: String
    }

    private let archive = DrawerArchive()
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
    private(set) var lastBackup: Date?
    private(set) var restoring = false
    private(set) var requesting = false
    private(set) var busy = false
    private(set) var versions = [String]()
    private var source: Source?
    var enabled: Bool { destination != nil }
    var needsAttention: Bool { photosNote != nil || backupNote != nil || cloudIssue != nil || cloudGaps != nil || folderGaps != nil }

    private enum Source {
        case folder(Data)
        case cloud(DrawerCloud)
    }
    private let cloud = DrawerArchive()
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

    private static func gaps(_ count: Int) -> String? {
        guard count > 0 else { return nil }
        return count == 1 ? "1 item couldn’t be checked. Everything else is backed up. Restoring an earlier backup may repair it."
            : "\(count) items couldn’t be checked. Everything else is backed up. Restoring an earlier backup may repair them."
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
                do {
                    try await Task.sleep(for: .milliseconds(650))
                    guard active && !restoring else { break }
                    // Changes during the debounce are included in this snapshot.
                    needsPass = false
                    let check = pendingCheck
                    pendingCheck = false
                    let upload = try await cloud.stage(account, library: library, verify: check)
                    try Task.checkCancellation()
                    guard !needsPass, active, !restoring else { continue }
                    cloudGaps = Self.gaps(upload.unreadable)
                    watchUpload(upload, account: account)
                } catch {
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
                    try await Task.sleep(for: .seconds(max(1, oldest.change.expiry.timeIntervalSinceNow)))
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
                do { photosNote = try await queue.drain(library: library, consent: CopyChoice.consent) }
                catch { photosNote = "Some Photos copies are waiting. Try again." }
                if defaults.bool(forKey: "drawer.photos.queueError") {
                    photosNote = "A Photos copy couldn’t be queued. Check your recent shots and save any missing copies manually."
                }
                guard let destination, active, !Task.isCancelled else { continue }
                let check = verify
                verify = false
                do {
                    let saved = try await archive.save(library: library, bookmark: destination.bookmark,
                                                       name: destination.folder, verify: check)
                    guard self.destination?.folder == destination.folder else { continue }
                    lastBackup = .now
                    defaults.set(lastBackup, forKey: lastKey)
                    backupNote = nil
                    folderGaps = Self.gaps(saved.unreadable)
                } catch {
                    guard self.destination?.folder == destination.folder else { continue }
                    if let failure = error as? DrawerArchive.Failure, failure == .empty {
                        backupNote = nil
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
                photosNote = "Allow HandMeDown to add to Photos in Settings."
                return
            }
        }
        value.set()
        choice = value
        photosNote = nil
        defaults.removeObject(forKey: "drawer.photos.queueError")
        refresh(library)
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
        let found = try await archive.versions(bookmark)
        source = .folder(bookmark)
        versions = found
    }

    func restore(_ name: String, library: PhotoLibrary) async throws -> Int {
        guard let source, !restoring else { throw DrawerArchive.Failure.inaccessible }
        restoring = true
        confirmation?.cancel()
        defer { restoring = false; backUpCloud(library, changed: true); refresh(library) }
        await worker?.value
        await cloudWorker?.value
        switch source {
        case .folder(let bookmark): return try await archive.restore(bookmark, index: name, library: library)
        case .cloud(let account): return try await cloud.restoreCloud(account, index: name, library: library)
        }
    }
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

    private func checkCloud() async {
        checking = true
        defer { checking = false }
        found = nil
        discoveryNote = nil
        do {
            let result = try await center.cloudVersions()
            try Task.checkCancellation()
            if result.1.isEmpty {
                discoveryNote = "No iCloud backups found yet."
            } else {
                found = result
            }
        } catch DrawerCloud.Problem.account {
            discoveryNote = "Requires iCloud Drive."
        } catch {
            if !Task.isCancelled { discoveryNote = "Couldn’t check iCloud. Try again when connected." }
        }
    }

    @ViewBuilder private var restoreButton: some View {
        if let (account, versions) = found {
            Button("Restore from iCloud…") {
                center.browseCloud(account, versions: versions)
                choosingVersion = true
            }
        }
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
            Text("Keep a copy of your whole drawer.")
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
            if count == 0 { restoreButton }
        }
    }

    private var backupLabelText: String {
        guard center.cloudEnabled else { return "Keep a copy of your whole drawer." }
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
            if let note = center.photosNote {
                Text(note).foregroundStyle(.orange)
                Button("Retry Photos copies") { center.refresh(library) }.disabled(center.busy)
                Button("I’ve checked Photos") { Task { await center.dismissPhotosNote(library) } }.disabled(center.busy)
            }
        }
    }

    @ViewBuilder private var activity: some View {
        if waiting {
            HStack {
                ProgressView()
                Text(center.restoring ? "Restoring missing prints…" : "Checking copies…")
            }
        }
        if let message { Text(message) }
    }

    private var options: some View {
        Form {
            activity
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
                restoreButton
                if checking {
                    Text("Looking for backups…").foregroundStyle(.secondary)
                } else if let discoveryNote {
                    Text(discoveryNote).foregroundStyle(.secondary)
                }
                Button("Check for iCloud backups") { refreshID += 1 }.disabled(checking)
            } header: {
                Text("iCloud")
            } footer: {
                Text("While HandMeDown is open, it backs up originals, videos, edits and locations. It doesn’t include your camera bag, Workshop drafts, camera tuning or the cameras you’ve found. This uses your iCloud storage. Deleted items stay recoverable for 30 days. Turning backup off stops updates, including removals.")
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
        .disabled(waiting)
        .navigationTitle("Restore & options")
        .navigationBarTitleDisplayMode(.inline)
    }

    @State private var message: String?
    private let center = DrawerProtection.shared
    private var waiting: Bool { loading || center.restoring || center.requesting }
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        NavigationStack {
            Form {
                if welcome {
                    Section {
                        Text(count > 0 ? "Your drawer already has \(count) \(count == 1 ? "item" : "items"). Keep a second copy in case you lose your phone or delete the app." :
                             "Your prints live inside HandMeDown. Deleting the app removes its drawer.")
                            .font(.subheadline)
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets())
                    }
                }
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
                activity
            }
            .listSectionSpacing(16)
            .disabled(waiting)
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
        .onChange(of: center.lastCloudBackup) { refreshID += 1 }
        .onReceive(NotificationCenter.default.publisher(for: .NSUbiquityIdentityDidChange)) { _ in refreshID += 1 }
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.height(welcome ? 440 : 370), .large])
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
                        choosingVersion = true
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
                        let stamp = Double(name.split(separator: "-")[1]) ?? 0
                        Text(Date(timeIntervalSince1970: stamp).formatted(date: .abbreviated, time: .standard))
                    }
                }
                .navigationTitle("Restore missing items")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Cancel") { choosingVersion = false } }
                .alert("Restore from this date?", isPresented: Binding(get: { version != nil }, set: { if !$0 { version = nil } })) {
                    Button("Restore") {
                        guard let name = version else { return }
                        choosingVersion = false
                        Task {
                            do {
                                let added = try await center.restore(name, library: library)
                                message = added == 0 ? "Nothing to restore. Items you deleted in the last 30 days are in Recently Deleted."
                                    : "Restored \(added) missing \(added == 1 ? "item" : "items")."
                            } catch DrawerArchive.Failure.incomplete(let added, let missing) {
                                message = "Restored \(added) \(added == 1 ? "item" : "items"). \(missing) \(missing == 1 ? "wasn’t" : "weren’t") available. Large videos can take a while to download. Try again later to get the rest."
                            } catch {
                                message = "Restore stopped. Check the files and available space. Items already restored are safe to retry."
                            }
                        }
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("This adds missing items without replacing current edits. Items still in their recovery period go to Recently Deleted.")
                }
            }
        }
    }
}
