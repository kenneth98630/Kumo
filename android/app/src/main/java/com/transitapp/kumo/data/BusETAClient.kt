package com.transitapp.kumo.data

import com.transitapp.kumo.config.AppConstants
import com.transitapp.kumo.model.*
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.*
import okhttp3.OkHttpClient
import okhttp3.Request
import java.net.URLEncoder
import java.time.OffsetDateTime
import java.util.Locale
import java.util.concurrent.TimeUnit
import kotlin.math.abs

class BusETAClient(private val prefsStore: AppPrefsStore) {
    private val httpClient = OkHttpClient.Builder()
        .connectTimeout(6, TimeUnit.SECONDS)
        .readTimeout(8, TimeUnit.SECONDS)
        .build()

    private val json = Json { ignoreUnknownKeys = true }

    fun extractFromKMBStopBatch(
        batch: Map<String, List<BusArrival>>,
        routeNo: String,
        expectedBound: String?,
        serviceTypes: List<String>
    ): List<BusArrival> {
        val upRoute = routeNo.uppercase(Locale.US)
        val bound = expectedBound ?: ""
        val types = if (serviceTypes.isEmpty()) listOf("1") else serviceTypes.distinct()
        val collected = mutableListOf<BusArrival>()
        for (st in types) {
            batch["$upRoute|$bound|$st"]?.let { collected.addAll(it) }
        }
        return mergeAndDeduplicate(collected)
    }

    suspend fun fetchArrivals(match: DirectRouteMatch, serviceTypes: List<String> = emptyList()): List<BusArrival> = coroutineScope {
        val kmbTypes = if (serviceTypes.isEmpty()) listOf(match.route.serviceType) else serviceTypes.distinct()
        val kmb = async {
            match.kmbBoardingStopID?.let {
                fetchKMBMultiServiceTypes(it, match.route.routeNo, kmbTypes, match.route.boundKMB)
            } ?: emptyList()
        }
        val ctb = async {
            match.ctbBoardingStopID?.let {
                fetchCTB(it, match.route.routeNo, match.route.boundCTB)
            } ?: emptyList()
        }
        mergeAndDeduplicate(kmb.await() + ctb.await())
    }

    suspend fun fetchArrivals(pinned: PinnedRoute, serviceTypes: List<String> = emptyList()): List<BusArrival> = coroutineScope {
        val kmbTypes = if (serviceTypes.isEmpty()) listOf(pinned.serviceType) else serviceTypes.distinct()
        val kmbStop = pinned.kmbBoardingStopID
            ?: if (pinned.operators.contains(BusOperator.KMB)) pinned.boardingStopID else null
        val ctbStop = pinned.ctbBoardingStopID
            ?: if (pinned.operators.contains(BusOperator.CTB) && !pinned.operators.contains(BusOperator.KMB)) pinned.boardingStopID else null

        val kmb = async {
            kmbStop?.let { fetchKMBMultiServiceTypes(it, pinned.routeNo, kmbTypes, pinned.boundKMB) } ?: emptyList()
        }
        val ctb = async {
            ctbStop?.let { fetchCTB(it, pinned.routeNo, pinned.boundCTB) } ?: emptyList()
        }
        mergeAndDeduplicate(kmb.await() + ctb.await())
    }

    suspend fun fetchArrivals(leg: PinnedTransferLeg, serviceTypes: List<String> = emptyList()): List<BusArrival> = coroutineScope {
        val kmbTypes = if (serviceTypes.isEmpty()) listOf(leg.serviceType) else serviceTypes.distinct()
        val kmbStop = leg.kmbBoardingStopID
            ?: if (leg.operators.contains(BusOperator.KMB)) leg.boardingStopID else null
        val ctbStop = leg.ctbBoardingStopID
            ?: if (leg.operators.contains(BusOperator.CTB) && !leg.operators.contains(BusOperator.KMB)) leg.boardingStopID else null

        val kmb = async {
            kmbStop?.let { fetchKMBMultiServiceTypes(it, leg.routeNo, kmbTypes, leg.boundKMB) } ?: emptyList()
        }
        val ctb = async {
            ctbStop?.let { fetchCTB(it, leg.routeNo, leg.boundCTB) } ?: emptyList()
        }
        mergeAndDeduplicate(kmb.await() + ctb.await())
    }

    suspend fun fetchArrivalsForTransferSecondLeg(
        route: BusRouteRecord,
        kmbStopID: String?,
        ctbStopID: String?,
        serviceTypes: List<String> = emptyList()
    ): List<BusArrival> = coroutineScope {
        val kmbTypes = if (serviceTypes.isEmpty()) listOf(route.serviceType) else serviceTypes.distinct()
        val kmb = async {
            kmbStopID?.let { fetchKMBMultiServiceTypes(it, route.routeNo, kmbTypes, route.boundKMB) } ?: emptyList()
        }
        val ctb = async {
            ctbStopID?.let { fetchCTB(it, route.routeNo, route.boundCTB) } ?: emptyList()
        }
        mergeAndDeduplicate(kmb.await() + ctb.await())
    }

    private suspend fun fetchKMBMultiServiceTypes(
        stopID: String,
        routeNo: String,
        serviceTypes: List<String>,
        expectedBound: String?
    ): List<BusArrival> = coroutineScope {
        if (serviceTypes.size <= 1) {
            return@coroutineScope fetchKMB(stopID, routeNo, serviceTypes.firstOrNull() ?: "1", expectedBound)
        }
        serviceTypes.take(4).map { st ->
            async { fetchKMB(stopID, routeNo, st, expectedBound) }
        }.awaitAll().flatten()
    }

    private suspend fun fetchKMB(
        stopID: String,
        routeNo: String,
        serviceType: String,
        expectedBound: String?
    ): List<BusArrival> = withContext(Dispatchers.IO) {
        val encoded = URLEncoder.encode(routeNo, "UTF-8")
        val url = "${AppConstants.KMB_ETA_BASE_URL}/$stopID/$encoded/$serviceType"
        fetchGenericETA(url, BusOperator.KMB, "KMB", routeNo, stopID, expectedBound)
    }

    private suspend fun fetchCTB(
        stopID: String,
        routeNo: String,
        expectedBound: String?
    ): List<BusArrival> = withContext(Dispatchers.IO) {
        val encoded = URLEncoder.encode(routeNo, "UTF-8")
        val url = "${AppConstants.CTB_ETA_BASE_URL}/$stopID/$encoded"
        fetchGenericETA(url, BusOperator.CTB, "CTB", routeNo, stopID, expectedBound)
    }

    private fun fetchGenericETA(
        url: String,
        op: BusOperator,
        opLabel: String,
        routeNo: String,
        stopID: String,
        expectedBound: String?
    ): List<BusArrival> {
        val start = System.currentTimeMillis()
        return try {
            val req = Request.Builder()
                .url(url)
                .header("User-Agent", AppConstants.USER_AGENT)
                .build()
            httpClient.newCall(req).execute().use { resp ->
                val code = resp.code
                val latency = (System.currentTimeMillis() - start).toInt()
                prefsStore.recordAPICall(
                    APICallLogEntry(
                        busOperator = opLabel,
                        routeNo = routeNo,
                        stopID = stopID,
                        statusCode = code,
                        latencyMs = latency,
                        errorMessage = if (code == 200) null else "HTTP $code"
                    )
                )
                if (code != 200) return emptyList()
                val body = resp.body?.string() ?: return emptyList()
                val root = json.parseToJsonElement(body).jsonObject
                val dataArr = root["data"] as? JsonArray ?: return emptyList()
                val nowMillis = System.currentTimeMillis()
                dataArr.mapNotNull { elem ->
                    val obj = elem as? JsonObject ?: return@mapNotNull null
                    val dir = (obj["dir"] as? JsonPrimitive)?.contentOrNull
                    if (expectedBound != null && dir != null && dir != expectedBound) return@mapNotNull null
                    val etaStr = (obj["eta"] as? JsonPrimitive)?.contentOrNull
                    if (etaStr.isNullOrBlank()) return@mapNotNull null
                    val etaMillis = parseIsoMillis(etaStr) ?: return@mapNotNull null
                    if (etaMillis - nowMillis < -60_000L) return@mapNotNull null
                    val rmk = (obj["rmk_tc"] as? JsonPrimitive)?.contentOrNull ?: ""
                    BusArrival(busOperator = op, etaEpochMillis = etaMillis, remark = rmk)
                }
            }
        } catch (e: Exception) {
            val latency = (System.currentTimeMillis() - start).toInt()
            prefsStore.recordAPICall(
                APICallLogEntry(
                    busOperator = opLabel,
                    routeNo = routeNo,
                    stopID = stopID,
                    statusCode = -1,
                    latencyMs = latency,
                    errorMessage = e.localizedMessage ?: e.javaClass.simpleName
                )
            )
            emptyList()
        }
    }

    private fun parseIsoMillis(str: String): Long? =
        runCatching { OffsetDateTime.parse(str).toInstant().toEpochMilli() }.getOrNull()

    /** Batch fetches all KMB arrivals at a single stop in 1 HTTP call (for Nearby tab). */
    suspend fun fetchKMBStopBatch(stopID: String): Map<String, List<BusArrival>> = withContext(Dispatchers.IO) {
        val url = "${AppConstants.KMB_STOP_ETA_BASE_URL}/$stopID"
        val start = System.currentTimeMillis()
        try {
            val req = Request.Builder().url(url).header("User-Agent", AppConstants.USER_AGENT).build()
            httpClient.newCall(req).execute().use { resp ->
                val code = resp.code
                val latency = (System.currentTimeMillis() - start).toInt()
                prefsStore.recordAPICall(
                    APICallLogEntry(
                        busOperator = "KMB",
                        routeNo = "BATCH",
                        stopID = stopID,
                        statusCode = code,
                        latencyMs = latency,
                        errorMessage = if (code == 200) null else "HTTP $code"
                    )
                )
                if (code != 200) return@withContext emptyMap()
                val body = resp.body?.string() ?: return@withContext emptyMap()
                val root = json.parseToJsonElement(body).jsonObject
                val dataArr = root["data"] as? JsonArray ?: return@withContext emptyMap()
                val nowMillis = System.currentTimeMillis()
                val grouped = mutableMapOf<String, MutableList<BusArrival>>()
                for (el in dataArr) {
                    val obj = el as? JsonObject ?: continue
                    val route = (obj["route"] as? JsonPrimitive)?.contentOrNull ?: continue
                    val dir = (obj["dir"] as? JsonPrimitive)?.contentOrNull ?: ""
                    val st = (obj["service_type"] as? JsonPrimitive)?.contentOrNull ?: "1"
                    val etaStr = (obj["eta"] as? JsonPrimitive)?.contentOrNull
                    if (etaStr.isNullOrBlank()) continue
                    val etaMillis = parseIsoMillis(etaStr) ?: continue
                    if (etaMillis - nowMillis < -60_000L) continue
                    val rmk = (obj["rmk_tc"] as? JsonPrimitive)?.contentOrNull ?: ""
                    val key = "${route.uppercase(Locale.US)}|$dir|$st"
                    grouped.getOrPut(key) { mutableListOf() }.add(
                        BusArrival(BusOperator.KMB, etaMillis, rmk)
                    )
                }
                grouped.mapValues { mergeAndDeduplicate(it.value) }
            }
        } catch (e: Exception) {
            emptyMap()
        }
    }

    suspend fun fetchCTBForNearby(stopID: String, routeNo: String, expectedBound: String?): List<BusArrival> =
        mergeAndDeduplicate(fetchCTB(stopID, routeNo, expectedBound))

    fun mergeArrivals(vararg lists: List<BusArrival>): List<BusArrival> =
        mergeAndDeduplicate(lists.flatMap { it })

    private fun mergeAndDeduplicate(arrivals: List<BusArrival>): List<BusArrival> {
        val sorted = arrivals.sortedBy { it.etaEpochMillis }
        val deduped = mutableListOf<BusArrival>()
        for (item in sorted) {
            val isDuplicate = deduped.any { existing ->
                existing.busOperator == item.busOperator &&
                    abs(existing.etaEpochMillis - item.etaEpochMillis) < 35_000L
            }
            if (isDuplicate) continue
            deduped.add(item)
        }
        return deduped.take(6)
    }
}
