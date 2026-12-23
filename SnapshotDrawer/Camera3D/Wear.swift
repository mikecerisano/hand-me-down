import SwiftUI

/// How used a camera looks. Every picture it takes is counted, and past certain counts it picks up the
/// scuffs of a thing that has been carried about: fine scratches first, then rubbed corners. Nothing to do,
/// nothing to wait for: it only ever happens behind the picture-taking.
@MainActor enum Wear {
    /// Pictures taken before each stage of wear sets in.
    static let stages = [8, 25, 60, 120]

    private static func key(_ camera: String) -> String { "shots-\(camera)" }

    static func shots(for camera: String, defaults: UserDefaults = .shelf) -> Int { defaults.integer(forKey: key(camera)) }

    static func level(shots: Int) -> Int { stages.filter { shots >= $0 }.count }

    /// 0 for fresh from the box, up to 4 for a camera that has been everywhere.
    static func level(for camera: String, defaults: UserDefaults = .shelf) -> Int {
        #if DEBUG
        // `-wear 3` shows every camera at that stage, for looking at the scuffs.
        if defaults.object(forKey: "wear") != nil { return min(stages.count, max(0, defaults.integer(forKey: "wear"))) }
        #endif
        return level(shots: shots(for: camera, defaults: defaults))
    }

    static func tookPicture(with camera: String, defaults: UserDefaults = .shelf) {
        defaults.set(shots(for: camera, defaults: defaults) + 1, forKey: key(camera))
    }

    /// Every built-in camera's count.
    static func counts(defaults: UserDefaults = .shelf) -> [String: Int] {
        defaults.dictionaryRepresentation().reduce(into: [:]) { counts, entry in
            guard entry.key.hasPrefix("shots-"), !entry.key.hasPrefix("shots-workshop."),
                  let count = entry.value as? Int, count > 0 else { return }
            counts[String(entry.key.dropFirst("shots-".count))] = count
        }
    }

    /// A count only ever goes up.
    @discardableResult static func raise(_ camera: String, to count: Int, defaults: UserDefaults = .shelf) -> Bool {
        guard !camera.isEmpty, !camera.hasPrefix("workshop."), count > shots(for: camera, defaults: defaults) else { return false }
        defaults.set(count, forKey: key(camera))
        return true
    }

    /// The pictures each built-in camera took, among these prints. One brought in from Photos has no arrival
    /// date, and only looks like that camera's. Neither has one from a backup, so `shot` says which of those
    /// a camera took.
    nonisolated static func taken(in records: [PhotoRecord], shot: Set<UUID> = []) -> [String: Int] {
        records.reduce(into: [:]) { taken, record in
            guard record.arrivedAt != nil || shot.contains(record.id), !record.isVideo, record.workshopData == nil, record.cameraID != "unknown",
                  !record.cameraID.hasPrefix("workshop.") else { return }
            taken[record.cameraID, default: 0] += 1
        }
    }

    /// Cameras are given credit for the pictures in the drawer: on opening the app, and after a restore,
    /// when a drawer full of prints arrives on a phone that has counted none of them.
    static func catchUp(taken: [String: Int], defaults: UserDefaults = .shelf) {
        for (camera, count) in taken { raise(camera, to: count, defaults: defaults) }
    }
}

/// The scuffs themselves, drawn into the same layer as a body's lettering so they are lit, and catch the
/// light at their edges, exactly as the lettering does. The same camera always wears in the same places.
struct Scuffs: View {
    let camera: String
    let level: Int
    let size: CGSize

    var body: some View {
        Canvas { context, size in
            guard level > 0 else { return }
            var seed = UInt64(5381)
            for byte in camera.utf8 { seed = seed &* 33 &+ UInt64(byte) }
            func next() -> CGFloat {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                return CGFloat((seed >> 33) % 10_000) / 10_000
            }
            let u = size.height / 100
            // Leather, rubber and card do not take a bright scratch: they scuff dull and soft.
            let soft = ["bw-rangefinder", "tough", "disposable"].contains(camera)
            let corners = [CGPoint(x: 0, y: 0), CGPoint(x: size.width, y: 0), CGPoint(x: 0, y: size.height), CGPoint(x: size.width, y: size.height)]
            // Fine scratches: hairlines mostly near the corners and the bottom edge, where a camera meets the world.
            for index in 0..<[0, 5, 12, 22, 38][level] {
                let corner = corners[Int(next() * 4) % 4]
                let nearEdge = index % 3 != 0
                let reach = nearEdge ? 26 * u : 60 * u
                let start = CGPoint(x: abs(corner.x - next() * reach * 1.6), y: abs(corner.y - next() * reach))
                // Pocket wear runs mostly along the body, in near-parallel groups; only the odd one goes its own way.
                let angle = index % 4 == 0 ? next() * .pi : (next() - 0.5) * 0.7, length = (1.5 + next() * (nearEdge ? 3.5 : 6)) * u
                var line = Path()
                line.move(to: start)
                // A scratch is never quite straight.
                let end = CGPoint(x: start.x + cos(angle) * length, y: start.y + sin(angle) * length)
                line.addQuadCurve(to: end, control: CGPoint(x: (start.x + end.x) / 2 + (next() - 0.5) * u, y: (start.y + end.y) / 2 + (next() - 0.5) * u))
                if soft {
                    context.drawLayer { layer in
                        layer.addFilter(.blur(radius: 0.4 * u))
                        layer.stroke(line, with: .color(.white.opacity(0.03 + next() * 0.03)), style: StrokeStyle(lineWidth: (0.3 + next() * 0.3) * u, lineCap: .round))
                    }
                } else {
                    context.stroke(line, with: .color(.white.opacity(0.16 + next() * 0.2)), lineWidth: max(0.5, 0.11 * u))
                }
            }
            // Rubbed corners: the finish worn pale where it has been in and out of pockets.
            if level >= 2 {
                for (index, corner) in corners.enumerated() where level >= 4 || index != Int(seed % 4) {
                    let spread = CGFloat(level - 1) * 3.2 * u
                    // As tall as the fade is wide, so it dies away to nothing and never shows an edge.
                    let rub = Path(ellipseIn: CGRect(x: corner.x - spread, y: corner.y - spread, width: spread * 2, height: spread * 2))
                    let pale = soft ? 0.03 + 0.015 * CGFloat(level) : 0.07 + 0.03 * CGFloat(level)
                    context.fill(rub, with: .radialGradient(Gradient(colors: [.white.opacity(pale), .white.opacity(pale * 0.35), .white.opacity(0)]),
                                                            center: corner, startRadius: 0, endRadius: spread))
                }
            }
            // A ding or two, late in life: a short bright nick with a dark side.
            if level >= 3 {
                for _ in 0..<(level - 2) * 2 {
                    let at = CGPoint(x: (0.06 + next() * 0.88) * size.width, y: (next() < 0.5 ? 0.04 + next() * 0.08 : 0.9 + next() * 0.07) * size.height)
                    context.fill(Path(ellipseIn: CGRect(x: at.x, y: at.y, width: 0.9 * u, height: 0.5 * u)), with: .color(.black.opacity(0.22)))
                    context.fill(Path(ellipseIn: CGRect(x: at.x + 0.15 * u, y: at.y - 0.2 * u, width: 0.8 * u, height: 0.4 * u)), with: .color(.white.opacity(0.3)))
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
    }
}
