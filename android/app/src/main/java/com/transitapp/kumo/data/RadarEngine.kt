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
        val searchRadius = max(prefs.walkRadiusMeters, 700.0)
        val isAirportTrip = BusRouteFilter.isInAirportZone(userPoint) || BusRouteFilter.isInAirportZone(destination.coordinate)

        var directMatches = emptyList<DirectRouteMatch>()
        var transferMatches = emptyList<TransferRouteMatch>()

        if (!alreadyAtDest) {
            directMatches = indexStore.findDirectRoutes(userPoint, destination.coordinate, searchRadius, blockedSet)
            // Always evaluate up to 18 diverse 1-transfer candidates alongside direct routes
            // so cross-operator trunk transfers enter live Leg 1 + Leg 2 ETA verification.
            transferMatches = indexStore.findOneTransferRoutes(
                userPoint, destination.coordinate, searchRadius, blockedSet, maxResults = 18
            )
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

        // Prioritize serviceType == "1" first in shortlist while keeping up to 16 candidates
        // so special serviceTypes can also fetch ETAs and be smartly merged AFTER ETA retrieval.
        val shortlistedDirect = dedupedDirect
            .sortedWith { lhs, rhs ->
                val d1 = userPoint.distanceMetersTo(lhs.boardingStop.point) + lhs.stopsBetween * 180.0
                val d2 = userPoint.distanceMetersTo(rhs.boardingStop.point) + rhs.stopsBetween * 180.0
                if (abs(d1 - d2) < 120.0 && lhs.route.serviceType != rhs.route.serviceType) {
                    if (lhs.route.serviceType == "1") -1 else 1
                } else {
                    d1.compareTo(d2)
                }
            }
            .take(16)

        val walkSpeed = prefs.walkingPace.metersPerMinute

        // Pre-fetch KMB stop-eta batches ONCE per unique KMB boarding stop across all direct + transfer Leg-1 candidates!
        val uniqueKmbBoardStops = (shortlistedDirect.mapNotNull { it.kmbBoardingStopID } +
            dedupedTransfer.mapNotNull { it.firstLeg.kmbBoardingStopID }).distinct()
        val kmbBatchesByStop: Map<String, Map<String, List<BusArrival>>> = if (uniqueKmbBoardStops.isEmpty()) {
            emptyMap()
        } else {
            coroutineScope {
                uniqueKmbBoardStops.map { sid ->
                    async { sid to etaClient.fetchKMBStopBatch(sid) }
                }.awaitAll().toMap()
            }
        }

        val (pinnedCands, rawRadarCands) = coroutineScope {
            val pJob = async { fetchPinnedCandidates(activePinned, userPoint, destination, now, walkSpeed, prefs.sortStrategy) }
            val rJob = async {
                val directJobs = shortlistedDirect.map { match ->
                    async {
                        val combinedETAs = mutableListOf<BusArrival>()
                        match.kmbBoardingStopID?.let { ksid ->
                            kmbBatchesByStop[ksid]?.let { stopBatch ->
                                combinedETAs.addAll(
                                    etaClient.extractFromKMBStopBatch(
                                        batch = stopBatch,
                                        routeNo = match.route.routeNo,
                                        expectedBound = match.route.boundKMB,
                                        serviceTypes = listOf(match.route.serviceType)
                                    )
                                )
                            }
                        }
                        match.ctbBoardingStopID?.let { csid ->
                            combinedETAs.addAll(
                                etaClient.fetchCTBForNearby(csid, match.route.routeNo, match.route.boundCTB)
                            )
                        }
                        val arrivals = etaClient.mergeArrivals(combinedETAs)
                        val boundKey = match.route.boundKMB ?: match.route.boundCTB ?: ""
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
                            estimatedRideMinutes = BusRouteFilter.estimatedRideMinutes(
                                from = match.boardingStop.point,
                                to = match.alightingStop.point,
                                stopCount = match.stopsBetween
                            ),
                            arrivals = arrivals,
                            walkSpeedMetersPerMin = walkSpeed,
                            fareHKD = match.fareHKD,
                            serviceType = match.route.serviceType,
                            boundKey = boundKey
                        )
                    }
                }
                val transferJobs = dedupedTransfer.map { tm ->
                    async {
                        val leg1Bound = tm.firstLeg.route.boundKMB ?: tm.firstLeg.route.boundCTB
                        val leg1Types = indexStore.serviceTypesServingSegment(
                            routeNo = tm.firstLeg.route.routeNo,
                            bound = leg1Bound,
                            boardingStopID = tm.firstLeg.boardingStop.id,
                            alightingStopID = tm.transferAlightStop.id
                        )
                        val leg1Raw = mutableListOf<BusArrival>()
                        tm.firstLeg.kmbBoardingStopID?.let { ksid ->
                            kmbBatchesByStop[ksid]?.let { stopBatch ->
                                leg1Raw.addAll(
                                    etaClient.extractFromKMBStopBatch(
                                        batch = stopBatch,
                                        routeNo = tm.firstLeg.route.routeNo,
                                        expectedBound = tm.firstLeg.route.boundKMB,
                                        serviceTypes = leg1Types
                                    )
                                )
                            }
                        }
                        tm.firstLeg.ctbBoardingStopID?.let { csid ->
                            leg1Raw.addAll(
                                etaClient.fetchCTBForNearby(csid, tm.firstLeg.route.routeNo, tm.firstLeg.route.boundCTB)
                            )
                        }
                        val arrivals = etaClient.mergeArrivals(leg1Raw)

                        // Strictly verify Leg 2 live ETA ONLY when Leg 1 actually has live departures!
                        val leg2Arrivals = if (arrivals.isNotEmpty()) {
                            val leg2Bound = tm.secondRoute.boundKMB ?: tm.secondRoute.boundCTB
                            val leg2Types = indexStore.serviceTypesServingSegment(
                                routeNo = tm.secondRoute.routeNo,
                                bound = leg2Bound,
                                boardingStopID = tm.transferBoardStop.id,
                                alightingStopID = tm.finalAlightStop.id
                            )
                            etaClient.fetchArrivalsForTransferSecondLeg(
                                route = tm.secondRoute,
                                kmbStopID = tm.secondKMBBoardStopID,
                                ctbStopID = tm.secondCTBBoardStopID,
                                serviceTypes = leg2Types
                            )
                        } else {
                            emptyList()
                        }

                        val r1 = BusRouteFilter.estimatedRideMinutes(
                            from = tm.firstLeg.boardingStop.point,
                            to = tm.transferAlightStop.point,
                            stopCount = tm.firstLeg.stopsBetween
                        )
                        val r2 = BusRouteFilter.estimatedRideMinutes(
                            from = tm.transferBoardStop.point,
                            to = tm.finalAlightStop.point,
                            stopCount = tm.secondStopsBetween
                        )
                        val tWalkMin = max(0.0, (tm.transferWalkMeters * AppConstants.DETOUR_MULTIPLIER) / walkSpeed)
                        val boundKey = tm.firstLeg.route.boundKMB ?: tm.firstLeg.route.boundCTB ?: ""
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
                                secondStopsBetween = tm.secondStopsBetween,
                                secondArrivals = leg2Arrivals,
                                secondLegNoETA = arrivals.isNotEmpty() && leg2Arrivals.isEmpty()
                            ),
                            walkSpeedMetersPerMin = walkSpeed,
                            fareHKD = run {
                                val f1 = tm.firstLeg.fareHKD ?: indexStore.lookupFare(tm.firstLeg.route.routeKey, tm.firstLeg.boardingStop.id)
                                val f2 = tm.secondLegFareHKD ?: indexStore.lookupFare(tm.secondRoute.routeKey, tm.transferBoardStop.id)
                                if (f1 != null && f2 != null) f1 + f2 else null
                            },
                            serviceType = tm.firstLeg.route.serviceType,
                            boundKey = boundKey
                        )
                    }
                }
                (directJobs + transferJobs).awaitAll()
            }
            pJob.await() to rJob.await()
        }

        // 1. Post-ETA smart merge across serviceTypes (merges all live branches serving the same segment into 1 card!)
        val mergedRadar = mergeServiceTypesAfterETA(rawRadarCands, now)

        // 2. Hard filter: a candidate is live ONLY if Leg 1 has live ETA AND (if transfer) Leg 2 ALSO has live ETA!
        val (activeRadar, hiddenNoETARadar) = partitionLiveAndNoETACandidates(mergedRadar)

        // 3. Apply 4-layer sanity pruning + sorting + top-8 curation
        val prunedActiveRadar = applySanityPruning(
            candidates = activeRadar,
            isAirportTrip = isAirportTrip,
            sortStrategy = prefs.sortStrategy,
            nowMillis = now
        )

        val combined = pinnedCands + prunedActiveRadar
        val queriedCount = shortlistedDirect.size + dedupedTransfer.size
        val liveCount = combined.count { it.arrivals.isNotEmpty() && !(it.transfer?.secondLegNoETA ?: false) }
        val allKmbBatchesEmpty = uniqueKmbBoardStops.isNotEmpty() && kmbBatchesByStop.values.all { it.isEmpty() }
        val statusMsg = when {
            liveCount == 0 && queriedCount > 0 -> {
                if (allKmbBatchesEmpty) "實時班次載入逾時，點右上角重試" else "附近路線目前暫無實時班次"
            }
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
            distantPinnedCount = distantPinnedCount,
            hiddenNoETACandidates = hiddenNoETARadar,
            queriedRouteCount = queriedCount,
            liveRouteCount = liveCount
        ).also { prefsStore.saveSnapshot(it) }
    }

    private fun partitionLiveAndNoETACandidates(candidates: List<RadarCandidate>): Pair<List<RadarCandidate>, List<RadarCandidate>> {
        val live = mutableListOf<RadarCandidate>()
        val hidden = mutableListOf<RadarCandidate>()
        for (c in candidates) {
            val leg1Live = c.arrivals.isNotEmpty()
            val leg2Dead = c.transfer?.secondLegNoETA ?: false
            if (leg1Live && !leg2Dead) live.add(c) else hidden.add(c)
        }
        return live to hidden
    }

    private fun mergeServiceTypesAfterETA(candidates: List<RadarCandidate>, nowMillis: Long): List<RadarCandidate> {
        val grouped = LinkedHashMap<String, MutableList<RadarCandidate>>()
        for (c in candidates) {
            val t2 = c.transfer?.secondRouteNo?.uppercase(Locale.US) ?: ""
            val key = "${c.routeNo.uppercase(Locale.US)}|${c.boundKey}|$t2"
            grouped.getOrPut(key) { mutableListOf() }.add(c)
        }
        val results = mutableListOf<RadarCandidate>()
        for (group in grouped.values) {
            val liveMain = group.filter { it.serviceType == "1" && it.arrivals.isNotEmpty() }
            val liveSpecial = group.filter { it.serviceType != "1" && it.arrivals.isNotEmpty() }
            val allLive = liveMain + liveSpecial

            if (allLive.isNotEmpty()) {
                val mergedETAs = etaClient.mergeArrivals(allLive.flatMap { it.arrivals })
                val bestMain = liveMain.minByOrNull { it.estimatedTotalMinutes(nowMillis) }
                val base = if (bestMain != null) {
                    val mainETA = bestMain.primaryCatchableArrival(nowMillis)?.minutesFrom(nowMillis) ?: 999
                    val fasterSpecial = liveSpecial.minByOrNull {
                        it.primaryCatchableArrival(nowMillis)?.minutesFrom(nowMillis) ?: 999
                    }
                    val specETA = fasterSpecial?.primaryCatchableArrival(nowMillis)?.minutesFrom(nowMillis)
                    if (fasterSpecial != null && specETA != null && specETA < mainETA) fasterSpecial else bestMain
                } else {
                    liveSpecial.minBy { it.estimatedTotalMinutes(nowMillis) }
                }
                results.add(base.copy(arrivals = mergedETAs))
            } else {
                group.firstOrNull { it.serviceType == "1" }?.let { results.add(it) }
            }
        }
        return results
    }

    private fun applySanityPruning(
        candidates: List<RadarCandidate>,
        isAirportTrip: Boolean,
        sortStrategy: SortStrategy,
        nowMillis: Long
    ): List<RadarCandidate> {
        if (candidates.isEmpty()) return emptyList()

        // Layer 1: Non-commuter & non-airport A/NA filter
        var pool = candidates.filter { c ->
            if (BusRouteFilter.isNonCommuterRoute(c.routeNo)) return@filter false
            if (c.transfer != null && BusRouteFilter.isNonCommuterRoute(c.transfer.secondRouteNo)) return@filter false
            if (!isAirportTrip && c.transfer != null) {
                if (BusRouteFilter.isAirportRoute(c.routeNo)) return@filter false
                if (BusRouteFilter.isAirportRoute(c.transfer.secondRouteNo)) return@filter false
            }
            true
        }

        if (!isAirportTrip) {
            val minUrbanFare = pool
                .filter { it.transfer == null && !BusRouteFilter.isAirportRoute(it.routeNo) }
                .mapNotNull { it.fareHKD }
                .minOrNull()
            if (minUrbanFare != null) {
                pool = pool.filter { c ->
                    val f = c.fareHKD
                    !(BusRouteFilter.isAirportRoute(c.routeNo) && f != null && f > minUrbanFare * 2.0)
                }
            }
        }

        // Layer 2: Stop-count sanity cap
        if (pool.any { it.stopsBetween in 1..20 }) {
            val trimmed = pool.filter { it.stopsBetween <= 28 }
            if (trimmed.isNotEmpty()) pool = trimmed
        }
        if (pool.any { it.stopsBetween <= 32 }) {
            val trimmed = pool.filter { it.stopsBetween <= 32 }
            if (trimmed.isNotEmpty()) pool = trimmed
        }

        // Layer 3: Fare outlier cap in FASTEST_HOME / SOONEST_BUS modes
        if (sortStrategy != SortStrategy.CHEAPEST) {
            val minNormal = pool.mapNotNull { it.fareHKD }.filter { it <= 25.0 }.minOrNull()
            if (minNormal != null) {
                val cap = max(minNormal * 2.2, 38.0)
                val trimmed = pool.filter { c -> c.fareHKD == null || c.fareHKD <= cap }
                if (trimmed.isNotEmpty()) pool = trimmed
            }
        }

        // Layer 3b: Transfer competitiveness — must save >= 5 min over fastest direct
        val fastestDirect = pool.filter { it.transfer == null }.minOfOrNull { it.estimatedTotalMinutes(nowMillis) }
        if (fastestDirect != null) {
            pool = pool.filter { c ->
                c.transfer == null || c.estimatedTotalMinutes(nowMillis) <= fastestDirect - 5.0
            }
        }

        val sorted = when (sortStrategy) {
            SortStrategy.FASTEST_HOME -> pool.sortedBy { it.estimatedTotalMinutes(nowMillis) }
            SortStrategy.SOONEST_BUS -> pool.sortedWith(
                compareBy<RadarCandidate> { it.primaryCatchableArrival(nowMillis)?.minutesFrom(nowMillis) ?: 999 }
                    .thenBy { it.estimatedTotalMinutes(nowMillis) }
            )
            SortStrategy.CHEAPEST -> pool.sortedWith(
                compareBy<RadarCandidate> { it.fareHKD ?: 999.0 }
                    .thenBy { it.estimatedTotalMinutes(nowMillis) }
            )
        }
        val best = sorted.firstOrNull() ?: return emptyList()

        // Layer 4: Relative time cap + Top 8 curated cap
        val bestTime = best.estimatedTotalMinutes(nowMillis)
        val maxAllowedTime = bestTime + max(bestTime * 0.65, 25.0)
        return sorted.filter { it.estimatedTotalMinutes(nowMillis) <= maxAllowedTime }.take(8)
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
        walkSpeed: Double = AppConstants.WALKING_SPEED_METERS_PER_MIN,
        sortStrategy: SortStrategy = SortStrategy.FASTEST_HOME
    ): List<RadarCandidate> = coroutineScope {
        if (pinnedRoutes.isEmpty()) return@coroutineScope emptyList()
        val list = pinnedRoutes.map { pinned ->
            async {
                val leg2 = pinned.transferLeg
                // Case A: Auto-Relay at Transfer Stop
                if (leg2 != null && isAtTransferHub(pinned, userPoint)) {
                    val leg2Types = indexStore.serviceTypesServingSegment(
                        routeNo = leg2.routeNo,
                        bound = leg2.boundKMB ?: leg2.boundCTB,
                        boardingStopID = leg2.boardingStopID,
                        alightingStopID = leg2.alightingStopID
                    )
                    val leg2Arrivals = etaClient.fetchArrivals(leg2, leg2Types)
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

                // Case B: Pinned 2-Leg Transfer Route (concurrent dual-leg ETA with all valid branches)
                if (leg2 != null) {
                    val leg1Types = indexStore.serviceTypesServingSegment(
                        routeNo = pinned.routeNo,
                        bound = pinned.boundKMB ?: pinned.boundCTB,
                        boardingStopID = pinned.boardingStopID,
                        alightingStopID = pinned.alightingStopID
                    )
                    val leg2Types = indexStore.serviceTypesServingSegment(
                        routeNo = leg2.routeNo,
                        bound = leg2.boundKMB ?: leg2.boundCTB,
                        boardingStopID = leg2.boardingStopID,
                        alightingStopID = leg2.alightingStopID
                    )
                    val l1Job = async { etaClient.fetchArrivals(pinned, leg1Types) }
                    val l2Job = async { etaClient.fetchArrivals(leg2, leg2Types) }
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

                // Case C: Direct Pinned Route (merges all valid branches passing boarding -> alighting segment)
                val directTypes = indexStore.serviceTypesServingSegment(
                    routeNo = pinned.routeNo,
                    bound = pinned.boundKMB ?: pinned.boundCTB,
                    boardingStopID = pinned.boardingStopID,
                    alightingStopID = pinned.alightingStopID
                )
                val arrivals = etaClient.fetchArrivals(pinned, directTypes)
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
                .thenByDescending { it.arrivals.isNotEmpty() }
                .thenBy { if (sortStrategy == SortStrategy.CHEAPEST) (it.fareHKD ?: 999.0) else (it.walkToStopMeters / 250.0).toInt().toDouble() }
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
