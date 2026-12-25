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
    /// The build is part of it: a new version may draw the same look differently.
    nonisolated static func key(_ record: PhotoRecord, calendar: Calendar = .current, build: String = PrintCache.build) -> String {
        "\(drawing(record, calendar: calendar))-\(build)"
    }

    /// The same without the build, so that after an update a print can go on showing what it looked like
    /// before until it has been drawn again.
    nonisolated static func drawing(_ record: PhotoRecord, calendar: Calendar = .current) -> String {
        "\(record.id.uuidString)-\(hash(words(record, calendar: calendar)))"
    }

    /// The last build that named its pictures with the build mixed into the hash. Its pictures are known by
    /// working that name out again, so the update to this naming does not begin with a blank drawer.
    /// Safe to take out, with `former`, once nobody is coming from that build.
    nonisolated static let formerBuild = "202612111275"

    nonisolated static func former(_ record: PhotoRecord, calendar: Calendar = .current) -> String {
        "\(record.id.uuidString)-\(hash("\(formerBuild) \(words(record, calendar: calendar))"))"
    }

    private nonisolated static func words(_ record: PhotoRecord, calendar: Calendar) -> String {
        let stamp = record.dateStampOn
            ? "\(record.capturedAt.timeIntervalSinceReferenceDate) \(DateStamp.text(for: record.stampDate(in: calendar), calendar: calendar))"
            : "off"
        let fill = record.shouldBalanceBacklight ? " fill" : ""
        // A local rebuild can change a prototype's treatment without
        // advancing the build number. Refresh the flash, grain and optics.
        let recipe = PackCamera(rawValue: record.lookID) != nil || record.finderLight?.solved == true ? " pack-6 \(String(describing: record.finderLight))" : (record.flashFired ? " flash-2" : "")
        // Nothing is added for earlier prints, so their pictures are found under the names they have.
        let film = record.film.flatMap { $0 >= 2 || (record.printLook.remade && record.printLook.filmSince == 1) ? " film-\($0)\($0 >= 2 ? "d" : "")" : nil } ?? ""
        return "\(record.id.uuidString) \(record.lookID) \(String(describing: record.edits)) \(stamp) \(record.flashFired)\(fill)\(recipe)\(film)"
    }

    /// A plain, stable hash: file names must be the same from one run to the next.
    private nonisolated static func hash(_ words: String) -> String {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in words.utf8 { hash = (hash ^ UInt64(byte)) &* 1_099_511_628_211 }
        return String(hash, radix: 16)
    }

    nonisolated static let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""

    /// The long side, in pixels, of what a print lying small is shown from. A drawer pinched right down has
    /// well over a hundred prints out at once, and each holds its picture for as long as it is there.
    nonisolated static let smallEdge = 384

    /// Whether a print this long on screen, in points, loses nothing by being shown from the small picture.
    nonisolated static func isSmall(_ longest: CGFloat, scale: CGFloat) -> Bool { longest * scale <= CGFloat(smallEdge) }

    private static func smallKey(_ key: String) -> String { key + " small" }

    /// From memory, or failing that from disk.
    static func find(_ record: PhotoRecord, small: Bool = false) async -> CGImage? {
        let key = key(record)
        guard !Task.isCancelled else { return nil }
        if small, let image = memory.image(for: smallKey(key)) { return image }
        // The full one is there already, so it costs nothing more.
        if let image = memory.image(for: key) { return image }
        let read = await decode(folder.appending(path: key + ".jpg"), small: small)
        guard !Task.isCancelled else { return nil }
        if let read { memory.keep(read, for: small ? smallKey(key) : key) }
        return read
    }

    private static func decode(_ file: URL, small: Bool) async -> CGImage? {
        await Task.detached(priority: .userInitiated) { () -> Kept? in
            read(file, small: small).map { Kept(image: $0) }
        }.value?.image
    }

    nonisolated static func read(_ file: URL, small: Bool) -> CGImage? {
        guard FileManager.default.fileExists(atPath: file.path), let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
        guard small else {
            return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                               kCGImageSourceThumbnailMaxPixelSize: smallEdge,
                                                               kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }

    /// A print only just drawn, brought down to the small size for one that lies small.
    static func reduced(_ image: CGImage, for record: PhotoRecord) async -> CGImage {
        let whole = Kept(image: image)
        let less = await Task.detached(priority: .userInitiated) { Kept(image: shrunk(whole.image)) }.value.image
        memory.keep(less, for: smallKey(key(record)))
        return less
    }

    nonisolated static func shrunk(_ image: CGImage) -> CGImage {
        let longest = max(image.width, image.height)
        guard longest > smallEdge else { return image }
        let share = Double(smallEdge) / Double(longest)
        let width = max(1, Int((Double(image.width) * share).rounded())), height = max(1, Int((Double(image.height) * share).rounded()))
        guard let space = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return image }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage() ?? image
    }

    /// Files an earlier version of the app drew, by what they show. Looked up once, and only when one is missed.
    private static var earlierFiles: Task<[String: String], Never>?

    /// This very print as the version before drew it: the same picture, look and edits, never an older edit.
    static func earlier(_ record: PhotoRecord, small: Bool = false) async -> CGImage? {
        let folder = folder
        let files = earlierFiles ?? Task.detached(priority: .userInitiated) {
            earlier(among: (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
        }
        earlierFiles = files
        let name = await files.value[drawing(record)] ?? former(record) + ".jpg"
        guard !Task.isCancelled else { return nil }
        return await decode(folder.appending(path: name), small: small)
    }

    /// How large each print's small picture is, for those that have one, from this version or an earlier one.
    static func sizes(of records: [PhotoRecord]) async -> [UUID: CGSize] { await sizes(of: records, in: folder) }

    nonisolated static func sizes(of records: [PhotoRecord], in folder: URL) async -> [UUID: CGSize] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let present = Set(names), before = earlier(among: names)
        var sizes: [UUID: CGSize] = [:]
        for record in records {
            guard !Task.isCancelled else { break }
            let drawn = drawing(record)
            let name = ["\(drawn)-\(build).jpg", before[drawn], former(record) + ".jpg"].compactMap { $0 }.first(where: present.contains)
            if let name { sizes[record.id] = PrintShapes.pixels(of: folder.appending(path: name)) }
        }
        return sizes
    }

    /// The newest file from another build for each drawing.
    nonisolated static func earlier(among names: [String], build: String = PrintCache.build) -> [String: String] {
        var found: [String: String] = [:]
        for name in names {
            guard let file = parts(name), file.build != build else { continue }
            if let other = found[file.drawing], other.compare(name, options: .numeric) == .orderedDescending { continue }
            found[file.drawing] = name
        }
        return found
    }

    /// Files nothing needs: prints that have gone or been changed, and an earlier version's drawing once
    /// this version has made its own. `former` says what each picture under the old naming would be called now.
    nonisolated static func stale(among names: [String], wanted: Set<String>, former: [String: String] = [:],
                                  build: String = PrintCache.build) -> [String] {
        let waiting = earlier(among: names, build: build), current = Set(names)
        return names.filter { name in
            guard name.hasSuffix(".jpg") else { return false }
            if let drawing = former[String(name.dropLast(4))], wanted.contains(drawing) {
                return current.contains("\(drawing)-\(build).jpg")
            }
            guard let file = parts(name), wanted.contains(file.drawing) else { return true }
            if file.build == build { return false }
            return waiting[file.drawing] != name || current.contains("\(file.drawing)-\(build).jpg")
        }
    }

    private nonisolated static func parts(_ name: String) -> (drawing: String, build: String)? {
        guard name.hasSuffix(".jpg") else { return nil }
        let stem = name.dropLast(4)
        guard let dash = stem.lastIndex(of: "-") else { return nil }
        return (String(stem[..<dash]), String(stem[stem.index(after: dash)...]))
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
        let folder = folder
        PrintShapes.shared.keep(only: Set(records.map(\.id)))
        Task.detached(priority: .utility) {
            let wanted = Set(records.map { drawing($0) })
            let before = Dictionary(records.map { (former($0), drawing($0)) }) { $1 }
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            for name in stale(among: names, wanted: wanted, former: before) {
                try? FileManager.default.removeItem(at: folder.appending(path: name))
            }
        }
        // The drawer is then laid out right the first time it opens.
        Task(priority: .utility) { await PrintShapes.shared.measure(records) }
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
    /// The longer side it is shown at, in points, where that may be small. Nil shows the full thumbnail.
    var longest: CGFloat? = nil
    @ViewBuilder let content: (CGImage?) -> Content
    @State private var image: CGImage?
    @Environment(\.displayScale) private var displayScale

    private struct Wanted: Equatable { let key: String, small: Bool }
    private var small: Bool { longest.map { PrintCache.isSmall($0, scale: displayScale) } ?? false }

    var body: some View {
        content(image)
            // Pinched larger, a small print fetches its full picture, and shows the small one until it comes.
            .task(id: Wanted(key: PrintCache.key(record), small: small)) {
                let small = small
                if let ready = await PrintCache.find(record, small: small) { show(ready); return }
                // After an update every print is drawn again. Until this one has been, it shows as it was.
                let before = await PrintCache.earlier(record, small: small)
                guard !Task.isCancelled else { return }
                if let before { show(before) }
                var loaded = await model.thumbnail(for: record)
                if small, let drawn = loaded { loaded = await PrintCache.reduced(drawn, for: record) }
                guard !Task.isCancelled else { return }
                if let loaded { show(loaded) } else { image = before }
            }
            .onDisappear { image = nil }
    }

    /// The drawer is laid out from its prints' shapes, so one that is not as expected is noted.
    private func show(_ picture: CGImage) {
        PrintShapes.shared.learn(record, size: CGSize(width: picture.width, height: picture.height))
        image = picture
    }
}
