import AppIntents
import Foundation
import Observation

/// What the app hands the lock-screen camera, which the phone keeps apart from the app and its settings:
/// the camera in hand, the cameras found, and how worn each is, so that it is the same camera there.
struct CaptureContext: Codable, Sendable {
    static let tuningKey = "cameraDefaults"
    static let shelfKey = "camerasShelved"
    /// The owner's own order for the cameras, as a list of ids. Handmade ones stay out of the handoff.
    static let orderKey = "cameraOrder"
    enum Selection: String, Sendable { case camera, betaCamera }
    var camera: String?
    /// A regular extension can receive the last beta handoff after an update.
    /// It must not count a previewed camera as a discovery.
    var betaCamera: String?
    /// Only an explicit choice in the locked extension should update the app.
    var pickedWhileLocked: Date?
    var found: [String]?
    var shelved: [String]?
    var order: [String]?
    /// The light and effect values from the camera bag. No photos or access flags.
    var tuning: Data?
    var shots: [String: Int]?
    var knowsTheWay: Bool?
    var printsSeen: Bool?
    /// The date stamp switch, as it was left by whoever sends this.
    var dateStampOn: Bool?
    /// When the switch was last moved on the Lock Screen. Without it the app keeps its own.
    var dateStampMoved: Date?
    /// A small picture of the camera in hand, as it last looked in the app. A locked camera can keep nothing
    /// of its own from one opening to the next, so this is what it shows while the real one is being made.
    var still: Data?

    /// In the app: what is remembered now, handed over.
    @MainActor static func snapshot(from defaults: UserDefaults, inHand: String? = nil,
                                    selection: Selection = .camera) -> CaptureContext {
        var context = CaptureContext()
        let selected = inHand ?? defaults.string(forKey: selection.rawValue)
        switch selection {
        case .camera: context.camera = selected
        case .betaCamera: context.betaCamera = selected
        }
        context.found = defaults.stringArray(forKey: "camerasFound")
        context.shelved = defaults.stringArray(forKey: shelfKey) ?? []
        context.order = defaults.stringArray(forKey: orderKey)?.filter { !$0.hasPrefix("workshop.") }
        context.tuning = defaults.data(forKey: tuningKey)
        context.shots = defaults.dictionaryRepresentation().reduce(into: [:]) { shots, entry in
            if entry.key.hasPrefix("shots-"), !entry.key.hasPrefix("shots-workshop."), let count = entry.value as? Int { shots[entry.key] = count }
        }
        context.knowsTheWay = defaults.bool(forKey: "knowsTheWay")
        context.printsSeen = defaults.bool(forKey: "printsSeen")
        context.dateStampOn = defaults.object(forKey: "dateStampOn") as? Bool
        return context
    }

    /// CameraCaptureIntent limits the whole JSON representation to 4 KB,
    /// including base64 expansion. Preserve the selection before optional data.
    func fittingIntentBudget() -> CaptureContext {
        var result = self
        func fits() -> Bool {
            guard let data = try? JSONEncoder().encode(result) else { return false }
            return data.count <= 3900
        }
        if fits() { return result }
        result.still = nil
        if fits() { return result }
        result.shots = nil
        if fits() { return result }
        if let id = betaCamera ?? camera, let tuning,
           let values = try? JSONSerialization.jsonObject(with: tuning) as? [String: Any],
           let current = values[id] {
            result.tuning = try? JSONSerialization.data(withJSONObject: [id: current])
            if fits() { return result }
        }
        result.tuning = nil
        if fits() { return result }
        // Which cameras are carried matters more than the order they come in.
        result.order = nil
        if fits() { return result }
        return CaptureContext(camera: camera, betaCamera: betaCamera, pickedWhileLocked: pickedWhileLocked,
                              dateStampOn: dateStampOn, dateStampMoved: dateStampMoved)
    }

    /// On the lock screen: what the app handed over, put where the camera looks for it.
    func install(in defaults: UserDefaults, selection: Selection = .camera) {
        if selection == .betaCamera || betaCamera == nil {
            let selected = betaCamera ?? camera
            defaults.set(selected, forKey: selection.rawValue)
            if let selected { defaults.set(still, forKey: "body-\(selected)") }
        }
        defaults.set(found, forKey: "camerasFound")
        defaults.set(shelved, forKey: Self.shelfKey)
        // Left out when nothing was ever moved, or when there was no room for it. The last one known still holds.
        if let order { defaults.set(order, forKey: Self.orderKey) }
        defaults.set(tuning, forKey: Self.tuningKey)
        for (key, count) in shots ?? [:] where key.hasPrefix("shots-") { defaults.set(count, forKey: key) }
        if let knowsTheWay { defaults.set(knowsTheWay, forKey: "knowsTheWay") }
        if let printsSeen { defaults.set(printsSeen, forKey: "printsSeen") }
        if let dateStampOn { defaults.set(dateStampOn, forKey: "dateStampOn") }
    }
}

/// The launch update can still be awaiting the system when the phone locks.
/// Keep only the newest waiting bag. Even a retry without a picture must
/// finish before another bag is sent.
@MainActor final class CaptureHandoff {
    static let shared = CaptureHandoff(send: update)

    private static func update(_ context: CaptureContext) async throws {
        try await OpenCameraIntent.updateAppContext(context)
    }

    private let send: @MainActor (CaptureContext) async throws -> Void
    private var pending: CaptureContext?
    private var worker: Task<Void, Never>?
    private(set) var status = "nothing handed over yet"

    init(send: @escaping @MainActor (CaptureContext) async throws -> Void) {
        self.send = send
    }

    @discardableResult func submit(_ context: CaptureContext) -> Task<Void, Never> {
        pending = context.fittingIntentBudget()
        if let worker { return worker }
        let work = Task {
            while var next = pending {
                pending = nil
                do {
                    try await send(next)
                    status = "handed over with \((next.still?.count ?? 0) / 1024) KB picture"
                } catch {
                    guard pending == nil else { continue }
                    next.still = nil
                    do {
                        try await send(next)
                        status = "handed over without a picture"
                    } catch {
                        status = "not handed over: \(String(describing: error).prefix(60))"
                    }
                }
            }
            self.worker = nil
        }
        worker = work
        return work
    }
}

/// Which side of the app was asked for from outside it: the camera by its button, or the drawer by the Lock Screen
/// camera. It waits here until a window has read it, so one that opens the app from nothing still counts.
@MainActor @Observable final class SideWanted {
    enum Side: Sendable { case camera, drawer }
    static let shared = SideWanted()
    private(set) var side: Side?
    /// How often it has been asked, for the tests.
    @ObservationIgnored private(set) var asks = 0

    func ask(for side: Side) {
        asks += 1
        self.side = side
    }

    /// Each request is answered once.
    func answer() -> Side? {
        defer { side = nil }
        return side
    }
}

/// What Camera Control, the lock screen and Control Centre run to pick up a camera.
/// Compiled into the app and both of its extensions, as the system requires.
struct OpenCameraIntent: CameraCaptureIntent {
    typealias AppContext = CaptureContext
    static let title: LocalizedStringResource = "HandMeDown"
    static let description = IntentDescription("Pick up one of the old cameras.")

    @MainActor func perform() async throws -> some IntentResult {
        // A phone with no hinge may have been left in its drawer.
        SideWanted.shared.ask(for: .camera)
        return .result()
    }
}
