import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import SnapshotDrawer

/// Not a check: writes finished renders to a folder for looking at by eye.
/// Runs only when TEST_RUNNER_EXPORT_DIR is set (optionally TEST_RUNNER_EXPORT_EXTRA for one more input file).
@Test(.enabled(if: ProcessInfo.processInfo.environment["EXPORT_DIR"] != nil))
func exportRendersForViewing() throws {
    let environment = ProcessInfo.processInfo.environment
    let directory = URL(fileURLWithPath: environment["EXPORT_DIR"]!)
    var inputs = [fixture("scene.heic"), fixture("portrait.dng")]
    // One or more extra pictures, separated by commas. With extras, the built-in test scenes are left out.
    if let extra = environment["EXPORT_EXTRA"] { inputs = extra.split(separator: ",").map { URL(fileURLWithPath: String($0)) } }
    let stamp = Date(timeIntervalSince1970: 1_199_188_800)
    // EXPORT_EFFECT lays every look on lighter (-1) or heavier (1), and marks the file names with it.
    let effect = environment["EXPORT_EFFECT"].flatMap(Double.init) ?? 0
    let suffix = effect == 0 ? "" : (effect < 0 ? "-light" : "-heavy")
    for input in inputs {
        // EXPORT_LOOK renders only the named looks (comma-separated ids).
        let wanted = environment["EXPORT_LOOK"].map { Set($0.split(separator: ",").map(String.init)) }
        for look in LookRegistry.all where wanted?.contains(look.id) ?? true {
            let image = try LookRenderer().finished(originalAt: input, look: look,
                                                    request: RenderRequest(flashFired: false, dateStamp: stamp, seed: 42, effect: effect))
            let name = input.deletingPathExtension().lastPathComponent + "-" + look.id + suffix + ".jpg"
            let destination = CGImageDestinationCreateWithURL(directory.appending(path: name) as CFURL,
                                                              UTType.jpeg.identifier as CFString, 1, nil)!
            CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
            #expect(CGImageDestinationFinalize(destination))
        }
    }
}
