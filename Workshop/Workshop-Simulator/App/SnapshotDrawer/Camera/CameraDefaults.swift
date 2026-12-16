import Foundation
import Observation

/// How each camera has been set up to take its pictures: lighter or darker, softer or punchier, warmer or
/// cooler, its look laid on more or less. Somebody who nudges a camera the same way every time sets it once
/// here. The live view shows it, and every picture taken with that camera starts from it, as ordinary edits
/// that can still be changed or undone at the bench.
@MainActor @Observable final class CameraDefaults {
    // A disposable UI-test drawer starts with untuned cameras. Its taps must
    // never write over the settings of a camera in the real drawer.
    static let shared = CameraDefaults(defaults: PhotoLibrary.scratchDirectory == nil ? .shelf : nil)

    private(set) var settings: [String: Edits] = [:]
    private let defaults: UserDefaults?
    private static let key = CaptureContext.tuningKey

    init(defaults: UserDefaults? = .shelf) {
        self.defaults = defaults
        reload()
    }

    func reload() {
        if let data = defaults?.data(forKey: Self.key), let saved = try? JSONDecoder().decode([String: Edits].self, from: data) {
            settings = saved.compactMapValues { $0.light.isUntouched ? nil : $0.light }
        } else {
            settings = [:]
        }
    }

    /// A camera's own settings, or nil while it is as it came.
    func edits(for id: String) -> Edits? { settings[id] }

    /// Keeps the light and look of these edits as a camera's own; anything else (shape, crop) is not kept.
    /// Edits left at rest put the camera back as it came.
    func set(_ edits: Edits, for id: String) {
        let light = edits.light
        settings[id] = light.isUntouched ? nil : light
        if let defaults, let data = try? JSONEncoder().encode(settings) { defaults.set(data, forKey: Self.key) }
    }

    /// The edits a new picture from this camera starts with: its own settings laid onto whatever else it
    /// was given (an upright iPad's crop, for one). Nil if that leaves nothing.
    func starting(_ id: String, with edits: Edits?) -> Edits? {
        guard let own = settings[id] else { return edits }
        var out = edits ?? Edits()
        out.adoptLight(from: own)
        return out.isUntouched ? nil : out
    }
}

extension Edits {
    /// Only the light and the look's weight: what a camera's settings can hold.
    var light: Edits {
        var out = Edits()
        out.adoptLight(from: self)
        return out
    }

    mutating func adoptLight(from other: Edits) {
        brightness = other.brightness
        contrast = other.contrast
        shadows = other.shadows
        highlights = other.highlights
        warmth = other.warmth
        effect = other.effect
    }
}
