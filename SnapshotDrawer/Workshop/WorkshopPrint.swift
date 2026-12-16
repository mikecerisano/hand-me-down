import Foundation

/// CPU colour reference for a Workshop 3 print. Supply a framed, opaque sRGB image,
/// row-major RGBA8, top left first. Reuse the prepared source across recipe changes.
struct WorkshopPrint: Sendable {
    private static let n = 65536
    private static func unit(_ x: Double) -> Double { min(1, max(0, x)) }
    private static func decode(_ x: Double) -> Double {
        x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
    }
    private static let linear = (0...255).map { decode(Double($0) / 255) }
    private static let encoded: [Float] = (0...n).map {
        let x = Double($0) / Double(n)
        return Float(x <= 0.0031308 ? 12.92 * x : 1.055 * pow(x, 1 / 2.4) - 0.055)
    }
    private static func index(_ x: Double) -> Int { Int((unit(x) * Double(n)).rounded()) }
    private static func display(_ x: Double) -> Double { Double(encoded[index(x)]) }
    // Uint8ClampedArray rounds half-way values to even.
    private static func byte(_ x: Double) -> UInt8 { UInt8((unit(x) * 255).rounded(.toNearestOrEven)) }

    private let width, height: Int
    private let pixels: [UInt8]
    private let tight, wide, grain, edge: [Float]

    init(rgba: [UInt8], width w: Int, height h: Int) throws {
        guard (1...1000).contains(w), (1...1000).contains(h), rgba.count == 4*w*h else {
            throw WorkshopRecipe.Failure.invalidFrame
        }
        width = w
        height = h
        pixels = rgba
        var mask = [Float](repeating: 0, count: w*h)
        var radial = mask, random = mask, texture = mask
        var seed: UInt32 = 20261215
        func noise() -> Double {
            seed = seed &* 1664525 &+ 1013904223
            return Double(seed) / 4294967296 - 0.5
        }
        for i in mask.indices {
            let j = 4*i
            guard rgba[j+3] == 255 else { throw WorkshopRecipe.Failure.invalidFrame }
            let y = 0.2126 * Self.linear[Int(rgba[j])] + 0.7152 * Self.linear[Int(rgba[j+1])]
                + 0.0722 * Self.linear[Int(rgba[j+2])]
            let t = Self.unit((y - 0.32) / 0.68)
            mask[i] = Float(t*t*(3-2*t))
            let dx = (Double(i % w) + 0.5)/Double(w) - 0.5
            let dy = (Double(i / w) + 0.5)/Double(h) - 0.5
            let d = dx*dx + dy*dy
            radial[i] = Float(3.1 * (d*d))
            random[i] = Float(noise() + noise() + noise())
        }
        let reduced = Double(w)/1000
        for i in mask.indices {
            let x = i % w
            let horizontal = Double(random[x > 0 ? i-1 : i]) + Double(random[x+1 < w ? i+1 : i])
            let neighbours = horizontal + Double(random[i >= w ? i-w : i]) + Double(random[i+w < w*h ? i+w : i])
            texture[i] = Float(reduced * (Double(random[i])*0.69 + neighbours*0.18))
        }
        grain = texture
        edge = radial
        var near = Self.scatter(mask, w, h, radius: max(1, Int((0.005*Double(w)).rounded())))
        var far = Self.scatter(mask, w, h, radius: max(1, Int((0.021*Double(w)).rounded())))
        for i in mask.indices {
            let a = max(0, Double(near[i]) - Double(mask[i]))
            let b = max(0, Double(far[i]) - Double(mask[i]))
            near[i] = Float(0.86*a + 0.14*b)
            far[i] = Float(0.26*a + 0.74*b)
        }
        tight = near
        wide = far
    }

    // Use the same tap order, replicated edges and Float storage as the web version.
    private static func scatter(_ mask: [Float], _ w: Int, _ h: Int, radius r: Int) -> [Float] {
        var src = mask, dst = [Float](repeating: 0, count: mask.count)
        func axis(rows: Int, count: Int, step: Int, stride: Int) {
            for y in 0..<rows {
                let row = y * stride
                var sum = 0.0
                for x in -r...r { sum += Double(src[row + min(count-1, max(0, x))*step]) }
                for x in 0..<count {
                    dst[row+x*step] = Float(sum / Double(2*r+1))
                    sum += Double(src[row+min(count-1, x+r+1)*step]) - Double(src[row+max(0, x-r)*step])
                }
            }
            swap(&src, &dst)
        }
        for _ in 0..<3 {
            axis(rows: h, count: w, step: 1, stride: w)
            axis(rows: w, count: h, step: w, stride: 1)
        }
        return src
    }

    static func tone(_ p: WorkshopRecipe) -> [Float] {
        let gain = exp2(p.exposure/10), k = 0.62
        let shoulder = gain > 1 ? (gain-1)/(gain-k) : 0
        let shadow = p.shadows * (p.shadows < 0 ? 0.008 : 0.015)
        let high = p.highlights * (p.highlights > 0 ? 0.008 : 0.015)
        var table = [Float](repeating: 0, count: n+1)
        for i in table.indices {
            var light = Double(i)/Double(n)*gain
            if light > k && shoulder > 0 {
                let z = (light-k)/(1-k)
                light = k + (1-k)*z/(1+shoulder*z)
            }
            var x = display(light)
            let t = (1-x)*(1-x)
            x += x*(1-x)*(shadow*t + high*x*x)
            x += p.contrast*0.009*x*(1-x)*(2*x-1)
            x = x*(1-p.fade*0.00165) + p.fade*0.0014
            table[i] = Float(decode(unit(x)))
        }
        return table
    }

    func render(_ p: WorkshopRecipe, preparedCurve: [Float]? = nil) -> [UInt8] {
        var output = [UInt8](repeating: 255, count: pixels.count)
        let curve = preparedCurve ?? Self.tone(p), colour = p.palette == "Colour"
        let temp = colour ? p.warmth*0.006 : 0
        let magenta = colour ? p.tint*0.005 : 0
        let rw = exp2(temp+magenta*0.4), gw = exp2(-magenta), bw = exp2(-temp+magenta*0.4)
        let sat = colour ? 1+p.saturation*0.01 : 0
        let rays = p.streak > 0 ? Glass.map(pixels,width,height,p.span) : []
        let (fr,fg,fb):(Double,Double,Double) = !colour ? (0.7,0.7,0.7) :
            p.flare == "Blue" ? (0.13,0.53,1) : p.flare == "Amber" ? (1,0.54,0.16) : (1,1,1)
        let boost = max(0,p.halation-100)/100
        let spill = boost*boost
        for i in edge.indices {
            let j = 4*i
            let bloom = Double(wide[i])*p.bloom*0.0022
            let halo = Double(tight[i])*p.halation*0.0032
            let redSpill = spill*(Double(tight[i])*0.42+Double(wide[i])*0.48)
            let r = (Self.linear[Int(pixels[j])] + bloom + halo + redSpill)*rw
            let g = (Self.linear[Int(pixels[j+1])] + bloom + 0.16*halo + 0.075*redSpill)*gw
            let b = (Self.linear[Int(pixels[j+2])] + bloom + 0.035*halo)*bw
            let y = 0.2126*r + 0.7152*g + 0.0722*b
            var mid = Double(curve[Self.index(y)]) * (1-Double(edge[i])*p.vignette*0.01)
            let scale = y > 0 ? sat*mid/y : 0
            var u = (r-y)*scale, v = (g-y)*scale, z = (b-y)*scale
            if p.palette == "Sepia" { u = 0.225*mid; v = -0.027*mid; z = -0.395*mid }
            let hi = max(u,v,z), lo = min(u,v,z)
            var amount = mid+lo < 0 ? -mid/lo : 1
            let peak = mid+hi*amount
            if peak > 1 && hi > 0 {
                let spread = (hi-lo)*amount/peak
                mid *= 1-0.72*spread*spread*(1-1/peak)
                amount = min(amount,(1-mid)/hi)
            }
            let grey = Self.display(mid)
            let delta = Double(grain[i])*p.grain*0.00128*4*grey*(1-grey)
            let red = Self.display(mid+amount*u), green = Self.display(mid+amount*v), blue = Self.display(mid+amount*z)
            let room = min(red,green,blue,1-red,1-green,1-blue)
            let change = max(-room, min(delta, room))
            let power = rays.isEmpty ? 0 : Double(rays[i])*p.streak*0.011
            let flare = power/(1+power)
            output[j] = Self.byte(red+change+(1-red-change)*flare*fr)
            output[j+1] = Self.byte(green+change+(1-green-change)*flare*fg)
            output[j+2] = Self.byte(blue+change+(1-blue-change)*flare*fb)
        }
        return output
    }
}
