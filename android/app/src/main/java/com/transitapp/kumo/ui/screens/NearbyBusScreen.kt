package com.transitapp.kumo.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.StarBorder
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.LocalTextStyle
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.transitapp.kumo.config.AppConstants
import com.transitapp.kumo.model.*
import com.transitapp.kumo.ui.RadarViewModel
import com.transitapp.kumo.ui.components.OperatorBadge
import com.transitapp.kumo.ui.theme.ThemeTokens
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import java.util.Locale
import kotlin.math.ceil
import kotlin.math.max

private enum class NearbyMode(val label: String) {
    BY_ROUTE("按路線"),
    BY_STOP("按車站")
}

@Composable
fun NearbyBusScreen(
    viewModel: RadarViewModel,
    tokens: ThemeTokens,
    refreshSignal: Int,
    onQuickPin: (NearbyRouteItem) -> Unit
) {
    val state by viewModel.uiState.collectAsState()
    val walkSpeed = state.preferences.walkingPace.metersPerMinute

    var radiusMeters by remember { mutableDoubleStateOf(200.0) }
    var viewMode by remember { mutableStateOf(NearbyMode.BY_ROUTE) }
    var searchQuery by remember { mutableStateOf("") }
    var hideNoService by remember { mutableStateOf(true) }
    var rows by remember { mutableStateOf<List<NearbyRouteRow>>(emptyList()) }
    var hkSearchResults by remember { mutableStateOf<List<HKWideRouteSearchResult>>(emptyList()) }
    var isSearchingHK by remember { mutableStateOf(false) }
    var lastUserLocation by remember { mutableStateOf<GeoPoint?>(state.snapshot?.userLocation) }
    var selectedHKRoute by remember { mutableStateOf<BusRouteRecord?>(null) }
    var isLoading by remember { mutableStateOf(false) }
    var statusNote by remember { mutableStateOf<String?>(null) }
    var nowMillis by remember { mutableLongStateOf(System.currentTimeMillis()) }

    val isHKSearchActive = searchQuery.trim().isNotEmpty()

    // Debounced (200ms) HK-wide offline SQLite route search
    LaunchedEffect(searchQuery, state.hasIndex, lastUserLocation) {
        val q = searchQuery.trim()
        if (q.isEmpty() || !state.hasIndex) {
            hkSearchResults = emptyList()
            isSearchingHK = false
            return@LaunchedEffect
        }
        isSearchingHK = true
        delay(200)
        val loc = lastUserLocation ?: viewModel.engine.prefsStore.loadLastLocation()
        val results = withContext(Dispatchers.IO) {
            viewModel.engine.indexStore.searchAllRoutesHKWide(q, loc, limit = 50)
        }
        hkSearchResults = results
        isSearchingHK = false
    }

    LaunchedEffect(radiusMeters, refreshSignal, state.hasIndex, walkSpeed) {
        if (!state.hasIndex) {
            rows = emptyList()
            statusNote = "請先下載香港巴士離線索引"
            return@LaunchedEffect
        }
        isLoading = true
        statusNote = null
        val engine = viewModel.engine
        val loc = engine.locationProvider.fetchCurrentLocation(timeoutMillis = 3500L)
        val pt = loc.point
        if (pt == null) {
            rows = emptyList()
            statusNote = "無法取得定位，請檢查定位權限"
            isLoading = false
            return@LaunchedEffect
        }
        lastUserLocation = pt
        if (loc.usedCachedFallback) {
            statusNote = "使用上次快取位置"
        }

        val items = withContext(Dispatchers.IO) {
            engine.indexStore.findNearbyRoutes(pt, radiusMeters)
        }
        nowMillis = System.currentTimeMillis()
        // Show skeleton rows immediately while ETAs stream in
        rows = items.map { NearbyRouteRow(it, emptyList(), etaLoaded = false, walkSpeedMetersPerMin = walkSpeed) }

        if (items.isEmpty()) {
            statusNote = "附近 ${radiusMeters.toInt()}m 暫無九巴或城巴站點"
            isLoading = false
            return@LaunchedEffect
        }

        // Batch fetch KMB stop-eta per unique stop + top 18 CTB items concurrently
        val arrivalsMap = withContext(Dispatchers.IO) {
            coroutineScope {
                val uniqueKmbStops = items.mapNotNull { it.kmbStopID }.distinct().take(15)
                val kmbBatchJob = uniqueKmbStops.map { sid ->
                    async { sid to engine.etaClient.fetchKMBStopBatch(sid) }
                }
                val ctbTargets = items.filter { it.ctbStopID != null }.take(18)
                val ctbJobs = ctbTargets.map { item ->
                    async {
                        item.id to engine.etaClient.fetchCTBForNearby(
                            item.ctbStopID!!,
                            item.route.routeNo,
                            item.route.boundCTB
                        )
                    }
                }
                val kmbByStop = kmbBatchJob.awaitAll().toMap()
                val ctbByItem = ctbJobs.awaitAll().toMap()

                items.associate { item ->
                    val kmbList = item.kmbStopID?.let { sid ->
                        val stopMap = kmbByStop[sid].orEmpty()
                        val key = "${item.route.routeNo}|${item.route.boundKMB ?: ""}|${item.route.serviceType}"
                        stopMap[key] ?: stopMap.entries
                            .filter { it.key.startsWith("${item.route.routeNo}|${item.route.boundKMB ?: ""}|") }
                            .flatMap { it.value }
                    }.orEmpty()
                    val ctbList = ctbByItem[item.id].orEmpty()
                    item.id to engine.etaClient.mergeArrivals(kmbList, ctbList)
                }
            }
        }

        nowMillis = System.currentTimeMillis()
        rows = items.map { item ->
            NearbyRouteRow(
                item = item,
                arrivals = arrivalsMap[item.id].orEmpty(),
                etaLoaded = true,
                walkSpeedMetersPerMin = walkSpeed
            )
        }.sortedWith(
            compareByDescending<NearbyRouteRow> { it.arrivals.isNotEmpty() }
                .thenBy { (it.item.distanceMeters / 40.0).toInt() }
                .thenBy { it.splitArrivals(nowMillis).second.firstOrNull()?.minutesFrom(nowMillis) ?: 999 }
        )
        isLoading = false
    }

    val filtered = remember(rows, hideNoService) {
        if (hideNoService) rows.filter { it.arrivals.isNotEmpty() } else rows
    }

    Column(modifier = Modifier.fillMaxSize()) {
        // Controls: Radius + Mode + Hide No-Service
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 18.dp, vertical = 4.dp)
        ) {
            listOf(150.0, 250.0, 400.0).forEach { r ->
                val selected = radiusMeters == r
                Box(
                    modifier = Modifier
                        .clip(CircleShape)
                        .background(if (selected) (if (tokens.isDark) Color(0xFFF2F3F5) else tokens.accentSky) else tokens.cardSurface)
                        .border(1.dp, if (selected) Color.Transparent else tokens.border, CircleShape)
                        .clickable { radiusMeters = r }
                        .padding(horizontal = 10.dp, vertical = 5.dp)
                ) {
                    Text(
                        "${r.toInt()}m",
                        color = if (selected) tokens.primaryButtonText else tokens.textSecondary,
                        fontSize = 11.sp,
                        fontWeight = FontWeight.SemiBold,
                        style = LocalTextStyle.current.copy(fontFeatureSettings = "tnum")
                    )
                }
            }

            Spacer(Modifier.weight(1f))

            NearbyMode.entries.forEach { m ->
                val selected = viewMode == m
                Box(
                    modifier = Modifier
                        .clip(CircleShape)
                        .background(if (selected) tokens.controlPressed else tokens.cardSurface)
                        .border(1.dp, if (selected) tokens.borderStrong else tokens.border, CircleShape)
                        .clickable { viewMode = m }
                        .padding(horizontal = 10.dp, vertical = 5.dp)
                ) {
                    Text(
                        m.label,
                        color = if (selected) tokens.textPrimary else tokens.textSecondary,
                        fontSize = 11.sp,
                        fontWeight = FontWeight.SemiBold
                    )
                }
            }
        }

        // Search + Hide No-Service Chip
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            modifier = Modifier.fillMaxWidth().padding(horizontal = 18.dp, vertical = 6.dp)
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier
                    .weight(1f)
                    .clip(RoundedCornerShape(12.dp))
                    .background(tokens.cardSurface)
                    .border(1.dp, tokens.border, RoundedCornerShape(12.dp))
                    .padding(horizontal = 12.dp, vertical = 8.dp)
            ) {
                Icon(Icons.Rounded.Search, null, tint = tokens.textMuted, modifier = Modifier.size(15.dp))
                Spacer(Modifier.width(6.dp))
                Box(Modifier.weight(1f)) {
                    if (searchQuery.isEmpty()) Text("搜尋全港路線號、目的地或站名（如 968、60X）…", color = tokens.textMuted, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    BasicTextField(
                        value = searchQuery,
                        onValueChange = { searchQuery = it },
                        singleLine = true,
                        textStyle = TextStyle(color = tokens.textPrimary, fontSize = 13.sp),
                        cursorBrush = SolidColor(tokens.accentSkyDeep),
                        modifier = Modifier.fillMaxWidth()
                    )
                }
                if (searchQuery.isNotEmpty()) {
                    Icon(Icons.Rounded.Close, null, tint = tokens.textMuted, modifier = Modifier.size(14.dp).clickable { searchQuery = "" })
                }
            }

            Box(
                modifier = Modifier
                    .clip(CircleShape)
                    .background(if (hideNoService) tokens.controlPressed else tokens.cardSurface)
                    .border(1.dp, if (hideNoService) tokens.borderStrong else tokens.border, CircleShape)
                    .clickable { hideNoService = !hideNoService }
                    .padding(horizontal = 10.dp, vertical = 8.dp)
            ) {
                Text(
                    "只看有車",
                    color = if (hideNoService) tokens.textPrimary else tokens.textSecondary,
                    fontSize = 11.sp,
                    fontWeight = FontWeight.SemiBold
                )
            }
        }

        if (isHKSearchActive) {
            when {
                isSearchingHK && hkSearchResults.isEmpty() -> {
                    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                        Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(10.dp)) {
                            CircularProgressIndicator(color = tokens.accentSkyDeep)
                            Text("正在檢索全港巴士路線…", color = tokens.textSecondary, fontSize = 13.sp)
                        }
                    }
                }
                hkSearchResults.isEmpty() -> {
                    Box(Modifier.fillMaxSize().padding(32.dp), contentAlignment = Alignment.Center) {
                        Text(
                            "全港離線資料庫中找不到「${searchQuery.trim()}」相關路線",
                            color = tokens.textSecondary,
                            fontSize = 14.sp
                        )
                    }
                }
                else -> {
                    LazyColumn(
                        modifier = Modifier.fillMaxSize(),
                        contentPadding = PaddingValues(start = 18.dp, end = 18.dp, top = 4.dp, bottom = 108.dp),
                        verticalArrangement = Arrangement.spacedBy(10.dp)
                    ) {
                        item(key = "hk_hdr") {
                            Text(
                                text = "全港離線搜尋結果（共 ${hkSearchResults.size} 條 · 點擊查看完整站表與實時班次）",
                                color = tokens.textMuted,
                                fontSize = 11.sp,
                                fontWeight = FontWeight.SemiBold,
                                style = LocalTextStyle.current.copy(fontFeatureSettings = "tnum")
                            )
                        }
                        items(hkSearchResults, key = { it.id }) { res ->
                            val subtitle = when {
                                res.nearestStop != null && res.nearestDistanceMeters != null && res.nearestDistanceMeters <= 1200.0 -> {
                                    val walkMin = max(1, ceil((res.nearestDistanceMeters * AppConstants.DETOUR_MULTIPLIER) / walkSpeed).toInt())
                                    "最近：${res.nearestStop.nameZh} · 步行約 $walkMin 分"
                                }
                                res.matchedStopName != null -> "途經：${res.matchedStopName} · 由 ${res.route.origZh} 開出"
                                else -> "由 ${res.route.origZh} 開出"
                            }
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clip(RoundedCornerShape(20.dp))
                                    .background(tokens.cardSurface)
                                    .border(1.dp, tokens.border, RoundedCornerShape(20.dp))
                                    .clickable { selectedHKRoute = res.route }
                                    .padding(horizontal = 14.dp, vertical = 12.dp)
                            ) {
                                OperatorBadge(
                                    routeNo = res.route.routeNo,
                                    operatorKind = res.route.operatorKind,
                                    tokens = tokens,
                                    compact = true,
                                    minWidth = 54.dp
                                )
                                Spacer(Modifier.width(10.dp))
                                Column(modifier = Modifier.weight(1f).padding(end = 6.dp), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                                    Text(
                                        text = "往 ${res.route.destZh}",
                                        color = tokens.textPrimary,
                                        fontSize = 14.sp,
                                        fontWeight = FontWeight.SemiBold,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis
                                    )
                                    Text(
                                        text = subtitle,
                                        color = tokens.textMuted,
                                        fontSize = 11.sp,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                        style = LocalTextStyle.current.copy(fontFeatureSettings = "tnum")
                                    )
                                }
                                Icon(Icons.Rounded.ChevronRight, null, tint = tokens.textMuted, modifier = Modifier.size(16.dp))
                            }
                        }
                    }
                }
            }
        } else if (isLoading && rows.isEmpty()) {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                CircularProgressIndicator(color = tokens.accentSkyDeep)
            }
        } else if (filtered.isEmpty()) {
            Box(Modifier.fillMaxSize().padding(32.dp), contentAlignment = Alignment.Center) {
                Text(statusNote ?: "附近暫無符合條件的巴士路線", color = tokens.textSecondary, fontSize = 14.sp)
            }
        } else {
            LazyColumn(
                modifier = Modifier.fillMaxSize(),
                contentPadding = PaddingValues(start = 18.dp, end = 18.dp, top = 4.dp, bottom = 92.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                if (viewMode == NearbyMode.BY_ROUTE) {
                    items(filtered, key = { it.item.id }) { row ->
                        NearbyRowCard(row = row, tokens = tokens, nowMillis = nowMillis) {
                            onQuickPin(row.item)
                        }
                    }
                } else {
                    val grouped = filtered.groupBy { it.item.boardingStop.id }
                        .values
                        .sortedBy { it.first().item.distanceMeters }
                    grouped.forEach { stopRows ->
                        val first = stopRows.first().item
                        item(key = "hdr-${first.boardingStop.id}") {
                            Text(
                                text = String.format(Locale.US, "%s · %.0fm", first.boardingStop.nameZh, first.distanceMeters),
                                color = tokens.textMuted,
                                fontSize = 12.sp,
                                fontWeight = FontWeight.Bold,
                                modifier = Modifier.padding(top = 6.dp, bottom = 2.dp),
                                style = LocalTextStyle.current.copy(fontFeatureSettings = "tnum")
                            )
                        }
                        items(stopRows, key = { "grp-${it.item.id}" }) { row ->
                            NearbyRowCard(row = row, tokens = tokens, nowMillis = nowMillis) {
                                onQuickPin(row.item)
                            }
                        }
                    }
                }
            }
        }
    }

    selectedHKRoute?.let { route ->
        RouteDetailDialog(
            initialRoute = route,
            userLocation = lastUserLocation ?: viewModel.engine.prefsStore.loadLastLocation(),
            viewModel = viewModel,
            tokens = tokens,
            onDismiss = { selectedHKRoute = null },
            onQuickPin = onQuickPin
        )
    }
}

@Composable
private fun NearbyRowCard(
    row: NearbyRouteRow,
    tokens: ThemeTokens,
    nowMillis: Long,
    onPin: () -> Unit
) {
    val (missed, catchable) = row.splitArrivals(nowMillis)
    val primary = catchable.firstOrNull()
    val secondary = catchable.drop(1).take(2)
    val missedFirst = missed.firstOrNull()

    Row(
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(20.dp))
            .background(tokens.cardSurface)
            .border(1.dp, tokens.border, RoundedCornerShape(20.dp))
            .padding(horizontal = 14.dp, vertical = 12.dp)
    ) {
        OperatorBadge(row.item.route.routeNo, row.item.route.operatorKind, tokens, compact = true, minWidth = 54.dp)
        Spacer(Modifier.width(10.dp))

        Column(modifier = Modifier.weight(1f).padding(end = 8.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(
                text = "往 ${row.item.route.destZh}",
                color = tokens.textPrimary,
                fontSize = 14.sp,
                fontWeight = FontWeight.SemiBold,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
            val fareSuffix = row.item.formattedFare?.let { " · $it" } ?: ""
            Text(
                text = "${row.item.boardingStop.nameZh} · 步行 ${row.walkMinutes} 分$fareSuffix",
                color = tokens.textSecondary,
                fontSize = 11.sp,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                style = LocalTextStyle.current.copy(fontFeatureSettings = "tnum")
            )
            if (missedFirst != null) {
                Text(
                    text = BusArrival.missedText(missedFirst.minutesFrom(nowMillis)),
                    color = tokens.textMuted,
                    fontSize = 10.sp,
                    textDecoration = TextDecoration.LineThrough,
                    style = LocalTextStyle.current.copy(fontFeatureSettings = "tnum")
                )
            }
        }

        Column(horizontalAlignment = Alignment.End) {
            if (!row.etaLoaded) {
                CircularProgressIndicator(modifier = Modifier.size(14.dp), strokeWidth = 1.8.dp, color = tokens.textMuted)
            } else if (primary != null) {
                val m = primary.minutesFrom(nowMillis)
                Text(
                    text = if (m == 0) "即將" else "${m}分",
                    color = if (m <= 2) tokens.statusWarning else tokens.textPrimary,
                    fontSize = 18.sp,
                    fontWeight = FontWeight.Bold,
                    style = LocalTextStyle.current.copy(fontFeatureSettings = "tnum")
                )
                if (secondary.isNotEmpty()) {
                    Text(
                        text = secondary.joinToString(" / ") { "${it.minutesFrom(nowMillis)}分" },
                        color = tokens.textSecondary,
                        fontSize = 11.sp,
                        style = LocalTextStyle.current.copy(fontFeatureSettings = "tnum")
                    )
                }
            } else {
                Text("暫無", color = tokens.textMuted, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
            }
        }

        Spacer(Modifier.width(8.dp))
        Box(
            contentAlignment = Alignment.Center,
            modifier = Modifier
                .size(28.dp)
                .clip(CircleShape)
                .background(tokens.controlSurface)
                .clickable(onClick = onPin)
        ) {
            Icon(Icons.Rounded.StarBorder, contentDescription = "加入常用線", tint = tokens.textSecondary, modifier = Modifier.size(15.dp))
        }
    }
}
