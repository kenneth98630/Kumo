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
}

struct TransferRouteMatch {
    let firstLeg: DirectRouteMatch
    let secondRoute: BusRouteRecord
    let transferAlightStop: BusStopRecord
    let transferBoardStop: BusStopRecord
    let finalAlightStop: BusStopRecord
    let transferWalkMeters: Double
    let secondStopsBetween: Int
    let secondTotalRouteStops: Int
}

struct RouteStopOption: Identifiable, Hashable {
    var id: String { "\(seq)-\(stop.id)" }
    let seq: Int
    let stop: BusStopRecord
    let kmbStopID: String?
    let ctbStopID: String?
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

    /// Resolves the active readable database URL (prefers user-synced writable DB, falls back to bundled DB).
    private func resolveReadableDatabase() -> (url: URL, isImmutableBundle: Bool)? {
        if FileManager.default.fileExists(atPath: dbURL.path) {
            return (dbURL, false)
        }
        if let bundled = bundledDatabaseURL, FileManager.default.fileExists(atPath: bundled.path) {
            return (bundled, true)
        }
        return nil
    }

    /// Opens the active SQLite database safely for reading.
    /// Bundled databases MUST be opened with `?immutable=1` + `SQLITE_OPEN_URI` to prevent `SQLITE_CANTOPEN`
    /// when SQLite attempts to create lock/journal files inside a read-only iOS app bundle.
    private func openReadOnlyDatabase() -> OpaquePointer? {
        guard let target = resolveReadableDatabase() else { return nil }
        var db: OpaquePointer?
        let rc: Int32
        if target.isImmutableBundle {
            let encodedPath = target.url.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? target.url.path
            let uri = "file://\(encodedPath)?immutable=1"
            rc = sqlite3_open_v2(
                uri,
                &db,
                SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_FULLMUTEX,
                nil
            )
        } else {
            rc = sqlite3_open_v2(
                target.url.path,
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
            PRIMARY KEY (route_key, co, seq)
        );
        CREATE INDEX idx_stops_lat_lng ON stops(lat, lng);
        CREATE INDEX idx_route_stops_stop ON route_stops(stop_id);
        CREATE INDEX idx_route_stops_route ON route_stops(route_key, co);
        """
        sqlite3_exec(db, schemaSQL, nil, nil, nil)
        sqlite3_exec(db, "BEGIN TRANSACTION;", nil, nil, nil)

        var usedStopIDs = Set<String>()
        var routeCount = 0

        var insertRouteStmt: OpaquePointer?
        var insertRouteStopStmt: OpaquePointer?
        sqlite3_prepare_v2(
            db,
            "INSERT OR REPLACE INTO routes VALUES (?,?,?,?,?,?,?,?,?)",
            -1, &insertRouteStmt, nil
        )
        sqlite3_prepare_v2(
            db,
            "INSERT OR REPLACE INTO route_stops VALUES (?,?,?,?)",
            -1, &insertRouteStopStmt, nil
        )

        for (routeKey, item) in payload.routeList {
            let supportedCos = item.co.filter { $0 == "kmb" || $0 == "ctb" }
            guard !supportedCos.isEmpty else { continue }

            var insertedAnyStop = false
            for co in supportedCos {
                guard let stopIDs = item.stops[co], stopIDs.count >= 2 else { continue }
                for (index, stopID) in stopIDs.enumerated() {
                    sqlite3_reset(insertRouteStopStmt)
                    sqlite3_bind_text(insertRouteStopStmt, 1, routeKey, -1, sqliteTransient)
                    sqlite3_bind_text(insertRouteStopStmt, 2, co, -1, sqliteTransient)
                    sqlite3_bind_text(insertRouteStopStmt, 3, stopID, -1, sqliteTransient)
                    sqlite3_bind_int(insertRouteStopStmt, 4, Int32(index + 1))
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
        sqlite3_close(db)
        db = nil

        if FileManager.default.fileExists(atPath: dbURL.path) {
            try FileManager.default.removeItem(at: dbURL)
        }
        try FileManager.default.moveItem(at: tempURL, to: dbURL)

        return IndexMetadata(version: version, stopCount: stopCount, routeCount: routeCount, updatedAt: now)
    }
    #endif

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

        let sql = """
        SELECT
            r.route_key, r.route_no, r.co_csv, r.bound_kmb, r.bound_ctb,
            r.service_type, r.orig_zh, r.dest_zh, r.journey_mins,
            b.co, b.stop_id, b.seq, a.stop_id, a.seq,
            (SELECT COUNT(*) FROM route_stops rs WHERE rs.route_key = r.route_key AND rs.co = b.co) AS total_stops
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
        }

        var groupedByRouteKey: [String: [RawPair]] = [:]
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                let routeKey = columnString(stmt, 0)
                let routeNo = columnString(stmt, 1)
                if blockedRoutes.contains(routeNo.uppercased()) { continue }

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
                    combinedWalkMeters: walkDist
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
                    totalRouteStops: best.totalStops
                )
            )
        }

        // Deduplicate by routeNo + boardingStopName (keep shortest walk / primary serviceType "1")
        var deduped: [String: DirectRouteMatch] = [:]
        for match in matches {
            let key = "\(match.route.routeNo)-\(match.boardingStop.nameZh)"
            if let existing = deduped[key] {
                if match.route.serviceType == "1" && existing.route.serviceType != "1" {
                    deduped[key] = match
                }
            } else {
                deduped[key] = match
            }
        }

        return Array(deduped.values)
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
        let maxDetourDist = directDist * 1.9 + 1800.0

        struct Leg1Board {
            let route: BusRouteRecord
            let co: BusOperator
            let boardStop: BusStopRecord
            let boardSeq: Int
            let totalStops: Int
            let walkMeters: Double
        }

        struct Leg2Alight {
            let route: BusRouteRecord
            let co: BusOperator
            let alightStop: BusStopRecord
            let alightSeq: Int
            let totalStops: Int
            let walkMeters: Double
        }

        // 1. Collect best boarding stop per (route_key, co) from originStops
        let originIDsSQL = originStops.map { "'\($0.id.replacingOccurrences(of: "'", with: "''"))'" }.joined(separator: ",")
        let leg1BoardSQL = """
        SELECT r.route_key, r.route_no, r.co_csv, r.bound_kmb, r.bound_ctb,
               r.service_type, r.orig_zh, r.dest_zh, r.journey_mins,
               rs.co, rs.stop_id, rs.seq,
               (SELECT COUNT(*) FROM route_stops c WHERE c.route_key = r.route_key AND c.co = rs.co) AS total_stops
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
                guard let co = BusOperator(rawValue: columnString(stmt, 9)) else { continue }
                let stopID = columnString(stmt, 10)
                guard let bStop = originMap[stopID] else { continue }
                let seq = Int(sqlite3_column_int(stmt, 11))
                let totalStops = max(2, Int(sqlite3_column_int(stmt, 12)))
                if seq >= totalStops { continue } // Cannot board at terminus

                let routeKey = columnString(stmt, 0)
                let walkM = origin.distanceMeters(to: bStop.point)
                let key = "\(routeKey)|\(co.rawValue)"

                if let existing = leg1ByRouteCo[key], existing.walkMeters <= walkM {
                    continue
                }

                let route = parseRoute(stmt: stmt)
                leg1ByRouteCo[key] = Leg1Board(
                    route: route, co: co, boardStop: bStop,
                    boardSeq: seq, totalStops: totalStops, walkMeters: walkM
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

        // Deduplicate per routeKey (prefer primary operator) to keep query lean
        let leg1List = Array(Dictionary(leg1ByRouteCo.values.map { ($0.route.routeKey, $0) }, uniquingKeysWith: { $0.walkMeters < $1.walkMeters ? $0 : $1 }).values)
        let leg2List = Array(Dictionary(leg2ByRouteCo.values.map { ($0.route.routeKey, $0) }, uniquingKeysWith: { $0.walkMeters < $1.walkMeters ? $0 : $1 }).values)

        // 3. Build 200m spatial grid of Leg 2 upstream stops (seq < alightSeq)
        struct GridKey: Hashable { let gx: Int; let gy: Int }
        func gridKey(lat: Double, lng: Double) -> GridKey {
            GridKey(gx: Int(floor(lat / 0.0018)), gy: Int(floor(lng / 0.0019)))
        }

        struct Leg2Node {
            let leg2: Leg2Alight
            let stop: BusStopRecord
            let stopsBetween: Int
        }

        let leg2Lookup = Dictionary(uniqueKeysWithValues: leg2List.map { ("\($0.route.routeKey)|\($0.co.rawValue)", $0) })
        let leg2RouteKeysSQL = leg2List.map { "'\($0.route.routeKey.replacingOccurrences(of: "'", with: "''"))'" }.joined(separator: ",")
        let leg2StopsSQL = """
        SELECT rs.route_key, rs.co, rs.seq, s.id, s.name_zh, s.name_en, s.lat, s.lng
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
                let gk = gridKey(lat: stop.lat, lng: stop.lng)
                grid[gk, default: []].append(Leg2Node(leg2: l2, stop: stop, stopsBetween: l2.alightSeq - seq))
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
                            if transferWalk > 180.0 { continue }

                            let dT2ToDest = node.stop.point.distanceMeters(to: destination)
                            if dT2ToDest < 350 { continue }
                            if dOrigToT1 + dT2ToDest > maxDetourDist { continue }

                            let stops1 = seq - l1.boardSeq
                            let stops2 = node.stopsBetween
                            // Lower score = better transfer combination
                            let score = l1.walkMeters * 2.2
                                + transferWalk * 3.0
                                + node.leg2.walkMeters * 2.2
                                + Double(stops1 + stops2) * 190.0
                                + (dOrigToT1 + dT2ToDest) * 0.45

                            let pairKey = "\(l1.route.routeNo)->\(node.leg2.route.routeNo)"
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
                                totalRouteStops: l1.totalStops
                            )
                            let tm = TransferRouteMatch(
                                firstLeg: firstMatch,
                                secondRoute: node.leg2.route,
                                transferAlightStop: t1Stop,
                                transferBoardStop: node.stop,
                                finalAlightStop: node.leg2.alightStop,
                                transferWalkMeters: transferWalk,
                                secondStopsBetween: stops2,
                                secondTotalRouteStops: node.leg2.totalStops
                            )
                            bestByPair[pairKey] = ScoredTransfer(score: score, match: tm)
                        }
                    }
                }
            }
        }
        sqlite3_finalize(stmt)

        return bestByPair.values
            .sorted { $0.score < $1.score }
            .prefix(maxResults)
            .map(\.match)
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
