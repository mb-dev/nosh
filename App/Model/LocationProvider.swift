import CoreLocation
import NoshCore
import Observation

@MainActor @Observable
final class LocationProvider: NSObject, CLLocationManagerDelegate {
    private(set) var current: Coordinate?
    private(set) var isDenied = false
    private let manager = CLLocationManager()

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    func start() {
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() } else { update() }
    }

    private func update() {
        isDenied = [.denied, .restricted].contains(manager.authorizationStatus)
        if !isDenied, manager.authorizationStatus != .notDetermined { manager.requestLocation() }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated { update() }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let coordinate = locations.last?.coordinate else { return }
        MainActor.assumeIsolated { current = Coordinate(latitude: coordinate.latitude, longitude: coordinate.longitude) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {}
}
