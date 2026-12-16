import AppKit
import WebKit

@MainActor
extension Desk {
    var scratch: URL { URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true) }
    func testSave(_ file: ProofFile) throws {
        try file.save(to:scratch.appendingPathComponent(file.name))
    }
    func shot(_ name: String) async throws {
        try await Task.sleep(for: .milliseconds(190))
        let image = try await web.takeSnapshot(configuration:nil)
        guard let tiff = image.tiffRepresentation,
              let png = NSBitmapImageRep(data:tiff)?.representation(using:.png,properties:[:]) else {
            throw ProofError.encodingFailed
        }
        try png.write(to:scratch.appendingPathComponent(name+".png"))
    }
    func runChecks() {
        Task {
            do {
                let script = try String(contentsOf:Bundle.main.url(forResource:"bridge",withExtension:"js")!,encoding:.utf8)
                for name in ["start","layout","finder","lens","bodies","flare","custom","bag","library","roll","check","reopen","complete"] {
                    let check: String = try await withCheckedThrowingContinuation { continuation in
                        web.callAsyncJavaScript(script,arguments:["test":name],in:nil,in:.page) { result in
                            continuation.resume(with:result.map { $0 as? String ?? "nil" })
                        }
                    }
                    print(name,check)
                    if name != "complete" {try await shot(name)}
                }
                print("PASS")
                exit(0)
            } catch {
                print(error as NSError, (error as NSError).userInfo)
                try? await shot("failed")
                exit(1)
            }
        }
    }
}
