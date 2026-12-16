import Foundation

// Same connected emitters, ordering and Float accumulation as the Workshop.
enum Glass {
    struct Light { let x, y, score: Double }
    static func lights(_ pixels:[UInt8], _ w:Int, _ h:Int) -> [Light] {
        var a = [UInt8](repeating:0,count:w*h), queue = [Int](repeating:0,count:w*h)
        var out:[Light] = []
        for i in a.indices {
            let j = i*4
            let light = (Int(pixels[j])*54 + Int(pixels[j+1])*183 + Int(pixels[j+2])*19) >> 8
            a[i] = UInt8(max(0,light-217))
        }
        for i in a.indices where a[i] > 0 {
            var end=1, total=0, sx=0, sy=0, peak=0, x0=w, x1=0, y0=h, y1=0, k=0
            queue[0]=i
            a[i] |= 128
            while k < end {
                let j=queue[k], v=Int(a[j]&127), x=j%w, y=j/w
                a[j]=0
                peak=max(peak,v)
                total+=v
                sx+=x*v
                sy+=y*v
                x0=min(x0,x)
                x1=max(x1,x)
                y0=min(y0,y)
                y1=max(y1,y)
                for n in [x > 0 ? j-1 : j,x+1<w ? j+1 : j,j-w,j+w] where a.indices.contains(n) && a[n]>0 && a[n]<128 {
                    queue[end]=n
                    end+=1
                    a[n] |= 128
                }
                k+=1
            }
            let width=x1-x0+1, height=y1-y0+1
            if peak<18 || Double(max(width,height))>max(3,Double(w)*0.10) ||
                Double(end)<max(2,Double(w*w)/280000) || end*5<width*height { continue }
            let score=Double(peak-17)/21*Double(total)/(Double(total)+0.00075*Double(w)*Double(w))
            out.append(Light(x:Double(sx)/Double(total),y:Double(sy)/Double(total),score:score))
        }
        return Array(out.sorted { $0.score > $1.score }.prefix(18))
    }
    static func map(_ pixels:[UInt8], _ w:Int, _ h:Int, _ span:Double) -> [Float] {
        var data = [Float](repeating:0,count:w*h)
        let len=Double(w)*span*0.004, thickness=max(0.8,Double(w)*0.0016)
        for light in lights(pixels,w,h) {
            let x=light.x, y=light.y
            for j in max(0,Int(floor(y-10*thickness)))...min(h-1,Int(floor(y+10*thickness))) {
                let v=(Double(j)-y)/thickness, broad=1/(1+v*v*0.09), line=1/(1+v*v*1.7)
                for i in max(0,Int(floor(x-len)))...min(w-1,Int(floor(x+len))) {
                    let u=abs(Double(i)-x)/len, t=max(0,1-u)
                    let delta=light.score*t*(line*0.97+broad*0.42/(1+u*u*90))
                    data[j*w+i]=Float(Double(data[j*w+i])+delta)
                }
            }
        }
        return data
    }
}
