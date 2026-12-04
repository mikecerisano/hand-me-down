#if DEBUG
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreMedia
import Foundation

/// A stand-in camera for the simulator, which has none: a drawn scene with a drifting sun.
actor DemoCamera: CameraCapturing {
    nonisolated let frames: AsyncStream<CameraFrame>
    private let continuation: AsyncStream<CameraFrame>.Continuation
    nonisolated let audio: AsyncStream<AudioChunk>
    private var front = false
    private var tickCount: Int64 = 0
    private var ticker: Task<Void, Never>?
    private var time: Double = 0
    private var zoom: CGFloat = 1
    private let size = CGSize(width: 1440, height: 1080)

    init() {
        (frames, continuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
        (audio, _) = AsyncStream.makeStream()
    }

    var isFront: Bool { front }
    func setFront(_ wanted: Bool) { front = wanted }
    func startAudio() -> Bool { false }
    func stopAudio() {}

    func access() -> CameraAccess { .allowed }
    func requestAccess() -> CameraAccess { .allowed }
    var supportsRAW: Bool { false }
    /// `-dim YES` makes the stand-in camera behave as a real one does in the dark, slow picture and all.
    var needsHoldingStill: Bool { UserDefaults.standard.bool(forKey: "dim") }
    func setZoom(_ factor: CGFloat) { zoom = min(4, max(1, factor)) }

    func start() {
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                await self?.tick()
                try? await Task.sleep(for: .milliseconds(66))
            }
        }
    }

    func stop() { ticker?.cancel(); ticker = nil }

    func capture(flash: Bool) async throws -> CapturedOriginal {
        try? await Task.sleep(for: .milliseconds(UserDefaults.standard.bool(forKey: "dim") ? 6000 : 250))
        let context = CIContext()
        guard let data = context.heifRepresentation(of: scene(), format: .RGBA8,
                                                    colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!) else {
            throw DeviceCameraError.noData
        }
        return CapturedOriginal(data: data, fileExtension: "heic", flashFired: flash)
    }

    private func tick() {
        time += 0.066
        tickCount += 1
        continuation.yield(CameraFrame(image: scene(), time: CMTime(value: tickCount * 66, timescale: 1000)))
    }

    /// `-demoPicture <file>` puts a photograph in front of the stand-in camera, for screenshots.
    private static let picture: CIImage? = {
        guard let path = UserDefaults.standard.string(forKey: "demoPicture"), let image = CIImage(contentsOf: URL(fileURLWithPath: path)) else { return nil }
        let fill = max(1440 / image.extent.width, 1080 / image.extent.height)
        let scaled = image.transformed(by: CGAffineTransform(scaleX: fill, y: fill))
        let crop = CGRect(x: scaled.extent.midX - 720, y: scaled.extent.midY - 540, width: 1440, height: 1080)
        return scaled.cropped(to: crop).transformed(by: CGAffineTransform(translationX: -crop.minX, y: -crop.minY))
    }()

    private func scene() -> CIImage {
        let bounds = CGRect(origin: .zero, size: size)
        if let picture = Self.picture {
            guard zoom > 1 else { return picture }
            let crop = bounds.insetBy(dx: size.width * (1 - 1 / zoom) / 2, dy: size.height * (1 - 1 / zoom) / 2)
            return picture.cropped(to: crop)
                .transformed(by: CGAffineTransform(translationX: -crop.minX, y: -crop.minY))
                .transformed(by: CGAffineTransform(scaleX: zoom, y: zoom))
        }
        func block(_ color: CIColor, _ rect: CGRect) -> CIImage { CIImage(color: color).cropped(to: rect) }
        func disc(_ color: CIColor, x: CGFloat, y: CGFloat, radius: CGFloat) -> CIImage {
            let gradient = CIFilter.radialGradient()
            gradient.center = CGPoint(x: x, y: y)
            gradient.radius0 = Float(radius - 1); gradient.radius1 = Float(radius)
            gradient.color0 = color; gradient.color1 = .clear
            return gradient.outputImage!.cropped(to: bounds)
        }
        let sky = CIFilter.linearGradient()
        sky.point0 = CGPoint(x: 0, y: size.height); sky.point1 = CGPoint(x: 0, y: size.height * 0.4)
        // The "front camera" is the same scene at sunset, so the switch is visible.
        sky.color0 = front ? CIColor(red: 0.85, green: 0.35, blue: 0.45) : CIColor(red: 0.25, green: 0.5, blue: 0.95)
        sky.color1 = front ? CIColor(red: 1.0, green: 0.8, blue: 0.55) : CIColor(red: 0.75, green: 0.87, blue: 1)
        var image = sky.outputImage!.cropped(to: bounds)
        let sunX = size.width * (0.5 + 0.3 * sin(time * 0.6)), sunY = size.height * (0.78 + 0.06 * cos(time * 0.9))
        image = disc(.white, x: sunX, y: sunY, radius: 90).composited(over: image)
        image = block(CIColor(red: 0.2, green: 0.55, blue: 0.2), CGRect(x: 0, y: 0, width: size.width, height: size.height * 0.38))
            .composited(over: image)
        image = block(CIColor(red: 0.8, green: 0.15, blue: 0.12), CGRect(x: 160, y: 250, width: 300, height: 360)).composited(over: image)
        image = block(CIColor(red: 0.95, green: 0.95, blue: 0.9), CGRect(x: 250, y: 250, width: 110, height: 190)).composited(over: image)
        image = disc(CIColor(red: 0.95, green: 0.72, blue: 0.55), x: 800, y: 520, radius: 150).composited(over: image)
        image = block(CIColor(red: 0.1, green: 0.2, blue: 0.6), CGRect(x: 690, y: 120, width: 220, height: 280)).composited(over: image)
        image = block(CIColor(red: 0.04, green: 0.04, blue: 0.05), CGRect(x: 1050, y: 150, width: 260, height: 210)).composited(over: image)

        guard zoom > 1 else { return image }
        let crop = bounds.insetBy(dx: size.width * (1 - 1 / zoom) / 2, dy: size.height * (1 - 1 / zoom) / 2)
        return image.cropped(to: crop)
            .transformed(by: CGAffineTransform(translationX: -crop.minX, y: -crop.minY))
            .transformed(by: CGAffineTransform(scaleX: zoom, y: zoom))
    }
}
#endif
