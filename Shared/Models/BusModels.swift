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
    var icon: String // SF Symbol name e.g. "house.fill", "building.2.fill"
    var coordinate: GeoPoint
    var addressNote: String
    var isHome: Bool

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

struct UserPreferences: Codable, Equatable {
    var theme: AppThemePreference = .system
    var walkRadiusMeters: Double = AppConstants.defaultWalkRadiusMeters
    var autoSwitchByTime: Bool = true
    var homeSwitchHour: Int = 17 // After 17:00 default to Home; morning 06:00-16:59 default to Work if set
    var blockedRoutes: [String] = []
    var sortStrategy: SortStrategy = .fastestHome
    var activeDestinationID: UUID? = nil
}

struct BusStopRecord: Codable, Hashable {
    let id: String
    let nameZh: String
    let nameEn: String
    let lat: Double
    let lng: Double

    var point: GeoPoint { GeoPoint(latitude: lat, longitude: lng) }
}

struct BusRouteRecord: Codable, Hashable {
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
}

struct TransferLegInfo: Codable, Equatable {
    let secondRouteNo: String
    let secondOperatorKind: RouteOperatorKind
    let transferStopName: String
    let transferWalkMeters: Double
    let secondStopsBetween: Int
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
        transfer: TransferLegInfo? = nil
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
    }

    var walkToStopMinutes: Int {
        let adjusted = walkToStopMeters * AppConstants.detourMultiplier
        return max(1, Int(ceil(adjusted / AppConstants.walkingSpeedMetersPerMinute)))
    }

    var walkFromStopMinutes: Int {
        let adjusted = walkFromStopMeters * AppConstants.detourMultiplier
        return max(1, Int(ceil(adjusted / AppConstants.walkingSpeedMetersPerMinute)))
    }

    /// Returns arrivals split into missed (ETA < walk time) and catchable (ETA >= walk time)
    func splitArrivals(at now: Date) -> (missed: [BusArrival], catchable: [BusArrival]) {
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

    var distanceToDestinationKm: Double? {
        guard let userLocation, let destination else { return nil }
        return userLocation.distanceMeters(to: destination.coordinate) / 1000.0
    }
}
