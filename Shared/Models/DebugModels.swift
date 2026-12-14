import Foundation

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
    var appGroupLastWriteBy: String = "尚未寫入"
    var appGroupLastWriteAt: Date?

    var sqliteStopCount: Int = 0
    var sqliteRouteCount: Int = 0
    var indexVersion: String = "未下載"

    var recentAPICalls: [APICallLogEntry] = []

    func formattedTextReport() -> String {
        let df = ISO8601DateFormatter()
        var lines: [String] = []
        lines.append("=== 香港巴士「回家雷達」診斷報告 ===")
        lines.append("匯出時間: \(df.string(from: Date()))")
        lines.append("App Group (\(resolvedAppGroupID)): \(appGroupAccessible ? "正常互通" : "不可用（請檢查簽名設定）")")
        lines.append("最後寫入來源: \(appGroupLastWriteBy) @ \(appGroupLastWriteAt.map { df.string(from: $0) } ?? "-")")
        lines.append("SQLite 索引: 版本 \(indexVersion) | 站點數 \(sqliteStopCount) | 路線數 \(sqliteRouteCount)")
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
}
