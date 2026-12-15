import Foundation
import CoreLocation

struct APICallLogEntry: Codable, Identifiable, Equatable {
    let id: UUID
    let timestamp: Date
    let busOperator: String
    let routeNo: String
    let stopID: String
    let statusCode: Int
    let latencyMs: Int
    let errorMessage: String?

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        busOperator: String,
        routeNo: String,
        stopID: String,
        statusCode: Int,
        latencyMs: Int,
        errorMessage: String? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.busOperator = busOperator
        self.routeNo = routeNo
        self.stopID = stopID
        self.statusCode = statusCode
        self.latencyMs = latencyMs
        self.errorMessage = errorMessage
    }
}

struct DiagnosticsSnapshot: Codable, Equatable {
    var lastLatitude: Double?
    var lastLongitude: Double?
    var lastAccuracyMeters: Double?
    var lastLocationLatencyMs: Int?
    var lastLocationTimestamp: Date?
    var usedCachedFallback: Bool = false

    var appGroupAccessible: Bool = false
    var resolvedAppGroupID: String = AppConstants.appGroupID
    var bundleIdentifier: String = ""
    var provisionedAppGroups: [String] = []
    var savedDestinationCount: Int = 0
    var appGroupLastWriteBy: String = "尚未寫入"
    var appGroupLastWriteAt: Date?

    var sqliteStopCount: Int = 0
    var sqliteRouteCount: Int = 0
    var indexVersion: String = "未下載"

    var recentAPICalls: [APICallLogEntry] = []

    init() {}

    private enum CodingKeys: String, CodingKey {
        case lastLatitude, lastLongitude, lastAccuracyMeters, lastLocationLatencyMs
        case lastLocationTimestamp, usedCachedFallback
        case appGroupAccessible, resolvedAppGroupID, bundleIdentifier, provisionedAppGroups
        case savedDestinationCount, appGroupLastWriteBy, appGroupLastWriteAt
        case sqliteStopCount, sqliteRouteCount, indexVersion, recentAPICalls
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        lastLatitude = try c.decodeIfPresent(Double.self, forKey: .lastLatitude)
        lastLongitude = try c.decodeIfPresent(Double.self, forKey: .lastLongitude)
        lastAccuracyMeters = try c.decodeIfPresent(Double.self, forKey: .lastAccuracyMeters)
        lastLocationLatencyMs = try c.decodeIfPresent(Int.self, forKey: .lastLocationLatencyMs)
        lastLocationTimestamp = try c.decodeIfPresent(Date.self, forKey: .lastLocationTimestamp)
        usedCachedFallback = try c.decodeIfPresent(Bool.self, forKey: .usedCachedFallback) ?? false
        appGroupAccessible = try c.decodeIfPresent(Bool.self, forKey: .appGroupAccessible) ?? false
        resolvedAppGroupID = try c.decodeIfPresent(String.self, forKey: .resolvedAppGroupID) ?? AppConstants.appGroupID
        bundleIdentifier = try c.decodeIfPresent(String.self, forKey: .bundleIdentifier) ?? ""
        provisionedAppGroups = try c.decodeIfPresent([String].self, forKey: .provisionedAppGroups) ?? []
        savedDestinationCount = try c.decodeIfPresent(Int.self, forKey: .savedDestinationCount) ?? 0
        appGroupLastWriteBy = try c.decodeIfPresent(String.self, forKey: .appGroupLastWriteBy) ?? "尚未寫入"
        appGroupLastWriteAt = try c.decodeIfPresent(Date.self, forKey: .appGroupLastWriteAt)
        sqliteStopCount = try c.decodeIfPresent(Int.self, forKey: .sqliteStopCount) ?? 0
        sqliteRouteCount = try c.decodeIfPresent(Int.self, forKey: .sqliteRouteCount) ?? 0
        indexVersion = try c.decodeIfPresent(String.self, forKey: .indexVersion) ?? "未下載"
        recentAPICalls = try c.decodeIfPresent([APICallLogEntry].self, forKey: .recentAPICalls) ?? []
    }

    func formattedTextReport() -> String {
        let df = ISO8601DateFormatter()
        var lines: [String] = []
        lines.append("=== Kumo 香港巴士診斷報告 ===")
        lines.append("匯出時間: \(df.string(from: Date()))")
        lines.append("Bundle ID: \(bundleIdentifier)")
        lines.append("Provisioning App Groups: \(provisionedAppGroups.isEmpty ? "(無)" : provisionedAppGroups.joined(separator: ", "))")
        lines.append("最終選定 Group ID: \(resolvedAppGroupID)")
        lines.append("containerURL 掛載: \(appGroupAccessible ? "OK（正常互通）" : "NIL（未掛載共享容器）")")
        lines.append("已存目的地數量: \(savedDestinationCount)")
        lines.append("最後寫入來源: \(appGroupLastWriteBy) @ \(appGroupLastWriteAt.map { df.string(from: $0) } ?? "-")")
        lines.append("SQLite 索引: 版本 \(indexVersion) | 站點數 \(sqliteStopCount) | 路線數 \(sqliteRouteCount)")
        lines.append("SQLite 來源: \(BusIndexStore.shared.activeDatabaseSourceDescription)")
        if let code = AppGroupStore.shared.generateSyncCode() {
            let hashPrefix = String(WidgetSyncCode.sha256Hex(code).prefix(8))
            lines.append("KUMO1 配置碼: \(code.count) 字元 (SHA256: \(hashPrefix))")
        }
        lines.append("定位授權狀態: \(Self.locationAuthDescription)")
        if let lat = lastLatitude, let lng = lastLongitude {
            lines.append(String(format: "最新定位: %.5f, %.5f (精度 ±%.0fm, 耗時 %dms, 快取降級: %@)",
                                lat, lng, lastAccuracyMeters ?? -1, lastLocationLatencyMs ?? -1,
                                usedCachedFallback ? "是" : "否"))
        } else {
            lines.append("最新定位: 無資料")
        }
        lines.append("")
        lines.append("--- 最近 10 次 API 請求 ---")
        if recentAPICalls.isEmpty {
            lines.append("(尚無請求紀錄)")
        } else {
            for call in recentAPICalls.prefix(10) {
                let err = call.errorMessage.map { " | 錯誤: \($0)" } ?? ""
                lines.append("[\(call.busOperator)] \(call.routeNo)@\(call.stopID) -> HTTP \(call.statusCode) (\(call.latencyMs)ms)\(err)")
            }
        }
        return lines.joined(separator: "\n")
    }

    static var locationAuthDescription: String {
        switch CLLocationManager().authorizationStatus {
        case .authorizedAlways: return "永遠允許 (Always)"
        case .authorizedWhenInUse: return "使用期間 (WhenInUse)"
        case .denied: return "已拒絕 (Denied)"
        case .restricted: return "受限制 (Restricted)"
        case .notDetermined: return "尚未詢問 (NotDetermined)"
        @unknown default: return "未知"
        }
    }
}
