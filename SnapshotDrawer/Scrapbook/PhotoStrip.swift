import CoreImage
import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

struct PhotoStripSelection: Identifiable, Sendable {
    var id: UUID { prints[0].id }
    let prints: [PhotoRecord]

    /// Keep each booth strip printable. Five pictures split into three and two, never four and a singleton.
    static func group(_ records: [PhotoRecord]) -> [Self] {
        guard records.count >= 2, records.allSatisfy({ !$0.isVideo }) else { return [] }
        var ordered = records.sorted {
            if $0.capturedAt == $1.capturedAt { return $0.id.uuidString < $1.id.uuidString }
            return $0.capturedAt < $1.capturedAt
        }[...]
        var groups: [Self] = []
        while !ordered.isEmpty {
            let count = ordered.count == 5 ? 3 : min(4, ordered.count)
            groups.append(Self(prints: Array(ordered.prefix(count))))
            ordered = ordered.dropFirst(count)
        }
        return groups
    }

    /// Never reconstruct a hidden camera/date caption in the strip footer.
    var footerDate: String {
        let days = prints.map { $0.stampDate() }
        guard prints.allSatisfy(\.showsCaption), let first = days.min(), let last = days.max() else { return "" }
        let formatter = DateIntervalFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: first, to: last)
    }

    private init(prints: [PhotoRecord]) { self.prints = prints }
}

struct PhotoStrip: Sendable {
    let preview: CGImage
    let jpeg: Data
}

/// Develop each frame at print resolution. The exported JPEG contains only the printed pixels.
actor PhotoStripPrinter {
    let library: PhotoLibrary

    init(library: PhotoLibrary) { self.library = library }

    func individual(_ record: PhotoRecord) async throws -> Data {
        let url = await library.originalURL(for: record)
        try Task.checkCancellation()
        return try LookRenderer().jpeg(of: record, originalAt: url)
    }

    func make(_ selection: PhotoStripSelection) async throws -> PhotoStrip {
        var sources: [URL] = []
        for record in selection.prints { sources.append(await library.originalURL(for: record)) }
        var frames: [CGImage] = []
        for (record, url) in zip(selection.prints, sources) {
            try Task.checkCancellation()
            let frame: CGImage = try autoreleasepool {
                let full = try LookRenderer().finished(originalAt: url, look: record.printLook,
                                                        request: record.renderRequest, edits: record.edits)
                let small = LookRenderer.resize(CIImage(cgImage: full), longEdge: 1400)
                guard let frame = LookRenderer.context.createCGImage(small, from: small.extent.integral) else {
                    throw RenderError.renderFailed
                }
                return frame
            }
            frames.append(frame)
        }
        try Task.checkCancellation()
        return try Self.compose(frames, stamp: selection.footerDate)
    }

    private static func compose(_ frames: [CGImage], stamp: String) throws -> PhotoStrip {
        let width: CGFloat = 1000, margin: CGFloat = 34, gap: CGFloat = 16
        let aperture = width - 2 * margin
        // Keep the edges of every picture. Extra-tall portraits sit in a dark print gate.
        let sizes = frames.map { frame in
            let scale = min(aperture / CGFloat(frame.width), 1400 / CGFloat(frame.height))
            return CGSize(width: (CGFloat(frame.width) * scale).rounded(), height: (CGFloat(frame.height) * scale).rounded())
        }
        let height = margin + sizes.reduce(0) { $0 + $1.height } + gap * CGFloat(frames.count - 1) + 125
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let image = UIGraphicsImageRenderer(bounds: bounds, format: format).image { renderer in
            let ink = UIColor(red: 0.22, green: 0.15, blue: 0.15, alpha: 1)
            UIColor(red: 0.98, green: 0.965, blue: 0.925, alpha: 1).setFill()
            renderer.fill(bounds)
            var y = margin
            for (frame, size) in zip(frames, sizes) {
                ink.setFill()
                renderer.fill(CGRect(x: margin, y: y, width: aperture, height: size.height))
                UIImage(cgImage: frame).draw(in: CGRect(x: (width - size.width) / 2, y: y, width: size.width, height: size.height))
                y += size.height + gap
            }
            y += 9
            UIColor(red: 0.57, green: 0.13, blue: 0.12, alpha: 1).setFill()
            renderer.fill(CGRect(x: margin, y: y, width: aperture, height: 3))
            let brand = UIFont(name: "AvenirNextCondensed-HeavyItalic", size: 52) ?? .boldSystemFont(ofSize: 52)
            ("HandMeDown" as NSString).draw(at: CGPoint(x: margin, y: y + 8),
                                            withAttributes: [.font: brand, .foregroundColor: ink])
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .right
            (stamp as NSString).draw(in: CGRect(x: 330, y: y + 28, width: width - 330 - margin, height: 65),
                                     withAttributes: [.font: UIFont.monospacedDigitSystemFont(ofSize: 28, weight: .medium),
                                                      .foregroundColor: ink, .paragraphStyle: paragraph])
        }
        guard let preview = image.cgImage, let jpeg = image.jpegData(compressionQuality: 0.92) else { throw RenderError.renderFailed }
        return PhotoStrip(preview: preview, jpeg: jpeg)
    }
}

struct IndividualPrint: Transferable {
    let record: PhotoRecord
    let printer: PhotoStripPrinter

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .jpeg) { item in try await item.printer.individual(item.record) }
            .suggestedFileName { "HandMeDown-\($0.record.id.uuidString.prefix(8)).jpg" }
            .exportingCondition { !$0.record.isVideo }
        FileRepresentation(exportedContentType: .quickTimeMovie) { item in
            let url = await item.printer.library.originalURL(for: item.record)
            return SentTransferredFile(url)
        }.exportingCondition { $0.record.isVideo }
    }
}

struct StripItem: Transferable {
    let selection: PhotoStripSelection
    let printer: PhotoStripPrinter
    let prepared: Data?

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .jpeg) { item in
            if let prepared = item.prepared { return prepared }
            return try await item.printer.make(item.selection).jpeg
        }.suggestedFileName { "HandMeDown-Strip-\($0.selection.id.uuidString.prefix(8)).jpg" }
    }
}
