import Foundation
import ImageIO
import CoreImage
import UniformTypeIdentifiers

enum ProofError: Error {
    case usage, unreadablePhoto, unsupportedOutput, encodingFailed
}

func makeProof(_ args: [String]) throws {
    guard args.count == 4 else { throw ProofError.usage }
    let recipeURL = URL(fileURLWithPath:args[1])
    let inputURL = URL(fileURLWithPath:args[2])
    let outputURL = URL(fileURLWithPath:args[3])
    guard outputURL.pathExtension.lowercased() == "png" else { throw ProofError.unsupportedOutput }
    let handle = try FileHandle(forReadingFrom: recipeURL)
    defer { try? handle.close() }
    let recipe = try WorkshopRecipe(json: handle.read(upToCount:8193) ?? Data())
    let height: Int
    switch recipe.frame {
    case "1:1": height = 1000
    case "4:3": height = 750
    case "2.39:1": height = 418
    default: throw WorkshopRecipe.Failure.invalidFrame
    }
    let w = 1000
    let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways:true,
        kCGImageSourceCreateThumbnailWithTransform:true,
        kCGImageSourceThumbnailMaxPixelSize:3200
    ]
    guard let src = CGImageSourceCreateWithURL(inputURL as CFURL, nil),
          let original = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) else {
        throw ProofError.unreadablePhoto
    }
    let colour = CGColorSpace(name:CGColorSpace.sRGB)!
    let ctx = CIContext(options:[.workingColorSpace:colour])
    let input = CIImage(cgImage:original)
    let scale = max(CGFloat(w)/input.extent.width,CGFloat(height)/input.extent.height)
    let scaled = input.clampedToExtent().transformed(by:CGAffineTransform(scaleX:scale,y:scale))
    let rect = CGRect(x:(input.extent.width*scale-CGFloat(w))/2, y:(input.extent.height*scale-CGFloat(height))/2,
                      width:CGFloat(w),height:CGFloat(height))
    let photo = scaled.composited(over:CIImage(color:.white))
    var bytes = [UInt8](repeating:0,count:4*w*height)
    ctx.render(photo,toBitmap:&bytes,rowBytes:4*w,bounds:rect,format:.RGBA8,colorSpace:colour)
    let base = try WorkshopPrint(rgba:bytes,width:w,height:height)
    let rendered = base.render(recipe)
    // Encode only the new pixels and their colour space.
    let png = NSMutableData()
    guard let provider = CGDataProvider(data:Data(rendered) as CFData),
          let cg = CGImage(width:w, height:height, bitsPerComponent:8, bitsPerPixel:32, bytesPerRow:4*w,
                           space:colour, bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.noneSkipLast.rawValue),
                           provider:provider, decode:nil, shouldInterpolate:false, intent:.defaultIntent),
          let dst = CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil) else {
        throw ProofError.encodingFailed
    }
    CGImageDestinationAddImage(dst, cg, nil)
    guard CGImageDestinationFinalize(dst) else { throw ProofError.encodingFailed }
    try (png as Data).write(to:outputURL,options:.withoutOverwriting)
    print("Rendered",recipe.name,"·",recipe.frame,"·",w,"×",height)
}

do {
    try makeProof(CommandLine.arguments)
} catch {
    let message: String
    switch error {
    case ProofError.usage: message = "Usage  workshop-proof recipe.json photo.jpg proof.png"
    case ProofError.unsupportedOutput: message = "Choose a new PNG output path."
    case ProofError.unreadablePhoto: message = "ImageIO could not read that photograph."
    case WorkshopRecipe.Failure.invalidFormat: message = "Choose a Workshop 3 recipe. Convert earlier recipes in the browser first."
    case WorkshopRecipe.Failure.invalidField(let key): message = "Invalid recipe field " + key
    case WorkshopRecipe.Failure.invalidFields: message = "The recipe is incomplete, too large or contains extra fields."
    default: message = error.localizedDescription
    }
    FileHandle.standardError.write(Data((message+"\n").utf8))
    exit(1)
}
