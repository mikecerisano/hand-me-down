#if !LOCKSCREEN
import CoreLocation

/// Keeps the latest location while the camera is in hand. A picture never waits for a fix.
@MainActor final class PrintLocation: NSObject, @preconcurrency CLLocationManagerDelegate {
    static let shared = PrintLocation()
    private let manager = CLLocationManager()
    private var active = false
    private override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }
    var coordinate: (Double, Double)? {
        guard active, let location = manager.location, location.horizontalAccuracy >= 0,
              abs(location.timestamp.timeIntervalSinceNow) < 300 else { return nil }
        return (location.coordinate.latitude, location.coordinate.longitude)
    }
    func request() {
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
    }
    func start() { active = true; manager.startUpdatingLocation() }
    func stop() { active = false; manager.stopUpdatingLocation() }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if active && (manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways) {
            manager.startUpdatingLocation()
        }
    }
}
#endif
