package com.transitapp.kumo.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.LocalTextStyle
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.transitapp.kumo.data.DirectRouteMatch
import com.transitapp.kumo.model.*
import com.transitapp.kumo.ui.RadarViewModel
import com.transitapp.kumo.ui.components.KumoPrimaryButton
import com.transitapp.kumo.ui.components.MiniOperatorTag
import com.transitapp.kumo.ui.components.OperatorBadge
import com.transitapp.kumo.ui.theme.ThemeTokens
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.util.Locale

@Composable
fun RouteDetailDialog(
    initialRoute: BusRouteRecord,
    userLocation: GeoPoint?,
    viewModel: RadarViewModel,
    tokens: ThemeTokens,
    onDismiss: () -> Unit,
    onQuickPin: (NearbyRouteItem) -> Unit
) {
    val scope = rememberCoroutineScope()
    val engine = viewModel.engine

    var directions by remember { mutableStateOf<List<BusRouteRecord>>(listOf(initialRoute)) }
    var activeRoute by remember { mutableStateOf(initialRoute) }
    var stops by remember { mutableStateOf<List<RouteStopOption>>(emptyList()) }
    var selectedStopID by remember { mutableStateOf<String?>(null) }
    var arrivalsByStopID by remember { mutableStateOf<Map<String, List<BusArrival>>>(emptyMap()) }
    var loadingStopIDs by remember { mutableStateOf<Set<String>>(emptySet()) }
    var fareByStopID by remember { mutableStateOf<Map<String, Double>>(emptyMap()) }
    var nowMillis by remember { mutableLongStateOf(System.currentTimeMillis()) }

    val nearestStopID = remember(stops, userLocation) {
        if (userLocation == null || stops.isEmpty()) null
        else stops.minByOrNull { userLocation.distanceMetersTo(it.stop.point) }?.stop?.id
    }

    fun fetchStopETA(route: BusRouteRecord, opt: RouteStopOption, totalStops: Int) {
        if (loadingStopIDs.contains(opt.stop.id)) return
        loadingStopIDs = loadingStopIDs + opt.stop.id
        scope.launch {
            val fare = fareByStopID[opt.stop.id] ?: withContext(Dispatchers.IO) {
                engine.indexStore.lookupFare(route.routeKey, opt.stop.id)
            }
            if (fare != null) {
                fareByStopID = fareByStopID + (opt.stop.id to fare)
            }
            val dummyMatch = DirectRouteMatch(
                route = route,
                boardingStop = opt.stop,
                alightingStop = opt.stop,
                kmbBoardingStopID = opt.kmbStopID,
                ctbBoardingStopID = opt.ctbStopID,
                stopsBetween = 1,
                totalRouteStops = maxOf(2, totalStops),
                fareHKD = fare
            )
            val list = withContext(Dispatchers.IO) {
                engine.etaClient.fetchArrivals(dummyMatch)
            }
            nowMillis = System.currentTimeMillis()
            arrivalsByStopID = arrivalsByStopID + (opt.stop.id to list)
            loadingStopIDs = loadingStopIDs - opt.stop.id
        }
    }

    LaunchedEffect(initialRoute.routeKey) {
        directions = withContext(Dispatchers.IO) {
            engine.indexStore.siblingDirections(initialRoute)
        }.ifEmpty { listOf(initialRoute) }
    }

    LaunchedEffect(activeRoute.routeKey) {
        selectedStopID = null
        arrivalsByStopID = emptyMap()
        fareByStopID = emptyMap()
        loadingStopIDs = emptySet()
        val loaded = withContext(Dispatchers.IO) {
            engine.indexStore.stopsForRoute(activeRoute)
        }
        stops = loaded
        val nearOpt = if (userLocation != null && loaded.isNotEmpty()) {
            loaded.minByOrNull { userLocation.distanceMetersTo(it.stop.point) }
        } else null
        if (nearOpt != null) {
            selectedStopID = nearOpt.stop.id
            fetchStopETA(activeRoute, nearOpt, loaded.size)
        }
    }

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
        ) {
            // Header
            Row(
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 20.dp, vertical = 14.dp)
            ) {
                OperatorBadge(
                    routeNo = activeRoute.routeNo,
                    operatorKind = activeRoute.operatorKind,
                    tokens = tokens,
                    compact = false
                )
                Spacer(Modifier.width(10.dp))
                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(
                        text = "往 ${activeRoute.destZh}",
                        color = tokens.textPrimary,
                        fontSize = 16.sp,
                        fontWeight = FontWeight.Bold,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                    Text(
                        text = "由 ${activeRoute.origZh} 開出",
                        color = tokens.textMuted,
                        fontSize = 11.sp,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                }
                Spacer(Modifier.width(8.dp))
                Box(
                    contentAlignment = Alignment.Center,
                    modifier = Modifier
                        .size(32.dp)
                        .clip(CircleShape)
                        .background(tokens.controlSurface)
                        .clickable(onClick = onDismiss)
                ) {
                    Icon(Icons.Rounded.Close, contentDescription = "關閉", tint = tokens.textSecondary, modifier = Modifier.size(16.dp))
                }
            }

            // Direction Switcher (Outbound / Inbound)
            if (directions.size > 1) {
                Row(
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    modifier = Modifier
                        .fillMaxWidth()
                        .horizontalScroll(rememberScrollState())
                        .padding(horizontal = 20.dp)
                        .padding(bottom = 10.dp)
                ) {
                    directions.forEach { dir ->
                        val selected = dir.routeKey == activeRoute.routeKey
                        Box(
                            modifier = Modifier
                                .clip(CircleShape)
                                .background(
                                    if (selected) (if (tokens.isDark) Color(0xFFF2F3F5) else tokens.accentSky)
                                    else tokens.cardSurface
                                )
                                .border(1.dp, if (selected) Color.Transparent else tokens.border, CircleShape)
                                .clickable { activeRoute = dir }
                                .padding(horizontal = 12.dp, vertical = 7.dp)
                        ) {
                            Text(
                                text = "往 ${dir.destZh}",
                                color = if (selected) tokens.primaryButtonText else tokens.textSecondary,
                                fontSize = 12.sp,
                                fontWeight = FontWeight.SemiBold,
                                maxLines = 1
                            )
                        }
                    }
                }
            }

            // Ordered Stop List
            LazyColumn(
                modifier = Modifier.fillMaxSize(),
                contentPadding = PaddingValues(start = 20.dp, end = 20.dp, top = 4.dp, bottom = 28.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                items(stops, key = { it.id }) { opt ->
                    val isExpanded = selectedStopID == opt.stop.id
                    val isLoading = loadingStopIDs.contains(opt.stop.id)
                    val arrivals = arrivalsByStopID[opt.stop.id]
                    val distMeters = userLocation?.distanceMetersTo(opt.stop.point)
                    val isNearest = opt.stop.id == nearestStopID
                    val fare = fareByStopID[opt.stop.id]
                    val fareStr = fare?.let {
                        if (it % 1.0 == 0.0) "$${it.toInt()}" else String.format(Locale.US, "$%.1f", it)
                    }

                    Column(
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(14.dp))
                            .background(tokens.cardSurface)
                            .border(1.dp, if (isExpanded) tokens.borderStrong else tokens.border, RoundedCornerShape(14.dp))
                            .clickable {
                                if (isExpanded) {
                                    selectedStopID = null
                                } else {
                                    selectedStopID = opt.stop.id
                                    fetchStopETA(activeRoute, opt, stops.size)
                                }
                            }
                            .padding(horizontal = 14.dp, vertical = 11.dp)
                    ) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            modifier = Modifier.fillMaxWidth()
                        ) {
                            Text(
                                text = "${opt.seq}",
                                color = tokens.textMuted,
                                fontSize = 11.sp,
                                fontWeight = FontWeight.Bold,
                                modifier = Modifier.width(24.dp),
                                style = LocalTextStyle.current.copy(fontFeatureSettings = "tnum")
                            )
                            Column(modifier = Modifier.weight(1f).padding(end = 8.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(6.dp)
                                ) {
                                    Text(
                                        text = opt.stop.nameZh,
                                        color = tokens.textPrimary,
                                        fontSize = 14.sp,
                                        fontWeight = if (isExpanded) FontWeight.Bold else FontWeight.Medium,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                        modifier = Modifier.weight(1f, fill = false)
                                    )
                                    if (isNearest) {
                                        Box(
                                            modifier = Modifier
                                                .clip(CircleShape)
                                                .background(if (tokens.isDark) tokens.elevatedSurface else tokens.accentSkySoft)
                                                .padding(horizontal = 6.dp, vertical = 2.dp)
                                        ) {
                                            Text(
                                                text = "最近",
                                                color = if (tokens.isDark) tokens.textPrimary else tokens.accentSkyDeep,
                                                fontSize = 10.sp,
                                                fontWeight = FontWeight.Bold,
                                                maxLines = 1
                                            )
                                        }
                                    }
                                    if (fareStr != null) {
                                        Text(
                                            text = fareStr,
                                            color = tokens.textMuted,
                                            fontSize = 10.sp,
                                            fontWeight = FontWeight.SemiBold,
                                            maxLines = 1,
                                            style = LocalTextStyle.current.copy(fontFeatureSettings = "tnum")
                                        )
                                    }
                                }
                                if (distMeters != null) {
                                    Text(
                                        text = if (distMeters < 1000.0) {
                                            String.format(Locale.US, "距此 %.0fm", distMeters)
                                        } else {
                                            String.format(Locale.US, "距此 %.1f km", distMeters / 1000.0)
                                        },
                                        color = tokens.textMuted,
                                        fontSize = 11.sp,
                                        style = LocalTextStyle.current.copy(fontFeatureSettings = "tnum")
                                    )
                                }
                            }

                            when {
                                isLoading -> CircularProgressIndicator(
                                    modifier = Modifier.size(14.dp),
                                    strokeWidth = 1.8.dp,
                                    color = tokens.textMuted
                                )
                                arrivals != null && arrivals.isNotEmpty() -> {
                                    val m = arrivals.first().minutesFrom(nowMillis)
                                    Text(
                                        text = if (m == 0) "即將" else "$m 分",
                                        color = if (m <= 2) tokens.statusWarning else tokens.textPrimary,
                                        fontSize = 14.sp,
                                        fontWeight = FontWeight.Bold,
                                        style = LocalTextStyle.current.copy(fontFeatureSettings = "tnum")
                                    )
                                }
                                arrivals != null -> {
                                    Text("暫無", color = tokens.textMuted, fontSize = 12.sp)
                                }
                                else -> {
                                    Icon(Icons.Rounded.ChevronRight, null, tint = tokens.textMuted, modifier = Modifier.size(16.dp))
                                }
                            }
                        }

                        if (isExpanded) {
                            HorizontalDivider(color = tokens.border)
                            when {
                                isLoading -> Text("正在抓取實時到站時間…", color = tokens.textMuted, fontSize = 12.sp)
                                !arrivals.isNullOrEmpty() -> {
                                    Row(
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                                    ) {
                                        arrivals.take(3).forEachIndexed { idx, arr ->
                                            if (idx > 0) Text("/", color = tokens.textMuted, fontSize = 12.sp)
                                            Row(
                                                verticalAlignment = Alignment.CenterVertically,
                                                horizontalArrangement = Arrangement.spacedBy(3.dp)
                                            ) {
                                                if (activeRoute.operatorKind == RouteOperatorKind.JOINT) {
                                                    MiniOperatorTag(arr.busOperator, tokens)
                                                }
                                                val m = arr.minutesFrom(nowMillis)
                                                Text(
                                                    text = if (m == 0) "即將到站" else "$m 分",
                                                    color = if (idx == 0) tokens.textPrimary else tokens.textSecondary,
                                                    fontSize = 12.sp,
                                                    fontWeight = FontWeight.Bold,
                                                    style = LocalTextStyle.current.copy(fontFeatureSettings = "tnum")
                                                )
                                            }
                                        }
                                    }
                                }
                                else -> Text("目前暫無實時班次", color = tokens.textMuted, fontSize = 12.sp)
                            }

                            KumoPrimaryButton(
                                text = "★ 從此站加入常用線（自動配返程）",
                                tokens = tokens,
                                modifier = Modifier.fillMaxWidth()
                            ) {
                                val item = NearbyRouteItem(
                                    route = activeRoute,
                                    boardingStop = opt.stop,
                                    kmbStopID = opt.kmbStopID,
                                    ctbStopID = opt.ctbStopID,
                                    distanceMeters = distMeters ?: 100.0,
                                    fareHKD = fare
                                )
                                onDismiss()
                                onQuickPin(item)
                            }
                        }
                    }
                }
            }
        }
    }
}
