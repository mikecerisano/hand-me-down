import AVFoundation
import Combine
import CoreImage
import MetalKit
import SwiftUI

/// Draws the camera screen's picture straight to the GPU, filling the view.
struct LCDView: UIViewRepresentable {
    var image: CIImage?

    func makeCoordinator() -> Renderer { Renderer() }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: context.coordinator.device)
        view.delegate = context.coordinator
        view.framebufferOnly = false
        view.isPaused = true
        view.enableSetNeedsDisplay = true
        view.colorPixelFormat = .bgra8Unorm
        view.backgroundColor = .black
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {
        context.coordinator.image = image
        view.setNeedsDisplay()
    }

    final class Renderer: NSObject, MTKViewDelegate {
        let device = MTLCreateSystemDefaultDevice()
        var image: CIImage?
        private lazy var queue = device?.makeCommandQueue()
        private lazy var context: CIContext? = device.map {
            CIContext(mtlDevice: $0, options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])
        }

        /// The view only draws when asked, so a change of size must ask: otherwise the last picture stays,
        /// stretched or parked in a corner of the new size.
        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { view.setNeedsDisplay() }

        func draw(in view: MTKView) {
            guard let drawable = view.currentDrawable, let buffer = queue?.makeCommandBuffer(), let context else { return }
            let size = view.drawableSize
            let bounds = CGRect(origin: .zero, size: size)
            var picture = CIImage(color: .black).cropped(to: bounds)
            if let image, !image.extent.isEmpty {
                let extent = image.extent
                let scale = max(size.width / extent.width, size.height / extent.height)
                let fitted = image
                    .transformed(by: CGAffineTransform(translationX: -extent.midX, y: -extent.midY))
                    .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                    .transformed(by: CGAffineTransform(translationX: size.width / 2, y: size.height / 2))
                picture = fitted.composited(over: picture).cropped(to: bounds)
            }
            let destination = CIRenderDestination(width: Int(size.width), height: Int(size.height),
                                                  pixelFormat: view.colorPixelFormat, commandBuffer: buffer) {
                drawable.texture
            }
            destination.colorSpace = CGColorSpace(name: CGColorSpace.sRGB)
            _ = try? context.startTask(toRender: picture, from: bounds, to: destination, at: .zero)
            buffer.present(drawable)
            buffer.commit()
        }
    }
}

/// One playback path for the camera LCD, the first reveal and the full viewer.
/// The camera returns to live view at the end. The drawer keeps the clip for replay.
struct FilmPlayback: View {
    let url: URL
    let playing: Bool
    let fillsFrame: Bool
    /// Clockwise quarter turns to take off again, for a screen that never stood up.
    var turnsBack = 0
    let ended: () -> Void
    let failed: () -> Void
    @Environment(\.scenePhase) private var scenePhase
    @State private var player: AVPlayer?

    private var running: Bool { playing && scenePhase == .active }

    var body: some View {
        ZStack(alignment: .bottom) {
            if let player, let item = player.currentItem {
                GeometryReader { box in
                    let sideways = !turnsBack.isMultiple(of: 2)
                    FilmPlayer(player: player, fillsFrame: fillsFrame)
                        .frame(width: sideways ? box.size.height : box.size.width,
                               height: sideways ? box.size.width : box.size.height)
                        .rotationEffect(.degrees(-90 * Double(turnsBack)))
                        .position(x: box.size.width / 2, y: box.size.height / 2)
                }
                    .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification, object: item)
                        .receive(on: DispatchQueue.main)) { _ in
                        player.pause()
                        player.seek(to: .zero)
                        ended()
                    }
                    .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.failedToPlayToEndTimeNotification, object: item)
                        .receive(on: DispatchQueue.main)) { _ in
                        failed()
                    }
                    .onReceive(item.publisher(for: \.status).filter { $0 == .failed }.receive(on: DispatchQueue.main)) { _ in
                        failed()
                    }
                    .onChange(of: running, initial: true) { _, running in
                        if running { player.play() } else { player.pause() }
                    }
                    .onDisappear { player.pause() }
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !running)) { _ in
                    let length = item.duration.seconds
                    let done = length.isFinite && length > 0 ? min(1, max(0, player.currentTime().seconds / length)) : 0
                    GeometryReader { bar in
                        Rectangle().fill(.white.opacity(0.85)).frame(width: bar.size.width * done)
                    }
                    .frame(height: 3).background(.black.opacity(0.35))
                }
                .accessibilityHidden(true)
            }
        }
        .task(id: url) {
            let made = AVPlayer(url: url)
            made.actionAtItemEnd = .pause
            player = made
        }
    }
}

/// The moving picture alone, filling its frame.
private struct FilmPlayer: UIViewRepresentable {
    let player: AVPlayer
    let fillsFrame: Bool

    final class Surface: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
    }

    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        view.isUserInteractionEnabled = false
        (view.layer as? AVPlayerLayer)?.videoGravity = fillsFrame ? .resizeAspectFill : .resizeAspect
        return view
    }

    func updateUIView(_ view: Surface, context: Context) {
        (view.layer as? AVPlayerLayer)?.player = player
    }
}
