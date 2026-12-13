import AVFoundation
import CoreImage

/// Renders thumbnails one at a time, off the main thread, so opening a full drawer stays responsive.
actor Thumbnailer {
    private let renderer = LookRenderer()

    /// `from` is the size the look is laid on at before the picture is brought down to `longEdge`. A look's
    /// grain and blur are a certain size on the picture: laid straight onto a small one they came out coarse
    /// and harsh, and the same print looked like a different photograph small and large.
    /// The original last developed for the sliders, kept so each step of a drag only has to relight it.
    private var developedKept: (url: URL, edge: CGFloat, image: CGImage)?

    func discardDeveloped() { developedKept = nil }

    func render(record: PhotoRecord, originalAt url: URL, longEdge: CGFloat, from: CGFloat = 1800, keepDeveloped: Bool = false) async -> CGImage? {
        guard !Task.isCancelled else { return nil }
        if !record.isVideo, longEdge < from {
            guard let big = await render(record: record, originalAt: url, longEdge: from) else { return nil }
            let small = LookRenderer.resize(CIImage(cgImage: big), longEdge: longEdge)
            return LookRenderer.context.createCGImage(small, from: small.extent.integral)
        }
        if record.isVideo {
            // A video already wears its look: show its first frame.
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: longEdge, height: longEdge)
            return try? await generator.image(at: .zero).image
        }
        // A cropped photo is developed larger, so the part that is kept still has detail.
        let needed = longEdge * CGFloat(record.edits?.zoom ?? 1) * (record.edits?.aspect == nil ? 1 : 1.4)
        let developed: CIImage
        if keepDeveloped, let kept = developedKept, kept.url == url, kept.edge == needed {
            developed = CIImage(cgImage: kept.image)
        } else {
            guard let fresh = try? renderer.develop(originalAt: url, longEdge: needed) else { return nil }
            developed = fresh
            if keepDeveloped, let image = LookRenderer.context.createCGImage(fresh, from: fresh.extent.integral) {
                developedKept = (url, needed, image)
            }
        }
        let original = LookRenderer.apply(record.edits, to: developed)
        let look = LookRegistry.look(id: record.lookID)
        let longest = max(original.extent.width, original.extent.height)
        let fit = longEdge / longest
        let picture = renderer.preview(frame: original, look: look,
                                       lcdSize: CGSize(width: original.extent.width * fit, height: original.extent.height * fit),
                                       request: record.renderRequest, live: false)
        return LookRenderer.context.createCGImage(picture, from: picture.extent.integral)
    }
}
