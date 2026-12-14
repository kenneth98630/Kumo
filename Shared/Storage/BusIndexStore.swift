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

    var hasLocalIndex: Bool {
        FileManager.default.fileExists(atPath: dbURL.path)
    }

    func readMetadata() -> IndexMetadata? {
        guard hasLocalIndex else { return nil }
        var db: OpaquePointer?
        guard sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            if let db { sqlite3_close(db) }
            return nil
        }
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

    // MARK: - Spatial & Direct Route Queries
    func findDirectRoutes(
        from origin: GeoPoint,
        to destination: GeoPoint,
        radiusMeters: Double,
        blockedRoutes: Set<String>
    ) throws -> [DirectRouteMatch] {
        guard hasLocalIndex else { throw BusIndexError.indexNotReady }

        var db: OpaquePointer?
        guard sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            if let db { sqlite3_close(db) }
            throw BusIndexError.databaseOpenFailed
        }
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
