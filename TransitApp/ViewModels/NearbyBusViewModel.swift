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
    @Published var radiusMeters: Double = 200.0
    @Published var viewMode: NearbyViewMode = .byRoute
    @Published var searchQuery: String = ""
    @Published var hideNoService: Bool = true
    @Published var rows: [NearbyRouteRow] = []
    @Published var hkSearchResults: [HKWideRouteSearchResult] = []
    @Published var isSearchingHK: Bool = false
    @Published var lastUserLocation: GeoPoint? = nil
    @Published var isLoading: Bool = false
    @Published var loadingItemIDs: Set<String> = []
    @Published var updatedAt: Date = Date()
    @Published var statusNote: String? = nil

    private var lastFetchedAt: Date? = nil
    private var lastFetchedRadius: Double = 200.0
    private var rawItems: [NearbyRouteItem] = []
    private var arrivalsByItemID: [String: [BusArrival]] = [:]
    private var loadedItemIDs = Set<String>()
    private var ctbLazyLimit: Int = 12
    private var loadTask: Task<Void, Never>? = nil
    private var loadGeneration: Int = 0
    private var searchFetchTask: Task<Void, Never>? = nil

    private let locationProvider = LocationProvider()
    private let etaClient = BusETAClient.shared
    private let indexStore = BusIndexStore.shared

    var isHKSearchActive: Bool {
        !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var filteredRows: [NearbyRouteRow] {
        let base = hideNoService ? rows.filter { !$0.arrivals.isEmpty } : rows
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return base }
        return base.filter { row in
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

        // Cancel any in-flight fetch so radius changes or manual refresh are never silently dropped.
        loadTask?.cancel()
        loadGeneration += 1
        let gen = loadGeneration
        let targetRadius = radiusMeters
        isLoading = true
        statusNote = nil
        ctbLazyLimit = 12

        let task = Task {
            let locRes = await self.locationProvider.fetchCurrentLocation(timeoutSeconds: 4.0)
            guard !Task.isCancelled && gen == self.loadGeneration else { return }

            guard let userPoint = locRes.point else {
                self.statusNote = "無法取得定位，請檢查定位權限"
                self.isLoading = false
                return
            }
            self.lastUserLocation = userPoint

            let items = self.indexStore.findNearbyRoutes(around: userPoint, radiusMeters: targetRadius)
            guard !Task.isCancelled && gen == self.loadGeneration else { return }

            self.rawItems = items
            self.arrivalsByItemID = [:]
            self.loadedItemIDs = []
            self.updatedAt = Date()
            self.lastFetchedAt = Date()
            self.lastFetchedRadius = targetRadius

            if items.isEmpty {
                self.statusNote = "附近 \(Int(targetRadius))m 內暫無九巴或城巴站點"
                self.rows = []
                self.isLoading = false
                return
            }

            // 1. Batch-fetch ALL KMB stops with bounded concurrency (max 6 simultaneous requests)
            let uniqueKMBStopIDs = Array(Set(items.compactMap(\.kmbStopID)))
            var kmbBatchesByStop: [String: [String: [BusArrival]]] = [:]
            let maxConcurrent = 6
            await withTaskGroup(of: (String, [String: [BusArrival]]).self) { group in
                var index = 0
                for _ in 0..<min(maxConcurrent, uniqueKMBStopIDs.count) {
                    let sid = uniqueKMBStopIDs[index]
                    index += 1
                    group.addTask {
                        let batch = await self.etaClient.fetchKMBStopETABatch(stopID: sid)
                        return (sid, batch)
                    }
                }
                for await (sid, batch) in group {
                    kmbBatchesByStop[sid] = batch
                    if index < uniqueKMBStopIDs.count && !Task.isCancelled {
                        let nextSID = uniqueKMBStopIDs[index]
                        index += 1
                        group.addTask {
                            let nextBatch = await self.etaClient.fetchKMBStopETABatch(stopID: nextSID)
                            return (nextSID, nextBatch)
                        }
                    }
                }
            }

            guard !Task.isCancelled && gen == self.loadGeneration else { return }

            // Populate KMB arrivals for all KMB & joint routes
            for item in items {
                if let ksid = item.kmbStopID, let stopBatch = kmbBatchesByStop[ksid] {
                    let bound = item.route.boundKMB ?? ""
                    let key = "\(item.route.routeNo.uppercased())|\(bound)|\(item.route.serviceType)"
                    let kmbList = stopBatch[key] ?? []
                    self.arrivalsByItemID[item.id] = kmbList
                    if item.route.operatorKind == .kmb {
                        self.loadedItemIDs.insert(item.id)
                    }
                }
            }

            // 2. Immediately fetch CTB ETAs for ALL joint routes + first `ctbLazyLimit` (12) pure-CTB routes
            let jointCTBItems = items.filter { $0.route.operatorKind == .joint && $0.ctbStopID != nil }
            let pureCTBItems = items.filter { $0.route.operatorKind == .ctb && $0.ctbStopID != nil }
            let initialCTBTargets = jointCTBItems + Array(pureCTBItems.prefix(self.ctbLazyLimit))

            await self.fetchAndMergeCTB(for: initialCTBTargets)
            guard !Task.isCancelled && gen == self.loadGeneration else { return }

            self.rebuildRows()
            self.isLoading = false
        }
        loadTask = task
        await task.value
    }

    /// Debounced (200ms) full-Hong-Kong offline SQLite route search across all ~3,760 routes.
    func handleSearchQueryChanged(_ query: String) {
        searchFetchTask?.cancel()
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            hkSearchResults = []
            isSearchingHK = false
            return
        }

        isSearchingHK = true
        let loc = lastUserLocation ?? AppGroupStore.shared.loadLastLocation()
        searchFetchTask = Task {
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard !Task.isCancelled else { return }
            let results = await Task.detached(priority: .userInitiated) { [indexStore] in
                indexStore.searchAllRoutesHKWide(query: q, userLocation: loc, limit: 50)
            }.value
            guard !Task.isCancelled else { return }
            self.hkSearchResults = results
            self.isSearchingHK = false
        }
    }

    func loadCTBForItem(_ item: NearbyRouteItem) async {
        guard !loadedItemIDs.contains(item.id),
              !loadingItemIDs.contains(item.id),
              item.ctbStopID != nil else { return }
        loadingItemIDs.insert(item.id)
        await fetchAndMergeCTB(for: [item])
        loadingItemIDs.remove(item.id)
        rebuildRows()
    }

    func loadMoreCTB() async {
        let remaining = rawItems.filter { !loadedItemIDs.contains($0.id) && $0.ctbStopID != nil }
        guard !remaining.isEmpty else { return }
        await fetchAndMergeCTB(for: Array(remaining.prefix(12)))
        rebuildRows()
    }

    private func fetchAndMergeCTB(for targets: [NearbyRouteItem]) async {
        let validTargets = targets.filter { $0.ctbStopID != nil }
        guard !validTargets.isEmpty else { return }
        let maxConcurrent = 6
        await withTaskGroup(of: (String, [BusArrival]).self) { group in
            var index = 0
            for _ in 0..<min(maxConcurrent, validTargets.count) {
                let item = validTargets[index]
                index += 1
                if let csid = item.ctbStopID {
                    group.addTask {
                        let ctbList = await self.etaClient.fetchCTBArrivals(
                            stopID: csid,
                            routeNo: item.route.routeNo,
                            expectedBound: item.route.boundCTB
                        )
                        return (item.id, ctbList)
                    }
                }
            }
            for await (itemID, ctbList) in group {
                let existing = arrivalsByItemID[itemID] ?? []
                arrivalsByItemID[itemID] = etaClient.mergeArrivals(existing + ctbList)
                loadedItemIDs.insert(itemID)
                if index < validTargets.count && !Task.isCancelled {
                    let nextItem = validTargets[index]
                    index += 1
                    if let csid = nextItem.ctbStopID {
                        group.addTask {
                            let nextList = await self.etaClient.fetchCTBArrivals(
                                stopID: csid,
                                routeNo: nextItem.route.routeNo,
                                expectedBound: nextItem.route.boundCTB
                            )
                            return (nextItem.id, nextList)
                        }
                    }
                }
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
