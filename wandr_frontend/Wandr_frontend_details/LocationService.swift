import CoreLocation
import Foundation

@MainActor final class LocationService: NSObject, ObservableObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var pending: CheckedContinuation<LocationFix, Error>?
    private var timeout: Task<Void, Never>?
    @Published private(set) var requesting = false

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
    }

    func locate() async throws -> LocationFix {
        guard pending == nil else { throw TravelError.message("Location is already being requested.") }
        return try await withCheckedThrowingContinuation { continuation in
            pending = continuation
            requesting = true
            switch manager.authorizationStatus {
            case .notDetermined: manager.requestWhenInUseAuthorization()
            case .authorizedAlways, .authorizedWhenInUse: requestFix()
            default: finish(.failure(TravelError.message("Allow location for Wandr in Settings to center the map on you.")))
            }
        }
    }

    private func requestFix() {
        manager.requestLocation()
        timeout?.cancel()
        timeout = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            guard !Task.isCancelled else { return }
            self?.finish(.failure(TravelError.message("Location took too long. Try again or log a past visit.")))
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor [weak self] in self?.authorizationChanged() }
    }

    private func authorizationChanged() {
        guard pending != nil else { return }
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse: requestFix()
        case .denied, .restricted: finish(.failure(TravelError.message("Location access is off. Enable it in Settings to center the map on you.")))
        default: break
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        Task { @MainActor [weak self] in self?.received(locations) }
    }

    private func received(_ locations: [CLLocation]) {
        guard let location = locations.last, location.horizontalAccuracy >= 0,
              location.horizontalAccuracy <= 100, abs(location.timestamp.timeIntervalSinceNow) <= 120 else {
            finish(.failure(TravelError.message("Couldn’t find your position on the map. You can keep browsing or try again.")))
            return
        }
        finish(.success(LocationFix(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude,
                                    accuracy: location.horizontalAccuracy, timestamp: location.timestamp.timeIntervalSince1970)))
    }
    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor [weak self] in
            self?.finish(.failure(TravelError.message("Couldn’t find your position on the map. You can keep browsing or try again.")))
        }
    }
    private func finish(_ result: Result<LocationFix, Error>) {
        let continuation = pending
        pending = nil; requesting = false
        timeout?.cancel(); timeout = nil
        continuation?.resume(with: result)
    }
}
