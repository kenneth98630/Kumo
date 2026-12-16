package com.transitapp.kumo.widget

import android.content.Context
import android.content.res.Configuration
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.glance.*
import androidx.glance.action.ActionParameters
import androidx.glance.action.actionStartActivity
import androidx.glance.action.clickable
import androidx.glance.appwidget.*
import androidx.glance.appwidget.action.ActionCallback
import androidx.glance.appwidget.action.actionRunCallback
import androidx.glance.layout.*
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextStyle
import androidx.glance.unit.ColorProvider
import com.transitapp.kumo.MainActivity
import com.transitapp.kumo.data.AppPrefsStore
import com.transitapp.kumo.data.RadarEngine
import com.transitapp.kumo.model.*
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

class KumoWidgetReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget: GlanceAppWidget = KumoGlanceWidget()
}

object KumoWidgetUpdater {
    suspend fun updateAll(context: Context) {
        runCatching { KumoGlanceWidget().updateAll(context) }
    }
}

class RefreshRadarAction : ActionCallback {
    override suspend fun onAction(context: Context, glanceId: GlanceId, parameters: ActionParameters) {
        val engine = RadarEngine(context)
        if (engine.indexStore.hasLocalIndex) {
            engine.refreshSnapshot(isWidget = true)
        }
        KumoGlanceWidget().update(context, glanceId)
    }
}

class CycleDestinationAction : ActionCallback {
    override suspend fun onAction(context: Context, glanceId: GlanceId, parameters: ActionParameters) {
        val engine = RadarEngine(context)
        engine.prefsStore.cycleToNextDestination()
        if (engine.indexStore.hasLocalIndex) {
            engine.refreshSnapshot(isWidget = true)
        }
        KumoGlanceWidget().update(context, glanceId)
    }
}

private data class WidgetColors(
    val bg: Color,
    val controlBg: Color,
    val textPrimary: Color,
    val textSecondary: Color,
    val textMuted: Color,
    val accent: Color,
    val statusWarn: Color,
    val statusRelay: Color,
    val kmbBg: Color,
    val kmbText: Color,
    val ctbBg: Color,
    val ctbText: Color
)

private fun resolveWidgetColors(context: Context, pref: AppThemePreference): WidgetColors {
    val sysDark = (context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) ==
        Configuration.UI_MODE_NIGHT_YES
    val isDark = when (pref) {
        AppThemePreference.DARK -> true
        AppThemePreference.LIGHT -> false
        AppThemePreference.SYSTEM -> sysDark
    }
    return if (isDark) {
        WidgetColors(
            bg = Color(0xFF151619),
            controlBg = Color(0xFF23252C),
            textPrimary = Color(0xFFF2F3F5),
            textSecondary = Color(0xFF9A9EA9),
            textMuted = Color(0xFF6E727D),
            accent = Color(0xFFD8DBE2),
            statusWarn = Color(0xFFFBBF24),
            statusRelay = Color(0xFF4ADE80),
            kmbBg = Color(0x33F06A6E),
            kmbText = Color(0xFFF06A6E),
            ctbBg = Color(0x33EAB938),
            ctbText = Color(0xFFEAB938)
        )
    } else {
        WidgetColors(
            bg = Color(0xFFF4F9FF),
            controlBg = Color(0xFFEAF3FD),
            textPrimary = Color(0xFF3B4B64),
            textSecondary = Color(0xFF5E6F87),
            textMuted = Color(0xFF8A99B2),
            accent = Color(0xFF5BB3F5),
            statusWarn = Color(0xFFD97706),
            statusRelay = Color(0xFF16A34A),
            kmbBg = Color(0xFFFFEBEF),
            kmbText = Color(0xFFD93B4E),
            ctbBg = Color(0xFFFFF5CC),
            ctbText = Color(0xFF9A6B00)
        )
    }
}

class KumoGlanceWidget : GlanceAppWidget() {
    override val sizeMode: SizeMode = SizeMode.Exact

    override suspend fun provideGlance(context: Context, id: GlanceId) {
        val store = AppPrefsStore(context)
        val prefs = store.loadPreferences()
        val snapshot = store.loadSnapshot()
        val colors = resolveWidgetColors(context, prefs.theme)
        val nowMillis = System.currentTimeMillis()

        provideContent {
            val size = LocalSize.current
            val isMedium = size.width >= 220.dp
            if (isMedium) {
                MediumWidgetContent(snapshot = snapshot, colors = colors, nowMillis = nowMillis)
            } else {
                SmallWidgetContent(snapshot = snapshot, colors = colors, nowMillis = nowMillis)
            }
        }
    }
}

@Composable
private fun SmallWidgetContent(snapshot: RadarSnapshot?, colors: WidgetColors, nowMillis: Long) {
    val destLabel = snapshot?.destination?.let { "${it.emoji} ${it.name}" } ?: "🏠 Kumo"
    val top = snapshot?.candidates?.firstOrNull { it.arrivals.isNotEmpty() && !(it.transfer?.secondLegNoETA ?: false) }

    Column(
        modifier = GlanceModifier
            .fillMaxSize()
            .background(colors.bg)
            .cornerRadius(24.dp)
            .clickable(actionStartActivity<MainActivity>())
            .padding(12.dp)
    ) {
        // Top Row: Destination Cycle Pill | Instant Refresh
        Row(
            verticalAlignment = Alignment.CenterVertically,
            modifier = GlanceModifier.fillMaxWidth()
        ) {
            Box(
                modifier = GlanceModifier
                    .background(colors.controlBg)
                    .cornerRadius(12.dp)
                    .clickable(actionRunCallback<CycleDestinationAction>())
                    .padding(horizontal = 8.dp, vertical = 4.dp)
            ) {
                Text(
                    text = "$destLabel ⇅",
                    style = TextStyle(color = ColorProvider(colors.textPrimary), fontSize = 11.sp, fontWeight = FontWeight.Bold),
                    maxLines = 1
                )
            }
            Spacer(GlanceModifier.defaultWeight())
            Box(
                contentAlignment = Alignment.Center,
                modifier = GlanceModifier
                    .size(26.dp)
                    .background(colors.controlBg)
                    .cornerRadius(13.dp)
                    .clickable(actionRunCallback<RefreshRadarAction>())
            ) {
                Text(
                    text = "↻",
                    style = TextStyle(color = ColorProvider(colors.textSecondary), fontSize = 13.sp, fontWeight = FontWeight.Bold)
                )
            }
        }

        Spacer(GlanceModifier.height(6.dp))

        if (top != null) {
            val (missed, catchable) = top.splitArrivals(nowMillis)
            val primary = catchable.firstOrNull()
            val secondary = catchable.drop(1).firstOrNull()
            val missedFirst = missed.firstOrNull()

            Row(verticalAlignment = Alignment.CenterVertically) {
                WidgetRoutePill(top.routeNo, top.operatorKind, colors)
                if (top.transfer != null) {
                    Text(
                        text = " → ${top.transfer.secondRouteNo}",
                        style = TextStyle(color = ColorProvider(colors.textSecondary), fontSize = 11.sp, fontWeight = FontWeight.Bold),
                        maxLines = 1
                    )
                } else if (top.isTransferRelay) {
                    Text(
                        text = " ★續程",
                        style = TextStyle(color = ColorProvider(colors.statusRelay), fontSize = 10.sp, fontWeight = FontWeight.Bold),
                        maxLines = 1
                    )
                } else if (top.isPinned) {
                    Text(
                        text = " ★",
                        style = TextStyle(color = ColorProvider(colors.accent), fontSize = 11.sp, fontWeight = FontWeight.Bold),
                        maxLines = 1
                    )
                }
            }

            Spacer(GlanceModifier.height(4.dp))

            Text(
                text = top.boardingStopName,
                style = TextStyle(color = ColorProvider(colors.textPrimary), fontSize = 12.sp, fontWeight = FontWeight.Medium),
                maxLines = 1
            )
            val farePart = top.formattedFare?.let { " · $it" } ?: ""
            val sub = when {
                missedFirst != null -> "${BusArrival.missedText(missedFirst.minutesFrom(nowMillis), compact = true)} · 步行${top.walkToStopMinutes}分"
                top.isFarPinned -> String.format(Locale.US, "距站 %.1f km%s", top.walkToStopMeters / 1000.0, farePart)
                top.transfer != null -> "轉 ${top.transfer.secondRouteNo}$farePart"
                else -> "步行${top.walkToStopMinutes}分$farePart"
            }
            Text(
                text = sub,
                style = TextStyle(color = ColorProvider(colors.textSecondary), fontSize = 10.sp),
                maxLines = 1
            )

            Spacer(GlanceModifier.defaultWeight())

            Row(
                verticalAlignment = Alignment.Bottom,
                modifier = GlanceModifier.fillMaxWidth()
            ) {
                if (primary != null) {
                    val m = primary.minutesFrom(nowMillis)
                    Text(
                        text = if (m == 0) "即將" else "${m}分",
                        style = TextStyle(
                            color = ColorProvider(if (m <= 2) colors.statusWarn else colors.textPrimary),
                            fontSize = 22.sp,
                            fontWeight = FontWeight.Bold
                        ),
                        maxLines = 1
                    )
                } else {
                    Text(
                        text = "暫無",
                        style = TextStyle(color = ColorProvider(colors.textMuted), fontSize = 15.sp, fontWeight = FontWeight.Bold)
                    )
                }
                Spacer(GlanceModifier.defaultWeight())
                Column(horizontalAlignment = Alignment.End) {
                    if (secondary != null) {
                        Text(
                            text = "下班 ${secondary.minutesFrom(nowMillis)}分",
                            style = TextStyle(color = ColorProvider(colors.textSecondary), fontSize = 10.sp),
                            maxLines = 1
                        )
                    }
                    Text(
                        text = formatTime(snapshot.updatedAtMillis),
                        style = TextStyle(color = ColorProvider(colors.textMuted), fontSize = 9.sp),
                        maxLines = 1
                    )
                }
            }
        } else {
            Spacer(GlanceModifier.defaultWeight())
            Text(
                text = snapshot?.statusMessage ?: "打開 Kumo 標記目的地並下載索引",
                style = TextStyle(color = ColorProvider(colors.textSecondary), fontSize = 11.sp),
                maxLines = 3
            )
            Spacer(GlanceModifier.defaultWeight())
        }
    }
}

@Composable
private fun MediumWidgetContent(snapshot: RadarSnapshot?, colors: WidgetColors, nowMillis: Long) {
    val destLabel = snapshot?.destination?.let { "${it.emoji} ${it.name}" } ?: "🏠 Kumo"
    val candidates = snapshot?.candidates.orEmpty().filter { it.arrivals.isNotEmpty() && !(it.transfer?.secondLegNoETA ?: false) }.take(3)

    Column(
        modifier = GlanceModifier
            .fillMaxSize()
            .background(colors.bg)
            .cornerRadius(24.dp)
            .clickable(actionStartActivity<MainActivity>())
            .padding(14.dp)
    ) {
        // Header: Destination Cycle Pill | Updated Time + Instant Refresh
        Row(
            verticalAlignment = Alignment.CenterVertically,
            modifier = GlanceModifier.fillMaxWidth()
        ) {
            Box(
                modifier = GlanceModifier
                    .background(colors.controlBg)
                    .cornerRadius(12.dp)
                    .clickable(actionRunCallback<CycleDestinationAction>())
                    .padding(horizontal = 10.dp, vertical = 4.dp)
            ) {
                Text(
                    text = "$destLabel ⇅",
                    style = TextStyle(color = ColorProvider(colors.textPrimary), fontSize = 12.sp, fontWeight = FontWeight.Bold),
                    maxLines = 1
                )
            }
            Spacer(GlanceModifier.defaultWeight())
            if (snapshot != null) {
                Text(
                    text = formatTime(snapshot.updatedAtMillis),
                    style = TextStyle(color = ColorProvider(colors.textMuted), fontSize = 10.sp),
                    modifier = GlanceModifier.padding(end = 6.dp)
                )
            }
            Box(
                contentAlignment = Alignment.Center,
                modifier = GlanceModifier
                    .size(26.dp)
                    .background(colors.controlBg)
                    .cornerRadius(13.dp)
                    .clickable(actionRunCallback<RefreshRadarAction>())
            ) {
                Text(
                    text = "↻",
                    style = TextStyle(color = ColorProvider(colors.textSecondary), fontSize = 13.sp, fontWeight = FontWeight.Bold)
                )
            }
        }

        Spacer(GlanceModifier.height(8.dp))

        if (candidates.isEmpty()) {
            Spacer(GlanceModifier.defaultWeight())
            Text(
                text = snapshot?.statusMessage ?: "附近暫無實時班次 · 點右上刷新",
                style = TextStyle(color = ColorProvider(colors.textSecondary), fontSize = 12.sp),
                maxLines = 2
            )
            Spacer(GlanceModifier.defaultWeight())
        } else {
            candidates.forEachIndexed { idx, c ->
                val (missed, catchable) = c.splitArrivals(nowMillis)
                val p1 = catchable.firstOrNull()
                val p2 = catchable.drop(1).firstOrNull()
                val missedFirst = missed.firstOrNull()

                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    modifier = GlanceModifier.fillMaxWidth().padding(vertical = 3.dp)
                ) {
                    // Col 1: Fixed-width route pill
                    Box(modifier = GlanceModifier.width(58.dp)) {
                        WidgetRoutePill(c.routeNo, c.operatorKind, colors)
                    }
                    Spacer(GlanceModifier.width(8.dp))

                    // Col 2: Stop + walk/transfer/relay
                    Column(modifier = GlanceModifier.defaultWeight()) {
                        val titlePrefix = if (c.isPinned) "★ " else ""
                        Text(
                            text = "$titlePrefix${c.boardingStopName}",
                            style = TextStyle(color = ColorProvider(colors.textPrimary), fontSize = 12.sp, fontWeight = FontWeight.Medium),
                            maxLines = 1
                        )
                        val farePart = c.formattedFare?.let { " · $it" } ?: ""
                        val sub = when {
                            c.isTransferRelay -> "轉乘續程 · 步行${c.walkToStopMinutes}分$farePart"
                            missedFirst != null -> {
                                val ml = BusArrival.missedText(missedFirst.minutesFrom(nowMillis))
                                if (c.transfer != null) "$ml · 轉 ${c.transfer.secondRouteNo}" else "$ml · 步行${c.walkToStopMinutes}分"
                            }
                            c.isFarPinned && c.transfer != null -> String.format(Locale.US, "轉 %s · 距站 %.1fkm%s", c.transfer.secondRouteNo, c.walkToStopMeters / 1000.0, farePart)
                            c.isFarPinned -> String.format(Locale.US, "常用 · 距站 %.1fkm%s", c.walkToStopMeters / 1000.0, farePart)
                            c.transfer != null -> "轉 ${c.transfer.secondRouteNo} (${c.transfer.transferStopName})$farePart"
                            else -> "步行 ${c.walkToStopMinutes} 分$farePart"
                        }
                        Text(
                            text = sub,
                            style = TextStyle(
                                color = ColorProvider(if (c.isTransferRelay) colors.statusRelay else colors.textMuted),
                                fontSize = 10.sp
                            ),
                            maxLines = 1
                        )
                    }

                    Spacer(GlanceModifier.width(6.dp))

                    // Col 3: Right-aligned Primary + Secondary ETA
                    val etaText = when {
                        p1 != null && p2 != null -> {
                            val m1 = p1.minutesFrom(nowMillis)
                            val t1 = if (m1 == 0) "即將" else "${m1}分"
                            "$t1 / ${p2.minutesFrom(nowMillis)}分"
                        }
                        p1 != null -> {
                            val m1 = p1.minutesFrom(nowMillis)
                            if (m1 == 0) "即將" else "${m1}分"
                        }
                        else -> "暫無"
                    }
                    val p1Min = p1?.minutesFrom(nowMillis) ?: 99
                    Text(
                        text = etaText,
                        style = TextStyle(
                            color = ColorProvider(if (p1 != null && p1Min <= 2) colors.statusWarn else colors.textPrimary),
                            fontSize = 13.sp,
                            fontWeight = FontWeight.Bold
                        ),
                        maxLines = 1
                    )
                }
            }
        }
    }
}

@Composable
private fun WidgetRoutePill(routeNo: String, kind: RouteOperatorKind, colors: WidgetColors) {
    val bg = when (kind) {
        RouteOperatorKind.KMB -> colors.kmbBg
        RouteOperatorKind.CTB -> colors.ctbBg
        RouteOperatorKind.JOINT -> colors.controlBg
    }
    val fg = when (kind) {
        RouteOperatorKind.KMB -> colors.kmbText
        RouteOperatorKind.CTB -> colors.ctbText
        RouteOperatorKind.JOINT -> colors.textPrimary
    }
    Box(
        contentAlignment = Alignment.Center,
        modifier = GlanceModifier
            .background(bg)
            .cornerRadius(10.dp)
            .padding(horizontal = 8.dp, vertical = 3.dp)
    ) {
        Text(
            text = routeNo,
            style = TextStyle(color = ColorProvider(fg), fontSize = 12.sp, fontWeight = FontWeight.Bold),
            maxLines = 1
        )
    }
}

private fun formatTime(millis: Long): String =
    SimpleDateFormat("HH:mm", Locale.US).format(Date(millis))
