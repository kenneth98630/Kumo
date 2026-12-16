package com.transitapp.kumo.ui.components

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.transitapp.kumo.model.*
import com.transitapp.kumo.ui.theme.ThemeTokens
import java.util.Locale

fun destinationIcon(key: String): ImageVector = when (key) {
    "home" -> Icons.Rounded.Home
    "school" -> Icons.Rounded.School
    "work" -> Icons.Rounded.Work
    else -> Icons.Rounded.LocationOn
}

@Composable
fun OperatorBadge(
    routeNo: String,
    operatorKind: RouteOperatorKind,
    tokens: ThemeTokens,
    compact: Boolean = false,
    minWidth: Dp = Dp.Unspecified
) {
    val textColor = when (operatorKind) {
        RouteOperatorKind.KMB -> tokens.kmbText
        RouteOperatorKind.CTB -> tokens.ctbText
        RouteOperatorKind.JOINT -> tokens.textPrimary
    }
    val bgColor = when (operatorKind) {
        RouteOperatorKind.KMB -> tokens.kmbBg
        RouteOperatorKind.CTB -> tokens.ctbBg
        RouteOperatorKind.JOINT -> tokens.controlSurface
    }
    val borderColor = when (operatorKind) {
        RouteOperatorKind.KMB -> tokens.kmbBorder
        RouteOperatorKind.CTB -> tokens.ctbBorder
        RouteOperatorKind.JOINT -> tokens.borderStrong
    }

    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.Center,
        modifier = Modifier
            .then(if (minWidth != Dp.Unspecified) Modifier.defaultMinSize(minWidth = minWidth) else Modifier)
            .clip(CircleShape)
            .background(bgColor)
            .border(1.dp, borderColor, CircleShape)
            .padding(horizontal = if (compact) 8.dp else 10.dp, vertical = if (compact) 3.dp else 4.dp)
    ) {
        if (operatorKind == RouteOperatorKind.JOINT) {
            Column(
                modifier = Modifier
                    .width(3.dp)
                    .height(if (compact) 12.dp else 15.dp)
                    .clip(CircleShape)
            ) {
                Box(Modifier.weight(1f).fillMaxWidth().background(tokens.kmbStripe))
                Box(Modifier.weight(1f).fillMaxWidth().background(tokens.ctbStripe))
            }
            Spacer(Modifier.width(5.dp))
        }
        Text(
            text = routeNo,
            color = textColor,
            fontSize = if (compact) 12.sp else 14.sp,
            fontWeight = FontWeight.Bold,
            maxLines = 1,
            softWrap = false,
            style = LocalTextStyle.current.copy(fontFeatureSettings = "tnum")
        )
    }
}

@Composable
fun MiniOperatorTag(op: BusOperator, tokens: ThemeTokens) {
    val fg = if (op == BusOperator.KMB) tokens.kmbText else tokens.ctbText
    val bg = if (op == BusOperator.KMB) tokens.kmbBg else tokens.ctbBg
    Box(
        modifier = Modifier
            .clip(CircleShape)
            .background(bg)
            .padding(horizontal = 4.dp, vertical = 1.dp)
    ) {
        Text(
            text = op.shortBadge,
            color = fg,
            fontSize = 10.sp,
            fontWeight = FontWeight.Bold,
            maxLines = 1
        )
    }
}

@Composable
fun KumoPrimaryButton(
    text: String,
    tokens: ThemeTokens,
    enabled: Boolean = true,
    busy: Boolean = false,
    modifier: Modifier = Modifier,
    onClick: () -> Unit
) {
    val shape = RoundedCornerShape(14.dp)
    val bgModifier = if (tokens.isDark) {
        Modifier.background(Color(0xFFF2F3F5), shape)
    } else {
        Modifier
            .background(
                Brush.verticalGradient(listOf(tokens.accentSkyLight, tokens.accentSky)),
                shape
            )
            .border(1.5.dp, tokens.primaryButtonBorder, shape)
    }

    Box(
        contentAlignment = Alignment.Center,
        modifier = modifier
            .clip(shape)
            .then(bgModifier)
            .clickable(enabled = enabled && !busy, onClick = onClick)
            .padding(horizontal = 18.dp, vertical = 12.dp)
    ) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.Center) {
            if (busy) {
                CircularProgressIndicator(
                    modifier = Modifier.size(16.dp),
                    strokeWidth = 2.dp,
                    color = tokens.primaryButtonText
                )
                Spacer(Modifier.width(8.dp))
            }
            Text(
                text = text,
                color = tokens.primaryButtonText.copy(alpha = if (enabled) 1f else 0.5f),
                fontSize = 14.sp,
                fontWeight = FontWeight.SemiBold,
                maxLines = 1
            )
        }
    }
}

@Composable
fun FloatingPillHeader(
    tokens: ThemeTokens,
    destinations: List<SavedDestination>,
    activeDestination: SavedDestination?,
    isAutoSelected: Boolean,
    isRefreshing: Boolean,
    themePreference: AppThemePreference,
    onSelectDestination: (SavedDestination) -> Unit,
    onEnableAuto: () -> Unit,
    onAddDestination: () -> Unit,
    onRefresh: () -> Unit,
    onToggleTheme: () -> Unit,
    onOpenSettings: () -> Unit
) {
    var menuExpanded by remember { mutableStateOf(false) }
    var spinCount by remember { mutableIntStateOf(0) }
    val rotation by animateFloatAsState(
        targetValue = spinCount * 360f,
        animationSpec = tween(550),
        label = "refreshSpin"
    )

    Row(
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier
            .fillMaxWidth()
            .statusBarsPadding()
            .padding(horizontal = 18.dp, vertical = 10.dp)
    ) {
        // Left: Destination Floating Pill
        Box {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier
                    .clip(CircleShape)
                    .background(tokens.cardSurface)
                    .border(1.dp, tokens.border, CircleShape)
                    .clickable { menuExpanded = true }
                    .padding(horizontal = 14.dp, vertical = 9.dp)
            ) {
                Icon(
                    imageVector = destinationIcon(activeDestination?.iconKey ?: "home"),
                    contentDescription = null,
                    tint = if (tokens.isDark) tokens.textPrimary else tokens.accentSkyDeep,
                    modifier = Modifier.size(16.dp)
                )
                Spacer(Modifier.width(7.dp))
                Text(
                    text = when {
                        activeDestination == null -> "設定目的地"
                        isAutoSelected -> "${activeDestination.name} · 自動"
                        else -> activeDestination.name
                    },
                    color = tokens.textPrimary,
                    fontSize = 14.sp,
                    fontWeight = FontWeight.SemiBold,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
                Spacer(Modifier.width(4.dp))
                Icon(
                    imageVector = Icons.Rounded.KeyboardArrowDown,
                    contentDescription = null,
                    tint = tokens.textMuted,
                    modifier = Modifier.size(16.dp)
                )
            }

            DropdownMenu(
                expanded = menuExpanded,
                onDismissRequest = { menuExpanded = false },
                modifier = Modifier.background(tokens.elevatedSurface)
            ) {
                if (destinations.isNotEmpty()) {
                    DropdownMenuItem(
                        text = {
                            Text(
                                if (isAutoSelected) "✓ 依時段自動切換" else "依時段自動切換",
                                color = tokens.textPrimary,
                                fontSize = 14.sp
                            )
                        },
                        onClick = {
                            menuExpanded = false
                            onEnableAuto()
                        }
                    )
                    HorizontalDivider(color = tokens.border)
                    destinations.forEach { dest ->
                        val isSelected = !isAutoSelected && activeDestination?.id == dest.id
                        DropdownMenuItem(
                            text = {
                                Text(
                                    "${dest.emoji} ${dest.name}${if (isSelected) "  ✓" else ""}",
                                    color = tokens.textPrimary,
                                    fontSize = 14.sp
                                )
                            },
                            onClick = {
                                menuExpanded = false
                                onSelectDestination(dest)
                            }
                        )
                    }
                    HorizontalDivider(color = tokens.border)
                }
                DropdownMenuItem(
                    text = {
                        Text(
                            "＋ 新增 / 標記目的地",
                            color = if (tokens.isDark) tokens.textPrimary else tokens.accentSkyDeep,
                            fontWeight = FontWeight.SemiBold,
                            fontSize = 14.sp
                        )
                    },
                    onClick = {
                        menuExpanded = false
                        onAddDestination()
                    }
                )
            }
        }

        Spacer(Modifier.weight(1f))

        // Right: Independent Circular Orbs
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            OrbIconButton(
                icon = Icons.Rounded.Refresh,
                tokens = tokens,
                iconModifier = Modifier.rotate(rotation),
                enabled = !isRefreshing
            ) {
                spinCount++
                onRefresh()
            }
            OrbIconButton(
                icon = when (themePreference) {
                    AppThemePreference.SYSTEM -> Icons.Rounded.Contrast
                    AppThemePreference.LIGHT -> Icons.Rounded.LightMode
                    AppThemePreference.DARK -> Icons.Rounded.DarkMode
                },
                tokens = tokens
            ) { onToggleTheme() }
            OrbIconButton(
                icon = Icons.Rounded.Tune,
                tokens = tokens
            ) { onOpenSettings() }
        }
    }
}

@Composable
private fun OrbIconButton(
    icon: ImageVector,
    tokens: ThemeTokens,
    iconModifier: Modifier = Modifier,
    enabled: Boolean = true,
    onClick: () -> Unit
) {
    Box(
        contentAlignment = Alignment.Center,
        modifier = Modifier
            .size(38.dp)
            .clip(CircleShape)
            .background(tokens.cardSurface)
            .border(1.dp, tokens.border, CircleShape)
            .clickable(enabled = enabled, onClick = onClick)
    ) {
        Icon(
            imageVector = icon,
            contentDescription = null,
            tint = tokens.textPrimary,
            modifier = iconModifier.size(18.dp)
        )
    }
}

@Composable
fun RouteCard(
    candidate: RadarCandidate,
    tokens: ThemeTokens,
    nowMillis: Long,
    isHero: Boolean
) {
    val (missed, catchable) = candidate.splitArrivals(nowMillis)
    val primary = catchable.firstOrNull()
    val secondary = catchable.drop(1).take(2)
    val missedFirst = missed.firstOrNull()
    val totalMins = kotlin.math.round(candidate.estimatedTotalMinutes(nowMillis)).toInt()

    val cardShape = RoundedCornerShape(24.dp)

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .alpha(if (candidate.arrivals.isEmpty()) 0.72f else 1f)
            .clip(cardShape)
            .background(tokens.cardSurface)
            .border(1.dp, if (isHero) tokens.borderStrong else tokens.border, cardShape)
            .padding(horizontal = 18.dp, vertical = if (isHero) 18.dp else 14.dp),
        verticalArrangement = Arrangement.spacedBy(if (isHero) 10.dp else 7.dp)
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            modifier = Modifier.fillMaxWidth()
        ) {
            // Left: Route Badges + Stop Name + Walk / Stats
            Column(
                modifier = Modifier.weight(1f).padding(end = 10.dp),
                verticalArrangement = Arrangement.spacedBy(5.dp)
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp)
                ) {
                    OperatorBadge(
                        routeNo = candidate.routeNo,
                        operatorKind = candidate.operatorKind,
                        tokens = tokens,
                        compact = !isHero
                    )
                    candidate.transfer?.let { t ->
                        Icon(
                            Icons.Rounded.ArrowForward,
                            contentDescription = null,
                            tint = tokens.textMuted,
                            modifier = Modifier.size(12.dp)
                        )
                        OperatorBadge(
                            routeNo = t.secondRouteNo,
                            operatorKind = t.secondOperatorKind,
                            tokens = tokens,
                            compact = true
                        )
                    }
                    when {
                        candidate.isTransferRelay -> SmallStatusPill(
                            text = "★ 轉乘續程",
                            fg = if (tokens.isDark) tokens.statusCatchable else tokens.accentSkyDeep,
                            bg = if (tokens.isDark) tokens.elevatedSurface else tokens.accentSkySoft
                        )
                        candidate.isPinned -> SmallStatusPill(
                            text = "★ 常用",
                            fg = if (tokens.isDark) tokens.textPrimary else tokens.accentSkyDeep,
                            bg = if (tokens.isDark) tokens.elevatedSurface else tokens.accentSkySoft
                        )
                        isHero && candidate.transfer == null -> SmallStatusPill(
                            text = "最快方案",
                            fg = if (tokens.isDark) tokens.textSecondary else tokens.accentSakuraDeep,
                            bg = if (tokens.isDark) tokens.controlSurface else tokens.accentSakuraSoft
                        )
                    }
                    if (candidate.isSpecialService) {
                        SmallStatusPill(
                            text = "特別班",
                            fg = tokens.statusWarning,
                            bg = if (tokens.isDark) tokens.elevatedSurface else tokens.recessedSurface
                        )
                    }
                    candidate.formattedFare?.let { fare ->
                        SmallStatusPill(
                            text = fare,
                            fg = tokens.textSecondary,
                            bg = tokens.controlSurface
                        )
                    }
                }

                val headline = if (candidate.isPinned && candidate.transfer == null &&
                    candidate.alightingStopName.isNotBlank() &&
                    candidate.alightingStopName != candidate.boardingStopName
                ) {
                    "${candidate.boardingStopName} → ${candidate.alightingStopName}"
                } else {
                    candidate.boardingStopName
                }

                Text(
                    text = headline,
                    color = tokens.textPrimary,
                    fontSize = if (isHero) 16.sp else 14.sp,
                    fontWeight = FontWeight.SemiBold,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )

                val subline = when {
                    candidate.isFarPinned -> {
                        val km = String.format(Locale.US, "距站 %.1f km", candidate.walkToStopMeters / 1000.0)
                        if (candidate.alightingStopName.isNotBlank()) "$km · 往 ${candidate.alightingStopName}" else km
                    }
                    candidate.isPinned -> {
                        val w = "步行 ${candidate.walkToStopMinutes} 分"
                        if (candidate.alightingStopName.isNotBlank()) "$w · 往 ${candidate.alightingStopName}" else w
                    }
                    else -> {
                        val base = "步行 ${candidate.walkToStopMinutes} 分 · ${candidate.stopsBetween} 站"
                        if (primary != null) "$base · 約 $totalMins 分到" else base
                    }
                }
                Text(
                    text = subline,
                    color = tokens.textSecondary,
                    fontSize = 12.sp,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    style = LocalTextStyle.current.copy(fontFeatureSettings = "tnum")
                )

                if (missedFirst != null) {
                    Text(
                        text = BusArrival.missedText(missedFirst.minutesFrom(nowMillis)),
                        color = tokens.textMuted,
                        fontSize = 11.sp,
                        textDecoration = TextDecoration.LineThrough,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        style = LocalTextStyle.current.copy(fontFeatureSettings = "tnum")
                    )
                }
            }

            // Right: Primary Catchable ETA + Next 2 ETAs (Protected width)
            Column(horizontalAlignment = Alignment.End) {
                if (primary != null) {
                    val mins = primary.minutesFrom(nowMillis)
                    Row(verticalAlignment = Alignment.Bottom, horizontalArrangement = Arrangement.spacedBy(3.dp)) {
                        if (candidate.operatorKind == RouteOperatorKind.JOINT) {
                            Box(Modifier.padding(bottom = 4.dp)) {
                                MiniOperatorTag(primary.busOperator, tokens)
                            }
                        }
                        Text(
                            text = if (mins == 0) "即將" else "$mins",
                            color = if (mins <= 2) tokens.statusWarning else tokens.textPrimary,
                            fontSize = if (isHero) 30.sp else 23.sp,
                            fontWeight = FontWeight.Bold,
                            maxLines = 1,
                            style = LocalTextStyle.current.copy(fontFeatureSettings = "tnum")
                        )
                        if (mins > 0) {
                            Text(
                                text = "分",
                                color = tokens.textSecondary,
                                fontSize = if (isHero) 13.sp else 11.sp,
                                fontWeight = FontWeight.SemiBold,
                                modifier = Modifier.padding(bottom = 3.dp)
                            )
                        }
                    }

                    if (secondary.isNotEmpty()) {
                        Row(horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.CenterVertically) {
                            secondary.forEachIndexed { idx, arr ->
                                if (idx > 0) Text("/", color = tokens.textMuted, fontSize = 11.sp)
                                if (candidate.operatorKind == RouteOperatorKind.JOINT) {
                                    Text(
                                        text = arr.busOperator.shortBadge,
                                        color = if (arr.busOperator == BusOperator.KMB) tokens.kmbText else tokens.ctbText,
                                        fontSize = 10.sp,
                                        fontWeight = FontWeight.Bold
                                    )
                                }
                                Text(
                                    text = "${arr.minutesFrom(nowMillis)}分",
                                    color = tokens.textSecondary,
                                    fontSize = 12.sp,
                                    fontWeight = FontWeight.Medium,
                                    style = LocalTextStyle.current.copy(fontFeatureSettings = "tnum")
                                )
                            }
                        }
                    }
                } else {
                    Text(
                        text = "暫無班次",
                        color = tokens.textMuted,
                        fontSize = 13.sp,
                        fontWeight = FontWeight.SemiBold
                    )
                }
            }
        }

        // Transfer footer or Hero alighting stop
        val transfer = candidate.transfer
        if (transfer != null) {
            val leg2Text = when {
                transfer.secondLegNoETA -> "轉 ${transfer.secondRouteNo}（${transfer.transferStopName}）· 第 2 程暫無班次"
                transfer.secondArrivals.isNotEmpty() -> {
                    val minsStr = transfer.secondArrivals.take(2).joinToString(" / ") {
                        val m = it.minutesFrom(nowMillis)
                        if (m == 0) "即將" else "${m}分"
                    }
                    "轉 ${transfer.secondRouteNo}（${transfer.transferStopName}）· 即時 $minsStr"
                }
                else -> "於 ${transfer.transferStopName} 轉乘 ${transfer.secondRouteNo} → ${candidate.alightingStopName}"
            }
            Text(
                text = "↳ $leg2Text",
                color = tokens.textSecondary,
                fontSize = 11.sp,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                style = LocalTextStyle.current.copy(fontFeatureSettings = "tnum")
            )
        } else if (isHero && !candidate.isPinned && candidate.alightingStopName.isNotBlank()) {
            Text(
                text = "↳ 下車：${candidate.alightingStopName}（再步行 ${candidate.walkFromStopMinutes} 分）",
                color = tokens.textMuted,
                fontSize = 11.sp,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                style = LocalTextStyle.current.copy(fontFeatureSettings = "tnum")
            )
        }
    }
}

@Composable
private fun SmallStatusPill(text: String, fg: Color, bg: Color) {
    Box(
        modifier = Modifier
            .clip(CircleShape)
            .background(bg)
            .padding(horizontal = 7.dp, vertical = 2.dp)
    ) {
        Text(
            text = text,
            color = fg,
            fontSize = 10.sp,
            fontWeight = FontWeight.SemiBold,
            maxLines = 1
        )
    }
}
