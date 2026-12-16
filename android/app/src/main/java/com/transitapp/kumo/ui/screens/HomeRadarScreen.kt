package com.transitapp.kumo.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.KeyboardArrowDown
import androidx.compose.material.icons.rounded.KeyboardArrowUp
import androidx.compose.material.icons.rounded.Star
import androidx.compose.material3.Icon
import androidx.compose.material3.LocalTextStyle
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.transitapp.kumo.model.RadarSnapshot
import com.transitapp.kumo.model.SavedDestination
import com.transitapp.kumo.ui.RadarViewModel
import com.transitapp.kumo.ui.components.FloatingPillHeader
import com.transitapp.kumo.ui.components.KumoPrimaryButton
import com.transitapp.kumo.ui.components.RouteCard
import com.transitapp.kumo.ui.theme.KumoCanvasBackground
import com.transitapp.kumo.ui.theme.ThemeTokens
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

private enum class MainTab(val label: String) {
    RADAR("通勤"),
    NEARBY("附近")
}

@Composable
fun HomeRadarScreen(viewModel: RadarViewModel) {
    val state by viewModel.uiState.collectAsState()
    val tokens = ThemeTokens.resolve(state.preferences.theme)
    val (activeDest, isAuto) = viewModel.activeDestinationResolution()

    var activeTab by remember { mutableStateOf(MainTab.RADAR) }
    var nearbyRefreshSignal by remember { mutableIntStateOf(0) }
    var showSettings by remember { mutableStateOf(false) }
    var showDestPicker by remember { mutableStateOf(false) }
    var showPinnedDialog by remember { mutableStateOf(false) }
    var quickPinFromNearby by remember { mutableStateOf<com.transitapp.kumo.model.NearbyRouteItem?>(null) }
    var editingDestination by remember { mutableStateOf<SavedDestination?>(null) }
    var showHiddenNoETA by remember { mutableStateOf(false) }

    Box(modifier = Modifier.fillMaxSize()) {
        KumoCanvasBackground(tokens = tokens)

        Column(modifier = Modifier.fillMaxSize().navigationBarsPadding()) {
            FloatingPillHeader(
                tokens = tokens,
                destinations = state.destinations,
                activeDestination = activeDest,
                isAutoSelected = isAuto,
                isRefreshing = state.isRefreshing,
                themePreference = state.preferences.theme,
                onSelectDestination = { viewModel.selectDestination(it) },
                onEnableAuto = { viewModel.enableAutoDestination() },
                onAddDestination = {
                    editingDestination = null
                    showDestPicker = true
                },
                onRefresh = {
                    if (activeTab == MainTab.RADAR) {
                        viewModel.refreshRadar()
                    } else {
                        nearbyRefreshSignal++
                    }
                },
                onToggleTheme = { viewModel.cycleThemeQuickly() },
                onOpenSettings = { showSettings = true }
            )

            if (activeTab == MainTab.NEARBY) {
                NearbyBusScreen(
                    viewModel = viewModel,
                    tokens = tokens,
                    refreshSignal = nearbyRefreshSignal
                ) { item ->
                    quickPinFromNearby = item
                    showPinnedDialog = true
                }
            } else when {
                activeDest == null && state.snapshot?.candidates.isNullOrEmpty() -> {
                    EmptyStateView(
                        tokens = tokens,
                        message = "還沒有設定目的地喔，標記你的家、學校或公司後即可隨時偵測最快的巴士",
                        buttonText = "先在地圖標記目的地",
                        busy = false
                    ) {
                        editingDestination = null
                        showDestPicker = true
                    }
                }
                !state.hasIndex -> {
                    EmptyStateView(
                        tokens = tokens,
                        message = when {
                            state.isSyncingIndex -> "正在下載香港九巴與城巴離線站點索引，請稍候…"
                            state.indexError != null -> state.indexError!!
                            else -> "首次使用需要下載香港巴士離線索引（約數秒，之後免流量秒查）"
                        },
                        buttonText = if (state.isSyncingIndex) "下載中…" else "立即下載離線索引",
                        busy = state.isSyncingIndex
                    ) {
                        viewModel.syncBusIndex()
                    }
                }
                state.snapshot != null && (state.snapshot!!.candidates.isNotEmpty() || state.snapshot!!.hiddenNoETACandidates.isNotEmpty()) -> {
                    val snap = state.snapshot!!
                    LazyColumn(
                        modifier = Modifier.fillMaxSize(),
                        contentPadding = PaddingValues(start = 18.dp, end = 18.dp, top = 8.dp, bottom = 120.dp),
                        verticalArrangement = Arrangement.spacedBy(14.dp)
                    ) {
                        item(key = "top_bar") {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                modifier = Modifier.fillMaxWidth()
                            ) {
                                if (!snap.statusMessage.isNullOrBlank()) {
                                    Text(
                                        text = snap.statusMessage,
                                        color = tokens.textSecondary,
                                        fontSize = 12.sp,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                        modifier = Modifier.weight(1f).padding(end = 8.dp)
                                    )
                                } else {
                                    Spacer(Modifier.weight(1f))
                                }

                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                                    modifier = Modifier
                                        .clip(CircleShape)
                                        .background(tokens.cardSurface)
                                        .border(1.dp, tokens.border, CircleShape)
                                        .clickable { showPinnedDialog = true }
                                        .padding(horizontal = 11.dp, vertical = 6.dp)
                                ) {
                                    Icon(
                                        imageVector = if (state.pinnedRoutes.isEmpty()) Icons.Rounded.Add else Icons.Rounded.Star,
                                        contentDescription = null,
                                        tint = tokens.textSecondary,
                                        modifier = Modifier.size(13.dp)
                                    )
                                    Text(
                                        text = if (state.pinnedRoutes.isEmpty()) "常用線" else "常用線 (${state.pinnedRoutes.size})",
                                        color = tokens.textSecondary,
                                        fontSize = 12.sp,
                                        fontWeight = FontWeight.SemiBold,
                                        style = LocalTextStyle.current.copy(fontFeatureSettings = "tnum")
                                    )
                                }
                            }
                        }

                        itemsIndexed(snap.candidates, key = { _, item -> item.uniqueId }) { index, candidate ->
                            RouteCard(
                                candidate = candidate,
                                tokens = tokens,
                                nowMillis = snap.updatedAtMillis,
                                isHero = index == 0
                            )
                        }

                        if (snap.distantPinnedCount > 0) {
                            item(key = "distant_pinned") {
                                Box(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clip(RoundedCornerShape(12.dp))
                                        .background(tokens.recessedSurface)
                                        .clickable { showPinnedDialog = true }
                                        .padding(horizontal = 12.dp, vertical = 9.dp),
                                    contentAlignment = Alignment.Center
                                ) {
                                    Text(
                                        text = "另有 ${snap.distantPinnedCount} 條常用線距目前位置超過 2km（點此管理或開啟始終置頂）",
                                        color = tokens.textMuted,
                                        fontSize = 11.sp,
                                        textAlign = TextAlign.Center,
                                        style = LocalTextStyle.current.copy(fontFeatureSettings = "tnum")
                                    )
                                }
                            }
                        }

                        if (snap.hiddenNoETACandidates.isNotEmpty()) {
                            item(key = "hidden_no_eta_toggle") {
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.Center,
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clip(RoundedCornerShape(12.dp))
                                        .background(tokens.recessedSurface)
                                        .border(1.dp, tokens.border, RoundedCornerShape(12.dp))
                                        .clickable { showHiddenNoETA = !showHiddenNoETA }
                                        .padding(horizontal = 14.dp, vertical = 9.dp)
                                ) {
                                    Icon(
                                        imageVector = if (showHiddenNoETA) Icons.Rounded.KeyboardArrowUp else Icons.Rounded.KeyboardArrowDown,
                                        contentDescription = null,
                                        tint = tokens.textMuted,
                                        modifier = Modifier.size(16.dp)
                                    )
                                    Spacer(Modifier.width(4.dp))
                                    Text(
                                        text = if (showHiddenNoETA) {
                                            "收起暫無班次路線（${snap.hiddenNoETACandidates.size}）"
                                        } else {
                                            "已隱藏 ${snap.hiddenNoETACandidates.size} 條暫無班次路線（點擊查看）"
                                        },
                                        color = tokens.textMuted,
                                        fontSize = 11.sp,
                                        fontWeight = FontWeight.SemiBold,
                                        style = LocalTextStyle.current.copy(fontFeatureSettings = "tnum")
                                    )
                                }
                            }
                            if (showHiddenNoETA) {
                                itemsIndexed(snap.hiddenNoETACandidates, key = { _, item -> "hidden-${item.uniqueId}" }) { _, hidden ->
                                    RouteCard(
                                        candidate = hidden,
                                        tokens = tokens,
                                        nowMillis = snap.updatedAtMillis,
                                        isHero = false
                                    )
                                }
                            }
                        }

                        item(key = "footer") {
                            FooterStatusLine(snapshot = snap, tokens = tokens)
                        }
                    }
                }
                else -> {
                    Column(
                        modifier = Modifier.fillMaxSize(),
                        horizontalAlignment = Alignment.CenterHorizontally
                    ) {
                        Box(modifier = Modifier.weight(1f)) {
                            EmptyStateView(
                                tokens = tokens,
                                message = if (state.isRefreshing) {
                                    "正在定位並搜尋最快的巴士…"
                                } else {
                                    state.snapshot?.statusMessage ?: "暫無候選路線，點下方重新搜尋或手動加入常用線"
                                },
                                buttonText = if (state.isRefreshing) "搜尋中…" else "重新偵測",
                                busy = state.isRefreshing
                            ) {
                                viewModel.refreshRadar()
                            }
                        }

                        if (state.hasIndex) {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(5.dp),
                                modifier = Modifier
                                    .padding(bottom = 96.dp)
                                    .clip(CircleShape)
                                    .background(tokens.cardSurface)
                                    .border(1.dp, tokens.border, CircleShape)
                                    .clickable { showPinnedDialog = true }
                                    .padding(horizontal = 14.dp, vertical = 8.dp)
                            ) {
                                Icon(Icons.Rounded.Star, contentDescription = null, tint = tokens.textSecondary, modifier = Modifier.size(14.dp))
                                Text("＋ 手動添加常用巴士路線", color = tokens.textSecondary, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                            }
                        }
                    }
                }
            }
        }

        // Floating Bottom Segmented Pill (Radar / Nearby)
        Row(
            horizontalArrangement = Arrangement.spacedBy(4.dp),
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .navigationBarsPadding()
                .padding(bottom = 14.dp)
                .clip(CircleShape)
                .background(tokens.cardSurface)
                .border(1.dp, tokens.borderStrong, CircleShape)
                .padding(4.dp)
        ) {
            MainTab.entries.forEach { tab ->
                val selected = activeTab == tab
                Box(
                    contentAlignment = Alignment.Center,
                    modifier = Modifier
                        .clip(CircleShape)
                        .background(
                            if (selected) {
                                if (tokens.isDark) androidx.compose.ui.graphics.Color(0xFFF2F3F5) else tokens.accentSky
                            } else androidx.compose.ui.graphics.Color.Transparent
                        )
                        .clickable { activeTab = tab }
                        .padding(horizontal = 24.dp, vertical = 9.dp)
                ) {
                    Text(
                        text = tab.label,
                        color = if (selected) tokens.primaryButtonText else tokens.textSecondary,
                        fontSize = 13.sp,
                        fontWeight = FontWeight.Bold
                    )
                }
            }
        }
    }

    if (showSettings) {
        SettingsDialog(
            viewModel = viewModel,
            tokens = tokens,
            onDismiss = { showSettings = false },
            onAddDestination = {
                showSettings = false
                editingDestination = null
                showDestPicker = true
            },
            onEditDestination = { dest ->
                showSettings = false
                editingDestination = dest
                showDestPicker = true
            },
            onManagePinnedRoutes = {
                showSettings = false
                showPinnedDialog = true
            }
        )
    }

    if (showDestPicker) {
        DestinationPickerDialog(
            tokens = tokens,
            existing = editingDestination,
            isFirstDestination = state.destinations.isEmpty(),
            onDismiss = { showDestPicker = false },
            onSave = { saved ->
                viewModel.upsertDestination(saved)
                showDestPicker = false
            }
        )
    }

    if (showPinnedDialog) {
        PinnedRouteDialog(
            viewModel = viewModel,
            tokens = tokens,
            quickPinItem = quickPinFromNearby,
            onDismiss = {
                quickPinFromNearby = null
                showPinnedDialog = false
            }
        )
    }
}

@Composable
private fun EmptyStateView(
    tokens: ThemeTokens,
    message: String,
    buttonText: String,
    busy: Boolean,
    onAction: () -> Unit
) {
    Column(
        modifier = Modifier.fillMaxSize().padding(horizontal = 36.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center
    ) {
        Text(
            text = message,
            color = tokens.textSecondary,
            fontSize = 15.sp,
            textAlign = TextAlign.Center,
            lineHeight = 22.sp
        )
        Spacer(Modifier.height(18.dp))
        KumoPrimaryButton(
            text = buttonText,
            tokens = tokens,
            busy = busy,
            onClick = onAction
        )
    }
}

@Composable
private fun FooterStatusLine(snapshot: RadarSnapshot, tokens: ThemeTokens) {
    val timeStr = SimpleDateFormat("HH:mm", Locale.US).format(Date(snapshot.updatedAtMillis))
    val parts = mutableListOf("上次更新 $timeStr")
    snapshot.distanceToDestinationKm?.let {
        parts.add(String.format(Locale.US, "距目標 %.1f km", it))
    }
    snapshot.indexVersion?.let {
        parts.add("離線索引 $it")
    }
    Text(
        text = parts.joinToString(" · "),
        color = tokens.textMuted,
        fontSize = 11.sp,
        textAlign = TextAlign.Center,
        modifier = Modifier.fillMaxWidth().padding(top = 6.dp, bottom = 22.dp),
        style = LocalTextStyle.current.copy(fontFeatureSettings = "tnum")
    )
}
