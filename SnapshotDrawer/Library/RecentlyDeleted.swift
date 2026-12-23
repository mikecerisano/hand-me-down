import Foundation

/// An explicit change for one immutable original. Never infer a deletion by
/// comparing two device inventories, even when one of them is empty.
struct DrawerChange: Codable, Equatable, Sendable {
    enum Action: String, Codable { case deleted, recovered, purged }
    let id: UUID
    let digest: String
    let ext: String
    let time: Int64
    let action: Action

    var date: Date { Date(timeIntervalSince1970: Double(time) / 1_000_000) }
    var expiry: Date { date.addingTimeInterval(30 * 86_400) }
    var asset: String { "\(id.uuidString)-\(digest).\(ext)" }
    var marker: String { "Change_\(asset)_\(time)_\(action.rawValue).json" }
    var valid: Bool {
        digest.utf8.count == 64 && digest.allSatisfy { $0.isASCII && $0.isHexDigit } &&
        ext.utf8.count <= 16 && !ext.isEmpty && ext.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") } &&
        time > 0 && time < 253_402_300_800_000_000
    }

    init(id: UUID, digest: String, ext: String, date: Date, action: Action) {
        self.id = id
        self.digest = digest
        self.ext = ext
        time = Int64(date.timeIntervalSince1970 * 1_000_000)
        self.action = action
    }

    func changing(to action: Action, at now: Date) -> Self {
        // Whole microseconds, and always past `purging`, even if this clock is behind.
        Self(id: id, digest: digest, ext: ext,
             time: max(Int64(now.timeIntervalSince1970 * 1_000_000), time + 2000), action: action)
    }

    /// Finishing a deletion adds nothing newer than the deletion itself. A photo
    /// recovered on another device in the meantime must still outrank it.
    var purging: Self { Self(id: id, digest: digest, ext: ext, time: time + 1000, action: .purged) }

    private init(id: UUID, digest: String, ext: String, time: Int64, action: Action) {
        self.id = id
        self.digest = digest
        self.ext = ext
        self.time = time
        self.action = action
    }

    /// Reads the name of an original in the backup: its print, contents and format.
    init?(asset: String, date: Date, action: Action) {
        guard let id = UUID(uuidString: String(asset.prefix(36))), asset.count > 102 else { return nil }
        self.init(id: id, digest: String(asset.dropFirst(37).prefix(64)), ext: String(asset.dropFirst(102)), date: date, action: action)
        guard valid, self.asset == asset else { return nil }
    }

    /// Only names matching our exact layout can affect a restore. Remote names
    /// never serve as paths for permanent deletion.
    init?(marker: String) {
        guard marker.hasSuffix(".json"), marker.utf8.count < 180 else { return nil }
        let parts = marker.dropLast(5).split(separator: "_")
        guard parts.count == 4, parts[0] == "Change", parts[1].count > 102,
              let id = UUID(uuidString: String(parts[1].prefix(36))),
              let time = Int64(parts[2]), let action = Action(rawValue: String(parts[3])) else { return nil }
        self.id = id
        self.time = time
        self.action = action
        digest = String(parts[1].dropFirst(37).prefix(64))
        ext = String(parts[1].dropFirst(102))
        guard valid, self.marker == marker else { return nil }
    }
}

/// What the phone's clock said the last time the bin was looked at. Expiry deletes for good, so a date
/// that has leapt ahead of the time that really passed has to hold for another day first.
struct BinClock: Codable, Equatable, Sendable {
    var seen: Date
    var uptime: TimeInterval
    /// When the date was last seen to have leapt.
    var doubted: Date? = nil

    /// Seconds since the phone was started, asleep or not. Changing the date leaves it alone.
    static var uptime: TimeInterval { TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1_000_000_000 }

    mutating func trusts(_ now: Date, uptime running: TimeInterval) -> Bool {
        let day: TimeInterval = 86_400
        let ran = running - uptime
        let restarted = ran < 0
        let leapt = now.timeIntervalSince(seen) - max(0, ran) > day
        seen = now
        uptime = running
        // After a restart nobody can say how long the phone was off. Waiting once is enough.
        if leapt, !restarted || doubted == nil {
            doubted = now
            return false
        }
        guard let since = doubted else { return true }
        // The date has held for a day, or has been put back.
        guard abs(now.timeIntervalSince(since)) >= day else { return false }
        doubted = nil
        return true
    }
}

struct DeletedPrint: Sendable, Identifiable {
    let record: PhotoRecord
    let change: DrawerChange
    let url: URL
    var id: UUID { record.id }
    func daysLeft(at now: Date) -> Int {
        max(0, Int(ceil(change.expiry.timeIntervalSince(now) / 86_400)))
    }
}

struct BinReceipt: Codable, Sendable {
    let change: DrawerChange
    let record: PhotoRecord?

    static func folder(_ root: URL) -> URL { root.appending(path: "RecentlyDeleted") }
    func media(_ root: URL) -> URL { Self.folder(root).appending(component: change.asset) }

    func write(_ root: URL) throws {
        guard change.valid else { throw LibraryError.writeFailed }
        let folder = Self.folder(root)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(component: change.id.uuidString + ".json")
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }

    static func read(_ root: URL, id: UUID) throws -> Self? {
        let url = folder(root).appending(component: id.uuidString + ".json")
        let receipt: Self
        do { receipt = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url)) }
        catch CocoaError.fileReadNoSuchFile { return nil }
        guard receipt.change.id == id, receipt.change.valid else { throw LibraryError.writeFailed }
        return receipt
    }
}
