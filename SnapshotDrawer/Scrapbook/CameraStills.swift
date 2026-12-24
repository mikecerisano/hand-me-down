import SwiftUI
import UIKit

/// Small pictures of the cameras, for the compartment beside the prints. Each is taken once from the real
/// body, one at a time and only while the drawer is lying open and idle, then kept on disk. A camera that
/// has picked up new scuffs has its picture taken again.
@MainActor @Observable final class CameraStills {
    static let shared = CameraStills()

    /// Goes up when the bodies themselves are redrawn. The build number would have every camera built again
    /// after each update, for a picture this size.
    nonisolated static let version = 1
    static let width: CGFloat = 96

    private struct Still { let key: String; let image: UIImage }
    /// The latest picture of each camera, which may be from before its newest scuffs.
    private var kept: [String: Still] = [:]
    /// False until the pictures already on disk have been looked for.
    private(set) var searched = false
    /// Could not be taken this time. The camera's name does instead, and the next is not held up. It is tried
    /// again another time the drawer lies idle, but not for ever: building a body is slow.
    private var missed: [String: (times: Int, last: Date)] = [:]
    static let rest: TimeInterval = 60, tries = 3

    @ObservationIgnored private let folder: URL = {
        let url = URL.cachesDirectory.appending(path: "CameraStills")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    static func key(_ camera: String, wear: Int, hinge: Bool) -> String { "\(camera)-w\(wear)-\(hinge ? "duo" : "phone")-v\(version)" }
    /// Handmade bodies are painted without scuffs, so theirs never go out of date.
    static func key(_ camera: String) -> String {
        key(camera, wear: camera.hasPrefix("workshop.") ? 0 : Wear.level(for: camera), hinge: Device.hasHinge)
    }

    /// A camera's picture among the files kept: the very one, or failing that one from before its newest scuffs.
    nonisolated static func file(for camera: String, key: String, among names: [String]) -> String? {
        if names.contains(key + ".png") { return key + ".png" }
        guard let rest = wearless(key + ".png", of: camera) else { return nil }
        return names.filter { wearless($0, of: camera) == rest }.max { $0.compare($1, options: .numeric) == .orderedAscending }
    }

    /// What follows the wear in a file's name, or nil if it is another camera's.
    private nonisolated static func wearless(_ name: String, of camera: String) -> Substring? {
        guard name.hasPrefix(camera + "-w") else { return nil }
        let rest = name.dropFirst(camera.count + 2), after = rest.drop(while: \.isNumber)
        return after.count < rest.count ? after : nil
    }

    func picture(of camera: String) -> UIImage? { kept[camera]?.image }

    func needs(_ camera: String, now: Date = .now) -> Bool {
        let key = Self.key(camera)
        guard kept[camera]?.key != key else { return false }
        guard let miss = missed[key] else { return true }
        return miss.times < Self.tries && now.timeIntervalSince(miss.last) >= Self.rest
    }

    /// The next camera to build, if any still needs its picture. A handmade one needs a print that carries its recipe.
    func next(among cameras: [String], handmade: (String) -> Bool) -> String? {
        guard searched else { return nil }
        return cameras.first { camera in
            needs(camera) && (CameraCatalog.all.contains { $0.id == camera } || handmade(camera))
        }
    }

    func find(_ cameras: [String]) async {
        let keys = cameras.filter { kept[$0] == nil }.map { (camera: $0, key: Self.key($0)) }, folder = folder
        if !keys.isEmpty {
            let found = await Task.detached(priority: .userInitiated) {
                let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
                var images: [String: (key: String, image: UIImage)] = [:]
                for (camera, key) in keys {
                    guard let name = CameraStills.file(for: camera, key: key, among: names),
                          let image = UIImage(contentsOfFile: folder.appending(path: name).path) else { continue }
                    images[camera] = (String(name.dropLast(4)), image.preparingForDisplay() ?? image)
                }
                return images
            }.value
            // One taken in the meantime is newer.
            for (camera, still) in found where kept[camera] == nil { kept[camera] = Still(key: still.key, image: still.image) }
        }
        searched = true
    }

    /// A handmade camera's picture, taken from its painted body. The renderer remembers only four bodies and
    /// one of them is in the hand, so a body already painted is read from its file and not through there.
    func draw(_ record: PhotoRecord, scale: CGFloat, inHand: String?) async {
        let camera = record.cameraID, width = Self.width * scale
        guard let data = record.workshopData, let revision = try? RecipeRevision(data), camera == "workshop." + revision.id else {
            miss(camera)
            return
        }
        var image = WorkshopBodyRenderer.cached(camera).flatMap { Self.reduced($0.image, to: width) }
        if image == nil, let store = WorkshopBodyStore.shared {
            let recipe = revision.id
            image = await Task.detached(priority: .utility) { () -> UIImage? in
                guard let payload = store.load(recipe), let shell = try? WorkshopShell(payload), shell.revision.id == recipe else { return nil }
                return CameraStills.reduced(shell.image, to: width)
            }.value
        }
        guard !Task.isCancelled else { return }
        if image == nil {
            let tile = Finds.shared.resolve(camera)?.workshopTile.flatMap { UIImage(data: $0) }
            var source = tile.flatMap { $0.size.width * $0.scale >= width ? $0 : nil }
            if source == nil {
                source = try? await WorkshopBodyRenderer.render(revision).image
                // Painting this one may have put the camera in the hand out of memory. Bring it back now, not at the shutter.
                if let inHand { _ = WorkshopBodyRenderer.ready(inHand) }
                guard !Task.isCancelled else { return }
            }
            image = source.flatMap { Self.reduced($0, to: width) }
            if image == nil, let tile {
                // A picture too small to keep, but better than a name until the real one can be painted.
                standIn(tile, for: camera)
                return
            }
        }
        if let image { keep(image, of: camera) } else { miss(camera) }
    }

    private nonisolated static func reduced(_ image: UIImage, to width: CGFloat) -> UIImage? {
        guard image.size.width > 0 else { return nil }
        return image.preparingThumbnail(of: CGSize(width: width, height: (width * image.size.height / image.size.width).rounded()))
    }

    func keep(_ image: UIImage, of camera: String) {
        let key = Self.key(camera), folder = folder
        kept[camera] = Still(key: key, image: image)
        Task.detached(priority: .utility) {
            guard let data = image.pngData() else { return }
            // Only the latest scuffs are worth keeping.
            let old = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            for name in old where CameraStills.wearless(name, of: camera) != nil { try? FileManager.default.removeItem(at: folder.appending(path: name)) }
            try? data.write(to: folder.appending(path: key + ".png"), options: .atomic)
        }
    }

    /// Shown for now, and never written down as the camera's own picture.
    func standIn(_ image: UIImage, for camera: String) {
        if kept[camera] == nil { kept[camera] = Still(key: "", image: image) }
        miss(camera)
    }

    func miss(_ camera: String, now: Date = .now) {
        let key = Self.key(camera)
        missed[key] = (times: (missed[key]?.times ?? 0) + 1, last: now)
    }
}

/// One camera, built just long enough to have its picture taken.
struct CameraSitting: View {
    let camera: CameraSpec
    let cameras: CameraModel
    let width: CGFloat
    @State private var freezer = BodyFreezer()
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        FoundCamera(camera: camera, model: cameras, width: width, shadowed: false)
            .environment(\.bodyFreezer, freezer)
            .task(id: freezer.readyKey) {
                guard freezer.readyKey != nil, !Task.isCancelled else { return }
                let probe = BagPictureProbe()
                let renderer = ImageRenderer(content: FoundCamera(camera: camera, model: cameras, width: CameraStills.width, shadowed: false)
                    .environment(\.bodyFreezer, freezer).environment(\.bagPictureProbe, probe))
                renderer.scale = displayScale
                guard let image = renderer.uiImage, probe.found else { CameraStills.shared.miss(camera.id); return }
                CameraStills.shared.keep(image, of: camera.id)
            }
            .task {
                // The body tries for a few seconds. One that cannot be drawn must not hold up the rest.
                try? await Task.sleep(for: .seconds(8))
                guard !Task.isCancelled, CameraStills.shared.needs(camera.id) else { return }
                CameraStills.shared.miss(camera.id)
            }
    }
}

/// Takes the cameras' pictures, out of sight under the wood, whether or not the cameras are out.
struct CameraStillsTaker: View {
    let wanted: [String]
    let cameras: CameraModel?
    /// Cameras are only built for their pictures while nothing else is going on.
    let idle: Bool
    /// Any print a handmade camera took. Its recipe is on the print.
    let taken: (String) -> PhotoRecord?
    /// The camera being built for its picture, one at a time.
    @State private var sitting: String?
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        ZStack {
            Color.clear
            if idle, let sitting, let cameras, let spec = CameraCatalog.all.first(where: { $0.id == sitting }) {
                CameraSitting(camera: spec, cameras: cameras, width: 80).id(sitting)
            }
        }
        // No size of its own. As large as the drawer, it was found in place of a new print's EDIT and DELETE
        // by VoiceOver, hidden or not.
        .frame(width: 0, height: 0)
        .allowsHitTesting(false).accessibilityHidden(true)
        .task(id: wanted) { await CameraStills.shared.find(wanted) }
        .task(id: Turn(idle: idle, cameras: wanted)) { await takePictures() }
    }

    private struct Turn: Equatable { let idle: Bool; let cameras: [String] }

    /// Builds each camera that still needs its picture, one after another, with a breath between them so that
    /// a touch or a closing phone is never kept waiting by more than the one in hand. Anything else going on
    /// stops it, and it starts again once the drawer has lain still for a moment.
    private func takePictures() async {
        sitting = nil
        guard idle else { return }
        let stills = CameraStills.shared
        func handmade(_ id: String) -> PhotoRecord? { id.hasPrefix("workshop.") ? taken(id) : nil }
        let ids = wanted.filter { cameras != nil || $0.hasPrefix("workshop.") }
        do {
            try await Task.sleep(for: .seconds(1.5))
            if !stills.searched { await stills.find(ids) }
            while let id = stills.next(among: ids, handmade: { handmade($0) != nil }) {
                try Task.checkCancellation()
                if let record = handmade(id) {
                    await stills.draw(record, scale: displayScale, inHand: cameras?.camera.id)
                } else {
                    sitting = id
                    while stills.needs(id) { try await Task.sleep(for: .milliseconds(100)) }
                    sitting = nil
                }
                try await Task.sleep(for: .milliseconds(400))
            }
        } catch { sitting = nil }
    }
}
