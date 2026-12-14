package com.transitapp.kumo.data

import com.transitapp.kumo.config.AppConstants
import com.transitapp.kumo.model.*
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.*
import okhttp3.OkHttpClient
import okhttp3.Request
import java.net.URLEncoder
import java.time.OffsetDateTime
import java.util.concurrent.TimeUnit
import kotlin.math.abs

class BusETAClient(private val prefsStore: AppPrefsStore) {
    private val httpClient = OkHttpClient.Builder()
        .connectTimeout(6, TimeUnit.SECONDS)
        .readTimeout(8, TimeUnit.SECONDS)
        .build()

    private val json = Json { ignoreUnknownKeys = true }

    suspend fun fetchArrivals(match: DirectRouteMatch): List<BusArrival> = coroutineScope {
        val kmb = async {
            match.kmbBoardingStopID?.let {
                fetchKMB(it, match.route.routeNo, match.route.serviceType, match.route.boundKMB)
            } ?: emptyList()
        }
        val ctb = async {
            match.ctbBoardingStopID?.let {
                fetchCTB(it, match.route.routeNo, match.route.boundCTB)
            } ?: emptyList()
        }
        mergeAndDeduplicate(kmb.await() + ctb.await())
    }

    suspend fun fetchArrivals(pinned: PinnedRoute): List<BusArrival> = coroutineScope {
        val kmbStop = pinned.kmbBoardingStopID
            ?: if (pinned.operators.contains(BusOperator.KMB)) pinned.boardingStopID else null
        val ctbStop = pinned.ctbBoardingStopID
            ?: if (pinned.operators.contains(BusOperator.CTB) && !pinned.operators.contains(BusOperator.KMB)) pinned.boardingStopID else null

        val kmb = async {
            kmbStop?.let { fetchKMB(it, pinned.routeNo, pinned.serviceType, pinned.boundKMB) } ?: emptyList()
        }
        val ctb = async {
            ctbStop?.let { fetchCTB(it, pinned.routeNo, pinned.boundCTB) } ?: emptyList()
        }
        mergeAndDeduplicate(kmb.await() + ctb.await())
    }

    suspend fun fetchArrivals(leg: PinnedTransferLeg): List<BusArrival> = coroutineScope {
        val kmbStop = leg.kmbBoardingStopID
            ?: if (leg.operators.contains(BusOperator.KMB)) leg.boardingStopID else null
        val ctbStop = leg.ctbBoardingStopID
            ?: if (leg.operators.contains(BusOperator.CTB) && !leg.operators.contains(BusOperator.KMB)) leg.boardingStopID else null

        val kmb = async {
            kmbStop?.let { fetchKMB(it, leg.routeNo, leg.serviceType, leg.boundKMB) } ?: emptyList()
        }
        val ctb = async {
            ctbStop?.let { fetchCTB(it, leg.routeNo, leg.boundCTB) } ?: emptyList()
        }
        mergeAndDeduplicate(kmb.await() + ctb.await())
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

    private fun mergeAndDeduplicate(arrivals: List<BusArrival>): List<BusArrival> {
        val sorted = arrivals.sortedBy { it.etaEpochMillis }
        val deduped = mutableListOf<BusArrival>()
        for (item in sorted) {
            val last = deduped.lastOrNull()
            if (last != null &&
                last.busOperator == item.busOperator &&
                abs(last.etaEpochMillis - item.etaEpochMillis) < 35_000L
            ) {
                continue
            }
            deduped.add(item)
        }
        return deduped.take(6)
    }
}
