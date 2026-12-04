import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The drawer's small prints, kept between openings: in memory while the app runs, and on disk between
/// runs. Without it every opening of the drawer developed every picture again, and they popped in one by one.
@MainActor enum PrintCache {
    private static var held: [String: CGImage] = [:]
    private static var order: [String] = []
    /// Each is about a megabyte and a half once drawn.
    private static let most = 110

    private static let folder: URL = {
        let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appending(path: "Prints")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    /// Everything that changes how a print looks. A print edited or reprinted is a different print.
    nonisolated static func key(_ record: PhotoRecord) -> String {
        // The build is part of it: a new version may draw the same look differently.
        let words = "\(build) \(record.id.uuidString) \(record.lookID) \(String(describing: record.edits)) \(record.dateStampOn) \(record.flashFired)"
        // A plain, stable hash: file names must be the same from one run to the next.
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in words.utf8 { hash = (hash ^ UInt64(byte)) &* 1_099_511_628_211 }
        return "\(record.id.uuidString)-\(String(hash, radix: 16))"
    }

    private nonisolated static let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""

    static func image(for record: PhotoRecord) -> CGImage? { held[key(record)] }

    /// From memory, or failing that from disk.
    static func find(_ record: PhotoRecord) async -> CGImage? {
        let key = key(record)
        if let image = held[key] { return image }
        let file = folder.appending(path: key + ".jpg")
        let read = await Task.detached(priority: .userInitiated) { () -> Kept? in
            guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else { return nil }
            return Kept(image: image)
        }.value
        if let read { hold(read.image, key) }
        return read?.image
    }

    static func keep(_ image: CGImage, for record: PhotoRecord) {
        let key = key(record)
        hold(image, key)
        let file = folder.appending(path: key + ".jpg"), kept = Kept(image: image)
        Task.detached(priority: .utility) {
            guard let destination = CGImageDestinationCreateWithURL(file as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return }
            CGImageDestinationAddImage(destination, kept.image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
            CGImageDestinationFinalize(destination)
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
        for record in records.prefix(most) { _ = await find(record) }
    }

    private static func hold(_ image: CGImage, _ key: String) {
        if held[key] == nil { order.append(key) }
        held[key] = image
        while order.count > most { held[order.removeFirst()] = nil }
    }

    private struct Kept: @unchecked Sendable { let image: CGImage }
}
