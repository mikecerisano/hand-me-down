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
    nonisolated static func permitsLocation(_ status: CLAuthorizationStatus) -> Bool {
        status == .authorizedWhenInUse || status == .authorizedAlways
    }

    var authorized: Bool { Self.permitsLocation(manager.authorizationStatus) }

    var coordinate: (Double, Double)? {
        guard active, authorized, let location = manager.location, location.horizontalAccuracy >= 0,
              CLLocationCoordinate2DIsValid(location.coordinate),
              abs(location.timestamp.timeIntervalSinceNow) < 300 else { return nil }
        return (location.coordinate.latitude, location.coordinate.longitude)
    }
    var answered: Bool { manager.authorizationStatus != .notDetermined }
    func request() {
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
    }
    func start() {
        active = true
        if authorized { manager.startUpdatingLocation() }
    }
    func stop() { active = false; manager.stopUpdatingLocation() }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if active && authorized { manager.startUpdatingLocation() }
        else { manager.stopUpdatingLocation() }
    }
}
#endif
