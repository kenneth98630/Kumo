package com.transitapp.kumo.data

import android.content.Context
import com.transitapp.kumo.config.AppConstants
import com.transitapp.kumo.model.*
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.withContext
import java.util.Locale
import kotlin.math.abs
import kotlin.math.max

class RadarEngine(context: Context) {
    val prefsStore = AppPrefsStore(context)
    val indexStore = BusIndexStore(context, prefsStore)
    val etaClient = BusETAClient(prefsStore)
    val locationProvider = LocationProvider(context, prefsStore)

    suspend fun refreshSnapshot(isWidget: Boolean = false): RadarSnapshot = withContext(Dispatchers.IO) {
        val now = System.currentTimeMillis()
        val prefs = prefsStore.loadPreferences()
        val (destination, isAuto) = prefsStore.resolveActiveDestination(now)
        val indexMeta = indexStore.readMetadata()
        val allPinned = prefsStore.loadPinnedRoutes()

        val relevantPinned = allPinned.filter { pinned ->
            pinned.destinationID == null || pinned.destinationID == destination?.id
        }

        val locResult = locationProvider.fetchCurrentLocation(timeoutMillis = if (isWidget) 3000L else 4000L)
        val userPoint = locResult.point
        val usedCached = locResult.usedCachedFallback

        val activePinned = mutableListOf<PinnedRoute>()
        var distantPinnedCount = 0
        for (p in relevantPinned) {
            when {
                isAtTransferHub(p, userPoint) -> activePinned.add(p)
                p.alwaysPin -> activePinned.add(p)
                userPoint != null && userPoint.distanceMetersTo(p.boardingPoint) <= 2000.0 -> activePinned.add(p)
                else -> distantPinnedCount++
            }
        }

        if (destination == null) {
            if (activePinned.isNotEmpty()) {
                val pinnedCands = fetchPinnedCandidates(activePinned, userPoint, null, now)
                return@withContext RadarSnapshot(
                    updatedAtMillis = now,
                    userLocation = userPoint,
                    usedCachedLocation = usedCached,
                    destination = null,
                    isAutoSelectedDestination = false,
                    candidates = pinnedCands,
                    statusMessage = null,
                    indexVersion = indexMeta?.version,
                    distantPinnedCount = distantPinnedCount
                ).also { prefsStore.saveSnapshot(it) }
            }
            return@withContext RadarSnapshot(
                updatedAtMillis = now,
                userLocation = userPoint,
                usedCachedLocation = false,
                destination = null,
                isAutoSelectedDestination = false,
                candidates = emptyList(),
                statusMessage = "請先在地圖標記你的目的地",
                indexVersion = indexMeta?.version,
                distantPinnedCount = distantPinnedCount
            ).also { prefsStore.saveSnapshot(it) }
        }

        if (!indexStore.hasLocalIndex) {
            return@withContext RadarSnapshot(
                updatedAtMillis = now,
                userLocation = userPoint,
                usedCachedLocation = false,
                destination = destination,
                isAutoSelectedDestination = isAuto,
                candidates = emptyList(),
                statusMessage = "尚未下載香港巴士離線索引",
                indexVersion = null,
                distantPinnedCount = distantPinnedCount
            ).also { prefsStore.saveSnapshot(it) }
        }

        if (userPoint == null) {
            if (activePinned.isNotEmpty()) {
                val pinnedCands = fetchPinnedCandidates(activePinned, null, destination, now)
                return@withContext RadarSnapshot(
                    updatedAtMillis = now,
                    userLocation = null,
                    usedCachedLocation = false,
                    destination = destination,
                    isAutoSelectedDestination = isAuto,
                    candidates = pinnedCands,
                    statusMessage = "定位暫時不可用 · 已顯示常用置頂路線",
                    indexVersion = indexMeta?.version,
                    distantPinnedCount = distantPinnedCount
                ).also { prefsStore.saveSnapshot(it) }
            }
            return@withContext RadarSnapshot(
                updatedAtMillis = now,
                userLocation = null,
                usedCachedLocation = false,
                destination = destination,
                isAutoSelectedDestination = isAuto,
                candidates = emptyList(),
                statusMessage = "無法取得定位，請檢查定位權限",
                indexVersion = indexMeta?.version,
                distantPinnedCount = distantPinnedCount
            ).also { prefsStore.saveSnapshot(it) }
        }

        val alreadyAtDest = userPoint.distanceMetersTo(destination.coordinate) < 250.0
        val blockedSet = prefs.blockedRoutes.map { it.trim().uppercase(Locale.US) }.toSet()

        var directMatches = emptyList<DirectRouteMatch>()
        var transferMatches = emptyList<TransferRouteMatch>()

        if (!alreadyAtDest) {
            directMatches = indexStore.findDirectRoutes(userPoint, destination.coordinate, prefs.walkRadiusMeters, blockedSet)
            if (directMatches.size < 3) {
                transferMatches = indexStore.findOneTransferRoutes(
                    userPoint, destination.coordinate, prefs.walkRadiusMeters, blockedSet, maxResults = 6
                )
            }
        }

        if (alreadyAtDest && activePinned.isEmpty()) {
            return@withContext RadarSnapshot(
                updatedAtMillis = now,
                userLocation = userPoint,
                usedCachedLocation = usedCached,
                destination = destination,
                isAutoSelectedDestination = isAuto,
                candidates = emptyList(),
                statusMessage = "你已經在「${destination.name}」附近啦",
                indexVersion = indexMeta?.version,
                distantPinnedCount = distantPinnedCount
            ).also { prefsStore.saveSnapshot(it) }
        }

        if (directMatches.isEmpty() && transferMatches.isEmpty() && activePinned.isEmpty()) {
            return@withContext RadarSnapshot(
                updatedAtMillis = now,
                userLocation = userPoint,
                usedCachedLocation = usedCached,
                destination = destination,
                isAutoSelectedDestination = isAuto,
                candidates = emptyList(),
                statusMessage = "附近 ${prefs.walkRadiusMeters.toInt()}m 暫無直達或 1 次轉乘巴士前往「${destination.name}」",
                indexVersion = indexMeta?.version,
                distantPinnedCount = distantPinnedCount
            ).also { prefsStore.saveSnapshot(it) }
        }

        val dedupedDirect = directMatches.filter { match ->
            activePinned.none { pinned ->
                pinned.transferLeg == null &&
                    pinned.routeNo.equals(match.route.routeNo, ignoreCase = true) &&
                    (pinned.boardingStopID == match.boardingStop.id ||
                        pinned.boardingPoint.distanceMetersTo(match.boardingStop.point) <= 120.0)
            }
        }

        val dedupedTransfer = transferMatches.filter { tm ->
            activePinned.none { pinned ->
                val leg2 = pinned.transferLeg ?: return@none false
                pinned.routeNo.equals(tm.firstLeg.route.routeNo, ignoreCase = true) &&
                    leg2.routeNo.equals(tm.secondRoute.routeNo, ignoreCase = true)
            }
        }

        val shortlistedDirect = dedupedDirect
            .sortedBy { userPoint.distanceMetersTo(it.boardingStop.point) + it.stopsBetween * 180.0 }
            .take(10)

        val walkSpeed = prefs.walkingPace.metersPerMinute
        val (pinnedCands, radarCands) = coroutineScope {
            val pJob = async { fetchPinnedCandidates(activePinned, userPoint, destination, now, walkSpeed) }
            val rJob = async {
                val directJobs = shortlistedDirect.map { match ->
                    async {
                        val arrivals = etaClient.fetchArrivals(match)
                        RadarCandidate(
                            routeKey = match.route.routeKey,
                            routeNo = match.route.routeNo,
                            operatorKind = match.route.operatorKind,
                            destinationName = match.route.destZh,
                            boardingStopID = match.boardingStop.id,
                            boardingStopName = match.boardingStop.nameZh,
                            alightingStopID = match.alightingStop.id,
                            alightingStopName = match.alightingStop.nameZh,
                            walkToStopMeters = userPoint.distanceMetersTo(match.boardingStop.point),
                            walkFromStopMeters = destination.coordinate.distanceMetersTo(match.alightingStop.point),
                            stopsBetween = match.stopsBetween,
                            estimatedRideMinutes = estimateLegRideMinutes(
                                match.route, match.boardingStop, match.alightingStop,
                                match.stopsBetween, match.totalRouteStops
                            ),
                            arrivals = arrivals,
                            walkSpeedMetersPerMin = walkSpeed,
                            fareHKD = match.fareHKD
                        )
                    }
                }
                val transferJobs = dedupedTransfer.map { tm ->
                    async {
                        val arrivals = etaClient.fetchArrivals(tm.firstLeg)
                        val r1 = estimateLegRideMinutes(
                            tm.firstLeg.route, tm.firstLeg.boardingStop, tm.firstLeg.alightingStop,
                            tm.firstLeg.stopsBetween, tm.firstLeg.totalRouteStops
                        )
                        val r2 = estimateLegRideMinutes(
                            tm.secondRoute, tm.transferBoardStop, tm.finalAlightStop,
                            tm.secondStopsBetween, tm.secondTotalRouteStops
                        )
                        val tWalkMin = (tm.transferWalkMeters * AppConstants.DETOUR_MULTIPLIER) / walkSpeed
                        RadarCandidate(
                            routeKey = tm.firstLeg.route.routeKey,
                            routeNo = tm.firstLeg.route.routeNo,
                            operatorKind = tm.firstLeg.route.operatorKind,
                            destinationName = tm.secondRoute.destZh,
                            boardingStopID = tm.firstLeg.boardingStop.id,
                            boardingStopName = tm.firstLeg.boardingStop.nameZh,
                            alightingStopID = tm.finalAlightStop.id,
                            alightingStopName = tm.finalAlightStop.nameZh,
                            walkToStopMeters = userPoint.distanceMetersTo(tm.firstLeg.boardingStop.point),
                            walkFromStopMeters = destination.coordinate.distanceMetersTo(tm.finalAlightStop.point),
                            stopsBetween = tm.firstLeg.stopsBetween + tm.secondStopsBetween,
                            estimatedRideMinutes = r1 + tWalkMin + 6.0 + r2,
                            arrivals = arrivals,
                            transfer = TransferLegInfo(
                                secondRouteNo = tm.secondRoute.routeNo,
                                secondOperatorKind = tm.secondRoute.operatorKind,
                                transferStopName = tm.transferAlightStop.nameZh,
                                transferWalkMeters = tm.transferWalkMeters,
                                secondStopsBetween = tm.secondStopsBetween
                            ),
                            walkSpeedMetersPerMin = walkSpeed,
                            fareHKD = run {
                                val f1 = tm.firstLeg.fareHKD ?: indexStore.lookupFare(tm.firstLeg.route.routeKey, tm.firstLeg.boardingStop.id)
                                val f2 = tm.secondLegFareHKD ?: indexStore.lookupFare(tm.secondRoute.routeKey, tm.transferBoardStop.id)
                                if (f1 != null && f2 != null) f1 + f2 else f1 ?: f2
                            }
                        )
                    }
                }
                (directJobs + transferJobs).awaitAll()
            }
            pJob.await() to rJob.await()
        }

        val activeRadar = radarCands.filter { it.arrivals.isNotEmpty() }
        val pool = if (activeRadar.isNotEmpty()) activeRadar else radarCands

        val sortedRadar = when (prefs.sortStrategy) {
            SortStrategy.FASTEST_HOME -> pool.sortedBy { it.estimatedTotalMinutes(now) }
            SortStrategy.SOONEST_BUS -> pool.sortedWith(
                compareBy<RadarCandidate> { it.primaryCatchableArrival(now)?.minutesFrom(now) ?: 999 }
                    .thenBy { it.estimatedTotalMinutes(now) }
            )
            SortStrategy.CHEAPEST -> pool.sortedWith(
                compareBy<RadarCandidate> { it.fareHKD ?: 999.0 }
                    .thenBy { it.estimatedTotalMinutes(now) }
            )
        }

        val combined = pinnedCands + sortedRadar
        val hasAnyActive = combined.any { it.arrivals.isNotEmpty() }
        val statusMsg = when {
            !hasAnyActive && combined.isNotEmpty() -> "附近暫無直達尾班車或服務時間已過"
            usedCached -> "使用上次位置 · 點右上刷新"
            else -> null
        }

        RadarSnapshot(
            updatedAtMillis = now,
            userLocation = userPoint,
            usedCachedLocation = usedCached,
            destination = destination,
            isAutoSelectedDestination = isAuto,
            candidates = combined,
            statusMessage = statusMsg,
            indexVersion = indexMeta?.version,
            distantPinnedCount = distantPinnedCount
        ).also { prefsStore.saveSnapshot(it) }
    }

    private fun isAtTransferHub(pinned: PinnedRoute, userPoint: GeoPoint?): Boolean {
        val leg2 = pinned.transferLeg ?: return false
        if (userPoint == null) return false
        return userPoint.distanceMetersTo(leg2.boardingPoint) <= 300.0 &&
            userPoint.distanceMetersTo(pinned.boardingPoint) > 500.0
    }

    private suspend fun fetchPinnedCandidates(
        pinnedRoutes: List<PinnedRoute>,
        userPoint: GeoPoint?,
        destination: SavedDestination?,
        now: Long,
        walkSpeed: Double = AppConstants.WALKING_SPEED_METERS_PER_MIN
    ): List<RadarCandidate> = coroutineScope {
        if (pinnedRoutes.isEmpty()) return@coroutineScope emptyList()
        val list = pinnedRoutes.map { pinned ->
            async {
                val leg2 = pinned.transferLeg
                // Case A: Auto-Relay at Transfer Stop
                if (leg2 != null && isAtTransferHub(pinned, userPoint)) {
                    val leg2Arrivals = etaClient.fetchArrivals(leg2)
                    val walkTo = userPoint?.distanceMetersTo(leg2.boardingPoint) ?: 100.0
                    val endPt = leg2.alightingPoint ?: destination?.coordinate
                    val rideDist = endPt?.let { leg2.boardingPoint.distanceMetersTo(it) } ?: 4000.0
                    val walkFrom = if (leg2.alightingPoint != null && destination != null) {
                        leg2.alightingPoint!!.distanceMetersTo(destination.coordinate)
                    } else 0.0
                    return@async RadarCandidate(
                        routeKey = leg2.routeKey,
                        routeNo = leg2.routeNo,
                        operatorKind = leg2.operatorKind,
                        destinationName = leg2.alightingStopName ?: destination?.name ?: "",
                        boardingStopID = leg2.boardingStopID,
                        boardingStopName = leg2.boardingStopName,
                        alightingStopID = leg2.alightingStopID ?: "",
                        alightingStopName = leg2.alightingStopName ?: destination?.name ?: "",
                        walkToStopMeters = walkTo,
                        walkFromStopMeters = walkFrom,
                        stopsBetween = 0,
                        estimatedRideMinutes = max(5.0, (rideDist * 1.25) / 360.0),
                        arrivals = leg2Arrivals,
                        isPinned = true,
                        isTransferRelay = true,
                        walkSpeedMetersPerMin = walkSpeed,
                        fareHKD = indexStore.lookupFare(leg2.routeKey, leg2.boardingStopID)
                    )
                }

                // Case B: Pinned 2-Leg Transfer Route (concurrent dual-leg ETA)
                if (leg2 != null) {
                    val l1Job = async { etaClient.fetchArrivals(pinned) }
                    val l2Job = async { etaClient.fetchArrivals(leg2) }
                    val l1Arr = l1Job.await()
                    val l2Arr = l2Job.await()

                    val walkTo = userPoint?.distanceMetersTo(pinned.boardingPoint) ?: 1500.0
                    val leg1End = pinned.alightingPoint ?: leg2.boardingPoint
                    val r1 = max(4.0, (pinned.boardingPoint.distanceMetersTo(leg1End) * 1.25) / 360.0)
                    val tWalk = leg1End.distanceMetersTo(leg2.boardingPoint)
                    val tWalkMin = (tWalk * AppConstants.DETOUR_MULTIPLIER) / AppConstants.WALKING_SPEED_METERS_PER_MIN
                    val leg2End = leg2.alightingPoint ?: destination?.coordinate
                    val r2 = max(4.0, ((leg2End?.let { leg2.boardingPoint.distanceMetersTo(it) } ?: 4000.0) * 1.25) / 360.0)
                    val walkFrom = if (leg2.alightingPoint != null && destination != null) {
                        leg2.alightingPoint!!.distanceMetersTo(destination.coordinate)
                    } else 0.0

                    return@async RadarCandidate(
                        routeKey = pinned.routeKey,
                        routeNo = pinned.routeNo,
                        operatorKind = pinned.operatorKind,
                        destinationName = leg2.alightingStopName ?: destination?.name ?: "",
                        boardingStopID = pinned.boardingStopID,
                        boardingStopName = pinned.boardingStopName,
                        alightingStopID = leg2.alightingStopID ?: "",
                        alightingStopName = leg2.alightingStopName ?: destination?.name ?: "",
                        walkToStopMeters = walkTo,
                        walkFromStopMeters = walkFrom,
                        stopsBetween = 0,
                        estimatedRideMinutes = r1 + tWalkMin + 6.0 + r2,
                        arrivals = l1Arr,
                        transfer = TransferLegInfo(
                            secondRouteNo = leg2.routeNo,
                            secondOperatorKind = leg2.operatorKind,
                            transferStopName = pinned.alightingStopName ?: leg2.boardingStopName,
                            transferWalkMeters = tWalk,
                            secondStopsBetween = 0,
                            secondArrivals = l2Arr
                        ),
                        isPinned = true,
                        walkSpeedMetersPerMin = walkSpeed,
                        fareHKD = run {
                            val f1 = indexStore.lookupFare(pinned.routeKey, pinned.boardingStopID)
                            val f2 = indexStore.lookupFare(leg2.routeKey, leg2.boardingStopID)
                            if (f1 != null && f2 != null) f1 + f2 else f1 ?: f2
                        }
                    )
                }

                // Case C: Direct Pinned Route
                val arrivals = etaClient.fetchArrivals(pinned)
                val walkTo = userPoint?.distanceMetersTo(pinned.boardingPoint) ?: 1500.0
                val endPt = pinned.alightingPoint ?: destination?.coordinate
                val rideDist = endPt?.let { pinned.boardingPoint.distanceMetersTo(it) } ?: 5000.0
                val walkFrom = if (pinned.alightingPoint != null && destination != null) {
                    pinned.alightingPoint!!.distanceMetersTo(destination.coordinate)
                } else 0.0
                val stopsCount = if (pinned.boardingStopSeq != null && pinned.alightingStopSeq != null && pinned.alightingStopSeq > pinned.boardingStopSeq) {
                    pinned.alightingStopSeq - pinned.boardingStopSeq
                } else 0

                RadarCandidate(
                    routeKey = pinned.routeKey,
                    routeNo = pinned.routeNo,
                    operatorKind = pinned.operatorKind,
                    destinationName = pinned.alightingStopName ?: destination?.name ?: "",
                    boardingStopID = pinned.boardingStopID,
                    boardingStopName = pinned.boardingStopName,
                    alightingStopID = pinned.alightingStopID ?: "",
                    alightingStopName = pinned.alightingStopName ?: destination?.name ?: "",
                    walkToStopMeters = walkTo,
                    walkFromStopMeters = walkFrom,
                    stopsBetween = stopsCount,
                    estimatedRideMinutes = max(5.0, (rideDist * 1.25) / 360.0),
                    arrivals = arrivals,
                    isPinned = true,
                    walkSpeedMetersPerMin = walkSpeed,
                    fareHKD = indexStore.lookupFare(pinned.routeKey, pinned.boardingStopID)
                )
            }
        }.awaitAll()

        list.sortedWith(
            compareByDescending<RadarCandidate> { it.isTransferRelay }
                .thenBy { (it.walkToStopMeters / 250.0).toInt() }
                .thenBy { it.primaryCatchableArrival(now)?.minutesFrom(now) ?: 999 }
        )
    }

    private fun estimateLegRideMinutes(
        route: BusRouteRecord,
        fromStop: BusStopRecord,
        toStop: BusStopRecord,
        stopsBetween: Int,
        totalStops: Int
    ): Double {
        if (route.journeyMinutes != null && route.journeyMinutes > 0 && totalStops > 1) {
            val ratio = (stopsBetween.toDouble() / (totalStops - 1).toDouble()).coerceAtMost(1.0)
            return max(4.0, route.journeyMinutes * ratio)
        }
        val dist = fromStop.point.distanceMetersTo(toStop.point) * 1.25
        return max(4.0, dist / 360.0 + stopsBetween * 0.65)
    }
}
