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
        let searchRadius = max(prefs.walkRadiusMeters, 700.0)
        let isAirportTrip = BusRouteFilter.isInAirportZone(userPoint) || BusRouteFilter.isInAirportZone(destination.coordinate)

        var directMatches: [DirectRouteMatch] = []
        var transferMatches: [TransferRouteMatch] = []

        if !alreadyAtDestination {
            do {
                directMatches = try indexStore.findDirectRoutes(
                    from: userPoint,
                    to: destination.coordinate,
                    radiusMeters: searchRadius,
                    blockedRoutes: blockedSet
                )
                // Always evaluate up to 18 diverse 1-transfer candidates alongside direct routes
                // so cross-operator trunk transfers (e.g. 961 -> 788) enter live Leg 1 + Leg 2 ETA verification.
                transferMatches = try indexStore.findOneTransferRoutes(
                    from: userPoint,
                    to: destination.coordinate,
                    radiusMeters: searchRadius,
                    blockedRoutes: blockedSet,
                    maxResults: 18
                )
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
                statusMessage: "附近 \(Int(searchRadius))m 暫無直達或轉乘路線",
                indexVersion: indexMeta?.version,
                distantPinnedCount: distantPinnedCount,
                queriedRouteCount: 0,
                liveRouteCount: 0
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

        // Prioritize serviceType == "1" first in shortlist while keeping up to 16 candidates
        // so special serviceTypes can also fetch ETAs and be smartly merged AFTER ETA retrieval.
        let shortlistedDirect = dedupedDirectMatches
            .sorted { lhs, rhs in
                let d1 = userPoint.distanceMeters(to: lhs.boardingStop.point) + Double(lhs.stopsBetween) * 180.0
                let d2 = userPoint.distanceMeters(to: rhs.boardingStop.point) + Double(rhs.stopsBetween) * 180.0
                if abs(d1 - d2) < 120, lhs.route.serviceType != rhs.route.serviceType {
                    return lhs.route.serviceType == "1"
                }
                return d1 < d2
            }
            .prefix(16)

        // Pre-fetch KMB stop-eta batches ONCE per unique KMB boarding stop across all direct + transfer Leg-1 candidates!
        // E.g. at On Ting Estate, 1 HTTP call instantly filters out dead 260B/259S/960B and avoids wasting Leg-2 requests.
        let uniqueKMBBoardStops = Array(Set(
            shortlistedDirect.compactMap(\.kmbBoardingStopID) +
            dedupedTransferMatches.compactMap(\.firstLeg.kmbBoardingStopID)
        ))
        var kmbBatchesByStop: [String: [String: [BusArrival]]] = [:]
        if !uniqueKMBBoardStops.isEmpty {
            await withTaskGroup(of: (String, [String: [BusArrival]]).self) { group in
                for sid in uniqueKMBBoardStops {
                    group.addTask {
                        let batch = await self.etaClient.fetchKMBStopETABatch(stopID: sid)
                        return (sid, batch)
                    }
                }
                for await (sid, batch) in group {
                    kmbBatchesByStop[sid] = batch
                }
            }
        }
        let kmbBatchSnapshot = kmbBatchesByStop

        // Fetch Pinned + Direct + 1-Transfer ETAs concurrently (reusing pre-fetched KMB stop batches!)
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
                    var combinedETAs: [BusArrival] = []
                    if let ksid = match.kmbBoardingStopID, let stopBatch = kmbBatchSnapshot[ksid] {
                        let kmbList = self.etaClient.extractFromKMBStopBatch(
                            stopBatch,
                            routeNo: match.route.routeNo,
                            expectedBound: match.route.boundKMB,
                            serviceTypes: [match.route.serviceType]
                        )
                        combinedETAs.append(contentsOf: kmbList)
                    }
                    if let csid = match.ctbBoardingStopID {
                        let ctbList = await self.etaClient.fetchCTBArrivals(
                            stopID: csid,
                            routeNo: match.route.routeNo,
                            expectedBound: match.route.boundCTB
                        )
                        combinedETAs.append(contentsOf: ctbList)
                    }
                    let arrivals = self.etaClient.mergeArrivals(combinedETAs)
                    let walkTo = userPoint.distanceMeters(to: match.boardingStop.point)
                    let walkFrom = destination.coordinate.distanceMeters(to: match.alightingStop.point)
                    let rideMins = BusRouteFilter.estimatedRideMinutes(
                        from: match.boardingStop.point,
                        to: match.alightingStop.point,
                        stopCount: match.stopsBetween
                    )
                    let boundKey = match.route.boundKMB ?? match.route.boundCTB ?? ""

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
                        isEstimatedFare: false,
                        serviceType: match.route.serviceType,
                        boundKey: boundKey
                    )
                }
            }

            for tMatch in dedupedTransferMatches {
                group.addTask {
                    let leg1Bound = tMatch.firstLeg.route.boundKMB ?? tMatch.firstLeg.route.boundCTB
                    let leg1Types = self.indexStore.serviceTypesServingSegment(
                        routeNo: tMatch.firstLeg.route.routeNo,
                        bound: leg1Bound,
                        boardingStopID: tMatch.firstLeg.boardingStop.id,
                        alightingStopID: tMatch.transferAlightStop.id
                    )

                    var leg1Raw: [BusArrival] = []
                    if let ksid = tMatch.firstLeg.kmbBoardingStopID, let stopBatch = kmbBatchSnapshot[ksid] {
                        leg1Raw.append(contentsOf: self.etaClient.extractFromKMBStopBatch(
                            stopBatch,
                            routeNo: tMatch.firstLeg.route.routeNo,
                            expectedBound: tMatch.firstLeg.route.boundKMB,
                            serviceTypes: leg1Types
                        ))
                    }
                    if let csid = tMatch.firstLeg.ctbBoardingStopID {
                        let ctbList = await self.etaClient.fetchCTBArrivals(
                            stopID: csid,
                            routeNo: tMatch.firstLeg.route.routeNo,
                            expectedBound: tMatch.firstLeg.route.boundCTB
                        )
                        leg1Raw.append(contentsOf: ctbList)
                    }
                    let arrivals = self.etaClient.mergeArrivals(leg1Raw)

                    // Strictly verify Leg 2 live ETA ONLY when Leg 1 actually has live departures!
                    let leg2Arrivals: [BusArrival]
                    if !arrivals.isEmpty {
                        let leg2Bound = tMatch.secondRoute.boundKMB ?? tMatch.secondRoute.boundCTB
                        let leg2Types = self.indexStore.serviceTypesServingSegment(
                            routeNo: tMatch.secondRoute.routeNo,
                            bound: leg2Bound,
                            boardingStopID: tMatch.transferBoardStop.id,
                            alightingStopID: tMatch.finalAlightStop.id
                        )
                        leg2Arrivals = await self.etaClient.fetchArrivalsForTransferSecondLeg(
                            route: tMatch.secondRoute,
                            kmbStopID: tMatch.secondKMBBoardStopID,
                            ctbStopID: tMatch.secondCTBBoardStopID,
                            serviceTypes: leg2Types
                        )
                    } else {
                        leg2Arrivals = []
                    }

                    let walkTo = userPoint.distanceMeters(to: tMatch.firstLeg.boardingStop.point)
                    let walkFrom = destination.coordinate.distanceMeters(to: tMatch.finalAlightStop.point)
                    let ride1 = BusRouteFilter.estimatedRideMinutes(
                        from: tMatch.firstLeg.boardingStop.point,
                        to: tMatch.transferAlightStop.point,
                        stopCount: tMatch.firstLeg.stopsBetween
                    )
                    let ride2 = BusRouteFilter.estimatedRideMinutes(
                        from: tMatch.transferBoardStop.point,
                        to: tMatch.finalAlightStop.point,
                        stopCount: tMatch.secondStopsBetween
                    )
                    let transferWalkMin = max(0.0, (tMatch.transferWalkMeters * AppConstants.detourMultiplier) / walkSpeed)
                    let transferWaitBuffer = 6.0
                    let totalRide = ride1 + transferWalkMin + transferWaitBuffer + ride2
                    let boundKey = tMatch.firstLeg.route.boundKMB ?? tMatch.firstLeg.route.boundCTB ?? ""

                    let transferInfo = TransferLegInfo(
                        secondRouteNo: tMatch.secondRoute.routeNo,
                        secondOperatorKind: tMatch.secondRoute.operatorKind,
                        transferStopName: tMatch.transferAlightStop.nameZh,
                        transferWalkMeters: tMatch.transferWalkMeters,
                        secondStopsBetween: tMatch.secondStopsBetween,
                        secondArrivals: leg2Arrivals,
                        secondLegNoETA: !arrivals.isEmpty && leg2Arrivals.isEmpty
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
                        isEstimatedFare: combinedTransferFare.isEstimated,
                        serviceType: tMatch.firstLeg.route.serviceType,
                        boundKey: boundKey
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
        let rawRadarCandidates = await radarTask

        // 1. Post-ETA smart merge across serviceTypes (merges all live branches serving the same segment into 1 card!)
        let mergedRadar = Self.mergeServiceTypesAfterETA(rawRadarCandidates, at: now)

        // 2. Hard filter: a candidate is live ONLY if Leg 1 has live ETA AND (if transfer) Leg 2 ALSO has live ETA!
        //    Peak-only transfers like 60X -> 118P at midday (Leg 2 empty) are demoted into hiddenNoETACandidates.
        let split = Self.partitionLiveAndNoETACandidates(mergedRadar)
        let activeRadar = split.live
        let hiddenNoETARadar = split.hidden

        // 3. Apply 4-layer sanity pruning (airport/non-commuter, stop caps, fare outlier cap, relative time & top 8)
        let prunedActiveRadar = Self.applySanityPruning(
            activeRadar,
            isAirportTrip: isAirportTrip,
            sortMode: prefs.sortMode,
            sortStrategy: prefs.sortStrategy,
            at: now
        )

        // Pinned routes ALWAYS go first (with no-ETA pinned routes placed at the bottom of the pinned block)
        let combined = pinnedCandidates + prunedActiveRadar
        let queriedCount = shortlistedDirect.count + dedupedTransferMatches.count
        let liveCount = combined.filter { !$0.arrivals.isEmpty && !($0.transfer?.secondLegNoETA ?? false) }.count

        let allKMBBatchesEmpty = !uniqueKMBBoardStops.isEmpty && kmbBatchSnapshot.values.allSatisfy(\.isEmpty)
        let statusMsg: String?
        if liveCount == 0 && queriedCount > 0 {
            statusMsg = allKMBBatchesEmpty
                ? "實時班次載入逾時，點右上角重試"
                : "附近路線目前暫無實時班次"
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
            distantPinnedCount: distantPinnedCount,
            hiddenNoETACandidates: hiddenNoETARadar,
            queriedRouteCount: queriedCount,
            liveRouteCount: liveCount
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

    /// Partitions non-pinned candidates into live vs hidden:
    /// For 1-transfer routes, BOTH Leg 1 and Leg 2 must have live ETAs (otherwise demoted to hidden with `secondLegNoETA = true`).
    static func partitionLiveAndNoETACandidates(_ candidates: [RadarCandidate]) -> (live: [RadarCandidate], hidden: [RadarCandidate]) {
        var live: [RadarCandidate] = []
        var hidden: [RadarCandidate] = []
        for c in candidates {
            let leg1Live = !c.arrivals.isEmpty
            let leg2Dead = c.transfer?.secondLegNoETA ?? false
            if leg1Live && !leg2Dead {
                live.append(c)
            } else {
                hidden.append(c)
            }
        }
        return (live, hidden)
    }

    /// Post-ETA merge across multiple `serviceType`s of the same `(routeNo, boundKey, transferSecondRouteNo)`:
    /// - Any special service (`serviceType != "1"`) with NO live ETA is dropped immediately.
    /// - When multiple live branches serve the exact same segment, merges their ETA timelines into ONE single card!
    /// - If NO `serviceType` has a live ETA, keeps only `"1"` (which will be tucked into the hidden no-ETA section).
    static func mergeServiceTypesAfterETA(_ candidates: [RadarCandidate], at now: Date) -> [RadarCandidate] {
        var grouped: [String: [RadarCandidate]] = [:]
        var order: [String] = []
        for c in candidates {
            let t2 = c.transfer?.secondRouteNo.uppercased() ?? ""
            let key = "\(c.routeNo.uppercased())|\(c.boundKey)|\(t2)"
            if grouped[key] == nil { order.append(key) }
            grouped[key, default: []].append(c)
        }

        var results: [RadarCandidate] = []
        for key in order {
            guard let group = grouped[key] else { continue }
            let liveMain = group.filter { $0.serviceType == "1" && !$0.arrivals.isEmpty }
            let liveSpecial = group.filter { $0.serviceType != "1" && !$0.arrivals.isEmpty }
            let allLive = liveMain + liveSpecial

            if !allLive.isEmpty {
                let mergedETAs = BusETAClient.shared.mergeArrivals(allLive.flatMap(\.arrivals))
                let base: RadarCandidate
                if let bestMain = liveMain.min(by: { $0.estimatedTotalMinutes(at: now) < $1.estimatedTotalMinutes(at: now) }) {
                    let mainETA = bestMain.primaryCatchableArrival(at: now)?.minutesFrom(now) ?? 999
                    if let fasterSpecial = liveSpecial.min(by: {
                        ($0.primaryCatchableArrival(at: now)?.minutesFrom(now) ?? 999) <
                        ($1.primaryCatchableArrival(at: now)?.minutesFrom(now) ?? 999)
                    }), let specETA = fasterSpecial.primaryCatchableArrival(at: now)?.minutesFrom(now),
                       specETA < mainETA {
                        base = fasterSpecial
                    } else {
                        base = bestMain
                    }
                } else {
                    base = liveSpecial.min(by: { $0.estimatedTotalMinutes(at: now) < $1.estimatedTotalMinutes(at: now) })!
                }

                results.append(
                    RadarCandidate(
                        routeKey: base.routeKey,
                        routeNo: base.routeNo,
                        operatorKind: base.operatorKind,
                        destinationName: base.destinationName,
                        boardingStopID: base.boardingStopID,
                        boardingStopName: base.boardingStopName,
                        alightingStopID: base.alightingStopID,
                        alightingStopName: base.alightingStopName,
                        walkToStopMeters: base.walkToStopMeters,
                        walkFromStopMeters: base.walkFromStopMeters,
                        stopsBetween: base.stopsBetween,
                        estimatedRideMinutes: base.estimatedRideMinutes,
                        arrivals: mergedETAs,
                        transfer: base.transfer,
                        isPinned: base.isPinned,
                        isTransferRelay: base.isTransferRelay,
                        walkSpeedMetersPerMinute: base.walkSpeedMetersPerMinute,
                        fare: base.fare,
                        isEstimatedFare: base.isEstimatedFare,
                        serviceType: base.serviceType,
                        boundKey: base.boundKey
                    )
                )
            } else if let deadMain = group.first(where: { $0.serviceType == "1" }) {
                results.append(deadMain)
            }
        }
        return results
    }

    /// 4-layer sanity pruning + sorting + top-8 curation to eliminate absurd $84 / 37-stop detours.
    static func applySanityPruning(
        _ candidates: [RadarCandidate],
        isAirportTrip: Bool,
        sortMode: RouteSortMode,
        sortStrategy: SortStrategy,
        at now: Date
    ) -> [RadarCandidate] {
        guard !candidates.isEmpty else { return [] }

        // Layer 1: Non-commuter & non-airport A/NA filter
        var pool = candidates.filter { c in
            if BusRouteFilter.isNonCommuterRoute(c.routeNo) { return false }
            if let t = c.transfer, BusRouteFilter.isNonCommuterRoute(t.secondRouteNo) { return false }
            if !isAirportTrip {
                if c.transfer != nil {
                    if BusRouteFilter.isAirportRoute(c.routeNo) { return false }
                    if let t = c.transfer, BusRouteFilter.isAirportRoute(t.secondRouteNo) { return false }
                }
            }
            return true
        }

        // For non-airport trips, if normal urban direct routes exist, filter out overpriced A/NA direct routes (> 2x urban fare)
        if !isAirportTrip {
            let urbanDirectFares = pool
                .filter { $0.transfer == nil && !BusRouteFilter.isAirportRoute($0.routeNo) }
                .compactMap(\.fare)
            if let minUrbanFare = urbanDirectFares.min() {
                pool = pool.filter { c in
                    if BusRouteFilter.isAirportRoute(c.routeNo), let f = c.fare, f > minUrbanFare * 2.0 {
                        return false
                    }
                    return true
                }
            }
        }

        // Layer 2: Stop-count sanity cap (if <= 20-stop option exists, drop > 28; always drop > 32 if shorter exists)
        let hasShortStopOption = pool.contains { $0.stopsBetween > 0 && $0.stopsBetween <= 20 }
        if hasShortStopOption {
            let trimmed = pool.filter { $0.stopsBetween <= 28 }
            if !trimmed.isEmpty { pool = trimmed }
        }
        let hasUnder32 = pool.contains { $0.stopsBetween <= 32 }
        if hasUnder32 {
            let trimmed = pool.filter { $0.stopsBetween <= 32 }
            if !trimmed.isEmpty { pool = trimmed }
        }

        // Layer 3: Fare outlier cap in `.fastest` mode (drop > max(minReasonable * 2.2, $38) when normal <= $25 exists)
        if sortMode == .fastest {
            let normalFares = pool.compactMap(\.fare).filter { $0 <= 25.0 }
            if let minNormal = normalFares.min() {
                let cap = max(minNormal * 2.2, 38.0)
                let trimmed = pool.filter { c in
                    guard let f = c.fare else { return true }
                    return f <= cap
                }
                if !trimmed.isEmpty { pool = trimmed }
            }
        }

        // Layer 3b: Transfer competitiveness — if a direct route exists, a 1-transfer route must save >= 5 min
        let directTimes = pool.filter { $0.transfer == nil }.map { $0.estimatedTotalMinutes(at: now) }
        if let fastestDirect = directTimes.min() {
            pool = pool.filter { c in
                guard c.transfer != nil else { return true }
                return c.estimatedTotalMinutes(at: now) <= fastestDirect - 5.0
            }
        }

        // Sort using active mode
        let sorted = sortRadarCandidates(pool, sortMode: sortMode, sortStrategy: sortStrategy, at: now)
        guard let best = sorted.first else { return [] }

        // Layer 4: Relative time cap + Top 8 curated cap
        let bestTime = best.estimatedTotalMinutes(at: now)
        let maxAllowedTime = bestTime + max(bestTime * 0.65, 25.0)
        let curated = sorted.filter { $0.estimatedTotalMinutes(at: now) <= maxAllowedTime }
        return Array(curated.prefix(8))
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

    /// Sorts pinned routes: transfer relay first, then live-ETA before no-ETA;
    /// in `.cheapest` mode orders by fare ascending (tie-break <= $0.5 by time).
    static func sortPinnedCandidates(
        _ candidates: [RadarCandidate],
        sortMode: RouteSortMode,
        at now: Date
    ) -> [RadarCandidate] {
        candidates.sorted { lhs, rhs in
            if lhs.isTransferRelay != rhs.isTransferRelay {
                return lhs.isTransferRelay && !rhs.isTransferRelay
            }
            let lHasETA = !lhs.arrivals.isEmpty
            let rHasETA = !rhs.arrivals.isEmpty
            if lHasETA != rHasETA {
                return lHasETA && !rHasETA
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
                        let leg2Types = self.indexStore.serviceTypesServingSegment(
                            routeNo: leg2.routeNo,
                            bound: leg2.boundKMB ?? leg2.boundCTB,
                            boardingStopID: leg2.boardingStopID,
                            alightingStopID: leg2.alightingStopID
                        )
                        let leg2Arrivals = await self.etaClient.fetchArrivals(for: leg2, serviceTypes: leg2Types)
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

                    // Case B: Pinned 2-Leg Transfer Route (normal departure phase — fetch BOTH legs with all valid branches concurrently!)
                    if let leg2 = pinned.transferLeg {
                        let leg1Types = self.indexStore.serviceTypesServingSegment(
                            routeNo: pinned.routeNo,
                            bound: pinned.boundKMB ?? pinned.boundCTB,
                            boardingStopID: pinned.boardingStopID,
                            alightingStopID: pinned.alightingStopID
                        )
                        let leg2Types = self.indexStore.serviceTypesServingSegment(
                            routeNo: leg2.routeNo,
                            bound: leg2.boundKMB ?? leg2.boundCTB,
                            boardingStopID: leg2.boardingStopID,
                            alightingStopID: leg2.alightingStopID
                        )
                        async let leg1ArrivalsTask = self.etaClient.fetchArrivals(for: pinned, serviceTypes: leg1Types)
                        async let leg2ArrivalsTask = self.etaClient.fetchArrivals(for: leg2, serviceTypes: leg2Types)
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

                    // Case C: Direct Pinned Route (merges all valid branches passing boarding -> alighting segment)
                    let directTypes = self.indexStore.serviceTypesServingSegment(
                        routeNo: pinned.routeNo,
                        bound: pinned.boundKMB ?? pinned.boundCTB,
                        boardingStopID: pinned.boardingStopID,
                        alightingStopID: pinned.alightingStopID
                    )
                    let arrivals = await self.etaClient.fetchArrivals(for: pinned, serviceTypes: directTypes)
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
