import UIKit
import CoreMotion
import Foundation

/// Follows how the phone is being held, so the studio light and the body can lean with it
/// and highlights slide across the metal.
@MainActor final class Tilt {
    static let shared = Tilt()

    private let manager = CMMotionManager()
    private var listeners: [UUID: (Double, Double) -> Void] = [:]
    private var yaw = 0.0
    private var smoothed = (x: 0.0, y: 0.0)
    private var sent = (x: 0.0, y: 0.0)
    private var logCount = 0
    private var rest: (y: Double, z: Double)?

    /// How far things lean, each component from -1 to 1, for a given pull of gravity (in the phone's own axes),
    /// the pose the phone has been resting in, and recent side-to-side turning.
    /// Held as a camera, screen-right is the device's -y axis. Lean is measured against the resting pose because
    /// people hold a camera tipped well back; measured against bolt upright, it sat pinned at its limit.
    nonisolated static func lean(gravity: (x: Double, y: Double, z: Double), rest: (x: Double, y: Double, z: Double),
                                 yaw: Double) -> (x: Double, y: Double) {
        let x = -(gravity.y - rest.y) * 3.2 + yaw
        let y = (gravity.z - rest.z) * 3.2
        return (max(-1, min(1, x)), max(-1, min(1, y)))
    }

    /// Moves the resting pose a little toward the current one. Slow enough that a tilt is felt, fast enough
    /// that a new way of holding the phone becomes neutral within a few seconds.
    nonisolated static func settle(rest: (y: Double, z: Double), toward now: (y: Double, z: Double)) -> (y: Double, z: Double) {
        (rest.y + (now.y - rest.y) * 0.012, rest.z + (now.z - rest.z) * 0.012)
    }

    /// The lean most recently sent out: what the camera in hand is showing right now.
    var current: (x: Double, y: Double) {
        #if DEBUG
        if let fixed = UserDefaults.standard.string(forKey: "tilt")?.split(separator: ",").compactMap({ Double($0) }), fixed.count == 2 {
            return (fixed[0], fixed[1])
        }
        #endif
        return sent
    }

    /// Starts following the phone and calls `listener` with each new lean. Keep the token to stop listening.
    func listen(_ listener: @escaping (Double, Double) -> Void) -> UUID {
        let token = UUID()
        listeners[token] = listener
        listener(sent.x, sent.y)
        start()
        return token
    }

    func stopListening(_ token: UUID) {
        listeners[token] = nil
        if listeners.isEmpty { stop() }
    }

    private func start() {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "tiltLog") {
            print("TILT start: available=\(manager.isDeviceMotionAvailable) active=\(manager.isDeviceMotionActive)")
        }
        #endif
        // With Reduce Motion on, the cameras hold still: nothing follows the lean of the phone.
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        manager.deviceMotionUpdateInterval = 1.0 / 60
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let motion else { return }
            let g = motion.gravity, turn = motion.rotationRate.x
            MainActor.assumeIsolated { self?.update(gravity: (g.x, g.y, g.z), turn: turn) }
        }
    }

    private func update(gravity: (x: Double, y: Double, z: Double), turn: Double) {
        // Turning about the upright axis is not felt by gravity, so it is added up and allowed to settle back.
        yaw = (yaw + turn / 60) * 0.975
        if let current = rest {
            rest = Tilt.settle(rest: current, toward: (gravity.y, gravity.z))
        } else {
            rest = (gravity.y, gravity.z)
        }
        let pose = rest ?? (gravity.y, gravity.z)
        let target = Tilt.lean(gravity: gravity, rest: (0, pose.y, pose.z), yaw: yaw)
        // Ease toward the target so the light glides instead of jittering with the hand.
        smoothed.x += (target.x - smoothed.x) * 0.22
        smoothed.y += (target.y - smoothed.y) * 0.22
        // A phone held still should not keep the scene redrawing.
        guard abs(smoothed.x - sent.x) > 0.002 || abs(smoothed.y - sent.y) > 0.002 else { return }
        sent = smoothed
        for listener in listeners.values { listener(sent.x, sent.y) }
        #if DEBUG
        // `-tiltLog YES` prints what the motion sensor is feeding the scene, a few times a second.
        logCount += 1
        if logCount % 20 == 0, UserDefaults.standard.bool(forKey: "tiltLog") {
            print(String(format: "TILT lean x=%.2f y=%.2f  gravity=(%.2f, %.2f, %.2f)  listeners=%d",
                         sent.x, sent.y, gravity.x, gravity.y, gravity.z, listeners.count))
        }
        #endif
    }

    private func stop() {
        manager.stopDeviceMotionUpdates()
        yaw = 0
        rest = nil
    }
}
