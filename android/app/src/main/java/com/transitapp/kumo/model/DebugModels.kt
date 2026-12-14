package com.transitapp.kumo.model

import kotlinx.serialization.Serializable
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

@Serializable
data class APICallLogEntry(
    val timestampMillis: Long = System.currentTimeMillis(),
    val busOperator: String,
    val routeNo: String,
    val stopID: String,
    val statusCode: Int,
    val latencyMs: Int,
    val errorMessage: String? = null
)

@Serializable
data class DiagnosticsSnapshot(
    val lastLatitude: Double? = null,
    val lastLongitude: Double? = null,
    val lastAccuracyMeters: Float? = null,
    val lastLocationLatencyMs: Int? = null,
    val usedCachedFallback: Boolean = false,
    val savedDestinationCount: Int = 0,
    val sqliteStopCount: Int = 0,
    val sqliteRouteCount: Int = 0,
    val indexVersion: String = "未下載",
    val recentAPICalls: List<APICallLogEntry> = emptyList()
) {
    fun formattedTextReport(): String {
        val fmt = SimpleDateFormat("yyyy-MM-dd HH:mm:ss", Locale.US)
        val lines = mutableListOf<String>()
        lines.add("=== Kumo Android 診斷報告 ===")
        lines.add("匯出時間: ${fmt.format(Date())}")
        lines.add("SQLite 索引: 版本 $indexVersion | 站點數 $sqliteStopCount | 路線數 $sqliteRouteCount")
        lines.add("已存目的地數: $savedDestinationCount")
        if (lastLatitude != null && lastLongitude != null) {
            lines.add(
                String.format(
                    Locale.US,
                    "最新定位: %.5f, %.5f (精度 ±%.0fm, 耗時 %dms, 快取降級: %s)",
                    lastLatitude, lastLongitude,
                    lastAccuracyMeters ?: -1f,
                    lastLocationLatencyMs ?: -1,
                    if (usedCachedFallback) "是" else "否"
                )
            )
        } else {
            lines.add("最新定位: 無資料")
        }
        lines.add("")
        lines.add("--- 最近 10 次 API 請求 ---")
        if (recentAPICalls.isEmpty()) {
            lines.add("(尚無請求紀錄)")
        } else {
            recentAPICalls.take(10).forEach { call ->
                val err = call.errorMessage?.let { " | 錯誤: $it" } ?: ""
                lines.add("[${call.busOperator}] ${call.routeNo}@${call.stopID} -> HTTP ${call.statusCode} (${call.latencyMs}ms)$err")
            }
        }
        return lines.joinToString("\n")
    }
}
