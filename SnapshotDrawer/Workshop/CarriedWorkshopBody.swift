import CryptoKit
import SwiftUI
import WebKit

/// Finished bodies, kept between launches so a handmade camera is in the hand at once.
/// It lives in Caches: a body that is missing, damaged or out of date is simply painted again.
struct WorkshopBodyStore: Sendable {
    let folder: URL
    /// Changes with the painter, so an update never shows a body drawn by the last one.
    let painter: String
    var byteLimit = 48 * 1024 * 1024

    static let shared: WorkshopBodyStore? = {
        guard let page = Bundle.main.url(forResource: "BodyTemplate", withExtension: "html"),
              let template = try? Data(contentsOf: page) else { return nil }
        let hash = SHA256.hash(data: template).prefix(8).map { String(format: "%02x", $0) }.joined()
        // A scratch drawer keeps its own, so it never clears out the real one's.
        return WorkshopBodyStore(folder: (PhotoLibrary.scratchDirectory ?? URL.cachesDirectory).appending(path: "WorkshopBodies"),
                                 painter: hash)
    }()

    func file(_ recipe: String) -> URL { folder.appending(path: "\(painter)-\(recipe).body") }

    func load(_ recipe: String) -> [String: String]? {
        let file = file(recipe)
        guard let data = try? Data(contentsOf: file) else { return nil }
        let body = Data(data.dropFirst(SHA256Digest.byteCount))
        guard Data(SHA256.hash(data: body)) == Data(data.prefix(SHA256Digest.byteCount)),
              let payload = try? PropertyListDecoder().decode([String: String].self, from: body) else {
            remove(recipe)
            return nil
        }
        // The cameras used least are the first to go.
        try? FileManager.default.setAttributes([.modificationDate: Date.now], ofItemAtPath: file.path)
        return payload
    }

    /// A full phone only means painting the body again next time.
    func save(_ payload: [String: String], for recipe: String) {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        guard let body = try? encoder.encode(payload) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? (Data(SHA256.hash(data: body)) + body).write(to: file(recipe), options: .atomic)
        prune()
    }

    func remove(_ recipe: String) { try? FileManager.default.removeItem(at: file(recipe)) }

    private func prune() {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys),
                                                                  options: .skipsHiddenFiles)) ?? []
        let dated = files.map { file in
            let values = try? file.resourceValues(forKeys: keys)
            return (file: file, date: values?.contentModificationDate ?? .distantPast, size: values?.fileSize ?? 0)
        }
        var room = byteLimit
        for entry in dated.sorted(by: { $0.date > $1.date }) {
            if entry.file.lastPathComponent.hasPrefix(painter + "-") {
                room -= entry.size
                if room >= 0 { continue }
            }
            try? FileManager.default.removeItem(at: entry.file)
        }
    }
}

/// Paint the same shell as Try from the saved recipe, including bags from older builds.
/// WebKit only sees the recipe and a blank finder. The camera session stays native.
@MainActor enum WorkshopBodyRenderer {
    private final class Box {
        let shell: WorkshopShell
        init(_ shell: WorkshopShell) { self.shell = shell }
    }

    private static let shells: NSCache<NSString, Box> = {
        let cache = NSCache<NSString, Box>()
        cache.countLimit = 4
        return cache
    }()

    /// From memory only, for badges and swipes that have a smaller picture to fall back on.
    static func cached(_ id: String) -> WorkshopShell? { shells.object(forKey: id as NSString)?.shell }

    /// From memory, or failing that from the last time it was painted. It reads and checks a file while the
    /// caller waits, so a view never asks for it: `render` does the same without holding up the screen.
    static func ready(_ id: String) -> WorkshopShell? {
        if let shell = cached(id) { return shell }
        let recipe = String(id.dropFirst("workshop.".count))
        guard id.hasPrefix("workshop."), let store = WorkshopBodyStore.shared,
              let payload = store.load(recipe) else { return nil }
        guard let shell = try? WorkshopShell(payload), shell.revision.id == recipe else {
            store.remove(recipe)
            return nil
        }
        shells.setObject(Box(shell), forKey: id as NSString)
        return shell
    }

    /// The last painting of a body, read and checked away from the screen.
    private static func kept(_ recipe: String) async -> WorkshopShell? {
        await Task.detached(priority: .userInitiated) { () -> WorkshopShell? in
            // The first use of the store reads and hashes the whole template, so that happens here too.
            guard let store = WorkshopBodyStore.shared, let payload = store.load(recipe) else { return nil }
            guard let shell = try? WorkshopShell(payload), shell.revision.id == recipe else {
                store.remove(recipe)
                return nil
            }
            return shell
        }.value
    }

    static func render(_ revision: RecipeRevision) async throws -> WorkshopShell {
        let id = "workshop." + revision.id
        if let shell = cached(id) { return shell }
        if let shell = await kept(revision.id) {
            shells.setObject(Box(shell), forKey: id as NSString)
            return shell
        }
        guard let page = Bundle.main.url(forResource: "BodyTemplate", withExtension: "html")
        else { throw ProofError.badFrame }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: .zero, configuration: config)
        web.loadHTMLString(try String(contentsOf: page, encoding: .utf8), baseURL: nil)
        defer { web.stopLoading() }
        let deadline = ContinuousClock.now + .seconds(8)
        repeat {
            try await Task.sleep(for: .milliseconds(25))
            guard ContinuousClock.now < deadline else { throw ProofError.badFrame }
        } while web.isLoading
        let result = try await web.callAsyncJavaScript("""
            await Promise.all([document.fonts.load('18px Grotesque'), document.fonts.load('18px Hand')]);
            return nativeShell(Recipe.check(JSON.parse(recipe)));
            """, arguments: ["recipe": String(decoding: revision.data, as: UTF8.self)], in: nil, contentWorld: .page)
        guard let payload = result as? [String: String] else { throw ProofError.badFrame }
        let shell = try WorkshopShell(payload)
        guard shell.revision.id == revision.id else { throw ProofError.invalidRecipe }
        shells.setObject(Box(shell), forKey: id as NSString)
        if let store = WorkshopBodyStore.shared {
            await Task.detached { store.save(payload, for: revision.id) }.value
        }
        return shell
    }
}

struct CarriedWorkshopBody: View {
    let model: CameraModel
    let revision: RecipeRevision
    let tile: Data?
    let current: Bool
    @State private var shell: WorkshopShell?
    @State private var failed = false
    @State private var attempt = 0
    /// A finger is on the plain shutter. Swapping it for the real one now would lose the release.
    @State private var pressingStandIn = false

    var body: some View {
        GeometryReader { box in
            let scale = min(box.size.width / 1200, box.size.height / 790)
            Group {
                if !pressingStandIn, let shell = shell ?? WorkshopBodyRenderer.cached("workshop." + revision.id) {
                    WorkshopFace(shell: shell, scale: scale, flash: current && model.flashOn,
                                 grid: current && model.showsGrid, timer: model.timerRemaining != nil,
                                 front: model.isFront, focusLocked: model.focusLocked, canShoot: canShoot,
                                 playLabel: "Review last picture", shutterValue: shell.recipe.name,
                                 pressShutter: pressShutter, activate: activate,
                                 controlsDisabled: { _ in !current || !model.canSwipeCamera },
                                 recording: current && model.status == .recording,
                                 canRecord: current && (model.canSwipeCamera || model.status == .recording),
                                 holdShutter: holdShutter, toggleVideo: { activate("Record") }) {
                        LiveScreen(model: model, unit: 6 * scale,
                                   style: ScreenStyle(logo: shell.recipe.name, tagline: "", badge: ""), bare: true)
                    }
                } else {
                    standIn(scale: scale)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        // Putting the camera away takes its shutter with it, so no release will come.
        .onChange(of: current) { if !current { pressingStandIn = false } }
        .task(id: attempt) {
            failed = false
            do {
                let rendered = try await WorkshopBodyRenderer.render(revision)
                if !Task.isCancelled { shell = rendered }
            }
            catch { if !Task.isCancelled { failed = true } }
        }
    }

    /// The camera works before its body is painted: a live picture and a plain shutter, where the real ones will be.
    private func standIn(scale: CGFloat) -> some View {
        let places = WorkshopShell.places(for: revision)
        let finder = places.finder.applying(CGAffineTransform(scaleX: scale, y: scale))
        let shutter = places.shutter.applying(CGAffineTransform(scaleX: scale, y: scale))
        return ZStack {
            if let tile, let thumbnail = UIImage(data: tile) {
                Image(uiImage: thumbnail).resizable().opacity(0.45).accessibilityHidden(true)
            }
            if current {
                // This also covers the tiny sample picture in the thumbnail's finder.
                LiveScreen(model: model, unit: 6 * scale, style: ScreenStyle(logo: "", tagline: "", badge: ""), bare: true)
                    .frame(width: finder.width, height: finder.height)
                    .clipShape(RoundedRectangle(cornerRadius: 8 * scale))
                    .position(x: finder.midX, y: finder.midY)
                Circle().fill(.white.opacity(canShoot ? 0.85 : 0.4)).strokeBorder(.black.opacity(0.35), lineWidth: 2)
                    .frame(width: max(44, shutter.width), height: max(44, shutter.height))
                    .position(x: shutter.midX, y: shutter.midY)
                    .allowsHitTesting(false).accessibilityHidden(true)
                WorkshopShutter(size: shutter.size, canShoot: canShoot, press: pressShutter,
                                hold: { down in pressingStandIn = down; holdShutter(down) },
                                recording: model.status == .recording, toggleVideo: { activate("Record") })
                    .accessibilityIdentifier("workshop-plain-shutter")
                    .position(x: shutter.midX, y: shutter.midY)
            }
        }
        .frame(width: 1200 * scale, height: 790 * scale)
        // On the side away from the shutter, which is all there is to shoot with if painting fails.
        .overlay(alignment: places.shutter.midX < 600 ? .bottomTrailing : .bottomLeading) {
            Group {
                if failed {
                    Button("Reload camera") { attempt += 1 }.buttonStyle(.borderedProminent)
                } else {
                    ProgressView().tint(.white).accessibilityLabel("Loading camera")
                }
            }.padding(12).allowsHitTesting(failed)
        }
    }

    // The finger is still on the shutter while a video starts and runs.
    private var canShoot: Bool { current && model.status != .saving }

    private func pressShutter() {
        // A very quick tap can finish without ever reporting "down".
        if model.takesShutterTap() { Task { await model.shutter() } }
    }

    private func holdShutter(_ down: Bool) {
        guard current else { return }
        if down { model.shutterDown() } else { Task { await model.shutterUp() } }
    }

    private func activate(_ name: String) {
        guard current, model.camera.workshopRevision?.id == revision.id else { return }
        Feedback.button()
        switch name {
        case "Flash", "Flashbulb": model.flashOn.toggle()
        case "Grid": model.showsGrid.toggle()
        case "Timer": Task { await model.selfTimer(seconds: 3) }
        case "Flip": Task { await model.flipCamera() }
        case "Focus": Task { await model.toggleWorkshopFocus() }
        case "Play": Task { await model.reviewLast() }
        case "Wide": model.zoom = max(1, model.zoom - 0.5)
        case "Tele": model.zoom = min(4, model.zoom + 0.5)
        case "Record": Task { await model.toggleRecording() }
        default: break
        }
    }
}
