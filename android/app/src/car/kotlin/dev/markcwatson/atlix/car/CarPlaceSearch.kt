package dev.markcwatson.atlix.car

import android.content.Context
import android.os.Handler
import android.os.Looper
import org.json.JSONObject
import java.io.IOException
import java.net.HttpURLConnection
import java.net.SocketTimeoutException
import java.net.URL
import java.net.URLEncoder
import java.net.UnknownHostException
import java.util.Locale
import java.util.concurrent.Executors

data class CarPlaceResult(
    val id: String,
    val name: String,
    val subtitle: String,
    val pos: LatLon,
    val isSavedWaypoint: Boolean = false,
) {
    fun toTarget(): CarTarget = CarTarget(id = id, name = name, pos = pos)
}

sealed class CarPlaceSearchOutcome {
    data class Success(val results: List<CarPlaceResult>) : CarPlaceSearchOutcome()
    data class Failure(val message: String, val offline: Boolean = false) : CarPlaceSearchOutcome()
}

/**
 * Native place search (Mapbox Geocoding v5 + local saved waypoints) and
 * Mapbox Directions v5 fallback so Android Auto "Navigate to X" works
 * whether or not the phone UI / Flutter engine is running.
 */
object CarPlaceSearch {
    private val io = Executors.newCachedThreadPool()
    private val main = Handler(Looper.getMainLooper())
    private const val CONNECT_TIMEOUT_MS = 8_000
    private const val READ_TIMEOUT_MS = 10_000

    fun matchLocalWaypoints(
        query: String,
        snapshot: CarSnapshot,
        bias: LatLon?,
    ): List<CarPlaceResult> {
        val needle = query.trim().lowercase(Locale.US)
        if (needle.isEmpty()) return emptyList()
        val matches = mutableListOf<Pair<CarPlaceResult, Double>>()

        snapshot.camp?.let { camp ->
            val nameLow = camp.name.lowercase(Locale.US)
            if (nameLow.contains(needle) || needle.contains("camp") && nameLow.contains("camp") ||
                needle.contains("truck") && nameLow.contains("truck")
            ) {
                val d = bias?.let { CarGeo.distance(it, camp.pos) } ?: 0.0
                matches.add(
                    CarPlaceResult(
                        id = camp.id,
                        name = camp.name,
                        subtitle = "Saved Camp",
                        pos = camp.pos,
                        isSavedWaypoint = true,
                    ) to d
                )
            }
        }

        for (w in snapshot.waypoints) {
            if (w.name.lowercase(Locale.US).contains(needle) ||
                w.type.lowercase(Locale.US).contains(needle)
            ) {
                val d = bias?.let { CarGeo.distance(it, w.pos) } ?: 0.0
                matches.add(
                    CarPlaceResult(
                        id = w.id,
                        name = w.name.ifBlank { w.type.ifBlank { "Waypoint" } },
                        subtitle = w.type.ifBlank { "Saved Waypoint" },
                        pos = w.pos,
                        isSavedWaypoint = true,
                    ) to d
                )
            }
        }

        return matches.sortedBy { it.second }.map { it.first }
    }

    fun buildGeocodingUrl(
        query: String,
        token: String,
        bias: LatLon?,
        limit: Int = 6,
    ): String {
        val encoded = URLEncoder.encode(query.trim(), "UTF-8").replace("+", "%20")
        val sb = StringBuilder("https://api.mapbox.com/geocoding/v5/mapbox.places/")
            .append(encoded)
            .append(".json?limit=")
            .append(limit.coerceIn(1, 10))
            .append("&autocomplete=true")
        if (bias != null && bias.lat.isFinite() && bias.lon.isFinite()) {
            sb.append(String.format(Locale.US, "&proximity=%.6f,%.6f", bias.lon, bias.lat))
        }
        sb.append("&access_token=").append(URLEncoder.encode(token, "UTF-8"))
        return sb.toString()
    }

    fun parseGeocodingResponse(body: String): List<CarPlaceResult> {
        val root = runCatching { JSONObject(body) }.getOrNull() ?: return emptyList()
        val features = root.optJSONArray("features") ?: return emptyList()
        val out = mutableListOf<CarPlaceResult>()
        for (i in 0 until features.length()) {
            val f = features.optJSONObject(i) ?: continue
            val center = f.optJSONArray("center") ?: continue
            if (center.length() < 2) continue
            val lon = center.optDouble(0, Double.NaN)
            val lat = center.optDouble(1, Double.NaN)
            if (!lat.isFinite() || !lon.isFinite() || lat !in -90.0..90.0 || lon !in -180.0..180.0) {
                continue
            }
            val placeName = f.optString("place_name", "").trim()
            val text = f.optString("text", "").trim()
            val name = text.ifEmpty { placeName.substringBefore(',').trim() }.ifEmpty { continue }
            val subtitle = when {
                placeName.startsWith("$name, ") -> placeName.removePrefix("$name, ").trim()
                placeName.isNotEmpty() && !placeName.equals(name, ignoreCase = true) -> placeName
                else -> f.optJSONObject("properties")?.optString("address", "")?.trim().orEmpty()
            }
            val id = f.optString("id", "").ifBlank {
                String.format(Locale.US, "place_%.5f_%.5f", lat, lon)
            }
            out.add(CarPlaceResult(id = id, name = name, subtitle = subtitle, pos = LatLon(lat, lon)))
        }
        return out
    }

    fun searchSync(
        query: String,
        token: String,
        snapshot: CarSnapshot,
        bias: LatLon?,
        limit: Int = 6,
    ): CarPlaceSearchOutcome {
        val local = matchLocalWaypoints(query, snapshot, bias)
        if (token.isBlank()) {
            return if (local.isNotEmpty()) {
                CarPlaceSearchOutcome.Success(local.take(limit))
            } else {
                CarPlaceSearchOutcome.Failure("Place search is unavailable in this build.")
            }
        }
        val urlStr = buildGeocodingUrl(query, token, bias, limit)
        return try {
            val conn = (URL(urlStr).openConnection() as HttpURLConnection).apply {
                requestMethod = "GET"
                connectTimeout = CONNECT_TIMEOUT_MS
                readTimeout = READ_TIMEOUT_MS
                setRequestProperty("Accept", "application/json")
            }
            try {
                val code = conn.responseCode
                if (code != 200) {
                    return if (local.isNotEmpty()) {
                        CarPlaceSearchOutcome.Success(local.take(limit))
                    } else {
                        CarPlaceSearchOutcome.Failure("Couldn't search right now. Please try again.")
                    }
                }
                val body = conn.inputStream.bufferedReader(Charsets.UTF_8).use { it.readText() }
                val remote = parseGeocodingResponse(body)
                val merged = mutableListOf<CarPlaceResult>()
                merged.addAll(local)
                for (r in remote) {
                    val dup = merged.any {
                        it.name.equals(r.name, ignoreCase = true) && CarGeo.distance(it.pos, r.pos) < 50.0
                    }
                    if (!dup) merged.add(r)
                }
                CarPlaceSearchOutcome.Success(merged.take(limit.coerceAtLeast(1)))
            } finally {
                conn.disconnect()
            }
        } catch (e: UnknownHostException) {
            if (local.isNotEmpty()) CarPlaceSearchOutcome.Success(local.take(limit))
            else CarPlaceSearchOutcome.Failure("You appear to be offline. Check your connection and try again.", offline = true)
        } catch (e: SocketTimeoutException) {
            if (local.isNotEmpty()) CarPlaceSearchOutcome.Success(local.take(limit))
            else CarPlaceSearchOutcome.Failure("Search timed out. Check your connection and try again.", offline = true)
        } catch (e: IOException) {
            if (local.isNotEmpty()) CarPlaceSearchOutcome.Success(local.take(limit))
            else CarPlaceSearchOutcome.Failure("Can't search right now. Check your connection and try again.", offline = true)
        } catch (e: Exception) {
            if (local.isNotEmpty()) CarPlaceSearchOutcome.Success(local.take(limit))
            else CarPlaceSearchOutcome.Failure("Couldn't search right now. Please try again.")
        }
    }

    fun searchAsync(
        context: Context,
        query: String,
        bias: LatLon?,
        limit: Int,
        onResult: (CarPlaceSearchOutcome) -> Unit,
    ) {
        val token = runCatching {
            context.getString(dev.markcwatson.atlix.R.string.atlix_car_mapbox_token)
        }.getOrDefault("")
        val snap = CarBridge.snapshot
        io.execute {
            val outcome = searchSync(query, token, snap, bias, limit)
            main.post { onResult(outcome) }
        }
    }

    /** Native Mapbox Directions v5 fallback when the phone app / Flutter engine isn't running. */
    fun fetchDirectionsAsync(
        token: String,
        target: CarTarget,
        from: LatLon,
        onResult: (CarRouteData?) -> Unit,
    ) {
        if (token.isBlank()) {
            main.post { onResult(null) }
            return
        }
        io.execute {
            val route = fetchDirectionsSync(token, target, from)
            main.post { onResult(route) }
        }
    }

    private const val MAX_ROAD_SNAP_M = 5000.0

    private class Reply(val status: Int, val body: String?, val networkError: Boolean) {
        val code: String?
            get() = try { body?.let { JSONObject(it).optString("code") } } catch (_: Exception) { null }
        val transient: Boolean
            get() = networkError || status >= 500 || status == 429
    }

    // Each native lookup has its own deadline, matching the Flutter lookup,
    // so a retry and a nearest-road fallback finish before the car's 20 s timeout.
    private const val LOOKUP_BUDGET_MS = 18_000L
    private const val ATTEMPT_BUDGET_MS = 9_000L
    private val deadlineTimer = Executors.newSingleThreadScheduledExecutor { task ->
        Thread(task, "atlix-car-directions-deadline").apply { isDaemon = true }
    }

    private fun get(urlStr: String, deadline: Long): Reply {
        val remaining = deadline - System.nanoTime() / 1_000_000L
        if (remaining <= 0) return Reply(0, null, true)
        val attemptMs = minOf(remaining, ATTEMPT_BUDGET_MS).toInt().coerceAtLeast(1)
        return try {
            val conn = (URL(urlStr).openConnection() as HttpURLConnection).apply {
                requestMethod = "GET"
                connectTimeout = minOf(CONNECT_TIMEOUT_MS, attemptMs)
                readTimeout = minOf(READ_TIMEOUT_MS, attemptMs)
            }
            val expired = java.util.concurrent.atomic.AtomicBoolean(false)
            val timer = deadlineTimer.schedule(Runnable {
                expired.set(true)
                conn.disconnect()
            }, attemptMs.toLong(), java.util.concurrent.TimeUnit.MILLISECONDS)
            try {
                val status = conn.responseCode
                val stream = if (status == 200) conn.inputStream else conn.errorStream
                val body = stream?.bufferedReader(Charsets.UTF_8)?.use { it.readText() }
                if (expired.get()) Reply(0, null, true) else Reply(status, body, false)
            } finally {
                timer.cancel(false)
                conn.disconnect()
            }
        } catch (_: Exception) {
            Reply(0, null, true)
        }
    }

    /** GET with one retry on a transient failure (network, timeout, 5xx). */
    private fun getWithRetry(urlStr: String, deadline: Long): Reply {
        val first = get(urlStr, deadline)
        if (!first.transient) return first
        if (System.nanoTime() / 1_000_000L >= deadline) return first
        return get(urlStr, deadline)
    }

    private fun directionsUrl(token: String, profile: String, from: LatLon, to: LatLon, steps: Boolean) =
        String.format(
            Locale.US,
            "https://api.mapbox.com/directions/v5/mapbox/%s/%.6f,%.6f;%.6f,%.6f?geometries=geojson&overview=full&steps=%s&alternatives=false&radiuses=unlimited;unlimited&access_token=%s",
            profile, from.lon, from.lat, to.lon, to.lat, if (steps) "true" else "false",
            URLEncoder.encode(token, "UTF-8"),
        )

    /** Nearest routable road point to [p]: a route from p to itself snaps onto the road network. */
    private fun nearestRoad(token: String, p: LatLon, deadline: Long): Pair<LatLon, Double>? {
        val r = getWithRetry(directionsUrl(token, "driving", p, p, false), deadline)
        if (r.status != 200 || r.code != "Ok") return null
        return try {
            val w = JSONObject(r.body!!).optJSONArray("waypoints")?.optJSONObject(0) ?: return null
            val loc = w.optJSONArray("location") ?: return null
            Pair(LatLon(loc.getDouble(1), loc.getDouble(0)), w.optDouble("distance", Double.MAX_VALUE))
        } catch (_: Exception) { null }
    }

    /**
     * Same rules as lookupRoadRoute in lib/services/road_route_lookup.dart:
     * retry transient failures once; on NoSegment / NoRoute route to the
     * nearest road point and keep the off-road leg; straight line (null)
     * only offline or when no road is within 5 km.
     */
    fun fetchDirectionsSync(token: String, target: CarTarget, from: LatLon): CarRouteData? {
        if (token.isBlank()) return null
        val deadline = System.nanoTime() / 1_000_000L + LOOKUP_BUDGET_MS
        val profiles = listOf("driving-traffic", "driving")
        var noSegment = false
        var noRoute = false
        for (profile in profiles) {
            val r = getWithRetry(directionsUrl(token, profile, from, target.pos, true), deadline)
            if (r.networkError) return null
            if (r.status == 429) return null
            if (r.status != 200) continue
            if (r.code == "Ok") {
                val parsed = parseMapboxDirectionsResponse(r.body!!, target.id, target.pos) ?: continue
                return if (parsed.offRoadMeters > MAX_ROAD_SNAP_M) null else parsed
            }
            if (r.code == "NoSegment") noSegment = true
            if (r.code == "NoRoute") noRoute = true
        }
        if (!noSegment && !noRoute) return null
        val snap = nearestRoad(token, target.pos, deadline) ?: return null
        if (snap.second > MAX_ROAD_SNAP_M) return null
        for (profile in profiles) {
            val r = getWithRetry(directionsUrl(token, profile, from, snap.first, true), deadline)
            if (r.networkError) return null
            if (r.status == 200 && r.code == "Ok") {
                val parsed = parseMapboxDirectionsResponse(r.body!!, target.id, target.pos) ?: continue
                return if (parsed.offRoadMeters > MAX_ROAD_SNAP_M) null else parsed
            }
        }
        return null
    }

    fun parseMapboxDirectionsResponse(body: String, targetId: String, targetPos: LatLon): CarRouteData? {
        val root = runCatching { JSONObject(body) }.getOrNull() ?: return null
        if (root.optString("code") != "Ok") return null
        val routes = root.optJSONArray("routes") ?: return null
        if (routes.length() == 0) return null
        val r = routes.optJSONObject(0) ?: return null
        val coords = r.optJSONObject("geometry")?.optJSONArray("coordinates") ?: return null
        val geometry = mutableListOf<LatLon>()
        for (i in 0 until coords.length()) {
            val pt = coords.optJSONArray(i) ?: continue
            if (pt.length() < 2) continue
            val lon = pt.optDouble(0, Double.NaN)
            val lat = pt.optDouble(1, Double.NaN)
            if (lat.isFinite() && lon.isFinite()) geometry.add(LatLon(lat, lon))
        }
        if (geometry.isEmpty()) return null
        val steps = mutableListOf<CarStep>()
        val legs = r.optJSONArray("legs")
        if (legs != null) {
            for (li in 0 until legs.length()) {
                val legSteps = legs.optJSONObject(li)?.optJSONArray("steps") ?: continue
                for (si in 0 until legSteps.length()) {
                    val s = legSteps.optJSONObject(si) ?: continue
                    val m = s.optJSONObject("maneuver") ?: continue
                    val loc = m.optJSONArray("location") ?: continue
                    if (loc.length() < 2) continue
                    val lon = loc.optDouble(0, Double.NaN)
                    val lat = loc.optDouble(1, Double.NaN)
                    if (!lat.isFinite() || !lon.isFinite()) continue
                    val type = m.optString("type", "turn")
                    val mod = m.optString("modifier", "")
                    steps.add(
                        CarStep(
                            symbol = maneuverSymbol(type, mod),
                            instruction = m.optString("instruction", ""),
                            road = s.optString("name", ""),
                            distance = s.optDouble("distance", 0.0),
                            duration = s.optDouble("duration", 0.0),
                            pos = LatLon(lat, lon),
                        )
                    )
                }
            }
        }
        val end = geometry.last()
        val offRoad = CarGeo.distance(end, targetPos)
        return CarRouteData(
            targetId = targetId,
            geometry = geometry,
            steps = steps,
            end = end,
            offRoadMeters = if (offRoad < 50.0) 0.0 else offRoad,
        )
    }

    private fun maneuverSymbol(type: String, modifier: String): String = when (type) {
        "arrive" -> "arrive"
        "depart" -> "straight"
        "roundabout", "rotary", "roundabout turn" -> "roundabout"
        else -> when (modifier) {
            "uturn" -> "uturn"
            "sharp right" -> "sharp_right"
            "right" -> "right"
            "slight right" -> "slight_right"
            "sharp left" -> "sharp_left"
            "left" -> "left"
            "slight left" -> "slight_left"
            else -> "straight"
        }
    }
}
