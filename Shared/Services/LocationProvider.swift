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

    private var continuations: [CheckedContinuation<CLLocation?, Never>] = []
    private var timeoutWorkItem: DispatchWorkItem?
    private var lastGoodFixDate: Date?
    private var lastGoodFixAccuracy: Double?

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

        // Reuse fresh fix (< 25s old and reasonable accuracy <= 100m)
        if let recent = manager.location,
           abs(recent.timestamp.timeIntervalSinceNow) < 25,
           recent.horizontalAccuracy >= 0,
           recent.horizontalAccuracy <= 100 {
            let pt = GeoPoint(latitude: recent.coordinate.latitude, longitude: recent.coordinate.longitude)
            lastGoodFixDate = Date()
            lastGoodFixAccuracy = recent.horizontalAccuracy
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
            let shouldStartRequest = self.continuations.isEmpty
            self.continuations.append(cont)
            if shouldStartRequest {
                let timeout = DispatchWorkItem { [weak self] in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        self.manager.stopUpdatingLocation()
                        let fallback = (self.manager.location?.horizontalAccuracy ?? -1) >= 0 ? self.manager.location : nil
                        self.finish(with: fallback)
                    }
                }
                self.timeoutWorkItem = timeout
                DispatchQueue.main.asyncAfter(deadline: .now() + timeoutSeconds, execute: timeout)
                self.manager.requestLocation()
            }
        }

        let latency = Int(Date().timeIntervalSince(start) * 1000)
        if let loc = liveLocation, loc.horizontalAccuracy >= 0 {
            // Indoor GPS drift guard: if accuracy is very poor (> 120m) and we have a fresher, more accurate cached fix (< 10 min old),
            // keep the cached coordinate to prevent walk-time and "missed bus" flickering.
            if loc.horizontalAccuracy > 120,
               let cached = AppGroupStore.shared.loadLastLocation(),
               let goodDate = lastGoodFixDate,
               Date().timeIntervalSince(goodDate) < 600,
               (lastGoodFixAccuracy ?? 999) < loc.horizontalAccuracy {
                await DebugLogger.shared.recordLocation(
                    point: cached,
                    accuracyMeters: loc.horizontalAccuracy,
                    latencyMs: latency,
                    usedCachedFallback: true
                )
                return LocationFetchResult(
                    point: cached,
                    accuracyMeters: loc.horizontalAccuracy,
                    usedCachedFallback: true,
                    latencyMs: latency
                )
            }

            let pt = GeoPoint(latitude: loc.coordinate.latitude, longitude: loc.coordinate.longitude)
            if loc.horizontalAccuracy <= 120 {
                lastGoodFixDate = Date()
                lastGoodFixAccuracy = loc.horizontalAccuracy
                AppGroupStore.shared.saveLastLocation(pt)
            } else if AppGroupStore.shared.loadLastLocation() == nil {
                AppGroupStore.shared.saveLastLocation(pt)
            }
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
        let pending = continuations
        continuations.removeAll()
        for cont in pending {
            cont.resume(returning: location)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let best = locations
            .filter { $0.horizontalAccuracy >= 0 }
            .min(by: { $0.horizontalAccuracy < $1.horizontalAccuracy })
        Task { @MainActor in
            self.finish(with: best)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            self.finish(with: nil)
        }
    }
}
