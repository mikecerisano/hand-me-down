import UIKit

/// Which ways the screen may turn. The camera is fixed in one landscape; the scrapbook is free.
@MainActor enum OrientationLock {
    /// The landscape that puts Camera Control at the top right when held like a camera.
    static let camera: UIInterfaceOrientationMask = .landscapeRight
    static var free: UIInterfaceOrientationMask { free(pad: Device.isPad, hinge: Device.hasHinge) }
    /// An open Duo has no top or bottom, so its drawer stands upright either way.
    nonisolated static func free(pad: Bool, hinge: Bool) -> UIInterfaceOrientationMask { pad || hinge ? .all : .allButUpsideDown }

    private(set) static var mask: UIInterfaceOrientationMask = .allButUpsideDown

    /// The app's windows. The camera on the lock screen has none of its own to ask for.
    static var scenes: [UIWindowScene] {
        #if LOCKSCREEN
        []
        #else
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        #endif
    }

    static func openSettings() {
        #if !LOCKSCREEN
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
        #endif
    }

    static func set(_ newMask: UIInterfaceOrientationMask) {
        mask = newMask
        for scene in scenes {
            // UIKit can report a timeout off the main thread. No callback is needed.
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: newMask))
            scene.keyWindow?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        OrientationLock.mask
    }
}
