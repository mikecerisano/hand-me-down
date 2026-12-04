import AppIntents
import Foundation

/// What the app hands the lock-screen camera, which the phone keeps apart from the app and its settings:
/// the camera in hand, the cameras found, and how worn each is, so that it is the same camera there.
struct CaptureContext: Codable, Sendable {
    var camera: String?
    var found: [String]?
    var shots: [String: Int]?
    var knowsTheWay: Bool?
    var printsSeen: Bool?
    /// A small picture of the camera in hand, as it last looked in the app. A locked camera can keep nothing
    /// of its own from one opening to the next, so this is what it shows while the real one is being made.
    var still: Data?

    /// The last picture handed over, kept so that handing over from the drawer does not lose it.
    /// How the last handing over went, for the About page while this is being got right.
    @MainActor static var lastHandOver = "nothing handed over yet"
    @MainActor private static var lastStill: (camera: String, data: Data)?

    /// In the app: what is remembered now, handed over.
    @MainActor static func handOver(from defaults: UserDefaults = .standard, still: Data? = nil) {
        var context = CaptureContext()
        context.camera = defaults.string(forKey: "camera")
        if let camera = context.camera {
            if let still { lastStill = (camera, still) }
            if lastStill?.camera == camera { context.still = lastStill?.data }
        }
        context.found = defaults.stringArray(forKey: "camerasFound")
        context.shots = defaults.dictionaryRepresentation().reduce(into: [:]) { shots, entry in
            if entry.key.hasPrefix("shots-"), let count = entry.value as? Int { shots[entry.key] = count }
        }
        context.knowsTheWay = defaults.bool(forKey: "knowsTheWay")
        context.printsSeen = defaults.bool(forKey: "printsSeen")
        let handed = context
        Task { @MainActor in
            let size = "\((handed.still?.count ?? 0) / 1024) KB picture"
            do {
                try await OpenCameraIntent.updateAppContext(handed)
                lastHandOver = "handed over with \(size)"
            } catch {
                // Too much to hand over, perhaps: the camera's state matters more than its picture.
                var bare = handed
                bare.still = nil
                let first = String(describing: error).prefix(60)
                do {
                    try await OpenCameraIntent.updateAppContext(bare)
                    lastHandOver = "handed over without the \(size): \(first)"
                } catch {
                    lastHandOver = "not handed over: \(first)"
                }
            }
        }
    }

    /// On the lock screen: what the app handed over, put where the camera looks for it.
    @discardableResult static func takeIn(to defaults: UserDefaults = .standard) async -> String {
        let context: CaptureContext
        do {
            guard let given = try await OpenCameraIntent.appContext else { return "the app has handed nothing over" }
            context = given
        } catch { return "could not ask the app: \(String(describing: error).prefix(50))" }
        if let camera = context.camera {
            defaults.set(camera, forKey: "camera")
            if let still = context.still { defaults.set(still, forKey: "body-\(camera)") }
        }
        if let found = context.found { defaults.set(found, forKey: "camerasFound") }
        for (key, count) in context.shots ?? [:] { defaults.set(count, forKey: key) }
        if let knows = context.knowsTheWay { defaults.set(knows, forKey: "knowsTheWay") }
        if let seen = context.printsSeen { defaults.set(seen, forKey: "printsSeen") }
        return context.still == nil ? "the app handed over \(context.camera ?? "no camera"), \(context.found?.count ?? 0) found, no picture" : "picture handed over"
    }
}

/// What Camera Control, the lock screen and Control Centre run to pick up a camera.
/// Compiled into the app and both of its extensions, as the system requires.
struct OpenCameraIntent: CameraCaptureIntent {
    typealias AppContext = CaptureContext
    static let title: LocalizedStringResource = "Junk Drawer"
    static let description = IntentDescription("Pick up one of the old cameras.")

    @MainActor func perform() async throws -> some IntentResult { .result() }
}
