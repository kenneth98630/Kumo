package com.transitapp.kumo.model

import com.transitapp.kumo.config.AppConstants
import kotlinx.serialization.Serializable
import java.util.UUID
import kotlin.math.*

@Serializable
enum class AppThemePreference {
    SYSTEM, LIGHT, DARK;

    val displayName: String
        get() = when (this) {
            SYSTEM -> "跟隨系統"
            LIGHT -> "晴空粉彩"
            DARK -> "純粹石墨"
        }
}

@Serializable
enum class BusOperator {
    KMB, CTB;

    val rawKey: String
        get() = when (this) {
            KMB -> "kmb"
            CTB -> "ctb"
        }

    val shortBadge: String
        get() = when (this) {
            KMB -> "九"
            CTB -> "城"
        }

    companion object {
        fun fromRaw(raw: String): BusOperator? = when (raw.lowercase()) {
            "kmb" -> KMB
            "ctb" -> CTB
            else -> null
        }
    }
}

@Serializable
enum class RouteOperatorKind {
    KMB, CTB, JOINT
}

@Serializable
data class GeoPoint(
    val latitude: Double,
    val longitude: Double
) {
    fun distanceMetersTo(other: GeoPoint): Double {
        val r = 6371000.0
        val p1 = Math.toRadians(latitude)
        val p2 = Math.toRadians(other.latitude)
        val dp = Math.toRadians(other.latitude - latitude)
        val dl = Math.toRadians(other.longitude - longitude)
        val a = sin(dp / 2.0).pow(2) + cos(p1) * cos(p2) * sin(dl / 2.0).pow(2)
        return 2.0 * r * atan2(sqrt(a), sqrt(1.0 - a))
    }
}

@Serializable
data class SavedDestination(
    val id: String = UUID.randomUUID().toString(),
    val name: String,
    val iconKey: String = "home", // "home", "school", "work", "pin"
    val coordinate: GeoPoint,
    val addressNote: String = "",
    val isHome: Boolean = true
) {
    val emoji: String
        get() = when (iconKey) {
            "home" -> "🏠"
            "school" -> "🎓"
            "work" -> "💼"
            else -> "📍"
        }
}

@Serializable
enum class SortStrategy {
    FASTEST_HOME, SOONEST_BUS, CHEAPEST;

    val displayName: String
        get() = when (this) {
            FASTEST_HOME -> "最快到家"
            SOONEST_BUS -> "最快來車"
            CHEAPEST -> "最省錢"
        }
}

object BusRouteFilter {
    private val racecourseRoutes = setOf(
        "848", "868", "869", "872", "872X", "887", "888", "889", "891", "893"
    )
    private val specialLeisureRoutes = setOf("R8", "R33", "R42")

    fun isNonCommuterRoute(routeNo: String): Boolean {
        val up = routeNo.trim().uppercase(java.util.Locale.US)
        if (up.isEmpty()) return false
        if (up in racecourseRoutes || up in specialLeisureRoutes) return true
        if (up.startsWith("H") && up.length >= 2 && up[1].isDigit()) return true
        return false
    }

    fun isAirportRoute(routeNo: String): Boolean {
        val up = routeNo.trim().uppercase(java.util.Locale.US)
        if (up.startsWith("NA") && up.length >= 3 && up[2].isDigit()) return true
        if (up.startsWith("A") && up.length >= 2 && up[1].isDigit()) return true
        return false
    }

    fun isInAirportZone(point: GeoPoint): Boolean =
        point.latitude in 22.27..22.33 && point.longitude in 113.88..113.97

    fun estimatedRideMinutes(from: GeoPoint, to: GeoPoint, stopCount: Int): Double {
        val rideKm = (from.distanceMetersTo(to) * 1.25) / 1000.0
        val stops = max(1, stopCount)
        return max(3.0, rideKm * 1.6 + stops * 0.9)
    }
}

@Serializable
enum class WalkingPace {
    SLOW, NORMAL, FAST;

    val metersPerMinute: Double
        get() = when (this) {
            SLOW -> 65.0
            NORMAL -> 75.0
            FAST -> 90.0
        }

    val displayName: String
        get() = when (this) {
            SLOW -> "慢走"
            NORMAL -> "正常"
            FAST -> "快步"
        }
}

@Serializable
data class UserPreferences(
    val theme: AppThemePreference = AppThemePreference.SYSTEM,
    val walkRadiusMeters: Double = AppConstants.DEFAULT_WALK_RADIUS_METERS,
    val walkingPace: WalkingPace = WalkingPace.NORMAL,
    val autoSwitchByTime: Boolean = true,
    val homeSwitchHour: Int = 17,
    val blockedRoutes: List<String> = emptyList(),
    val sortStrategy: SortStrategy = SortStrategy.FASTEST_HOME,
    val activeDestinationID: String? = null
)

@Serializable
data class PinnedTransferLeg(
    val routeKey: String,
    val routeNo: String,
    val operators: List<BusOperator>,
    val boundKMB: String? = null,
    val boundCTB: String? = null,
    val serviceType: String = "1",
    val boardingStopID: String,
    val kmbBoardingStopID: String? = null,
    val ctbBoardingStopID: String? = null,
    val boardingStopName: String,
    val boardingLat: Double,
    val boardingLng: Double,
    val alightingStopID: String? = null,
    val alightingStopName: String? = null,
    val alightingLat: Double? = null,
    val alightingLng: Double? = null
) {
    val operatorKind: RouteOperatorKind
        get() = when {
            operators.contains(BusOperator.KMB) && operators.contains(BusOperator.CTB) -> RouteOperatorKind.JOINT
            operators.contains(BusOperator.CTB) -> RouteOperatorKind.CTB
            else -> RouteOperatorKind.KMB
        }

    val boardingPoint: GeoPoint
        get() = GeoPoint(boardingLat, boardingLng)

    val alightingPoint: GeoPoint?
        get() = if (alightingLat != null && alightingLng != null) GeoPoint(alightingLat, alightingLng) else null
}

@Serializable
data class PinnedRoute(
    val id: String = UUID.randomUUID().toString(),
    val destinationID: String? = null,
    val routeKey: String,
    val routeNo: String,
    val operators: List<BusOperator>,
    val boundKMB: String? = null,
    val boundCTB: String? = null,
    val serviceType: String = "1",
    val boardingStopID: String,
    val kmbBoardingStopID: String? = null,
    val ctbBoardingStopID: String? = null,
    val boardingStopName: String,
    val boardingLat: Double,
    val boardingLng: Double,
    val boardingStopSeq: Int? = null,
    val alightingStopID: String? = null,
    val alightingStopName: String? = null,
    val alightingStopSeq: Int? = null,
    val alightingLat: Double? = null,
    val alightingLng: Double? = null,
    val transferLeg: PinnedTransferLeg? = null,
    val alwaysPin: Boolean = false
) {
    val operatorKind: RouteOperatorKind
        get() = when {
            operators.contains(BusOperator.KMB) && operators.contains(BusOperator.CTB) -> RouteOperatorKind.JOINT
            operators.contains(BusOperator.CTB) -> RouteOperatorKind.CTB
            else -> RouteOperatorKind.KMB
        }

    val boardingPoint: GeoPoint
        get() = GeoPoint(boardingLat, boardingLng)

    val alightingPoint: GeoPoint?
        get() = if (alightingLat != null && alightingLng != null) GeoPoint(alightingLat, alightingLng) else null
}

@Serializable
data class BusStopRecord(
    val id: String,
    val nameZh: String,
    val nameEn: String,
    val lat: Double,
    val lng: Double
) {
    val point: GeoPoint get() = GeoPoint(lat, lng)
}

@Serializable
data class BusRouteRecord(
    val routeKey: String,
    val routeNo: String,
    val operators: List<BusOperator>,
    val boundKMB: String? = null,
    val boundCTB: String? = null,
    val serviceType: String = "1",
    val origZh: String,
    val destZh: String,
    val journeyMinutes: Double? = null
) {
    val operatorKind: RouteOperatorKind
        get() = when {
            operators.contains(BusOperator.KMB) && operators.contains(BusOperator.CTB) -> RouteOperatorKind.JOINT
            operators.contains(BusOperator.CTB) -> RouteOperatorKind.CTB
            else -> RouteOperatorKind.KMB
        }
}

@Serializable
data class BusArrival(
    val busOperator: BusOperator,
    val etaEpochMillis: Long,
    val remark: String = ""
) {
    fun minutesFrom(nowMillis: Long): Int {
        val diffSec = (etaEpochMillis - nowMillis) / 1000.0
        return max(0, floor(diffSec / 60.0).toInt())
    }

    companion object {
        fun missedText(minutes: Int, compact: Boolean = false): String {
            if (minutes <= 0) {
                return if (compact) "前班進站" else "剛進站趕不上"
            }
            return "前${minutes}分趕不上"
        }
    }
}

@Serializable
data class TransferLegInfo(
    val secondRouteNo: String,
    val secondOperatorKind: RouteOperatorKind,
    val transferStopName: String,
    val transferWalkMeters: Double,
    val secondStopsBetween: Int,
    val secondArrivals: List<BusArrival> = emptyList(),
    val secondLegNoETA: Boolean = false
)

@Serializable
data class RadarCandidate(
    val routeKey: String,
    val routeNo: String,
    val operatorKind: RouteOperatorKind,
    val destinationName: String,
    val boardingStopID: String,
    val boardingStopName: String,
    val alightingStopID: String,
    val alightingStopName: String,
    val walkToStopMeters: Double,
    val walkFromStopMeters: Double,
    val stopsBetween: Int,
    val estimatedRideMinutes: Double,
    val arrivals: List<BusArrival>,
    val transfer: TransferLegInfo? = null,
    val isPinned: Boolean = false,
    val isTransferRelay: Boolean = false,
    val walkSpeedMetersPerMin: Double = AppConstants.WALKING_SPEED_METERS_PER_MIN,
    val fareHKD: Double? = null,
    val serviceType: String = "1",
    val boundKey: String = ""
) {
    val isSpecialService: Boolean
        get() = serviceType.isNotEmpty() && serviceType != "1"

    val formattedFare: String?
        get() = fareHKD?.let {
            if (it % 1.0 == 0.0) "$${it.toInt()}" else String.format(java.util.Locale.US, "$%.1f", it)
        }
    val uniqueId: String
        get() = if (transfer != null) {
            "$routeKey-$boardingStopID-x-${transfer.secondRouteNo}-${transfer.transferStopName}"
        } else {
            "$routeKey-$boardingStopID-${if (isTransferRelay) "relay" else "dir"}"
        }

    val isFarPinned: Boolean
        get() = isPinned && !isTransferRelay && walkToStopMeters > 1000.0

    val walkToStopMinutes: Int
        get() = max(1, ceil((walkToStopMeters * AppConstants.DETOUR_MULTIPLIER) / max(40.0, walkSpeedMetersPerMin)).toInt())

    val walkFromStopMinutes: Int
        get() = max(1, ceil((walkFromStopMeters * AppConstants.DETOUR_MULTIPLIER) / max(40.0, walkSpeedMetersPerMin)).toInt())

    fun splitArrivals(nowMillis: Long): Pair<List<BusArrival>, List<BusArrival>> {
        if (isFarPinned) return emptyList<BusArrival>() to arrivals
        val walkMin = walkToStopMinutes
        val missed = mutableListOf<BusArrival>()
        val catchable = mutableListOf<BusArrival>()
        for (a in arrivals) {
            if (a.minutesFrom(nowMillis) < walkMin) missed.add(a) else catchable.add(a)
        }
        return missed to catchable
    }

    fun primaryCatchableArrival(nowMillis: Long): BusArrival? =
        splitArrivals(nowMillis).second.firstOrNull()

    fun estimatedTotalMinutes(nowMillis: Long): Double {
        val first = primaryCatchableArrival(nowMillis)
        val waitOrWalk = when {
            first != null -> max(walkToStopMinutes, first.minutesFrom(nowMillis)).toDouble()
            arrivals.isNotEmpty() -> max(walkToStopMinutes, arrivals.first().minutesFrom(nowMillis)).toDouble() + 20.0
            else -> 999.0
        }
        return waitOrWalk + estimatedRideMinutes + walkFromStopMinutes
    }
}

@Serializable
data class RadarSnapshot(
    val updatedAtMillis: Long,
    val userLocation: GeoPoint? = null,
    val usedCachedLocation: Boolean = false,
    val destination: SavedDestination? = null,
    val isAutoSelectedDestination: Boolean = false,
    val candidates: List<RadarCandidate> = emptyList(),
    val statusMessage: String? = null,
    val indexVersion: String? = null,
    val distantPinnedCount: Int = 0,
    val hiddenNoETACandidates: List<RadarCandidate> = emptyList(),
    val queriedRouteCount: Int = 0,
    val liveRouteCount: Int = 0
) {
    val distanceToDestinationKm: Double?
        get() = if (userLocation != null && destination != null) {
            userLocation.distanceMetersTo(destination.coordinate) / 1000.0
        } else null
}

data class RouteStopOption(
    val seq: Int,
    val stop: BusStopRecord,
    val kmbStopID: String?,
    val ctbStopID: String?
) {
    val id: String get() = "$seq-${stop.id}"
}

data class TransferRouteSuggestion(
    val route: BusRouteRecord,
    val nearestBoardStop: RouteStopOption,
    val distanceFromTransferMeters: Double,
    val reachesDestination: Boolean
)

data class NearbyRouteItem(
    val route: BusRouteRecord,
    val boardingStop: BusStopRecord,
    val kmbStopID: String?,
    val ctbStopID: String?,
    val distanceMeters: Double,
    val fareHKD: Double? = null
) {
    val id: String get() = "${route.routeKey}-${boardingStop.id}"
    val formattedFare: String?
        get() = fareHKD?.let {
            if (it % 1.0 == 0.0) "$${it.toInt()}" else String.format(java.util.Locale.US, "$%.1f", it)
        }
}

data class HKWideRouteSearchResult(
    val route: BusRouteRecord,
    val nearestStop: BusStopRecord?,
    val nearestDistanceMeters: Double?,
    val matchedStopName: String?
) {
    val id: String get() = route.routeKey
}

data class NearbyRouteRow(
    val item: NearbyRouteItem,
    val arrivals: List<BusArrival>,
    val etaLoaded: Boolean,
    val walkSpeedMetersPerMin: Double
) {
    val walkMinutes: Int
        get() = max(1, ceil((item.distanceMeters * AppConstants.DETOUR_MULTIPLIER) / max(40.0, walkSpeedMetersPerMin)).toInt())

    fun splitArrivals(nowMillis: Long): Pair<List<BusArrival>, List<BusArrival>> {
        val w = walkMinutes
        val missed = arrivals.filter { it.minutesFrom(nowMillis) < w }
        val catchable = arrivals.filter { it.minutesFrom(nowMillis) >= w }
        return missed to catchable
    }
}
