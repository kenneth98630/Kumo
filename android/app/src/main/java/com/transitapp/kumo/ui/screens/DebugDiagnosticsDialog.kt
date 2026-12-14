package com.transitapp.kumo.ui.screens

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material3.Icon
import androidx.compose.material3.LocalTextStyle
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.transitapp.kumo.model.DiagnosticsSnapshot
import com.transitapp.kumo.ui.components.KumoPrimaryButton
import com.transitapp.kumo.ui.theme.ThemeTokens
import java.util.Locale

@Composable
fun DebugDiagnosticsDialog(
    diagnostics: DiagnosticsSnapshot,
    tokens: ThemeTokens,
    onDismiss: () -> Unit
) {
    val context = LocalContext.current
    var copied by remember { mutableStateOf(false) }

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false)
    ) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .background(tokens.canvas)
                .statusBarsPadding()
                .navigationBarsPadding()
                .padding(horizontal = 20.dp, vertical = 14.dp)
        ) {
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                Text("真機診斷與除錯", color = tokens.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
                Spacer(Modifier.weight(1f))
                Box(
                    contentAlignment = Alignment.Center,
                    modifier = Modifier
                        .size(34.dp)
                        .clip(CircleShape)
                        .background(tokens.controlSurface)
                        .border(1.dp, tokens.border, CircleShape)
                        .clickable { onDismiss() }
                ) {
                    Icon(Icons.Rounded.Close, contentDescription = null, tint = tokens.textSecondary, modifier = Modifier.size(16.dp))
                }
            }

            Spacer(Modifier.height(12.dp))

            Column(
                modifier = Modifier.weight(1f).verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(14.dp)
            ) {
                DiagCard(title = "SQLite 索引與本地儲存", tokens = tokens) {
                    DiagRow("SQLite 站點總數", "${diagnostics.sqliteStopCount}", tokens)
                    DiagRow("SQLite 路線總數", "${diagnostics.sqliteRouteCount}", tokens)
                    DiagRow("索引版本", diagnostics.indexVersion, tokens)
                    DiagRow("已存目的地數量", "${diagnostics.savedDestinationCount} 個", tokens)
                }

                DiagCard(title = "最新 GPS 定位狀態（原生 LocationManager）", tokens = tokens) {
                    if (diagnostics.lastLatitude != null && diagnostics.lastLongitude != null) {
                        DiagRow(
                            "座標",
                            String.format(Locale.US, "%.5f, %.5f", diagnostics.lastLatitude, diagnostics.lastLongitude),
                            tokens
                        )
                        DiagRow(
                            "水平精度",
                            diagnostics.lastAccuracyMeters?.let { String.format(Locale.US, "±%.0f m", it) } ?: "-",
                            tokens
                        )
                        DiagRow(
                            "定位耗時",
                            diagnostics.lastLocationLatencyMs?.let { "$it ms" } ?: "-",
                            tokens
                        )
                        DiagRow(
                            "快取座標降級",
                            if (diagnostics.usedCachedFallback) "是（逾時降級）" else "否（即時定位）",
                            tokens,
                            valueColor = if (diagnostics.usedCachedFallback) tokens.statusWarning else tokens.statusCatchable
                        )
                    } else {
                        Text("尚未取得定位紀錄", color = tokens.textMuted, fontSize = 12.sp)
                    }
                }

                DiagCard(title = "最近 10 次九巴 / 城巴 API 請求", tokens = tokens) {
                    if (diagnostics.recentAPICalls.isEmpty()) {
                        Text("尚無請求紀錄", color = tokens.textMuted, fontSize = 12.sp)
                    } else {
                        diagnostics.recentAPICalls.take(10).forEach { call ->
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                modifier = Modifier.fillMaxWidth()
                            ) {
                                Text(call.busOperator, color = tokens.textPrimary, fontSize = 11.sp, fontWeight = FontWeight.Bold, modifier = Modifier.width(42.dp))
                                Text(
                                    "${call.routeNo} @ ${call.stopID}",
                                    color = tokens.textSecondary,
                                    fontSize = 11.sp,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                    modifier = Modifier.weight(1f),
                                    style = LocalTextStyle.current.copy(fontFeatureSettings = "tnum")
                                )
                                Text(
                                    "HTTP ${call.statusCode}",
                                    color = if (call.statusCode == 200) tokens.statusCatchable else tokens.statusMissed,
                                    fontSize = 11.sp,
                                    fontWeight = FontWeight.Bold,
                                    style = LocalTextStyle.current.copy(fontFeatureSettings = "tnum")
                                )
                                Spacer(Modifier.width(6.dp))
                                Text(
                                    "${call.latencyMs}ms",
                                    color = tokens.textMuted,
                                    fontSize = 11.sp,
                                    modifier = Modifier.width(48.dp),
                                    style = LocalTextStyle.current.copy(fontFeatureSettings = "tnum")
                                )
                            }
                        }
                    }
                }

                KumoPrimaryButton(
                    text = if (copied) "已複製診斷日誌！" else "一鍵複製診斷日誌",
                    tokens = tokens,
                    modifier = Modifier.fillMaxWidth()
                ) {
                    val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                    cm.setPrimaryClip(ClipData.newPlainText("Kumo Diagnostics", diagnostics.formattedTextReport()))
                    copied = true
                }
            }
        }
    }
}

@Composable
private fun DiagCard(title: String, tokens: ThemeTokens, content: @Composable ColumnScope.() -> Unit) {
    Column(
        verticalArrangement = Arrangement.spacedBy(8.dp),
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(24.dp))
            .background(tokens.cardSurface)
            .border(1.dp, tokens.border, RoundedCornerShape(24.dp))
            .padding(16.dp)
    ) {
        Text(title, color = tokens.textMuted, fontSize = 12.sp, fontWeight = FontWeight.Bold)
        content()
    }
}

@Composable
private fun DiagRow(label: String, value: String, tokens: ThemeTokens, valueColor: Color? = null) {
    Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
        Text(label, color = tokens.textSecondary, fontSize = 12.sp)
        Spacer(Modifier.weight(1f))
        Text(
            text = value,
            color = valueColor ?: tokens.textPrimary,
            fontSize = 12.sp,
            fontWeight = FontWeight.SemiBold,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            style = LocalTextStyle.current.copy(fontFeatureSettings = "tnum")
        )
    }
}
