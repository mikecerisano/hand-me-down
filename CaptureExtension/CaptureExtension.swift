import AVFoundation
import LockedCameraCapture
import SwiftUI

/// What runs when Camera Control is pressed on a locked phone: the same cameras as the app, the one last in
/// hand first, held on its side. Its pictures are kept in a small library inside the folder the phone lends
/// for this, and the app takes them into the drawer, each still knowing which camera took it.
@main struct JunkDrawerCapture: LockedCameraCaptureExtension {
    var body: some LockedCameraCaptureExtensionScene {
        LockedCameraCaptureUIScene { session in
            LockScreenCamera(session: session)
        }
    }
}

private struct LockScreenCamera: View {
    let session: LockedCameraCaptureSession
    @State private var model: CameraModel?
    /// Whether this phone has a hinge, once known. The camera is laid out differently on one that has.
    @State private var hingeKnown = false
    /// How far starting up has got, said faintly in a corner: on a locked phone nothing else can say why
    /// the screen is black if it ever is.
    @State private var stage = "starting"
    /// A picture of this camera's body kept from the last time it was up, shown at once so the wait for
    /// the real one is not spent looking at black. The real body takes its place when it is ready.
    @State private var still: UIImage?
    /// What became of that picture this time, for the corner note.
    @State private var stillNote = "app not heard from yet"

    private func showHandedStill(late: Bool) {
        guard still == nil, model?.status != .ready,
              let id = UserDefaults.standard.string(forKey: "camera"), let data = UserDefaults.standard.data(forKey: "body-\(id)"),
              let handed = UIImage(data: data) else { return }
        still = handed
        stillNote = late ? "picture shown late" : "picture shown"
    }

    var body: some View {
        GeometryReader { geometry in
            let upright = geometry.size.height > geometry.size.width
            ZStack {
                Color.black
                if let model, hingeKnown {
                    // A locked phone's screen is upright; a camera is held on its side. Drawn turned, the
                    // same way round as the app holds it, so Camera Control is under the right forefinger.
                    // The long side across, whichever way up the screen is.
                    let long = max(geometry.size.width, geometry.size.height), short = min(geometry.size.width, geometry.size.height)
                    // A Duo's cover is the camera's own shape and is filled; any other phone shows the
                    // camera at that shape in the middle. (Asking for "no particular shape" here made the
                    // camera square, and a square camera waits for ever for the screen to turn: black.)
                    let width = Device.hasHinge ? long : min(long, short * 678 / 466)
                    CameraScreen(model: model)
                        .frame(width: width, height: Device.hasHinge ? short : width * 466 / 678)
                        .rotationEffect(.degrees(upright ? 90 : 0))
                }
                if let still {
                    let long = max(geometry.size.width, geometry.size.height), short = min(geometry.size.width, geometry.size.height)
                    let shape = still.size.width / max(1, still.size.height)
                    let width = min(long, short * shape)
                    Image(uiImage: still).resizable()
                        .frame(width: width, height: width / shape)
                        .rotationEffect(.degrees(upright ? 90 : 0))
                        .allowsHitTesting(false).accessibilityHidden(true)
                        .transition(.opacity)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .ignoresSafeArea()
        .background {
            if #available(iOS 27.1, *) {
                HingeReader { reading in
                    Device.hasHinge = reading != .absent
                    hingeKnown = true
                }
            }
        }
        .onChange(of: model?.status) { _, status in
            guard status == .ready else { return }
            Task {
                // Once the real camera has drawn itself underneath, the picture of it lets go.
                try? await Task.sleep(for: .milliseconds(350))
                withAnimation(.easeOut(duration: 0.2)) { still = nil }
            }
        }
        .task {
            // Before the camera is made: which one was in hand, and which have been found. Never waited on
            // for long: a camera that comes up as the wrong model is better than one that does not come up.
            stage = "asking the app"
            let opened = ContinuousClock.now
            // After the first time it is not waited on at all: what was handed over last time is still
            // here, and the fresh answer is kept for next time.
            let (answered, answer) = AsyncStream<Void>.makeStream()
            Task {
                stillNote = await CaptureContext.takeIn()
                answer.yield()
                // An answer that comes after the wait is still used, if the real camera is not up yet.
                showHandedStill(late: true)
                // And the camera already made is swapped for the one the app says is in hand, if no
                // picture has been taken with it yet.
                if let model, let wanted = UserDefaults.standard.string(forKey: "camera"),
                   model.camera.id != wanted, model.status != .saving, model.status != .recording, opened.duration(to: .now) < .seconds(2) {
                    model.select(wanted)
                }
            }
            // The app is given a moment to say which camera is in hand now: long the first time, when
            // nothing is known, and only a blink after that.
            let first = UserDefaults.standard.object(forKey: "camerasFound") == nil
            Task { try? await Task.sleep(for: .milliseconds(first ? 350 : 100)); answer.yield() }
            for await _ in answered { break }
            showHandedStill(late: false)
            stage = "making the camera"
            let library = PhotoLibrary(directory: session.sessionContentURL.appending(path: "Library"))
            model = CameraModel(camera: DeviceCamera(), library: library)
            // A phone with no hinge may never report one: give it a moment, then say so.
            try? await Task.sleep(for: .milliseconds(400))
            if !hingeKnown {
                Device.hasHinge = false
                hingeKnown = true
            }
            stage = Device.hasHinge ? "hinge" : "no hinge"
        }
    }
}
