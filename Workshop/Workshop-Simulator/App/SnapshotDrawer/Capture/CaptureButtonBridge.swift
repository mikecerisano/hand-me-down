import AVKit
import SwiftUI

/// Routes Camera Control to the shutter while this view is on screen: press for a picture, hold for a video.
struct CaptureButtonBridge: UIViewRepresentable {
    /// Called with true when the button goes down and false when it comes up or the press is cancelled.
    var onPress: (Bool) -> Void

    init(onPress: @escaping (Bool) -> Void) { self.onPress = onPress }

    func makeCoordinator() -> Coordinator { Coordinator(onPress: onPress) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        let coordinator = context.coordinator
        // The camera plays its own shutter sound.
        AVCaptureEventInteraction.defaultCaptureSoundDisabled = true
        // The system delivers Camera Control and volume-down as one "primary" event with no way to tell
        // them apart; volume-up arrives separately, so that one is deliberately left doing nothing.
        view.addInteraction(AVCaptureEventInteraction(primary: { event in
            switch event.phase {
            case .began: coordinator.onPress(true)
            case .ended, .cancelled: coordinator.onPress(false)
            @unknown default: break
            }
        }, secondary: { _ in }))
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.onPress = onPress
    }

    final class Coordinator {
        var onPress: (Bool) -> Void
        init(onPress: @escaping (Bool) -> Void) { self.onPress = onPress }
    }
}
