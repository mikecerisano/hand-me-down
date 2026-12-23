import CoreImage
import UIKit

/// Where a camera on the Workshop bench stands with the bag.
enum BagPlace: Equatable, Sendable {
    case new, inBag
    /// A camera in the bag has this name already, so this one is most likely a tweak of it.
    /// `shared` when others have the name too, and this is the one that was opened.
    case older(id: String, shared: Bool = false)

    /// The same rule as `olderVersion` in the editor's bag.js. `origin` is the camera this one was opened
    /// from. It settles which to replace when several share a name. Without it there is no guessing: the
    /// camera goes in as a new one, because replacing the wrong one would lose it.
    static func of(_ revision: RecipeRevision, openedFrom origin: String?, in bag: [HandmadeCamera]) -> BagPlace {
        guard !bag.contains(where: { $0.id == revision.id }) else { return .inBag }
        func plain(_ name: String) -> String { name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        guard let name = try? WorkshopRecipe(json: revision.data).name else { return .new }
        let same = bag.filter { plain($0.name) == plain(name) }
        if let opened = same.first(where: { $0.id == origin }) { return .older(id: opened.id, shared: same.count > 1) }
        guard same.count == 1, let only = same.first else { return .new }
        return .older(id: only.id)
    }
}

/// What Try asks before a camera goes into the bag. A new camera needs no question unless REC was pressed.
struct BagOffer: Equatable {
    struct Choice: Identifiable, Equatable {
        let title: String
        var replacing: String? = nil
        var id: String { title }
    }
    let place: BagPlace
    /// REC was pressed: leave the Workshop with the camera in hand, because only a carried camera films.
    let film: Bool
    /// On an open Duo the camera is on the other side.
    let closesPhone: Bool

    static func needed(for place: BagPlace, film: Bool) -> Bool {
        if case .older = place { return true }
        return film
    }

    var title: String {
        if case .older = place { return "Replace the one in your bag?" }
        return "Film with this camera?"
    }

    var message: String {
        var lines = [String]()
        if case .older(_, let shared) = place {
            lines.append(shared ? "More than one camera in your bag has this name. This replaces the one you opened."
                                : "You already have a camera with this name.")
            lines.append("Photos you took with it won’t change.")
        }
        if film {
            lines.append(place == .inBag ? "REC works once you leave the Workshop." : "REC works once it’s in your bag.")
            if closesPhone { lines.append("Close the phone to start filming.") }
        }
        return lines.joined(separator: " ")
    }

    var choices: [Choice] {
        switch place {
        case .new: [Choice(title: "Add to bag and pick up")]
        case .inBag: [Choice(title: "Pick it up")]
        case .older(let id, _): [Choice(title: "Replace it", replacing: id), Choice(title: "Keep both")]
        }
    }
}

/// How Try reaches the bag. The bridge fills this in, so the camera screen never touches files.
@MainActor struct WorkshopTryBag {
    /// Nil when the bag can’t be read.
    let place: @MainActor () async -> BagPlace?
    let add: @MainActor (_ replacing: String?) async throws -> Void
}

/// The small picture of a handmade camera in the bag, drawn here when the editor isn't there to do it.
enum WorkshopTile {
    /// The pier scene as this camera would print it. Never the photographer's own picture.
    static func sample(_ recipe: WorkshopRecipe, longEdge: CGFloat) async -> CGImage? {
        await Task.detached(priority: .userInitiated) { () -> CGImage? in
            guard let url = Bundle.main.url(forResource: "workshop-pier.png", withExtension: "bin"),
                  let data = try? Data(contentsOf: url), let pier = CIImage(data: data) else { return nil }
            var framing = Edits()
            framing.aspect = recipe.aspect
            let small = LookRenderer.resize(LookRenderer.apply(framing, to: pier), longEdge: longEdge)
            return WorkshopLook(id: "tile", recipe: recipe).processed(small)
        }.value
    }

    /// The whole camera with the sample scene in its finder.
    @MainActor static func picture(_ shell: WorkshopShell, width: CGFloat) async -> UIImage {
        let scale = width / 1200
        let finder = shell.finder.applying(CGAffineTransform(scaleX: scale, y: scale))
        let scene = await sample(shell.recipe, longEdge: min(1000, max(160, finder.width.rounded(.up))))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: (790 * scale).rounded()), format: format).image { context in
            shell.image.draw(in: CGRect(x: 0, y: 0, width: width, height: 790 * scale))
            UIColor(red: 0.09, green: 0.157, blue: 0.141, alpha: 1).setFill()
            context.fill(finder)
            guard let scene else { return }
            let fit = min(finder.width / CGFloat(scene.width), finder.height / CGFloat(scene.height))
            let size = CGSize(width: CGFloat(scene.width) * fit, height: CGFloat(scene.height) * fit)
            UIImage(cgImage: scene).draw(in: CGRect(x: finder.midX - size.width / 2, y: finder.midY - size.height / 2,
                                                    width: size.width, height: size.height))
        }
    }

    /// The size and form the shelf keeps, as the editor sends it.
    @MainActor static func encoded(_ shell: WorkshopShell) async -> String {
        await picture(shell, width: 360).pngData()?.base64EncodedString() ?? ""
    }
}
