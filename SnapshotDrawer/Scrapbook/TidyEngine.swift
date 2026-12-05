import Foundation
import CoreGraphics
import ImageIO
import Vision

/// The conservative cutoffs live together so they can be adjusted after looking at real drawers.
enum TidyLimits {
    static let seconds = 60.0
    static let distance: Float = 0.25
    static let darkness = 0.035
    static let sharpness = 0.00015
}

struct TidyValue: Sendable {
    let id: UUID
    let time: Date
    let score: Double
    let sharpness: Double
    let brightness: Double
    var isDud: Bool { brightness < TidyLimits.darkness || sharpness < TidyLimits.sharpness }
}

struct TidyMoment: Identifiable {
    let prints: [TidyValue]
    var id: UUID { prints[0].id }
    var keeper: UUID { prints.max { $0.score < $1.score }!.id }
}

enum TidyGrouping {
    /// Each member must resemble every other member and fit within the same minute.
    static func moments(_ values: [TidyValue], distance: (UUID, UUID) -> Float?) -> [TidyMoment] {
        var groups: [[TidyValue]] = []
        for value in values.sorted(by: { $0.time < $1.time }) {
            if let index = groups.firstIndex(where: { group in
                group.allSatisfy { abs(value.time.timeIntervalSince($0.time)) <= TidyLimits.seconds && (distance(value.id, $0.id) ?? .infinity) < TidyLimits.distance }
            }) {
                groups[index].append(value)
            } else { groups.append([value]) }
        }
        return groups.filter { $0.count > 1 }.map { TidyMoment(prints: $0) }
    }
}

/// Stored separately from the index; losing this cache never affects a print.
private struct TidyAnalysis: Codable {
    let feature: Data
    let score: Double
    let sharpness: Double
    let brightness: Double
}

actor TidyEngine {
    private let directory: URL
    init(directory: URL) { self.directory = directory.appending(path: "Tidy") }

    func results(for records: [PhotoRecord], library: PhotoLibrary) async -> (moments: [TidyMoment], rejects: [UUID]) {
        var values: [TidyValue] = []
        var features: [UUID: VNFeaturePrintObservation] = [:]
        for record in records where !record.isVideo && record.tidyKept != true {
            guard !Task.isCancelled else { break }
            let file = directory.appending(path: "\(record.id.uuidString).json")
            var analysis = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(TidyAnalysis.self, from: $0) }
            if analysis == nil {
                let original = await library.originalURL(for: record)
                guard !Task.isCancelled else { break }
                analysis = Self.analyse(original)
                if let analysis, !Task.isCancelled {
                    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    if let data = try? JSONEncoder().encode(analysis) { try? data.write(to: file, options: .atomic) }
                }
            }
            guard let analysis,
                  let feature = try? NSKeyedUnarchiver.unarchivedObject(ofClass: VNFeaturePrintObservation.self, from: analysis.feature) else { continue }
            features[record.id] = feature
            values.append(TidyValue(id: record.id, time: record.capturedAt, score: analysis.score, sharpness: analysis.sharpness, brightness: analysis.brightness))
        }
        let moments = TidyGrouping.moments(values) { a, b in
            guard let first = features[a], let second = features[b] else { return nil }
            var distance: Float = 0
            return (try? first.computeDistance(&distance, to: second)) != nil ? distance : nil
        }
        return (moments, values.filter(\.isDud).map(\.id))
    }

    private static func analyse(_ url: URL) -> TidyAnalysis? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 512] as CFDictionary) else { return nil }
        let featureRequest = VNGenerateImageFeaturePrintRequest()
        let aestheticRequest = VNCalculateImageAestheticsScoresRequest()
        let handler = VNImageRequestHandler(cgImage: image)
        guard (try? handler.perform([featureRequest])) != nil,
              let feature = featureRequest.results?.first,
              let data = try? NSKeyedArchiver.archivedData(withRootObject: feature, requiringSecureCoding: true),
              let measures = measures(image) else { return nil }
        try? handler.perform([aestheticRequest])
        let aesthetic = Double(aestheticRequest.results?.first?.overallScore ?? 0)
        return TidyAnalysis(feature: data, score: aesthetic + min(measures.sharpness * 100, 1) + measures.brightness,
                            sharpness: measures.sharpness, brightness: measures.brightness)
    }

    /// Mean light and variance of the four-neighbour Laplacian, in a small greyscale picture.
    static func measures(_ image: CGImage) -> (brightness: Double, sharpness: Double)? {
        let width = 128, height = 128
        var pixels = [UInt8](repeating: 0, count: width * height)
        guard let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let brightness = pixels.reduce(0.0) { $0 + Double($1) / 255 } / Double(pixels.count)
        var sum = 0.0, squares = 0.0
        for y in 1..<(height - 1) { for x in 1..<(width - 1) {
            let i = y * width + x
            let lap = (4 * Double(pixels[i]) - Double(pixels[i-1]) - Double(pixels[i+1]) - Double(pixels[i-width]) - Double(pixels[i+width])) / 255
            sum += lap; squares += lap * lap
        } }
        let count = Double((width - 2) * (height - 2))
        return (brightness, max(0, squares / count - (sum / count) * (sum / count)))
    }
}
