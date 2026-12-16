import Foundation
import CoreImage

struct Fixture: Decodable {
    let key, file: String
    let w,h: Int
}
let root = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
func file(_ path: String) -> URL { root.appendingPathComponent(path) }
func read(_ path: String) throws -> Data { try Data(contentsOf: file(path)) }
let colour = CGColorSpace(name:CGColorSpace.sRGB)!
let context = CIContext(options:[.workingColorSpace:colour])
func prepare(_ directory:String) throws {
    for (name,h) in [("dogs",750),("pub",1000),("neon",418)] {
        let url = URL(fileURLWithPath:directory).appendingPathComponent(name+".jpg")
        guard let image = CIImage(contentsOf:url,options:[.applyOrientationProperty:true]) else { throw WorkshopRecipe.Failure.invalidFrame }
        let scale = max(1000/image.extent.width,CGFloat(h)/image.extent.height)
        let scaled = image.transformed(by:CGAffineTransform(scaleX:scale,y:scale))
        let bounds = CGRect(x:scaled.extent.midX-500,y:scaled.extent.midY-CGFloat(h)/2,width:1000,height:CGFloat(h))
        var bytes = [UInt8](repeating:0,count:1000*h*4)
        context.render(scaled.clampedToExtent(),toBitmap:&bytes,rowBytes:4000,bounds:bounds,format:.RGBA8,colorSpace:colour)
        try Data(bytes).write(to:file(name+".rgba"))
    }
}
func verify() throws {
    let cases = try JSONDecoder().decode([Fixture].self,from:read("cases.json"))
    var total = 0, different = 0, peak = 0, previous = ""
    var engine: WorkshopPrint?
    for test in cases {
        let recipe = try WorkshopRecipe(json:read(test.file+".json"))
        if previous != test.key {
            engine = try WorkshopPrint(rgba:Array(read(test.key+".rgba")),width:test.w,height:test.h)
            previous = test.key
        }
        let expected = Array(try read(test.file+".rgba"))
        let out = engine!.render(recipe)
        precondition(out.count == expected.count)
        var count=0
        for i in out.indices where out[i] != expected[i] {
            count += 1
            peak = max(peak,abs(Int(out[i])-Int(expected[i])))
        }
        if count > 0 { print(test.file,count,"different bytes") }
        if test.w == 1000 && test.file.hasSuffix("-0") {
            try Data(out).write(to:file(test.key+".swift-rgba"))
            let image=CIImage(bitmapData:Data(out),bytesPerRow:4000,size:CGSize(width:test.w,height:test.h),format:.RGBA8,colorSpace:colour)
            try context.writePNGRepresentation(of:image,to:file(test.key+".png"),format:.RGBA8,colorSpace:colour,options:[:])
        }
        total += out.count/4
        different += count
    }
    let bad = try JSONSerialization.jsonObject(with:read("rejected.json")) as! [[String:Any]]
    func expectRejection(_ json:Data){
        precondition((try? WorkshopRecipe(json:json)) == nil)
    }
    for value in bad { expectRejection(try JSONSerialization.data(withJSONObject:value)) }
    let legacy = try read("dogs-0.json")
    expectRejection(Data(String(decoding:legacy,as:UTF8.self).replacingOccurrences(of:"workshop-3",with:"workshop-2").utf8))
    expectRejection(Data(repeating:32,count:8193))
    expectRejection(Data("{".utf8))
    for (bytes,w,h) in [([UInt8](),0,1),([],Int.max,1),([],2,1),([1,2,3,0],1,1),([],1,1001)] {
        precondition((try? WorkshopPrint(rgba:bytes,width:w,height:h)) == nil)
    }
    print(cases.count,"render comparisons across",total,"pixels")
    print(different,"differing channels. Largest absolute error",peak)
    print(bad.count+3,"invalid or unsupported inputs and 5 invalid frames rejected")
    if different != 0 { exit(1) }
}
if CommandLine.arguments[1] == "prepare" { try prepare(CommandLine.arguments[3]) }
else { try verify() }
