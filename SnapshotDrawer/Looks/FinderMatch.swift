import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import ImageIO
import os

/// A tiny colour picture of what the finder showed as the shutter went, before any look: 64 dots across. It is
/// kept with the photo as a couple of kilobytes of JPEG, and is what the photo's light and colour are matched to.
struct FinderPicture {
    let width: Int, height: Int
    /// Red, green and blue in display values.
    let colours: [SIMD3<Float>]

    init?(_ data: Data) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              (16...256).contains(image.width), (16...256).contains(image.height) else { return nil }
        let picture = CIImage(cgImage: image), w = image.width, h = image.height
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        LookRenderer.context.render(picture, toBitmap: &pixels, rowBytes: w * 4, bounds: picture.extent, format: .RGBA8,
                                    colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        width = w
        height = h
        colours = (0..<w * h).map { SIMD3(Float(pixels[$0 * 4]), Float(pixels[$0 * 4 + 1]), Float(pixels[$0 * 4 + 2])) / 255 }
    }

    static func data(of frame: CIImage) -> Data? {
        guard !frame.extent.isEmpty, !frame.extent.isInfinite else { return nil }
        let small = LookRenderer.resize(frame, longEdge: 64)
        let whole = small.transformed(by: CGAffineTransform(translationX: -small.extent.minX, y: -small.extent.minY))
        return LookRenderer.context.jpegRepresentation(
            of: whole, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
            options: [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.92])
    }
}

private typealias V3 = SIMD3<Float>
private let luma = V3(0.299, 0.587, 0.114)
private func dot(_ a: V3, _ b: V3) -> Float { (a * b).sum() }
private func ease(_ x: Float, _ a: Float, _ b: Float) -> Float { let t = min(1, max(0, (x - a) / (b - a))); return t * t * (3 - 2 * t) }
/// Holds the brightness and gives up colour where one channel would go over white.
private func fit(_ c: V3, _ y: Float) -> V3 {
    let m = c.max(), t = m > 1 ? min(1, max(0, (1 - y) / max(m - y, 1e-6))) : 1
    return (V3(repeating: y) + t * (c - V3(repeating: y))).clamped(lowerBound: .zero, upperBound: .one)
}

/// What turns a photo's sensor light into the tones and colours its finder had.
struct FinderMatch: Sendable {
    private static let tw = 64, th = 48, side = 64, L = 9
    private static let top: Float = 1.3              // fourth root of the most light the tables reach

    private var curve = [Float](repeating: 0, count: 2049)   // fourth root of light / top -> display brightness
    private var table = [V3](repeating: .zero, count: 729)   // colour put right, by display colour
    private(set) var trust: Float = 0

    // MARK: Fitting. `sensor`: steadied linear light, w x h, a multiple of 64 x 48 is best (256 x 192)
    private init(sensor: [V3], width w: Int, height h: Int, finder: [V3], finderWidth: Int, finderHeight: Int) {
        let n = Self.tw * Self.th
        var T = Self.shrink(finder, finderWidth, finderHeight)
        let root = sensor.map { powf(max(0, dot($0, luma)), 0.25) }

        // Lay the finder's picture over the photo's.
        let seen = Self.shrink(sensor, w, h)
        let mine = seen.map { cbrtf(max(0, dot($0, luma))) }, theirs = T.map { dot($0, luma) }
        var (map, score) = Self.register(mine, theirs)
        trust = min(1, max(0, (score - 0.55) / 0.2))
        if trust < 0.5 {
            // A bare wall or a dark room has no edges to lay one picture over the other by. If light and dark
            // lie in the same places, or there is no telling them apart, it is still the same scene.
            let a = Self.blur(mine, 3), b = Self.blur(theirs, 3)
            func spread(_ v: [Float]) -> Float { let m = v.reduce(0, +) / Float(v.count); return sqrtf(v.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Float(v.count)) }
            let plain = spread(a) < 0.02 && spread(b) < 0.02
            let loose = plain ? 0.5 : 0.5 * min(1, max(0, (Self.alike(a, b, [0, 1, 0, 0, 0, 1]) - 0.7) / 0.2))
            if loose > trust { trust = loose; map = [0, 1, 0, 0, 0, 1] }
        }
        var W = [Float](repeating: trust, count: n)
        if trust > 0 { T = Self.warp(T, map, &W) }
        let Ty = T.map { dot($0, luma) }
        // Only what both pictures show counts. If they cannot be laid together, all of both.
        solveCurve(root, w, h, Ty, trust > 0 ? W.map { $0 > 0 } : W.map { _ in true })
        for y in 0..<Self.th { for x in 0..<Self.tw {
            func at(_ x: Int, _ y: Int) -> V3 { T[min(Self.th - 1, max(0, y)) * Self.tw + min(Self.tw - 1, max(0, x))] }
            // A slip hurts most at edges, and red against grass is one even where both are as bright.
            let gx = (at(x + 1, y) - at(x - 1, y)) / 2, gy = (at(x, y + 1) - at(x, y - 1)) / 2
            W[y * Self.tw + x] /= 1 + (gx * gx + gy * gy).max() / (0.04 * 0.04)
        } }

        // Colour.
        var P = [V3](repeating: .zero, count: w * h)
        for y in 0..<h { for x in 0..<w {
            let i = y * w + x
            P[i] = Self.paint(sensor[i], value(root[i]))
        } }
        fitTable(Self.shrink(P, w, h), T, W)
    }

    private func value(_ root: Float) -> Float {
        let f = min(1, max(0, root / Self.top)) * 2048, i = min(2047, Int(f)); return curve[i] + (curve[i + 1] - curve[i]) * (f - Float(i))
    }
    /// The colour of the light at a display brightness: ratios kept, faded out where the sensor saw next to
    /// nothing in any colour. Going by brightness instead would grey a blue bottle in the shade.
    static func paint(_ light: SIMD3<Float>, _ y: Float) -> SIMD3<Float> {
        let c = V3(powf(max(0, light.x), 1 / 2.2), powf(max(0, light.y), 1 / 2.2), powf(max(0, light.z), 1 / 2.2)), l = max(1e-4, dot(c, luma))
        return fit(V3(repeating: y) + ease(y, 0, 0.07) * ease(c.max(), 0.03, 0.08) * (c * (y / l) - V3(repeating: y)), y)
    }

    private static func turned(_ a: [V3], _ w: Int, _ h: Int) -> [V3] {
        (0..<w).flatMap { x in (0..<h).map { y in a[y * w + x] } }
    }

    private static func shrink(_ a: [V3], _ w: Int, _ h: Int) -> [V3] {
        var s = [V3](repeating: .zero, count: tw * th), c = [Float](repeating: 0, count: tw * th)
        if w < tw || h < th { return (0..<th).flatMap { y in (0..<tw).map { x in a[min(h - 1, y * h / th) * w + min(w - 1, x * w / tw)] } } }
        for y in 0..<h { let r = y * th / h * tw; for x in 0..<w { let i = r + x * tw / w; s[i] += a[y * w + x]; c[i] += 1 } }
        return zip(s, c).map { $0 / max(1, $1) }
    }

    private mutating func solveCurve(_ root: [Float], _ w: Int, _ h: Int, _ T: [Float], _ both: [Bool]) {
        let q: [Float] = [0.02] + (1...15).map { Float($0) / 16 } + [0.98], n = both.count { $0 }
        func pick(_ v: [Float]) -> [Float] { let s = zip(v, both).filter(\.1).map(\.0).sorted(); return q.map { s[min(n - 1, Int(Float(n) * $0))] } }
        let x = pick(Self.shrink(root.map { V3(repeating: $0) }, w, h).map(\.x)), want = pick(T)
        var aims = want, best = Float.infinity, keep = curve
        for _ in 0..<12 {
            curve = Self.lay(x, aims)
            let got = pick(Self.shrink(root.map { V3(repeating: value($0)) }, w, h).map(\.x))
            let miss = zip(want, got).reduce(0) { $0 + abs($1.0 - $1.1) } / Float(q.count)
            if miss < best { best = miss; keep = curve }
            if miss < 0.002 { break }
            for i in aims.indices { aims[i] = min(0.985, max(0.001, aims[i] + 0.8 * (want[i] - got[i]))) }
        }
        curve = keep
    }

    /// A curve that only rises, through points: Fritsch and Carlson's slopes, and an easy climb to white after the last.
    private static func lay(_ x: [Float], _ y: [Float]) -> [Float] {
        var px: [Float] = [0], py: [Float] = [0]
        for (a, b) in zip(x, y) where a > px.last! + 0.004 { px.append(a); py.append(max(py.last!, b)) }
        if px.count < 2 { px.append(0.9); py.append(0.7) }
        let d = (0..<px.count - 1).map { (py[$0 + 1] - py[$0]) / (px[$0 + 1] - px[$0]) }
        var m = [d[0]]
        for i in 1..<max(1, d.count) { m.append(d[i - 1] * d[i] <= 0 ? 0 : 2 * d[i - 1] * d[i] / (d[i - 1] + d[i])) }
        m.append(d.last!)
        let lx = px.last!, ly = py.last!, k = max(0.3, min(3, m.last!))
        var j = 0
        return (0...2048).map { i in
            let v = Float(i) / 2048 * top
            if v >= lx { return ly + (1 - ly) * (1 - expf(-k * (v - lx) / max(0.01, 1 - ly))) }
            while px[j + 1] < v { j += 1 }
            let h = px[j + 1] - px[j], t = (v - px[j]) / h, u = t * t, c = u * t
            return min(1, max(0, (2 * c - 3 * u + 1) * py[j] + (c - 2 * u + t) * h * m[j] + (3 * u - 2 * c) * py[j + 1] + (c - u) * h * m[j + 1]))
        }
    }

    // MARK: Registration: zoom and shift by search, then six numbers by Gauss-Newton.
    private static func blur(_ a: [Float], _ s: Float) -> [Float] {
        let r = Int(ceilf(3 * s)), k = (-r...r).map { expf(-Float($0 * $0) / (2 * s * s)) }, t = k.reduce(0, +)
        var b = a, c = a
        for y in 0..<th { for x in 0..<tw { var v: Float = 0; for i in -r...r { v += k[i + r] * a[y * tw + min(tw - 1, max(0, x + i))] }; b[y * tw + x] = v / t } }
        for y in 0..<th { for x in 0..<tw { var v: Float = 0; for i in -r...r { v += k[i + r] * b[min(th - 1, max(0, y + i)) * tw + x] }; c[y * tw + x] = v / t } }
        return c
    }
    private static func edges(_ a: [Float]) -> [Float] {
        let s = blur(a, 0.7), l = blur(s, 4), d = zip(s, l).map { $0 - $1 }, v = blur(d.map { $0 * $0 }, 4)
        return zip(d, v).map { $0 / (sqrtf($1) + 0.012) }
    }
    private static func sample(_ a: [Float], _ x: Float, _ y: Float) -> Float {
        let cx = min(Float(tw) - 1.001, max(0, x)), cy = min(Float(th) - 1.001, max(0, y)), i = Int(cx), j = Int(cy), u = cx - Float(i), v = cy - Float(j), o = j * tw + i
        return (a[o] * (1 - u) + a[o + 1] * u) * (1 - v) + (a[o + tw] * (1 - u) + a[o + tw + 1] * u) * v
    }
    private typealias Six = [Float]     // finder x = m0 + m1 (x-cx) + m2 (y-cy), finder y = m3 + m4 (x-cx) + m5 (y-cy)
    private static func place(_ m: Six, _ x: Int, _ y: Int) -> (Float, Float) {
        let dx = Float(x) - 31.5, dy = Float(y) - 23.5; return (31.5 + m[0] + m[1] * dx + m[2] * dy, 23.5 + m[3] + m[4] * dx + m[5] * dy)
    }
    private static func alike(_ a: [Float], _ b: [Float], _ m: Six, step: Int = 1) -> Float {
        var ab: Float = 0, aa: Float = 0, bb: Float = 0, sa: Float = 0, sb: Float = 0, n: Float = 0
        for y in stride(from: 6, to: th - 6, by: step) { for x in stride(from: 6, to: tw - 6, by: step) {
            let (u, v) = place(m, x, y), p = a[y * tw + x], q = sample(b, u, v)
            ab += p * q; aa += p * p; bb += q * q; sa += p; sb += q; n += 1
        } }
        return (ab - sa * sb / n) / sqrtf(max(1e-9, (aa - sa * sa / n) * (bb - sb * sb / n)))
    }
    private static func register(_ photo: [Float], _ finder: [Float]) -> (Six, Float) {
        let a = edges(photo), b = edges(finder)
        var best: (Six, Float) = ([0, 1, 0, 0, 0, 1], -1)
        for z in [Float(0.95), 0.975, 1, 1.025, 1.05] { for dy in -5...5 { for dx in -5...5 {
            let m: Six = [Float(dx), z, 0, Float(dy), 0, z], s = alike(a, b, m, step: 2)
            if s > best.1 { best = (m, s) }
        } } }
        best.1 = alike(a, b, best.0)
        var m = best.0
        for _ in 0..<12 {
            var H = [Double](repeating: 0, count: 36), g = [Double](repeating: 0, count: 6)
            for y in 4..<th - 4 { for x in 4..<tw - 4 {
                let (u, v) = place(m, x, y)
                guard u > 1, v > 1, u < Float(tw) - 2, v < Float(th) - 2 else { continue }
                let gx = (sample(b, u + 0.5, v) - sample(b, u - 0.5, v)), gy = (sample(b, u, v + 0.5) - sample(b, u, v - 0.5))
                let dx = Float(x) - 31.5, dy = Float(y) - 23.5, e = a[y * tw + x] - sample(b, u, v), w = 1 / (1 + e * e)
                let J = [gx, gx * dx, gx * dy, gy, gy * dx, gy * dy]
                for i in 0..<6 { g[i] += Double(w * e * J[i]); for j in 0..<6 { H[i * 6 + j] += Double(w * J[i] * J[j]) } }
            } }
            for i in 0..<6 { H[i * 7] = H[i * 7] * 1.01 + 1e-6 }
            guard let d = solve(H, g, 6) else { break }
            let next = (0..<6).map { m[$0] + Float(d[$0]) }, s = alike(a, b, next)
            guard s > best.1 - 0.02, abs(next[1] - 1) < 0.12, abs(next[5] - 1) < 0.12, abs(next[2]) < 0.1, abs(next[4]) < 0.1, abs(next[0]) < 8, abs(next[3]) < 8 else { break }
            m = next
            if s > best.1 { best = (m, s) }
        }
        return best
    }
    private static func solve(_ H: [Double], _ g: [Double], _ n: Int) -> [Double]? {
        var a = H, b = g
        for i in 0..<n {
            guard let p = (i..<n).max(by: { abs(a[$0 * n + i]) < abs(a[$1 * n + i]) }), abs(a[p * n + i]) > 1e-12 else { return nil }
            if p != i { for j in 0..<n { a.swapAt(p * n + j, i * n + j) }; b.swapAt(p, i) }
            for r in i + 1..<max(n, i + 1) { let f = a[r * n + i] / a[i * n + i]; for j in i..<n { a[r * n + j] -= f * a[i * n + j] }; b[r] -= f * b[i] }
        }
        for i in (0..<n).reversed() { for j in i + 1..<max(n, i + 1) { b[i] -= a[i * n + j] * b[j] }; b[i] /= a[i * n + i] }
        return b
    }
    private static func warp(_ T: [V3], _ m: Six, _ W: inout [Float]) -> [V3] {
        let ch = (0..<3).map { k in T.map { $0[k] } }
        return (0..<tw * th).map { i in
            let (u, v) = place(m, i % tw, i / tw)
            if u < -0.01 || v < -0.01 || u > Float(tw) - 0.99 || v > Float(th) - 0.99 { W[i] = 0 }
            return V3(sample(ch[0], u, v), sample(ch[1], u, v), sample(ch[2], u, v))
        }
    }

    private static func soften(_ a: [Float], _ n: (Int, Int, Int), _ s: (Float, Float, Float)) -> [Float] {
        var a = a
        for (axis, sig) in [(0, s.0), (1, s.1), (2, s.2)] {
            let len = [n.0, n.1, n.2][axis], stride = [n.1 * n.2, n.2, 1][axis], r = Int(ceilf(3 * sig)), k = (-r...r).map { expf(-Float($0 * $0) / (2 * sig * sig)) }, t = k.reduce(0, +)
            var b = a
            for i in a.indices { let c = i / stride % len; var v: Float = 0; for d in -r...r { v += k[d + r] * a[i + (min(len - 1, max(0, c + d)) - c) * stride] }; b[i] = v / t }
            a = b
        }
        return a
    }
    // MARK: Colour
    private mutating func fitTable(_ P: [V3], _ T: [V3], _ W: [Float]) {
        let L = Self.L, n = (L, L, L), a: (Float, Float, Float) = (0.8, 0.8, 0.8), b: (Float, Float, Float) = (2, 2, 2)
        // The table is smooth, so once through it stops short of the strongest colours. Again, for what is left.
        for _ in 0..<Self.passes {
            var N = [Float](repeating: 0, count: L * L * L), V = (0..<3).map { _ in [Float](repeating: 0, count: L * L * L) }
            for i in P.indices where W[i] > 0 {
                // Brightness is put right here as well as colour: the curve is one for every colour, and a finder
                // holds back a strong red or green further than a grey as bright. Something that moved counts for less.
                let d = T[i] - corrected(P[i]), w = W[i] / (1 + (d * d).sum() / (0.25 * 0.25))
                Self.corners(P[i]) { N[$0] += w * $1; for k in 0..<3 { V[k][$0] += w * $1 * d[k] } }
            }
            let N1 = Self.soften(N, n, a), N2 = Self.soften(N, n, b)
            for k in 0..<3 {
                let V1 = Self.soften(V[k], n, a), V2 = Self.soften(V[k], n, b)
                for i in table.indices { table[i][k] += (V1[i] + 0.6 * V2[i] / (N2[i] + 0.2)) / (N1[i] + 0.6) }
            }
        }
    }
    private static let passes = 2
    private func corrected(_ p: V3) -> V3 {
        var d = V3.zero
        Self.corners(p) { d += table[$0] * $1 }
        return (p + d * ease(dot(p, luma), 0, 0.03)).clamped(lowerBound: .zero, upperBound: .one)
    }
    @inline(__always) private static func corners(_ p: V3, _ f: (Int, Float) -> Void) {
        let c = p * Float(L - 1), i = SIMD3<Int>(min(L - 2, Int(c.x)), min(L - 2, Int(c.y)), min(L - 2, Int(c.z)))
        let t = V3(c.x - Float(i.x), c.y - Float(i.y), c.z - Float(i.z))
        for z in 0..<2 { for y in 0..<2 { for x in 0..<2 {
            f(((i.z + z) * L + i.y + y) * L + i.x + x, (x == 0 ? 1 - t.x : t.x) * (y == 0 ? 1 - t.y : t.y) * (z == 0 ? 1 - t.z : t.z))
        } } }
    }

    // MARK: Drawing. Sensor light in, display values out.
    /// Everything but the local light is one look-up: curve, ratios kept, colour put right.
    private func cube() -> Data {
        let n = Self.side; var out = [Float](repeating: 1, count: n * n * n * 4)
        let light = (0..<n).map { powf(Float($0) / Float(n - 1) * Self.top, 4) }
        out.withUnsafeMutableBufferPointer { o in
            nonisolated(unsafe) let o = o
            DispatchQueue.concurrentPerform(iterations: n) { b in
                for g in 0..<n { for r in 0..<n {
                    let c = V3(light[r], light[g], light[b]), y = value(powf(dot(c, luma), 0.25))
                    let q = corrected(Self.paint(c, y)), i = ((b * n + g) * n + r) * 4
                    o[i] = q.x; o[i + 1] = q.y; o[i + 2] = q.z
                } }
            }
        }
        return out.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    private static let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
    private static func matrix(_ i: CIImage, _ r: CIVector, _ g: CIVector, _ b: CIVector, _ bias: CGFloat = 0) -> CIImage {
        let f = CIFilter.colorMatrix(); f.inputImage = i; f.rVector = r; f.gVector = g; f.bVector = b
        f.biasVector = CIVector(x: bias, y: bias, z: bias, w: 0); return f.outputImage!
    }
    private static func above(_ i: CIImage) -> CIImage {
        let f = CIFilter.colorClamp(); f.inputImage = i; f.maxComponents = CIVector(x: 2.8, y: 2.8, z: 2.8, w: 1); return f.outputImage!.cropped(to: i.extent)
    }
    /// `steadied` is the converter's linear light, noise near black already averaged.
    func apply(to steadied: CIImage) -> CIImage {
        let k = CGFloat(1 / powf(Self.top, 4))
        let scaled = Self.matrix(Self.above(steadied), CIVector(x: k, y: 0, z: 0, w: 0), CIVector(x: 0, y: k, z: 0, w: 0), CIVector(x: 0, y: 0, z: k, w: 0))
        let cube = CIFilter.colorCube()
        cube.inputImage = Film.gamma(scaled, 0.25)
        cube.cubeDimension = Float(Self.side)
        cube.cubeData = self.cube()
        return Self.detailed(cube.outputImage!.cropped(to: steadied.extent), from: steadied)
    }

    /// A finder holds a lamp down but still shows the pattern on its shade. One curve for the whole picture is
    /// nearly flat up there and would iron it out, and then there is nothing for the highlights ruler to bring
    /// back. So the fine detail the sensor saw in the bright parts is laid over them again. It is kept small, so
    /// that nothing gets a rim, and out of the shadows, where it would be noise.
    static func detailed(_ picture: CIImage, from light: CIImage) -> CIImage {
        let extent = light.extent, w = CIVector(x: 0.299, y: 0.587, z: 0.114, w: 0)
        let tone = Film.gamma(matrix(above(light), w, w, w), 0.25)
        let blur = CIFilter.gaussianBlur()
        blur.inputImage = tone.clampedToExtent()
        blur.radius = Float(max(extent.width, extent.height) / 160)
        let base = blur.outputImage!.cropped(to: extent)
        // Sharp less soft, about a half, as a picture cannot hold less than nothing through every filter.
        let minus = CIFilter.colorMatrix()
        minus.inputImage = base
        minus.rVector = CIVector(x: -1, y: 0, z: 0, w: 0)
        minus.gVector = CIVector(x: 0, y: -1, z: 0, w: 0)
        minus.bVector = CIVector(x: 0, y: 0, z: -1, w: 0)
        minus.biasVector = CIVector(x: 1, y: 1, z: 1, w: 0)
        let mix = CIFilter.dissolveTransition()
        mix.inputImage = tone
        mix.targetImage = minus.outputImage!.cropped(to: extent)
        mix.time = 0.5
        let small = CIFilter.colorClamp()
        small.inputImage = mix.outputImage!
        let most = finest / 2
        small.minComponents = CIVector(x: 0.5 - most, y: 0.5 - most, z: 0.5 - most, w: 0)
        small.maxComponents = CIVector(x: 0.5 + most, y: 0.5 + most, z: 0.5 + most, w: 1)
        // From half, back to a factor about one.
        let k = 2 * strength
        let factor = matrix(small.outputImage!, CIVector(x: k, y: 0, z: 0, w: 0), CIVector(x: 0, y: k, z: 0, w: 0),
                            CIVector(x: 0, y: 0, z: k, w: 0), 1 - k / 2)
        let laid = CIFilter.multiplyCompositing()
        laid.inputImage = picture
        laid.backgroundImage = factor
        // Only where the picture is bright.
        let ramp = matrix(picture, w * 4, w * 4, w * 4, -2)
        let blend = CIFilter.blendWithMask()
        blend.inputImage = Stage.clamp(laid.outputImage!)
        blend.backgroundImage = picture
        blend.maskImage = Stage.clamp(ramp)
        return blend.outputImage!.cropped(to: extent)
    }
    private static let finest: CGFloat = 0.05, strength: CGFloat = 1.2

    // MARK: Reading a photo

    private struct Shot: Hashable { let file: String, picture: Data }
    private static let known = OSAllocatedUnfairLock(initialState: [Shot: FinderMatch]())

    /// Worked out once from a small development, always the same size, so every print of a photo agrees.
    /// Nil when there is no picture of the finder, or when it plainly shows something else.
    static func solved(for url: URL, light: FinderLight?, in context: CIContext, small: () -> CIImage?) -> FinderMatch? {
        guard let data = light?.picture else { return nil }
        let shot = Shot(file: url.lastPathComponent, picture: data)
        if let match = known.withLock({ $0[shot] }) { return match.trust > 0 ? match : nil }
        guard let finder = FinderPicture(data), let image = small() else { return nil }
        // An iPad held upright takes a tall photo, and its finder shows the landscape middle of it.
        var box = image.extent
        let shape = CGFloat(finder.width) / CGFloat(finder.height)
        if box.width / box.height < shape * 0.95 {
            box = box.insetBy(dx: 0, dy: (box.height - box.width / shape) / 2)
        } else if box.width / box.height > shape * 1.05 {
            box = box.insetBy(dx: (box.width - box.height * shape) / 2, dy: 0)
        }
        box = box.integral.intersection(image.extent)
        let w = Int(box.width), h = Int(box.height)
        guard max(w, h) >= tw, min(w, h) >= th else { return nil }
        var all = [Float](repeating: 0, count: w * h * 4)
        context.render(image, toBitmap: &all, rowBytes: w * 16, bounds: box, format: .RGBAf, colorSpace: linear)
        let sensor = (0..<w * h).map { V3(max(0, all[$0 * 4]), max(0, all[$0 * 4 + 1]), max(0, all[$0 * 4 + 2])) }
        // The two are laid over each other lying down. A tall pair is turned on its side first, both alike.
        let match = h > w
            ? FinderMatch(sensor: turned(sensor, w, h), width: h, height: w, finder: turned(finder.colours, finder.width, finder.height),
                          finderWidth: finder.height, finderHeight: finder.width)
            : FinderMatch(sensor: sensor, width: w, height: h, finder: finder.colours, finderWidth: finder.width, finderHeight: finder.height)
        known.withLock { if $0.count > 200 { $0.removeAll() }; $0[shot] = match }
        return match.trust > 0 ? match : nil
    }
}
private func * (v: CIVector, k: CGFloat) -> CIVector { CIVector(x: v.x * k, y: v.y * k, z: v.z * k, w: v.w * k) }
