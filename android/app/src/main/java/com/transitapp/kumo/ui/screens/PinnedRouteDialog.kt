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
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.transitapp.kumo.model.*
import com.transitapp.kumo.ui.RadarViewModel
import com.transitapp.kumo.ui.components.KumoPrimaryButton
import com.transitapp.kumo.ui.components.OperatorBadge
import com.transitapp.kumo.ui.components.destinationIcon
import com.transitapp.kumo.ui.theme.ThemeTokens
import java.util.Locale
import java.util.UUID

private enum class PinnedStep {
    LIST, LEG1_ROUTE, LEG1_BOARD, LEG1_ALIGHT, LEG2_ROUTE, LEG2_STOPS
}

@Composable
fun PinnedRouteDialog(
    viewModel: RadarViewModel,
    tokens: ThemeTokens,
    quickPinItem: NearbyRouteItem? = null,
    onDismiss: () -> Unit
) {
    val state by viewModel.uiState.collectAsState()
    val indexStore = viewModel.engine.indexStore
    val userLocation = state.snapshot?.userLocation ?: viewModel.engine.prefsStore.loadLastLocation()

    var step by remember {
        mutableStateOf(
            when {
                quickPinItem != null -> PinnedStep.LEG1_ALIGHT
                state.pinnedRoutes.isEmpty() -> PinnedStep.LEG1_ROUTE
                else -> PinnedStep.LIST
            }
        )
    }
    var editingID by remember { mutableStateOf<String?>(null) }
    var selectedDestID by remember { mutableStateOf(viewModel.activeDestinationResolution().first?.id) }
    var alwaysPin by remember { mutableStateOf(false) }
    var createReverseRoute by remember { mutableStateOf(false) }

    var routeQuery by remember { mutableStateOf("") }
    var routeResults by remember { mutableStateOf(indexStore.searchRoutes("", 40)) }
    var leg1Route by remember { mutableStateOf<BusRouteRecord?>(quickPinItem?.route) }
    var leg1Stops by remember { mutableStateOf(quickPinItem?.let { indexStore.stopsForRoute(it.route) } ?: emptyList()) }
    var stopFilter by remember { mutableStateOf("") }
    var leg1Board by remember {
        mutableStateOf(
            quickPinItem?.let { q ->
                val stops = indexStore.stopsForRoute(q.route)
                stops.firstOrNull { it.stop.id == q.boardingStop.id } ?: stops.firstOrNull()
            }
        )
    }
    var leg1Alight by remember { mutableStateOf<RouteStopOption?>(null) }

    var leg2Query by remember { mutableStateOf("") }
    var leg2Suggestions by remember { mutableStateOf<List<TransferRouteSuggestion>>(emptyList()) }
    var leg2SearchResults by remember { mutableStateOf<List<BusRouteRecord>>(emptyList()) }
    var leg2Route by remember { mutableStateOf<BusRouteRecord?>(null) }
    var leg2Stops by remember { mutableStateOf<List<RouteStopOption>>(emptyList()) }
    var leg2Board by remember { mutableStateOf<RouteStopOption?>(null) }
    var leg2Alight by remember { mutableStateOf<RouteStopOption?>(null) }
    var leg2StopFilter by remember { mutableStateOf("") }

    val boundDestPoint = remember(selectedDestID, state.destinations) {
        state.destinations.firstOrNull { it.id == selectedDestID }?.coordinate
    }

    fun resetEditor() {
        editingID = null
        alwaysPin = false
        routeQuery = ""
        routeResults = indexStore.searchRoutes("", 40)
        leg1Route = null
        leg1Stops = emptyList()
        stopFilter = ""
        leg1Board = null
        leg1Alight = null
        leg2Query = ""
        leg2Suggestions = emptyList()
        leg2SearchResults = emptyList()
        leg2Route = null
        leg2Stops = emptyList()
        leg2Board = null
        leg2Alight = null
        leg2StopFilter = ""
    }

    fun nearestId(stops: List<RouteStopOption>, target: GeoPoint?): String? {
        if (target == null || stops.isEmpty()) return null
        return stops.minByOrNull { target.distanceMetersTo(it.stop.point) }?.id
    }

    fun distText(from: GeoPoint?, to: GeoPoint, prefix: String): String? {
        if (from == null) return null
        val d = from.distanceMetersTo(to)
        return if (d < 1000) String.format(Locale.US, "%s%.0fm", prefix, d)
        else String.format(Locale.US, "%s%.1fkm", prefix, d / 1000.0)
    }

    fun selectLeg1Route(route: BusRouteRecord) {
        leg1Route = route
        leg1Stops = indexStore.stopsForRoute(route)
        stopFilter = ""
        val nId = nearestId(leg1Stops, userLocation)
        leg1Board = leg1Stops.firstOrNull { it.id == nId } ?: leg1Stops.firstOrNull()
        leg1Alight = null
        step = PinnedStep.LEG1_BOARD
    }

    fun loadLeg2Suggestions() {
        val alight = leg1Alight ?: return
        leg2Query = ""
        leg2SearchResults = emptyList()
        leg2Suggestions = indexStore.findRoutesNearStop(
            point = alight.stop.point,
            radiusMeters = 250.0,
            destinationPoint = boundDestPoint,
            excludeRouteNo = leg1Route?.routeNo,
            limit = 40
        )
    }

    fun selectLeg2Route(route: BusRouteRecord, preBoard: RouteStopOption?) {
        leg2Route = route
        leg2Stops = indexStore.stopsForRoute(route)
        leg2StopFilter = ""
        leg2Board = preBoard?.let { pb -> leg2Stops.firstOrNull { it.stop.id == pb.stop.id } }
            ?: nearestId(leg2Stops, leg1Alight?.stop?.point)?.let { nid -> leg2Stops.firstOrNull { it.id == nid } }
            ?: leg2Stops.firstOrNull()
        val bSeq = leg2Board?.seq ?: 0
        val downstream = leg2Stops.filter { it.seq > bSeq }
        leg2Alight = nearestId(downstream, boundDestPoint)?.let { nid -> downstream.firstOrNull { it.id == nid } }
        step = PinnedStep.LEG2_STOPS
    }

    fun beginEditing(pinned: PinnedRoute) {
        resetEditor()
        editingID = pinned.id
        selectedDestID = pinned.destinationID
        alwaysPin = pinned.alwaysPin
        val r1 = indexStore.routeRecord(pinned.routeKey)
        if (r1 != null) {
            leg1Route = r1
            leg1Stops = indexStore.stopsForRoute(r1)
            leg1Board = leg1Stops.firstOrNull { it.stop.id == pinned.boardingStopID } ?: leg1Stops.firstOrNull()
            leg1Alight = pinned.alightingStopID?.let { aid -> leg1Stops.firstOrNull { it.stop.id == aid } }
            pinned.transferLeg?.let { tLeg ->
                indexStore.routeRecord(tLeg.routeKey)?.let { r2 ->
                    leg2Route = r2
                    leg2Stops = indexStore.stopsForRoute(r2)
                    leg2Board = leg2Stops.firstOrNull { it.stop.id == tLeg.boardingStopID }
                    leg2Alight = tLeg.alightingStopID?.let { aid -> leg2Stops.firstOrNull { it.stop.id == aid } }
                }
            }
            step = PinnedStep.LEG1_ALIGHT
        } else {
            step = PinnedStep.LEG1_ROUTE
        }
    }

    fun savePinned(includeTransfer: Boolean) {
        val r1 = leg1Route ?: return
        val b1 = leg1Board ?: return
        val tLeg = if (includeTransfer && leg2Route != null && leg2Board != null) {
            val r2 = leg2Route!!
            val b2 = leg2Board!!
            PinnedTransferLeg(
                routeKey = r2.routeKey,
                routeNo = r2.routeNo,
                operators = r2.operators,
                boundKMB = r2.boundKMB,
                boundCTB = r2.boundCTB,
                serviceType = r2.serviceType,
                boardingStopID = b2.stop.id,
                kmbBoardingStopID = b2.kmbStopID,
                ctbBoardingStopID = b2.ctbStopID,
                boardingStopName = b2.stop.nameZh,
                boardingLat = b2.stop.lat,
                boardingLng = b2.stop.lng,
                alightingStopID = leg2Alight?.stop?.id,
                alightingStopName = leg2Alight?.stop?.nameZh ?: r2.destZh,
                alightingLat = leg2Alight?.stop?.lat,
                alightingLng = leg2Alight?.stop?.lng
            )
        } else null

        val saved = PinnedRoute(
            id = editingID ?: UUID.randomUUID().toString(),
            destinationID = selectedDestID,
            routeKey = r1.routeKey,
            routeNo = r1.routeNo,
            operators = r1.operators,
            boundKMB = r1.boundKMB,
            boundCTB = r1.boundCTB,
            serviceType = r1.serviceType,
            boardingStopID = b1.stop.id,
            kmbBoardingStopID = b1.kmbStopID,
            ctbBoardingStopID = b1.ctbStopID,
            boardingStopName = b1.stop.nameZh,
            boardingLat = b1.stop.lat,
            boardingLng = b1.stop.lng,
            boardingStopSeq = b1.seq,
            alightingStopID = leg1Alight?.stop?.id,
            alightingStopName = leg1Alight?.stop?.nameZh ?: r1.destZh,
            alightingStopSeq = leg1Alight?.seq,
            alightingLat = leg1Alight?.stop?.lat,
            alightingLng = leg1Alight?.stop?.lng,
            transferLeg = tLeg,
            alwaysPin = alwaysPin
        )
        viewModel.upsertPinnedRoute(saved)

        // Auto-generate reverse pinned route if requested & alighting stop is selected
        if (createReverseRoute && !includeTransfer && leg1Alight != null) {
            val revRoute = indexStore.findReverseRoute(r1.routeKey, r1.routeNo)
            if (revRoute != null) {
                val revStops = indexStore.stopsForRoute(revRoute)
                val revBoard = revStops.minByOrNull { leg1Alight!!.stop.point.distanceMetersTo(it.stop.point) }
                val revAlight = revBoard?.let { rb ->
                    revStops.filter { it.seq > rb.seq }.minByOrNull { b1.stop.point.distanceMetersTo(it.stop.point) }
                }
                if (revBoard != null) {
                    val revPinned = PinnedRoute(
                        destinationID = null,
                        routeKey = revRoute.routeKey,
                        routeNo = revRoute.routeNo,
                        operators = revRoute.operators,
                        boundKMB = revRoute.boundKMB,
                        boundCTB = revRoute.boundCTB,
                        serviceType = revRoute.serviceType,
                        boardingStopID = revBoard.stop.id,
                        kmbBoardingStopID = revBoard.kmbStopID,
                        ctbBoardingStopID = revBoard.ctbStopID,
                        boardingStopName = revBoard.stop.nameZh,
                        boardingLat = revBoard.stop.lat,
                        boardingLng = revBoard.stop.lng,
                        boardingStopSeq = revBoard.seq,
                        alightingStopID = revAlight?.stop?.id,
                        alightingStopName = revAlight?.stop?.nameZh ?: revRoute.destZh,
                        alightingStopSeq = revAlight?.seq,
                        alightingLat = revAlight?.stop?.lat,
                        alightingLng = revAlight?.stop?.lng,
                        alwaysPin = alwaysPin
                    )
                    viewModel.upsertPinnedRoute(revPinned)
                }
            }
        }
        onDismiss()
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
                modifier = Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 14.dp)
            ) {
                if (step != PinnedStep.LIST && (state.pinnedRoutes.isNotEmpty() || step != PinnedStep.LEG1_ROUTE)) {
                    Box(
                        contentAlignment = Alignment.Center,
                        modifier = Modifier
                            .size(34.dp)
                            .clip(CircleShape)
                            .background(tokens.controlSurface)
                            .border(1.dp, tokens.border, CircleShape)
                            .clickable {
                                step = when (step) {
                                    PinnedStep.LIST -> PinnedStep.LIST
                                    PinnedStep.LEG1_ROUTE -> PinnedStep.LIST
                                    PinnedStep.LEG1_BOARD -> PinnedStep.LEG1_ROUTE
                                    PinnedStep.LEG1_ALIGHT -> PinnedStep.LEG1_BOARD
                                    PinnedStep.LEG2_ROUTE -> PinnedStep.LEG1_ALIGHT
                                    PinnedStep.LEG2_STOPS -> PinnedStep.LEG2_ROUTE
                                }
                            }
                    ) {
                        Icon(Icons.Rounded.ArrowBack, contentDescription = null, tint = tokens.textSecondary, modifier = Modifier.size(16.dp))
                    }
                    Spacer(Modifier.width(10.dp))
                }

                Text(
                    text = when (step) {
                        PinnedStep.LIST -> "常用巴士路線"
                        PinnedStep.LEG1_ROUTE -> if (editingID == null) "新增常用路線" else "編輯常用路線"
                        PinnedStep.LEG1_BOARD -> "選擇第 1 程上車站"
                        PinnedStep.LEG1_ALIGHT -> "下車站 / 轉車站"
                        PinnedStep.LEG2_ROUTE -> "選擇第 2 程轉乘線"
                        PinnedStep.LEG2_STOPS -> "確認轉乘站點"
                    },
                    color = tokens.textPrimary,
                    fontSize = 18.sp,
                    fontWeight = FontWeight.Bold,
                    modifier = Modifier.weight(1f),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )

                if (step == PinnedStep.LIST) {
                    Text(
                        text = "＋ 新增",
                        color = if (tokens.isDark) tokens.textPrimary else tokens.accentSkyDeep,
                        fontSize = 12.sp,
                        fontWeight = FontWeight.SemiBold,
                        modifier = Modifier
                            .clip(CircleShape)
                            .background(tokens.controlSurface)
                            .border(1.dp, tokens.border, CircleShape)
                            .clickable {
                                resetEditor()
                                step = PinnedStep.LEG1_ROUTE
                            }
                            .padding(horizontal = 12.dp, vertical = 7.dp)
                    )
                    Spacer(Modifier.width(8.dp))
                }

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

            when (step) {
                PinnedStep.LIST -> {
                    if (state.pinnedRoutes.isEmpty()) {
                        Column(
                            modifier = Modifier.fillMaxSize().padding(32.dp),
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.Center
                        ) {
                            Text(
                                "尚未加入常用路線\n支援設定直達上下車站，或自訂兩程轉乘路線",
                                color = tokens.textSecondary,
                                fontSize = 14.sp,
                                textAlign = TextAlign.Center
                            )
                            Spacer(Modifier.height(16.dp))
                            KumoPrimaryButton("新增第一條常用線", tokens) {
                                resetEditor()
                                step = PinnedStep.LEG1_ROUTE
                            }
                        }
                    } else {
                        LazyColumn(
                            modifier = Modifier.fillMaxSize(),
                            contentPadding = PaddingValues(horizontal = 20.dp, vertical = 8.dp),
                            verticalArrangement = Arrangement.spacedBy(12.dp)
                        ) {
                            items(state.pinnedRoutes, key = { it.id }) { pinned ->
                                var destMenuOpen by remember { mutableStateOf(false) }
                                Column(
                                    verticalArrangement = Arrangement.spacedBy(10.dp),
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clip(RoundedCornerShape(24.dp))
                                        .background(tokens.cardSurface)
                                        .border(1.dp, tokens.border, RoundedCornerShape(24.dp))
                                        .padding(14.dp)
                                ) {
                                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                        OperatorBadge(pinned.routeNo, pinned.operatorKind, tokens, compact = true)
                                        pinned.transferLeg?.let { leg2 ->
                                            Icon(Icons.Rounded.ArrowForward, null, tint = tokens.textMuted, modifier = Modifier.size(12.dp))
                                            OperatorBadge(leg2.routeNo, leg2.operatorKind, tokens, compact = true)
                                        }
                                        Spacer(Modifier.weight(1f))
                                        Text(
                                            "編輯",
                                            color = if (tokens.isDark) tokens.textPrimary else tokens.accentSkyDeep,
                                            fontSize = 11.sp,
                                            fontWeight = FontWeight.SemiBold,
                                            modifier = Modifier
                                                .clip(CircleShape)
                                                .background(tokens.controlSurface)
                                                .border(1.dp, tokens.border, CircleShape)
                                                .clickable { beginEditing(pinned) }
                                                .padding(horizontal = 9.dp, vertical = 4.dp)
                                        )
                                        Box {
                                            val destName = pinned.destinationID?.let { did ->
                                                state.destinations.firstOrNull { it.id == did }?.name ?: "已刪除"
                                            } ?: "全部"
                                            Text(
                                                destName,
                                                color = tokens.textSecondary,
                                                fontSize = 11.sp,
                                                fontWeight = FontWeight.SemiBold,
                                                modifier = Modifier
                                                    .clip(CircleShape)
                                                    .background(tokens.controlSurface)
                                                    .border(1.dp, tokens.border, CircleShape)
                                                    .clickable { destMenuOpen = true }
                                                    .padding(horizontal = 9.dp, vertical = 4.dp)
                                            )
                                            DropdownMenu(
                                                expanded = destMenuOpen,
                                                onDismissRequest = { destMenuOpen = false },
                                                modifier = Modifier.background(tokens.elevatedSurface)
                                            ) {
                                                DropdownMenuItem(text = { Text("全部目的地", color = tokens.textPrimary) }, onClick = {
                                                    destMenuOpen = false
                                                    viewModel.updatePinnedDestination(pinned, null)
                                                })
                                                state.destinations.forEach { d ->
                                                    DropdownMenuItem(text = { Text(d.name, color = tokens.textPrimary) }, onClick = {
                                                        destMenuOpen = false
                                                        viewModel.updatePinnedDestination(pinned, d.id)
                                                    })
                                                }
                                            }
                                        }
                                        Icon(
                                            Icons.Rounded.DeleteOutline,
                                            contentDescription = "刪除",
                                            tint = tokens.statusMissed,
                                            modifier = Modifier.size(18.dp).clickable { viewModel.deletePinnedRoute(pinned) }
                                        )
                                    }

                                    val line = if (pinned.transferLeg != null) {
                                        "${pinned.boardingStopName} → ${pinned.alightingStopName ?: pinned.transferLeg.boardingStopName}（轉 ${pinned.transferLeg.routeNo}）"
                                    } else {
                                        val a = pinned.alightingStopName?.takeIf { it.isNotBlank() }?.let { " → $it" } ?: ""
                                        "${pinned.boardingStopName}$a"
                                    }
                                    Text(line, color = tokens.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)

                                    Row(verticalAlignment = Alignment.CenterVertically) {
                                        Text("不限距離始終置頂", color = tokens.textSecondary, fontSize = 12.sp)
                                        Spacer(Modifier.weight(1f))
                                        Switch(
                                            checked = pinned.alwaysPin,
                                            onCheckedChange = { viewModel.toggleAlwaysPin(pinned) }
                                        )
                                    }
                                }
                            }
                        }
                    }
                }

                PinnedStep.LEG1_ROUTE -> {
                    LazyColumn(
                        modifier = Modifier.fillMaxSize(),
                        contentPadding = PaddingValues(horizontal = 20.dp, vertical = 8.dp),
                        verticalArrangement = Arrangement.spacedBy(10.dp)
                    ) {
                        item {
                            Text("1. 綁定目的地", color = tokens.textMuted, fontSize = 12.sp, fontWeight = FontWeight.Bold)
                            Spacer(Modifier.height(6.dp))
                            Row(
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                                modifier = Modifier.horizontalScroll(rememberScrollState())
                            ) {
                                DestFilterPill(null, "全部", Icons.Rounded.Public, selectedDestID == null, tokens) { selectedDestID = null }
                                state.destinations.forEach { d ->
                                    DestFilterPill(d.id, d.name, destinationIcon(d.iconKey), selectedDestID == d.id, tokens) { selectedDestID = d.id }
                                }
                            }
                            Spacer(Modifier.height(14.dp))
                            Text("2. 搜尋第 1 程九巴 / 城巴路線號", color = tokens.textMuted, fontSize = 12.sp, fontWeight = FontWeight.Bold)
                            Spacer(Modifier.height(8.dp))
                            SimpleSearchField("輸入路線號（如 60X、968、101）…", routeQuery, tokens) { q ->
                                routeQuery = q
                                routeResults = indexStore.searchRoutes(q, 40)
                            }
                        }
                        items(routeResults, key = { it.routeKey }) { route ->
                            RoutePickRow(route, null, false, tokens) { selectLeg1Route(route) }
                        }
                    }
                }

                PinnedStep.LEG1_BOARD -> {
                    val nearest = nearestId(leg1Stops, userLocation)
                    val filtered = leg1Stops.filter {
                        stopFilter.isBlank() || it.stop.nameZh.contains(stopFilter, true) || it.stop.nameEn.contains(stopFilter, true)
                    }
                    Column(Modifier.fillMaxSize()) {
                        LazyColumn(
                            modifier = Modifier.weight(1f),
                            contentPadding = PaddingValues(horizontal = 20.dp, vertical = 8.dp),
                            verticalArrangement = Arrangement.spacedBy(8.dp)
                        ) {
                            item {
                                Text("3. 選擇第 1 程上車站（自動標註最近站點）", color = tokens.textMuted, fontSize = 12.sp, fontWeight = FontWeight.Bold)
                                Spacer(Modifier.height(8.dp))
                                SimpleSearchField("篩選上車站名…", stopFilter, tokens) { stopFilter = it }
                            }
                            items(filtered, key = { it.id }) { opt ->
                                StopPickRow(
                                    opt = opt,
                                    selected = leg1Board?.id == opt.id,
                                    tag = if (opt.id == nearest) "最近" else null,
                                    dist = distText(userLocation, opt.stop.point, "距此 "),
                                    tokens = tokens
                                ) {
                                    leg1Board = opt
                                    if (leg1Alight != null && leg1Alight!!.seq <= opt.seq) leg1Alight = null
                                }
                            }
                        }
                        Box(Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 14.dp)) {
                            KumoPrimaryButton(
                                text = "下一步：選擇下車站 / 轉車站",
                                tokens = tokens,
                                enabled = leg1Board != null,
                                modifier = Modifier.fillMaxWidth()
                            ) {
                                stopFilter = ""
                                if (leg1Alight == null && leg1Board != null && boundDestPoint != null) {
                                    val ds = leg1Stops.filter { it.seq > leg1Board!!.seq }
                                    val nid = nearestId(ds, boundDestPoint)
                                    leg1Alight = ds.firstOrNull { it.id == nid }
                                }
                                step = PinnedStep.LEG1_ALIGHT
                            }
                        }
                    }
                }

                PinnedStep.LEG1_ALIGHT -> {
                    val bSeq = leg1Board?.seq ?: 0
                    val downstream = leg1Stops.filter { it.seq > bSeq }
                    val nearestDest = nearestId(downstream, boundDestPoint)
                    val filtered = downstream.filter {
                        stopFilter.isBlank() || it.stop.nameZh.contains(stopFilter, true) || it.stop.nameEn.contains(stopFilter, true)
                    }
                    Column(Modifier.fillMaxSize()) {
                        LazyColumn(
                            modifier = Modifier.weight(1f),
                            contentPadding = PaddingValues(horizontal = 20.dp, vertical = 8.dp),
                            verticalArrangement = Arrangement.spacedBy(8.dp)
                        ) {
                            item {
                                Text("4. 選擇第 1 程下車站或轉車站（選填）", color = tokens.textMuted, fontSize = 12.sp, fontWeight = FontWeight.Bold)
                                Spacer(Modifier.height(8.dp))
                                SimpleSearchField("搜尋下車站 / 轉車站名…", stopFilter, tokens) { stopFilter = it }
                            }
                            items(filtered, key = { it.id }) { opt ->
                                StopPickRow(
                                    opt = opt,
                                    selected = leg1Alight?.id == opt.id,
                                    tag = if (opt.id == nearestDest) "近目的地" else null,
                                    dist = distText(boundDestPoint, opt.stop.point, "距目的地 "),
                                    tokens = tokens
                                ) {
                                    leg1Alight = if (leg1Alight?.id == opt.id) null else opt
                                }
                            }
                            item {
                                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                                    Row(
                                        verticalAlignment = Alignment.CenterVertically,
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .clip(RoundedCornerShape(14.dp))
                                            .background(tokens.cardSurface)
                                            .border(1.dp, tokens.border, RoundedCornerShape(14.dp))
                                            .padding(14.dp)
                                    ) {
                                        Column(Modifier.weight(1f)) {
                                            Text("不限距離始終置頂", color = tokens.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                                            Text("開啟後即使距站超過 2km 仍顯示於頂部", color = tokens.textMuted, fontSize = 11.sp)
                                        }
                                        Switch(checked = alwaysPin, onCheckedChange = { alwaysPin = it })
                                    }
                                    if (leg1Alight != null && editingID == null) {
                                        Row(
                                            verticalAlignment = Alignment.CenterVertically,
                                            modifier = Modifier
                                                .fillMaxWidth()
                                                .clip(RoundedCornerShape(14.dp))
                                                .background(tokens.cardSurface)
                                                .border(1.dp, tokens.border, RoundedCornerShape(14.dp))
                                                .padding(14.dp)
                                        ) {
                                            Column(Modifier.weight(1f)) {
                                                Text("同時生成回程常用線", color = tokens.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                                                Text("自動匹配相反方向路線與對應上下車站", color = tokens.textMuted, fontSize = 11.sp)
                                            }
                                            Switch(checked = createReverseRoute, onCheckedChange = { createReverseRoute = it })
                                        }
                                    }
                                }
                            }
                        }
                        Column(
                            verticalArrangement = Arrangement.spacedBy(10.dp),
                            modifier = Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 14.dp)
                        ) {
                            Box(
                                contentAlignment = Alignment.Center,
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clip(RoundedCornerShape(14.dp))
                                    .background(tokens.controlSurface)
                                    .border(1.dp, tokens.borderStrong, RoundedCornerShape(14.dp))
                                    .clickable(enabled = leg1Alight != null) {
                                        loadLeg2Suggestions()
                                        step = PinnedStep.LEG2_ROUTE
                                    }
                                    .padding(vertical = 11.dp)
                            ) {
                                Text(
                                    text = if (leg2Route == null) "＋ 添加轉乘路線（第 2 程）" else "編輯第 2 程轉乘（${leg2Route!!.routeNo}）",
                                    color = (if (tokens.isDark) tokens.textPrimary else tokens.accentSkyDeep).copy(alpha = if (leg1Alight != null) 1f else 0.45f),
                                    fontSize = 14.sp,
                                    fontWeight = FontWeight.SemiBold
                                )
                            }
                            KumoPrimaryButton(
                                text = "完成（存為直達常用線）",
                                tokens = tokens,
                                modifier = Modifier.fillMaxWidth()
                            ) { savePinned(includeTransfer = false) }
                        }
                    }
                }

                PinnedStep.LEG2_ROUTE -> {
                    LazyColumn(
                        modifier = Modifier.fillMaxSize(),
                        contentPadding = PaddingValues(horizontal = 20.dp, vertical = 8.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        item {
                            Text("於「${leg1Alight?.stop?.nameZh ?: ""}」附近 250m 可轉乘路線", color = tokens.textMuted, fontSize = 12.sp, fontWeight = FontWeight.Bold)
                            Spacer(Modifier.height(8.dp))
                            SimpleSearchField("或手動搜尋任何九巴 / 城巴路線號…", leg2Query, tokens) { q ->
                                leg2Query = q
                                leg2SearchResults = if (q.isBlank()) emptyList() else indexStore.searchRoutes(q, 30)
                            }
                        }
                        if (leg2Query.isNotBlank()) {
                            items(leg2SearchResults, key = { it.routeKey }) { route ->
                                RoutePickRow(route, null, false, tokens) { selectLeg2Route(route, null) }
                            }
                        } else {
                            items(leg2Suggestions, key = { it.route.routeKey }) { sug ->
                                val note = if (sug.reachesDestination) "可直達目的地" else String.format(Locale.US, "距轉車站 %.0fm", sug.distanceFromTransferMeters)
                                RoutePickRow(sug.route, note, sug.reachesDestination, tokens) {
                                    selectLeg2Route(sug.route, sug.nearestBoardStop)
                                }
                            }
                        }
                    }
                }

                PinnedStep.LEG2_STOPS -> {
                    val bSeq = leg2Board?.seq ?: 0
                    val downstream = leg2Stops.filter { it.seq > bSeq }
                    val nearestFinal = nearestId(downstream, boundDestPoint)
                    var boardMenuOpen by remember { mutableStateOf(false) }

                    Column(Modifier.fillMaxSize()) {
                        LazyColumn(
                            modifier = Modifier.weight(1f),
                            contentPadding = PaddingValues(horizontal = 20.dp, vertical = 8.dp),
                            verticalArrangement = Arrangement.spacedBy(8.dp)
                        ) {
                            item {
                                Text("第 2 程上車站（已自動預選最近轉車站，可點擊微調）", color = tokens.textMuted, fontSize = 12.sp, fontWeight = FontWeight.Bold)
                                Spacer(Modifier.height(6.dp))
                                Box {
                                    Row(
                                        verticalAlignment = Alignment.CenterVertically,
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .clip(RoundedCornerShape(14.dp))
                                            .background(tokens.cardSurface)
                                            .border(1.dp, tokens.border, RoundedCornerShape(14.dp))
                                            .clickable { boardMenuOpen = true }
                                            .padding(12.dp)
                                    ) {
                                        Text(leg2Board?.stop?.nameZh ?: "選擇上車站", color = tokens.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f))
                                        Icon(Icons.Rounded.UnfoldMore, null, tint = tokens.textMuted, modifier = Modifier.size(16.dp))
                                    }
                                    DropdownMenu(
                                        expanded = boardMenuOpen,
                                        onDismissRequest = { boardMenuOpen = false },
                                        modifier = Modifier.background(tokens.elevatedSurface)
                                    ) {
                                        leg2Stops.forEach { opt ->
                                            DropdownMenuItem(
                                                text = { Text("${opt.seq}. ${opt.stop.nameZh}", color = tokens.textPrimary) },
                                                onClick = {
                                                    boardMenuOpen = false
                                                    leg2Board = opt
                                                    if (leg2Alight != null && leg2Alight!!.seq <= opt.seq) leg2Alight = null
                                                }
                                            )
                                        }
                                    }
                                }
                                Spacer(Modifier.height(12.dp))
                                Text("第 2 程最終下車站（選填，可略過）", color = tokens.textMuted, fontSize = 12.sp, fontWeight = FontWeight.Bold)
                                Spacer(Modifier.height(6.dp))
                                SimpleSearchField("篩選最終下車站名…", leg2StopFilter, tokens) { leg2StopFilter = it }
                            }
                            items(
                                downstream.filter { leg2StopFilter.isBlank() || it.stop.nameZh.contains(leg2StopFilter, true) },
                                key = { it.id }
                            ) { opt ->
                                StopPickRow(
                                    opt = opt,
                                    selected = leg2Alight?.id == opt.id,
                                    tag = if (opt.id == nearestFinal) "近目的地" else null,
                                    dist = distText(boundDestPoint, opt.stop.point, "距目的地 "),
                                    tokens = tokens
                                ) {
                                    leg2Alight = if (leg2Alight?.id == opt.id) null else opt
                                }
                            }
                        }
                        Box(Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 14.dp)) {
                            KumoPrimaryButton(
                                text = "儲存轉乘常用路線",
                                tokens = tokens,
                                enabled = leg2Board != null,
                                modifier = Modifier.fillMaxWidth()
                            ) { savePinned(includeTransfer = true) }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun DestFilterPill(
    id: String?,
    title: String,
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    selected: Boolean,
    tokens: ThemeTokens,
    onClick: () -> Unit
) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(5.dp),
        modifier = Modifier
            .clip(CircleShape)
            .background(if (selected) (if (tokens.isDark) Color(0xFFF2F3F5) else tokens.accentSky) else tokens.controlSurface)
            .clickable(onClick = onClick)
            .padding(horizontal = 12.dp, vertical = 7.dp)
    ) {
        Icon(icon, null, tint = if (selected) tokens.primaryButtonText else tokens.textSecondary, modifier = Modifier.size(13.dp))
        Text(title, color = if (selected) tokens.primaryButtonText else tokens.textSecondary, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
    }
}

@Composable
private fun SimpleSearchField(placeholder: String, text: String, tokens: ThemeTokens, onChange: (String) -> Unit) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .background(tokens.cardSurface)
            .border(1.dp, tokens.border, RoundedCornerShape(12.dp))
            .padding(horizontal = 12.dp, vertical = 10.dp)
    ) {
        Icon(Icons.Rounded.Search, null, tint = tokens.textMuted, modifier = Modifier.size(16.dp))
        Spacer(Modifier.width(8.dp))
        Box(Modifier.weight(1f)) {
            if (text.isEmpty()) Text(placeholder, color = tokens.textMuted, fontSize = 13.sp)
            BasicTextField(
                value = text,
                onValueChange = onChange,
                singleLine = true,
                textStyle = TextStyle(color = tokens.textPrimary, fontSize = 13.sp),
                cursorBrush = SolidColor(tokens.accentSkyDeep),
                modifier = Modifier.fillMaxWidth()
            )
        }
        if (text.isNotEmpty()) {
            Icon(Icons.Rounded.Close, null, tint = tokens.textMuted, modifier = Modifier.size(15.dp).clickable { onChange("") })
        }
    }
}

@Composable
private fun RoutePickRow(
    route: BusRouteRecord,
    note: String?,
    highlight: Boolean,
    tokens: ThemeTokens,
    onClick: () -> Unit
) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(14.dp))
            .background(tokens.cardSurface)
            .border(1.dp, tokens.border, RoundedCornerShape(14.dp))
            .clickable(onClick = onClick)
            .padding(horizontal = 14.dp, vertical = 11.dp)
    ) {
        OperatorBadge(route.routeNo, route.operatorKind, tokens, compact = true, minWidth = 54.dp)
        Column(Modifier.weight(1f)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Text("往 ${route.destZh}", color = tokens.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                if (note != null) {
                    Text(
                        note,
                        color = if (highlight) (if (tokens.isDark) tokens.statusCatchable else tokens.accentSkyDeep) else tokens.textMuted,
                        fontSize = 10.sp,
                        fontWeight = FontWeight.SemiBold,
                        modifier = Modifier
                            .clip(CircleShape)
                            .background(if (highlight) (if (tokens.isDark) tokens.elevatedSurface else tokens.accentSkySoft) else tokens.controlSurface)
                            .padding(horizontal = 6.dp, vertical = 2.dp)
                    )
                }
            }
            Text("由 ${route.origZh} 開出", color = tokens.textMuted, fontSize = 11.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        Icon(Icons.Rounded.ChevronRight, null, tint = tokens.textMuted, modifier = Modifier.size(16.dp))
    }
}

@Composable
private fun StopPickRow(
    opt: RouteStopOption,
    selected: Boolean,
    tag: String?,
    dist: String?,
    tokens: ThemeTokens,
    onClick: () -> Unit
) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(14.dp))
            .background(if (selected) tokens.controlPressed else tokens.cardSurface)
            .border(1.dp, if (selected) tokens.borderStrong else tokens.border, RoundedCornerShape(14.dp))
            .clickable(onClick = onClick)
            .padding(horizontal = 12.dp, vertical = 10.dp)
    ) {
        Text(
            "${opt.seq}",
            color = tokens.textMuted,
            fontSize = 11.sp,
            fontWeight = FontWeight.Bold,
            modifier = Modifier.width(22.dp),
            textAlign = TextAlign.End,
            style = LocalTextStyle.current.copy(fontFeatureSettings = "tnum")
        )
        Column(Modifier.weight(1f)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(opt.stop.nameZh, color = tokens.textPrimary, fontSize = 14.sp, fontWeight = if (selected) FontWeight.Bold else FontWeight.Medium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                if (tag != null) {
                    Text(
                        tag,
                        color = if (tokens.isDark) tokens.textPrimary else tokens.accentSkyDeep,
                        fontSize = 10.sp,
                        fontWeight = FontWeight.Bold,
                        modifier = Modifier
                            .clip(CircleShape)
                            .background(if (tokens.isDark) tokens.elevatedSurface else tokens.accentSkySoft)
                            .padding(horizontal = 6.dp, vertical = 2.dp)
                    )
                }
            }
            if (dist != null) {
                Text(dist, color = tokens.textMuted, fontSize = 11.sp, style = LocalTextStyle.current.copy(fontFeatureSettings = "tnum"))
            }
        }
        Icon(
            imageVector = if (selected) Icons.Rounded.CheckCircle else Icons.Rounded.RadioButtonUnchecked,
            contentDescription = null,
            tint = if (selected) (if (tokens.isDark) Color(0xFFF2F3F5) else tokens.accentSkyDeep) else tokens.borderStrong,
            modifier = Modifier.size(18.dp)
        )
    }
}
