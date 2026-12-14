package com.transitapp.kumo.ui.theme

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import com.transitapp.kumo.model.AppThemePreference

data class ThemeTokens(
    val isDark: Boolean,
    val canvas: Color,
    val recessedSurface: Color,
    val cardSurface: Color,
    val elevatedSurface: Color,
    val controlSurface: Color,
    val controlPressed: Color,
    val border: Color,
    val borderStrong: Color,
    val textPrimary: Color,
    val textSecondary: Color,
    val textMuted: Color,
    val accentSky: Color,
    val accentSkyLight: Color,
    val accentSkyDeep: Color,
    val accentSkySoft: Color,
    val accentSakura: Color,
    val accentSakuraDeep: Color,
    val accentSakuraSoft: Color,
    val primaryButtonText: Color,
    val primaryButtonBorder: Color,
    val statusCatchable: Color,
    val statusWarning: Color,
    val statusMissed: Color,
    val kmbText: Color,
    val kmbBg: Color,
    val kmbBorder: Color,
    val kmbStripe: Color,
    val ctbText: Color,
    val ctbBg: Color,
    val ctbBorder: Color,
    val ctbStripe: Color
) {
    companion object {
        val SkyCloudPastel = ThemeTokens(
            isDark = false,
            canvas = Color(0xFFFAFCFF),
            recessedSurface = Color(0xFFF2F7FD),
            cardSurface = Color(0xFFFFFFFF),
            elevatedSurface = Color(0xFFFFFFFF),
            controlSurface = Color(0xFFF2F7FD),
            controlPressed = Color(0xFFE0F2FE),
            border = Color(0xFFE6F0FA),
            borderStrong = Color(0xFFC6E0FA),
            textPrimary = Color(0xFF3B4B64),
            textSecondary = Color(0xFF5E6F87),
            textMuted = Color(0xFF8A99B2),
            accentSky = Color(0xFF7CC6FE),
            accentSkyLight = Color(0xFFA6DAFF),
            accentSkyDeep = Color(0xFF5BB3F5),
            accentSkySoft = Color(0xFFE0F2FE),
            accentSakura = Color(0xFFFFAEC9),
            accentSakuraDeep = Color(0xFFE56A95),
            accentSakuraSoft = Color(0xFFFFEBF2),
            primaryButtonText = Color(0xFF2B425E),
            primaryButtonBorder = Color(0xFF5BB3F5),
            statusCatchable = Color(0xFF16A34A),
            statusWarning = Color(0xFFD97706),
            statusMissed = Color(0xFFD93B4E),
            kmbText = Color(0xFFD93B4E),
            kmbBg = Color(0xFFFFEBEF),
            kmbBorder = Color(0xFFFBCFD6),
            kmbStripe = Color(0xFFE5485B),
            ctbText = Color(0xFF9A6B00),
            ctbBg = Color(0xFFFFF5CC),
            ctbBorder = Color(0xFFF7E18B),
            ctbStripe = Color(0xFFF2BE22)
        )

        val PureNeutralGraphite = ThemeTokens(
            isDark = true,
            canvas = Color(0xFF151619),
            recessedSurface = Color(0xFF18191E),
            cardSurface = Color(0xFF1E2025),
            elevatedSurface = Color(0xFF25272E),
            controlSurface = Color(0xFF23252C),
            controlPressed = Color(0xFF2C2F38),
            border = Color.White.copy(alpha = 0.07f),
            borderStrong = Color.White.copy(alpha = 0.14f),
            textPrimary = Color(0xFFF2F3F5),
            textSecondary = Color(0xFF9A9EA9),
            textMuted = Color(0xFF6E727D),
            accentSky = Color(0xFFD8DBE2),
            accentSkyLight = Color(0xFFF2F3F5),
            accentSkyDeep = Color(0xFF9A9EA9),
            accentSkySoft = Color(0xFF25272E),
            accentSakura = Color(0xFF9A9EA9),
            accentSakuraDeep = Color(0xFFD8DBE2),
            accentSakuraSoft = Color(0xFF23252C),
            primaryButtonText = Color(0xFF151619),
            primaryButtonBorder = Color.White.copy(alpha = 0.16f),
            statusCatchable = Color(0xFF4ADE80),
            statusWarning = Color(0xFFFBBF24),
            statusMissed = Color(0xFFF06A6E),
            kmbText = Color(0xFFF06A6E),
            kmbBg = Color(0x29F06A6E),
            kmbBorder = Color(0x47F06A6E),
            kmbStripe = Color(0xFFF06A6E),
            ctbText = Color(0xFFEAB938),
            ctbBg = Color(0x29EAB938),
            ctbBorder = Color(0x47EAB938),
            ctbStripe = Color(0xFFEAB938)
        )

        @Composable
        fun resolve(preference: AppThemePreference): ThemeTokens {
            val sysDark = isSystemInDarkTheme()
            return when (preference) {
                AppThemePreference.LIGHT -> SkyCloudPastel
                AppThemePreference.DARK -> PureNeutralGraphite
                AppThemePreference.SYSTEM -> if (sysDark) PureNeutralGraphite else SkyCloudPastel
            }
        }
    }
}

@Composable
fun KumoCanvasBackground(tokens: ThemeTokens, modifier: Modifier = Modifier) {
    Box(modifier = modifier.fillMaxSize().background(tokens.canvas)) {
        if (!tokens.isDark) {
            Canvas(modifier = Modifier.fillMaxSize()) {
                // Top-left sky blue radial glow
                drawCircle(
                    brush = Brush.radialGradient(
                        colors = listOf(Color(0xEBE0F2FE), Color(0x00E0F2FE)),
                        center = Offset(0f, 0f),
                        radius = size.maxDimension * 0.65f
                    ),
                    radius = size.maxDimension * 0.65f,
                    center = Offset(0f, 0f)
                )
                // Bottom-right sakura pink radial glow
                drawCircle(
                    brush = Brush.radialGradient(
                        colors = listOf(Color(0xEBFFEBF2), Color(0x00FFEBF2)),
                        center = Offset(size.width, size.height),
                        radius = size.maxDimension * 0.65f
                    ),
                    radius = size.maxDimension * 0.65f,
                    center = Offset(size.width, size.height)
                )
                // Subtle 28dp staggered dual-tone dot matrix
                val spacing = 28.dp.toPx()
                val skyDot = Color(0x297CC6FE)
                val sakuraDot = Color(0x24FFAEC9)
                val r1 = 1.2.dp.toPx()
                val r2 = 1.1.dp.toPx()
                var y = 0f
                while (y < size.height + spacing) {
                    var x = 0f
                    while (x < size.width + spacing) {
                        drawCircle(skyDot, radius = r1, center = Offset(x, y))
                        drawCircle(sakuraDot, radius = r2, center = Offset(x + spacing / 2f, y + spacing / 2f))
                        x += spacing
                    }
                    y += spacing
                }
            }
        }
    }
}
