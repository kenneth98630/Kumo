import Foundation
import SQLite3

struct DirectRouteMatch {
    let route: BusRouteRecord
    let boardingStop: BusStopRecord
    let alightingStop: BusStopRecord
    let kmbBoardingStopID: String?
    let ctbBoardingStopID: String?
    let stopsBetween: Int
    let totalRouteStops: Int
    let fare: Double?
}

struct TransferRouteMatch {
    let firstLeg: DirectRouteMatch
    let secondRoute: BusRouteRecord
    let transferAlightStop: BusStopRecord
    let transferBoardStop: BusStopRecord
    let secondKMBBoardStopID: String?
    let secondCTBBoardStopID: String?
    let finalAlightStop: BusStopRecord
    let transferWalkMeters: Double
    let secondStopsBetween: Int
    let secondTotalRouteStops: Int
    let secondFare: Double?
}

struct RouteStopOption: Identifiable, Hashable {
    var id: String { "\(seq)-\(stop.id)" }
    let seq: Int
    let stop: BusStopRecord
    let kmbStopID: String?
    let ctbStopID: String?
}

struct NearbyRouteItem: Identifiable, Hashable {
    var id: String { "\(route.routeKey)-\(boardingStop.id)" }
    let route: BusRouteRecord
    let boardingStop: BusStopRecord
    let kmbStopID: String?
    let ctbStopID: String?
    let distanceMeters: Double
    let seq: Int
    let fare: Double?
}

struct HKWideRouteSearchResult: Identifiable, Hashable {
    var id: String { route.routeKey }
    let route: BusRouteRecord
    let nearestStop: BusStopRecord?
    let nearestDistanceMeters: Double?
    let matchedStopName: String?
}

struct TransferRouteSuggestion: Identifiable, Hashable {
    var id: String { route.routeKey }
    let route: BusRouteRecord
    let nearestBoardStop: RouteStopOption
    let distanceFromTransferMeters: Double
    let reachesDestination: Bool
    let nearestDestStop: RouteStopOption?
}

struct IndexMetadata {
    let version: String
    let stopCount: Int
    let routeCount: Int
    let updatedAt: Date?
}

enum BusIndexError: LocalizedError {
    case databaseOpenFailed
    case invalidRemotePayload
    case indexNotReady

    var errorDescription: String? {
        switch self {
        case .databaseOpenFailed: return "無法開啟本地 SQLite 站點索引"
        case .invalidRemotePayload: return "無法解析香港巴士離線索引資料"
        case .indexNotReady: return "尚未下載巴士路線索引"
        }
    }
}

/// Low-memory SQLite3 bus stop & route index stored in the App Group shared container.
/// Keeps WidgetKit RAM usage well under iOS's 30MB limit.
final class BusIndexStore {
    static let shared = BusIndexStore()

    private let dbURL: URL
    private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private init() {
        self.dbURL = AppGroupStore.shared.sqliteDatabaseURL
    }

    /// Returns the bundled read-only `bus_index.sqlite` inside `Bundle.main` or the host `.app` bundle.
    private var bundledDatabaseURL: URL? {
        if let direct = Bundle.main.url(forResource: "bus_index", withExtension: "sqlite") {
            return direct
        }
        if Bundle.main.bundleURL.pathExtension == "appex" {
            let hostURL = Bundle.main.bundleURL
                .deletingLastPathComponent()
                .deletingLastPathComponent()
            if let hostBundle = Bundle(url: hostURL),
               let hostDB = hostBundle.url(forResource: "bus_index", withExtension: "sqlite") {
                return hostDB
            }
        }
        return nil
    }

    private var cachedResolvedDB: (url: URL, isImmutableBundle: Bool)?
    private let resolveLock = NSLock()

    /// Invalidates cached DB resolution after a manual remote sync writes a fresh writable DB.
    func invalidateResolvedDatabaseCache() {
        resolveLock.lock()
        cachedResolvedDB = nil
        resolveLock.unlock()
    }

    /// Reads the `updated_at` ISO8601 timestamp from a specific SQLite file without caching.
    private func readUpdatedAt(from url: URL, isImmutableBundle: Bool) -> Date? {
        guard let db = openSpecificReadOnlyDatabase(url: url, isImmutableBundle: isImmutableBundle) else {
            return nil
        }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT value FROM meta WHERE key = 'updated_at' LIMIT 1;", -1, &stmt, nil) == SQLITE_OK else {
            return nil
        }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW, let cStr = sqlite3_column_text(stmt, 0) else {
            return nil
        }
        let raw = String(cString: cStr)
        let f1 = ISO8601DateFormatter()
        f1.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f1.date(from: raw) { return d }
        let f2 = ISO8601DateFormatter()
        f2.formatOptions = [.withInternetDateTime]
        return f2.date(from: raw)
    }

    /// Resolves the active readable database URL by comparing `meta.updated_at` between the user-synced writable DB
    /// and the app-bundled DB, so a newer app update's pre-built index is never shadowed by a stale writable file.
    private func resolveReadableDatabase() -> (url: URL, isImmutableBundle: Bool)? {
        resolveLock.lock()
        if let cached = cachedResolvedDB, FileManager.default.fileExists(atPath: cached.url.path) {
            resolveLock.unlock()
            return cached
        }
        resolveLock.unlock()

        let hasWritable = FileManager.default.fileExists(atPath: dbURL.path)
        let bundled = bundledDatabaseURL
        let hasBundled = bundled.map { FileManager.default.fileExists(atPath: $0.path) } ?? false

        var chosen: (url: URL, isImmutableBundle: Bool)?
        if hasWritable, let bundled, hasBundled {
            let writableDate = readUpdatedAt(from: dbURL, isImmutableBundle: false) ?? .distantPast
            let bundledDate = readUpdatedAt(from: bundled, isImmutableBundle: true) ?? .distantPast
            if bundledDate >= writableDate {
                chosen = (bundled, true)
            } else {
                chosen = (dbURL, false)
            }
        } else if hasWritable {
            chosen = (dbURL, false)
        } else if let bundled, hasBundled {
            chosen = (bundled, true)
        }

        resolveLock.lock()
        cachedResolvedDB = chosen
        resolveLock.unlock()
        return chosen
    }

    /// Describes the active SQLite source ("bundled" or "writable") and file size for diagnostics.
    var activeDatabaseSourceDescription: String {
        guard let target = resolveReadableDatabase() else { return "無索引" }
        let kind = target.isImmutableBundle ? "內建預編 (immutable)" : "手動同步 (writable)"
        let sizeMB: String
        if let attrs = try? FileManager.default.attributesOfItem(atPath: target.url.path),
           let bytes = attrs[.size] as? NSNumber {
            sizeMB = String(format: "%.1f MB", bytes.doubleValue / (1024.0 * 1024.0))
        } else {
            sizeMB = "?"
        }
        return "\(kind) · \(sizeMB)"
    }

    /// Opens a specific SQLite database safely for reading.
    /// Bundled databases MUST be opened with `?immutable=1` + `SQLITE_OPEN_URI` to prevent `SQLITE_CANTOPEN`
    /// when SQLite attempts to create lock/journal files inside a read-only iOS app bundle.
    private func openSpecificReadOnlyDatabase(url: URL, isImmutableBundle: Bool) -> OpaquePointer? {
        var db: OpaquePointer?
        let rc: Int32
        if isImmutableBundle {
            var allowed = CharacterSet.urlPathAllowed
            allowed.remove(charactersIn: "?#")
            let encodedPath = url.path.addingPercentEncoding(withAllowedCharacters: allowed) ?? url.path
            let uri = "file://\(encodedPath)?immutable=1"
            rc = sqlite3_open_v2(
                uri,
                &db,
                SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_FULLMUTEX,
                nil
            )
        } else {
            rc = sqlite3_open_v2(
                url.path,
                &db,
                SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX,
                nil
            )
        }
        if rc != SQLITE_OK {
            if let db { sqlite3_close(db) }
            return nil
        }
        return db
    }

    private func openReadOnlyDatabase() -> OpaquePointer? {
        guard let target = resolveReadableDatabase() else { return nil }
        return openSpecificReadOnlyDatabase(url: target.url, isImmutableBundle: target.isImmutableBundle)
    }

    var hasLocalIndex: Bool {
        resolveReadableDatabase() != nil
    }

    func readMetadata() -> IndexMetadata? {
        guard let db = openReadOnlyDatabase() else { return nil }
        defer { sqlite3_close(db) }

        var values: [String: String] = [:]
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT key, value FROM meta", -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let k = sqlite3_column_text(stmt, 0), let v = sqlite3_column_text(stmt, 1) {
                    values[String(cString: k)] = String(cString: v)
                }
            }
        }
        sqlite3_finalize(stmt)

        guard let version = values["version"] else { return nil }
        let stopCount = Int(values["stop_count"] ?? "0") ?? 0
        let routeCount = Int(values["route_count"] ?? "0") ?? 0
        let updatedAt = values["updated_at"].flatMap { ISO8601DateFormatter().date(from: $0) }
        return IndexMetadata(version: version, stopCount: stopCount, routeCount: routeCount, updatedAt: updatedAt)
    }

    #if !WIDGET_EXTENSION
    /// Downloads hk-bus-crawling unified JSON and builds a compact KMB + CTB SQLite index atomically.
    /// Compiled ONLY into the Main App (excluded from Widget Extension to prevent 30MB OOM).
    func syncIndexFromRemote() async throws -> IndexMetadata {
        let start = Date()
        let urls = [AppConstants.hkBusIndexURL, AppConstants.hkBusIndexFallbackURL]
        var downloadedData: Data?
        var lastStatusCode = 0

        for url in urls {
            var request = URLRequest(url: url)
            request.timeoutInterval = 30
            request.setValue("TransitApp-iOS/1.0", forHTTPHeaderField: "User-Agent")
            if let (data, response) = try? await URLSession.shared.data(for: request) {
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                lastStatusCode = code
                if code == 200 {
                    downloadedData = data
                    break
                }
            }
        }

        let latency = Int(Date().timeIntervalSince(start) * 1000)

        await DebugLogger.shared.recordAPICall(
            APICallLogEntry(
                busOperator: "INDEX",
                routeNo: "ALL",
                stopID: "SQLITE",
                statusCode: lastStatusCode,
                latencyMs: latency,
                errorMessage: downloadedData != nil ? nil : "HTTP \(lastStatusCode)"
            )
        )

        guard let data = downloadedData else {
            throw BusIndexError.invalidRemotePayload
        }

        let payload = try JSONDecoder().decode(HKBusCrawlingPayload.self, from: data)
        let metadata = try buildSQLiteAtomically(from: payload)
        invalidateResolvedDatabaseCache()
        await DebugLogger.shared.recordIndexStats(
            stopCount: metadata.stopCount,
            routeCount: metadata.routeCount,
            version: metadata.version
        )
        return metadata
    }

    private func buildSQLiteAtomically(from payload: HKBusCrawlingPayload) throws -> IndexMetadata {
        let tempURL = dbURL.deletingLastPathComponent().appendingPathComponent("bus_index_tmp.sqlite")
        try? FileManager.default.removeItem(at: tempURL)

        var db: OpaquePointer?
        guard sqlite3_open_v2(tempURL.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            if let db { sqlite3_close(db) }
            throw BusIndexError.databaseOpenFailed
        }
        defer { sqlite3_close(db) }

        let schemaSQL = """
        PRAGMA synchronous = OFF;
        PRAGMA journal_mode = MEMORY;
        CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT);
        CREATE TABLE stops (
            id TEXT PRIMARY KEY,
            name_zh TEXT NOT NULL,
            name_en TEXT NOT NULL,
            lat REAL NOT NULL,
            lng REAL NOT NULL
        );
        CREATE TABLE routes (
            route_key TEXT PRIMARY KEY,
            route_no TEXT NOT NULL,
            co_csv TEXT NOT NULL,
            bound_kmb TEXT,
            bound_ctb TEXT,
            service_type TEXT NOT NULL,
            orig_zh TEXT NOT NULL,
            dest_zh TEXT NOT NULL,
            journey_mins REAL
        );
        CREATE TABLE route_stops (
            route_key TEXT NOT NULL,
            co TEXT NOT NULL,
            stop_id TEXT NOT NULL,
            seq INTEGER NOT NULL,
            fare REAL,
            fare_holiday REAL,
            PRIMARY KEY (route_key, co, seq)
        );
        CREATE INDEX idx_stops_lat_lng ON stops(lat, lng);
        CREATE INDEX idx_routes_no ON routes(route_no COLLATE NOCASE);
        CREATE INDEX idx_route_stops_stop ON route_stops(stop_id);
        CREATE INDEX idx_route_stops_route ON route_stops(route_key, co);
        CREATE INDEX idx_route_stops_route_seq ON route_stops(route_key, co, seq);
        """
        guard sqlite3_exec(db, schemaSQL, nil, nil, nil) == SQLITE_OK else {
            throw BusIndexError.databaseOpenFailed
        }
        sqlite3_exec(db, "BEGIN TRANSACTION;", nil, nil, nil)

        var usedStopIDs = Set<String>()
        var routeCount = 0

        var insertRouteStmt: OpaquePointer?
        var insertRouteStopStmt: OpaquePointer?
        guard sqlite3_prepare_v2(
            db,
            "INSERT OR REPLACE INTO routes VALUES (?,?,?,?,?,?,?,?,?)",
            -1, &insertRouteStmt, nil
        ) == SQLITE_OK,
        sqlite3_prepare_v2(
            db,
            "INSERT OR REPLACE INTO route_stops VALUES (?,?,?,?,?,?)",
            -1, &insertRouteStopStmt, nil
        ) == SQLITE_OK else {
            sqlite3_finalize(insertRouteStmt)
            sqlite3_finalize(insertRouteStopStmt)
            throw BusIndexError.databaseOpenFailed
        }

        for (routeKey, item) in payload.routeList {
            let supportedCos = item.co.filter { $0 == "kmb" || $0 == "ctb" }
            guard !supportedCos.isEmpty else { continue }

            var insertedAnyStop = false
            let faresRaw = item.fares ?? []
            let faresHolRaw = item.faresHoliday ?? []
            for co in supportedCos {
                guard let stopIDs = item.stops[co], stopIDs.count >= 2 else { continue }
                for (index, stopID) in stopIDs.enumerated() {
                    sqlite3_reset(insertRouteStopStmt)
                    sqlite3_bind_text(insertRouteStopStmt, 1, routeKey, -1, sqliteTransient)
                    sqlite3_bind_text(insertRouteStopStmt, 2, co, -1, sqliteTransient)
                    sqlite3_bind_text(insertRouteStopStmt, 3, stopID, -1, sqliteTransient)
                    sqlite3_bind_int(insertRouteStopStmt, 4, Int32(index + 1))

                    let fareVal: Double? = index < faresRaw.count ? Self.parsePositiveFare(faresRaw[index]?.value) : nil
                    if let f = fareVal {
                        sqlite3_bind_double(insertRouteStopStmt, 5, f)
                    } else {
                        sqlite3_bind_null(insertRouteStopStmt, 5)
                    }

                    let fareHolVal: Double? = index < faresHolRaw.count ? Self.parsePositiveFare(faresHolRaw[index]?.value) : nil
                    if let fh = fareHolVal {
                        sqlite3_bind_double(insertRouteStopStmt, 6, fh)
                    } else {
                        sqlite3_bind_null(insertRouteStopStmt, 6)
                    }

                    sqlite3_step(insertRouteStopStmt)
                    usedStopIDs.insert(stopID)
                    insertedAnyStop = true
                }
            }

            guard insertedAnyStop else { continue }
            routeCount += 1

            sqlite3_reset(insertRouteStmt)
            sqlite3_bind_text(insertRouteStmt, 1, routeKey, -1, sqliteTransient)
            sqlite3_bind_text(insertRouteStmt, 2, item.route, -1, sqliteTransient)
            sqlite3_bind_text(insertRouteStmt, 3, supportedCos.joined(separator: ","), -1, sqliteTransient)
            if let bk = item.bound?["kmb"] {
                sqlite3_bind_text(insertRouteStmt, 4, bk, -1, sqliteTransient)
            } else {
                sqlite3_bind_null(insertRouteStmt, 4)
            }
            if let bc = item.bound?["ctb"] {
                sqlite3_bind_text(insertRouteStmt, 5, bc, -1, sqliteTransient)
            } else {
                sqlite3_bind_null(insertRouteStmt, 5)
            }
            sqlite3_bind_text(insertRouteStmt, 6, item.serviceType?.value ?? "1", -1, sqliteTransient)
            sqlite3_bind_text(insertRouteStmt, 7, item.orig?.zh ?? "", -1, sqliteTransient)
            sqlite3_bind_text(insertRouteStmt, 8, item.dest?.zh ?? "", -1, sqliteTransient)
            if let jtStr = item.jt?.value, let jtVal = Double(jtStr), jtVal > 0 {
                sqlite3_bind_double(insertRouteStmt, 9, jtVal)
            } else {
                sqlite3_bind_null(insertRouteStmt, 9)
            }
            sqlite3_step(insertRouteStmt)
        }

        sqlite3_finalize(insertRouteStmt)
        sqlite3_finalize(insertRouteStopStmt)

        var insertStopStmt: OpaquePointer?
        sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO stops VALUES (?,?,?,?,?)", -1, &insertStopStmt, nil)
        var stopCount = 0
        for stopID in usedStopIDs {
            guard let stop = payload.stopList[stopID] else { continue }
            stopCount += 1
            sqlite3_reset(insertStopStmt)
            sqlite3_bind_text(insertStopStmt, 1, stopID, -1, sqliteTransient)
            sqlite3_bind_text(insertStopStmt, 2, stop.name.zh, -1, sqliteTransient)
            sqlite3_bind_text(insertStopStmt, 3, stop.name.en, -1, sqliteTransient)
            sqlite3_bind_double(insertStopStmt, 4, stop.location.lat)
            sqlite3_bind_double(insertStopStmt, 5, stop.location.lng)
            sqlite3_step(insertStopStmt)
        }
        sqlite3_finalize(insertStopStmt)

        let now = Date()
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy.MM.dd"
        let version = "v\(formatter.string(from: now))"
        let isoNow = ISO8601DateFormatter().string(from: now)

        var insertMetaStmt: OpaquePointer?
        sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO meta VALUES (?,?)", -1, &insertMetaStmt, nil)
        let metaPairs: [(String, String)] = [
            ("version", version),
            ("stop_count", "\(stopCount)"),
            ("route_count", "\(routeCount)"),
            ("updated_at", isoNow)
        ]
        for (k, v) in metaPairs {
            sqlite3_reset(insertMetaStmt)
            sqlite3_bind_text(insertMetaStmt, 1, k, -1, sqliteTransient)
            sqlite3_bind_text(insertMetaStmt, 2, v, -1, sqliteTransient)
            sqlite3_step(insertMetaStmt)
        }
        sqlite3_finalize(insertMetaStmt)

        sqlite3_exec(db, "COMMIT;", nil, nil, nil)
        // Switch back to DELETE journal mode and VACUUM so zero -wal / -shm files remain
        sqlite3_exec(db, "PRAGMA journal_mode = DELETE;", nil, nil, nil)
        sqlite3_exec(db, "VACUUM;", nil, nil, nil)
        sqlite3_close(db)
        db = nil

        if FileManager.default.fileExists(atPath: dbURL.path) {
            try FileManager.default.removeItem(at: dbURL)
        }
        try FileManager.default.moveItem(at: tempURL, to: dbURL)

        return IndexMetadata(version: version, stopCount: stopCount, routeCount: routeCount, updatedAt: now)
    }
    #endif

    // MARK: - Nearby Full-Route Discovery (Replaces Official KMB/CTB App)
    /// Finds all KMB/CTB/joint routes passing within `radiusMeters` of `center`.
    /// For joint routes, automatically pairs the matching CTB stop within 100m of the KMB stop (and vice versa)
    /// so batch KMB `stop-eta` queries never miss Citybus departures on joint-operated routes.
    func findNearbyRoutes(around center: GeoPoint, radiusMeters: Double = 350.0) -> [NearbyRouteItem] {
        guard let db = openReadOnlyDatabase() else { return [] }
        defer { sqlite3_close(db) }

        // Expand slightly (+100m) when gathering stops so joint-route counterpart stops within 100m are always present
        let expandedStops = queryNearbyStops(db: db, around: center, radiusMeters: radiusMeters + 100.0)
        guard !expandedStops.isEmpty else { return [] }

        let stopMap = Dictionary(uniqueKeysWithValues: expandedStops.map { ($0.id, $0) })
        let idsSQL = expandedStops.map { "'\($0.id.replacingOccurrences(of: "'", with: "''"))'" }.joined(separator: ",")

        let isHoliday = Self.isHolidayDate()
        let sql = """
        SELECT r.route_key, r.route_no, r.co_csv, r.bound_kmb, r.bound_ctb,
               r.service_type, r.orig_zh, r.dest_zh, r.journey_mins,
               rs.co, rs.stop_id, rs.seq,
               (SELECT COUNT(*) FROM route_stops c WHERE c.route_key = r.route_key AND c.co = rs.co) AS total_stops,
               rs.fare, rs.fare_holiday
        FROM route_stops rs
        JOIN routes r ON r.route_key = rs.route_key
        WHERE rs.stop_id IN (\(idsSQL));
        """

        struct RawHit {
            let route: BusRouteRecord
            let co: BusOperator
            let stop: BusStopRecord
            let seq: Int
            let dist: Double
            let fare: Double?
        }

        var hitsByRouteKey: [String: [RawHit]] = [:]
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let co = BusOperator(rawValue: columnString(stmt, 9)) else { continue }
                let stopID = columnString(stmt, 10)
                guard let stop = stopMap[stopID] else { continue }
                let seq = Int(sqlite3_column_int(stmt, 11))
                let totalStops = max(2, Int(sqlite3_column_int(stmt, 12)))
                if seq >= totalStops { continue } // Terminus (alighting only)

                let fare = effectiveFare(stmt: stmt, fareCol: 13, holidayCol: 14, isHoliday: isHoliday)
                let dist = center.distanceMeters(to: stop.point)
                let route = parseRoute(stmt: stmt)
                hitsByRouteKey[route.routeKey, default: []].append(
                    RawHit(route: route, co: co, stop: stop, seq: seq, dist: dist, fare: fare)
                )
            }
        }
        sqlite3_finalize(stmt)

        var items: [NearbyRouteItem] = []
        for (_, hits) in hitsByRouteKey {
            guard let best = hits.min(by: { $0.dist < $1.dist }), best.dist <= radiusMeters else { continue }
            let kmbHits = hits.filter { $0.co == .kmb }
            let ctbHits = hits.filter { $0.co == .ctb }

            var kmbID: String? = kmbHits.min(by: { $0.dist < $1.dist })?.stop.id
            var ctbID: String? = ctbHits.min(by: { $0.dist < $1.dist })?.stop.id

            // Strictly pair joint-route counterpart stop within 100m of the primary boarding stop.
            // If no counterpart stop exists within 100m, explicitly clear it to nil instead of pairing a distant stop.
            if best.route.operatorKind == .joint {
                let nearKmb = kmbHits
                    .filter { $0.stop.point.distanceMeters(to: best.stop.point) <= 100.0 }
                    .min(by: { $0.stop.point.distanceMeters(to: best.stop.point) < $1.stop.point.distanceMeters(to: best.stop.point) })
                let nearCtb = ctbHits
                    .filter { $0.stop.point.distanceMeters(to: best.stop.point) <= 100.0 }
                    .min(by: { $0.stop.point.distanceMeters(to: best.stop.point) < $1.stop.point.distanceMeters(to: best.stop.point) })
                kmbID = nearKmb?.stop.id
                ctbID = nearCtb?.stop.id
            }

            let resolvedFare = best.fare ?? hits.compactMap(\.fare).first
            items.append(
                NearbyRouteItem(
                    route: best.route,
                    boardingStop: best.stop,
                    kmbStopID: kmbID,
                    ctbStopID: ctbID,
                    distanceMeters: best.dist,
                    seq: best.seq,
                    fare: resolvedFare
                )
            )
        }

        // Deduplicate special service variants with same routeNo + destination + stopName (prefer serviceType "1")
        var deduped: [String: NearbyRouteItem] = [:]
        for item in items {
            let key = "\(item.route.routeNo)|\(item.route.destZh)|\(item.boardingStop.nameZh)"
            if let existing = deduped[key] {
                if item.route.serviceType == "1" && existing.route.serviceType != "1" {
                    deduped[key] = item
                }
            } else {
                deduped[key] = item
            }
        }

        return deduped.values.sorted { lhs, rhs in
            if abs(lhs.distanceMeters - rhs.distanceMeters) > 40 {
                return lhs.distanceMeters < rhs.distanceMeters
            }
            if lhs.route.routeNo.count != rhs.route.routeNo.count {
                return lhs.route.routeNo.count < rhs.route.routeNo.count
            }
            return lhs.route.routeNo < rhs.route.routeNo
        }
    }

    // MARK: - Automatic Reverse Pinned Route Pairing (Opposite Bound + Circular + 2-Leg Transfer)
    private struct ReversedLegResult {
        let route: BusRouteRecord
        let board: RouteStopOption
        let alight: RouteStopOption
    }

    func findReversePinnedRoute(
        leg1Route: BusRouteRecord,
        leg1Board: RouteStopOption,
        leg1Alight: RouteStopOption?,
        leg2Route: BusRouteRecord?,
        leg2Board: RouteStopOption?,
        leg2Alight: RouteStopOption?,
        outboundDestID: UUID?,
        allDestinations: [SavedDestination],
        alwaysPin: Bool
    ) -> PinnedRoute? {
        let outboundDest = allDestinations.first(where: { $0.id == outboundDestID })
        let reverseDestID = suggestReverseDestinationID(
            outboundDest: outboundDest,
            outboundOriginPoint: leg1Board.stop.point,
            allDestinations: allDestinations
        )

        // 2-Leg Transfer: BOTH legs MUST reverse cleanly; otherwise return nil!
        if let r2 = leg2Route, let b2 = leg2Board {
            guard let revFirst = resolveReverseSingleLeg(
                route: r2,
                board: b2,
                alight: leg2Alight,
                destFallbackPoint: outboundDest?.coordinate
            ),
            let revSecond = resolveReverseSingleLeg(
                route: leg1Route,
                board: leg1Board,
                alight: leg1Alight,
                destFallbackPoint: b2.stop.point
            ) else {
                return nil
            }

            let revTransfer = PinnedTransferLeg(
                routeKey: revSecond.route.routeKey,
                routeNo: revSecond.route.routeNo,
                operators: revSecond.route.operators,
                boundKMB: revSecond.route.boundKMB,
                boundCTB: revSecond.route.boundCTB,
                serviceType: revSecond.route.serviceType,
                boardingStopID: revSecond.board.stop.id,
                kmbBoardingStopID: revSecond.board.kmbStopID,
                ctbBoardingStopID: revSecond.board.ctbStopID,
                boardingStopName: revSecond.board.stop.nameZh,
                boardingLat: revSecond.board.stop.lat,
                boardingLng: revSecond.board.stop.lng,
                alightingStopID: revSecond.alight.stop.id,
                alightingStopName: revSecond.alight.stop.nameZh,
                alightingLat: revSecond.alight.stop.lat,
                alightingLng: revSecond.alight.stop.lng
            )

            return PinnedRoute(
                destinationID: reverseDestID,
                routeKey: revFirst.route.routeKey,
                routeNo: revFirst.route.routeNo,
                operators: revFirst.route.operators,
                boundKMB: revFirst.route.boundKMB,
                boundCTB: revFirst.route.boundCTB,
                serviceType: revFirst.route.serviceType,
                boardingStopID: revFirst.board.stop.id,
                kmbBoardingStopID: revFirst.board.kmbStopID,
                ctbBoardingStopID: revFirst.board.ctbStopID,
                boardingStopName: revFirst.board.stop.nameZh,
                boardingLat: revFirst.board.stop.lat,
                boardingLng: revFirst.board.stop.lng,
                boardingStopSeq: revFirst.board.seq,
                alightingStopID: revFirst.alight.stop.id,
                alightingStopName: revFirst.alight.stop.nameZh,
                alightingStopSeq: revFirst.alight.seq,
                alightingLat: revFirst.alight.stop.lat,
                alightingLng: revFirst.alight.stop.lng,
                transferLeg: revTransfer,
                alwaysPin: alwaysPin
            )
        }

        // Direct Route Reversal
        guard let rev = resolveReverseSingleLeg(
            route: leg1Route,
            board: leg1Board,
            alight: leg1Alight,
            destFallbackPoint: outboundDest?.coordinate
        ) else {
            return nil
        }

        return PinnedRoute(
            destinationID: reverseDestID,
            routeKey: rev.route.routeKey,
            routeNo: rev.route.routeNo,
            operators: rev.route.operators,
            boundKMB: rev.route.boundKMB,
            boundCTB: rev.route.boundCTB,
            serviceType: rev.route.serviceType,
            boardingStopID: rev.board.stop.id,
            kmbBoardingStopID: rev.board.kmbStopID,
            ctbBoardingStopID: rev.board.ctbStopID,
            boardingStopName: rev.board.stop.nameZh,
            boardingLat: rev.board.stop.lat,
            boardingLng: rev.board.stop.lng,
            boardingStopSeq: rev.board.seq,
            alightingStopID: rev.alight.stop.id,
            alightingStopName: rev.alight.stop.nameZh,
            alightingStopSeq: rev.alight.seq,
            alightingLat: rev.alight.stop.lat,
            alightingLng: rev.alight.stop.lng,
            transferLeg: nil,
            alwaysPin: alwaysPin
        )
    }

    private func resolveReverseSingleLeg(
        route: BusRouteRecord,
        board: RouteStopOption,
        alight: RouteStopOption?,
        destFallbackPoint: GeoPoint?
    ) -> ReversedLegResult? {
        guard let targetBoardAnchor = alight?.stop.point ?? destFallbackPoint else {
            return nil
        }
        let targetAlightAnchor = board.stop.point

        // 1. Try opposite bound (O <-> I) of same route number
        let siblingRoutes = fetchRoutesByNumber(route.routeNo)
        let oppositeCandidates = siblingRoutes.filter { candidate in
            guard candidate.routeKey != route.routeKey else { return false }
            let kmbOpp = (route.boundKMB != nil && candidate.boundKMB != nil && route.boundKMB != candidate.boundKMB)
            let ctbOpp = (route.boundCTB != nil && candidate.boundCTB != nil && route.boundCTB != candidate.boundCTB)
            return kmbOpp || ctbOpp
        }.sorted { lhs, rhs in
            let lMatch = (lhs.serviceType == route.serviceType)
            let rMatch = (rhs.serviceType == route.serviceType)
            if lMatch != rMatch { return lMatch }
            return lhs.serviceType < rhs.serviceType
        }

        for opp in oppositeCandidates {
            let oppStops = stopsForRoute(opp)
            if let matched = matchReverseStops(
                in: oppStops,
                minBoardSeq: 1,
                boardAnchor: targetBoardAnchor,
                alightAnchor: targetAlightAnchor
            ) {
                return ReversedLegResult(route: opp, board: matched.board, alight: matched.alight)
            }
        }

        // 2. Fallback: Circular route check (outbound route with downstream seq > board.seq returning near origin)
        let isOutbound = (route.boundKMB == "O" || route.boundCTB == "O")
        if isOutbound {
            let sameStops = stopsForRoute(route)
            let minCircularSeq = alight?.seq ?? (board.seq + 1)
            if let matched = matchReverseStops(
                in: sameStops,
                minBoardSeq: minCircularSeq,
                boardAnchor: targetBoardAnchor,
                alightAnchor: targetAlightAnchor
            ), matched.board.stop.id != board.stop.id, matched.board.seq > board.seq {
                return ReversedLegResult(route: route, board: matched.board, alight: matched.alight)
            }
        }

        // 3. One-way express route (no valid reverse)
        return nil
    }

    private func matchReverseStops(
        in stops: [RouteStopOption],
        minBoardSeq: Int,
        boardAnchor: GeoPoint,
        alightAnchor: GeoPoint
    ) -> (board: RouteStopOption, alight: RouteStopOption)? {
        let boardPool = stops.filter { $0.seq >= minBoardSeq }
        guard let bestBoard = boardPool.min(by: {
            boardAnchor.distanceMeters(to: $0.stop.point) < boardAnchor.distanceMeters(to: $1.stop.point)
        }), boardAnchor.distanceMeters(to: bestBoard.stop.point) <= 350.0 else {
            return nil
        }

        let alightPool = stops.filter { $0.seq > bestBoard.seq }
        guard let bestAlight = alightPool.min(by: {
            alightAnchor.distanceMeters(to: $0.stop.point) < alightAnchor.distanceMeters(to: $1.stop.point)
        }), alightAnchor.distanceMeters(to: bestAlight.stop.point) <= 350.0 else {
            return nil
        }

        return (bestBoard, bestAlight)
    }

    private func fetchRoutesByNumber(_ routeNo: String) -> [BusRouteRecord] {
        guard let db = openReadOnlyDatabase() else { return [] }
        defer { sqlite3_close(db) }

        let sql = "SELECT route_key, route_no, co_csv, bound_kmb, bound_ctb, service_type, orig_zh, dest_zh, journey_mins FROM routes WHERE UPPER(route_no) = UPPER(?);"
        var stmt: OpaquePointer?
        var results: [BusRouteRecord] = []
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, routeNo, -1, sqliteTransient)
            while sqlite3_step(stmt) == SQLITE_ROW {
                results.append(parseRoute(stmt: stmt))
            }
        }
        sqlite3_finalize(stmt)
        return results
    }

    private func suggestReverseDestinationID(
        outboundDest: SavedDestination?,
        outboundOriginPoint: GeoPoint,
        allDestinations: [SavedDestination]
    ) -> UUID? {
        guard let outboundDest else { return nil }
        if !outboundDest.isHome {
            return allDestinations.first(where: { $0.isHome })?.id
        } else {
            let others = allDestinations.filter { $0.id != outboundDest.id }
            return others.min(by: {
                outboundOriginPoint.distanceMeters(to: $0.coordinate) < outboundOriginPoint.distanceMeters(to: $1.coordinate)
            })?.id
        }
    }

    // MARK: - Pure Local SQLite Search for Pinned Routes
    func routeRecord(forKey routeKey: String) -> BusRouteRecord? {
        guard let db = openReadOnlyDatabase() else { return nil }
        defer { sqlite3_close(db) }

        let sql = "SELECT route_key, route_no, co_csv, bound_kmb, bound_ctb, service_type, orig_zh, dest_zh, journey_mins FROM routes WHERE route_key = ? LIMIT 1;"
        var stmt: OpaquePointer?
        var result: BusRouteRecord? = nil
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, routeKey, -1, sqliteTransient)
            if sqlite3_step(stmt) == SQLITE_ROW {
                result = parseRoute(stmt: stmt)
            }
        }
        sqlite3_finalize(stmt)
        return result
    }

    /// Hydrates a compact `KUMO2` pinned route reference from local `bus_index.sqlite` so stop names,
    /// coordinates, bounds, and operator IDs don't bloat the Widget sync code.
    func hydratePinnedRoute(
        id: UUID,
        destinationID: UUID?,
        routeKey: String,
        boardingStopID: String,
        alightingStopID: String?,
        alwaysPin: Bool,
        leg2RouteKey: String?,
        leg2BoardingStopID: String?,
        leg2AlightingStopID: String?
    ) -> PinnedRoute? {
        guard let r1 = routeRecord(forKey: routeKey) else { return nil }
        let s1 = stopsForRoute(r1)
        guard let b1 = s1.first(where: { $0.stop.id == boardingStopID || $0.kmbStopID == boardingStopID || $0.ctbStopID == boardingStopID }) ?? s1.first else {
            return nil
        }
        let a1 = alightingStopID.flatMap { aid in
            s1.first(where: { $0.stop.id == aid || $0.kmbStopID == aid || $0.ctbStopID == aid })
        }

        var tLeg: PinnedTransferLeg? = nil
        if let rk2 = leg2RouteKey, let bs2 = leg2BoardingStopID, let r2 = routeRecord(forKey: rk2) {
            let s2 = stopsForRoute(r2)
            if let b2 = s2.first(where: { $0.stop.id == bs2 || $0.kmbStopID == bs2 || $0.ctbStopID == bs2 }) ?? s2.first {
                let a2 = leg2AlightingStopID.flatMap { aid in
                    s2.first(where: { $0.stop.id == aid || $0.kmbStopID == aid || $0.ctbStopID == aid })
                }
                tLeg = PinnedTransferLeg(
                    routeKey: r2.routeKey,
                    routeNo: r2.routeNo,
                    operators: r2.operators,
                    boundKMB: r2.boundKMB,
                    boundCTB: r2.boundCTB,
                    serviceType: r2.serviceType,
                    boardingStopID: b2.stop.id,
                    kmbBoardingStopID: b2.kmbStopID,
                    ctbBoardingStopID: b2.ctbStopID,
                    boardingStopName: b2.stop.nameZh,
                    boardingLat: b2.stop.lat,
                    boardingLng: b2.stop.lng,
                    alightingStopID: a2?.stop.id,
                    alightingStopName: a2?.stop.nameZh ?? r2.destZh,
                    alightingLat: a2?.stop.lat,
                    alightingLng: a2?.stop.lng
                )
            }
        }

        return PinnedRoute(
            id: id,
            destinationID: destinationID,
            routeKey: r1.routeKey,
            routeNo: r1.routeNo,
            operators: r1.operators,
            boundKMB: r1.boundKMB,
            boundCTB: r1.boundCTB,
            serviceType: r1.serviceType,
            boardingStopID: b1.stop.id,
            kmbBoardingStopID: b1.kmbStopID,
            ctbBoardingStopID: b1.ctbStopID,
            boardingStopName: b1.stop.nameZh,
            boardingLat: b1.stop.lat,
            boardingLng: b1.stop.lng,
            boardingStopSeq: b1.seq,
            alightingStopID: a1?.stop.id,
            alightingStopName: a1?.stop.nameZh ?? r1.destZh,
            alightingStopSeq: a1?.seq,
            alightingLat: a1?.stop.lat,
            alightingLng: a1?.stop.lng,
            transferLeg: tLeg,
            alwaysPin: alwaysPin
        )
    }

    /// Recommends transferable KMB/CTB routes passing within `radiusMeters` (default 250m) of a transfer point.
    /// Routes whose downstream stops reach within 800m of `destinationPoint` are prioritized to the top.
    func findRoutesNearStop(
        point: GeoPoint,
        radiusMeters: Double = 250.0,
        destinationPoint: GeoPoint? = nil,
        excludeRouteNo: String? = nil,
        limit: Int = 40
    ) -> [TransferRouteSuggestion] {
        guard let db = openReadOnlyDatabase() else { return [] }
        defer { sqlite3_close(db) }

        let nearbyStops = queryNearbyStops(db: db, around: point, radiusMeters: radiusMeters)
        guard !nearbyStops.isEmpty else { return [] }

        let stopMap = Dictionary(uniqueKeysWithValues: nearbyStops.map { ($0.id, $0) })
        let idsSQL = nearbyStops.map { "'\($0.id.replacingOccurrences(of: "'", with: "''"))'" }.joined(separator: ",")

        let sql = """
        SELECT r.route_key, r.route_no, r.co_csv, r.bound_kmb, r.bound_ctb,
               r.service_type, r.orig_zh, r.dest_zh, r.journey_mins,
               rs.co, rs.stop_id, rs.seq,
               (SELECT COUNT(*) FROM route_stops c WHERE c.route_key = r.route_key AND c.co = rs.co) AS total_stops
        FROM route_stops rs
        JOIN routes r ON r.route_key = rs.route_key
        WHERE rs.stop_id IN (\(idsSQL));
        """

        var bestByRouteKey: [String: (route: BusRouteRecord, stop: BusStopRecord, seq: Int, dist: Double)] = [:]
        var kmbStopByKey: [String: String] = [:]
        var ctbStopByKey: [String: String] = [:]

        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                let routeNo = columnString(stmt, 1)
                if let excludeRouteNo, routeNo.uppercased() == excludeRouteNo.uppercased() { continue }
                let seq = Int(sqlite3_column_int(stmt, 11))
                let totalStops = max(2, Int(sqlite3_column_int(stmt, 12)))
                if seq >= totalStops { continue } // Terminus

                let stopID = columnString(stmt, 10)
                guard let stop = stopMap[stopID] else { continue }
                let dist = point.distanceMeters(to: stop.point)
                let routeKey = columnString(stmt, 0)
                let coStr = columnString(stmt, 9)

                if coStr == "kmb" { kmbStopByKey[routeKey] = stopID }
                if coStr == "ctb" { ctbStopByKey[routeKey] = stopID }

                if let existing = bestByRouteKey[routeKey], existing.dist <= dist {
                    continue
                }
                let route = parseRoute(stmt: stmt)
                bestByRouteKey[routeKey] = (route, stop, seq, dist)
            }
        }
        sqlite3_finalize(stmt)

        // Optional: check which of these routes reach within 800m of destinationPoint downstream
        var reachesDestSet = Set<String>()
        if let destinationPoint, !bestByRouteKey.isEmpty {
            let destStops = queryNearbyStops(db: db, around: destinationPoint, radiusMeters: 800.0)
            if !destStops.isEmpty {
                let destIDsSQL = destStops.map { "'\($0.id.replacingOccurrences(of: "'", with: "''"))'" }.joined(separator: ",")
                let keysSQL = bestByRouteKey.keys.map { "'\($0.replacingOccurrences(of: "'", with: "''"))'" }.joined(separator: ",")
                let checkSQL = """
                SELECT route_key, MAX(seq) FROM route_stops
                WHERE route_key IN (\(keysSQL)) AND stop_id IN (\(destIDsSQL))
                GROUP BY route_key;
                """
                var cStmt: OpaquePointer?
                if sqlite3_prepare_v2(db, checkSQL, -1, &cStmt, nil) == SQLITE_OK {
                    while sqlite3_step(cStmt) == SQLITE_ROW {
                        let rk = columnString(cStmt, 0)
                        let maxDestSeq = Int(sqlite3_column_int(cStmt, 1))
                        if let board = bestByRouteKey[rk], maxDestSeq > board.seq {
                            reachesDestSet.insert(rk)
                        }
                    }
                }
                sqlite3_finalize(cStmt)
            }
        }

        let suggestions: [TransferRouteSuggestion] = bestByRouteKey.values.map { item in
            let opt = RouteStopOption(
                seq: item.seq,
                stop: item.stop,
                kmbStopID: kmbStopByKey[item.route.routeKey],
                ctbStopID: ctbStopByKey[item.route.routeKey]
            )
            return TransferRouteSuggestion(
                route: item.route,
                nearestBoardStop: opt,
                distanceFromTransferMeters: item.dist,
                reachesDestination: reachesDestSet.contains(item.route.routeKey),
                nearestDestStop: nil
            )
        }

        return suggestions
            .sorted { lhs, rhs in
                if lhs.reachesDestination != rhs.reachesDestination {
                    return lhs.reachesDestination && !rhs.reachesDestination
                }
                if abs(lhs.distanceFromTransferMeters - rhs.distanceFromTransferMeters) > 40 {
                    return lhs.distanceFromTransferMeters < rhs.distanceFromTransferMeters
                }
                if lhs.route.routeNo.count != rhs.route.routeNo.count {
                    return lhs.route.routeNo.count < rhs.route.routeNo.count
                }
                return lhs.route.routeNo < rhs.route.routeNo
            }
            .prefix(limit)
            .map { $0 }
    }

    /// Full Hong Kong offline SQLite search across all ~3,760 KMB/LWB/CTB routes.
    /// Ranked strictly by: exact routeNo -> prefix routeNo -> dest/orig match -> passing stop match.
    func searchAllRoutesHKWide(
        query: String,
        userLocation: GeoPoint? = nil,
        limit: Int = 50
    ) -> [HKWideRouteSearchResult] {
        guard let db = openReadOnlyDatabase() else { return [] }
        defer { sqlite3_close(db) }

        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let up = trimmed.uppercased()

        struct RankedRoute {
            let route: BusRouteRecord
            let rank: Int
            let matchedStopName: String?
        }

        var byKey: [String: RankedRoute] = [:]

        // 1. Direct match on route_no / dest_zh / orig_zh
        let routeSQL = """
        SELECT route_key, route_no, co_csv, bound_kmb, bound_ctb, service_type, orig_zh, dest_zh, journey_mins
        FROM routes
        WHERE UPPER(route_no) LIKE ? OR dest_zh LIKE ? OR orig_zh LIKE ?
        ORDER BY
            CASE
                WHEN UPPER(route_no) = ? THEN 0
                WHEN UPPER(route_no) LIKE ? THEN 1
                ELSE 2
            END,
            CASE WHEN service_type = '1' THEN 0 ELSE 1 END,
            LENGTH(route_no), route_no
        LIMIT 120;
        """
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, routeSQL, -1, &stmt, nil) == SQLITE_OK {
            let containsPattern = "%\(trimmed)%"
            let routeContainsPattern = "%\(up)%"
            let prefixPattern = "\(up)%"
            sqlite3_bind_text(stmt, 1, routeContainsPattern, -1, sqliteTransient)
            sqlite3_bind_text(stmt, 2, containsPattern, -1, sqliteTransient)
            sqlite3_bind_text(stmt, 3, containsPattern, -1, sqliteTransient)
            sqlite3_bind_text(stmt, 4, up, -1, sqliteTransient)
            sqlite3_bind_text(stmt, 5, prefixPattern, -1, sqliteTransient)
            while sqlite3_step(stmt) == SQLITE_ROW {
                let r = parseRoute(stmt: stmt)
                let rUp = r.routeNo.uppercased()
                let rank: Int
                if rUp == up {
                    rank = 0
                } else if rUp.hasPrefix(up) {
                    rank = 1
                } else if rUp.contains(up) {
                    rank = 2
                } else {
                    rank = 3
                }
                byKey[r.routeKey] = RankedRoute(route: r, rank: rank, matchedStopName: nil)
            }
        }
        sqlite3_finalize(stmt)

        // 2. Passing stop name match (if query >= 2 chars and we still have room)
        if trimmed.count >= 2 && byKey.count < limit {
            let stopSQL = """
            SELECT DISTINCT r.route_key, r.route_no, r.co_csv, r.bound_kmb, r.bound_ctb,
                            r.service_type, r.orig_zh, r.dest_zh, r.journey_mins, s.name_zh
            FROM stops s
            JOIN route_stops rs ON rs.stop_id = s.id
            JOIN routes r ON r.route_key = rs.route_key
            WHERE s.name_zh LIKE ? OR UPPER(s.name_en) LIKE ?
            LIMIT 80;
            """
            stmt = nil
            if sqlite3_prepare_v2(db, stopSQL, -1, &stmt, nil) == SQLITE_OK {
                let zhPat = "%\(trimmed)%"
                let enPat = "%\(up)%"
                sqlite3_bind_text(stmt, 1, zhPat, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 2, enPat, -1, sqliteTransient)
                while sqlite3_step(stmt) == SQLITE_ROW {
                    let r = parseRoute(stmt: stmt)
                    if byKey[r.routeKey] == nil {
                        let stopName = columnString(stmt, 9)
                        byKey[r.routeKey] = RankedRoute(route: r, rank: 4, matchedStopName: stopName)
                    }
                }
            }
            sqlite3_finalize(stmt)
        }

        // Deduplicate by (routeNo, bound) preferring primary serviceType "1" for clean search listing
        var deduped: [String: RankedRoute] = [:]
        for item in byKey.values {
            let bound = item.route.boundKMB ?? item.route.boundCTB ?? item.route.destZh
            let dk = "\(item.route.routeNo.uppercased())|\(bound)|\(item.route.destZh)"
            if let existing = deduped[dk] {
                if item.route.serviceType == "1" && existing.route.serviceType != "1" {
                    deduped[dk] = item
                }
            } else {
                deduped[dk] = item
            }
        }

        let sorted = deduped.values.sorted { lhs, rhs in
            if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
            if lhs.route.serviceType != rhs.route.serviceType {
                return lhs.route.serviceType == "1"
            }
            if lhs.route.routeNo.count != rhs.route.routeNo.count {
                return lhs.route.routeNo.count < rhs.route.routeNo.count
            }
            return lhs.route.routeNo < rhs.route.routeNo
        }.prefix(limit)

        let shortlisted = Array(sorted)
        var nearestByRouteKey: [String: (BusStopRecord, Double)] = [:]
        if let userLocation, !shortlisted.isEmpty {
            let keysSQL = shortlisted.map { "'\($0.route.routeKey.replacingOccurrences(of: "'", with: "''"))'" }.joined(separator: ",")
            let nearSQL = """
            SELECT rs.route_key, s.id, s.name_zh, s.name_en, s.lat, s.lng
            FROM route_stops rs
            JOIN stops s ON s.id = rs.stop_id
            WHERE rs.route_key IN (\(keysSQL));
            """
            stmt = nil
            if sqlite3_prepare_v2(db, nearSQL, -1, &stmt, nil) == SQLITE_OK {
                while sqlite3_step(stmt) == SQLITE_ROW {
                    let rk = columnString(stmt, 0)
                    let stop = BusStopRecord(
                        id: columnString(stmt, 1),
                        nameZh: columnString(stmt, 2),
                        nameEn: columnString(stmt, 3),
                        lat: sqlite3_column_double(stmt, 4),
                        lng: sqlite3_column_double(stmt, 5)
                    )
                    let d = userLocation.distanceMeters(to: stop.point)
                    if let cur = nearestByRouteKey[rk], cur.1 <= d { continue }
                    nearestByRouteKey[rk] = (stop, d)
                }
            }
            sqlite3_finalize(stmt)
        }

        return shortlisted.map { item in
            let near = nearestByRouteKey[item.route.routeKey]
            return HKWideRouteSearchResult(
                route: item.route,
                nearestStop: near?.0,
                nearestDistanceMeters: near?.1,
                matchedStopName: item.matchedStopName
            )
        }
    }

    /// Returns all directions (Outbound / Inbound) for a given route number (preferring serviceType "1").
    func siblingDirections(for route: BusRouteRecord) -> [BusRouteRecord] {
        let all = fetchRoutesByNumber(route.routeNo)
        var byBoundDest: [String: BusRouteRecord] = [:]
        for r in all {
            let b = r.boundKMB ?? r.boundCTB ?? ""
            let key = "\(b)|\(r.destZh)"
            if let existing = byBoundDest[key] {
                if r.serviceType == "1" && existing.serviceType != "1" {
                    byBoundDest[key] = r
                }
            } else {
                byBoundDest[key] = r
            }
        }
        return byBoundDest.values.sorted { lhs, rhs in
            if lhs.routeKey == route.routeKey { return true }
            if rhs.routeKey == route.routeKey { return false }
            return lhs.destZh < rhs.destZh
        }
    }

    func searchRoutes(query: String, limit: Int = 40) -> [BusRouteRecord] {
        guard let db = openReadOnlyDatabase() else { return [] }
        defer { sqlite3_close(db) }

        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let sql: String
        if trimmed.isEmpty {
            sql = """
            SELECT route_key, route_no, co_csv, bound_kmb, bound_ctb, service_type, orig_zh, dest_zh, journey_mins
            FROM routes
            WHERE service_type = '1'
            ORDER BY LENGTH(route_no), route_no
            LIMIT ?;
            """
        } else {
            sql = """
            SELECT route_key, route_no, co_csv, bound_kmb, bound_ctb, service_type, orig_zh, dest_zh, journey_mins
            FROM routes
            WHERE UPPER(route_no) LIKE ? OR orig_zh LIKE ? OR dest_zh LIKE ?
            ORDER BY
                CASE WHEN UPPER(route_no) = ? THEN 0
                     WHEN UPPER(route_no) LIKE ? THEN 1
                     ELSE 2 END,
                LENGTH(route_no), route_no, service_type
            LIMIT ?;
            """
        }

        var stmt: OpaquePointer?
        var results: [BusRouteRecord] = []
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            if trimmed.isEmpty {
                sqlite3_bind_int(stmt, 1, Int32(limit))
            } else {
                let contains = "%\(trimmed)%"
                let prefix = "\(trimmed)%"
                sqlite3_bind_text(stmt, 1, contains, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 2, contains, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 3, contains, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 4, trimmed, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 5, prefix, -1, sqliteTransient)
                sqlite3_bind_int(stmt, 6, Int32(limit))
            }
            while sqlite3_step(stmt) == SQLITE_ROW {
                results.append(parseRoute(stmt: stmt))
            }
        }
        sqlite3_finalize(stmt)
        return results
    }

    func stopsForRoute(_ route: BusRouteRecord) -> [RouteStopOption] {
        guard let db = openReadOnlyDatabase() else { return [] }
        defer { sqlite3_close(db) }

        func loadStops(for co: BusOperator) -> [(seq: Int, stop: BusStopRecord)] {
            let sql = """
            SELECT rs.seq, s.id, s.name_zh, s.name_en, s.lat, s.lng
            FROM route_stops rs
            JOIN stops s ON s.id = rs.stop_id
            WHERE rs.route_key = ? AND rs.co = ?
            ORDER BY rs.seq ASC;
            """
            var stmt: OpaquePointer?
            var list: [(Int, BusStopRecord)] = []
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                sqlite3_bind_text(stmt, 1, route.routeKey, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 2, co.rawValue, -1, sqliteTransient)
                while sqlite3_step(stmt) == SQLITE_ROW {
                    let seq = Int(sqlite3_column_int(stmt, 0))
                    let stop = BusStopRecord(
                        id: columnString(stmt, 1),
                        nameZh: columnString(stmt, 2),
                        nameEn: columnString(stmt, 3),
                        lat: sqlite3_column_double(stmt, 4),
                        lng: sqlite3_column_double(stmt, 5)
                    )
                    list.append((seq, stop))
                }
            }
            sqlite3_finalize(stmt)
            return list
        }

        let kmbStops = route.operators.contains(.kmb) ? loadStops(for: .kmb) : []
        let ctbStops = route.operators.contains(.ctb) ? loadStops(for: .ctb) : []

        if !kmbStops.isEmpty {
            return kmbStops.map { item in
                let nearestCTB = ctbStops.min(by: {
                    item.stop.point.distanceMeters(to: $0.stop.point) < item.stop.point.distanceMeters(to: $1.stop.point)
                })
                let matchedCTBID: String?
                if let nearestCTB, item.stop.point.distanceMeters(to: nearestCTB.stop.point) <= 150.0 {
                    matchedCTBID = nearestCTB.stop.id
                } else {
                    matchedCTBID = nil
                }
                return RouteStopOption(
                    seq: item.seq,
                    stop: item.stop,
                    kmbStopID: item.stop.id,
                    ctbStopID: matchedCTBID
                )
            }
        } else {
            return ctbStops.map { item in
                RouteStopOption(
                    seq: item.seq,
                    stop: item.stop,
                    kmbStopID: nil,
                    ctbStopID: item.stop.id
                )
            }
        }
    }

    // MARK: - Spatial & Direct Route Queries
    func findDirectRoutes(
        from origin: GeoPoint,
        to destination: GeoPoint,
        radiusMeters: Double,
        blockedRoutes: Set<String>
    ) throws -> [DirectRouteMatch] {
        guard let db = openReadOnlyDatabase() else { throw BusIndexError.indexNotReady }
        defer { sqlite3_close(db) }

        let originStops = queryNearbyStops(db: db, around: origin, radiusMeters: radiusMeters)
        let destStops = queryNearbyStops(db: db, around: destination, radiusMeters: radiusMeters)

        guard !originStops.isEmpty, !destStops.isEmpty else { return [] }

        let originMap = Dictionary(uniqueKeysWithValues: originStops.map { ($0.id, $0) })
        let destMap = Dictionary(uniqueKeysWithValues: destStops.map { ($0.id, $0) })

        let originIDsSQL = originStops.map { "'\($0.id.replacingOccurrences(of: "'", with: "''"))'" }.joined(separator: ",")
        let destIDsSQL = destStops.map { "'\($0.id.replacingOccurrences(of: "'", with: "''"))'" }.joined(separator: ",")

        let isHoliday = Self.isHolidayDate()
        let sql = """
        SELECT
            r.route_key, r.route_no, r.co_csv, r.bound_kmb, r.bound_ctb,
            r.service_type, r.orig_zh, r.dest_zh, r.journey_mins,
            b.co, b.stop_id, b.seq, a.stop_id, a.seq,
            (SELECT COUNT(*) FROM route_stops rs WHERE rs.route_key = r.route_key AND rs.co = b.co) AS total_stops,
            b.fare, b.fare_holiday
        FROM route_stops b
        JOIN route_stops a ON b.route_key = a.route_key AND b.co = a.co AND b.seq < a.seq
        JOIN routes r ON r.route_key = b.route_key
        WHERE b.stop_id IN (\(originIDsSQL))
          AND a.stop_id IN (\(destIDsSQL));
        """

        struct RawPair {
            let route: BusRouteRecord
            let co: BusOperator
            let boardingStop: BusStopRecord
            let alightingStop: BusStopRecord
            let stopsBetween: Int
            let totalStops: Int
            let combinedWalkMeters: Double
            let fare: Double?
        }

        var groupedByRouteKey: [String: [RawPair]] = [:]
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                let routeKey = columnString(stmt, 0)
                let routeNo = columnString(stmt, 1)
                if blockedRoutes.contains(routeNo.uppercased()) { continue }
                if BusRouteFilter.isNonCommuterRoute(routeNo) { continue }

                let coCSV = columnString(stmt, 2)
                let operators = coCSV.split(separator: ",").compactMap { BusOperator(rawValue: String($0)) }
                let boundKMB = columnOptionalString(stmt, 3)
                let boundCTB = columnOptionalString(stmt, 4)
                let serviceType = columnString(stmt, 5)
                let origZh = columnString(stmt, 6)
                let destZh = columnString(stmt, 7)
                let journeyMins: Double? = sqlite3_column_type(stmt, 8) == SQLITE_NULL ? nil : sqlite3_column_double(stmt, 8)

                guard let co = BusOperator(rawValue: columnString(stmt, 9)) else { continue }
                let bStopID = columnString(stmt, 10)
                let bSeq = Int(sqlite3_column_int(stmt, 11))
                let aStopID = columnString(stmt, 12)
                let aSeq = Int(sqlite3_column_int(stmt, 13))
                let totalStops = max(2, Int(sqlite3_column_int(stmt, 14)))
                let fare = effectiveFare(stmt: stmt, fareCol: 15, holidayCol: 16, isHoliday: isHoliday)

                guard let bStop = originMap[bStopID], let aStop = destMap[aStopID] else { continue }

                let route = BusRouteRecord(
                    routeKey: routeKey,
                    routeNo: routeNo,
                    operators: operators,
                    boundKMB: boundKMB,
                    boundCTB: boundCTB,
                    serviceType: serviceType,
                    origZh: origZh,
                    destZh: destZh,
                    journeyMinutes: journeyMins
                )

                let walkDist = origin.distanceMeters(to: bStop.point) + destination.distanceMeters(to: aStop.point)
                let pair = RawPair(
                    route: route,
                    co: co,
                    boardingStop: bStop,
                    alightingStop: aStop,
                    stopsBetween: max(1, aSeq - bSeq),
                    totalStops: totalStops,
                    combinedWalkMeters: walkDist,
                    fare: fare
                )
                groupedByRouteKey[routeKey, default: []].append(pair)
            }
        }
        sqlite3_finalize(stmt)

        // Pick best boarding/alighting pair per routeKey, preserving both KMB & CTB stop IDs for joint routes
        var matches: [DirectRouteMatch] = []
        for (_, pairs) in groupedByRouteKey {
            guard let best = pairs.min(by: { $0.combinedWalkMeters < $1.combinedWalkMeters }) else { continue }
            let bestKMB = pairs.filter { $0.co == .kmb }.min(by: { $0.combinedWalkMeters < $1.combinedWalkMeters })
            let bestCTB = pairs.filter { $0.co == .ctb }.min(by: { $0.combinedWalkMeters < $1.combinedWalkMeters })

            matches.append(
                DirectRouteMatch(
                    route: best.route,
                    boardingStop: best.boardingStop,
                    alightingStop: best.alightingStop,
                    kmbBoardingStopID: bestKMB?.boardingStop.id,
                    ctbBoardingStopID: bestCTB?.boardingStop.id,
                    stopsBetween: best.stopsBetween,
                    totalRouteStops: best.totalStops,
                    fare: best.fare ?? pairs.compactMap(\.fare).first
                )
            )
        }

        // Deduplicate by (routeNo, bound, serviceType) BEFORE fetching ETAs so special departures (serviceType != "1")
        // NEVER overwrite the all-day main service ("1") before live ETAs are compared!
        let straightOrigDest = origin.distanceMeters(to: destination)
        let maxDirectPolyline = straightOrigDest * 2.2 + 1500.0

        var deduped: [String: DirectRouteMatch] = [:]
        for match in matches {
            let bound = match.route.boundKMB ?? match.route.boundCTB ?? ""
            let key = "\(match.route.routeNo.uppercased())|\(bound)|\(match.route.serviceType)"
            let walkSum = origin.distanceMeters(to: match.boardingStop.point)
                + destination.distanceMeters(to: match.alightingStop.point)
            if let existing = deduped[key] {
                let existingWalk = origin.distanceMeters(to: existing.boardingStop.point)
                    + destination.distanceMeters(to: existing.alightingStop.point)
                if walkSum < existingWalk {
                    deduped[key] = match
                }
            } else {
                deduped[key] = match
            }
        }

        // Direct-route polyline detour sanity check: drop massive circular/looping routes
        let filtered = deduped.values.filter { match in
            guard match.stopsBetween >= 10 else { return true }
            let poly = polylineDistanceMeters(
                db: db,
                routeKey: match.route.routeKey,
                co: match.route.operators.first?.rawValue ?? "kmb",
                boardingStopID: match.boardingStop.id,
                alightingStopID: match.alightingStop.id
            )
            if let poly, poly > maxDirectPolyline {
                return false
            }
            return true
        }

        return Array(filtered)
    }

    /// Computes cumulative stop-to-stop polyline distance between boarding and alighting stops of a direct route.
    private func polylineDistanceMeters(
        db: OpaquePointer,
        routeKey: String,
        co: String,
        boardingStopID: String,
        alightingStopID: String
    ) -> Double? {
        let sql = """
        SELECT s.id, s.lat, s.lng
        FROM route_stops rs
        JOIN stops s ON s.id = rs.stop_id
        WHERE rs.route_key = ? AND rs.co = ?
        ORDER BY rs.seq ASC;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, routeKey, -1, sqliteTransient)
        sqlite3_bind_text(stmt, 2, co, -1, sqliteTransient)

        var started = false
        var prev: GeoPoint?
        var total = 0.0
        while sqlite3_step(stmt) == SQLITE_ROW {
            let sid = columnString(stmt, 0)
            let pt = GeoPoint(latitude: sqlite3_column_double(stmt, 1), longitude: sqlite3_column_double(stmt, 2))
            if !started {
                if sid == boardingStopID {
                    started = true
                    prev = pt
                }
                continue
            }
            if let p = prev {
                total += p.distanceMeters(to: pt)
            }
            prev = pt
            if sid == alightingStopID {
                return total
            }
        }
        return nil
    }

    /// Finds 1-transfer KMB/CTB combinations (Leg 1 -> Transfer Hub within 180m -> Leg 2 -> Destination)
    /// 100% locally in SQLite using a lightweight 200m spatial grid hash (WidgetKit < 30MB safe).
    func findOneTransferRoutes(
        from origin: GeoPoint,
        to destination: GeoPoint,
        radiusMeters: Double,
        blockedRoutes: Set<String>,
        maxResults: Int = 6
    ) throws -> [TransferRouteMatch] {
        guard let db = openReadOnlyDatabase() else { throw BusIndexError.indexNotReady }
        defer { sqlite3_close(db) }

        let originStops = queryNearbyStops(db: db, around: origin, radiusMeters: radiusMeters)
        let destStops = queryNearbyStops(db: db, around: destination, radiusMeters: radiusMeters)
        guard !originStops.isEmpty, !destStops.isEmpty else { return [] }

        let originMap = Dictionary(uniqueKeysWithValues: originStops.map { ($0.id, $0) })
        let destMap = Dictionary(uniqueKeysWithValues: destStops.map { ($0.id, $0) })
        let directDist = origin.distanceMeters(to: destination)
        let maxDetourDist = directDist * 1.45 + 800.0
        let isAirportTrip = BusRouteFilter.isInAirportZone(origin) || BusRouteFilter.isInAirportZone(destination)

        struct Leg1Board {
            let route: BusRouteRecord
            let co: BusOperator
            let boardStop: BusStopRecord
            let boardSeq: Int
            let totalStops: Int
            let walkMeters: Double
            let fare: Double?
        }

        struct Leg2Alight {
            let route: BusRouteRecord
            let co: BusOperator
            let alightStop: BusStopRecord
            let alightSeq: Int
            let totalStops: Int
            let walkMeters: Double
        }

        let isHoliday = Self.isHolidayDate()
        // 1. Collect best boarding stop per (route_key, co) from originStops
        let originIDsSQL = originStops.map { "'\($0.id.replacingOccurrences(of: "'", with: "''"))'" }.joined(separator: ",")
        let leg1BoardSQL = """
        SELECT r.route_key, r.route_no, r.co_csv, r.bound_kmb, r.bound_ctb,
               r.service_type, r.orig_zh, r.dest_zh, r.journey_mins,
               rs.co, rs.stop_id, rs.seq,
               (SELECT COUNT(*) FROM route_stops c WHERE c.route_key = r.route_key AND c.co = rs.co) AS total_stops,
               rs.fare, rs.fare_holiday
        FROM route_stops rs
        JOIN routes r ON r.route_key = rs.route_key
        WHERE rs.stop_id IN (\(originIDsSQL));
        """

        var leg1ByRouteCo: [String: Leg1Board] = [:]
        var kmbBoardByRouteKey: [String: String] = [:]
        var ctbBoardByRouteKey: [String: String] = [:]

        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, leg1BoardSQL, -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                let routeNo = columnString(stmt, 1)
                if blockedRoutes.contains(routeNo.uppercased()) { continue }
                if BusRouteFilter.isNonCommuterRoute(routeNo) { continue }
                if !isAirportTrip && BusRouteFilter.isAirportRoute(routeNo) { continue }
                guard let co = BusOperator(rawValue: columnString(stmt, 9)) else { continue }
                let stopID = columnString(stmt, 10)
                guard let bStop = originMap[stopID] else { continue }
                let seq = Int(sqlite3_column_int(stmt, 11))
                let totalStops = max(2, Int(sqlite3_column_int(stmt, 12)))
                if seq >= totalStops { continue } // Cannot board at terminus
                let fare = effectiveFare(stmt: stmt, fareCol: 13, holidayCol: 14, isHoliday: isHoliday)

                let routeKey = columnString(stmt, 0)
                let walkM = origin.distanceMeters(to: bStop.point)
                let key = "\(routeKey)|\(co.rawValue)"

                if let existing = leg1ByRouteCo[key], existing.walkMeters <= walkM {
                    continue
                }

                let route = parseRoute(stmt: stmt)
                leg1ByRouteCo[key] = Leg1Board(
                    route: route, co: co, boardStop: bStop,
                    boardSeq: seq, totalStops: totalStops, walkMeters: walkM,
                    fare: fare
                )
                if co == .kmb { kmbBoardByRouteKey[routeKey] = stopID }
                if co == .ctb { ctbBoardByRouteKey[routeKey] = stopID }
            }
        }
        sqlite3_finalize(stmt)

        // 2. Collect best alighting stop per (route_key, co) from destStops
        let destIDsSQL = destStops.map { "'\($0.id.replacingOccurrences(of: "'", with: "''"))'" }.joined(separator: ",")
        let leg2AlightSQL = """
        SELECT r.route_key, r.route_no, r.co_csv, r.bound_kmb, r.bound_ctb,
               r.service_type, r.orig_zh, r.dest_zh, r.journey_mins,
               rs.co, rs.stop_id, rs.seq,
               (SELECT COUNT(*) FROM route_stops c WHERE c.route_key = r.route_key AND c.co = rs.co) AS total_stops
        FROM route_stops rs
        JOIN routes r ON r.route_key = rs.route_key
        WHERE rs.stop_id IN (\(destIDsSQL));
        """

        var leg2ByRouteCo: [String: Leg2Alight] = [:]
        stmt = nil
        if sqlite3_prepare_v2(db, leg2AlightSQL, -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                let routeNo = columnString(stmt, 1)
                if blockedRoutes.contains(routeNo.uppercased()) { continue }
                if BusRouteFilter.isNonCommuterRoute(routeNo) { continue }
                if !isAirportTrip && BusRouteFilter.isAirportRoute(routeNo) { continue }
                guard let co = BusOperator(rawValue: columnString(stmt, 9)) else { continue }
                let stopID = columnString(stmt, 10)
                guard let aStop = destMap[stopID] else { continue }
                let seq = Int(sqlite3_column_int(stmt, 11))
                let totalStops = max(2, Int(sqlite3_column_int(stmt, 12)))
                if seq <= 1 { continue } // Cannot alight at origin terminus

                let routeKey = columnString(stmt, 0)
                let walkM = destination.distanceMeters(to: aStop.point)
                let key = "\(routeKey)|\(co.rawValue)"

                if let existing = leg2ByRouteCo[key], existing.walkMeters <= walkM {
                    continue
                }

                let route = parseRoute(stmt: stmt)
                leg2ByRouteCo[key] = Leg2Alight(
                    route: route, co: co, alightStop: aStop,
                    alightSeq: seq, totalStops: totalStops, walkMeters: walkM
                )
            }
        }
        sqlite3_finalize(stmt)

        guard !leg1ByRouteCo.isEmpty, !leg2ByRouteCo.isEmpty else { return [] }

        // Deduplicate by (routeNo, bound) preferring serviceType == "1" so special morning branches
        // never crowd out all-day trunk lines (e.g. 961, 788).
        // Use identical cap (45) in BOTH Main App and Widget Extension (~200KB RAM, well under 30MB)
        // so Widget never drops main-road trunk lines that Main App finds!
        let maxLegCandidates = 45

        func preferBetterLeg1(_ a: Leg1Board, _ b: Leg1Board) -> Leg1Board {
            if a.route.serviceType != b.route.serviceType {
                return a.route.serviceType == "1" ? a : b
            }
            return a.walkMeters <= b.walkMeters ? a : b
        }
        func preferBetterLeg2(_ a: Leg2Alight, _ b: Leg2Alight) -> Leg2Alight {
            if a.route.serviceType != b.route.serviceType {
                return a.route.serviceType == "1" ? a : b
            }
            return a.walkMeters <= b.walkMeters ? a : b
        }

        let leg1List = Array(
            Dictionary(
                leg1ByRouteCo.values.map { item -> (String, Leg1Board) in
                    let b = item.route.boundKMB ?? item.route.boundCTB ?? ""
                    return ("\(item.route.routeNo.uppercased())|\(b)", item)
                },
                uniquingKeysWith: preferBetterLeg1
            )
            .values
            .sorted { lhs, rhs in
                if lhs.route.serviceType != rhs.route.serviceType, abs(lhs.walkMeters - rhs.walkMeters) < 150 {
                    return lhs.route.serviceType == "1"
                }
                return lhs.walkMeters < rhs.walkMeters
            }
            .prefix(maxLegCandidates)
        )
        let leg2List = Array(
            Dictionary(
                leg2ByRouteCo.values.map { item -> (String, Leg2Alight) in
                    let b = item.route.boundKMB ?? item.route.boundCTB ?? ""
                    return ("\(item.route.routeNo.uppercased())|\(b)", item)
                },
                uniquingKeysWith: preferBetterLeg2
            )
            .values
            .sorted { lhs, rhs in
                if lhs.route.serviceType != rhs.route.serviceType, abs(lhs.walkMeters - rhs.walkMeters) < 150 {
                    return lhs.route.serviceType == "1"
                }
                return lhs.walkMeters < rhs.walkMeters
            }
            .prefix(maxLegCandidates)
        )

        // 3. Build 200m spatial grid of Leg 2 upstream stops (seq < alightSeq)
        struct GridKey: Hashable { let gx: Int; let gy: Int }
        func gridKey(lat: Double, lng: Double) -> GridKey {
            GridKey(gx: Int(floor(lat / 0.0018)), gy: Int(floor(lng / 0.0019)))
        }

        struct Leg2Node {
            let leg2: Leg2Alight
            let stop: BusStopRecord
            let stopsBetween: Int
            let fare: Double?
        }

        let leg2Lookup = Dictionary(uniqueKeysWithValues: leg2List.map { ("\($0.route.routeKey)|\($0.co.rawValue)", $0) })
        let leg2RouteKeysSQL = leg2List.map { "'\($0.route.routeKey.replacingOccurrences(of: "'", with: "''"))'" }.joined(separator: ",")
        let leg2StopsSQL = """
        SELECT rs.route_key, rs.co, rs.seq, s.id, s.name_zh, s.name_en, s.lat, s.lng, rs.fare, rs.fare_holiday
        FROM route_stops rs
        JOIN stops s ON s.id = rs.stop_id
        WHERE rs.route_key IN (\(leg2RouteKeysSQL));
        """

        var grid: [GridKey: [Leg2Node]] = [:]
        stmt = nil
        if sqlite3_prepare_v2(db, leg2StopsSQL, -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                let rKey = columnString(stmt, 0)
                let coStr = columnString(stmt, 1)
                guard let l2 = leg2Lookup["\(rKey)|\(coStr)"] else { continue }
                let seq = Int(sqlite3_column_int(stmt, 2))
                guard seq < l2.alightSeq else { continue }

                let stop = BusStopRecord(
                    id: columnString(stmt, 3),
                    nameZh: columnString(stmt, 4),
                    nameEn: columnString(stmt, 5),
                    lat: sqlite3_column_double(stmt, 6),
                    lng: sqlite3_column_double(stmt, 7)
                )
                let leg2Fare = effectiveFare(stmt: stmt, fareCol: 8, holidayCol: 9, isHoliday: isHoliday)
                let gk = gridKey(lat: stop.lat, lng: stop.lng)
                grid[gk, default: []].append(Leg2Node(leg2: l2, stop: stop, stopsBetween: l2.alightSeq - seq, fare: leg2Fare))
            }
        }
        sqlite3_finalize(stmt)

        // 4. Scan Leg 1 downstream stops (seq > boardSeq) and intersect against 3x3 grid cells (<= 180m)
        let leg1Lookup = Dictionary(uniqueKeysWithValues: leg1List.map { ("\($0.route.routeKey)|\($0.co.rawValue)", $0) })
        let leg1RouteKeysSQL = leg1List.map { "'\($0.route.routeKey.replacingOccurrences(of: "'", with: "''"))'" }.joined(separator: ",")
        let leg1StopsSQL = """
        SELECT rs.route_key, rs.co, rs.seq, s.id, s.name_zh, s.name_en, s.lat, s.lng
        FROM route_stops rs
        JOIN stops s ON s.id = rs.stop_id
        WHERE rs.route_key IN (\(leg1RouteKeysSQL));
        """

        struct ScoredTransfer {
            let score: Double
            let match: TransferRouteMatch
        }

        var bestByPair: [String: ScoredTransfer] = [:]
        stmt = nil
        if sqlite3_prepare_v2(db, leg1StopsSQL, -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                let rKey = columnString(stmt, 0)
                let coStr = columnString(stmt, 1)
                guard let l1 = leg1Lookup["\(rKey)|\(coStr)"] else { continue }
                let seq = Int(sqlite3_column_int(stmt, 2))
                guard seq > l1.boardSeq else { continue }

                let t1Stop = BusStopRecord(
                    id: columnString(stmt, 3),
                    nameZh: columnString(stmt, 4),
                    nameEn: columnString(stmt, 5),
                    lat: sqlite3_column_double(stmt, 6),
                    lng: sqlite3_column_double(stmt, 7)
                )

                let dOrigToT1 = origin.distanceMeters(to: t1Stop.point)
                if dOrigToT1 < 350 { continue } // Don't ride 1 tiny stop just to transfer

                let baseGK = gridKey(lat: t1Stop.lat, lng: t1Stop.lng)
                for dx in -1...1 {
                    for dy in -1...1 {
                        guard let nodes = grid[GridKey(gx: baseGK.gx + dx, gy: baseGK.gy + dy)] else { continue }
                        for node in nodes {
                            if node.leg2.route.routeNo == l1.route.routeNo { continue }

                            let transferWalk = (t1Stop.id == node.stop.id)
                                ? 0.0
                                : t1Stop.point.distanceMeters(to: node.stop.point)
                            if transferWalk > 250.0 { continue }

                            let dT2ToDest = node.stop.point.distanceMeters(to: destination)
                            if dT2ToDest < 350 { continue }
                            // Strict geographic sanity: Leg 1 alighting must move closer to destination & stay within 1.45x + 800m detour
                            if dT2ToDest >= directDist { continue }
                            if dOrigToT1 + dT2ToDest > maxDetourDist { continue }

                            let stops1 = seq - l1.boardSeq
                            let stops2 = node.stopsBetween
                            if stops1 + stops2 > 36 { continue }

                            // Lower score = better transfer combination
                            let score = l1.walkMeters * 2.2
                                + transferWalk * 3.0
                                + node.leg2.walkMeters * 2.2
                                + Double(stops1 + stops2) * 190.0
                                + (dOrigToT1 + dT2ToDest) * 0.45

                            let pairKey = "\(l1.route.routeNo.uppercased())|\(l1.route.serviceType)->\(node.leg2.route.routeNo.uppercased())|\(node.leg2.route.serviceType)"
                            if let existing = bestByPair[pairKey], existing.score <= score {
                                continue
                            }

                            let firstMatch = DirectRouteMatch(
                                route: l1.route,
                                boardingStop: l1.boardStop,
                                alightingStop: t1Stop,
                                kmbBoardingStopID: kmbBoardByRouteKey[l1.route.routeKey],
                                ctbBoardingStopID: ctbBoardByRouteKey[l1.route.routeKey],
                                stopsBetween: stops1,
                                totalRouteStops: l1.totalStops,
                                fare: l1.fare
                            )
                            let tm = TransferRouteMatch(
                                firstLeg: firstMatch,
                                secondRoute: node.leg2.route,
                                transferAlightStop: t1Stop,
                                transferBoardStop: node.stop,
                                secondKMBBoardStopID: node.leg2.co == .kmb ? node.stop.id : nil,
                                secondCTBBoardStopID: node.leg2.co == .ctb ? node.stop.id : nil,
                                finalAlightStop: node.leg2.alightStop,
                                transferWalkMeters: transferWalk,
                                secondStopsBetween: stops2,
                                secondTotalRouteStops: node.leg2.totalStops,
                                secondFare: node.fare
                            )
                            bestByPair[pairKey] = ScoredTransfer(score: score, match: tm)
                        }
                    }
                }
            }
        }
        sqlite3_finalize(stmt)

        // Diversity-quota selection: max 2 slots per Leg-1 route and max 2 slots per Leg-2 route
        // so peak-only routes (e.g. 118P) never crowd out all-day trunk transfers (e.g. 961 -> 788).
        let sortedAll = bestByPair.values.sorted { $0.score < $1.score }
        var selected: [TransferRouteMatch] = []
        var leg1Counts: [String: Int] = [:]
        var leg2Counts: [String: Int] = [:]

        for item in sortedAll {
            if selected.count >= maxResults { break }
            let r1 = item.match.firstLeg.route.routeNo.uppercased()
            let r2 = item.match.secondRoute.routeNo.uppercased()
            if (leg1Counts[r1] ?? 0) >= 2 || (leg2Counts[r2] ?? 0) >= 2 {
                continue
            }
            leg1Counts[r1, default: 0] += 1
            leg2Counts[r2, default: 0] += 1
            selected.append(item.match)
        }
        return selected
    }

    /// Finds ALL `serviceType` values for `(routeNo, bound)` that pass BOTH `boardingStopID` and `alightingStopID`
    /// (with `seq(alight) > seq(board)`). If `alightingStopID` is nil, returns all `serviceType`s serving `boardingStopID`.
    /// Short-turn branches that skip `alightingStopID` are automatically excluded!
    func serviceTypesServingSegment(
        routeNo: String,
        bound: String?,
        boardingStopID: String,
        alightingStopID: String?
    ) -> [String] {
        guard let db = openReadOnlyDatabase() else { return ["1"] }
        defer { sqlite3_close(db) }

        var found: [String] = []
        let sql: String
        if alightingStopID != nil {
            sql = """
            SELECT DISTINCT r.service_type
            FROM routes r
            JOIN route_stops b ON b.route_key = r.route_key AND b.stop_id = ?
            JOIN route_stops a ON a.route_key = r.route_key AND a.co = b.co AND a.stop_id = ? AND a.seq > b.seq
            WHERE UPPER(r.route_no) = UPPER(?)
              AND (? = '' OR r.bound_kmb = ? OR r.bound_ctb = ?);
            """
        } else {
            sql = """
            SELECT DISTINCT r.service_type
            FROM routes r
            JOIN route_stops b ON b.route_key = r.route_key AND b.stop_id = ?
            WHERE UPPER(r.route_no) = UPPER(?)
              AND (? = '' OR r.bound_kmb = ? OR r.bound_ctb = ?);
            """
        }

        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            let bStr = bound ?? ""
            if let aID = alightingStopID {
                sqlite3_bind_text(stmt, 1, boardingStopID, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 2, aID, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 3, routeNo, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 4, bStr, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 5, bStr, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 6, bStr, -1, sqliteTransient)
            } else {
                sqlite3_bind_text(stmt, 1, boardingStopID, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 2, routeNo, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 3, bStr, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 4, bStr, -1, sqliteTransient)
                sqlite3_bind_text(stmt, 5, bStr, -1, sqliteTransient)
            }
            while sqlite3_step(stmt) == SQLITE_ROW {
                let st = columnString(stmt, 0)
                if !st.isEmpty && !found.contains(st) {
                    found.append(st)
                }
            }
        }
        sqlite3_finalize(stmt)

        return found.sorted { lhs, rhs in
            if lhs == "1" { return true }
            if rhs == "1" { return false }
            return lhs < rhs
        }
    }

    private func parseRoute(stmt: OpaquePointer?) -> BusRouteRecord {
        let routeKey = columnString(stmt, 0)
        let routeNo = columnString(stmt, 1)
        let coCSV = columnString(stmt, 2)
        let operators = coCSV.split(separator: ",").compactMap { BusOperator(rawValue: String($0)) }
        let boundKMB = columnOptionalString(stmt, 3)
        let boundCTB = columnOptionalString(stmt, 4)
        let serviceType = columnString(stmt, 5)
        let origZh = columnString(stmt, 6)
        let destZh = columnString(stmt, 7)
        let journeyMins: Double? = sqlite3_column_type(stmt, 8) == SQLITE_NULL ? nil : sqlite3_column_double(stmt, 8)
        return BusRouteRecord(
            routeKey: routeKey,
            routeNo: routeNo,
            operators: operators,
            boundKMB: boundKMB,
            boundCTB: boundCTB,
            serviceType: serviceType,
            origZh: origZh,
            destZh: destZh,
            journeyMinutes: journeyMins
        )
    }

    private func queryNearbyStops(db: OpaquePointer?, around center: GeoPoint, radiusMeters: Double) -> [BusStopRecord] {
        // 1 deg latitude ~= 111,320m; 1 deg longitude in HK (~22.3N) ~= 102,900m
        let latDelta = (radiusMeters / 111_000.0) * 1.15
        let lngDelta = (radiusMeters / 100_000.0) * 1.15

        let sql = "SELECT id, name_zh, name_en, lat, lng FROM stops WHERE lat BETWEEN ? AND ? AND lng BETWEEN ? AND ?;"
        var stmt: OpaquePointer?
        var results: [BusStopRecord] = []

        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_double(stmt, 1, center.latitude - latDelta)
            sqlite3_bind_double(stmt, 2, center.latitude + latDelta)
            sqlite3_bind_double(stmt, 3, center.longitude - lngDelta)
            sqlite3_bind_double(stmt, 4, center.longitude + lngDelta)

            while sqlite3_step(stmt) == SQLITE_ROW {
                let stop = BusStopRecord(
                    id: columnString(stmt, 0),
                    nameZh: columnString(stmt, 1),
                    nameEn: columnString(stmt, 2),
                    lat: sqlite3_column_double(stmt, 3),
                    lng: sqlite3_column_double(stmt, 4)
                )
                if center.distanceMeters(to: stop.point) <= radiusMeters {
                    results.append(stop)
                }
            }
        }
        sqlite3_finalize(stmt)
        return results
    }

    /// Looks up the section fare for a specific route and boarding stop (prefers Sunday holiday fare when applicable).
    func fareForStop(routeKey: String, stopID: String, at date: Date = Date()) -> Double? {
        guard let db = openReadOnlyDatabase() else { return nil }
        defer { sqlite3_close(db) }

        let isHoliday = Self.isHolidayDate(date)
        var stmt: OpaquePointer?
        let sql = "SELECT fare, fare_holiday FROM route_stops WHERE route_key = ? AND stop_id = ? LIMIT 1;"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }

        sqlite3_bind_text(stmt, 1, routeKey, -1, sqliteTransient)
        sqlite3_bind_text(stmt, 2, stopID, -1, sqliteTransient)

        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return effectiveFare(stmt: stmt, fareCol: 0, holidayCol: 1, isHoliday: isHoliday)
    }

    static func parsePositiveFare(_ raw: String?) -> Double? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty,
              let val = Double(trimmed), val.isFinite, val > 0, val < 1000 else {
            return nil
        }
        return (val * 100).rounded() / 100
    }

    static func isHolidayDate(_ date: Date = Date()) -> Bool {
        Calendar.current.component(.weekday, from: date) == 1
    }

    private func effectiveFare(stmt: OpaquePointer?, fareCol: Int32, holidayCol: Int32, isHoliday: Bool) -> Double? {
        let regular: Double? = sqlite3_column_type(stmt, fareCol) == SQLITE_NULL ? nil : sqlite3_column_double(stmt, fareCol)
        let holiday: Double? = sqlite3_column_type(stmt, holidayCol) == SQLITE_NULL ? nil : sqlite3_column_double(stmt, holidayCol)
        let chosen = isHoliday ? (holiday ?? regular) : regular
        guard let chosen, chosen.isFinite, chosen > 0 else { return nil }
        return chosen
    }

    private func columnString(_ stmt: OpaquePointer?, _ index: Int32) -> String {
        guard let ptr = sqlite3_column_text(stmt, index) else { return "" }
        return String(cString: ptr)
    }

    private func columnOptionalString(_ stmt: OpaquePointer?, _ index: Int32) -> String? {
        guard let ptr = sqlite3_column_text(stmt, index) else { return nil }
        return String(cString: ptr)
    }
}

#if !WIDGET_EXTENSION
// MARK: - hk-bus-crawling JSON Decodables
private struct HKBusCrawlingPayload: Decodable {
    let routeList: [String: HKRouteItem]
    let stopList: [String: HKStopItem]
}

private struct HKRouteItem: Decodable {
    let route: String
    let co: [String]
    let orig: HKLocalizedText?
    let dest: HKLocalizedText?
    let jt: FlexibleString?
    let serviceType: FlexibleString?
    let stops: [String: [String]]
    let bound: [String: String]?
    let fares: [FlexibleString?]?
    let faresHoliday: [FlexibleString?]?
}

/// Decodes JSON values that may be String, Int, or Double (e.g. `serviceType` in hk-bus-crawling).
private struct FlexibleString: Decodable {
    let value: String

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let str = try? container.decode(String.self) {
            self.value = str
        } else if let intVal = try? container.decode(Int.self) {
            self.value = String(intVal)
        } else if let dblVal = try? container.decode(Double.self) {
            self.value = String(dblVal)
        } else {
            self.value = ""
        }
    }
}

private struct HKStopItem: Decodable {
    let location: HKLocation
    let name: HKLocalizedText
}

private struct HKLocation: Decodable {
    let lat: Double
    let lng: Double
}

private struct HKLocalizedText: Decodable {
    let en: String
    let zh: String
}
#endif
