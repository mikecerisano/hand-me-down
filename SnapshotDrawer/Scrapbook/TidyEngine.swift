import Foundation
import CoreGraphics
import ImageIO
import Vision

/// The conservative cutoffs live together so they can be adjusted after looking at real drawers.
enum TidyLimits {
    static let seconds = 60.0
    static let distance: Float = 0.25
    /// How far apart two pictures' small grey copies may be, on average, and still be the same view.
    static let difference: Float = 0.10
    static let darkness = 0.035
    static let sharpness = 0.00015
}

/// Why a picture was put among the ones that did not come out.
enum TidyFault: String, Sendable { case dark = "too dark", blurry = "blurry" }

struct TidyValue: Sendable, Equatable {
    let id: UUID
    let time: Date
    let score: Double
    let sharpness: Double
    let brightness: Double
    var isDud: Bool { brightness < TidyLimits.darkness || sharpness < TidyLimits.sharpness }
}

struct TidyMoment: Identifiable, Equatable {
    let prints: [TidyValue]
    var id: UUID { prints[0].id }
    var keeper: UUID { prints.max { $0.score < $1.score }!.id }

    func eligible(in ids: Set<UUID>) -> TidyMoment? {
        let remaining = prints.filter { ids.contains($0.id) }
        return remaining.count > 1 ? TidyMoment(prints: remaining) : nil
    }
}

struct TidyGrouping {
    private var groups: [[TidyValue]] = []
    private var firstOpen = 0

    /// Feed in capture order. A group expires a minute after its first picture, even if
    /// another member was taken much later. Its Vision observations can now be dropped.
    mutating func append(_ value: TidyValue, expire: (UUID) -> Void = { _ in },
                         distance: (UUID, UUID) -> Float?) {
        while firstOpen < groups.count,
              value.time.timeIntervalSince(groups[firstOpen][0].time) > TidyLimits.seconds {
            for member in groups[firstOpen] { expire(member.id) }
            firstOpen += 1
        }
        for index in firstOpen..<groups.count {
            // Every member must agree. A middle frame alone cannot bridge two dissimilar shots.
            if groups[index].allSatisfy({ (distance(value.id, $0.id) ?? .infinity) < TidyLimits.distance }) {
                groups[index].append(value)
                return
            }
        }
        groups.append([value])
    }

    var moments: [TidyMoment] {
        groups.filter { $0.count > 1 }.map { TidyMoment(prints: $0) }
    }

    /// The average difference between two small grey copies, from 0 (the same) to 1.
    static func difference(_ one: Data, _ other: Data) -> Float {
        guard one.count == other.count, !one.isEmpty else { return 1 }
        return zip(one, other).reduce(Float(0)) { $0 + abs(Float($1.0) - Float($1.1)) } / 255 / Float(one.count)
    }
}

/// Stored separately from the index; losing this cache never affects a print.
private struct TidyAnalysis: Codable {
    let feature: Data
    /// A 16 by 16 grey copy: a plain second opinion on whether two pictures show the same view.
    var small: Data? = nil
    let score: Double
    let sharpness: Double
    let brightness: Double
}

/// Only unpack the Vision observation for pictures close enough in time and appearance.
private final class TidyComparison {
    private let analysis: TidyAnalysis
    init(_ analysis: TidyAnalysis) { self.analysis = analysis }

    private lazy var feature: VNFeaturePrintObservation? = {
        guard !analysis.feature.isEmpty else { return nil }
        return try? NSKeyedUnarchiver.unarchivedObject(ofClass: VNFeaturePrintObservation.self, from: analysis.feature)
    }()

    func distance(to other: TidyComparison) -> Float? {
        guard let one = analysis.small, let two = other.analysis.small,
              TidyGrouping.difference(one, two) < TidyLimits.difference,
              let first = feature, let second = other.feature else { return nil }
        var distance: Float = 0
        guard (try? first.computeDistance(&distance, to: second)) != nil else { return nil }
        return distance
    }
}

actor TidyEngine {
    private let directory: URL
    init(directory: URL) { self.directory = directory.appending(path: "Tidy") }

    func results(for records: [PhotoRecord], library: PhotoLibrary) async -> (moments: [TidyMoment], rejects: [UUID], faults: [UUID: TidyFault]) {
        var groups = TidyGrouping()
        var rejects: [UUID] = []
        var faults: [UUID: TidyFault] = [:]
        var comparisons: [UUID: TidyComparison] = [:]
        for record in records.filter(\.canTidy).sorted(by: { $0.capturedAt < $1.capturedAt }) {
            guard !Task.isCancelled else { return ([], [], [:]) }
            let file = directory.appending(path: "\(record.id.uuidString).json")
            var analysis = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(TidyAnalysis.self, from: $0) }
            if analysis?.small == nil {
                let original = await library.originalURL(for: record)
                guard !Task.isCancelled else { break }
                analysis = Self.analyse(original)
                if let analysis, !Task.isCancelled {
                    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    if let data = try? JSONEncoder().encode(analysis) { try? data.write(to: file, options: .atomic) }
                }
            }
            guard let analysis else { continue }
            let value = TidyValue(id: record.id, time: record.capturedAt, score: analysis.score,
                                  sharpness: analysis.sharpness, brightness: analysis.brightness)
            if value.isDud {
                rejects.append(record.id)
                faults[record.id] = value.brightness < TidyLimits.darkness ? .dark : .blurry
            }
            comparisons[record.id] = TidyComparison(analysis)
            groups.append(value, expire: { comparisons[$0] = nil }) { a, b in
                guard !Task.isCancelled, let other = comparisons[b] else { return nil }
                return comparisons[a]?.distance(to: other)
            }
        }
        return (groups.moments, Array(rejects.reversed()), faults)
    }

    private static func analyse(_ url: URL) -> TidyAnalysis? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 512] as CFDictionary) else { return nil }
        let featureRequest = VNGenerateImageFeaturePrintRequest()
        let aestheticRequest = VNCalculateImageAestheticsScoresRequest()
        let handler = VNImageRequestHandler(cgImage: image)
        #if targetEnvironment(simulator)
        // The simulator has no neural engine and refuses the request otherwise.
        featureRequest.usesCPUOnly = true
        aestheticRequest.usesCPUOnly = true
        #endif
        guard let measures = measures(image) else { return nil }
        try? handler.perform([featureRequest])
        let data = featureRequest.results?.first.flatMap { try? NSKeyedArchiver.archivedData(withRootObject: $0, requiringSecureCoding: true) } ?? Data()
        try? handler.perform([aestheticRequest])
        let aesthetic = Double(aestheticRequest.results?.first?.overallScore ?? 0)
        return TidyAnalysis(feature: data, small: small(image), score: aesthetic + min(measures.sharpness * 100, 1) + measures.brightness,
                            sharpness: measures.sharpness, brightness: measures.brightness)
    }

    static func small(_ image: CGImage) -> Data? {
        var pixels = [UInt8](repeating: 0, count: 256)
        guard let context = CGContext(data: &pixels, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 16,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: 16, height: 16))
        return Data(pixels)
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
