import AVFoundation
import CoreGraphics
import Foundation
import ImageIO

extension PhotoRecord {
    /// Reserve the right shape while the real thumbnail is still being drawn.
    var expectedAspect: CGFloat {
        if let aspect = edits?.aspect { return CGFloat(aspect) }
        if cameraID == lookID, let handmade { return handmade.frame == "1:1" ? 1 : handmade.frame == "4:3" ? 4/3 : 1000/418 }
        if let prototype = PackCamera(rawValue: lookID) { return prototype.aspect }
        return lookID == "instant" ? 1 : 4 / 3
    }

    /// Whether the print is the shape of its original. An instant, a pack camera and a handmade one each cut
    /// their own, and `expectedAspect` knows those already.
    var keepsOriginalShape: Bool {
        edits?.aspect == nil && lookID != "instant" && PackCamera(rawValue: lookID) == nil && !lookID.hasPrefix("workshop.")
    }
}

/// The shapes of prints that did not come out as their camera would have made them: an upright picture from
/// Photos, a clip filmed on end. Read from the files' headers before the prints are needed, put right as each
/// is drawn, and kept, so the drawer is laid out once and nothing shuffles about as the pictures come in.
@MainActor @Observable final class PrintShapes {
    static let shared = PrintShapes(file: (PhotoLibrary.scratchDirectory ?? URL.cachesDirectory).appending(path: "PrintShapes.json"))

    /// Everything that can change a print's shape, short of a crop, which says its own.
    private struct Key: Codable, Hashable {
        let id: UUID
        let look: String
        let turns: Int

        init(_ record: PhotoRecord) {
            id = record.id
            look = record.lookID
            turns = record.edits?.quarterTurns ?? 0
        }
    }
    private struct Kept: Codable { let key: Key, aspect: Double }

    private var learned: [Key: CGFloat] = [:]
    /// Goes up whenever a shape is learned, so that a layout worked out before then is worked out again.
    private(set) var revision = 0
    /// Looked at since the app started, whether or not the shape was a surprise.
    @ObservationIgnored private var checked: Set<Key> = []
    /// Learned while the drawer was moving under a finger, and kept back until it lies still.
    @ObservationIgnored private var waiting: [Key: CGFloat] = [:]
    @ObservationIgnored private var holding = false
    @ObservationIgnored private let file: URL?
    @ObservationIgnored private var saving: Task<Void, Never>?

    init(file: URL?) {
        self.file = file
        guard let file, let data = try? Data(contentsOf: file),
              let kept = try? JSONDecoder().decode([Kept].self, from: data) else { return }
        learned = Dictionary(kept.filter { $0.aspect.isFinite && $0.aspect > 0 }.map { ($0.key, CGFloat($0.aspect)) }) { $1 }
    }

    /// Kept within reason, so one long panorama cannot flatten the row it lies in.
    func aspect(of record: PhotoRecord) -> CGFloat {
        // What was learned comes first: working out what to expect of a handmade print means reading its recipe.
        let known = record.edits?.aspect == nil && !learned.isEmpty ? learned[Key(record)] : nil
        let shape = known ?? record.expectedAspect
        return min(4, max(0.3, shape))
    }

    func learn(_ record: PhotoRecord, size: CGSize) { learn([(record: record, size: size)]) }

    /// However many are learned together, the drawer is dealt out again only once.
    func learn(_ sizes: [(record: PhotoRecord, size: CGSize)]) {
        var news: [Key: CGFloat] = [:]
        for (record, size) in sizes where record.edits?.aspect == nil && size.width > 0 && size.height > 0 {
            let key = Key(record), shape = size.width / size.height
            checked.insert(key)
            let known = waiting[key] ?? learned[key] ?? record.expectedAspect
            if abs(shape / known - 1) > 0.02 { news[key] = shape }
        }
        if holding { waiting.merge(news) { $1 } } else { take(news) }
    }

    /// While the drawer is moving nothing is dealt out again: a print must not jump from under a finger.
    func hold(_ moving: Bool) {
        holding = moving
        guard !moving else { return }
        take(waiting)
        waiting = [:]
    }

    private func take(_ news: [Key: CGFloat]) {
        guard !news.isEmpty else { return }
        learned.merge(news) { $1 }
        revision += 1
        save()
    }

    private func unmeasured(_ records: [PhotoRecord]) -> [PhotoRecord] {
        records.filter { record in
            guard record.edits?.aspect == nil else { return false }
            let key = Key(record)
            return learned[key] == nil && !checked.contains(key)
        }
    }

    /// Learns every shape not yet known from the small pictures already on disk, and from the originals of
    /// prints that have none if `library` is given. Only the files' headers are read, away from the main thread.
    func measure(_ records: [PhotoRecord], library: PhotoLibrary? = nil) async {
        let wanted = unmeasured(records)
        guard let first = wanted.first else { return }
        var sizes = await PrintCache.sizes(of: wanted)
        if let library, !Task.isCancelled {
            let originals = await library.originalURL(for: first).deletingLastPathComponent()
            let rest = wanted.filter { sizes[$0.id] == nil && ($0.isVideo || $0.keepsOriginalShape) }
            sizes.merge(await Self.sizes(ofOriginals: rest, in: originals)) { $1 }
        }
        guard !Task.isCancelled else { return }
        // One drawn in the meantime has said for itself what shape it is.
        learn(unmeasured(wanted).compactMap { record in sizes[record.id].map { (record: record, size: $0) } })
    }

    private nonisolated static func sizes(ofOriginals records: [PhotoRecord], in folder: URL) async -> [UUID: CGSize] {
        var sizes: [UUID: CGSize] = [:]
        for record in records {
            guard !Task.isCancelled else { break }
            let file = folder.appending(path: record.originalFilename)
            if record.isVideo {
                guard let track = try? await AVURLAsset(url: file).loadTracks(withMediaType: .video).first,
                      let (size, turn) = try? await track.load(.naturalSize, .preferredTransform) else { continue }
                sizes[record.id] = CGRect(origin: .zero, size: size).applying(turn).size
            } else if let size = pixels(of: file) {
                let turned = !(record.edits?.quarterTurns ?? 0).isMultiple(of: 2)
                sizes[record.id] = turned ? CGSize(width: size.height, height: size.width) : size
            }
        }
        return sizes
    }

    /// A picture's size the way up it is shown, from its header alone.
    nonisolated static func pixels(of file: URL) -> CGSize? {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let width = facts[kCGImagePropertyPixelWidth as String] as? Int,
              let height = facts[kCGImagePropertyPixelHeight as String] as? Int else { return nil }
        let onItsSide = (facts[kCGImagePropertyOrientation as String] as? Int ?? 1) >= 5
        return onItsSide ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    }

    /// Forgets prints that have left the drawer.
    func keep(only ids: Set<UUID>) {
        let kept = learned.filter { ids.contains($0.key.id) }
        guard kept.count != learned.count else { return }
        learned = kept
        save()
    }

    /// Several are often learned together as the drawer opens. They are written once.
    private func save() {
        guard let file else { return }
        saving?.cancel()
        saving = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            let kept = learned.map { Kept(key: $0.key, aspect: Double($0.value)) }
            guard let data = try? JSONEncoder().encode(kept) else { return }
            Task.detached(priority: .utility) { try? data.write(to: file, options: .atomic) }
        }
    }
}
