from pathlib import Path
import subprocess
def function(path,fn):
 s=Path("App/SnapshotDrawer/"+path).read_text()
 start=s.index(fn)
 return s[start:s.index("\n    }",start)+6]
program="""
import Foundation
import CoreImage
struct DeviceCamera {
"""+function("Capture/DeviceCamera.swift","static func finderFrame(")+"""
}
struct Edits {
 var aspect:Double?
 var zoom=1.0, centreX=0.5, centreY=0.5
"""+function("Library/PhotoRecord.swift","func cropRect(in size:")+"""
}
for (width,height) in [(960,1280),(1440,1080),(1080,1920),(4032,3024),(3024,4032)] {
    let raw=CIImage(color:.white).cropped(to:CGRect(x:0,y:0,width:width,height:height))
    let regular=DeviceCamera.finderFrame(raw)
    let view=DeviceCamera.finderFrame(raw,workshopCapture:true)
    for aspect in [1.0,4.0/3,1000.0/418] {
        let edits=Edits(aspect:aspect)
        let target=edits.cropRect(in:raw.extent.size)
        precondition(edits.cropRect(in:view.extent.size)==target)
        if aspect==1 && height>width {
            precondition(edits.cropRect(in:regular.extent.size).width < target.width)
        } else if width>=height {precondition(regular.extent==raw.extent)}
    }
}
print("15 framing checks passed with the app’s actual finder and crop functions.")
"""
subprocess.run(["xcrun","swift","-swift-version","6","-"],input=program,text=True,check=True)
