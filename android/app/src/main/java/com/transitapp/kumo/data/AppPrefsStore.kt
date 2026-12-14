package com.transitapp.kumo.data

import android.content.Context
import com.transitapp.kumo.model.*
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.File
import java.util.Calendar

class AppPrefsStore(context: Context) {
    private val appContext = context.applicationContext
    private val dir: File = File(appContext.filesDir, "kumo_store").apply { mkdirs() }

    private val json = Json {
        ignoreUnknownKeys = true
        encodeDefaults = true
    }

    private fun readText(name: String): String? {
        val f = File(dir, name)
        return if (f.exists()) runCatching { f.readText(Charsets.UTF_8) }.getOrNull() else null
    }

    private fun writeTextAtomically(name: String, content: String) {
        val tmp = File(dir, "$name.tmp")
        val target = File(dir, name)
        runCatching {
            tmp.writeText(content, Charsets.UTF_8)
            if (target.exists()) target.delete()
            tmp.renameTo(target)
        }
    }

    fun loadPreferences(): UserPreferences =
        readText("preferences.json")?.let {
            runCatching { json.decodeFromString<UserPreferences>(it) }.getOrNull()
        } ?: UserPreferences()

    fun savePreferences(prefs: UserPreferences) {
        writeTextAtomically("preferences.json", json.encodeToString(prefs))
    }

    fun loadDestinations(): List<SavedDestination> =
        readText("destinations.json")?.let {
            runCatching { json.decodeFromString<List<SavedDestination>>(it) }.getOrNull()
        } ?: emptyList()

    fun saveDestinations(list: List<SavedDestination>) {
        writeTextAtomically("destinations.json", json.encodeToString(list))
    }

    fun loadPinnedRoutes(): List<PinnedRoute> =
        readText("pinned_routes.json")?.let {
            runCatching { json.decodeFromString<List<PinnedRoute>>(it) }.getOrNull()
        } ?: emptyList()

    fun savePinnedRoutes(list: List<PinnedRoute>) {
        writeTextAtomically("pinned_routes.json", json.encodeToString(list))
    }

    fun loadSnapshot(): RadarSnapshot? =
        readText("snapshot.json")?.let {
            runCatching { json.decodeFromString<RadarSnapshot>(it) }.getOrNull()
        }

    fun saveSnapshot(snapshot: RadarSnapshot) {
        writeTextAtomically("snapshot.json", json.encodeToString(snapshot))
    }

    fun loadLastLocation(): GeoPoint? =
        readText("last_location.json")?.let {
            runCatching { json.decodeFromString<GeoPoint>(it) }.getOrNull()
        }

    fun saveLastLocation(point: GeoPoint) {
        writeTextAtomically("last_location.json", json.encodeToString(point))
    }

    fun loadDiagnostics(): DiagnosticsSnapshot {
        val diag = readText("diagnostics.json")?.let {
            runCatching { json.decodeFromString<DiagnosticsSnapshot>(it) }.getOrNull()
        } ?: DiagnosticsSnapshot()
        return diag.copy(savedDestinationCount = loadDestinations().count())
    }

    fun saveDiagnostics(diag: DiagnosticsSnapshot) {
        writeTextAtomically("diagnostics.json", json.encodeToString(diag))
    }

    fun recordAPICall(entry: APICallLogEntry) {
        synchronized(this) {
            val cur = loadDiagnostics()
            val updated = (listOf(entry) + cur.recentAPICalls).take(10)
            saveDiagnostics(cur.copy(recentAPICalls = updated))
        }
    }

    fun recordLocation(point: GeoPoint?, accuracy: Float?, latencyMs: Int, usedCached: Boolean) {
        synchronized(this) {
            val cur = loadDiagnostics()
            saveDiagnostics(
                cur.copy(
                    lastLatitude = point?.latitude ?: cur.lastLatitude,
                    lastLongitude = point?.longitude ?: cur.lastLongitude,
                    lastAccuracyMeters = accuracy,
                    lastLocationLatencyMs = latencyMs,
                    usedCachedFallback = usedCached
                )
            )
        }
    }

    fun recordIndexStats(stopCount: Int, routeCount: Int, version: String) {
        synchronized(this) {
            val cur = loadDiagnostics()
            saveDiagnostics(
                cur.copy(
                    sqliteStopCount = stopCount,
                    sqliteRouteCount = routeCount,
                    indexVersion = version
                )
            )
        }
    }

    fun resolveActiveDestination(nowMillis: Long = System.currentTimeMillis()): Pair<SavedDestination?, Boolean> {
        val list = loadDestinations()
        if (list.isEmpty()) return null to false
        val prefs = loadPreferences()

        if (!prefs.autoSwitchByTime && prefs.activeDestinationID != null) {
            list.firstOrNull { it.id == prefs.activeDestinationID }?.let { return it to false }
        }

        if (prefs.autoSwitchByTime) {
            val cal = Calendar.getInstance().apply { timeInMillis = nowMillis }
            val hour = cal.get(Calendar.HOUR_OF_DAY)
            val wantHome = (hour >= prefs.homeSwitchHour || hour < 6)
            if (wantHome) {
                list.firstOrNull { it.isHome }?.let { return it to true }
            } else {
                list.firstOrNull { !it.isHome }?.let { return it to true }
            }
        }

        if (prefs.activeDestinationID != null) {
            list.firstOrNull { it.id == prefs.activeDestinationID }?.let { return it to false }
        }
        return (list.firstOrNull { it.isHome } ?: list.first()) to prefs.autoSwitchByTime
    }

    fun cycleToNextDestination(): SavedDestination? {
        val list = loadDestinations()
        if (list.isEmpty()) return null
        val prefs = loadPreferences()
        val current = resolveActiveDestination().first
        val next = if (current != null) {
            val idx = list.indexOfFirst { it.id == current.id }
            if (idx >= 0) list[(idx + 1) % list.size] else list[0]
        } else {
            list[0]
        }
        savePreferences(prefs.copy(activeDestinationID = next.id, autoSwitchByTime = false))
        return next
    }
}
