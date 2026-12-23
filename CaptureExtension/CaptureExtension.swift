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
    @Environment(\.scenePhase) private var phase
    @State private var drawer = LockScreenDrawer()
    @State private var opening = false

    /// A Duo's is said in full once it is open. Anything else has a label beside the camera, as in the app.
    private var offersDrawer: Bool {
        hingeKnown && drawer.isOffered(hasHinge: Device.hasHinge, saved: model?.frameCount ?? 0)
    }

    /// Room for that label at the ends of the camera. An iPad never has a hinge, so it need not wait to know.
    private var ends: CGFloat { Device.isPad || (hingeKnown && !Device.hasHinge) ? 108 : 0 }

    private var canOpen: Bool {
        guard offersDrawer, phase == .active, !opening, let model else { return false }
        return !model.captureInProgress
    }

    @MainActor private func openDrawer() {
        guard canOpen else { return }
        _ = drawer.consumeRequest()
        opening = true
        Task {
            defer { opening = false }
            do {
                let request = NSUserActivity(activityType: NSUserActivityTypeLockedCameraCapture)
                try await session.openApplication(for: request)
            } catch {
                // The phone can stay locked. Keep the camera and manual retry available.
            }
        }
    }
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
            let layout = LockedCameraLayout(in: geometry.size, ends: ends)
            let upright = layout.upright
            ZStack {
                Color.black
                if let model, hingeKnown {
                    CameraScreen(model: model)
                        .frame(width: layout.size.width, height: layout.size.height)
                        .overlay(alignment: .top) {
                            if Bundle.main.bundleIdentifier?.hasSuffix(".workshop.capture") == true {
                                Text("HMD WORKSHOP").font(.caption2.bold()).foregroundStyle(.white)
                                    .padding(5).background(.black.opacity(0.8), in: Capsule())
                                    .padding(.top, 4).allowsHitTesting(false)
                            }
                        }
                        .clipped()
                        .rotationEffect(.degrees(upright ? 90 : 0))
                } else if still == nil {
                    LockedCameraPlaceholder().rotationEffect(.degrees(upright ? 90 : 0))
                }
                if let still {
                    let long = max(geometry.size.width, geometry.size.height) - ends * 2, short = min(geometry.size.width, geometry.size.height)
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
        .overlay(alignment: .top) {
            if offersDrawer, drawer.inside, let model {
                Button(model.captureInProgress ? "Finish capture to unlock" : "Unlock for drawer") {
                    openDrawer()
                }
                .buttonStyle(LabelTape(tape: .red, size: 14, minimumHitHeight: 44))
                .disabled(!canOpen)
                .padding(.top, 6)
            }
        }
        .overlay {
            if offersDrawer, !drawer.inside {
                GeometryReader { box in
                    // It turns with the camera. The end by the top of the phone is the camera's left, away from the shutter.
                    let upright = box.size.height > box.size.width
                    Button("DRAWER ›") { openDrawer() }
                        .buttonStyle(LabelTape(tape: .red, size: 12, lean: -0.8, minimumHitHeight: 44))
                        .fixedSize()
                        .dynamicTypeSize(...DynamicTypeSize.large)
                        .accessibilityLabel("Unlock for drawer")
                        .disabled(!canOpen)
                        .rotationEffect(.degrees(upright ? 90 : 0))
                        .frame(width: upright ? 44 : 84, height: upright ? 84 : 44)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: upright ? .top : .leading)
                }
            }
        }
        // Changing screens can coincide with a hardware shutter release.
        // Wait for the file write or movie finalization before leaving.
        .task(id: drawer.pending && canOpen) {
            guard drawer.pending, canOpen else { return }
            do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
            guard !Task.isCancelled, drawer.pending else { return }
            openDrawer()
        }
        .background {
            if #available(iOS 27.1, *) {
                HingeReader { reading in
                    drawer.observe(reading)
                    if reading != .absent || !hingeKnown { Device.hasHinge = reading != .absent }
                    hingeKnown = true
                    model?.hinged(Device.hasHinge)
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
            model?.hinged(false)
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
            model = CameraModel(camera: DeviceCamera(), library: library, lockedCapture: true)
            if hingeKnown { model?.hinged(Device.hasHinge) }
            showHandedStill()
        }
    }
}
