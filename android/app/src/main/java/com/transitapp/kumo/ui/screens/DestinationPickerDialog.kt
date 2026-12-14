package com.transitapp.kumo.ui.screens

import android.location.Geocoder
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.LocationOn
import androidx.compose.material.icons.rounded.Search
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
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.transitapp.kumo.config.AppConstants
import com.transitapp.kumo.model.GeoPoint
import com.transitapp.kumo.model.SavedDestination
import com.transitapp.kumo.ui.components.KumoPrimaryButton
import com.transitapp.kumo.ui.components.destinationIcon
import com.transitapp.kumo.ui.theme.ThemeTokens
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.*
import okhttp3.OkHttpClient
import okhttp3.Request
import org.osmdroid.events.MapListener
import org.osmdroid.events.ScrollEvent
import org.osmdroid.events.ZoomEvent
import org.osmdroid.tileprovider.tilesource.TileSourceFactory
import org.osmdroid.util.GeoPoint as OsmGeoPoint
import org.osmdroid.views.MapView
import java.net.URLEncoder
import java.util.Locale
import java.util.UUID
import java.util.concurrent.TimeUnit

private data class PlaceSearchResult(
    val title: String,
    val subtitle: String,
    val lat: Double,
    val lng: Double
)

@Composable
fun DestinationPickerDialog(
    tokens: ThemeTokens,
    existing: SavedDestination?,
    isFirstDestination: Boolean,
    onDismiss: () -> Unit,
    onSave: (SavedDestination) -> Unit
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()

    val iconPresets = remember {
        listOf(
            Triple("home", "家", true),
            Triple("school", "學校", false),
            Triple("work", "公司", false),
            Triple("pin", "其他", false)
        )
    }

    var name by remember { mutableStateOf(existing?.name ?: if (isFirstDestination) "家" else "學校") }
    var iconKey by remember { mutableStateOf(existing?.iconKey ?: if (isFirstDestination) "home" else "school") }
    var isHome by remember { mutableStateOf(existing?.isHome ?: isFirstDestination) }
    var selectedLat by remember { mutableDoubleStateOf(existing?.coordinate?.latitude ?: 22.3027) }
    var selectedLng by remember { mutableDoubleStateOf(existing?.coordinate?.longitude ?: 114.1772) }
    var addressNote by remember { mutableStateOf(existing?.addressNote ?: "") }

    var searchQuery by remember { mutableStateOf("") }
    var isSearching by remember { mutableStateOf(false) }
    var searchResults by remember { mutableStateOf<List<PlaceSearchResult>>(emptyList()) }
    var mapViewRef by remember { mutableStateOf<MapView?>(null) }

    fun performPlaceSearch() {
        val q = searchQuery.trim()
        if (q.isEmpty()) return
        isSearching = true
        scope.launch {
            val found = searchHKPlaces(context, q)
            searchResults = found
            isSearching = false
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
                .padding(horizontal = 20.dp, vertical = 14.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            // Top bar
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                Text(
                    text = if (existing == null) "標記目的地" else "編輯目的地",
                    color = tokens.textPrimary,
                    fontSize = 18.sp,
                    fontWeight = FontWeight.Bold
                )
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

            // Free HK Place Search (Nominatim + Geocoder fallback)
            Row(
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(12.dp))
                    .background(tokens.cardSurface)
                    .border(1.dp, tokens.border, RoundedCornerShape(12.dp))
                    .padding(horizontal = 14.dp, vertical = 11.dp)
            ) {
                Icon(Icons.Rounded.Search, contentDescription = null, tint = tokens.textMuted, modifier = Modifier.size(18.dp))
                Spacer(Modifier.width(8.dp))
                Box(modifier = Modifier.weight(1f)) {
                    if (searchQuery.isEmpty()) {
                        Text("搜尋香港屋苑、大廈或街道…", color = tokens.textMuted, fontSize = 14.sp)
                    }
                    BasicTextField(
                        value = searchQuery,
                        onValueChange = { searchQuery = it },
                        singleLine = true,
                        textStyle = TextStyle(color = tokens.textPrimary, fontSize = 14.sp),
                        cursorBrush = SolidColor(tokens.accentSkyDeep),
                        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                        keyboardActions = KeyboardActions(onSearch = { performPlaceSearch() }),
                        modifier = Modifier.fillMaxWidth()
                    )
                }
                if (isSearching) {
                    CircularProgressIndicator(modifier = Modifier.size(16.dp), strokeWidth = 2.dp, color = tokens.accentSkyDeep)
                } else if (searchQuery.isNotBlank()) {
                    Text(
                        text = "搜尋",
                        color = if (tokens.isDark) tokens.textPrimary else tokens.accentSkyDeep,
                        fontSize = 13.sp,
                        fontWeight = FontWeight.SemiBold,
                        modifier = Modifier.clickable { performPlaceSearch() }.padding(start = 8.dp)
                    )
                }
            }

            if (searchResults.isNotEmpty()) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(14.dp))
                        .background(tokens.cardSurface)
                        .border(1.dp, tokens.border, RoundedCornerShape(14.dp))
                ) {
                    searchResults.take(5).forEachIndexed { idx, item ->
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable {
                                    selectedLat = item.lat
                                    selectedLng = item.lng
                                    addressNote = item.title
                                    mapViewRef?.controller?.animateTo(OsmGeoPoint(item.lat, item.lng))
                                    mapViewRef?.controller?.setZoom(16.5)
                                    searchResults = emptyList()
                                }
                                .padding(horizontal = 14.dp, vertical = 10.dp)
                        ) {
                            Text(item.title, color = tokens.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            if (item.subtitle.isNotBlank()) {
                                Text(item.subtitle, color = tokens.textSecondary, fontSize = 11.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            }
                        }
                        if (idx < minOf(searchResults.size, 5) - 1) {
                            HorizontalDivider(color = tokens.border)
                        }
                    }
                }
            }

            // Interactive OpenStreetMap (osmdroid) with fixed center crosshair pin
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f)
                    .clip(RoundedCornerShape(24.dp))
                    .border(1.dp, tokens.border, RoundedCornerShape(24.dp))
            ) {
                AndroidView(
                    factory = { ctx ->
                        MapView(ctx).apply {
                            setTileSource(TileSourceFactory.MAPNIK)
                            setMultiTouchControls(true)
                            controller.setZoom(15.5)
                            controller.setCenter(OsmGeoPoint(selectedLat, selectedLng))
                            addMapListener(object : MapListener {
                                override fun onScroll(event: ScrollEvent?): Boolean {
                                    selectedLat = mapCenter.latitude
                                    selectedLng = mapCenter.longitude
                                    return true
                                }

                                override fun onZoom(event: ZoomEvent?): Boolean {
                                    selectedLat = mapCenter.latitude
                                    selectedLng = mapCenter.longitude
                                    return true
                                }
                            })
                            mapViewRef = this
                        }
                    },
                    modifier = Modifier.fillMaxSize()
                )

                // Center Crosshair Pin
                Icon(
                    imageVector = Icons.Rounded.LocationOn,
                    contentDescription = null,
                    tint = if (tokens.isDark) Color(0xFF151619) else tokens.accentSkyDeep,
                    modifier = Modifier
                        .size(40.dp)
                        .align(Alignment.Center)
                        .offset(y = (-18).dp)
                )

                // Coordinate pill
                Box(
                    modifier = Modifier
                        .align(Alignment.BottomCenter)
                        .padding(bottom = 10.dp)
                        .clip(CircleShape)
                        .background(tokens.cardSurface.copy(alpha = 0.92f))
                        .border(1.dp, tokens.border, CircleShape)
                        .padding(horizontal = 12.dp, vertical = 5.dp)
                ) {
                    Text(
                        text = String.format(Locale.US, "拖動地圖微調 · %.5f, %.5f", selectedLat, selectedLng),
                        color = tokens.textPrimary,
                        fontSize = 11.sp,
                        fontWeight = FontWeight.Medium,
                        style = LocalTextStyle.current.copy(fontFeatureSettings = "tnum")
                    )
                }
            }

            // Icon Presets
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                iconPresets.forEach { (key, label, defHome) ->
                    val selected = iconKey == key
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(4.dp),
                        modifier = Modifier
                            .clip(CircleShape)
                            .background(
                                if (selected) {
                                    if (tokens.isDark) Color(0xFFF2F3F5) else tokens.accentSky
                                } else tokens.controlSurface
                            )
                            .clickable {
                                iconKey = key
                                isHome = defHome
                                if (name.isBlank() || iconPresets.any { it.second == name }) {
                                    name = label
                                }
                            }
                            .padding(horizontal = 12.dp, vertical = 7.dp)
                    ) {
                        Icon(
                            destinationIcon(key),
                            contentDescription = null,
                            tint = if (selected) tokens.primaryButtonText else tokens.textSecondary,
                            modifier = Modifier.size(14.dp)
                        )
                        Text(
                            label,
                            color = if (selected) tokens.primaryButtonText else tokens.textSecondary,
                            fontSize = 12.sp,
                            fontWeight = FontWeight.SemiBold
                        )
                    }
                }
            }

            // Name Input
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(12.dp))
                    .background(tokens.cardSurface)
                    .border(1.dp, tokens.border, RoundedCornerShape(12.dp))
                    .padding(horizontal = 14.dp, vertical = 12.dp)
            ) {
                if (name.isEmpty()) {
                    Text("目的地名稱（例如：家、學校、中環公司）", color = tokens.textMuted, fontSize = 14.sp)
                }
                BasicTextField(
                    value = name,
                    onValueChange = { name = it },
                    singleLine = true,
                    textStyle = TextStyle(color = tokens.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.Medium),
                    cursorBrush = SolidColor(tokens.accentSkyDeep),
                    modifier = Modifier.fillMaxWidth()
                )
            }

            KumoPrimaryButton(
                text = "儲存目的地",
                tokens = tokens,
                modifier = Modifier.fillMaxWidth()
            ) {
                val finalName = name.trim().ifEmpty { "家" }
                onSave(
                    SavedDestination(
                        id = existing?.id ?: UUID.randomUUID().toString(),
                        name = finalName,
                        iconKey = iconKey,
                        coordinate = GeoPoint(selectedLat, selectedLng),
                        addressNote = addressNote,
                        isHome = isHome
                    )
                )
            }
        }
    }
}

private suspend fun searchHKPlaces(context: android.content.Context, query: String): List<PlaceSearchResult> =
    withContext(Dispatchers.IO) {
        // 1. Try OpenStreetMap Nominatim restricted to Hong Kong bounding box (free, no API key)
        val nominatimResults = runCatching {
            val encoded = URLEncoder.encode(query, "UTF-8")
            val url = "https://nominatim.openstreetmap.org/search?format=json&limit=5&countrycodes=hk&accept-language=zh-HK,en&q=$encoded"
            val client = OkHttpClient.Builder().connectTimeout(6, TimeUnit.SECONDS).readTimeout(6, TimeUnit.SECONDS).build()
            val req = Request.Builder().url(url).header("User-Agent", AppConstants.USER_AGENT).build()
            client.newCall(req).execute().use { resp ->
                if (!resp.isSuccessful) return@use emptyList()
                val body = resp.body?.string() ?: return@use emptyList()
                val arr = Json { ignoreUnknownKeys = true }.parseToJsonElement(body).jsonArray
                arr.mapNotNull { el ->
                    val o = el as? JsonObject ?: return@mapNotNull null
                    val lat = (o["lat"] as? JsonPrimitive)?.contentOrNull?.toDoubleOrNull() ?: return@mapNotNull null
                    val lon = (o["lon"] as? JsonPrimitive)?.contentOrNull?.toDoubleOrNull() ?: return@mapNotNull null
                    val display = (o["display_name"] as? JsonPrimitive)?.contentOrNull ?: ""
                    val parts = display.split(",").map { it.trim() }
                    PlaceSearchResult(
                        title = parts.firstOrNull().orEmpty().ifBlank { query },
                        subtitle = parts.drop(1).take(3).joinToString(", "),
                        lat = lat,
                        lng = lon
                    )
                }
            }
        }.getOrDefault(emptyList())

        if (nominatimResults.isNotEmpty()) return@withContext nominatimResults

        // 2. Fallback to Android system Geocoder
        runCatching {
            @Suppress("DEPRECATION")
            val addrs = Geocoder(context, Locale.TRADITIONAL_CHINESE)
                .getFromLocationName("$query, Hong Kong", 5) ?: emptyList()
            addrs.map { a ->
                PlaceSearchResult(
                    title = a.featureName ?: query,
                    subtitle = a.getAddressLine(0) ?: "",
                    lat = a.latitude,
                    lng = a.longitude
                )
            }
        }.getOrDefault(emptyList())
    }
