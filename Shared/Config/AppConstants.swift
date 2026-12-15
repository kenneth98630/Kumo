import Foundation

enum AppConstants {
    /// Update this to match your signing team/Sideloadly App Group if needed.
    static let appGroupID = "group.com.transitapp.homeradar"
    static let mainBundleID = "com.transitapp.homeradar"
    static let widgetKind = "HomeRadarWidget"

    /// Unified daily-updated HK bus static index (direct HTTPS, avoids ATS-blocked http:// redirect)
    static let hkBusIndexURL = URL(string: "https://data.hkbus.app/routeFareList.min.json")!
    static let hkBusIndexFallbackURL = URL(string: "https://raw.githubusercontent.com/hkbus/hk-bus-crawling/gh-pages/routeFareList.min.json")!

    /// Official DATA.GOV.HK real-time ETA endpoints (free, no API key)
    static let kmbETABaseURL = "https://data.etabus.gov.hk/v1/transport/kmb/eta"
    static let kmbStopETABaseURL = "https://data.etabus.gov.hk/v1/transport/kmb/stop-eta"
    static let ctbETABaseURL = "https://rt.data.gov.hk/v2/transport/citybus/eta/CTB"

    /// Default walking assumptions
    static let defaultWalkRadiusMeters: Double = 500
    static let minWalkRadiusMeters: Double = 300
    static let maxWalkRadiusMeters: Double = 800
    static let walkingSpeedMetersPerMinute: Double = 75.0 // ~4.5 km/h
    static let detourMultiplier: Double = 1.3             // urban street detour factor
}
