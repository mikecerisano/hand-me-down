import Foundation
import ImageIO
import UniformTypeIdentifiers

enum ProofError: Error {
    case unknownAction, badFrame, encodingFailed, busy, invalidRecipe
}

struct ProofFile: Sendable {
    let data: Data
    let name: String
    let isPhoto: Bool

    func save(to url: URL) throws {
        guard url.pathExtension.lowercased() == (isPhoto ? "png" : "json") else {
            throw ProofError.encodingFailed
        }
        try data.write(to: url, options: .withoutOverwriting)
    }
}

enum ProofReply: Sendable {
    case text(String)
    case file(ProofFile)
}

/// This actor owns the compute work. The browser provides already-framed sRGB
/// pixels so crop rounding and image decoding are identical in both renderers.
actor ProofEngine {
    private let bag: CameraBagStore = {
        #if CHECKS
        let base = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        #else
        let base = URL.applicationSupportDirectory.appendingPathComponent("local.handmedown.workshop.desk")
        #endif
        return CameraBagStore(folder:base.appendingPathComponent("Bag"))
    }()

    func perform(_ input: [String: String]) throws -> ProofReply {
        if input["action"] == "list" { return .text(try bag.contents()) }
        guard let action = input["action"], let text = input["recipe"], text.utf8.count <= 8192 else {
            throw ProofError.invalidRecipe
        }
        let data = Data(text.utf8)
        if action == "add" || action == "remove" { return .text(try bag.apply(action,input:data)) }
        let recipe: WorkshopRecipe
        if action == "recipe", var legacy = try JSONSerialization.jsonObject(with: data) as? [String: Any],
           legacy["format"] as? String == "handmedown-workshop-2" {
            // V2 uses the same controls. Validate the fields and preserve the original bytes.
            legacy["format"] = "handmedown-workshop-3"
            recipe = try WorkshopRecipe(json: JSONSerialization.data(withJSONObject: legacy))
        } else {
            recipe = try WorkshopRecipe(json: data)
        }
        let slug = recipe.name.lowercased().split(whereSeparator: {
            !$0.isASCII || !($0.isLetter || $0.isNumber)
        }).joined(separator: "-")
        let name = slug.isEmpty ? "my-camera" : slug
        if action == "recipe" {
            return .file(ProofFile(data: data, name: name+".json", isPhoto: false))
        }
        let height = recipe.frame == "1:1" ? 1000 : recipe.frame == "4:3" ? 750 : 418
        let count = height * 4000
        guard let encoded = input["bytes"], encoded.utf8.count == ((count+2)/3)*4,
              let bytes = Data(base64Encoded: encoded), bytes.count == count else { throw ProofError.badFrame }
        switch action {
        case "render":
            let prepared = try WorkshopPrint(rgba: Array(bytes), width: 1000, height: height)
            return .text(Data(prepared.render(recipe)).base64EncodedString())
        case "print":
            let scene = input["scene"] ?? ""
            guard ["pier","studio","inside","night","your-photo"].contains(scene) else { throw ProofError.badFrame }
            let png = NSMutableData()
            guard let provider = CGDataProvider(data: bytes as CFData),
                  let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let cg = CGImage(width: 1000, height: height, bitsPerComponent: 8,
                                   bitsPerPixel: 32, bytesPerRow: 4000, space: space,
                                   bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                   provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
                  let dst = CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil)
            else { throw ProofError.encodingFailed }
            CGImageDestinationAddImage(dst, cg, nil)
            guard CGImageDestinationFinalize(dst) else { throw ProofError.encodingFailed }
            return .file(ProofFile(data: png as Data, name: name+"-"+scene+".png", isPhoto: true))
        default:
            throw ProofError.unknownAction
        }
    }
}
