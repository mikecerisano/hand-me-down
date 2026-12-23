import AppIntents
import LockedCameraCapture
import SwiftUI

@main
struct SnapshotDrawerApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var phase
    @State private var services = Services()
    @State private var unlockCount = 0

    var body: some Scene {
        WindowGroup {
            RootView(library: services.library, cameraModel: services.model) {
                CameraScreen(model: services.model)
                    .background {
                        // An iPad is used every way up, and the camera must know which.
                        if Device.isPad { TurnReader { turn in Task { await services.camera.turned(to: turn) } } }
                    }
            } scrapbook: {
                #if DEBUG
                // `-canvas YES` draws the drawer at the open inner screen's size (951 x 669 points), scaled to
                // fit, so its layout can be checked in the simulator, which cannot be unfolded from a script.
                if UserDefaults.standard.bool(forKey: "canvas") {
                    GeometryReader { geometry in
                        let scale = min(geometry.size.width / 951, geometry.size.height / 669)
                        ScrapbookView(library: services.library, cameras: services.model, exports: services.exports)
                            .frame(width: 951, height: 669)
                            .scaleEffect(scale)
                            .frame(width: geometry.size.width, height: geometry.size.height)
                            .task { OrientationLock.set(OrientationLock.camera) }
                    }
                    .ignoresSafeArea()
                } else {
                    ScrapbookView(library: services.library, cameras: services.model, exports: services.exports)
                }
                #else
                ScrapbookView(library: services.library, cameras: services.model, exports: services.exports)
                #endif
            }
            .task {
                guard PhotoLibrary.scratchDirectory == nil else { return }
                await DrawerProtection.shared.observe(services.library)
            }
            .modifier(BagKeeping(library: services.library, model: services.model))
            .onReceive(NotificationCenter.default.publisher(for: .NSUbiquityIdentityDidChange)) { _ in
                guard PhotoLibrary.scratchDirectory == nil else { return }
                DrawerProtection.shared.identityChanged(services.library)
            }
            .onChange(of: phase, initial: true) { _, next in
                guard PhotoLibrary.scratchDirectory == nil else { return }
                DrawerProtection.shared.foreground(next == .active, library: services.library)
            }
            .task(id: phase) {
                guard phase == .active, PhotoLibrary.scratchDirectory == nil else { return }
                // Read before writing. A cold launch must not overwrite the last
                // selection made with Camera Control while the app was suspended.
                await services.handoff.activate(services.model) { try await OpenCameraIntent.appContext }
            }
            #if targetEnvironment(simulator) && DEBUG
            .task {
                guard UserDefaults.standard.bool(forKey:"inspectLab") else{return}
                do {try await WorkshopCheck.run(services.library)}
                catch {FileHandle.standardError.write(Data("AUDIT failed \(error)\n".utf8))}
            }
            #endif
            // A session can be listed while its originals are still protected. A fresh
            // subscription gets the outstanding folders again after the phone unlocks.
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)) { _ in
                unlockCount &+= 1
            }
            .onContinueUserActivity(NSUserActivityTypeLockedCameraCapture) { _ in
                // The cover can hand off to an already running app. The hinge
                // routes the drawer, and iOS owns the capture URLs. With no hinge
                // the drawer has to be asked for.
                SideWanted.shared.ask(for: .drawer)
                unlockCount &+= 1
            }
            // A trip to Settings to free space need not require a force quit.
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
                Task { await services.library.recoverMovies() }
            }
            .task(id: phase == .active ? unlockCount : nil) {
                // Re-entering during the protected-data grace period doesn't
                // necessarily produce another unlock notification.
                guard phase == .active, PhotoLibrary.scratchDirectory == nil else { return }
                try? await services.library.finishPendingSaves()
                await LockScreenShots.collect(into: services.library)
            }
            // The drawer's prints are read back in while the camera is in hand, so they are there when it opens.
            .task {
                if let records = try? await services.library.checkedRecords() { await PrintCache.warm(records) }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                PrintCache.releaseMemory()
                BodySceneCache.releaseMemory()
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in handOverCamera() }
        }
    }

    private func handOverCamera() {
        guard PhotoLibrary.scratchDirectory == nil else { return }
        services.handoff.resign(services.model)
    }
}

/// Backs up the bag when a camera is built, thrown away, tuned or put away, or the date switch is moved,
/// and fills it again after a restore.
private struct BagKeeping: ViewModifier {
    let library: PhotoLibrary
    let model: CameraModel

    func body(content: Content) -> some View {
        content
            .onChange(of: model.finds.handmade.map(\.id)) {
                guard PhotoLibrary.scratchDirectory == nil else { return }
                DrawerProtection.shared.camerasChanged(library)
            }
            .onChange(of: CameraDefaults.shared.settings) { DrawerProtection.shared.setupChanged(library) }
            .onChange(of: model.finds.shelved) { DrawerProtection.shared.setupChanged(library) }
            .onChange(of: model.finds.order) { DrawerProtection.shared.setupChanged(library) }
            .onChange(of: model.dateStampOn) { DrawerProtection.shared.setupChanged(library) }
            .onChange(of: DrawerProtection.shared.bagArrivals) {
                model.recallDateStamp()
                Task {
                    guard let designs = try? await WorkshopShelf.shared.carriedDesigns() else { return }
                    model.installHandmade(designs)
                }
            }
    }
}

/// Watches which way up the screen is.
struct TurnReader: UIViewControllerRepresentable {
    var onTurn: (ScreenTurn) -> Void

    func makeUIViewController(context: Context) -> Controller { Controller(onTurn: onTurn) }
    func updateUIViewController(_ controller: Controller, context: Context) {}

    final class Controller: UIViewController {
        private let onTurn: (ScreenTurn) -> Void
        private var last: ScreenTurn?

        init(onTurn: @escaping (ScreenTurn) -> Void) {
            self.onTurn = onTurn
            super.init(nibName: nil, bundle: nil)
            view.isUserInteractionEnabled = false
        }
        required init?(coder: NSCoder) { fatalError() }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            report()
        }
        override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
            super.viewWillTransition(to: size, with: coordinator)
            coordinator.animate(alongsideTransition: nil) { [weak self] _ in self?.report() }
        }
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            report()
        }

        private func report() {
            guard let scene = view.window?.windowScene else { return }
            let turn: ScreenTurn = switch scene.effectiveGeometry.interfaceOrientation {
            case .portrait: .portrait
            case .portraitUpsideDown: .upsideDown
            case .landscapeLeft: .landscapeLeft
            default: .landscapeRight
            }
            guard turn != last else { return }
            last = turn
            onTurn(turn)
        }
    }
}

/// A failed or interrupted read is different from a successful read of an
/// empty context. Never replace an unread Lock Screen pick on resign.
@MainActor final class CameraReturn {
    private let handoff: CaptureHandoff
    private var readCompleted = false
    private var generation = 0

    init(handoff: CaptureHandoff = .shared) { self.handoff = handoff }

    func activate(_ model: CameraModel, read: () async throws -> CaptureContext?) async {
        generation &+= 1
        let attempt = generation
        readCompleted = false
        let start = model.interaction
        do {
            let context = try await read()
            guard !Task.isCancelled, attempt == generation else { return }
            if let context { model.restoreLockedPick(context, ifUnchangedSince: start) }
            readCompleted = true
            handoff.submit(model.finds.handoff())
        } catch {
            // Retry on the next activation. Explicit camera picks still publish immediately.
        }
    }

    func resign(_ model: CameraModel) {
        generation &+= 1
        guard readCompleted else { return }
        readCompleted = false
        handoff.submit(model.finds.handoff())
    }
}

/// The long-lived pieces of the app.
@MainActor final class Services {
    let exports = DrawerExports()
    let library: PhotoLibrary
    let model: CameraModel
    let handoff = CameraReturn()
    let camera: any CameraCapturing

    init() {
        library = PhotoLibrary.scratchDirectory.map { PhotoLibrary(directory: $0) } ?? PhotoLibrary.shared()
        camera = Self.makeCamera()
        model = CameraModel(camera: camera, library: library)
        guard PhotoLibrary.scratchDirectory == nil else { return }
        let library = library
        Task {
            // Cameras are given credit for pictures nothing counted, such as those taken before wear was.
            guard let records = try? await library.checkedRecords() else { return }
            Wear.catchUp(taken: Wear.taken(in: records))
        }
    }

    private static func makeCamera() -> any CameraCapturing {
        #if DEBUG
        #if targetEnvironment(simulator) && DEBUG
        return DemoCamera()
        #else
        if ProcessInfo.processInfo.arguments.contains("-fakeCamera") { return DemoCamera() }
        #endif
        #endif
        return DeviceCamera()
    }
}
