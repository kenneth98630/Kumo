import Foundation
import Combine
import SwiftUI

enum NearbyViewMode: String, CaseIterable, Identifiable {
    case byRoute
    case byStop

    var id: String { rawValue }

    var label: String {
        switch self {
        case .byRoute: return "按路線"
        case .byStop: return "按車站"
        }
    }
}

struct NearbyRouteRow: Identifiable, Equatable {
    var id: String { item.id }
    let item: NearbyRouteItem
    let arrivals: [BusArrival]
    let etaLoaded: Bool
    let walkSpeedMetersPerMinute: Double

    var walkMinutes: Int {
        let adjusted = item.distanceMeters * AppConstants.detourMultiplier
        let speed = max(40.0, walkSpeedMetersPerMinute)
        return max(1, Int(ceil(adjusted / speed)))
    }

    func displayArrivals(at now: Date) -> (primary: BusArrival?, secondary: [BusArrival], missedFirst: BusArrival?, allMissed: Bool) {
        let w = walkMinutes
        let missed = arrivals.filter { $0.minutesFrom(now) < w }
        let catchable = arrivals.filter { $0.minutesFrom(now) >= w }
        if let firstCatchable = catchable.first {
            return (firstCatchable, Array(catchable.dropFirst().prefix(2)), missed.first, false)
        }
        if let fallback = missed.first {
            return (fallback, Array(missed.dropFirst().prefix(2)), fallback, true)
        }
        return (nil, [], nil, false)
    }
}

struct NearbyStopGroup: Identifiable {
    var id: String { stop.id }
    let stop: BusStopRecord
    let distanceMeters: Double
    let rows: [NearbyRouteRow]
}

@MainActor
final class NearbyBusViewModel: ObservableObject {
    @Published var radiusMeters: Double = 350.0
    @Published var viewMode: NearbyViewMode = .byRoute
    @Published var searchQuery: String = ""
    @Published var rows: [NearbyRouteRow] = []
    @Published var isLoading: Bool = false
    @Published var updatedAt: Date = Date()
    @Published var statusNote: String? = nil

    private var lastFetchedAt: Date? = nil
    private var lastFetchedRadius: Double = 350.0
    private var rawItems: [NearbyRouteItem] = []
    private var arrivalsByItemID: [String: [BusArrival]] = [:]
    private var loadedItemIDs = Set<String>()
    private var ctbLazyLimit: Int = 12
    private var searchFetchTask: Task<Void, Never>? = nil

    private let locationProvider = LocationProvider()
    private let etaClient = BusETAClient.shared
    private let indexStore = BusIndexStore.shared

    var filteredRows: [NearbyRouteRow] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return rows }
        return rows.filter { row in
            row.item.route.routeNo.localizedCaseInsensitiveContains(q) ||
            row.item.route.destZh.localizedCaseInsensitiveContains(q) ||
            row.item.boardingStop.nameZh.localizedCaseInsensitiveContains(q)
        }
    }

    var stopGroups: [NearbyStopGroup] {
        let grouped = Dictionary(grouping: filteredRows) { $0.item.boardingStop.id }
        return grouped.compactMap { (_, list) -> NearbyStopGroup? in
            guard let first = list.first else { return nil }
            return NearbyStopGroup(
                stop: first.item.boardingStop,
                distanceMeters: first.item.distanceMeters,
                rows: list
            )
        }.sorted { $0.distanceMeters < $1.distanceMeters }
    }

    var hasMoreUnloadedCTB: Bool {
        filteredRows.contains { !$0.etaLoaded && $0.item.ctbStopID != nil }
    }

    /// Refreshes nearby routes with a 25-second in-memory cache to avoid redundant network bursts
    /// when rapidly switching between Radar and Nearby tabs.
    func loadIfNeeded(force: Bool = false) async {
        if !force,
           let last = lastFetchedAt,
           Date().timeIntervalSince(last) < 25.0,
           lastFetchedRadius == radiusMeters,
           !rawItems.isEmpty {
            rebuildRows()
            return
        }

        guard !isLoading else { return }
        isLoading = true
        statusNote = nil
        ctbLazyLimit = 12

        let locRes = await locationProvider.fetchCurrentLocation(timeoutSeconds: 4.0)
        guard let userPoint = locRes.point else {
            statusNote = "無法取得定位，請檢查定位權限"
            isLoading = false
            return
        }

        let items = indexStore.findNearbyRoutes(around: userPoint, radiusMeters: radiusMeters)
        self.rawItems = items
        self.arrivalsByItemID = [:]
        self.loadedItemIDs = []
        self.updatedAt = Date()
        self.lastFetchedAt = Date()
        self.lastFetchedRadius = radiusMeters

        if items.isEmpty {
            statusNote = "附近 \(Int(radiusMeters))m 內暫無九巴或城巴站點"
            self.rows = []
            self.isLoading = false
            return
        }

        // 1. Batch-fetch ALL KMB stops in 1 call per unique stop_id (fast & polite!)
        let uniqueKMBStopIDs = Array(Set(items.compactMap(\.kmbStopID)))
        var kmbBatchesByStop: [String: [String: [BusArrival]]] = [:]
        await withTaskGroup(of: (String, [String: [BusArrival]]).self) { group in
            for sid in uniqueKMBStopIDs {
                group.addTask {
                    let batch = await self.etaClient.fetchKMBStopETABatch(stopID: sid)
                    return (sid, batch)
                }
            }
            for await (sid, batch) in group {
                kmbBatchesByStop[sid] = batch
            }
        }

        // Populate KMB arrivals for all KMB & joint routes
        for item in items {
            if let ksid = item.kmbStopID, let stopBatch = kmbBatchesByStop[ksid] {
                let bound = item.route.boundKMB ?? ""
                let key = "\(item.route.routeNo.uppercased())|\(bound)|\(item.route.serviceType)"
                let kmbList = stopBatch[key] ?? []
                arrivalsByItemID[item.id] = kmbList
                if item.route.operatorKind == .kmb {
                    loadedItemIDs.insert(item.id)
                }
            }
        }

        // 2. Immediately fetch CTB ETAs for ALL joint routes (so Citybus departures on joint routes are never missed!)
        //    + first `ctbLazyLimit` (12) pure-CTB routes!
        let jointCTBItems = items.filter { $0.route.operatorKind == .joint && $0.ctbStopID != nil }
        let pureCTBItems = items.filter { $0.route.operatorKind == .ctb && $0.ctbStopID != nil }
        let initialCTBTargets = jointCTBItems + Array(pureCTBItems.prefix(ctbLazyLimit))

        await fetchAndMergeCTB(for: initialCTBTargets)

        rebuildRows()
        self.isLoading = false
    }

    /// Immediately prioritizes fetching ETAs for CTB routes matching the search query
    /// (bypassing the initial 12-route lazy cap).
    func handleSearchQueryChanged(_ query: String) {
        searchFetchTask?.cancel()
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }

        let unloadedMatchingCTB = rawItems.filter { item in
            guard !loadedItemIDs.contains(item.id), item.ctbStopID != nil else { return false }
            return item.route.routeNo.localizedCaseInsensitiveContains(q) ||
                item.route.destZh.localizedCaseInsensitiveContains(q) ||
                item.boardingStop.nameZh.localizedCaseInsensitiveContains(q)
        }
        guard !unloadedMatchingCTB.isEmpty else { return }

        searchFetchTask = Task {
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard !Task.isCancelled else { return }
            await fetchAndMergeCTB(for: Array(unloadedMatchingCTB.prefix(16)))
            rebuildRows()
        }
    }

    func loadMoreCTB() async {
        let remaining = rawItems.filter { !loadedItemIDs.contains($0.id) && $0.ctbStopID != nil }
        guard !remaining.isEmpty else { return }
        await fetchAndMergeCTB(for: Array(remaining.prefix(12)))
        rebuildRows()
    }

    private func fetchAndMergeCTB(for targets: [NearbyRouteItem]) async {
        guard !targets.isEmpty else { return }
        await withTaskGroup(of: (String, [BusArrival]).self) { group in
            for item in targets {
                guard let csid = item.ctbStopID else { continue }
                group.addTask {
                    let ctbList = await self.etaClient.fetchCTBArrivals(
                        stopID: csid,
                        routeNo: item.route.routeNo,
                        expectedBound: item.route.boundCTB
                    )
                    return (item.id, ctbList)
                }
            }
            for await (itemID, ctbList) in group {
                let existing = arrivalsByItemID[itemID] ?? []
                arrivalsByItemID[itemID] = etaClient.mergeArrivals(existing + ctbList)
                loadedItemIDs.insert(itemID)
            }
        }
    }

    private func rebuildRows() {
        let now = Date()
        let walkSpeed = AppGroupStore.shared.loadPreferences().walkingPace.metersPerMinute
        let built = rawItems.map { item in
            NearbyRouteRow(
                item: item,
                arrivals: arrivalsByItemID[item.id] ?? [],
                etaLoaded: loadedItemIDs.contains(item.id),
                walkSpeedMetersPerMinute: walkSpeed
            )
        }

        // Sort: routes with live ETAs first (by soonest catchable ETA), then by walking distance
        self.rows = built.sorted { lhs, rhs in
            let lHas = !lhs.arrivals.isEmpty
            let rHas = !rhs.arrivals.isEmpty
            if lHas != rHas { return lHas && !rHas }
            if lHas && rHas {
                let lDisp = lhs.displayArrivals(at: now)
                let rDisp = rhs.displayArrivals(at: now)
                let lMin = lDisp.primary?.minutesFrom(now) ?? 999
                let rMin = rDisp.primary?.minutesFrom(now) ?? 999
                if lMin != rMin { return lMin < rMin }
            }
            return lhs.item.distanceMeters < rhs.item.distanceMeters
        }
    }
}
