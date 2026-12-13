import Foundation
import CoreLocation
import FoundationModels
import ImageIO
import Vision

/// The few concrete facts from which a note on the back can be made.
enum PrintMemory {
    /// The inputs can change while Vision is reading the image, especially when
    /// a Lock Screen import restores the date and location of a recovered print.
    struct Input: Equatable, Sendable {
        let id: UUID
        let capturedAt: Date
        let latitude: Double?
        let longitude: Double?
        let caption: String?

        init(_ record: PhotoRecord) {
            id = record.id
            capturedAt = record.capturedAt
            latitude = record.latitude
            longitude = record.longitude
            caption = record.caption
        }
    }

    static func labels(_ observations: [(String, Float)]) -> [String] {
        // Vision's broader categories and abstract qualities do not describe a particular picture.
        let vague: Set<String> = ["object", "objects", "scene", "person", "people", "human", "animal", "nature", "outdoor", "indoor", "photography", "image", "art", "food"]
        var result: [String] = []
        for (identifier, confidence) in observations where confidence >= 0.75 {
            let label = identifier.components(separatedBy: ",").first?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
            guard !label.isEmpty, !vague.contains(label), !result.contains(label),
                  label.allSatisfy({ $0.isLetter || $0 == " " || $0 == "-" }) else { continue }
            result.append(label)
            if result.count == 2 { break }
        }
        return result
    }

    static func partOfDay(_ date: Date, calendar: Calendar = .current) -> String {
        switch calendar.component(.hour, from: date) {
        case 5..<12: "morning"
        case 12..<17: "afternoon"
        case 17..<21: "evening"
        default: "night"
        }
    }

    static func title(place: String?, day: String, labels: [String]) -> String {
        let subject = labels.joined(separator: " and ")
        if let place, !place.isEmpty {
            if !subject.isEmpty { return "\(subject.capitalized) at \(place)" }
            return "\(day.capitalized) at \(place)"
        }
        if !subject.isEmpty { return "\(subject.capitalized) in the \(day)" }
        return "\(day.capitalized)"
    }

    static func phrase(place: String?, day: String, labels: [String]) async -> String {
        let fallback = title(place: place, day: day, labels: labels)
        guard SystemLanguageModel.default.isAvailable else { return fallback }
        let facts = ([day] + labels + [place].compactMap { $0 }).joined(separator: ", ")
        do {
            let session = LanguageModelSession(instructions: "Write a photo title of at most six words. Use only the supplied facts. Do not invent details. Return only the title.")
            let response = try await session.respond(to: facts)
            let words = response.content.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            let allowed = Set((facts + " at in the and a an of").lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init))
            guard !words.isEmpty, words.count <= 6, words.allSatisfy({ allowed.contains($0.lowercased()) }) else { return fallback }
            return response.content.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch { return fallback }
    }

    /// A protected or incomplete original can be tried again on the next flip.
    static func inspect(_ url: URL) -> (labels: [String], faces: Int?)? {
        guard FileManager.default.isReadableFile(atPath: url.path) else { return nil }
        let classification = VNClassifyImageRequest()
        let faces = VNDetectFaceRectanglesRequest()
        do {
            try VNImageRequestHandler(url: url).perform([classification, faces])
            let found = labels((classification.results ?? []).map { ($0.identifier, $0.confidence) })
            let count = faces.results?.count ?? 0
            return (found, count > 0 ? count : nil)
        } catch {
            // A valid image can still have a time and place when Vision is unavailable.
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  CGImageSourceGetCount(source) > 0, CGImageSourceGetStatus(source) == .statusComplete else { return nil }
            return ([], nil)
        }
    }

    /// EXIF stores unsigned magnitudes. A missing reference makes the hemisphere ambiguous.
    static func coordinate(_ gps: [CFString: Any]) -> (Double, Double)? {
        guard let lat = gps[kCGImagePropertyGPSLatitude] as? Double, (0...90).contains(lat),
              let lon = gps[kCGImagePropertyGPSLongitude] as? Double, (0...180).contains(lon),
              let ns = (gps[kCGImagePropertyGPSLatitudeRef] as? String)?.uppercased(), ns == "N" || ns == "S",
              let ew = (gps[kCGImagePropertyGPSLongitudeRef] as? String)?.uppercased(), ew == "E" || ew == "W"
        else { return nil }
        return (ns == "S" ? -lat : lat, ew == "W" ? -lon : lon)
    }

    @MainActor static func place(latitude: Double, longitude: Double) async -> String? {
        // Permission may have changed since this print was taken or imported.
        guard PrintLocation.shared.authorized, !Task.isCancelled,
              CLLocationCoordinate2DIsValid(.init(latitude: latitude, longitude: longitude)) else { return nil }
        let location = CLLocation(latitude: latitude, longitude: longitude)
        guard let mark = try? await CLGeocoder().reverseGeocodeLocation(location).first,
              !Task.isCancelled, PrintLocation.shared.authorized else { return nil }
        let parts = [mark.name, mark.locality].compactMap { $0 }
        return parts.isEmpty ? nil : (parts.count == 2 && parts[0] == parts[1] ? parts[0] : parts.joined(separator: ", "))
    }
}
