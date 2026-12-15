package com.transitapp.kumo.ui.screens

import android.content.Intent
import android.net.Uri
import android.provider.Settings
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.transitapp.kumo.config.AppConstants
import com.transitapp.kumo.model.AppThemePreference
import com.transitapp.kumo.model.SavedDestination
import com.transitapp.kumo.model.SortStrategy
import com.transitapp.kumo.ui.RadarViewModel
import com.transitapp.kumo.ui.components.KumoPrimaryButton
import com.transitapp.kumo.ui.components.destinationIcon
import com.transitapp.kumo.ui.theme.ThemeTokens
import java.util.Locale

@Composable
fun SettingsDialog(
    viewModel: RadarViewModel,
    tokens: ThemeTokens,
    onDismiss: () -> Unit,
    onAddDestination: () -> Unit,
    onEditDestination: (SavedDestination) -> Unit,
    onManagePinnedRoutes: () -> Unit
) {
    val context = LocalContext.current
    val state by viewModel.uiState.collectAsState()
    var blockedInput by remember { mutableStateOf("") }
    var showDebug by remember { mutableStateOf(false) }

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
                Text("設定", color = tokens.textPrimary, fontSize = 20.sp, fontWeight = FontWeight.Bold)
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
                    Icon(Icons.Rounded.Close, null, tint = tokens.textSecondary, modifier = Modifier.size(16.dp))
                }
            }

            Spacer(Modifier.height(12.dp))

            Column(
                modifier = Modifier.weight(1f).verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(16.dp)
            ) {
                // 1. Destinations
                SettingsCard("目的地與時段規則", tokens) {
                    state.destinations.forEach { dest ->
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            Box(
                                contentAlignment = Alignment.Center,
                                modifier = Modifier.size(28.dp).clip(CircleShape).background(tokens.controlSurface)
                            ) {
                                Icon(
                                    destinationIcon(dest.iconKey),
                                    null,
                                    tint = if (tokens.isDark) tokens.textPrimary else tokens.accentSkyDeep,
                                    modifier = Modifier.size(15.dp)
                                )
                            }
                            Column(Modifier.weight(1f)) {
                                Text(dest.name, color = tokens.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                                Text(
                                    String.format(Locale.US, "%.4f, %.4f", dest.coordinate.latitude, dest.coordinate.longitude),
                                    color = tokens.textMuted,
                                    fontSize = 10.sp,
                                    style = LocalTextStyle.current.copy(fontFeatureSettings = "tnum")
                                )
                            }
                            Text(
                                "編輯",
                                color = tokens.textSecondary,
                                fontSize = 12.sp,
                                fontWeight = FontWeight.SemiBold,
                                modifier = Modifier.clickable { onEditDestination(dest) }.padding(horizontal = 6.dp, vertical = 4.dp)
                            )
                            Icon(
                                Icons.Rounded.DeleteOutline,
                                null,
                                tint = tokens.statusMissed,
                                modifier = Modifier.size(16.dp).clickable { viewModel.deleteDestination(dest) }
                            )
                        }
                    }

                    Box(
                        contentAlignment = Alignment.Center,
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(12.dp))
                            .background(tokens.controlSurface)
                            .clickable { onAddDestination() }
                            .padding(vertical = 10.dp)
                    ) {
                        Text(
                            "＋ 在地圖新增目的地",
                            color = if (tokens.isDark) tokens.textPrimary else tokens.accentSkyDeep,
                            fontSize = 13.sp,
                            fontWeight = FontWeight.SemiBold
                        )
                    }

                    HorizontalDivider(color = tokens.border)

                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f)) {
                            Text("依時段自動切換目的地", color = tokens.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.Medium)
                            Text("${state.preferences.homeSwitchHour}:00 後自動切回「家」", color = tokens.textMuted, fontSize = 11.sp)
                        }
                        Switch(
                            checked = state.preferences.autoSwitchByTime,
                            onCheckedChange = { checked ->
                                viewModel.updatePreferences({ it.copy(autoSwitchByTime = checked) }, triggerRefresh = true)
                            }
                        )
                    }
                }

                // 2. Pinned Bus Routes Entry Card
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(24.dp))
                        .background(tokens.cardSurface)
                        .border(1.dp, tokens.border, RoundedCornerShape(24.dp))
                        .clickable { onManagePinnedRoutes() }
                        .padding(18.dp)
                ) {
                    Column(Modifier.weight(1f)) {
                        Text("常用巴士路線（${state.pinnedRoutes.size} 條）", color = tokens.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                        Text("手動固定直達或兩程轉乘路線，支援抵達轉車站自動接力", color = tokens.textMuted, fontSize = 11.sp)
                    }
                    Icon(Icons.Rounded.ChevronRight, null, tint = tokens.textMuted, modifier = Modifier.size(18.dp))
                }

                // 3. Walk Radius & Route Preferences
                SettingsCard("步行與路線偏好", tokens) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text("上/下車最大步行半徑", color = tokens.textPrimary, fontSize = 14.sp)
                        Spacer(Modifier.weight(1f))
                        Text(
                            "${state.preferences.walkRadiusMeters.toInt()}m",
                            color = if (tokens.isDark) tokens.textPrimary else tokens.accentSkyDeep,
                            fontSize = 14.sp,
                            fontWeight = FontWeight.Bold,
                            style = LocalTextStyle.current.copy(fontFeatureSettings = "tnum")
                        )
                    }
                    Slider(
                        value = state.preferences.walkRadiusMeters.toFloat(),
                        onValueChange = { v ->
                            val snapped = (Math.round(v / 50f) * 50).toDouble()
                            viewModel.updatePreferences({ it.copy(walkRadiusMeters = snapped) })
                        },
                        onValueChangeFinished = { viewModel.refreshRadar() },
                        valueRange = AppConstants.MIN_WALK_RADIUS_METERS.toFloat()..AppConstants.MAX_WALK_RADIUS_METERS.toFloat(),
                        steps = 9
                    )

                    HorizontalDivider(color = tokens.border)

                    Text("步行速度（影響趕車判定）", color = tokens.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.Medium)
                    Row(
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(CircleShape)
                            .background(tokens.controlSurface)
                            .padding(4.dp)
                    ) {
                        com.transitapp.kumo.model.WalkingPace.entries.forEach { pace ->
                            val selected = state.preferences.walkingPace == pace
                            Box(
                                contentAlignment = Alignment.Center,
                                modifier = Modifier
                                    .weight(1f)
                                    .clip(CircleShape)
                                    .background(if (selected) (if (tokens.isDark) Color(0xFFF2F3F5) else tokens.accentSky) else Color.Transparent)
                                    .clickable {
                                        viewModel.updatePreferences({ it.copy(walkingPace = pace) }, triggerRefresh = true)
                                    }
                                    .padding(vertical = 8.dp)
                            ) {
                                Text(pace.displayName, color = if (selected) tokens.primaryButtonText else tokens.textSecondary, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                            }
                        }
                    }

                    HorizontalDivider(color = tokens.border)

                    Text("排序邏輯", color = tokens.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.Medium)
                    Row(
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(CircleShape)
                            .background(tokens.controlSurface)
                            .padding(4.dp)
                    ) {
                        SortStrategy.entries.forEach { st ->
                            val selected = state.preferences.sortStrategy == st
                            Box(
                                contentAlignment = Alignment.Center,
                                modifier = Modifier
                                    .weight(1f)
                                    .clip(CircleShape)
                                    .background(if (selected) (if (tokens.isDark) Color(0xFFF2F3F5) else tokens.accentSky) else Color.Transparent)
                                    .clickable {
                                        viewModel.updatePreferences({ it.copy(sortStrategy = st) }, triggerRefresh = true)
                                    }
                                    .padding(vertical = 8.dp)
                            ) {
                                Text(st.displayName, color = if (selected) tokens.primaryButtonText else tokens.textSecondary, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                            }
                        }
                    }

                    HorizontalDivider(color = tokens.border)

                    Text("屏蔽慢線（例：1A、104）", color = tokens.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.Medium)
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Box(
                            modifier = Modifier
                                .weight(1f)
                                .clip(RoundedCornerShape(12.dp))
                                .background(tokens.controlSurface)
                                .padding(horizontal = 12.dp, vertical = 10.dp)
                        ) {
                            if (blockedInput.isEmpty()) Text("輸入路線號…", color = tokens.textMuted, fontSize = 13.sp)
                            BasicTextField(
                                value = blockedInput,
                                onValueChange = { blockedInput = it },
                                singleLine = true,
                                textStyle = TextStyle(color = tokens.textPrimary, fontSize = 13.sp),
                                cursorBrush = SolidColor(tokens.accentSkyDeep),
                                modifier = Modifier.fillMaxWidth()
                            )
                        }
                        KumoPrimaryButton("屏蔽", tokens) {
                            viewModel.addBlockedRoute(blockedInput)
                            blockedInput = ""
                        }
                    }
                    if (state.preferences.blockedRoutes.isNotEmpty()) {
                        Row(
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                            modifier = Modifier.horizontalScroll(rememberScrollState())
                        ) {
                            state.preferences.blockedRoutes.forEach { r ->
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                                    modifier = Modifier
                                        .clip(CircleShape)
                                        .background(tokens.controlSurface)
                                        .border(1.dp, tokens.border, CircleShape)
                                        .clickable { viewModel.removeBlockedRoute(r) }
                                        .padding(horizontal = 10.dp, vertical = 5.dp)
                                ) {
                                    Text(r, color = tokens.textSecondary, fontSize = 12.sp, fontWeight = FontWeight.Bold)
                                    Icon(Icons.Rounded.Close, null, tint = tokens.textMuted, modifier = Modifier.size(12.dp))
                                }
                            }
                        }
                    }
                }

                // 4. Appearance 3-Segment Selector
                SettingsCard("外觀主題", tokens) {
                    Row(
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(CircleShape)
                            .background(tokens.controlSurface)
                            .padding(4.dp)
                    ) {
                        AppThemePreference.entries.forEach { pref ->
                            val selected = state.preferences.theme == pref
                            Box(
                                contentAlignment = Alignment.Center,
                                modifier = Modifier
                                    .weight(1f)
                                    .clip(CircleShape)
                                    .background(if (selected) (if (tokens.isDark) Color(0xFFF2F3F5) else tokens.accentSky) else Color.Transparent)
                                    .clickable { viewModel.updateTheme(pref) }
                                    .padding(vertical = 9.dp)
                            ) {
                                Text(pref.displayName, color = if (selected) tokens.primaryButtonText else tokens.textSecondary, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                            }
                        }
                    }
                }

                // 5. Offline SQLite Index
                SettingsCard("離線站點索引", tokens) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f)) {
                            Text("版本：${state.diagnostics.indexVersion}", color = tokens.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                            Text("站點 ${state.diagnostics.sqliteStopCount} · 路線 ${state.diagnostics.sqliteRouteCount}", color = tokens.textMuted, fontSize = 12.sp)
                        }
                        KumoPrimaryButton(
                            text = if (state.isSyncingIndex) "同步中…" else "更新索引",
                            tokens = tokens,
                            busy = state.isSyncingIndex
                        ) { viewModel.syncBusIndex() }
                    }
                }

                // 6. Android Battery Optimization Guide Card (prevents MIUI/OneUI/ColorOS killing widgets)
                SettingsCard("小組件背景保活（Android 省電設定）", tokens) {
                    Text(
                        "小米、三星、OPPO 等系統預設會限制背景刷新，建議將 Kumo 設為「無限制 / 忽略電池最佳化」，確保桌面小組件隨時秒刷。",
                        color = tokens.textSecondary,
                        fontSize = 12.sp,
                        lineHeight = 18.sp
                    )
                    KumoPrimaryButton(
                        text = "前往開啟「忽略電池最佳化」",
                        tokens = tokens,
                        modifier = Modifier.fillMaxWidth()
                    ) {
                        val intent = Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS).apply {
                            data = Uri.parse("package:${context.packageName}")
                        }
                        runCatching { context.startActivity(intent) }.onFailure {
                            runCatching {
                                context.startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
                            }
                        }
                    }
                }

                // 7. Developer Debug Card
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(24.dp))
                        .background(tokens.cardSurface)
                        .border(1.dp, tokens.border, RoundedCornerShape(24.dp))
                        .clickable {
                            viewModel.reloadDiagnostics()
                            showDebug = true
                        }
                        .padding(18.dp)
                ) {
                    Column(Modifier.weight(1f)) {
                        Text("診斷與除錯面板（Developer Debug）", color = tokens.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                        Text("檢視 GPS 精度、SQLite 站點數、最近 10 次 API 狀態碼與耗時", color = tokens.textMuted, fontSize = 11.sp)
                    }
                    Icon(Icons.Rounded.ChevronRight, null, tint = tokens.textMuted, modifier = Modifier.size(18.dp))
                }
            }
        }
    }

    if (showDebug) {
        DebugDiagnosticsDialog(
            diagnostics = state.diagnostics,
            tokens = tokens,
            onDismiss = { showDebug = false }
        )
    }
}

@Composable
private fun SettingsCard(title: String, tokens: ThemeTokens, content: @Composable ColumnScope.() -> Unit) {
    Column(
        verticalArrangement = Arrangement.spacedBy(12.dp),
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(24.dp))
            .background(tokens.cardSurface)
            .border(1.dp, tokens.border, RoundedCornerShape(24.dp))
            .padding(18.dp)
    ) {
        Text(title, color = tokens.textMuted, fontSize = 12.sp, fontWeight = FontWeight.Bold)
        content()
    }
}
