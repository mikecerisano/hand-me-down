import SwiftUI

@main
struct SnapshotDrawerApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var services = Services()

    var body: some Scene {
        WindowGroup {
            RootView {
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
                        ScrapbookView(library: services.library, cameras: services.model)
                            .frame(width: 951, height: 669)
                            .scaleEffect(scale)
                            .frame(width: geometry.size.width, height: geometry.size.height)
                            .task { OrientationLock.set(OrientationLock.camera) }
                    }
                    .ignoresSafeArea()
                } else {
                    ScrapbookView(library: services.library, cameras: services.model)
                }
                #else
                ScrapbookView(library: services.library, cameras: services.model)
                #endif
            }
            .task { CaptureContext.handOver(still: BodyStills.small(UserDefaults.standard.string(forKey: "camera"))) }
            // The drawer's prints are read back in while the camera is in hand, so they are there when it opens.
            .task {
                if let records = try? await services.library.checkedRecords() { await PrintCache.warm(records) }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in CaptureContext.handOver(still: BodyStills.small(UserDefaults.standard.string(forKey: "camera"))) }
        }
    }
}

/// Watches which way up the screen is.
private struct TurnReader: UIViewControllerRepresentable {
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

/// The long-lived pieces of the app.
@MainActor final class Services {
    let library: PhotoLibrary
    let model: CameraModel
    let camera: any CameraCapturing

    init() {
        #if DEBUG
        let temporary = FileManager.default.temporaryDirectory
        // `-library <name>` gives a run its own empty library, so automated runs do not see each other's photos.
        if let name = UserDefaults.standard.string(forKey: "library") {
            library = PhotoLibrary(directory: temporary.appending(path: "Library-\(name)"))
        } else {
            library = PhotoLibrary.shared()
        }
        #else
        library = PhotoLibrary.shared()
        #endif
        camera = Self.makeCamera()
        model = CameraModel(camera: camera, library: library)
        // Anything taken from the lock screen comes into the drawer.
        let library = library
        Task {
            // Cameras are given credit for the pictures they took before wear was counted.
            guard let records = try? await library.checkedRecords() else { return }
            let taken = Dictionary(grouping: records.filter { !$0.isVideo }, by: \.cameraID).mapValues(\.count)
            Wear.catchUp(taken: taken)
        }
        Task.detached { await LockScreenShots.collect(into: library) }
    }

    private static func makeCamera() -> any CameraCapturing {
        #if DEBUG
        #if targetEnvironment(simulator)
        return DemoCamera()
        #else
        if ProcessInfo.processInfo.arguments.contains("-fakeCamera") { return DemoCamera() }
        #endif
        #endif
        return DeviceCamera()
    }
}
