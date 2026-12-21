import AppIntents
import AVFoundation
import ExtensionKit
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

/// The handoff normally carries settings alone. Show a local label while the
/// camera loads, without capturing a viewfinder frame or delaying startup.
struct LockedCameraPlaceholder: View {
    var body: some View {
        Text("HANDMEDOWN").modifier(Taped(tape: .red, size: 16, lean: -1.2))
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

private struct LockScreenCamera: View {
    let session: LockedCameraCaptureSession
    @State private var model: CameraModel?
    /// Whether this phone has a hinge, once known. The camera is laid out differently on one that has.
    @State private var hingeKnown = false
    /// A picture of this camera's body kept from the last time it was up, shown at once so the wait for
    /// the real one is not spent looking at black. The real body takes its place when it is ready.
    @State private var still: UIImage?
    private func showHandedStill() {
        guard still == nil, model?.status == .starting,
              let id = model?.camera.id, Finds.shared.isCarried(id),
              let data = UserDefaults.standard.data(forKey: "body-\(id)"),
              let handed = UIImage(data: data) else { return }
        still = handed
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
                } else if still == nil {
                    LockedCameraPlaceholder().rotationEffect(.degrees(upright ? 90 : 0))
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
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            BodySceneCache.releaseMemory()
        }
        .task(id: hingeKnown ? model?.status : nil) {
            guard hingeKnown, still != nil, !Task.isCancelled else { return }
            switch model?.status {
            case nil, .starting: return
            case .ready: break
            case .permissionNeeded, .failed, .recording, .saving, .reviewing:
                // Camera Control can start a capture before the fade begins.
                still = nil
                return
            }
            // The session can be ready before the cover geometry mounts the camera.
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) { still = nil }
        }
        .task { await openCamera() }
        .task(id: model != nil) {
            // A phone with no hinge may never report one.
            guard model != nil else { return }
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, !hingeKnown else { return }
            Device.hasHinge = false
            hingeKnown = true
        }
    }

    /// Start from the cached bag if the phone takes too long to answer. The
    /// reader can only deliver data, never change a later session's defaults.
    @MainActor private func openCamera() async {
        guard model == nil else { return }
        let first = UserDefaults.standard.object(forKey: "camerasFound") == nil
        let (replies, sender) = AsyncStream<CaptureContext?>.makeStream()
        let reader = Task {
            let context = try? await OpenCameraIntent.appContext
            sender.yield(context)
            sender.finish()
        }
        let timeout = Task {
            let deadline = ContinuousClock.now + .seconds(2)
            try await Task.sleep(for: .milliseconds(first ? 350 : 100))
            sender.yield(nil)
            try await Task.sleep(until: deadline, clock: .continuous)
            sender.finish()
        }
        defer { reader.cancel(); timeout.cancel(); sender.finish() }
        for await reply in replies {
            guard !Task.isCancelled else { return }
            if let model {
                if let reply, model.acceptLateHandoff(reply) {
                    still = nil
                    showHandedStill()
                }
                return
            }
            if let reply { Finds.shared.install(reply) }
            else { Finds.shared.reload() }
            CameraDefaults.shared.reload()
            let library = PhotoLibrary(directory: session.sessionContentURL.appending(path: "Library"))
            model = CameraModel(camera: DeviceCamera(), library: library)
            showHandedStill()
        }
    }
}
