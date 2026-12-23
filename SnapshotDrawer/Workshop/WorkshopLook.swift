import CoreImage
import os

extension WorkshopRecipe {
    /// Reuse the same quiet recordings as the corresponding built-in bodies.
    var shutterSound: (clip: Clips.Clip, volume: Float) {
        switch body {
        case "Instant": (.instantEject, 0.55)
        case "Toy": (.plasticShutter, 0.6)
        case "Rangefinder": (.motorShutter, 0.55)
        case "Cinema": (.marquee, 0.61)
        case "Studio": (.sitter, 0.6)
        case "VHS": (.camcorderShutter, 0.6)
        default: (.digitalShutter, 0.6)
        }
    }

    var aspect: Double {
        switch frame {
        case "1:1": 1
        case "4:3": 4.0 / 3
        default: 1000.0 / 418
        }
    }
}

/// Recipes already checked, by the camera's ID. The drawer asks about every handmade print each time it is
/// laid out, and checking one means reading it three times over and hashing it.
enum HandmadeRecipes {
    private struct Kept: Sendable {
        let data: Data
        /// Nil when the print's data turned out not to be that camera.
        let recipe: WorkshopRecipe?
    }
    private static let kept = OSAllocatedUnfairLock(initialState: [String: Kept]())

    static func recipe(cameraID: String, data: Data) -> WorkshopRecipe? {
        if let known = kept.withLock({ $0[cameraID] }), known.data == data { return known.recipe }
        var recipe: WorkshopRecipe?
        if let revision = try? RecipeRevision(data), cameraID == "workshop." + revision.id {
            recipe = try? WorkshopRecipe(json: revision.data)
        }
        let found = Kept(data: data, recipe: recipe)
        kept.withLock { all in
            if all.count >= 256 { all.removeAll() }
            all[cameraID] = found
        }
        return recipe
    }
}

// A print owns its recipe. The mutable bag is never consulted to render it.
extension PhotoRecord {
    var handmade: WorkshopRecipe? {
        guard cameraID.hasPrefix("workshop."), let workshopData else { return nil }
        return HandmadeRecipes.recipe(cameraID: cameraID, data: workshopData)
    }

    var handmadeSpec: CameraSpec? {
        guard let recipe = handmade else {return nil}
        // Only used for this print’s look sheet. Never add to the global catalog.
        return CameraSpec(body:.pointAndShoot,look:WorkshopLook(id:cameraID,recipe:recipe),
                          name:recipe.name,era:"Workshop",trait:recipe.palette + " · " + recipe.frame,
                          shutterSound:recipe.shutterSound,hasDateStamp:false,hasFlash:false)
    }

    var appliedSpec: CameraSpec {
        if cameraID == lookID, let spec = handmadeSpec {return spec}
        return CameraCatalog.camera(id:lookID)
    }

    var printLook: any Look {
        if lookID == cameraID, let handmade { return WorkshopLook(id: cameraID, recipe: handmade) }
        return LookRegistry.look(id: lookID)
    }
}

struct WorkshopLook: Look {
    let id: String
    let recipe: WorkshopRecipe
    let workingLongEdge: CGFloat = 1000
    var liveCurve: [Float]? = nil

    func applyingGate(_ edits: Edits?) -> Edits {
        var result = edits ?? Edits()
        if result.aspect == nil { result.aspect = recipe.aspect }
        return result
    }
    // A square finder keeps only the short side of a 4:3 sensor.
    // Allow room for the gate before grading, up to the proof resolution.
    func previewEdge(_ edge: CGFloat, edits: Edits?) -> CGFloat {
        let proof = min(edge, workingLongEdge)
        return proof * CGFloat(edits?.zoom ?? 1) * (edits?.aspect == nil ? 1 : 1.4)
    }

    func frame(_ image: CIImage, _ request: RenderRequest) -> CIImage { image }

    func treatment(_ image: CIImage, _ request: RenderRequest) -> CIImage {
        guard let output = processed(image) else { return image }
        let box = image.extent.integral
        return CIImage(cgImage:output).transformed(by:CGAffineTransform(translationX:box.minX,y:box.minY))
    }

    // Keep glow, light detection and grain on the original 1,000-pixel grid.
    // Apply the grade at export resolution. A failed export must never yield a plain photo.
    func finished(_ image: CIImage) throws -> CGImage {
        let proof = LookRenderer.resize(image, longEdge: workingLongEdge)
        let full = LookRenderer.resize(image, longEdge: LookRenderer.outputLongEdge)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let maps = Self.bytes(proof, space: space), var pixels = Self.bytes(full, space: space)
        else { throw RenderError.renderFailed }
        let engine = try WorkshopPrint(rgba: maps, width: Int(proof.extent.width), height: Int(proof.extent.height))
        let w = Int(full.extent.width), h = Int(full.extent.height)
        try engine.developDetail(recipe, rgba: &pixels, width: w, height: h)
        guard let cg = Self.bitmap(pixels, w, h, space) else { throw RenderError.renderFailed }
        return cg
    }

    // The finder already consumes CGImage. Avoid a second Core Image round trip per frame.
    func processed(_ image: CIImage, texture: WorkshopPrint.Texture? = nil, drift: Int = 0) -> CGImage? {
        let box = image.extent.integral
        guard max(box.width,box.height) <= workingLongEdge,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let raw = Self.bytes(image, space: space) else { return nil }
        let w = Int(box.width), h = Int(box.height)
        guard let engine = try? WorkshopPrint(rgba:raw,width:w,height:h,texture:texture) else { return nil }
        return Self.bitmap(engine.render(recipe, preparedCurve:liveCurve, drift:drift),w,h,space)
    }

    private static func bytes(_ image: CIImage, space: CGColorSpace) -> [UInt8]? {
        let box = image.extent.integral
        guard box.width > 0, box.height > 0, max(box.width,box.height) <= LookRenderer.outputLongEdge,
              let source = LookRenderer.context.createCGImage(image, from: box, format: .RGBA8, colorSpace: space)
        else { return nil }
        let w = source.width, h = source.height
        var raw = [UInt8](repeating:0, count:w*h*4)
        let drawn = raw.withUnsafeMutableBytes { ptr in
            guard let ctx = CGContext(data:ptr.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,
                                      space:space,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(source, in:CGRect(x:0,y:0,width:w,height:h))
            return true
        }
        return drawn ? raw : nil
    }

    private static func bitmap(_ pixels: [UInt8], _ w: Int, _ h: Int, _ space: CGColorSpace) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let output = CGImage(width:w,height:h,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:w*4,space:space,
                                   bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.noneSkipLast.rawValue),
                                   provider:provider,decode:nil,shouldInterpolate:false,intent:.defaultIntent) else {return nil}
        return output
    }
}

// Workshop Try and the everyday camera carousel share one finder treatment.
actor WorkshopFinder {
    private var look: WorkshopLook
    private var texture: WorkshopPrint.Texture?
    let edits: Edits
    init(_ look: WorkshopLook, edits: Edits) { self.look = look; self.edits = edits }

    /// A frame for a video is drawn larger, at an even size the movie encoder accepts,
    /// and its grain moves. Pass its number in the clip as `movieFrame`.
    func render(_ frame: CameraFrame, movieFrame: UInt64? = nil) -> CGImage? {
        guard !Task.isCancelled else {return nil}
        // The recipe is fixed for this session. Calculate 65,537 entries only once.
        if look.liveCurve == nil {look.liveCurve = WorkshopPrint.tone(look.recipe)}
        let crop = LookRenderer.apply(edits, to:frame.image)
        var small = LookRenderer.resize(crop, longEdge: movieFrame == nil ? 300 : Self.movieEdge(crop.extent.size))
        if movieFrame != nil {
            let box = small.extent.integral
            small = small.cropped(to: CGRect(x: box.minX, y: box.minY, width: CGFloat(Int(box.width) & ~1),
                                             height: CGFloat(Int(box.height) & ~1)))
        }
        let size = small.extent.integral.size
        guard (1...1000).contains(size.width), (1...1000).contains(size.height) else { return nil }
        let w = Int(size.width), h = Int(size.height)
        if texture?.matches(width: w, height: h, recipe: look.recipe) != true {
            texture = WorkshopPrint.Texture(width: w, height: h, recipe: look.recipe)
        }
        // Any large step between frames will do. The grain has no visible seam.
        let drift = movieFrame.map { Int(($0 &* 48_271) % UInt64(w*h)) } ?? 0
        return look.processed(small, texture: texture, drift: drift)
    }

    /// About the same number of pixels whatever the frame's shape, so that every camera keeps up.
    static func movieEdge(_ size: CGSize) -> CGFloat {
        let long = max(size.width, size.height), short = max(1, min(size.width, size.height))
        return min(960, (400_000 * long / short).squareRoot().rounded(.down))
    }
}
