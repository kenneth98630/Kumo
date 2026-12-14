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

        guard let destination = resolvedDest.destination else {
            let snap = RadarSnapshot(
                updatedAt: now,
                userLocation: overrideLocation ?? store.loadLastLocation(),
                usedCachedLocation: false,
                destination: nil,
                isAutoSelectedDestination: false,
                candidates: [],
                statusMessage: "請先在地圖標記你的家",
                indexVersion: indexMeta?.version
            )
            store.saveSnapshot(snap, source: source)
            return snap
        }

        guard indexStore.hasLocalIndex else {
            let snap = RadarSnapshot(
                updatedAt: now,
                userLocation: overrideLocation ?? store.loadLastLocation(),
                usedCachedLocation: false,
                destination: destination,
                isAutoSelectedDestination: resolvedDest.isAuto,
                candidates: [],
                statusMessage: "尚未下載香港巴士離線索引",
                indexVersion: nil
            )
            store.saveSnapshot(snap, source: source)
            return snap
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

        guard let userPoint = currentPoint else {
            let snap = RadarSnapshot(
                updatedAt: now,
                userLocation: nil,
                usedCachedLocation: false,
                destination: destination,
                isAutoSelectedDestination: resolvedDest.isAuto,
                candidates: [],
                statusMessage: "無法取得定位，請檢查定位權限",
                indexVersion: indexMeta?.version
            )
            store.saveSnapshot(snap, source: source)
            return snap
        }

        // Check if already at destination (< 250m)
        if userPoint.distanceMeters(to: destination.coordinate) < 250 {
            let snap = RadarSnapshot(
                updatedAt: now,
                userLocation: userPoint,
                usedCachedLocation: usedCached,
                destination: destination,
                isAutoSelectedDestination: resolvedDest.isAuto,
                candidates: [],
                statusMessage: "你已經在「\(destination.name)」附近啦",
                indexVersion: indexMeta?.version
            )
            store.saveSnapshot(snap, source: source)
            return snap
        }

        let blockedSet = Set(prefs.blockedRoutes.map { $0.trimmingCharacters(in: .whitespaces).uppercased() })
        let directMatches: [DirectRouteMatch]
        let transferMatches: [TransferRouteMatch]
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
            } else {
                transferMatches = []
            }
        } catch {
            let snap = RadarSnapshot(
                updatedAt: now,
                userLocation: userPoint,
                usedCachedLocation: usedCached,
                destination: destination,
                isAutoSelectedDestination: resolvedDest.isAuto,
                candidates: [],
                statusMessage: "索引讀取失敗：\(error.localizedDescription)",
                indexVersion: indexMeta?.version
            )
            store.saveSnapshot(snap, source: source)
            return snap
        }

        guard !directMatches.isEmpty || !transferMatches.isEmpty else {
            let snap = RadarSnapshot(
                updatedAt: now,
                userLocation: userPoint,
                usedCachedLocation: usedCached,
                destination: destination,
                isAutoSelectedDestination: resolvedDest.isAuto,
                candidates: [],
                statusMessage: "附近 \(Int(prefs.walkRadiusMeters))m 暫無直達或 1 次轉乘巴士前往「\(destination.name)」",
                indexVersion: indexMeta?.version
            )
            store.saveSnapshot(snap, source: source)
            return snap
        }

        // Limit concurrent ETA calls to top geographically best routes to stay fast & polite
        let shortlistedDirect = directMatches
            .sorted {
                let d1 = userPoint.distanceMeters(to: $0.boardingStop.point) + Double($0.stopsBetween) * 180.0
                let d2 = userPoint.distanceMeters(to: $1.boardingStop.point) + Double($1.stopsBetween) * 180.0
                return d1 < d2
            }
            .prefix(10)

        let candidates: [RadarCandidate] = await withTaskGroup(of: RadarCandidate?.self) { group in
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
                        transfer: nil
                    )
                }
            }

            for tMatch in transferMatches {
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
                    let transferWalkMin = max(0.0, (tMatch.transferWalkMeters * AppConstants.detourMultiplier) / AppConstants.walkingSpeedMetersPerMinute)
                    let transferWaitBuffer = 6.0 // average transfer wait buffer
                    let totalRide = ride1 + transferWalkMin + transferWaitBuffer + ride2

                    let transferInfo = TransferLegInfo(
                        secondRouteNo: tMatch.secondRoute.routeNo,
                        secondOperatorKind: tMatch.secondRoute.operatorKind,
                        transferStopName: tMatch.transferAlightStop.nameZh,
                        transferWalkMeters: tMatch.transferWalkMeters,
                        secondStopsBetween: tMatch.secondStopsBetween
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
                        transfer: transferInfo
                    )
                }
            }

            var collected: [RadarCandidate] = []
            for await item in group {
                if let item { collected.append(item) }
            }
            return collected
        }

        // Filter out routes with zero active ETAs (service ended) unless all have none
        let activeCandidates = candidates.filter { !$0.arrivals.isEmpty }
        let finalPool = activeCandidates.isEmpty ? candidates : activeCandidates

        let sortedCandidates: [RadarCandidate]
        switch prefs.sortStrategy {
        case .fastestHome:
            sortedCandidates = finalPool.sorted {
                $0.estimatedTotalMinutes(at: now) < $1.estimatedTotalMinutes(at: now)
            }
        case .soonestBus:
            sortedCandidates = finalPool.sorted { lhs, rhs in
                let lMin = lhs.primaryCatchableArrival(at: now)?.minutesFrom(now) ?? 999
                let rMin = rhs.primaryCatchableArrival(at: now)?.minutesFrom(now) ?? 999
                if lMin != rMin { return lMin < rMin }
                return lhs.estimatedTotalMinutes(at: now) < rhs.estimatedTotalMinutes(at: now)
            }
        }

        let statusMsg: String?
        if activeCandidates.isEmpty {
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
            candidates: sortedCandidates,
            statusMessage: statusMsg,
            indexVersion: indexMeta?.version
        )
        store.saveSnapshot(snapshot, source: source)
        return snapshot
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
