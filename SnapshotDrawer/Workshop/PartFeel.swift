import UIKit

/// What a camera part feels like while it is moved about the body in the editor.
/// Felt, not heard, until it is put down: then the same small click as a camera's button, quietly.
@MainActor final class PartFeel {
    enum Moment: String {
        /// Picked up. Nothing to feel yet, but it wakes the motor so the first tap is not late.
        case lift
        /// A guide took hold.
        case snap
        /// No further that way.
        case blocked
        /// Put down somewhere new.
        case placed
    }

    private let light = UIImpactFeedbackGenerator(style: .light)
    private let stop = UIImpactFeedbackGenerator(style: .rigid)

    /// Anything the editor sends that is not one of these moments is let go.
    func play(_ name: String?) {
        guard let moment = name.flatMap(Moment.init(rawValue:)) else { return }
        switch moment {
        case .lift:
            light.prepare()
            stop.prepare()
        case .snap:
            light.impactOccurred(intensity: 0.7)
            light.prepare()
        case .blocked: stop.impactOccurred(intensity: 0.5)
        case .placed:
            light.impactOccurred()
            Clips.shared.play(.buttonClick, volume: 0.14)
        }
    }
}
