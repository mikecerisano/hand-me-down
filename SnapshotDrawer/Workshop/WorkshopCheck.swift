#if targetEnvironment(simulator) && DEBUG
import Foundation
import CoreImage
import ImageIO
import CryptoKit

// Read only the private test drawer. Re-render from its files after a fresh launch.
enum WorkshopCheck {
    static func pixels(_ source:CGImage) throws -> [UInt8] {
        let w=source.width,h=source.height
        var raw = [UInt8](repeating:0,count:w*h*4)
        try raw.withUnsafeMutableBytes { ptr in
            guard let space = CGColorSpace(name:CGColorSpace.sRGB),
                  let ctx = CGContext(data:ptr.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,
                                      space:space,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else {throw ProofError.badFrame}
            ctx.draw(source,in:CGRect(x:0,y:0,width:w,height:h))
        }
        return raw
    }
    static func run(_ library:PhotoLibrary) async throws {
        guard PhotoLibrary.scratchDirectory != nil else {return}
        let rows=try await library.checkedRecords()
        for row in rows where row.workshopData != nil {
            let url=await library.originalURL(for:row)
            guard let recipe=row.handmade,
                  let decoder=CGImageSourceCreateWithURL(url as CFURL,nil),
                  let raw=CGImageSourceCreateImageAtIndex(decoder,0,nil),
                  let developed=await Thumbnailer().render(record:row, originalAt:url,longEdge:1000,from:1000)
            else {throw ProofError.badFrame}
            let source: CGImage
            if url.pathExtension == "png" {
                source=raw
            } else {
                guard row.numberPending != true,row.printNumber != nil,row.edits == nil,
                      let captured=CIImage(contentsOf:url,options:[.applyOrientationProperty:true]) else {throw ProofError.badFrame}
                var framing=Edits()
                framing.aspect=recipe.aspect
                let plain=LookRenderer.resize(LookRenderer.apply(framing,to:captured),longEdge:1000)
                guard let normalized=LookRenderer.context.createCGImage(plain,from:plain.extent.integral,
                    format:.RGBA8,colorSpace:CGColorSpace(name:CGColorSpace.sRGB)!) else {throw ProofError.badFrame}
                source=normalized
            }
            let input=try pixels(source)
            let reference=try WorkshopPrint(rgba:input,width:source.width,height:source.height).render(recipe)
            let result=try pixels(developed)
            guard source.width == developed.width,source.height == developed.height,result.count==reference.count else { throw ProofError.badFrame }
            var delta=0,peak=0,changed=0
            for i in result.indices where i%4 != 3 {
                let d=abs(Int(result[i])-Int(reference[i]))
                delta+=d; peak=max(peak,d); if d>0{changed+=1}
            }
            let output=try LookRenderer().jpeg(of:row,originalAt:url)
            let hash=SHA256.hash(data:Data(result)).map{String(format:"%02x",$0)}.joined()
            FileHandle.standardError.write(Data("AUDIT \(row.id) \(recipe.name) \(raw.width)x\(raw.height) mean \(Double(delta)/Double(source.width*source.height*3)) peak \(peak) changed \(changed) jpeg \(output.count) hash \(hash)\n".utf8))
            guard result != input, peak < 4, !output.isEmpty else {throw ProofError.badFrame}
        }
        FileHandle.standardError.write(Data("AUDIT complete \(rows.count)\n".utf8))
    }
}
#endif
