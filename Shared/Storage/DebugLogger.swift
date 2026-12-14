import Foundation

actor DebugLogger {
    static let shared = DebugLogger()

    private let store = AppGroupStore.shared

    func recordLocation(
        point: GeoPoint?,
        accuracyMeters: Double?,
        latencyMs: Int,
        usedCachedFallback: Bool
    ) {
        var diag = store.loadDiagnostics()
        if let point {
            diag.lastLatitude = point.latitude
            diag.lastLongitude = point.longitude
        }
        diag.lastAccuracyMeters = accuracyMeters
        diag.lastLocationLatencyMs = latencyMs
        diag.lastLocationTimestamp = Date()
        diag.usedCachedFallback = usedCachedFallback
        store.saveDiagnostics(diag)
    }

    func recordAPICall(_ entry: APICallLogEntry) {
        var diag = store.loadDiagnostics()
        diag.recentAPICalls.insert(entry, at: 0)
        if diag.recentAPICalls.count > 10 {
            diag.recentAPICalls = Array(diag.recentAPICalls.prefix(10))
        }
        store.saveDiagnostics(diag)
    }

    func recordIndexStats(stopCount: Int, routeCount: Int, version: String) {
        var diag = store.loadDiagnostics()
        diag.sqliteStopCount = stopCount
        diag.sqliteRouteCount = routeCount
        diag.indexVersion = version
        store.saveDiagnostics(diag)
    }

    func currentSnapshot() -> DiagnosticsSnapshot {
        store.loadDiagnostics()
    }
}
