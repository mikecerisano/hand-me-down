import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import SwiftUI

/// The drawer's small prints, kept between openings: in memory while the app runs, and on disk between
/// runs. Without it every opening of the drawer developed every picture again, and they popped in one by one.
@MainActor enum PrintCache {
    private static var memory = ThumbnailMemory(byteLimit: 32 * 1024 * 1024)
    private static let warmCount = 12

    static func releaseMemory() {
        memory = ThumbnailMemory(byteLimit: memory.byteLimit)
    }

    private static let folder: URL = {
        // Warming a scratch drawer prunes its cache. Keep the real drawer out of that pass.
        let url = (PhotoLibrary.scratchDirectory ?? URL.cachesDirectory).appending(path: "Prints")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    /// Everything that changes how a print looks. A print edited or reprinted is a different print.
    nonisolated static func key(_ record: PhotoRecord, calendar: Calendar = .current) -> String {
        // The build is part of it: a new version may draw the same look differently.
        let stamp = record.dateStampOn
            ? "\(record.capturedAt.timeIntervalSinceReferenceDate) \(DateStamp.text(for: record.capturedAt, calendar: calendar))"
            : "off"
        let fill = record.shouldBalanceBacklight ? " fill" : ""
        // A local rebuild can change a prototype's treatment without
        // advancing the build number. Refresh the flash, grain and optics.
        let recipe = PackCamera(rawValue: record.lookID) != nil ? " pack-6 \(String(describing: record.finderLight))" : (record.flashFired ? " flash-2" : "")
        let words = "\(build) \(record.id.uuidString) \(record.lookID) \(String(describing: record.edits)) \(stamp) \(record.flashFired)\(fill)\(recipe)"
        // A plain, stable hash: file names must be the same from one run to the next.
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in words.utf8 { hash = (hash ^ UInt64(byte)) &* 1_099_511_628_211 }
        return "\(record.id.uuidString)-\(String(hash, radix: 16))"
    }

    private nonisolated static let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""

    /// From memory, or failing that from disk.
    static func find(_ record: PhotoRecord) async -> CGImage? {
        let key = key(record)
        guard !Task.isCancelled else { return nil }
        if let image = memory.image(for: key) { return image }
        let file = folder.appending(path: key + ".jpg")
        let read = await Task.detached(priority: .userInitiated) { () -> Kept? in
            guard FileManager.default.fileExists(atPath: file.path),
                  let source = CGImageSourceCreateWithURL(file as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else { return nil }
            return Kept(image: image)
        }.value
        guard !Task.isCancelled else { return nil }
        if let read { memory.keep(read.image, for: key) }
        return read?.image
    }

    static func keep(_ image: CGImage, for record: PhotoRecord) {
        let key = key(record)
        memory.keep(image, for: key)
        let file = folder.appending(path: key + ".jpg"), kept = Kept(image: image)
        Task.detached(priority: .utility) {
            let jpeg = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(jpeg, UTType.jpeg.identifier as CFString, 1, nil) else { return }
            CGImageDestinationAddImage(destination, kept.image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
            if CGImageDestinationFinalize(destination) {
                try? (jpeg as Data).write(to: file, options: .atomic)
            }
        }
    }

    /// Reads the newest prints back from disk, quietly, and clears out files nothing points at any more.
    /// Never develops anything: that waits for the drawer, so it cannot get in a camera's way.
    static func warm(_ records: [PhotoRecord]) async {
        let wanted = Set(records.map { key($0) + ".jpg" }), folder = folder
        Task.detached(priority: .utility) {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where !wanted.contains(name) {
                try? FileManager.default.removeItem(at: folder.appending(path: name))
            }
        }
        for record in records.prefix(warmCount).reversed() {
            guard !Task.isCancelled else { return }
            _ = await find(record)
        }
    }

    private struct Kept: @unchecked Sendable { let image: CGImage }
}

/// Keeps recently viewed prints within a decoded pixel budget.
struct ThumbnailMemory {
    let byteLimit: Int
    private var images: [String: CGImage] = [:]
    private var order: [String] = []
    private var bytes = 0

    init(byteLimit: Int) { self.byteLimit = byteLimit }

    mutating func image(for key: String) -> CGImage? {
        guard let image = images[key] else { return nil }
        order.removeAll { $0 == key }
        order.append(key)
        return image
    }

    mutating func keep(_ image: CGImage, for key: String) {
        if let previous = images.removeValue(forKey: key) {
            bytes -= previous.bytesPerRow * previous.height
            order.removeAll { $0 == key }
        }
        let cost = image.bytesPerRow * image.height
        guard cost <= byteLimit else { return }
        while bytes + cost > byteLimit {
            let oldestKey = order.removeFirst()
            if let oldest = images.removeValue(forKey: oldestKey) {
                bytes -= oldest.bytesPerRow * oldest.height
            }
        }
        images[key] = image
        order.append(key)
        bytes += cost
    }
}

/// A print keeps its thumbnail while on screen. The shared cache handles return visits.
struct PrintThumbnail<Content: View>: View {
    let record: PhotoRecord
    let model: ScrapbookModel
    @ViewBuilder let content: (CGImage?) -> Content
    @State private var image: CGImage?

    var body: some View {
        content(image)
            .task(id: PrintCache.key(record)) {
                let loaded = await model.thumbnail(for: record)
                guard !Task.isCancelled else { return }
                image = loaded
            }
            .onDisappear { image = nil }
    }
}
