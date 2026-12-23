import Observation
import SwiftUI
import UIKit

struct BagPictureKey: Hashable, Sendable {
    let camera: String
    let wear: Int
    let width: CGFloat
    let scale: CGFloat
    let hasHinge: Bool

    /// The same for every picture of this camera at this size, however worn it was and whichever version drew it.
    var place: String { "\(camera)_\(Int(width))_\(Int(scale * 100))\(hasHinge ? "_duo" : "")_w" }

    /// The same camera as it looks lifted out: taken along with the small one, and kept only on disk.
    var closeUp: BagPictureKey { BagPictureKey(camera: camera, wear: wear, width: 640, scale: 2, hasHinge: hasHinge) }
}

/// The small pictures of the cameras, kept between launches so the bag opens with them already lying there.
/// They live in Caches: one that is missing or damaged is simply drawn again.
struct BagPictureStore: Sendable {
    let folder: URL
    /// Changes with the app, so an update draws the cameras again.
    let painter: String

    func file(_ key: BagPictureKey) -> URL { folder.appending(path: "\(key.place)\(key.wear)_\(painter).png") }

    /// The picture, and whether it is the right one. An older one will do until the right one is drawn.
    func load(_ key: BagPictureKey) -> (data: Data, current: Bool)? {
        if let data = try? Data(contentsOf: file(key)) { return (data, true) }
        guard let older = files(of: key).first, let data = try? Data(contentsOf: older) else { return nil }
        return (data, false)
    }

    func save(_ data: Data, for key: BagPictureKey) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = file(key)
        guard (try? data.write(to: file, options: .atomic)) != nil else { return }
        for older in files(of: key) where older.lastPathComponent != file.lastPathComponent {
            try? FileManager.default.removeItem(at: older)
        }
    }

    private func files(of key: BagPictureKey) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix(key.place) }
    }
}

/// Whose turn it is to be drawn: one at a time, in the order they lie on the screen. A camera on its way
/// between the bag and the shelf is on the screen twice for a moment, so it is known who waits for each.
struct BagQueue<Key: Hashable> {
    private var waiting: [(key: Key, place: Int)] = []
    private(set) var drawing: Key?
    private var holders: [Key: Set<UUID>] = [:]

    /// Counts someone in without asking for it to be drawn.
    mutating func hold(_ key: Key, by holder: UUID) { holders[key, default: []].insert(holder) }

    mutating func want(_ key: Key, at place: Int, by holder: UUID) {
        hold(key, by: holder)
        guard drawing != key, !waiting.contains(where: { $0.key == key }) else { return }
        let at = waiting.firstIndex { $0.place > place } ?? waiting.count
        waiting.insert((key, place), at: at)
        next()
    }

    /// Scrolled away. Its place is given up only once nobody is waiting for it. Returns whether that is so.
    @discardableResult mutating func leave(_ key: Key, by holder: UUID) -> Bool {
        holders[key]?.remove(holder)
        guard holders[key]?.isEmpty ?? true else { return false }
        holders[key] = nil
        finish(key)
        return true
    }

    /// Drawn or given up on: whoever is waiting for it, the next one can go.
    mutating func finish(_ key: Key) {
        waiting.removeAll { $0.key == key }
        if drawing == key { drawing = nil }
        next()
    }

    private mutating func next() {
        if drawing == nil, !waiting.isEmpty { drawing = waiting.removeFirst().key }
    }
}

/// The small stills of the cameras in the bag.
@MainActor @Observable final class BagPictures {
    static let shared = BagPictures(store: BagPictureStore(
        // A scratch drawer keeps its own.
        folder: (PhotoLibrary.scratchDirectory ?? URL.cachesDirectory).appending(path: "BagPictures"),
        painter: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"))

    private var kept: [BagPictureKey: UIImage] = [:]
    /// Pictures from before the last scuffs or the last update, shown until the new ones are drawn.
    private var older: [BagPictureKey: UIImage] = [:]
    private var queue = BagQueue<BagPictureKey>()
    /// Bodies whose picture would not come. They lie there themselves, as every camera once did.
    private var stuck: Set<BagPictureKey> = []
    /// Goes up when memory had to be given back, so what is on screen is read in again.
    private(set) var round = 0
    @ObservationIgnored private let store: BagPictureStore

    init(store: BagPictureStore) {
        self.store = store
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.release() }
        }
    }

    func picture(_ key: BagPictureKey) -> UIImage? { kept[key] ?? older[key] }
    func isDrawing(_ key: BagPictureKey) -> Bool { queue.drawing == key }
    func isStuck(_ key: BagPictureKey) -> Bool { stuck.contains(key) }
    func has(_ key: BagPictureKey) -> Bool { kept[key] != nil }

    /// Any picture of a camera, for standing in at another size.
    func picture(of camera: String) -> UIImage? {
        kept.first { $0.key.camera == camera }?.value ?? older.first { $0.key.camera == camera }?.value
    }

    /// Reads a picture back in, or failing that has it drawn when its turn comes.
    func fetch(_ key: BagPictureKey, at place: Int, for holder: UUID) async {
        guard kept[key] == nil else { return }
        let store = store
        let found = await Task.detached(priority: .userInitiated) { store.load(key) }.value
        if let found, let image = await UIImage(data: found.data, scale: key.scale)?.byPreparingForDisplay() {
            guard !Task.isCancelled else { return }
            if found.current {
                remember(image, for: key)
                return
            }
            older[key] = image
        }
        guard !Task.isCancelled, kept[key] == nil else { return }
        // One that would not draw is lying there itself, and may yet have its picture taken.
        if stuck.contains(key) { queue.hold(key, by: holder) } else { queue.want(key, at: place, by: holder) }
    }

    /// The sharp picture for holding a camera up, if it has been drawn before.
    func closeUp(of camera: String) async -> UIImage? {
        let key = BagPictureKey(camera: camera, wear: Wear.level(for: camera), width: 0, scale: 0, hasHinge: Device.hasHinge).closeUp
        let store = store
        guard let found = await Task.detached(priority: .userInitiated, operation: { store.load(key) }).value else { return nil }
        return await UIImage(data: found.data, scale: key.scale)?.byPreparingForDisplay()
    }

    func keep(_ image: UIImage, closeUp: UIImage?, for key: BagPictureKey) {
        remember(image, for: key)
        stuck.remove(key)
        queue.finish(key)
        let store = store
        Task.detached(priority: .utility) {
            // The large one first: once the small one is on disk the camera is not drawn again.
            if let data = closeUp?.pngData() { store.save(data, for: key.closeUp) }
            if let data = image.pngData() { store.save(data, for: key) }
        }
    }

    /// The camera has gone off the screen, changed its size or been covered up.
    func leave(_ key: BagPictureKey, by holder: UUID) {
        if queue.leave(key, by: holder) { stuck.remove(key) }
    }

    /// One that will not draw must not keep the rest waiting.
    func giveUp(_ key: BagPictureKey) {
        guard kept[key] == nil else { return }
        queue.finish(key)
        stuck.insert(key)
    }

    private func remember(_ image: UIImage, for key: BagPictureKey) {
        // Retire scuffs from earlier wear levels while retaining the current
        // sizes, which can be visible at the same time in different windows.
        kept = kept.filter { $0.key.camera != key.camera || $0.key.wear == key.wear }
        kept[key] = image
        older[key] = nil
    }

    private func release() {
        kept = [:]
        older = [:]
        round += 1
    }
}

/// Draws one camera's picture and goes away as soon as it is taken, with the full-size SceneKit snapshot.
private struct BagPortrait: View {
    let camera: CameraSpec
    let cameras: CameraModel
    let pictureKey: BagPictureKey
    @State private var freezer = BodyFreezer()

    var body: some View {
        FoundCamera(camera: camera, model: cameras, width: pictureKey.width)
            .environment(\.bodyFreezer, freezer)
            .task(id: freezer.readyKey) {
                guard !Task.isCancelled, freezer.readyKey != nil, !BagPictures.shared.has(pictureKey) else { return }
                guard let image = picture(pictureKey) else { return }
                // The body is already built and its still is large, so the close-up costs little more.
                BagPictures.shared.keep(image, closeUp: picture(pictureKey.closeUp), for: pictureKey)
            }
            .task {
                try? await Task.sleep(for: .seconds(6))
                if !Task.isCancelled { BagPictures.shared.giveUp(pictureKey) }
            }
    }

    private func picture(_ key: BagPictureKey) -> UIImage? {
        let probe = BagPictureProbe()
        let renderer = ImageRenderer(content: FoundCamera(camera: camera, model: cameras, width: key.width, shadowed: false)
            .environment(\.bodyFreezer, freezer).environment(\.bagPictureProbe, probe))
        renderer.scale = key.scale
        guard let image = renderer.uiImage, probe.found else { return nil }
        return image
    }
}

/// A camera as it lies in the bag: its picture, or until there is one its colours, a little out of focus.
struct BagPicture: View {
    let camera: CameraSpec
    let cameras: CameraModel?
    let width: CGFloat
    /// Where it lies in the bag, so the ones at the top are drawn first.
    var place = 0
    @State private var me = UUID()
    @Environment(\.displayScale) private var displayScale
    @Environment(\.bagCovered) private var covered

    private struct Fetch: Equatable { let key: BagPictureKey; let round: Int; let covered: Bool }

    var body: some View {
        if let revision = camera.workshopRevision {
            HandmadePicture(id: camera.id, tile: camera.workshopTile, revision: revision, width: width)
        } else {
            let pictures = BagPictures.shared
            let key = BagPictureKey(camera: camera.id, wear: Wear.level(for: camera.id), width: width,
                                    scale: displayScale, hasHinge: Device.hasHinge)
            ZStack {
                // Underneath, so nobody sees the body being put together.
                if !pictures.has(key), pictures.isDrawing(key) || pictures.isStuck(key), let cameras {
                    BagPortrait(camera: camera, cameras: cameras, pictureKey: key).id(key)
                }
                if let picture = pictures.picture(key) {
                    Image(uiImage: picture).resizable().frame(width: width, height: width * 466 / 678)
                        .shadow(color: .black.opacity(0.5), radius: 10, y: 6)
                } else if !pictures.isStuck(key) {
                    CameraShape(camera: camera, width: width)
                }
            }
            .frame(width: width, height: width * 466 / 678)
            .accessibilityHidden(true)
            .task(id: Fetch(key: key, round: pictures.round, covered: covered)) {
                // Nothing can be drawn behind the Workshop. Everything still missing is asked for afresh afterwards.
                if covered { pictures.leave(key, by: me) } else { await pictures.fetch(key, at: place, for: me) }
            }
            .onChange(of: key) { old, _ in pictures.leave(old, by: me) }
            .onDisappear { pictures.leave(key, by: me) }
        }
    }
}

extension EnvironmentValues {
    /// True while something fills the screen in front of the bag, or the app is away.
    @Entry var bagCovered = false
}

/// The little drawing of a camera from the backs of prints, enlarged and soft, so the right colours lie
/// in the right place while the real picture is on its way.
struct CameraShape: View {
    let camera: CameraSpec
    let width: CGFloat

    var body: some View {
        let height = width * 466 / 678
        CameraLookBadge(camera: camera)
            .scaleEffect(x: width / 27, y: height / 18)
            .frame(width: width, height: height)
            .blur(radius: 3)
            .clipShape(RoundedRectangle(cornerRadius: width * 34 / 678))
            .accessibilityHidden(true)
    }
}

/// Small pictures of handmade cameras that came without one, such as after a restore. Each needs a web view
/// for a moment, so they are painted one at a time.
@MainActor private enum HandmadeStills {
    private static let pictures: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 60
        return cache
    }()
    private static var last: Task<UIImage?, Never>?

    static func cached(_ id: String) -> UIImage? { pictures.object(forKey: id as NSString) }
    /// Whether the one kept is sharp enough to be shown this wide, in pixels.
    static func isSharp(_ id: String, at width: CGFloat) -> Bool { cached(id).map { $0.size.width * $0.scale >= width * 0.95 } ?? false }

    /// `width` is in pixels. A camera scrolled away before its turn is passed over.
    static func paint(_ id: String, _ revision: RecipeRevision, width: CGFloat) async -> UIImage? {
        let previous = last
        let turn = Task { () -> UIImage? in
            _ = await previous?.value
            guard !Task.isCancelled else { return nil }
            if isSharp(id, at: width), let picture = cached(id) { return picture }
            guard let whole = try? await WorkshopBodyRenderer.render(revision).image, whole.size.width > 0,
                  let small = await whole.byPreparingThumbnail(ofSize: CGSize(width: width, height: width * whole.size.height / whole.size.width))
            else { return nil }
            pictures.setObject(small, forKey: id as NSString)
            return small
        }
        last = turn
        return await withTaskCancellationHandler { await turn.value } onCancel: { turn.cancel() }
    }
}

/// A handmade camera. Its small picture was kept when it was saved; close up, the whole body is used.
struct HandmadePicture: View {
    let id: String
    let tile: Data?
    let revision: RecipeRevision
    let width: CGFloat
    var closeUp = false
    @State private var picture: UIImage?
    @Environment(\.displayScale) private var displayScale

    private struct Painting: Equatable { let id: String; let pixels: CGFloat }

    var body: some View {
        Group {
            if let picture {
                Image(uiImage: picture).resizable().scaledToFit()
                    .shadow(color: .black.opacity(0.5), radius: 10, y: 6)
            } else {
                Image(systemName: "camera.fill").font(.system(size: width * 0.22))
                    // Bare wood in the bag, near black behind the one held up.
                    .foregroundStyle(closeUp ? .white.opacity(0.6) : CameraBagView.ink.opacity(0.7))
            }
        }
        .frame(width: width, height: width * 466 / 678)
        .accessibilityHidden(true)
        // The close-up is the whole body at any size. A small one is painted again if it has to grow.
        .task(id: Painting(id: id, pixels: closeUp ? 0 : width * displayScale)) {
            let own = tile.flatMap { UIImage(data: $0) }, small = own ?? HandmadeStills.cached(id)
            guard closeUp else {
                let pixels = width * displayScale
                picture = small
                guard own == nil, !HandmadeStills.isSharp(id, at: pixels) else { return }
                let painted = await HandmadeStills.paint(id, revision, width: pixels)
                if !Task.isCancelled, let painted { picture = painted }
                return
            }
            picture = WorkshopBodyRenderer.cached(id)?.image ?? small
            let painted = try? await WorkshopBodyRenderer.render(revision).image
            if !Task.isCancelled, let painted { picture = painted }
        }
    }
}
