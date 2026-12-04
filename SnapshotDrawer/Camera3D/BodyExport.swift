#if DEBUG
import SceneKit
import UIKit

/// Writes a body's parts out as a plain description (`-export <folder>`), with its lettering as a picture
/// beside it, so that a renderer outside the app can build and light the very same camera.
@MainActor enum BodyExport {
    static var folder: URL? {
        UserDefaults.standard.string(forKey: "export").map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    static func write(id: String, width: CGFloat, hole: CGRect, shell: SCNMaterial, parts: [Part], lettering: CGImage?,
                      movable: [String], points screen: CGSize) {
        guard let folder else { return }
        func recipe(_ m: SCNMaterial?) -> String { m.flatMap { Studio.recipes[ObjectIdentifier($0)] } ?? "matte 0.02 0.02 0.02 0.9" }
        func points(_ path: UIBezierPath) -> [[[Double]]] {
            // Every closed outline in the path, flattened to straight runs.
            var all: [[[Double]]] = [], current: [[Double]] = []
            path.cgPath.flattened(threshold: 0.01).applyWithBlock { element in
                let e = element.pointee
                switch e.type {
                case .moveToPoint:
                    if !current.isEmpty { all.append(current) }
                    current = [[e.points[0].x, e.points[0].y]]
                case .addLineToPoint: current.append([e.points[0].x, e.points[0].y])
                case .closeSubpath: if !current.isEmpty { all.append(current); current = [] }
                default: break
                }
            }
            if !current.isEmpty { all.append(current) }
            return all
        }
        let list: [[String: Any]] = parts.filter { $0.relief == nil }.map { part in
            var shape: [String: Any]
            switch part.shape {
            case .disc(let r): shape = ["type": "disc", "radius": r]
            case .rect(let size, let corner): shape = ["type": "rect", "w": size.width, "h": size.height, "corner": corner]
            case .knurled(let r, let teeth): shape = ["type": "knurled", "radius": r, "teeth": teeth]
            case .roller(let length, let radius): shape = ["type": "roller", "length": length, "radius": radius]
            case .bump(let r): shape = ["type": "hole", "radius": r]
            case .path(let path): shape = ["type": "path", "outlines": points(path)]
            }
            var entry: [String: Any] = ["name": part.name, "shape": shape, "at": [part.at.x, part.at.y], "depth": part.depth,
                                        "chamfer": part.chamfer, "material": recipe(part.material), "lift": part.lift,
                                        "shadow": part.castsShadow, "seam": part.lit]
            if let well = part.well { entry["well"] = well }
            if let edge = part.edge { entry["edge"] = recipe(edge) }
            return entry
        }
        let body: [String: Any] = ["id": id, "width": width, "hole": [hole.minX, hole.minY, hole.width, hole.height],
                                   "shell": recipe(shell), "parts": list, "movable": movable,
                                   "key": "\(Int((width * 10).rounded()))",
                                   "pixels": [Int((screen.width * UIScreen.main.scale).rounded()), Int((screen.height * UIScreen.main.scale).rounded())]]
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = try? JSONSerialization.data(withJSONObject: body, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: folder.appending(path: "\(id).json"))
        }
        if let lettering, let png = UIImage(cgImage: lettering).pngData() {
            try? png.write(to: folder.appending(path: "\(id)-print.png"))
        }
    }
}
#endif
