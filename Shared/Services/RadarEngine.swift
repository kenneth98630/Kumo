import Foundation

final class RadarEngine {
    static let shared = RadarEngine()

    private let store = AppGroupStore.shared
    private let indexStore = BusIndexStore.shared
    private let etaClient = BusETAClient.shared

    private init() {}

    @MainActor
    private lazy var locationProvider = LocationProvider()

    @MainActor
    func requestLocationPermissionIfNeeded() {
        locationProvider.requestPermissionIfNeeded()
    }

    func refreshSnapshot(source: String, overrideLocation: GeoPoint? = nil) async -> RadarSnapshot {
        let now = Date()
        let prefs = store.loadPreferences()
        let resolvedDest = store.resolveActiveDestination(at: now)
        let indexMeta = indexStore.readMetadata()
        let allPinned = store.loadPinnedRoutes()

        // Filter pinned routes relevant to current destination (or global `destinationID == nil`)
        let relevantPinned: [PinnedRoute] = allPinned.filter { pinned in
            guard let destID = pinned.destinationID else { return true }
            return destID == resolvedDest.destination?.id
        }

        let currentPoint: GeoPoint?
        let usedCached: Bool
        if let overrideLocation {
            currentPoint = overrideLocation
            usedCached = false
        } else {
            let locResult = await MainActor.run { self.locationProvider }.fetchCurrentLocation(
                timeoutSeconds: source == "Widget" ? 3.0 : 4.5
            )
            currentPoint = locResult.point
            usedCached = locResult.usedCachedFallback
        }

        // Partition pinned routes into active (auto-relay at transfer hub, <= 2000m, or alwaysPin) vs distant
        var activePinned: [PinnedRoute] = []
        var distantPinnedCount = 0
        for pinned in relevantPinned {
            if isAtTransferHub(pinned: pinned, userPoint: currentPoint) {
                activePinned.append(pinned)
            } else if pinned.alwaysPin {
                activePinned.append(pinned)
            } else if let userPoint = currentPoint,
                      userPoint.distanceMeters(to: pinned.boardingPoint) <= 2000.0 {
                activePinned.append(pinned)
            } else {
                distantPinnedCount += 1
            }
        }

        let walkSpeed = prefs.walkingPace.metersPerMinute

        guard let destination = resolvedDest.destination else {
            // Even without a destination, still render any global `alwaysPin` routes if configured
            if !activePinned.isEmpty {
                let pinnedCandidates = await fetchPinnedCandidates(
                    activePinned,
                    userPoint: currentPoint,
                    destination: nil,
                    walkSpeed: walkSpeed,
                    sortMode: prefs.sortMode,
                    now: now
                )
                let snap = RadarSnapshot(
                    updatedAt: now,
                    userLocation: currentPoint,
                    usedCachedLocation: usedCached,
                    destination: nil,
                    isAutoSelectedDestination: false,
                    candidates: pinnedCandidates,
                    statusMessage: nil,
                    indexVersion: indexMeta?.version,
                    distantPinnedCount: distantPinnedCount
                )
                store.saveSnapshot(snap, source: source)
                return snap
            }
            let snap = RadarSnapshot(
                updatedAt: now,
                userLocation: currentPoint,
                usedCachedLocation: false,
                destination: nil,
                isAutoSelectedDestination: false,
                candidates: [],
                statusMessage: "請先在地圖標記你的目的地",
                indexVersion: indexMeta?.version,
                distantPinnedCount: distantPinnedCount
            )
            store.saveSnapshot(snap, source: source)
            return snap
        }

        guard indexStore.hasLocalIndex else {
            let snap = RadarSnapshot(
                updatedAt: now,
                userLocation: currentPoint,
                usedCachedLocation: false,
                destination: destination,
                isAutoSelectedDestination: resolvedDest.isAuto,
                candidates: [],
                statusMessage: "尚未下載香港巴士離線索引",
                indexVersion: nil,
                distantPinnedCount: distantPinnedCount
            )
            store.saveSnapshot(snap, source: source)
            return snap
        }

        // If location unavailable, still allow `alwaysPin` routes to load live ETAs!
        guard let userPoint = currentPoint else {
            if !activePinned.isEmpty {
                let pinnedCandidates = await fetchPinnedCandidates(
                    activePinned,
                    userPoint: nil,
                    destination: destination,
                    walkSpeed: walkSpeed,
                    sortMode: prefs.sortMode,
                    now: now
                )
                let snap = RadarSnapshot(
                    updatedAt: now,
                    userLocation: nil,
                    usedCachedLocation: false,
                    destination: destination,
                    isAutoSelectedDestination: resolvedDest.isAuto,
                    candidates: pinnedCandidates,
                    statusMessage: "定位暫時不可用 · 已顯示常用置頂路線",
                    indexVersion: indexMeta?.version,
                    distantPinnedCount: distantPinnedCount
                )
                store.saveSnapshot(snap, source: source)
                return snap
            }
            let snap = RadarSnapshot(
                updatedAt: now,
                userLocation: nil,
                usedCachedLocation: false,
                destination: destination,
                isAutoSelectedDestination: resolvedDest.isAuto,
                candidates: [],
                statusMessage: "無法取得定位，請檢查定位權限",
                indexVersion: indexMeta?.version,
                distantPinnedCount: distantPinnedCount
            )
            store.saveSnapshot(snap, source: source)
            return snap
        }

        let alreadyAtDestination = userPoint.distanceMeters(to: destination.coordinate) < 250.0
        let blockedSet = Set(prefs.blockedRoutes.map { $0.trimmingCharacters(in: .whitespaces).uppercased() })

        var directMatches: [DirectRouteMatch] = []
        var transferMatches: [TransferRouteMatch] = []

        if !alreadyAtDestination {
            do {
                directMatches = try indexStore.findDirectRoutes(
                    from: userPoint,
                    to: destination.coordinate,
                    radiusMeters: prefs.walkRadiusMeters,
                    blockedRoutes: blockedSet
                )
                // Automatically compute 1-transfer fallback when direct options are scarce (< 3)
                if directMatches.count < 3 {
                    transferMatches = try indexStore.findOneTransferRoutes(
                        from: userPoint,
                        to: destination.coordinate,
                        radiusMeters: prefs.walkRadiusMeters,
                        blockedRoutes: blockedSet,
                        maxResults: 6
                    )
                }
            } catch {
                if activePinned.isEmpty {
                    let snap = RadarSnapshot(
                        updatedAt: now,
                        userLocation: userPoint,
                        usedCachedLocation: usedCached,
                        destination: destination,
                        isAutoSelectedDestination: resolvedDest.isAuto,
                        candidates: [],
                        statusMessage: "索引讀取失敗：\(error.localizedDescription)",
                        indexVersion: indexMeta?.version,
                        distantPinnedCount: distantPinnedCount
                    )
                    store.saveSnapshot(snap, source: source)
                    return snap
                }
            }
        }

        if alreadyAtDestination && activePinned.isEmpty {
            let snap = RadarSnapshot(
                updatedAt: now,
                userLocation: userPoint,
                usedCachedLocation: usedCached,
                destination: destination,
                isAutoSelectedDestination: resolvedDest.isAuto,
                candidates: [],
                statusMessage: "你已經在「\(destination.name)」附近啦",
                indexVersion: indexMeta?.version,
                distantPinnedCount: distantPinnedCount
            )
            store.saveSnapshot(snap, source: source)
            return snap
        }

        if directMatches.isEmpty && transferMatches.isEmpty && activePinned.isEmpty {
            let snap = RadarSnapshot(
                updatedAt: now,
                userLocation: userPoint,
                usedCachedLocation: usedCached,
                destination: destination,
                isAutoSelectedDestination: resolvedDest.isAuto,
                candidates: [],
                statusMessage: "附近 \(Int(prefs.walkRadiusMeters))m 暫無直達或 1 次轉乘巴士前往「\(destination.name)」",
                indexVersion: indexMeta?.version,
                distantPinnedCount: distantPinnedCount
            )
            store.saveSnapshot(snap, source: source)
            return snap
        }

        // Deduplicate directMatches against activePinned (same routeNo & same or <= 120m boarding stop)
        let dedupedDirectMatches = directMatches.filter { match in
            !activePinned.contains { pinned in
                pinned.transferLeg == nil &&
                pinned.routeNo.uppercased() == match.route.routeNo.uppercased() &&
                (pinned.boardingStopID == match.boardingStop.id ||
                 pinned.boardingPoint.distanceMeters(to: match.boardingStop.point) <= 120.0)
            }
        }

        // Deduplicate auto 1-transfer matches against custom transfer pinned routes (same Leg 1 + Leg 2 routeNo)
        let dedupedTransferMatches = transferMatches.filter { tm in
            !activePinned.contains { pinned in
                guard let leg2 = pinned.transferLeg else { return false }
                return pinned.routeNo.uppercased() == tm.firstLeg.route.routeNo.uppercased() &&
                       leg2.routeNo.uppercased() == tm.secondRoute.routeNo.uppercased()
            }
        }

        let shortlistedDirect = dedupedDirectMatches
            .sorted {
                let d1 = userPoint.distanceMeters(to: $0.boardingStop.point) + Double($0.stopsBetween) * 180.0
                let d2 = userPoint.distanceMeters(to: $1.boardingStop.point) + Double($1.stopsBetween) * 180.0
                return d1 < d2
            }
            .prefix(10)

        // Fetch Pinned + Direct + 1-Transfer ETAs concurrently
        async let pinnedTask = fetchPinnedCandidates(
            activePinned,
            userPoint: userPoint,
            destination: destination,
            walkSpeed: walkSpeed,
            sortMode: prefs.sortMode,
            now: now
        )

        async let radarTask: [RadarCandidate] = withTaskGroup(of: RadarCandidate?.self) { group in
            for match in shortlistedDirect {
                group.addTask {
                    let arrivals = await self.etaClient.fetchArrivals(for: match)
                    let walkTo = userPoint.distanceMeters(to: match.boardingStop.point)
                    let walkFrom = destination.coordinate.distanceMeters(to: match.alightingStop.point)
                    let rideMins = self.estimateRideMinutes(match: match)

                    return RadarCandidate(
                        routeKey: match.route.routeKey,
                        routeNo: match.route.routeNo,
                        operatorKind: match.route.operatorKind,
                        destinationName: match.route.destZh,
                        boardingStopID: match.boardingStop.id,
                        boardingStopName: match.boardingStop.nameZh,
                        alightingStopID: match.alightingStop.id,
                        alightingStopName: match.alightingStop.nameZh,
                        walkToStopMeters: walkTo,
                        walkFromStopMeters: walkFrom,
                        stopsBetween: match.stopsBetween,
                        estimatedRideMinutes: rideMins,
                        arrivals: arrivals,
                        transfer: nil,
                        isPinned: false,
                        isTransferRelay: false,
                        walkSpeedMetersPerMinute: walkSpeed,
                        fare: match.fare,
                        isEstimatedFare: false
                    )
                }
            }

            for tMatch in dedupedTransferMatches {
                group.addTask {
                    let arrivals = await self.etaClient.fetchArrivals(for: tMatch.firstLeg)
                    let walkTo = userPoint.distanceMeters(to: tMatch.firstLeg.boardingStop.point)
                    let walkFrom = destination.coordinate.distanceMeters(to: tMatch.finalAlightStop.point)
                    let ride1 = self.estimateRideMinutes(match: tMatch.firstLeg)
                    let ride2 = self.estimateLegRideMinutes(
                        route: tMatch.secondRoute,
                        fromStop: tMatch.transferBoardStop,
                        toStop: tMatch.finalAlightStop,
                        stopsBetween: tMatch.secondStopsBetween,
                        totalStops: tMatch.secondTotalRouteStops
                    )
                    let transferWalkMin = max(0.0, (tMatch.transferWalkMeters * AppConstants.detourMultiplier) / walkSpeed)
                    let transferWaitBuffer = 6.0
                    let totalRide = ride1 + transferWalkMin + transferWaitBuffer + ride2

                    let transferInfo = TransferLegInfo(
                        secondRouteNo: tMatch.secondRoute.routeNo,
                        secondOperatorKind: tMatch.secondRoute.operatorKind,
                        transferStopName: tMatch.transferAlightStop.nameZh,
                        transferWalkMeters: tMatch.transferWalkMeters,
                        secondStopsBetween: tMatch.secondStopsBetween
                    )

                    let combinedTransferFare = Self.combineTransferFares(
                        leg1Fare: tMatch.firstLeg.fare,
                        leg2Fare: tMatch.secondFare
                    )

                    return RadarCandidate(
                        routeKey: tMatch.firstLeg.route.routeKey,
                        routeNo: tMatch.firstLeg.route.routeNo,
                        operatorKind: tMatch.firstLeg.route.operatorKind,
                        destinationName: tMatch.secondRoute.destZh,
                        boardingStopID: tMatch.firstLeg.boardingStop.id,
                        boardingStopName: tMatch.firstLeg.boardingStop.nameZh,
                        alightingStopID: tMatch.finalAlightStop.id,
                        alightingStopName: tMatch.finalAlightStop.nameZh,
                        walkToStopMeters: walkTo,
                        walkFromStopMeters: walkFrom,
                        stopsBetween: tMatch.firstLeg.stopsBetween + tMatch.secondStopsBetween,
                        estimatedRideMinutes: totalRide,
                        arrivals: arrivals,
                        transfer: transferInfo,
                        isPinned: false,
                        isTransferRelay: false,
                        walkSpeedMetersPerMinute: walkSpeed,
                        fare: combinedTransferFare.fare,
                        isEstimatedFare: combinedTransferFare.isEstimated
                    )
                }
            }

            var collected: [RadarCandidate] = []
            for await item in group {
                if let item { collected.append(item) }
            }
            return collected
        }

        let pinnedCandidates = await pinnedTask
        let radarCandidates = await radarTask

        // Filter radar candidates without active ETAs unless all are empty
        let activeRadar = radarCandidates.filter { !$0.arrivals.isEmpty }
        let radarPool = activeRadar.isEmpty ? radarCandidates : activeRadar

        let sortedRadar = Self.sortRadarCandidates(
            radarPool,
            sortMode: prefs.sortMode,
            sortStrategy: prefs.sortStrategy,
            at: now
        )

        // Pinned routes ALWAYS go first, followed by radar recommendations
        let combined = pinnedCandidates + sortedRadar

        let hasAnyActiveETA = combined.contains { !$0.arrivals.isEmpty }
        let statusMsg: String?
        if !hasAnyActiveETA && !combined.isEmpty {
            statusMsg = "附近暫無直達尾班車或服務時間已過"
        } else if usedCached {
            statusMsg = "使用上次位置 · 點右上刷新"
        } else {
            statusMsg = nil
        }

        let snapshot = RadarSnapshot(
            updatedAt: now,
            userLocation: userPoint,
            usedCachedLocation: usedCached,
            destination: destination,
            isAutoSelectedDestination: resolvedDest.isAuto,
            candidates: combined,
            statusMessage: statusMsg,
            indexVersion: indexMeta?.version,
            distantPinnedCount: distantPinnedCount
        )
        store.saveSnapshot(snapshot, source: source)
        return snapshot
    }

    private func isAtTransferHub(pinned: PinnedRoute, userPoint: GeoPoint?) -> Bool {
        guard let leg2 = pinned.transferLeg, let userPoint else { return false }
        let distToLeg2 = userPoint.distanceMeters(to: leg2.boardingPoint)
        let distToLeg1 = userPoint.distanceMeters(to: pinned.boardingPoint)
        return distToLeg2 <= 250.0 && (distToLeg1 > 500.0 || distToLeg2 * 2.5 < distToLeg1)
    }

    /// Combines two leg fares for a 1-transfer route. Only sums when BOTH legs have valid positive fares.
    static func combineTransferFares(leg1Fare: Double?, leg2Fare: Double?) -> (fare: Double?, isEstimated: Bool) {
        guard let f1 = leg1Fare, f1 > 0, let f2 = leg2Fare, f2 > 0 else {
            return (nil, false)
        }
        let total = ((f1 + f2) * 100).rounded() / 100
        return (total, true)
    }

    /// Sorts non-pinned radar candidates according to `RouteSortMode` (`.fastest` vs `.cheapest`).
    /// In `.cheapest` mode:
    /// - Tier 1: routes with a catchable arrival waiting <= 25 min
    /// - Tier 2: routes waiting > 25 min, all missed, or no live ETA
    /// Within each tier: lower fare first (known fare before `nil`); if fare diff <= $0.5, faster total time wins.
    static func sortRadarCandidates(
        _ candidates: [RadarCandidate],
        sortMode: RouteSortMode,
        sortStrategy: SortStrategy,
        at now: Date
    ) -> [RadarCandidate] {
        switch sortMode {
        case .fastest:
            switch sortStrategy {
            case .fastestHome:
                return candidates.sorted {
                    $0.estimatedTotalMinutes(at: now) < $1.estimatedTotalMinutes(at: now)
                }
            case .soonestBus:
                return candidates.sorted { lhs, rhs in
                    let lMin = lhs.primaryCatchableArrival(at: now)?.minutesFrom(now) ?? 999
                    let rMin = rhs.primaryCatchableArrival(at: now)?.minutesFrom(now) ?? 999
                    if lMin != rMin { return lMin < rMin }
                    return lhs.estimatedTotalMinutes(at: now) < rhs.estimatedTotalMinutes(at: now)
                }
            }

        case .cheapest:
            func isReasonablyCatchable(_ c: RadarCandidate) -> Bool {
                guard let first = c.primaryCatchableArrival(at: now) else { return false }
                return first.minutesFrom(now) <= 25
            }

            return candidates.sorted { lhs, rhs in
                let lTier1 = isReasonablyCatchable(lhs)
                let rTier1 = isReasonablyCatchable(rhs)
                if lTier1 != rTier1 {
                    return lTier1 && !rTier1
                }
                return compareByFareThenTime(lhs, rhs, at: now)
            }
        }
    }

    /// Sorts pinned routes: transfer relay first; in `.cheapest` mode orders by fare ascending (tie-break <= $0.5 by time).
    static func sortPinnedCandidates(
        _ candidates: [RadarCandidate],
        sortMode: RouteSortMode,
        at now: Date
    ) -> [RadarCandidate] {
        candidates.sorted { lhs, rhs in
            if lhs.isTransferRelay != rhs.isTransferRelay {
                return lhs.isTransferRelay && !rhs.isTransferRelay
            }
            if sortMode == .cheapest {
                return compareByFareThenTime(lhs, rhs, at: now)
            }
            if abs(lhs.walkToStopMeters - rhs.walkToStopMeters) > 250 {
                return lhs.walkToStopMeters < rhs.walkToStopMeters
            }
            let lMin = lhs.primaryCatchableArrival(at: now)?.minutesFrom(now) ?? 999
            let rMin = rhs.primaryCatchableArrival(at: now)?.minutesFrom(now) ?? 999
            return lMin < rMin
        }
    }

    private static func compareByFareThenTime(_ lhs: RadarCandidate, _ rhs: RadarCandidate, at now: Date) -> Bool {
        switch (lhs.fare, rhs.fare) {
        case let (lf?, rf?):
            if abs(lf - rf) <= 0.5 {
                return lhs.estimatedTotalMinutes(at: now) < rhs.estimatedTotalMinutes(at: now)
            }
            return lf < rf
        case (_?, nil):
            return true
        case (nil, _?):
            return false
        case (nil, nil):
            return lhs.estimatedTotalMinutes(at: now) < rhs.estimatedTotalMinutes(at: now)
        }
    }

    private func fetchPinnedCandidates(
        _ pinnedRoutes: [PinnedRoute],
        userPoint: GeoPoint?,
        destination: SavedDestination?,
        walkSpeed: Double,
        sortMode: RouteSortMode,
        now: Date
    ) async -> [RadarCandidate] {
        guard !pinnedRoutes.isEmpty else { return [] }

        let collected: [RadarCandidate] = await withTaskGroup(of: RadarCandidate.self) { group in
            for pinned in pinnedRoutes {
                group.addTask {
                    // Case A: Auto-Relay at Transfer Stop (already arrived at Leg 2 boarding stop!)
                    if let leg2 = pinned.transferLeg, self.isAtTransferHub(pinned: pinned, userPoint: userPoint) {
                        let leg2Arrivals = await self.etaClient.fetchArrivals(for: leg2)
                        let leg2Fare = self.indexStore.fareForStop(routeKey: leg2.routeKey, stopID: leg2.boardingStopID, at: now)
                        let walkToLeg2 = userPoint?.distanceMeters(to: leg2.boardingPoint) ?? 100.0
                        let targetPt = leg2.alightingPoint ?? destination?.coordinate
                        let rideMeters = targetPt.map { leg2.boardingPoint.distanceMeters(to: $0) } ?? 4000.0
                        let estRide = max(5.0, (rideMeters * 1.25) / 360.0)
                        let walkFrom = (leg2.alightingPoint != nil && destination != nil)
                            ? leg2.alightingPoint!.distanceMeters(to: destination!.coordinate)
                            : 0.0

                        return RadarCandidate(
                            routeKey: leg2.routeKey,
                            routeNo: leg2.routeNo,
                            operatorKind: leg2.operatorKind,
                            destinationName: leg2.alightingStopName ?? destination?.name ?? "",
                            boardingStopID: leg2.boardingStopID,
                            boardingStopName: leg2.boardingStopName,
                            alightingStopID: leg2.alightingStopID ?? "",
                            alightingStopName: leg2.alightingStopName ?? destination?.name ?? "",
                            walkToStopMeters: walkToLeg2,
                            walkFromStopMeters: walkFrom,
                            stopsBetween: 0,
                            estimatedRideMinutes: estRide,
                            arrivals: leg2Arrivals,
                            transfer: nil,
                            isPinned: true,
                            isTransferRelay: true,
                            walkSpeedMetersPerMinute: walkSpeed,
                            fare: leg2Fare,
                            isEstimatedFare: false
                        )
                    }

                    // Case B: Pinned 2-Leg Transfer Route (normal departure phase — fetch BOTH legs concurrently!)
                    if let leg2 = pinned.transferLeg {
                        async let leg1ArrivalsTask = self.etaClient.fetchArrivals(for: pinned)
                        async let leg2ArrivalsTask = self.etaClient.fetchArrivals(for: leg2)
                        let leg1Arrivals = await leg1ArrivalsTask
                        let leg2Arrivals = await leg2ArrivalsTask

                        let leg1Fare = self.indexStore.fareForStop(routeKey: pinned.routeKey, stopID: pinned.boardingStopID, at: now)
                        let leg2Fare = self.indexStore.fareForStop(routeKey: leg2.routeKey, stopID: leg2.boardingStopID, at: now)
                        let combinedFare = Self.combineTransferFares(leg1Fare: leg1Fare, leg2Fare: leg2Fare)

                        let walkTo = userPoint?.distanceMeters(to: pinned.boardingPoint) ?? 1500.0
                        let leg1End = pinned.alightingPoint ?? leg2.boardingPoint
                        let leg1Dist = pinned.boardingPoint.distanceMeters(to: leg1End)
                        let ride1 = max(4.0, (leg1Dist * 1.25) / 360.0)

                        let transferWalk = leg1End.distanceMeters(to: leg2.boardingPoint)
                        let transferWalkMin = (transferWalk * AppConstants.detourMultiplier) / walkSpeed

                        let leg2End = leg2.alightingPoint ?? destination?.coordinate
                        let leg2Dist = leg2End.map { leg2.boardingPoint.distanceMeters(to: $0) } ?? 4000.0
                        let ride2 = max(4.0, (leg2Dist * 1.25) / 360.0)

                        let walkFrom = (leg2.alightingPoint != nil && destination != nil)
                            ? leg2.alightingPoint!.distanceMeters(to: destination!.coordinate)
                            : 0.0

                        let transferInfo = TransferLegInfo(
                            secondRouteNo: leg2.routeNo,
                            secondOperatorKind: leg2.operatorKind,
                            transferStopName: pinned.alightingStopName ?? leg2.boardingStopName,
                            transferWalkMeters: transferWalk,
                            secondStopsBetween: 0,
                            secondArrivals: leg2Arrivals
                        )

                        return RadarCandidate(
                            routeKey: pinned.routeKey,
                            routeNo: pinned.routeNo,
                            operatorKind: pinned.operatorKind,
                            destinationName: leg2.alightingStopName ?? destination?.name ?? "",
                            boardingStopID: pinned.boardingStopID,
                            boardingStopName: pinned.boardingStopName,
                            alightingStopID: leg2.alightingStopID ?? "",
                            alightingStopName: leg2.alightingStopName ?? destination?.name ?? "",
                            walkToStopMeters: walkTo,
                            walkFromStopMeters: walkFrom,
                            stopsBetween: 0,
                            estimatedRideMinutes: ride1 + transferWalkMin + 6.0 + ride2,
                            arrivals: leg1Arrivals,
                            transfer: transferInfo,
                            isPinned: true,
                            isTransferRelay: false,
                            walkSpeedMetersPerMinute: walkSpeed,
                            fare: combinedFare.fare,
                            isEstimatedFare: combinedFare.isEstimated
                        )
                    }

                    // Case C: Direct Pinned Route
                    let arrivals = await self.etaClient.fetchArrivals(for: pinned)
                    let directFare = self.indexStore.fareForStop(routeKey: pinned.routeKey, stopID: pinned.boardingStopID, at: now)
                    let walkTo = userPoint?.distanceMeters(to: pinned.boardingPoint) ?? 1500.0
                    let endPt = pinned.alightingPoint ?? destination?.coordinate
                    let rideDist = endPt.map { pinned.boardingPoint.distanceMeters(to: $0) } ?? 5000.0
                    let estRide = max(5.0, (rideDist * 1.25) / 360.0)
                    let walkFrom = (pinned.alightingPoint != nil && destination != nil)
                        ? pinned.alightingPoint!.distanceMeters(to: destination!.coordinate)
                        : 0.0
                    let stopsCount: Int
                    if let bSeq = pinned.boardingStopSeq, let aSeq = pinned.alightingStopSeq, aSeq > bSeq {
                        stopsCount = aSeq - bSeq
                    } else {
                        stopsCount = 0
                    }

                    return RadarCandidate(
                        routeKey: pinned.routeKey,
                        routeNo: pinned.routeNo,
                        operatorKind: pinned.operatorKind,
                        destinationName: pinned.alightingStopName ?? destination?.name ?? "",
                        boardingStopID: pinned.boardingStopID,
                        boardingStopName: pinned.boardingStopName,
                        alightingStopID: pinned.alightingStopID ?? "",
                        alightingStopName: pinned.alightingStopName ?? destination?.name ?? "",
                        walkToStopMeters: walkTo,
                        walkFromStopMeters: walkFrom,
                        stopsBetween: stopsCount,
                        estimatedRideMinutes: estRide,
                        arrivals: arrivals,
                        transfer: nil,
                        isPinned: true,
                        isTransferRelay: false,
                        walkSpeedMetersPerMinute: walkSpeed,
                        fare: directFare,
                        isEstimatedFare: false
                    )
                }
            }
            var list: [RadarCandidate] = []
            for await item in group {
                list.append(item)
            }
            return list
        }

        return Self.sortPinnedCandidates(collected, sortMode: sortMode, at: now)
    }

    private func estimateRideMinutes(match: DirectRouteMatch) -> Double {
        estimateLegRideMinutes(
            route: match.route,
            fromStop: match.boardingStop,
            toStop: match.alightingStop,
            stopsBetween: match.stopsBetween,
            totalStops: match.totalRouteStops
        )
    }

    private func estimateLegRideMinutes(
        route: BusRouteRecord,
        fromStop: BusStopRecord,
        toStop: BusStopRecord,
        stopsBetween: Int,
        totalStops: Int
    ) -> Double {
        if let fullJT = route.journeyMinutes, fullJT > 0, totalStops > 1 {
            let ratio = min(1.0, Double(stopsBetween) / Double(totalStops - 1))
            return max(4.0, fullJT * ratio)
        }
        // Fallback: distance-based + per-stop dwell heuristic (~22 km/h average HK urban bus speed)
        let stopToStopMeters = fromStop.point.distanceMeters(to: toStop.point) * 1.25
        let driveMin = stopToStopMeters / 360.0
        let stopDwell = Double(stopsBetween) * 0.65
        return max(4.0, driveMin + stopDwell)
    }
}
