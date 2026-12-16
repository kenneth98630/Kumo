package com.transitapp.kumo.data

import android.content.Context
import android.database.Cursor
import android.database.sqlite.SQLiteDatabase
import com.transitapp.kumo.config.AppConstants
import com.transitapp.kumo.model.*
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.*
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.concurrent.TimeUnit
import kotlin.math.abs
import kotlin.math.floor
import kotlin.math.max

data class DirectRouteMatch(
    val route: BusRouteRecord,
    val boardingStop: BusStopRecord,
    val alightingStop: BusStopRecord,
    val kmbBoardingStopID: String?,
    val ctbBoardingStopID: String?,
    val stopsBetween: Int,
    val totalRouteStops: Int,
    val fareHKD: Double? = null
)

data class TransferRouteMatch(
    val firstLeg: DirectRouteMatch,
    val secondRoute: BusRouteRecord,
    val transferAlightStop: BusStopRecord,
    val transferBoardStop: BusStopRecord,
    val secondKMBBoardStopID: String? = null,
    val secondCTBBoardStopID: String? = null,
    val finalAlightStop: BusStopRecord,
    val transferWalkMeters: Double,
    val secondStopsBetween: Int,
    val secondTotalRouteStops: Int,
    val secondLegFareHKD: Double? = null
)

data class IndexMetadata(
    val version: String,
    val stopCount: Int,
    val routeCount: Int
)

class BusIndexStore(
    context: Context,
    private val prefsStore: AppPrefsStore
) {
    private val dbFile: File = File(context.applicationContext.filesDir, "bus_index_v2.sqlite")
    private val httpClient = OkHttpClient.Builder()
        .connectTimeout(15, TimeUnit.SECONDS)
        .readTimeout(35, TimeUnit.SECONDS)
        .build()

    private val jsonParser = Json { ignoreUnknownKeys = true }

    val hasLocalIndex: Boolean
        get() = dbFile.exists() && dbFile.length() > 4096

    fun readMetadata(): IndexMetadata? {
        if (!hasLocalIndex) return null
        return runCatching {
            SQLiteDatabase.openDatabase(dbFile.path, null, SQLiteDatabase.OPEN_READONLY).use { db ->
                val map = mutableMapOf<String, String>()
                db.rawQuery("SELECT key, value FROM meta", null).use { c ->
                    while (c.moveToNext()) {
                        map[c.getString(0)] = c.getString(1)
                    }
                }
                val ver = map["version"] ?: return@use null
                IndexMetadata(
                    version = ver,
                    stopCount = map["stop_count"]?.toIntOrNull() ?: 0,
                    routeCount = map["route_count"]?.toIntOrNull() ?: 0
                )
            }
        }.getOrNull()
    }

    suspend fun syncIndexFromRemote(): IndexMetadata = withContext(Dispatchers.IO) {
        val start = System.currentTimeMillis()
        val urls = listOf(AppConstants.HK_BUS_INDEX_URL, AppConstants.HK_BUS_INDEX_FALLBACK_URL)
        var rawBody: String? = null
        var lastCode = 0

        for (url in urls) {
            runCatching {
                val req = Request.Builder()
                    .url(url)
                    .header("User-Agent", AppConstants.USER_AGENT)
                    .build()
                httpClient.newCall(req).execute().use { resp ->
                    lastCode = resp.code
                    if (resp.isSuccessful) {
                        rawBody = resp.body?.string()
                    }
                }
            }
            if (rawBody != null) break
        }

        val latency = (System.currentTimeMillis() - start).toInt()
        prefsStore.recordAPICall(
            APICallLogEntry(
                busOperator = "INDEX",
                routeNo = "ALL",
                stopID = "SQLITE",
                statusCode = lastCode,
                latencyMs = latency,
                errorMessage = if (rawBody != null) null else "HTTP $lastCode"
            )
        )

        val payloadText = rawBody ?: throw IllegalStateException("無法下載香港巴士離線索引 (HTTP $lastCode)")
        val root = jsonParser.parseToJsonElement(payloadText).jsonObject
        val routeList = root["routeList"]?.jsonObject ?: throw IllegalStateException("索引缺少 routeList")
        val stopList = root["stopList"]?.jsonObject ?: throw IllegalStateException("索引缺少 stopList")

        val meta = buildSQLiteAtomically(routeList, stopList)
        prefsStore.recordIndexStats(meta.stopCount, meta.routeCount, meta.version)
        meta
    }

    private fun flexibleString(el: JsonElement?): String? {
        if (el == null || el is JsonNull) return null
        val prim = el as? JsonPrimitive ?: return null
        return prim.contentOrNull
    }

    private fun buildSQLiteAtomically(routeList: JsonObject, stopList: JsonObject): IndexMetadata {
        val tmpFile = File(dbFile.parentFile, "bus_index_tmp.sqlite")
        if (tmpFile.exists()) tmpFile.delete()

        val db = SQLiteDatabase.openOrCreateDatabase(tmpFile, null)
        var stopCount = 0
        var routeCount = 0
        val version = "v" + SimpleDateFormat("yyyy.MM.dd", Locale.US).format(Date())

        try {
            // PRAGMA journal_mode returns a result row on Android SQLite; must use rawQuery, not execSQL!
            db.rawQuery("PRAGMA synchronous = OFF;", null).use { it.moveToFirst() }
            db.rawQuery("PRAGMA journal_mode = MEMORY;", null).use { it.moveToFirst() }
            db.execSQL("CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT);")
            db.execSQL(
                """
                CREATE TABLE stops (
                    id TEXT PRIMARY KEY,
                    name_zh TEXT NOT NULL,
                    name_en TEXT NOT NULL,
                    lat REAL NOT NULL,
                    lng REAL NOT NULL
                );
                """.trimIndent()
            )
            db.execSQL(
                """
                CREATE TABLE routes (
                    route_key TEXT PRIMARY KEY,
                    route_no TEXT NOT NULL,
                    co_csv TEXT NOT NULL,
                    bound_kmb TEXT,
                    bound_ctb TEXT,
                    service_type TEXT NOT NULL,
                    orig_zh TEXT NOT NULL,
                    dest_zh TEXT NOT NULL,
                    journey_mins REAL
                );
                """.trimIndent()
            )
            db.execSQL(
                """
                CREATE TABLE route_stops (
                    route_key TEXT NOT NULL,
                    co TEXT NOT NULL,
                    stop_id TEXT NOT NULL,
                    seq INTEGER NOT NULL,
                    fare REAL,
                    PRIMARY KEY (route_key, co, seq)
                );
                """.trimIndent()
            )
            db.execSQL("CREATE INDEX idx_stops_lat_lng ON stops(lat, lng);")
            db.execSQL("CREATE INDEX idx_route_stops_stop ON route_stops(stop_id);")
            db.execSQL("CREATE INDEX idx_route_stops_route ON route_stops(route_key, co);")

            db.beginTransaction()
            val insertRoute = db.compileStatement("INSERT OR REPLACE INTO routes VALUES (?,?,?,?,?,?,?,?,?)")
            val insertRouteStop = db.compileStatement("INSERT OR REPLACE INTO route_stops VALUES (?,?,?,?,?)")
            val usedStopIDs = HashSet<String>(16384)

            for ((routeKey, rElem) in routeList) {
                val obj = rElem as? JsonObject ?: continue
                val coArr = obj["co"]?.jsonArray?.mapNotNull { flexibleString(it) } ?: continue
                val supportedCos = coArr.filter { it == "kmb" || it == "ctb" }
                if (supportedCos.isEmpty()) continue

                val stopsObj = obj["stops"] as? JsonObject ?: continue
                val faresArr = obj["fares"] as? JsonArray
                var insertedAny = false
                for (co in supportedCos) {
                    val stopArr = stopsObj[co] as? JsonArray ?: continue
                    if (stopArr.size < 2) continue
                    for (i in stopArr.indices) {
                        val sid = flexibleString(stopArr[i]) ?: continue
                        val fareVal = faresArr?.getOrNull(i)?.let { flexibleString(it)?.toDoubleOrNull() }?.takeIf { it > 0.0 }
                        insertRouteStop.clearBindings()
                        insertRouteStop.bindString(1, routeKey)
                        insertRouteStop.bindString(2, co)
                        insertRouteStop.bindString(3, sid)
                        insertRouteStop.bindLong(4, (i + 1).toLong())
                        if (fareVal != null) insertRouteStop.bindDouble(5, fareVal) else insertRouteStop.bindNull(5)
                        insertRouteStop.executeInsert()
                        usedStopIDs.add(sid)
                        insertedAny = true
                    }
                }
                if (!insertedAny) continue

                routeCount++
                val routeNo = flexibleString(obj["route"]) ?: continue
                val boundObj = obj["bound"] as? JsonObject
                val boundKmb = flexibleString(boundObj?.get("kmb"))
                val boundCtb = flexibleString(boundObj?.get("ctb"))
                val serviceType = flexibleString(obj["serviceType"]) ?: "1"
                val origZh = flexibleString((obj["orig"] as? JsonObject)?.get("zh")) ?: ""
                val destZh = flexibleString((obj["dest"] as? JsonObject)?.get("zh")) ?: ""
                val jtVal = flexibleString(obj["jt"])?.toDoubleOrNull()?.takeIf { it > 0.0 }

                insertRoute.clearBindings()
                insertRoute.bindString(1, routeKey)
                insertRoute.bindString(2, routeNo)
                insertRoute.bindString(3, supportedCos.joinToString(","))
                if (boundKmb != null) insertRoute.bindString(4, boundKmb) else insertRoute.bindNull(4)
                if (boundCtb != null) insertRoute.bindString(5, boundCtb) else insertRoute.bindNull(5)
                insertRoute.bindString(6, serviceType)
                insertRoute.bindString(7, origZh)
                insertRoute.bindString(8, destZh)
                if (jtVal != null) insertRoute.bindDouble(9, jtVal) else insertRoute.bindNull(9)
                insertRoute.executeInsert()
            }

            val insertStop = db.compileStatement("INSERT OR REPLACE INTO stops VALUES (?,?,?,?,?)")
            for (sid in usedStopIDs) {
                val sObj = stopList[sid] as? JsonObject ?: continue
                val loc = sObj["location"] as? JsonObject ?: continue
                val name = sObj["name"] as? JsonObject ?: continue
                val lat = flexibleString(loc["lat"])?.toDoubleOrNull() ?: continue
                val lng = flexibleString(loc["lng"])?.toDoubleOrNull() ?: continue
                val zh = flexibleString(name["zh"]) ?: ""
                val en = flexibleString(name["en"]) ?: ""

                stopCount++
                insertStop.clearBindings()
                insertStop.bindString(1, sid)
                insertStop.bindString(2, zh)
                insertStop.bindString(3, en)
                insertStop.bindDouble(4, lat)
                insertStop.bindDouble(5, lng)
                insertStop.executeInsert()
            }

            val insertMeta = db.compileStatement("INSERT OR REPLACE INTO meta VALUES (?,?)")
            for ((k, v) in listOf(
                "version" to version,
                "stop_count" to stopCount.toString(),
                "route_count" to routeCount.toString()
            )) {
                insertMeta.clearBindings()
                insertMeta.bindString(1, k)
                insertMeta.bindString(2, v)
                insertMeta.executeInsert()
            }

            db.setTransactionSuccessful()
            db.endTransaction()
        } finally {
            db.close()
        }

        if (dbFile.exists()) dbFile.delete()
        tmpFile.renameTo(dbFile)
        return IndexMetadata(version, stopCount, routeCount)
    }

    fun lookupFare(routeKey: String, stopID: String): Double? {
        if (!hasLocalIndex) return null
        return runCatching {
            SQLiteDatabase.openDatabase(dbFile.path, null, SQLiteDatabase.OPEN_READONLY).use { db ->
                db.rawQuery(
                    "SELECT fare FROM route_stops WHERE route_key = ? AND stop_id = ? AND fare IS NOT NULL LIMIT 1",
                    arrayOf(routeKey, stopID)
                ).use { c ->
                    if (c.moveToFirst() && !c.isNull(0)) c.getDouble(0) else null
                }
            }
        }.getOrNull()
    }

    // MARK: - Nearby Full-Route Query & Reverse Route Lookup (v0.6.1)
    fun findNearbyRoutes(around: GeoPoint, radiusMeters: Double): List<NearbyRouteItem> {
        if (!hasLocalIndex) return emptyList()
        return SQLiteDatabase.openDatabase(dbFile.path, null, SQLiteDatabase.OPEN_READONLY).use { db ->
            val nearby = queryNearbyStops(db, around, radiusMeters)
            if (nearby.isEmpty()) return@use emptyList()
            val stopMap = nearby.associateBy { it.id }
            val idsSql = nearby.joinToString(",") { "'${it.id.replace("'", "''")}'" }

            data class CandidateRow(val route: BusRouteRecord, val stop: BusStopRecord, val dist: Double, val fare: Double?)
            val bestByKey = mutableMapOf<String, CandidateRow>()
            val kmbByKey = mutableMapOf<String, String>()
            val ctbByKey = mutableMapOf<String, String>()

            db.rawQuery(
                """
                SELECT r.route_key, r.route_no, r.co_csv, r.bound_kmb, r.bound_ctb,
                       r.service_type, r.orig_zh, r.dest_zh, r.journey_mins,
                       rs.co, rs.stop_id, rs.seq,
                       (SELECT COUNT(*) FROM route_stops c WHERE c.route_key = r.route_key AND c.co = rs.co) AS total_stops,
                       rs.fare
                FROM route_stops rs
                JOIN routes r ON r.route_key = rs.route_key
                WHERE rs.stop_id IN ($idsSql)
                """.trimIndent(),
                null
            ).use { c ->
                while (c.moveToNext()) {
                    val seq = c.getInt(11)
                    val total = max(2, c.getInt(12))
                    if (seq >= total) continue
                    val sid = c.getString(10)
                    val stop = stopMap[sid] ?: continue
                    val dist = around.distanceMetersTo(stop.point)
                    val rKey = c.getString(0)
                    val coStr = c.getString(9)
                    if (coStr == "kmb") kmbByKey[rKey] = sid
                    if (coStr == "ctb") ctbByKey[rKey] = sid
                    val ex = bestByKey[rKey]
                    if (ex != null && ex.dist <= dist) continue
                    val fare = if (c.isNull(13)) null else c.getDouble(13)
                    bestByKey[rKey] = CandidateRow(parseRoute(c), stop, dist, fare)
                }
            }

            bestByKey.values.map { row ->
                NearbyRouteItem(
                    route = row.route,
                    boardingStop = row.stop,
                    kmbStopID = kmbByKey[row.route.routeKey],
                    ctbStopID = ctbByKey[row.route.routeKey],
                    distanceMeters = row.dist,
                    fareHKD = row.fare
                )
            }.sortedWith(
                compareBy<NearbyRouteItem> { (it.distanceMeters / 30.0).toInt() }
                    .thenBy { it.route.routeNo.length }
                    .thenBy { it.route.routeNo }
            )
        }
    }

    fun findReverseRoute(routeKey: String, routeNo: String): BusRouteRecord? {
        if (!hasLocalIndex) return null
        return SQLiteDatabase.openDatabase(dbFile.path, null, SQLiteDatabase.OPEN_READONLY).use { db ->
            db.rawQuery(
                "SELECT route_key, route_no, co_csv, bound_kmb, bound_ctb, service_type, orig_zh, dest_zh, journey_mins FROM routes WHERE route_no = ? AND route_key != ? ORDER BY service_type LIMIT 1",
                arrayOf(routeNo, routeKey)
            ).use { c ->
                if (c.moveToFirst()) parseRoute(c) else null
            }
        }
    }

    /// Full Hong Kong offline SQLite search across all ~3,760 KMB/LWB/CTB routes (v0.8.0).
    /// Ranked strictly by: exact routeNo -> prefix routeNo -> contains routeNo -> dest/orig -> passing stop.
    fun searchAllRoutesHKWide(
        query: String,
        userLocation: GeoPoint? = null,
        limit: Int = 50
    ): List<HKWideRouteSearchResult> {
        if (!hasLocalIndex) return emptyList()
        val trimmed = query.trim()
        if (trimmed.isEmpty()) return emptyList()
        val up = trimmed.uppercase(Locale.US)

        return SQLiteDatabase.openDatabase(dbFile.path, null, SQLiteDatabase.OPEN_READONLY).use { db ->
            data class RankedRoute(val route: BusRouteRecord, val rank: Int, val matchedStopName: String?)
            val byKey = mutableMapOf<String, RankedRoute>()

            // 1. Direct match on route_no / dest_zh / orig_zh
            val routeContains = "%$up%"
            val contains = "%$trimmed%"
            val prefix = "$up%"
            db.rawQuery(
                """
                SELECT route_key, route_no, co_csv, bound_kmb, bound_ctb, service_type, orig_zh, dest_zh, journey_mins
                FROM routes
                WHERE UPPER(route_no) LIKE ? OR dest_zh LIKE ? OR orig_zh LIKE ?
                ORDER BY
                    CASE
                        WHEN UPPER(route_no) = ? THEN 0
                        WHEN UPPER(route_no) LIKE ? THEN 1
                        ELSE 2
                    END,
                    CASE WHEN service_type = '1' THEN 0 ELSE 1 END,
                    LENGTH(route_no), route_no
                LIMIT 120
                """.trimIndent(),
                arrayOf(routeContains, contains, contains, up, prefix)
            ).use { c ->
                while (c.moveToNext()) {
                    val r = parseRoute(c)
                    val rUp = r.routeNo.uppercase(Locale.US)
                    val rank = when {
                        rUp == up -> 0
                        rUp.startsWith(up) -> 1
                        rUp.contains(up) -> 2
                        else -> 3
                    }
                    byKey[r.routeKey] = RankedRoute(r, rank, null)
                }
            }

            // 2. Passing stop name match (if query >= 2 chars and we still have room)
            if (trimmed.length >= 2 && byKey.size < limit) {
                db.rawQuery(
                    """
                    SELECT DISTINCT r.route_key, r.route_no, r.co_csv, r.bound_kmb, r.bound_ctb,
                                    r.service_type, r.orig_zh, r.dest_zh, r.journey_mins, s.name_zh
                    FROM stops s
                    JOIN route_stops rs ON rs.stop_id = s.id
                    JOIN routes r ON r.route_key = rs.route_key
                    WHERE s.name_zh LIKE ? OR UPPER(s.name_en) LIKE ?
                    LIMIT 80
                    """.trimIndent(),
                    arrayOf(contains, routeContains)
                ).use { c ->
                    while (c.moveToNext()) {
                        val r = parseRoute(c)
                        if (!byKey.containsKey(r.routeKey)) {
                            byKey[r.routeKey] = RankedRoute(r, 4, c.getString(9))
                        }
                    }
                }
            }

            // Deduplicate by (routeNo, bound, destZh) preferring serviceType "1"
            val deduped = mutableMapOf<String, RankedRoute>()
            for (item in byKey.values) {
                val bound = item.route.boundKMB ?: item.route.boundCTB ?: item.route.destZh
                val dk = "${item.route.routeNo.uppercase(Locale.US)}|$bound|${item.route.destZh}"
                val ex = deduped[dk]
                if (ex == null || (item.route.serviceType == "1" && ex.route.serviceType != "1")) {
                    deduped[dk] = item
                }
            }

            val shortlisted = deduped.values.sortedWith(
                compareBy<RankedRoute> { it.rank }
                    .thenBy { if (it.route.serviceType == "1") 0 else 1 }
                    .thenBy { it.route.routeNo.length }
                    .thenBy { it.route.routeNo }
            ).take(limit)

            val nearestByKey = mutableMapOf<String, Pair<BusStopRecord, Double>>()
            if (userLocation != null && shortlisted.isNotEmpty()) {
                val keysSql = shortlisted.joinToString(",") { "'${it.route.routeKey.replace("'", "''")}'" }
                db.rawQuery(
                    """
                    SELECT rs.route_key, s.id, s.name_zh, s.name_en, s.lat, s.lng
                    FROM route_stops rs
                    JOIN stops s ON s.id = rs.stop_id
                    WHERE rs.route_key IN ($keysSql)
                    """.trimIndent(),
                    null
                ).use { c ->
                    while (c.moveToNext()) {
                        val rk = c.getString(0)
                        val stop = BusStopRecord(c.getString(1), c.getString(2), c.getString(3), c.getDouble(4), c.getDouble(5))
                        val d = userLocation.distanceMetersTo(stop.point)
                        val cur = nearestByKey[rk]
                        if (cur == null || d < cur.second) {
                            nearestByKey[rk] = stop to d
                        }
                    }
                }
            }

            shortlisted.map { item ->
                val near = nearestByKey[item.route.routeKey]
                HKWideRouteSearchResult(
                    route = item.route,
                    nearestStop = near?.first,
                    nearestDistanceMeters = near?.second,
                    matchedStopName = item.matchedStopName
                )
            }
        }
    }

    /// Returns all directions (Outbound / Inbound) for a given route number (preferring serviceType "1").
    fun siblingDirections(route: BusRouteRecord): List<BusRouteRecord> {
        if (!hasLocalIndex) return listOf(route)
        return SQLiteDatabase.openDatabase(dbFile.path, null, SQLiteDatabase.OPEN_READONLY).use { db ->
            val all = mutableListOf<BusRouteRecord>()
            db.rawQuery(
                "SELECT route_key, route_no, co_csv, bound_kmb, bound_ctb, service_type, orig_zh, dest_zh, journey_mins FROM routes WHERE UPPER(route_no) = ?",
                arrayOf(route.routeNo.uppercase(Locale.US))
            ).use { c ->
                while (c.moveToNext()) all.add(parseRoute(c))
            }
            val byBoundDest = mutableMapOf<String, BusRouteRecord>()
            for (r in all) {
                val b = r.boundKMB ?: r.boundCTB ?: ""
                val key = "$b|${r.destZh}"
                val ex = byBoundDest[key]
                if (ex == null || (r.serviceType == "1" && ex.serviceType != "1")) {
                    byBoundDest[key] = r
                }
            }
            byBoundDest.values.sortedWith(
                compareByDescending<BusRouteRecord> { it.routeKey == route.routeKey }
                    .thenBy { it.destZh }
            )
        }
    }

    // MARK: - Route / Stop Search for Pinned Routes
    fun routeRecord(routeKey: String): BusRouteRecord? {
        if (!hasLocalIndex) return null
        return SQLiteDatabase.openDatabase(dbFile.path, null, SQLiteDatabase.OPEN_READONLY).use { db ->
            db.rawQuery(
                "SELECT route_key, route_no, co_csv, bound_kmb, bound_ctb, service_type, orig_zh, dest_zh, journey_mins FROM routes WHERE route_key = ? LIMIT 1",
                arrayOf(routeKey)
            ).use { c ->
                if (c.moveToFirst()) parseRoute(c) else null
            }
        }
    }

    fun searchRoutes(query: String, limit: Int = 40): List<BusRouteRecord> {
        if (!hasLocalIndex) return emptyList()
        val trimmed = query.trim().uppercase(Locale.US)
        return SQLiteDatabase.openDatabase(dbFile.path, null, SQLiteDatabase.OPEN_READONLY).use { db ->
            val list = mutableListOf<BusRouteRecord>()
            val cursor = if (trimmed.isEmpty()) {
                db.rawQuery(
                    "SELECT route_key, route_no, co_csv, bound_kmb, bound_ctb, service_type, orig_zh, dest_zh, journey_mins FROM routes WHERE service_type = '1' ORDER BY LENGTH(route_no), route_no LIMIT ?",
                    arrayOf(limit.toString())
                )
            } else {
                val contains = "%$trimmed%"
                val prefix = "$trimmed%"
                db.rawQuery(
                    """
                    SELECT route_key, route_no, co_csv, bound_kmb, bound_ctb, service_type, orig_zh, dest_zh, journey_mins
                    FROM routes
                    WHERE UPPER(route_no) LIKE ? OR orig_zh LIKE ? OR dest_zh LIKE ?
                    ORDER BY CASE WHEN UPPER(route_no) = ? THEN 0 WHEN UPPER(route_no) LIKE ? THEN 1 ELSE 2 END,
                             LENGTH(route_no), route_no, service_type
                    LIMIT ?
                    """.trimIndent(),
                    arrayOf(contains, contains, contains, trimmed, prefix, limit.toString())
                )
            }
            cursor.use { c ->
                while (c.moveToNext()) list.add(parseRoute(c))
            }
            list
        }
    }

    fun stopsForRoute(route: BusRouteRecord): List<RouteStopOption> {
        if (!hasLocalIndex) return emptyList()
        return SQLiteDatabase.openDatabase(dbFile.path, null, SQLiteDatabase.OPEN_READONLY).use { db ->
            fun loadCo(co: BusOperator): List<Pair<Int, BusStopRecord>> {
                val res = mutableListOf<Pair<Int, BusStopRecord>>()
                db.rawQuery(
                    """
                    SELECT rs.seq, s.id, s.name_zh, s.name_en, s.lat, s.lng
                    FROM route_stops rs
                    JOIN stops s ON s.id = rs.stop_id
                    WHERE rs.route_key = ? AND rs.co = ?
                    ORDER BY rs.seq ASC
                    """.trimIndent(),
                    arrayOf(route.routeKey, co.rawKey)
                ).use { c ->
                    while (c.moveToNext()) {
                        res.add(
                            c.getInt(0) to BusStopRecord(
                                id = c.getString(1),
                                nameZh = c.getString(2),
                                nameEn = c.getString(3),
                                lat = c.getDouble(4),
                                lng = c.getDouble(5)
                            )
                        )
                    }
                }
                return res
            }

            val kmbStops = if (route.operators.contains(BusOperator.KMB)) loadCo(BusOperator.KMB) else emptyList()
            val ctbStops = if (route.operators.contains(BusOperator.CTB)) loadCo(BusOperator.CTB) else emptyList()

            if (kmbStops.isNotEmpty()) {
                kmbStops.map { (seq, stop) ->
                    val nearestCtb = ctbStops.minByOrNull { stop.point.distanceMetersTo(it.second.point) }
                    val ctbId = if (nearestCtb != null && stop.point.distanceMetersTo(nearestCtb.second.point) <= 150.0) {
                        nearestCtb.second.id
                    } else null
                    RouteStopOption(seq, stop, stop.id, ctbId)
                }
            } else {
                ctbStops.map { (seq, stop) -> RouteStopOption(seq, stop, null, stop.id) }
            }
        }
    }

    fun findRoutesNearStop(
        point: GeoPoint,
        radiusMeters: Double = 250.0,
        destinationPoint: GeoPoint? = null,
        excludeRouteNo: String? = null,
        limit: Int = 40
    ): List<TransferRouteSuggestion> {
        if (!hasLocalIndex) return emptyList()
        return SQLiteDatabase.openDatabase(dbFile.path, null, SQLiteDatabase.OPEN_READONLY).use { db ->
            val nearby = queryNearbyStops(db, point, radiusMeters)
            if (nearby.isEmpty()) return@use emptyList()

            val stopMap = nearby.associateBy { it.id }
            val idsSql = nearby.joinToString(",") { "'${it.id.replace("'", "''")}'" }

            data class BestBoard(val route: BusRouteRecord, val stop: BusStopRecord, val seq: Int, val dist: Double)
            val bestByKey = mutableMapOf<String, BestBoard>()
            val kmbByKey = mutableMapOf<String, String>()
            val ctbByKey = mutableMapOf<String, String>()

            db.rawQuery(
                """
                SELECT r.route_key, r.route_no, r.co_csv, r.bound_kmb, r.bound_ctb,
                       r.service_type, r.orig_zh, r.dest_zh, r.journey_mins,
                       rs.co, rs.stop_id, rs.seq,
                       (SELECT COUNT(*) FROM route_stops c WHERE c.route_key = r.route_key AND c.co = rs.co) AS total_stops
                FROM route_stops rs
                JOIN routes r ON r.route_key = rs.route_key
                WHERE rs.stop_id IN ($idsSql)
                """.trimIndent(),
                null
            ).use { c ->
                while (c.moveToNext()) {
                    val routeNo = c.getString(1)
                    if (excludeRouteNo != null && routeNo.equals(excludeRouteNo, ignoreCase = true)) continue
                    val seq = c.getInt(11)
                    val total = max(2, c.getInt(12))
                    if (seq >= total) continue
                    val sid = c.getString(10)
                    val stop = stopMap[sid] ?: continue
                    val dist = point.distanceMetersTo(stop.point)
                    val rKey = c.getString(0)
                    val coStr = c.getString(9)
                    if (coStr == "kmb") kmbByKey[rKey] = sid
                    if (coStr == "ctb") ctbByKey[rKey] = sid
                    val existing = bestByKey[rKey]
                    if (existing != null && existing.dist <= dist) continue
                    bestByKey[rKey] = BestBoard(parseRoute(c), stop, seq, dist)
                }
            }

            val reachesDest = mutableSetOf<String>()
            if (destinationPoint != null && bestByKey.isNotEmpty()) {
                val destStops = queryNearbyStops(db, destinationPoint, 800.0)
                if (destStops.isNotEmpty()) {
                    val dIds = destStops.joinToString(",") { "'${it.id.replace("'", "''")}'" }
                    val rKeys = bestByKey.keys.joinToString(",") { "'${it.replace("'", "''")}'" }
                    db.rawQuery(
                        "SELECT route_key, MAX(seq) FROM route_stops WHERE route_key IN ($rKeys) AND stop_id IN ($dIds) GROUP BY route_key",
                        null
                    ).use { c ->
                        while (c.moveToNext()) {
                            val rk = c.getString(0)
                            val maxSeq = c.getInt(1)
                            val b = bestByKey[rk]
                            if (b != null && maxSeq > b.seq) reachesDest.add(rk)
                        }
                    }
                }
            }

            bestByKey.values.map { item ->
                TransferRouteSuggestion(
                    route = item.route,
                    nearestBoardStop = RouteStopOption(
                        seq = item.seq,
                        stop = item.stop,
                        kmbStopID = kmbByKey[item.route.routeKey],
                        ctbStopID = ctbByKey[item.route.routeKey]
                    ),
                    distanceFromTransferMeters = item.dist,
                    reachesDestination = reachesDest.contains(item.route.routeKey)
                )
            }.sortedWith(
                compareByDescending<TransferRouteSuggestion> { it.reachesDestination }
                    .thenBy { (it.distanceFromTransferMeters / 40.0).toInt() }
                    .thenBy { it.route.routeNo.length }
                    .thenBy { it.route.routeNo }
            ).take(limit)
        }
    }

    // MARK: - Direct & 1-Transfer Spatial Routing
    fun findDirectRoutes(
        origin: GeoPoint,
        destination: GeoPoint,
        radiusMeters: Double,
        blockedRoutes: Set<String>
    ): List<DirectRouteMatch> {
        if (!hasLocalIndex) return emptyList()
        return SQLiteDatabase.openDatabase(dbFile.path, null, SQLiteDatabase.OPEN_READONLY).use { db ->
            val originStops = queryNearbyStops(db, origin, radiusMeters)
            val destStops = queryNearbyStops(db, destination, radiusMeters)
            if (originStops.isEmpty() || destStops.isEmpty()) return@use emptyList()

            val originMap = originStops.associateBy { it.id }
            val destMap = destStops.associateBy { it.id }
            val oSql = originStops.joinToString(",") { "'${it.id.replace("'", "''")}'" }
            val dSql = destStops.joinToString(",") { "'${it.id.replace("'", "''")}'" }

            data class RawPair(
                val route: BusRouteRecord,
                val co: BusOperator,
                val bStop: BusStopRecord,
                val aStop: BusStopRecord,
                val stopsBetween: Int,
                val totalStops: Int,
                val walkDist: Double,
                val fare: Double?
            )

            val grouped = mutableMapOf<String, MutableList<RawPair>>()
            db.rawQuery(
                """
                SELECT r.route_key, r.route_no, r.co_csv, r.bound_kmb, r.bound_ctb,
                       r.service_type, r.orig_zh, r.dest_zh, r.journey_mins,
                       b.co, b.stop_id, b.seq, a.stop_id, a.seq,
                       (SELECT COUNT(*) FROM route_stops rs WHERE rs.route_key = r.route_key AND rs.co = b.co) AS total_stops,
                       b.fare
                FROM route_stops b
                JOIN route_stops a ON b.route_key = a.route_key AND b.co = a.co AND b.seq < a.seq
                JOIN routes r ON r.route_key = b.route_key
                WHERE b.stop_id IN ($oSql) AND a.stop_id IN ($dSql)
                """.trimIndent(),
                null
            ).use { c ->
                while (c.moveToNext()) {
                    val routeNo = c.getString(1)
                    if (blockedRoutes.contains(routeNo.uppercase(Locale.US))) continue
                    if (BusRouteFilter.isNonCommuterRoute(routeNo)) continue
                    val co = BusOperator.fromRaw(c.getString(9)) ?: continue
                    val bStop = originMap[c.getString(10)] ?: continue
                    val aStop = destMap[c.getString(12)] ?: continue
                    val bSeq = c.getInt(11)
                    val aSeq = c.getInt(13)
                    val total = max(2, c.getInt(14))
                    val fare = if (c.isNull(15)) null else c.getDouble(15)
                    val route = parseRoute(c)
                    val walk = origin.distanceMetersTo(bStop.point) + destination.distanceMetersTo(aStop.point)
                    grouped.getOrPut(route.routeKey) { mutableListOf() }.add(
                        RawPair(route, co, bStop, aStop, max(1, aSeq - bSeq), total, walk, fare)
                    )
                }
            }

            // Deduplicate by (routeNo, bound, serviceType) BEFORE fetching ETAs so special departures (serviceType != "1")
            // NEVER overwrite the all-day main service ("1") before live ETAs are compared!
            val straightOrigDest = origin.distanceMetersTo(destination)
            val maxDirectPolyline = straightOrigDest * 2.2 + 1500.0

            val deduped = mutableMapOf<String, DirectRouteMatch>()
            for ((_, pairs) in grouped) {
                val best = pairs.minByOrNull { it.walkDist } ?: continue
                val bestKmb = pairs.filter { it.co == BusOperator.KMB }.minByOrNull { it.walkDist }
                val bestCtb = pairs.filter { it.co == BusOperator.CTB }.minByOrNull { it.walkDist }
                val match = DirectRouteMatch(
                    route = best.route,
                    boardingStop = best.bStop,
                    alightingStop = best.aStop,
                    kmbBoardingStopID = bestKmb?.bStop?.id,
                    ctbBoardingStopID = bestCtb?.bStop?.id,
                    stopsBetween = best.stopsBetween,
                    totalRouteStops = best.totalStops,
                    fareHKD = best.fare
                )
                val bound = match.route.boundKMB ?: match.route.boundCTB ?: ""
                val key = "${match.route.routeNo.uppercase(Locale.US)}|$bound|${match.route.serviceType}"
                val walkSum = origin.distanceMetersTo(match.boardingStop.point) +
                    destination.distanceMetersTo(match.alightingStop.point)
                val prev = deduped[key]
                if (prev == null) {
                    deduped[key] = match
                } else {
                    val prevWalk = origin.distanceMetersTo(prev.boardingStop.point) +
                        destination.distanceMetersTo(prev.alightingStop.point)
                    if (walkSum < prevWalk) {
                        deduped[key] = match
                    }
                }
            }

            // Direct-route polyline detour sanity check: drop massive circular/looping routes
            deduped.values.filter { match ->
                if (match.stopsBetween < 10) return@filter true
                val poly = polylineDistanceMeters(
                    db = db,
                    routeKey = match.route.routeKey,
                    co = match.route.operators.firstOrNull()?.rawKey ?: "kmb",
                    boardingStopID = match.boardingStop.id,
                    alightingStopID = match.alightingStop.id
                )
                poly == null || poly <= maxDirectPolyline
            }
        }
    }

    private fun polylineDistanceMeters(
        db: SQLiteDatabase,
        routeKey: String,
        co: String,
        boardingStopID: String,
        alightingStopID: String
    ): Double? {
        var started = false
        var prev: GeoPoint? = null
        var total = 0.0
        db.rawQuery(
            """
            SELECT s.id, s.lat, s.lng
            FROM route_stops rs
            JOIN stops s ON s.id = rs.stop_id
            WHERE rs.route_key = ? AND rs.co = ?
            ORDER BY rs.seq ASC
            """.trimIndent(),
            arrayOf(routeKey, co)
        ).use { c ->
            while (c.moveToNext()) {
                val sid = c.getString(0)
                val pt = GeoPoint(c.getDouble(1), c.getDouble(2))
                if (!started) {
                    if (sid == boardingStopID) {
                        started = true
                        prev = pt
                    }
                    continue
                }
                prev?.let { total += it.distanceMetersTo(pt) }
                prev = pt
                if (sid == alightingStopID) return total
            }
        }
        return null
    }

    fun findOneTransferRoutes(
        origin: GeoPoint,
        destination: GeoPoint,
        radiusMeters: Double,
        blockedRoutes: Set<String>,
        maxResults: Int = 6
    ): List<TransferRouteMatch> {
        if (!hasLocalIndex) return emptyList()
        return SQLiteDatabase.openDatabase(dbFile.path, null, SQLiteDatabase.OPEN_READONLY).use { db ->
            val originStops = queryNearbyStops(db, origin, radiusMeters)
            val destStops = queryNearbyStops(db, destination, radiusMeters)
            if (originStops.isEmpty() || destStops.isEmpty()) return@use emptyList()

            val originMap = originStops.associateBy { it.id }
            val destMap = destStops.associateBy { it.id }
            val directDist = origin.distanceMetersTo(destination)
            val maxDetourDist = directDist * 1.45 + 800.0
            val isAirportTrip = BusRouteFilter.isInAirportZone(origin) || BusRouteFilter.isInAirportZone(destination)

            data class Leg1Board(
                val route: BusRouteRecord, val co: BusOperator, val boardStop: BusStopRecord,
                val boardSeq: Int, val totalStops: Int, val walkMeters: Double
            )
            data class Leg2Alight(
                val route: BusRouteRecord, val co: BusOperator, val alightStop: BusStopRecord,
                val alightSeq: Int, val totalStops: Int, val walkMeters: Double
            )

            val oSql = originStops.joinToString(",") { "'${it.id.replace("'", "''")}'" }
            val leg1Map = mutableMapOf<String, Leg1Board>()
            val kmbBoardMap = mutableMapOf<String, String>()
            val ctbBoardMap = mutableMapOf<String, String>()

            db.rawQuery(
                """
                SELECT r.route_key, r.route_no, r.co_csv, r.bound_kmb, r.bound_ctb,
                       r.service_type, r.orig_zh, r.dest_zh, r.journey_mins,
                       rs.co, rs.stop_id, rs.seq,
                       (SELECT COUNT(*) FROM route_stops c WHERE c.route_key = r.route_key AND c.co = rs.co) AS total_stops
                FROM route_stops rs JOIN routes r ON r.route_key = rs.route_key
                WHERE rs.stop_id IN ($oSql)
                """.trimIndent(),
                null
            ).use { c ->
                while (c.moveToNext()) {
                    val rNo = c.getString(1)
                    if (blockedRoutes.contains(rNo.uppercase(Locale.US))) continue
                    if (BusRouteFilter.isNonCommuterRoute(rNo)) continue
                    if (!isAirportTrip && BusRouteFilter.isAirportRoute(rNo)) continue
                    val co = BusOperator.fromRaw(c.getString(9)) ?: continue
                    val sid = c.getString(10)
                    val stop = originMap[sid] ?: continue
                    val seq = c.getInt(11)
                    val total = max(2, c.getInt(12))
                    if (seq >= total) continue
                    val rKey = c.getString(0)
                    val walk = origin.distanceMetersTo(stop.point)
                    val key = "$rKey|${co.rawKey}"
                    val ex = leg1Map[key]
                    if (ex != null && ex.walkMeters <= walk) continue
                    leg1Map[key] = Leg1Board(parseRoute(c), co, stop, seq, total, walk)
                    if (co == BusOperator.KMB) kmbBoardMap[rKey] = sid
                    if (co == BusOperator.CTB) ctbBoardMap[rKey] = sid
                }
            }

            val dSql = destStops.joinToString(",") { "'${it.id.replace("'", "''")}'" }
            val leg2Map = mutableMapOf<String, Leg2Alight>()
            db.rawQuery(
                """
                SELECT r.route_key, r.route_no, r.co_csv, r.bound_kmb, r.bound_ctb,
                       r.service_type, r.orig_zh, r.dest_zh, r.journey_mins,
                       rs.co, rs.stop_id, rs.seq,
                       (SELECT COUNT(*) FROM route_stops c WHERE c.route_key = r.route_key AND c.co = rs.co) AS total_stops
                FROM route_stops rs JOIN routes r ON r.route_key = rs.route_key
                WHERE rs.stop_id IN ($dSql)
                """.trimIndent(),
                null
            ).use { c ->
                while (c.moveToNext()) {
                    val rNo = c.getString(1)
                    if (blockedRoutes.contains(rNo.uppercase(Locale.US))) continue
                    if (BusRouteFilter.isNonCommuterRoute(rNo)) continue
                    if (!isAirportTrip && BusRouteFilter.isAirportRoute(rNo)) continue
                    val co = BusOperator.fromRaw(c.getString(9)) ?: continue
                    val sid = c.getString(10)
                    val stop = destMap[sid] ?: continue
                    val seq = c.getInt(11)
                    val total = max(2, c.getInt(12))
                    if (seq <= 1) continue
                    val rKey = c.getString(0)
                    val walk = destination.distanceMetersTo(stop.point)
                    val key = "$rKey|${co.rawKey}"
                    val ex = leg2Map[key]
                    if (ex != null && ex.walkMeters <= walk) continue
                    leg2Map[key] = Leg2Alight(parseRoute(c), co, stop, seq, total, walk)
                }
            }

            if (leg1Map.isEmpty() || leg2Map.isEmpty()) return@use emptyList()

            // Deduplicate by (routeNo, bound) preferring serviceType == "1" so special morning branches
            // never crowd out all-day trunk lines (e.g. 961, 788); cap at 45 for both App and Widget.
            val maxLegCandidates = 45
            val leg1List = leg1Map.values
                .groupBy { "${it.route.routeNo.uppercase(Locale.US)}|${it.route.boundKMB ?: it.route.boundCTB ?: ""}" }
                .values
                .map { group ->
                    group.reduce { a, b ->
                        when {
                            a.route.serviceType != b.route.serviceType -> if (a.route.serviceType == "1") a else b
                            a.walkMeters <= b.walkMeters -> a
                            else -> b
                        }
                    }
                }
                .sortedWith { lhs, rhs ->
                    if (lhs.route.serviceType != rhs.route.serviceType && abs(lhs.walkMeters - rhs.walkMeters) < 150.0) {
                        if (lhs.route.serviceType == "1") -1 else 1
                    } else {
                        lhs.walkMeters.compareTo(rhs.walkMeters)
                    }
                }
                .take(maxLegCandidates)

            val leg2List = leg2Map.values
                .groupBy { "${it.route.routeNo.uppercase(Locale.US)}|${it.route.boundKMB ?: it.route.boundCTB ?: ""}" }
                .values
                .map { group ->
                    group.reduce { a, b ->
                        when {
                            a.route.serviceType != b.route.serviceType -> if (a.route.serviceType == "1") a else b
                            a.walkMeters <= b.walkMeters -> a
                            else -> b
                        }
                    }
                }
                .sortedWith { lhs, rhs ->
                    if (lhs.route.serviceType != rhs.route.serviceType && abs(lhs.walkMeters - rhs.walkMeters) < 150.0) {
                        if (lhs.route.serviceType == "1") -1 else 1
                    } else {
                        lhs.walkMeters.compareTo(rhs.walkMeters)
                    }
                }
                .take(maxLegCandidates)

            data class GridKey(val gx: Int, val gy: Int)
            fun gridKey(lat: Double, lng: Double) = GridKey(floor(lat / 0.0018).toInt(), floor(lng / 0.0019).toInt())
            data class Leg2Node(val leg2: Leg2Alight, val stop: BusStopRecord, val stopsBetween: Int)

            val leg2Lookup = leg2List.associateBy { "${it.route.routeKey}|${it.co.rawKey}" }
            val l2KeysSql = leg2List.joinToString(",") { "'${it.route.routeKey.replace("'", "''")}'" }
            val grid = mutableMapOf<GridKey, MutableList<Leg2Node>>()

            db.rawQuery(
                """
                SELECT rs.route_key, rs.co, rs.seq, s.id, s.name_zh, s.name_en, s.lat, s.lng
                FROM route_stops rs JOIN stops s ON s.id = rs.stop_id
                WHERE rs.route_key IN ($l2KeysSql)
                """.trimIndent(),
                null
            ).use { c ->
                while (c.moveToNext()) {
                    val l2 = leg2Lookup["${c.getString(0)}|${c.getString(1)}"] ?: continue
                    val seq = c.getInt(2)
                    if (seq >= l2.alightSeq) continue
                    val stop = BusStopRecord(c.getString(3), c.getString(4), c.getString(5), c.getDouble(6), c.getDouble(7))
                    grid.getOrPut(gridKey(stop.lat, stop.lng)) { mutableListOf() }
                        .add(Leg2Node(l2, stop, l2.alightSeq - seq))
                }
            }

            val leg1Lookup = leg1List.associateBy { "${it.route.routeKey}|${it.co.rawKey}" }
            val l1KeysSql = leg1List.joinToString(",") { "'${it.route.routeKey.replace("'", "''")}'" }
            val bestByPair = mutableMapOf<String, Pair<Double, TransferRouteMatch>>()

            db.rawQuery(
                """
                SELECT rs.route_key, rs.co, rs.seq, s.id, s.name_zh, s.name_en, s.lat, s.lng
                FROM route_stops rs JOIN stops s ON s.id = rs.stop_id
                WHERE rs.route_key IN ($l1KeysSql)
                """.trimIndent(),
                null
            ).use { c ->
                while (c.moveToNext()) {
                    val l1 = leg1Lookup["${c.getString(0)}|${c.getString(1)}"] ?: continue
                    val seq = c.getInt(2)
                    if (seq <= l1.boardSeq) continue
                    val t1Stop = BusStopRecord(c.getString(3), c.getString(4), c.getString(5), c.getDouble(6), c.getDouble(7))
                    val dOrigToT1 = origin.distanceMetersTo(t1Stop.point)
                    if (dOrigToT1 < 350.0) continue

                    val base = gridKey(t1Stop.lat, t1Stop.lng)
                    for (dx in -1..1) {
                        for (dy in -1..1) {
                            val nodes = grid[GridKey(base.gx + dx, base.gy + dy)] ?: continue
                            for (node in nodes) {
                                if (node.leg2.route.routeNo == l1.route.routeNo) continue
                                val transferWalk = if (t1Stop.id == node.stop.id) 0.0 else t1Stop.point.distanceMetersTo(node.stop.point)
                                if (transferWalk > 250.0) continue
                                val dT2ToDest = node.stop.point.distanceMetersTo(destination)
                                if (dT2ToDest < 350.0) continue
                                if (dT2ToDest >= directDist) continue
                                if (dOrigToT1 + dT2ToDest > maxDetourDist) continue

                                val stops1 = seq - l1.boardSeq
                                val stops2 = node.stopsBetween
                                if (stops1 + stops2 > 36) continue
                                val score = l1.walkMeters * 2.2 + transferWalk * 3.0 + node.leg2.walkMeters * 2.2 +
                                    (stops1 + stops2) * 190.0 + (dOrigToT1 + dT2ToDest) * 0.45

                                val pairKey = "${l1.route.routeNo.uppercase(Locale.US)}|${l1.route.serviceType}->${node.leg2.route.routeNo.uppercase(Locale.US)}|${node.leg2.route.serviceType}"
                                val ex = bestByPair[pairKey]
                                if (ex != null && ex.first <= score) continue

                                val firstMatch = DirectRouteMatch(
                                    route = l1.route,
                                    boardingStop = l1.boardStop,
                                    alightingStop = t1Stop,
                                    kmbBoardingStopID = kmbBoardMap[l1.route.routeKey],
                                    ctbBoardingStopID = ctbBoardMap[l1.route.routeKey],
                                    stopsBetween = stops1,
                                    totalRouteStops = l1.totalStops
                                )
                                bestByPair[pairKey] = score to TransferRouteMatch(
                                    firstLeg = firstMatch,
                                    secondRoute = node.leg2.route,
                                    transferAlightStop = t1Stop,
                                    transferBoardStop = node.stop,
                                    secondKMBBoardStopID = if (node.leg2.co == BusOperator.KMB) node.stop.id else null,
                                    secondCTBBoardStopID = if (node.leg2.co == BusOperator.CTB) node.stop.id else null,
                                    finalAlightStop = node.leg2.alightStop,
                                    transferWalkMeters = transferWalk,
                                    secondStopsBetween = stops2,
                                    secondTotalRouteStops = node.leg2.totalStops
                                )
                            }
                        }
                    }
                }
            }

            // Diversity-quota selection: max 2 slots per Leg-1 route and max 2 slots per Leg-2 route
            // so peak-only routes never crowd out all-day trunk transfers.
            val sortedAll = bestByPair.values.sortedBy { it.first }
            val selected = mutableListOf<TransferRouteMatch>()
            val leg1Counts = mutableMapOf<String, Int>()
            val leg2Counts = mutableMapOf<String, Int>()
            for ((_, match) in sortedAll) {
                if (selected.size >= maxResults) break
                val r1 = match.firstLeg.route.routeNo.uppercase(Locale.US)
                val r2 = match.secondRoute.routeNo.uppercase(Locale.US)
                if ((leg1Counts[r1] ?: 0) >= 2 || (leg2Counts[r2] ?: 0) >= 2) continue
                leg1Counts[r1] = (leg1Counts[r1] ?: 0) + 1
                leg2Counts[r2] = (leg2Counts[r2] ?: 0) + 1
                selected.add(match)
            }
            selected
        }
    }

    /// Finds ALL `serviceType` values for `(routeNo, bound)` passing BOTH `boardingStopID` and `alightingStopID`
    /// (`seq(alight) > seq(board)`). If `alightingStopID` is null, returns all `serviceType`s serving `boardingStopID`.
    fun serviceTypesServingSegment(
        routeNo: String,
        bound: String?,
        boardingStopID: String,
        alightingStopID: String?
    ): List<String> {
        if (!hasLocalIndex) return listOf("1")
        return SQLiteDatabase.openDatabase(dbFile.path, null, SQLiteDatabase.OPEN_READONLY).use { db ->
            val found = mutableListOf<String>()
            val bStr = bound ?: ""
            val cursor = if (alightingStopID != null) {
                db.rawQuery(
                    """
                    SELECT DISTINCT r.service_type
                    FROM routes r
                    JOIN route_stops b ON b.route_key = r.route_key AND b.stop_id = ?
                    JOIN route_stops a ON a.route_key = r.route_key AND a.co = b.co AND a.stop_id = ? AND a.seq > b.seq
                    WHERE UPPER(r.route_no) = UPPER(?)
                      AND (? = '' OR r.bound_kmb = ? OR r.bound_ctb = ?)
                    """.trimIndent(),
                    arrayOf(boardingStopID, alightingStopID, routeNo, bStr, bStr, bStr)
                )
            } else {
                db.rawQuery(
                    """
                    SELECT DISTINCT r.service_type
                    FROM routes r
                    JOIN route_stops b ON b.route_key = r.route_key AND b.stop_id = ?
                    WHERE UPPER(r.route_no) = UPPER(?)
                      AND (? = '' OR r.bound_kmb = ? OR r.bound_ctb = ?)
                    """.trimIndent(),
                    arrayOf(boardingStopID, routeNo, bStr, bStr, bStr)
                )
            }
            cursor.use { c ->
                while (c.moveToNext()) {
                    val st = c.getString(0)
                    if (!st.isNullOrEmpty() && !found.contains(st)) found.add(st)
                }
            }
            if (found.isEmpty()) listOf("1")
            else found.sortedWith { a, b ->
                when {
                    a == "1" && b != "1" -> -1
                    b == "1" && a != "1" -> 1
                    else -> a.compareTo(b)
                }
            }
        }
    }

    private fun queryNearbyStops(db: SQLiteDatabase, center: GeoPoint, radiusMeters: Double): List<BusStopRecord> {
        val latDelta = (radiusMeters / 111_000.0) * 1.15
        val lngDelta = (radiusMeters / 100_000.0) * 1.15
        val list = mutableListOf<BusStopRecord>()
        db.rawQuery(
            "SELECT id, name_zh, name_en, lat, lng FROM stops WHERE lat BETWEEN ? AND ? AND lng BETWEEN ? AND ?",
            arrayOf(
                (center.latitude - latDelta).toString(),
                (center.latitude + latDelta).toString(),
                (center.longitude - lngDelta).toString(),
                (center.longitude + lngDelta).toString()
            )
        ).use { c ->
            while (c.moveToNext()) {
                val stop = BusStopRecord(c.getString(0), c.getString(1), c.getString(2), c.getDouble(3), c.getDouble(4))
                if (center.distanceMetersTo(stop.point) <= radiusMeters) {
                    list.add(stop)
                }
            }
        }
        return list
    }

    private fun parseRoute(c: Cursor): BusRouteRecord {
        val operators = c.getString(2).split(",").mapNotNull { BusOperator.fromRaw(it) }
        return BusRouteRecord(
            routeKey = c.getString(0),
            routeNo = c.getString(1),
            operators = operators,
            boundKMB = if (c.isNull(3)) null else c.getString(3),
            boundCTB = if (c.isNull(4)) null else c.getString(4),
            serviceType = c.getString(5),
            origZh = c.getString(6),
            destZh = c.getString(7),
            journeyMinutes = if (c.isNull(8)) null else c.getDouble(8)
        )
    }
}
