import CoreImage
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import SnapshotDrawer

private enum ExportLighting: String, CaseIterable {
    case capture, control, flash

    func request(effect: Double) -> RenderRequest {
        RenderRequest(flashFired: self == .flash, dateStamp: Date(timeIntervalSince1970: 1_199_188_800),
                      seed: 42, effect: effect, balanceBacklight: self == .capture)
    }

    func filename(input: URL, look: String, effect: Double) -> String {
        let lighting = self == .capture ? "" : "-" + rawValue
        let ends = PackCamera(rawValue: look)?.lookControl.ends ?? ("light", "heavy")
        let stop = effect == 0 ? "" : "-" + (effect < 0 ? ends.0 : ends.1)
        return input.deletingPathExtension().lastPathComponent + "-" + look + lighting + stop + ".jpg"
    }
}

func writeComparison(_ image: CGImage, to url: URL) throws {
    let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
    #expect(CGImageDestinationFinalize(destination))
}

@Test func comparisonLightingMatchesNewCapturesAndKeepsAnUntreatedControl() {
    let capture = ExportLighting.capture.request(effect: 0)
    let flash = ExportLighting.flash.request(effect: 0)
    let control = ExportLighting.control.request(effect: 0)
    #expect(capture.balanceBacklight && !capture.flashFired)
    #expect(!flash.balanceBacklight && flash.flashFired)
    #expect(!control.balanceBacklight && !control.flashFired)
    #expect(capture.seed == flash.seed && capture.seed == control.seed)
}

/// TEST_RUNNER_EXPORT_LIGHTING=all compares the same exposure under three
/// treatments. For a real flash comparison supply a separate flash exposure.
@Test(.enabled(if: ProcessInfo.processInfo.environment["EXPORT_DIR"] != nil))
func exportRendersForViewing() throws {
    let environment = ProcessInfo.processInfo.environment
    let directory = URL(fileURLWithPath: environment["EXPORT_DIR"]!)
    var inputs = [fixture("scene.heic"), fixture("portrait.dng")]
    // One or more extra pictures, separated by commas. With extras, the built-in test scenes are left out.
    if let extra = environment["EXPORT_EXTRA"] { inputs = extra.split(separator: ",").map { URL(fileURLWithPath: String($0)) } }
    let mode = environment["EXPORT_LIGHTING"] ?? "capture"
    let lights = mode == "all" ? ExportLighting.allCases : [try #require(ExportLighting(rawValue: mode))]
    let setting = environment["EXPORT_EFFECT"] ?? "0"
    let effects: [Double] = setting == "all" ? [-1.0, 0, 1] : [try #require(Double(setting))]
    try #require(effects.allSatisfy { abs($0) <= 1 })
    let wanted = environment["EXPORT_LOOK"].map { Set($0.split(separator: ",").map(String.init)) }
    let looks = LookRegistry.all.filter { wanted?.contains($0.id) ?? true }
    try #require(!looks.isEmpty && (wanted == nil || wanted?.count == looks.count))
    let renderer = LookRenderer()
    for input in inputs {
        for look in looks {
            for light in lights {
                for effect in effects {
                    try autoreleasepool {
                        let request = light.request(effect: effect)
                        let image = try renderer.finished(originalAt: input, look: look, request: request)
                        let name = light.filename(input: input, look: look.id, effect: effect)
                        try writeComparison(image, to: directory.appending(path: name))
                    }
                }
            }
        }
    }
}

/// Compare the same exposure in each surface. Timing includes drawing the
/// pixels, not just constructing Core Image's lazy filter graph. Run alone
/// with TEST_RUNNER_PROOF_INPUT and TEST_RUNNER_EXPORT_DIR for diagnostics.
@Test(.enabled(if: ProcessInfo.processInfo.environment["PROOF_INPUT"] != nil))
func proofCameraSurfaces() async throws {
    let env = ProcessInfo.processInfo.environment
    let input = URL(fileURLWithPath: try #require(env["PROOF_INPUT"]))
    let folder = URL(fileURLWithPath: try #require(env["EXPORT_DIR"]))
    let renderer = LookRenderer()
    let thumbnails = Thumbnailer()
    let clock = ContinuousClock()
    var report = ["camera\tfinder_ms\twarm_finder_ms\treview_ms\tdrawer_ms\tsample_ms\teditor_ms\tjpeg_ms\tfinder_error\treview_error\tdrawer_error\tsample_error\teditor_error"]
    func milliseconds(since start: ContinuousClock.Instant) -> String {
        let parts = start.duration(to: clock.now).components
        return String(format: "%.2f", Double(parts.seconds) * 1000 + Double(parts.attoseconds) / 1e15)
    }
    func small(_ image: CIImage) -> Pixels {
        Pixels(LookRenderer.resize(image, longEdge: 96))
    }
    for look in LookRegistry.all {
        var record = PhotoRecord(id: UUID(uuidString: "00000000-0000-002A-8000-000000000000")!,
                                 capturedAt: .now, cameraID: look.id, lookID: look.id,
                                 flashFired: false, dateStampOn: false, originalFilename: input.lastPathComponent)
        record.balanceBacklight = true
        let request = record.renderRequest
        // Exercise the same DNG development as the shutter review. This is
        // a controlled input for the finder, not a separate AV capture.
        let raw = try renderer.develop(originalAt: input, longEdge: 640, development: request.development(for: look))
        let frame = LookRenderer.resize(LookRenderer.apply(nil, to: raw, balanceBacklight: true), longEdge: 640)
        var row = [look.id]
        var start = clock.now
        let view = renderer.preview(frame: frame, look: look, lcdSize: frame.extent.size, request: record.renderRequest)
        let finder = try #require(LookRenderer.context.createCGImage(view, from: view.extent.integral))
        row.append(milliseconds(since: start))
        start = clock.now
        let warm = renderer.preview(frame: frame, look: look, lcdSize: frame.extent.size, request: record.renderRequest)
        _ = try #require(LookRenderer.context.createCGImage(warm, from: warm.extent.integral))
        row.append(milliseconds(since: start))
        start = clock.now
        let review = renderer.preview(frame: frame, look: look, lcdSize: frame.extent.size, request: request, live: false)
        let reviewed = try #require(LookRenderer.context.createCGImage(review, from: review.extent.integral))
        row.append(milliseconds(since: start))
        var samples = [small(CIImage(cgImage: finder)), small(CIImage(cgImage: reviewed))]
        for (edge, working): (CGFloat, CGFloat) in [(720, 1800), (240, 900), (1000, 1000)] {
            start = clock.now
            let image = await thumbnails.render(record: record, originalAt: input, longEdge: edge,
                                                 from: working, keepDeveloped: edge != 720)
            row.append(milliseconds(since: start))
            samples.append(small(CIImage(cgImage: try #require(image))))
        }
        start = clock.now
        let data = try renderer.jpeg(of: record, originalAt: input)
        row.append(milliseconds(since: start))
        let reference = small(try #require(CIImage(data: data)))
        for sample in samples {
            #expect(abs(sample.width - reference.width) <= 1 && abs(sample.height - reference.height) <= 1,
                    "Framing changed for \(look.id)")
            try #require(min(sample.width, sample.height, reference.width, reference.height) >= 16,
                         "Use a less extreme aspect ratio for the nine sample patches")
            // Average local colour differences across the frame so that
            // grain, scan lines and subpixel rounding don't dominate.
            var error = 0.0
            for x in 1...3 { for y in 1...3 {
                func patch(_ p: Pixels) -> (r: Double, g: Double, b: Double) {
                    let i = p.width * x / 4, j = p.height * y / 4
                    return p.mean(xRange: (i - 4)..<(i + 4), yRange: (j - 4)..<(j + 4))
                }
                let a = patch(reference), b = patch(sample)
                error += abs(a.r - b.r) + abs(a.g - b.g) + abs(a.b - b.b)
            } }
            row.append(String(format: "%.2f", error / 27))
        }
        report.append(row.joined(separator: "\t"))
    }
    try report.joined(separator: "\n").write(to: folder.appending(path: "surfaces.tsv"), atomically: true, encoding: .utf8)
}
