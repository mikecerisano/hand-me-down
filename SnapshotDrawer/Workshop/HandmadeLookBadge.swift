import SwiftUI

/// Small pictures of handmade cameras for the prints they took. A print carries its
/// own recipe, so its camera can be drawn even after it has left the bag.
@MainActor enum HandmadeThumbnails {
    private static let pictures: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 60
        return cache
    }()
    private static var drawing = [String: Task<UIImage?, Never>]()
    /// Each new camera needs a web view for a moment. Draw one at a time.
    private static var last: Task<UIImage?, Never>?

    static func cached(_ id: String) -> UIImage? { pictures.object(forKey: id as NSString) }

    static func load(_ record: PhotoRecord) async -> UIImage? {
        let id = record.cameraID
        if let picture = cached(id) { return picture }
        if let running = drawing[id] { return await running.value }
        guard let data = record.workshopData, let revision = try? RecipeRevision(data),
              id == "workshop." + revision.id else { return nil }
        let previous = last
        let task = Task { () -> UIImage? in
            _ = await previous?.value
            var source = WorkshopBodyRenderer.cached(id)?.image
                ?? Finds.shared.resolve(id)?.workshopTile.flatMap { UIImage(data: $0) }
            if source == nil { source = try? await WorkshopBodyRenderer.render(revision).image }
            // Three pixels to a point at the size of the badge.
            return await source?.byPreparingThumbnail(ofSize: CGSize(width: 132, height: 87))
        }
        drawing[id] = task
        last = task
        let picture = await task.value
        drawing[id] = nil
        if let picture { pictures.setObject(picture, forKey: id as NSString) }
        return picture
    }
}

/// The handmade counterpart of `CameraLookBadge`. Its name stands in until the picture is ready.
struct HandmadeLookBadge: View {
    let record: PhotoRecord
    let name: String
    @State private var picture: (id: String, image: UIImage)?

    var body: some View {
        Group {
            if let image = HandmadeThumbnails.cached(record.cameraID) ?? (picture?.id == record.cameraID ? picture?.image : nil) {
                // A little larger than the drawn badges, which leave out the detail a real body has.
                Image(uiImage: image).resizable().scaledToFit().frame(width: 38, height: 25)
                    .shadow(color: .black.opacity(0.55), radius: 1, y: 1)
            } else {
                Text(name).modifier(Taped(tape: .blue, size: 11, lean: -1))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Camera look: \(name)")
        .accessibilityAddTraits(.isImage)
        .allowsHitTesting(false)
        .task(id: record.cameraID) {
            if let image = await HandmadeThumbnails.load(record) { picture = (record.cameraID, image) }
        }
    }
}
