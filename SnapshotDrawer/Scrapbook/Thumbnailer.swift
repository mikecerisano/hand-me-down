import AVFoundation
import CoreImage

/// Renders thumbnails one at a time, off the main thread, so opening a full drawer stays responsive.
actor Thumbnailer {
    private let renderer = LookRenderer()

    /// One unedited source for the sliders or a sheet of samples.
    private var developedKept: (url: URL, edge: CGFloat, development: LookRenderer.Development, image: CGImage)?

    func discardDeveloped() { developedKept = nil }

    /// Lay the grain and blur on at `from` before reducing to the size of the print.
    /// A small sample should never go through the full viewer render first.
    func render(record: PhotoRecord, originalAt url: URL, longEdge: CGFloat, from: CGFloat = 1800, keepDeveloped: Bool = false) async -> CGImage? {
        guard !Task.isCancelled else { return nil }
        if record.isVideo {
            // A video already wears its look: show its first frame.
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: longEdge, height: longEdge)
            return try? await generator.image(at: .zero).image
        }
        // A cropped photo is developed larger, so the part that is kept still has detail.
        let workingEdge = max(longEdge, from)
        let request = record.renderRequest
        let look = record.printLook
        let workshop = look as? WorkshopLook
        let effective = workshop?.applyingGate(record.edits) ?? record.edits
        let needed = workshop?.previewEdge(workingEdge, edits: effective)
            ?? workingEdge * CGFloat(record.edits?.zoom ?? 1) * (record.edits?.aspect == nil ? 1 : 1.4)
        let development = request.development(for: look).forSource(url)
        let developed: CIImage
        if keepDeveloped, let kept = developedKept, kept.url == url, kept.edge == needed, kept.development == development {
            developed = CIImage(cgImage: kept.image)
        } else {
            guard let fresh = try? renderer.develop(originalAt: url, longEdge: needed, development: development),
                  !Task.isCancelled else { return nil }
            if keepDeveloped {
                // HEIC and JPEG decode at native size. Never retain a full camera
                // image just to show 240-point samples. Use the same pixels on
                // the first pass as on every subsequent pass.
                let edge = max(fresh.extent.width, fresh.extent.height)
                let source = edge > needed ? LookRenderer.resize(fresh, longEdge: needed) : fresh
                guard let image = LookRenderer.context.createCGImage(source, from: source.extent.integral) else { return nil }
                developedKept = (url, needed, development, image)
                developed = CIImage(cgImage: image)
            } else {
                developed = fresh
            }
        }
        guard !Task.isCancelled else { return nil }
        let original = LookRenderer.apply(effective, to: look.lens(developed, request), balanceBacklight: request.balanceBacklight)
        let longest = max(original.extent.width, original.extent.height)
        let fit = workingEdge / longest
        let picture = renderer.preview(frame: original, look: look,
                                       lcdSize: CGSize(width: original.extent.width * fit, height: original.extent.height * fit),
                                       request: request, live: false)
        let output = workingEdge > longEdge ? LookRenderer.resize(picture, longEdge: longEdge) : picture
        return LookRenderer.context.createCGImage(output, from: output.extent.integral)
    }
}
