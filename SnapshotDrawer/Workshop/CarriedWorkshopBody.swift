import SwiftUI
import WebKit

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

    static func cached(_ id: String) -> WorkshopShell? {
        shells.object(forKey: id as NSString)?.shell
    }

    static func render(_ revision: RecipeRevision) async throws -> WorkshopShell {
        let id = "workshop." + revision.id
        if let shell = cached(id) { return shell }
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

    var body: some View {
        GeometryReader { box in
            if let shell {
                let scale = min(box.size.width / 1200, box.size.height / 790)
                WorkshopFace(shell: shell, scale: scale, flash: current && model.flashOn,
                             grid: current && model.showsGrid, timer: model.timerRemaining != nil,
                             front: model.isFront, focusLocked: model.focusLocked,
                             // The finger is still on the shutter while a video starts and runs.
                             canShoot: current && model.status != .saving,
                             playLabel: "Review last picture", shutterValue: shell.recipe.name,
                             pressShutter: {
                                 // A very quick tap can finish without ever reporting "down".
                                 if !model.shutterPressIsBeingHandled { Task { await model.shutter() } }
                             }, activate: activate,
                             controlsDisabled: { _ in !current || !model.canSwipeCamera },
                             recording: current && model.status == .recording,
                             canRecord: current && (model.canSwipeCamera || model.status == .recording),
                             holdShutter: { down in
                                 guard current else { return }
                                 if down { model.shutterDown() } else { Task { await model.shutterUp() } }
                             }) {
                    LiveScreen(model: model, unit: 6 * scale,
                               style: ScreenStyle(logo: shell.recipe.name, tagline: "", badge: ""), bare: true)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if failed {
                Button("Reload camera") { attempt += 1 }
                    .buttonStyle(.borderedProminent).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                // Keep the body in place through a cold start. Never present the
                // tiny sample finder in the thumbnail as a shootable live frame.
                ZStack {
                    if let tile, let thumbnail = UIImage(data: tile) {
                        Image(uiImage: thumbnail).resizable().scaledToFit().opacity(0.45)
                            .accessibilityHidden(true)
                    }
                    ProgressView("Loading camera").tint(.white).foregroundStyle(.white)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: attempt) {
            failed = false
            do {
                let rendered = try await WorkshopBodyRenderer.render(revision)
                if !Task.isCancelled { shell = rendered }
            }
            catch { if !Task.isCancelled { failed = true } }
        }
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
