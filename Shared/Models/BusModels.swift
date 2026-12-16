import Foundation
import CoreLocation

enum BusOperator: String, Codable, CaseIterable, Hashable {
    case kmb
    case ctb

    var shortBadge: String {
        switch self {
        case .kmb: return "九"
        case .ctb: return "城"
        }
    }

    var displayName: String {
        switch self {
        case .kmb: return "九巴"
        case .ctb: return "城巴"
        }
    }
}

enum RouteOperatorKind: String, Codable, Hashable {
    case kmb
    case ctb
    case joint
}

struct GeoPoint: Codable, Equatable, Hashable {
    var latitude: Double
    var longitude: Double

    var clCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    func distanceMeters(to other: GeoPoint) -> Double {
        let a = CLLocation(latitude: latitude, longitude: longitude)
        let b = CLLocation(latitude: other.latitude, longitude: other.longitude)
        return a.distance(from: b)
    }
}

struct SavedDestination: Codable, Identifiable, Equatable {
    var id: UUID
    var name: String
    var icon: String // SF Symbol name e.g. "house.fill", "graduationcap.fill", "briefcase.fill"
    var coordinate: GeoPoint
    var addressNote: String
    var isHome: Bool

    var lockScreenEmoji: String {
        switch icon {
        case "house.fill": return "🏠"
        case "graduationcap.fill": return "🎓"
        case "briefcase.fill", "building.2.fill": return "💼"
        case "star.fill": return "⭐"
        default: return "📍"
        }
    }

    init(
        id: UUID = UUID(),
        name: String,
        icon: String = "house.fill",
        coordinate: GeoPoint,
        addressNote: String = "",
        isHome: Bool = true
    ) {
        self.id = id
        self.name = name
        self.icon = icon
        self.coordinate = coordinate
        self.addressNote = addressNote
        self.isHome = isHome
    }
}

struct PinnedTransferLeg: Codable, Equatable {
    var routeKey: String
    var routeNo: String
    var operators: [BusOperator]
    var boundKMB: String?
    var boundCTB: String?
    var serviceType: String
    var boardingStopID: String
    var kmbBoardingStopID: String?
    var ctbBoardingStopID: String?
    var boardingStopName: String
    var boardingLat: Double
    var boardingLng: Double
    var alightingStopID: String?
    var alightingStopName: String?
    var alightingLat: Double?
    var alightingLng: Double?

    var operatorKind: RouteOperatorKind {
        if operators.contains(.kmb) && operators.contains(.ctb) {
            return .joint
        } else if operators.contains(.ctb) {
            return .ctb
        } else {
            return .kmb
        }
    }

    var boardingPoint: GeoPoint {
        GeoPoint(latitude: boardingLat, longitude: boardingLng)
    }

    var alightingPoint: GeoPoint? {
        guard let alightingLat, let alightingLng else { return nil }
        return GeoPoint(latitude: alightingLat, longitude: alightingLng)
    }
}

struct PinnedRoute: Codable, Identifiable, Equatable {
    var id: UUID
    var destinationID: UUID? // nil = applies to all destinations
    var routeKey: String
    var routeNo: String
    var operators: [BusOperator]
    var boundKMB: String?
    var boundCTB: String?
    var serviceType: String
    var boardingStopID: String
    var kmbBoardingStopID: String?
    var ctbBoardingStopID: String?
    var boardingStopName: String
    var boardingLat: Double
    var boardingLng: Double
    var boardingStopSeq: Int?
    var alightingStopID: String?
    var alightingStopName: String?
    var alightingStopSeq: Int?
    var alightingLat: Double?
    var alightingLng: Double?
    var transferLeg: PinnedTransferLeg?
    var alwaysPin: Bool

    var operatorKind: RouteOperatorKind {
        if operators.contains(.kmb) && operators.contains(.ctb) {
            return .joint
        } else if operators.contains(.ctb) {
            return .ctb
        } else {
            return .kmb
        }
    }

    var boardingPoint: GeoPoint {
        GeoPoint(latitude: boardingLat, longitude: boardingLng)
    }

    var alightingPoint: GeoPoint? {
        guard let alightingLat, let alightingLng else { return nil }
        return GeoPoint(latitude: alightingLat, longitude: alightingLng)
    }

    init(
        id: UUID = UUID(),
        destinationID: UUID? = nil,
        routeKey: String,
        routeNo: String,
        operators: [BusOperator],
        boundKMB: String? = nil,
        boundCTB: String? = nil,
        serviceType: String = "1",
        boardingStopID: String,
        kmbBoardingStopID: String? = nil,
        ctbBoardingStopID: String? = nil,
        boardingStopName: String,
        boardingLat: Double,
        boardingLng: Double,
        boardingStopSeq: Int? = nil,
        alightingStopID: String? = nil,
        alightingStopName: String? = nil,
        alightingStopSeq: Int? = nil,
        alightingLat: Double? = nil,
        alightingLng: Double? = nil,
        transferLeg: PinnedTransferLeg? = nil,
        alwaysPin: Bool = false
    ) {
        self.id = id
        self.destinationID = destinationID
        self.routeKey = routeKey
        self.routeNo = routeNo
        self.operators = operators
        self.boundKMB = boundKMB
        self.boundCTB = boundCTB
        self.serviceType = serviceType
        self.boardingStopID = boardingStopID
        self.kmbBoardingStopID = kmbBoardingStopID
        self.ctbBoardingStopID = ctbBoardingStopID
        self.boardingStopName = boardingStopName
        self.boardingLat = boardingLat
        self.boardingLng = boardingLng
        self.boardingStopSeq = boardingStopSeq
        self.alightingStopID = alightingStopID
        self.alightingStopName = alightingStopName
        self.alightingStopSeq = alightingStopSeq
        self.alightingLat = alightingLat
        self.alightingLng = alightingLng
        self.transferLeg = transferLeg
        self.alwaysPin = alwaysPin
    }
}

enum RouteSortMode: String, Codable, CaseIterable, Identifiable {
    case fastest
    case cheapest

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .fastest: return "最快到達"
        case .cheapest: return "價格優先"
        }
    }

    var shortLabel: String {
        switch self {
        case .fastest: return "最快"
        case .cheapest: return "平價"
        }
    }

    var descriptionText: String {
        switch self {
        case .fastest: return "綜合步行、等車與車程時間，推薦最快到達路線"
        case .cheapest: return "優先顯示 25 分鐘內可趕上的最平價路線（價差 ≤ $0.5 時以較快者優先）"
        }
    }
}

enum BusRouteFilter {
    private static let racecourseRoutes: Set<String> = [
        "848", "868", "869", "872", "872X", "887", "888", "889", "891", "893"
    ]
    private static let specialLeisureRoutes: Set<String> = [
        "R8", "R33", "R42"
    ]

    /// True for sightseeing open-top (`H` prefix), racecourse (`8xx`), and Disneyland (`R8`) routes
    /// that should never pollute daily commuter recommendations.
    static func isNonCommuterRoute(_ routeNo: String) -> Bool {
        let up = routeNo.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if up.isEmpty { return false }
        if racecourseRoutes.contains(up) || specialLeisureRoutes.contains(up) {
            return true
        }
        // Sightseeing H-series (H1, H2, H2K, H3, H4, etc.): starts with "H" followed by a digit
        if up.hasPrefix("H"), up.count >= 2 {
            let second = up[up.index(after: up.startIndex)]
            if second.isNumber { return true }
        }
        return false
    }

    /// True for Airport Express (`A` + digit) or Overnight Airport (`NA` + digit) routes (e.g. A33X, A21, NA33).
    static func isAirportRoute(_ routeNo: String) -> Bool {
        let up = routeNo.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if up.hasPrefix("NA"), up.count >= 3 {
            let third = up[up.index(up.startIndex, offsetBy: 2)]
            return third.isNumber
        }
        if up.hasPrefix("A"), up.count >= 2 {
            let second = up[up.index(after: up.startIndex)]
            return second.isNumber
        }
        return false
    }

    /// True when a coordinate lies inside the HKIA / Tung Chung / HZMB Port zone.
    static func isInAirportZone(_ point: GeoPoint) -> Bool {
        (22.27...22.33).contains(point.latitude) && (113.88...113.97).contains(point.longitude)
    }

    /// Google-Maps-aligned local ride-time estimator (zero extra API calls).
    static func estimatedRideMinutes(from boarding: GeoPoint, to alighting: GeoPoint, stopCount: Int) -> Double {
        let rideKm = (boarding.distanceMeters(to: alighting) * 1.25) / 1000.0
        let stops = max(1, stopCount)
        return max(3.0, rideKm * 1.6 + Double(stops) * 0.9)
    }
}

enum BusFareFormatter {
    /// Formats a valid positive fare cleanly (`$6.8`, `$27`, or `~$18.5` for estimated transfer fares).
    /// Returns `nil` when fare is `nil` or `<= 0`.
    static func format(_ fare: Double?, isEstimated: Bool = false) -> String? {
        guard let fare, fare.isFinite, fare > 0 else { return nil }
        let prefix = isEstimated ? "~$" : "$"
        if abs(fare - round(fare)) < 0.005 {
            return String(format: "%@%.0f", prefix, round(fare))
        }
        return String(format: "%@%.1f", prefix, fare)
    }
}

enum SortStrategy: String, Codable, CaseIterable, Identifiable {
    case fastestHome
    case soonestBus

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .fastestHome: return "最快到家（步行+等車+車程）"
        case .soonestBus: return "最快來車（最近可趕上班次）"
        }
    }
}

enum WalkingPace: String, Codable, CaseIterable, Identifiable {
    case slow
    case normal
    case fast

    var id: String { rawValue }

    var metersPerMinute: Double {
        switch self {
        case .slow: return 65.0
        case .normal: return 75.0
        case .fast: return 90.0
        }
    }

    var displayName: String {
        switch self {
        case .slow: return "慢走"
        case .normal: return "正常"
        case .fast: return "快步"
        }
    }
}

struct UserPreferences: Codable, Equatable {
    var theme: AppThemePreference = .system
    var walkRadiusMeters: Double = AppConstants.defaultWalkRadiusMeters
    var walkingPace: WalkingPace = .normal
    var autoSwitchByTime: Bool = true
    var homeSwitchHour: Int = 17 // After 17:00 default to Home; morning 06:00-16:59 default to Work if set
    var blockedRoutes: [String] = []
    var sortStrategy: SortStrategy = .fastestHome
    var sortMode: RouteSortMode = .fastest
    var activeDestinationID: UUID? = nil

    init() {}

    private enum CodingKeys: String, CodingKey {
        case theme, walkRadiusMeters, walkingPace, autoSwitchByTime
        case homeSwitchHour, blockedRoutes, sortStrategy, sortMode, activeDestinationID
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        theme = try c.decodeIfPresent(AppThemePreference.self, forKey: .theme) ?? .system
        walkRadiusMeters = try c.decodeIfPresent(Double.self, forKey: .walkRadiusMeters) ?? AppConstants.defaultWalkRadiusMeters
        walkingPace = try c.decodeIfPresent(WalkingPace.self, forKey: .walkingPace) ?? .normal
        autoSwitchByTime = try c.decodeIfPresent(Bool.self, forKey: .autoSwitchByTime) ?? true
        homeSwitchHour = try c.decodeIfPresent(Int.self, forKey: .homeSwitchHour) ?? 17
        blockedRoutes = try c.decodeIfPresent([String].self, forKey: .blockedRoutes) ?? []
        sortStrategy = try c.decodeIfPresent(SortStrategy.self, forKey: .sortStrategy) ?? .fastestHome
        sortMode = try c.decodeIfPresent(RouteSortMode.self, forKey: .sortMode) ?? .fastest
        activeDestinationID = try c.decodeIfPresent(UUID.self, forKey: .activeDestinationID)
    }
}

struct BusStopRecord: Codable, Hashable {
    let id: String
    let nameZh: String
    let nameEn: String
    let lat: Double
    let lng: Double

    var point: GeoPoint { GeoPoint(latitude: lat, longitude: lng) }
}

struct BusRouteRecord: Codable, Hashable, Identifiable {
    var id: String { routeKey }
    let routeKey: String
    let routeNo: String
    let operators: [BusOperator]
    let boundKMB: String?
    let boundCTB: String?
    let serviceType: String
    let origZh: String
    let destZh: String
    let journeyMinutes: Double?

    var operatorKind: RouteOperatorKind {
        if operators.contains(.kmb) && operators.contains(.ctb) {
            return .joint
        } else if operators.contains(.ctb) {
            return .ctb
        } else {
            return .kmb
        }
    }
}

struct BusArrival: Codable, Identifiable, Equatable {
    var id: String { "\(busOperator.rawValue)-\(Int(etaDate.timeIntervalSince1970))-\(remark)" }
    let busOperator: BusOperator
    let etaDate: Date
    let remark: String

    func minutesFrom(_ now: Date) -> Int {
        let diff = etaDate.timeIntervalSince(now)
        return max(0, Int(floor(diff / 60.0)))
    }

    /// Friendly missed-bus label: replaces awkward "前 0 分趕不上" with "剛進站趕不上" (or "前班進站" when compact).
    static func missedText(minutes: Int, compact: Bool = false) -> String {
        if minutes <= 0 {
            return compact ? "前班進站" : "剛進站趕不上"
        }
        return "前\(minutes)分趕不上"
    }
}

struct TransferLegInfo: Codable, Equatable {
    let secondRouteNo: String
    let secondOperatorKind: RouteOperatorKind
    let transferStopName: String
    let transferWalkMeters: Double
    let secondStopsBetween: Int
    let secondArrivals: [BusArrival]?
    let secondLegNoETA: Bool

    init(
        secondRouteNo: String,
        secondOperatorKind: RouteOperatorKind,
        transferStopName: String,
        transferWalkMeters: Double,
        secondStopsBetween: Int,
        secondArrivals: [BusArrival]? = nil,
        secondLegNoETA: Bool = false
    ) {
        self.secondRouteNo = secondRouteNo
        self.secondOperatorKind = secondOperatorKind
        self.transferStopName = transferStopName
        self.transferWalkMeters = transferWalkMeters
        self.secondStopsBetween = secondStopsBetween
        self.secondArrivals = secondArrivals
        self.secondLegNoETA = secondLegNoETA
    }

    private enum CodingKeys: String, CodingKey {
        case secondRouteNo, secondOperatorKind, transferStopName
        case transferWalkMeters, secondStopsBetween, secondArrivals, secondLegNoETA
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        secondRouteNo = try c.decode(String.self, forKey: .secondRouteNo)
        secondOperatorKind = try c.decode(RouteOperatorKind.self, forKey: .secondOperatorKind)
        transferStopName = try c.decode(String.self, forKey: .transferStopName)
        transferWalkMeters = try c.decode(Double.self, forKey: .transferWalkMeters)
        secondStopsBetween = try c.decode(Int.self, forKey: .secondStopsBetween)
        secondArrivals = try c.decodeIfPresent([BusArrival].self, forKey: .secondArrivals)
        secondLegNoETA = try c.decodeIfPresent(Bool.self, forKey: .secondLegNoETA) ?? false
    }
}

struct RadarCandidate: Codable, Identifiable, Equatable {
    var id: String {
        if let t = transfer {
            return "\(routeKey)-\(boardingStopID)-x-\(t.secondRouteNo)-\(t.transferStopName)"
        }
        return "\(routeKey)-\(boardingStopID)"
    }
    let routeKey: String
    let routeNo: String
    let operatorKind: RouteOperatorKind
    let destinationName: String

    let boardingStopID: String
    let boardingStopName: String
    let alightingStopID: String
    let alightingStopName: String

    let walkToStopMeters: Double
    let walkFromStopMeters: Double
    let stopsBetween: Int

    let estimatedRideMinutes: Double
    let arrivals: [BusArrival]
    let transfer: TransferLegInfo?
    let isPinned: Bool
    let isTransferRelay: Bool
    let walkSpeedMetersPerMinute: Double
    let fare: Double?
    let isEstimatedFare: Bool
    let serviceType: String
    let boundKey: String

    var isSpecialService: Bool {
        !serviceType.isEmpty && serviceType != "1"
    }

    var formattedFare: String? {
        BusFareFormatter.format(fare, isEstimated: isEstimatedFare)
    }

    /// True when a pinned route is shown from far away (> 1 km, e.g. `alwaysPin == true`).
    /// Prevents marking all ETAs as "missed" and displays distance in km instead of walk minutes.
    var isFarPinned: Bool {
        isPinned && !isTransferRelay && walkToStopMeters > 1000.0
    }

    init(
        routeKey: String,
        routeNo: String,
        operatorKind: RouteOperatorKind,
        destinationName: String,
        boardingStopID: String,
        boardingStopName: String,
        alightingStopID: String,
        alightingStopName: String,
        walkToStopMeters: Double,
        walkFromStopMeters: Double,
        stopsBetween: Int,
        estimatedRideMinutes: Double,
        arrivals: [BusArrival],
        transfer: TransferLegInfo? = nil,
        isPinned: Bool = false,
        isTransferRelay: Bool = false,
        walkSpeedMetersPerMinute: Double = AppConstants.walkingSpeedMetersPerMinute,
        fare: Double? = nil,
        isEstimatedFare: Bool = false,
        serviceType: String = "1",
        boundKey: String = ""
    ) {
        self.routeKey = routeKey
        self.routeNo = routeNo
        self.operatorKind = operatorKind
        self.destinationName = destinationName
        self.boardingStopID = boardingStopID
        self.boardingStopName = boardingStopName
        self.alightingStopID = alightingStopID
        self.alightingStopName = alightingStopName
        self.walkToStopMeters = walkToStopMeters
        self.walkFromStopMeters = walkFromStopMeters
        self.stopsBetween = stopsBetween
        self.estimatedRideMinutes = estimatedRideMinutes
        self.arrivals = arrivals
        self.transfer = transfer
        self.isPinned = isPinned
        self.isTransferRelay = isTransferRelay
        self.walkSpeedMetersPerMinute = walkSpeedMetersPerMinute
        self.fare = (fare != nil && fare! > 0) ? fare : nil
        self.isEstimatedFare = isEstimatedFare
        self.serviceType = serviceType
        self.boundKey = boundKey
    }

    private enum CodingKeys: String, CodingKey {
        case routeKey, routeNo, operatorKind, destinationName
        case boardingStopID, boardingStopName, alightingStopID, alightingStopName
        case walkToStopMeters, walkFromStopMeters, stopsBetween
        case estimatedRideMinutes, arrivals, transfer, isPinned, isTransferRelay
        case walkSpeedMetersPerMinute, fare, isEstimatedFare, serviceType, boundKey
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        routeKey = try c.decode(String.self, forKey: .routeKey)
        routeNo = try c.decode(String.self, forKey: .routeNo)
        operatorKind = try c.decode(RouteOperatorKind.self, forKey: .operatorKind)
        destinationName = try c.decode(String.self, forKey: .destinationName)
        boardingStopID = try c.decode(String.self, forKey: .boardingStopID)
        boardingStopName = try c.decode(String.self, forKey: .boardingStopName)
        alightingStopID = try c.decode(String.self, forKey: .alightingStopID)
        alightingStopName = try c.decode(String.self, forKey: .alightingStopName)
        walkToStopMeters = try c.decode(Double.self, forKey: .walkToStopMeters)
        walkFromStopMeters = try c.decode(Double.self, forKey: .walkFromStopMeters)
        stopsBetween = try c.decode(Int.self, forKey: .stopsBetween)
        estimatedRideMinutes = try c.decode(Double.self, forKey: .estimatedRideMinutes)
        arrivals = try c.decode([BusArrival].self, forKey: .arrivals)
        transfer = try c.decodeIfPresent(TransferLegInfo.self, forKey: .transfer)
        isPinned = try c.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        isTransferRelay = try c.decodeIfPresent(Bool.self, forKey: .isTransferRelay) ?? false
        walkSpeedMetersPerMinute = try c.decodeIfPresent(Double.self, forKey: .walkSpeedMetersPerMinute) ?? AppConstants.walkingSpeedMetersPerMinute
        let rawFare = try c.decodeIfPresent(Double.self, forKey: .fare)
        fare = (rawFare != nil && rawFare! > 0) ? rawFare : nil
        isEstimatedFare = try c.decodeIfPresent(Bool.self, forKey: .isEstimatedFare) ?? false
        serviceType = try c.decodeIfPresent(String.self, forKey: .serviceType) ?? "1"
        boundKey = try c.decodeIfPresent(String.self, forKey: .boundKey) ?? ""
    }

    var walkToStopMinutes: Int {
        let adjusted = walkToStopMeters * AppConstants.detourMultiplier
        let speed = max(40.0, walkSpeedMetersPerMinute)
        return max(1, Int(ceil(adjusted / speed)))
    }

    var walkFromStopMinutes: Int {
        let adjusted = walkFromStopMeters * AppConstants.detourMultiplier
        let speed = max(40.0, walkSpeedMetersPerMinute)
        return max(1, Int(ceil(adjusted / speed)))
    }

    /// Returns arrivals split into missed (ETA < walk time) and catchable (ETA >= walk time).
    /// When `isFarPinned` is true (> 1 km away), all arrivals remain catchable so ETAs aren't crossed out.
    func splitArrivals(at now: Date) -> (missed: [BusArrival], catchable: [BusArrival]) {
        if isFarPinned {
            return ([], arrivals)
        }
        let walkMin = walkToStopMinutes
        var missed: [BusArrival] = []
        var catchable: [BusArrival] = []
        for item in arrivals {
            if item.minutesFrom(now) < walkMin {
                missed.append(item)
            } else {
                catchable.append(item)
            }
        }
        return (missed, catchable)
    }

    /// Unified display helper for both Main App and Widgets:
    /// - Promotes the first catchable bus (`ETA >= walkMinutes`) as `primary` and surfaces `missedFirst` as an alert.
    /// - Extreme-case fallback: if ALL returned ETAs are `< walkMinutes`, still shows the latest/imminent arrival
    ///   as `primary` with `allMissed = true` (never blank or `--`).
    func displayArrivals(at now: Date) -> (primary: BusArrival?, secondary: [BusArrival], missedFirst: BusArrival?, allMissed: Bool) {
        let split = splitArrivals(at: now)
        if let firstCatchable = split.catchable.first {
            return (
                primary: firstCatchable,
                secondary: Array(split.catchable.dropFirst().prefix(2)),
                missedFirst: split.missed.first,
                allMissed: false
            )
        }
        if let fallback = split.missed.first {
            return (
                primary: fallback,
                secondary: Array(split.missed.dropFirst().prefix(2)),
                missedFirst: fallback,
                allMissed: true
            )
        }
        return (nil, [], nil, false)
    }

    func primaryCatchableArrival(at now: Date) -> BusArrival? {
        splitArrivals(at: now).catchable.first
    }

    func estimatedTotalMinutes(at now: Date) -> Double {
        let waitOrWalk: Double
        if let first = primaryCatchableArrival(at: now) {
            waitOrWalk = Double(max(walkToStopMinutes, first.minutesFrom(now)))
        } else if let anyFirst = arrivals.first {
            waitOrWalk = Double(max(walkToStopMinutes, anyFirst.minutesFrom(now))) + 20.0
        } else {
            waitOrWalk = 999.0
        }
        return waitOrWalk + estimatedRideMinutes + Double(walkFromStopMinutes)
    }
}

struct RadarSnapshot: Codable, Equatable {
    let updatedAt: Date
    let userLocation: GeoPoint?
    let usedCachedLocation: Bool
    let destination: SavedDestination?
    let isAutoSelectedDestination: Bool
    let candidates: [RadarCandidate]
    let statusMessage: String?
    let indexVersion: String?
    let distantPinnedCount: Int
    let hiddenNoETACandidates: [RadarCandidate]
    let queriedRouteCount: Int
    let liveRouteCount: Int

    init(
        updatedAt: Date,
        userLocation: GeoPoint?,
        usedCachedLocation: Bool,
        destination: SavedDestination?,
        isAutoSelectedDestination: Bool,
        candidates: [RadarCandidate],
        statusMessage: String?,
        indexVersion: String?,
        distantPinnedCount: Int = 0,
        hiddenNoETACandidates: [RadarCandidate] = [],
        queriedRouteCount: Int = 0,
        liveRouteCount: Int = 0
    ) {
        self.updatedAt = updatedAt
        self.userLocation = userLocation
        self.usedCachedLocation = usedCachedLocation
        self.destination = destination
        self.isAutoSelectedDestination = isAutoSelectedDestination
        self.candidates = candidates
        self.statusMessage = statusMessage
        self.indexVersion = indexVersion
        self.distantPinnedCount = distantPinnedCount
        self.hiddenNoETACandidates = hiddenNoETACandidates
        self.queriedRouteCount = queriedRouteCount
        self.liveRouteCount = liveRouteCount
    }

    private enum CodingKeys: String, CodingKey {
        case updatedAt, userLocation, usedCachedLocation, destination
        case isAutoSelectedDestination, candidates, statusMessage, indexVersion
        case distantPinnedCount, hiddenNoETACandidates, queriedRouteCount, liveRouteCount
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        updatedAt = try c.decode(Date.self, forKey: .updatedAt)
        userLocation = try c.decodeIfPresent(GeoPoint.self, forKey: .userLocation)
        usedCachedLocation = try c.decode(Bool.self, forKey: .usedCachedLocation)
        destination = try c.decodeIfPresent(SavedDestination.self, forKey: .destination)
        isAutoSelectedDestination = try c.decode(Bool.self, forKey: .isAutoSelectedDestination)
        candidates = try c.decode([RadarCandidate].self, forKey: .candidates)
        statusMessage = try c.decodeIfPresent(String.self, forKey: .statusMessage)
        indexVersion = try c.decodeIfPresent(String.self, forKey: .indexVersion)
        distantPinnedCount = try c.decodeIfPresent(Int.self, forKey: .distantPinnedCount) ?? 0
        hiddenNoETACandidates = try c.decodeIfPresent([RadarCandidate].self, forKey: .hiddenNoETACandidates) ?? []
        queriedRouteCount = try c.decodeIfPresent(Int.self, forKey: .queriedRouteCount) ?? 0
        liveRouteCount = try c.decodeIfPresent(Int.self, forKey: .liveRouteCount) ?? 0
    }

    var distanceToDestinationKm: Double? {
        guard let userLocation, let destination else { return nil }
        return userLocation.distanceMeters(to: destination.coordinate) / 1000.0
    }
}
