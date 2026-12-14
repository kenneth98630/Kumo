package com.transitapp.kumo.ui

import android.app.Application
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import com.transitapp.kumo.data.RadarEngine
import com.transitapp.kumo.model.*
import com.transitapp.kumo.widget.KumoWidgetUpdater
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch

data class RadarUiState(
    val preferences: UserPreferences = UserPreferences(),
    val destinations: List<SavedDestination> = emptyList(),
    val pinnedRoutes: List<PinnedRoute> = emptyList(),
    val snapshot: RadarSnapshot? = null,
    val diagnostics: DiagnosticsSnapshot = DiagnosticsSnapshot(),
    val hasIndex: Boolean = false,
    val isRefreshing: Boolean = false,
    val isSyncingIndex: Boolean = false,
    val indexError: String? = null
)

class RadarViewModel(application: Application) : AndroidViewModel(application) {
    val engine = RadarEngine(application)
    private val store = engine.prefsStore

    private val _uiState = MutableStateFlow(loadInitialState())
    val uiState: StateFlow<RadarUiState> = _uiState.asStateFlow()

    private fun loadInitialState(): RadarUiState = RadarUiState(
        preferences = store.loadPreferences(),
        destinations = store.loadDestinations(),
        pinnedRoutes = store.loadPinnedRoutes(),
        snapshot = store.loadSnapshot(),
        diagnostics = store.loadDiagnostics(),
        hasIndex = engine.indexStore.hasLocalIndex
    )

    fun activeDestinationResolution(): Pair<SavedDestination?, Boolean> =
        store.resolveActiveDestination()

    fun bootstrapIfNeeded() {
        val freshPrefs = store.loadPreferences()
        val freshDests = store.loadDestinations()
        val freshPinned = store.loadPinnedRoutes()
        _uiState.value = _uiState.value.copy(
            preferences = freshPrefs,
            destinations = freshDests,
            pinnedRoutes = freshPinned,
            hasIndex = engine.indexStore.hasLocalIndex,
            diagnostics = store.loadDiagnostics()
        )
        viewModelScope.launch {
            if (!engine.indexStore.hasLocalIndex && !_uiState.value.isSyncingIndex) {
                syncBusIndex()
            } else {
                refreshRadar()
            }
        }
    }

    fun refreshRadar() {
        if (_uiState.value.isRefreshing) return
        viewModelScope.launch {
            _uiState.value = _uiState.value.copy(isRefreshing = true)
            val snap = engine.refreshSnapshot(isWidget = false)
            _uiState.value = _uiState.value.copy(
                snapshot = snap,
                diagnostics = store.loadDiagnostics(),
                hasIndex = engine.indexStore.hasLocalIndex,
                isRefreshing = false
            )
            KumoWidgetUpdater.updateAll(getApplication())
        }
    }

    fun syncBusIndex() {
        if (_uiState.value.isSyncingIndex) return
        viewModelScope.launch {
            _uiState.value = _uiState.value.copy(isSyncingIndex = true, indexError = null)
            runCatching { engine.indexStore.syncIndexFromRemote() }
                .onSuccess {
                    _uiState.value = _uiState.value.copy(
                        isSyncingIndex = false,
                        hasIndex = true,
                        diagnostics = store.loadDiagnostics()
                    )
                    refreshRadar()
                }
                .onFailure { err ->
                    _uiState.value = _uiState.value.copy(
                        isSyncingIndex = false,
                        indexError = err.localizedMessage ?: "下載失敗",
                        diagnostics = store.loadDiagnostics()
                    )
                }
        }
    }

    fun updateTheme(theme: AppThemePreference) {
        val updated = _uiState.value.preferences.copy(theme = theme)
        savePrefs(updated)
    }

    fun cycleThemeQuickly() {
        val next = when (_uiState.value.preferences.theme) {
            AppThemePreference.SYSTEM -> AppThemePreference.LIGHT
            AppThemePreference.LIGHT -> AppThemePreference.DARK
            AppThemePreference.DARK -> AppThemePreference.SYSTEM
        }
        updateTheme(next)
    }

    fun updatePreferences(transform: (UserPreferences) -> UserPreferences, triggerRefresh: Boolean = false) {
        val updated = transform(_uiState.value.preferences)
        savePrefs(updated)
        if (triggerRefresh) refreshRadar()
    }

    fun selectDestination(dest: SavedDestination) {
        val updated = _uiState.value.preferences.copy(
            activeDestinationID = dest.id,
            autoSwitchByTime = false
        )
        savePrefs(updated)
        refreshRadar()
    }

    fun enableAutoDestination() {
        val updated = _uiState.value.preferences.copy(autoSwitchByTime = true)
        savePrefs(updated)
        refreshRadar()
    }

    fun upsertDestination(dest: SavedDestination) {
        val current = _uiState.value.destinations.toMutableList()
        if (dest.isHome) {
            for (i in current.indices) {
                if (current[i].id != dest.id) current[i] = current[i].copy(isHome = false)
            }
        }
        val idx = current.indexOfFirst { it.id == dest.id }
        if (idx >= 0) current[idx] = dest else current.add(dest)
        store.saveDestinations(current)
        var prefs = _uiState.value.preferences
        if (prefs.activeDestinationID == null) {
            prefs = prefs.copy(activeDestinationID = dest.id)
            store.savePreferences(prefs)
        }
        _uiState.value = _uiState.value.copy(destinations = current, preferences = prefs)
        refreshRadar()
    }

    fun deleteDestination(dest: SavedDestination) {
        val updated = _uiState.value.destinations.filterNot { it.id == dest.id }
        store.saveDestinations(updated)
        var prefs = _uiState.value.preferences
        if (prefs.activeDestinationID == dest.id) {
            prefs = prefs.copy(activeDestinationID = updated.firstOrNull()?.id)
            store.savePreferences(prefs)
        }
        _uiState.value = _uiState.value.copy(destinations = updated, preferences = prefs)
        refreshRadar()
    }

    fun upsertPinnedRoute(route: PinnedRoute) {
        val list = _uiState.value.pinnedRoutes.toMutableList()
        val idx = list.indexOfFirst { it.id == route.id }
        if (idx >= 0) list[idx] = route else list.add(0, route)
        store.savePinnedRoutes(list)
        _uiState.value = _uiState.value.copy(pinnedRoutes = list)
        refreshRadar()
    }

    fun deletePinnedRoute(route: PinnedRoute) {
        val updated = _uiState.value.pinnedRoutes.filterNot { it.id == route.id }
        store.savePinnedRoutes(updated)
        _uiState.value = _uiState.value.copy(pinnedRoutes = updated)
        refreshRadar()
    }

    fun toggleAlwaysPin(route: PinnedRoute) {
        upsertPinnedRoute(route.copy(alwaysPin = !route.alwaysPin))
    }

    fun updatePinnedDestination(route: PinnedRoute, destinationID: String?) {
        upsertPinnedRoute(route.copy(destinationID = destinationID))
    }

    fun addBlockedRoute(raw: String) {
        val cleaned = raw.trim().uppercase()
        if (cleaned.isEmpty() || _uiState.value.preferences.blockedRoutes.contains(cleaned)) return
        updatePreferences(
            { it.copy(blockedRoutes = it.blockedRoutes + cleaned) },
            triggerRefresh = true
        )
    }

    fun removeBlockedRoute(routeNo: String) {
        updatePreferences(
            { it.copy(blockedRoutes = it.blockedRoutes.filterNot { r -> r == routeNo }) },
            triggerRefresh = true
        )
    }

    fun reloadDiagnostics() {
        _uiState.value = _uiState.value.copy(diagnostics = store.loadDiagnostics())
    }

    private fun savePrefs(prefs: UserPreferences) {
        store.savePreferences(prefs)
        _uiState.value = _uiState.value.copy(preferences = prefs, diagnostics = store.loadDiagnostics())
        viewModelScope.launch { KumoWidgetUpdater.updateAll(getApplication()) }
    }
}
