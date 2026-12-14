package com.transitapp.kumo.data

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Build
import android.os.Bundle
import android.os.Looper
import androidx.core.content.ContextCompat
import com.transitapp.kumo.model.GeoPoint
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import kotlin.coroutines.resume

data class LocationFetchResult(
    val point: GeoPoint?,
    val accuracyMeters: Float?,
    val usedCachedFallback: Boolean,
    val latencyMs: Int
)

/**
 * Pure native Android LocationManager (GPS + Network dual-channel, zero GMS dependency).
 * Works reliably on both HK global devices and Mainland China Android phones without Google Play Services.
 */
class LocationProvider(
    context: Context,
    private val prefsStore: AppPrefsStore
) {
    private val appContext = context.applicationContext
    private val locationManager = appContext.getSystemService(Context.LOCATION_SERVICE) as LocationManager

    fun hasLocationPermission(): Boolean {
        val fine = ContextCompat.checkSelfPermission(appContext, Manifest.permission.ACCESS_FINE_LOCATION) ==
            PackageManager.PERMISSION_GRANTED
        val coarse = ContextCompat.checkSelfPermission(appContext, Manifest.permission.ACCESS_COARSE_LOCATION) ==
            PackageManager.PERMISSION_GRANTED
        return fine || coarse
    }

    @SuppressLint("MissingPermission")
    suspend fun fetchCurrentLocation(timeoutMillis: Long = 3500L): LocationFetchResult {
        val start = System.currentTimeMillis()
        if (!hasLocationPermission()) {
            val cached = prefsStore.loadLastLocation()
            val latency = (System.currentTimeMillis() - start).toInt()
            prefsStore.recordLocation(cached, null, latency, cached != nilBool())
            return LocationFetchResult(cached, null, cached != null, latency)
        }

        // 1. Check fresh lastKnownLocation across GPS & Network (< 30s old, accuracy <= 150m)
        val bestLast = getBestLastKnown()
        if (bestLast != null &&
            (System.currentTimeMillis() - bestLast.time) < 30_000L &&
            bestLast.accuracy in 0f..150f
        ) {
            val pt = GeoPoint(bestLast.latitude, bestLast.longitude)
            prefsStore.saveLastLocation(pt)
            val latency = (System.currentTimeMillis() - start).toInt()
            prefsStore.recordLocation(pt, bestLast.accuracy, latency, false)
            return LocationFetchResult(pt, bestLast.accuracy, false, latency)
        }

        // 2. Request live fix with strict timeout
        val live: Location? = withTimeoutOrNull(timeoutMillis) {
            requestSingleFix()
        }

        val latency = (System.currentTimeMillis() - start).toInt()
        val chosen = live ?: bestLast
        return if (chosen != null) {
            val pt = GeoPoint(chosen.latitude, chosen.longitude)
            prefsStore.saveLastLocation(pt)
            val usedFallback = (live == null)
            prefsStore.recordLocation(pt, chosen.accuracy, latency, usedFallback)
            LocationFetchResult(pt, chosen.accuracy, usedFallback, latency)
        } else {
            val cached = prefsStore.loadLastLocation()
            prefsStore.recordLocation(cached, null, latency, cached != null)
            LocationFetchResult(cached, null, cached != null, latency)
        }
    }

    private fun nilBool(): Boolean = true

    @SuppressLint("MissingPermission")
    private fun getBestLastKnown(): Location? {
        val providers = listOf(LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER)
        var best: Location? = null
        for (p in providers) {
            val loc = runCatching {
                if (locationManager.isProviderEnabled(p)) locationManager.getLastKnownLocation(p) else null
            }.getOrNull() ?: continue
            if (best == null || loc.time > best.time) {
                best = loc
            }
        }
        return best
    }

    @SuppressLint("MissingPermission")
    private suspend fun requestSingleFix(): Location? = withContext(Dispatchers.Main) {
        suspendCancellableCoroutine { cont ->
            val providers = listOf(LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER)
                .filter { runCatching { locationManager.isProviderEnabled(it) }.getOrDefault(false) }

            if (providers.isEmpty()) {
                if (cont.isActive) cont.resume(null)
                return@suspendCancellableCoroutine
            }

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                val primary = if (providers.contains(LocationManager.GPS_PROVIDER)) {
                    LocationManager.GPS_PROVIDER
                } else {
                    providers.first()
                }
                val cancelSignal = android.os.CancellationSignal()
                cont.invokeOnCancellation { cancelSignal.cancel() }
                runCatching {
                    locationManager.getCurrentLocation(
                        primary,
                        cancelSignal,
                        appContext.mainExecutor
                    ) { loc ->
                        if (cont.isActive) cont.resume(loc)
                    }
                }.onFailure {
                    if (cont.isActive) cont.resume(null)
                }
            } else {
                val listener = object : LocationListener {
                    override fun onLocationChanged(location: Location) {
                        runCatching { locationManager.removeUpdates(this) }
                        if (cont.isActive) cont.resume(location)
                    }

                    @Deprecated("Deprecated in Java")
                    override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) {}
                    override fun onProviderEnabled(provider: String) {}
                    override fun onProviderDisabled(provider: String) {}
                }
                cont.invokeOnCancellation {
                    runCatching { locationManager.removeUpdates(listener) }
                }
                for (p in providers) {
                    runCatching {
                        locationManager.requestLocationUpdates(p, 0L, 0f, listener, Looper.getMainLooper())
                    }
                }
            }
        }
    }
}
