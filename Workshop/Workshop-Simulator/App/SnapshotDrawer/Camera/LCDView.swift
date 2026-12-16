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
