import Foundation
import CoreLocation

struct LocationFetchResult {
    let point: GeoPoint?
    let accuracyMeters: Double?
    let usedCachedFallback: Bool
    let latencyMs: Int
}

/// MainActor-isolated CoreLocation wrapper so CLLocationManager is always created
/// on the main RunLoop (preventing silent delegate timeouts in WidgetKit).
@MainActor
final class LocationProvider: NSObject, CLLocationManagerDelegate {
    private lazy var manager: CLLocationManager = {
        let m = CLLocationManager()
        m.delegate = self
        m.desiredAccuracy = kCLLocationAccuracyHundredMeters
        return m
    }()

    private var continuation: CheckedContinuation<CLLocation?, Never>?
    private var timeoutWorkItem: DispatchWorkItem?

    var authorizationStatus: CLAuthorizationStatus {
        manager.authorizationStatus
    }

    func requestPermissionIfNeeded() {
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        }
    }

    func fetchCurrentLocation(timeoutSeconds: TimeInterval = 4.0) async -> LocationFetchResult {
        let start = Date()
        let status = manager.authorizationStatus

        guard status == .authorizedWhenInUse || status == .authorizedAlways else {
            let cached = AppGroupStore.shared.loadLastLocation()
            let latency = Int(Date().timeIntervalSince(start) * 1000)
            await DebugLogger.shared.recordLocation(
                point: cached,
                accuracyMeters: nil,
                latencyMs: latency,
                usedCachedFallback: cached != nil
            )
            return LocationFetchResult(
                point: cached,
                accuracyMeters: nil,
                usedCachedFallback: cached != nil,
                latencyMs: latency
            )
        }

        // Reuse fresh fix (< 25s old and reasonable accuracy)
        if let recent = manager.location,
           abs(recent.timestamp.timeIntervalSinceNow) < 25,
           recent.horizontalAccuracy >= 0,
           recent.horizontalAccuracy <= 150 {
            let pt = GeoPoint(latitude: recent.coordinate.latitude, longitude: recent.coordinate.longitude)
            AppGroupStore.shared.saveLastLocation(pt)
            let latency = Int(Date().timeIntervalSince(start) * 1000)
            await DebugLogger.shared.recordLocation(
                point: pt,
                accuracyMeters: recent.horizontalAccuracy,
                latencyMs: latency,
                usedCachedFallback: false
            )
            return LocationFetchResult(
                point: pt,
                accuracyMeters: recent.horizontalAccuracy,
                usedCachedFallback: false,
                latencyMs: latency
            )
        }

        let liveLocation: CLLocation? = await withCheckedContinuation { cont in
            self.continuation = cont
            let timeout = DispatchWorkItem { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.manager.stopUpdatingLocation()
                    self.finish(with: self.manager.location)
                }
            }
            self.timeoutWorkItem = timeout
            DispatchQueue.main.asyncAfter(deadline: .now() + timeoutSeconds, execute: timeout)
            self.manager.requestLocation()
        }

        let latency = Int(Date().timeIntervalSince(start) * 1000)
        if let loc = liveLocation {
            let pt = GeoPoint(latitude: loc.coordinate.latitude, longitude: loc.coordinate.longitude)
            AppGroupStore.shared.saveLastLocation(pt)
            await DebugLogger.shared.recordLocation(
                point: pt,
                accuracyMeters: loc.horizontalAccuracy,
                latencyMs: latency,
                usedCachedFallback: false
            )
            return LocationFetchResult(
                point: pt,
                accuracyMeters: loc.horizontalAccuracy,
                usedCachedFallback: false,
                latencyMs: latency
            )
        } else {
            let cached = AppGroupStore.shared.loadLastLocation()
            await DebugLogger.shared.recordLocation(
                point: cached,
                accuracyMeters: nil,
                latencyMs: latency,
                usedCachedFallback: cached != nil
            )
            return LocationFetchResult(
                point: cached,
                accuracyMeters: nil,
                usedCachedFallback: cached != nil,
                latencyMs: latency
            )
        }
    }

    private func finish(with location: CLLocation?) {
        timeoutWorkItem?.cancel()
        timeoutWorkItem = nil
        if let cont = continuation {
            continuation = nil
            cont.resume(returning: location)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let latest = locations.last
        Task { @MainActor in
            self.finish(with: latest)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            self.finish(with: nil)
        }
    }
}
