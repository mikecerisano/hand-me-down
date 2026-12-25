import CoreImage
import Foundation

/// What varies from one render of a photo to the next.
struct RenderRequest: Sendable {
    var flashFired: Bool
    /// The date to burn into the corner, or nil for no stamp.
    var dateStamp: Date?
    /// Decides the noise pattern, so the same photo always renders the same way.
    var seed: UInt64
    /// True for the moving picture in a viewfinder. One-off accidents, such as stray light on a frame,
    /// belong on finished prints only: on a live view they would flash on and off.
    var isLive = false
    /// True when someone has chosen the picture's shape in the editor. A camera with a shape of its own
    /// (the instant camera's square) then leaves the shape alone.
    var keepsShape = false
    /// Camera-specific ruler from -1 to 1. Zero is the camera's original treatment.
    var effect = 0.0
    /// Set only for frames going into a recording. Previewing a still keeps the gate steady.
    var movieFrame: UInt64?
    var balanceBacklight = false
    var finderLight: FinderLight?
    /// Which film engine it is developed for. Nil for photos from before there was one, which keep their look.
    var film: Int?

    private var engine: Int { film ?? 0 }
    /// Whether this photo gets the camera's film recipe, or was taken before the camera had one.
    func isOnFilm(_ look: any Look) -> Bool { look.onFilm && engine >= look.filmSince }
    /// How the light above white is held in what a film camera is handed.
    var fold: SceneLight.Fold { isLive || engine >= 2 ? SceneLight.screen : SceneLight.raw }

    func development(for look: any Look) -> LookRenderer.Development {
        // Since the second engine every camera starts from the picture its finder had, bright end included.
        if engine >= 2 { return .matched(flashFired ? nil : finderLight, flash: flashFired, faces: look.onFilm) }
        if isOnFilm(look) { return .film(finderLight, flash: flashFired) }
        // A photo that carries its finder's brightness is made to match it, whichever camera prints it.
        if !flashFired, let finderLight, finderLight.solved {
            return .finder(finderLight, quiet: look is PackLook || look is WorkshopLook)
        }
        // Handmade Bayer originals use the same finder-referenced development.
        // HEIC shots have no Workshop meter reading and keep their own processing.
        guard look is PackLook || look is WorkshopLook else { return .standard }
        return .pack(flash: flashFired, light: flashFired ? nil : finderLight)
    }

    /// The photo with no look on it, as bright as its finder was.
    var plainDevelopment: LookRenderer.Development {
        if engine >= 2 { return .matched(flashFired ? nil : finderLight, flash: flashFired, faces: false) }
        guard !flashFired, let finderLight, finderLight.solved else { return .standard }
        return .finder(finderLight, quiet: false)
    }

    /// For cameras made of big square pixels the look is their coarseness: lighter means finer pixels.
    var detail: CGFloat { CGFloat(pow(2, -effect)) }
    /// For looks using the standard effect ruler, how much treatment to mix over the original.
    var mix: CGFloat { CGFloat(1 + effect * (effect < 0 ? 0.7 : 0.5)) }
}

/// One camera's photo recipe: a picture treatment and a frame, applied separately.
protocol Look: Sendable {
    var id: String { get }
    /// The long edge, in pixels, of the sensor this look imitates.
    var workingLongEdge: CGFloat { get }
    /// Colour, noise, softness and so on. Works at whatever size it is given.
    func treatment(_ image: CIImage, _ request: RenderRequest) -> CIImage
    /// Shape, border and date stamp.
    func frame(_ image: CIImage, _ request: RenderRequest) -> CIImage
    var pixelated: Bool { get }
    /// This look interprets the effect ruler itself, so no global blend is needed.
    var handlesEffect: Bool { get }
    /// Shot on the film engine, which wants the scene's whole range of light.
    var onFilm: Bool { get }
    /// The first engine it was on film for.
    var filmSince: Int { get }
    /// Drawn afresh for photos taken since the film engine. Earlier ones keep the old recipe.
    var remade: Bool { get }
    /// What the glass does to the shape of the picture. It comes before any crop, so moving a crop about
    /// never bends the picture differently.
    func lens(_ image: CIImage, _ request: RenderRequest) -> CIImage
}

extension Look {
    /// True for looks made of big square pixels, which must be enlarged without smoothing.
    var pixelated: Bool { false }
    var handlesEffect: Bool { pixelated }
    var onFilm: Bool { false }
    var filmSince: Int { 1 }
    var remade: Bool { onFilm }
    func lens(_ image: CIImage, _ request: RenderRequest) -> CIImage { image }
}

enum LookRegistry {
    static let all = CameraCatalog.all.map(\.look)

    /// An unknown id (for example a photo recovered without its settings) gets the first camera's look.
    static func look(id: String) -> any Look {
        CameraCatalog.camera(id: id).look
    }
}
