package dev.markcwatson.atlix.car

import android.content.Context
import android.graphics.Rect
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import kotlin.math.*

data class LatLon(val lat: Double, val lon: Double)

data class CarWaypoint(val id: String, val name: String, val type: String, val pos: LatLon, val color: String)

data class CarTarget(val id: String, val name: String, val pos: LatLon)

/** The phone's in-app waypoint directions ("phoneDirections" message). */
data class CarPhoneDirections(
    val active: Boolean, val id: String = "", val name: String = "", val pos: LatLon = LatLon(0.0, 0.0),
) {
    companion object {
        val inactive = CarPhoneDirections(false)
        fun parse(json: JSONObject?): CarPhoneDirections? {
            if (json == null) return null
            if (!json.optBoolean("active", false)) return inactive
            val lat = json.optDouble("lat", Double.NaN)
            val lon = json.optDouble("lon", Double.NaN)
            if (lat.isNaN() || lon.isNaN()) return null
            return CarPhoneDirections(true, json.optString("id", "phone"), json.optString("name", "Waypoint"), LatLon(lat, lon))
        }
    }
}

data class CarStep(
    val symbol: String, val instruction: String, val road: String,
    val distance: Double, val duration: Double, val pos: LatLon,
)

/** Reads [lat, lon] pairs, skipping malformed entries. */
private fun JSONArray?.toLatLons(): List<LatLon> {
    if (this == null) return emptyList()
    return (0 until length()).mapNotNull { i ->
        val p = optJSONArray(i) ?: return@mapNotNull null
        val lat = p.optDouble(0, Double.NaN); val lon = p.optDouble(1, Double.NaN)
        if (lat.isNaN() || lon.isNaN()) null else LatLon(lat, lon)
    }
}

private fun JSONObject.optLatLon(latKey: String, lonKey: String): LatLon? {
    val lat = optDouble(latKey, Double.NaN); val lon = optDouble(lonKey, Double.NaN)
    return if (lat.isNaN() || lon.isNaN()) null else LatLon(lat, lon)
}

data class CarRouteData(
    val targetId: String, val geometry: List<LatLon>, val steps: List<CarStep>,
    val end: LatLon, val offRoadMeters: Double,
) {
    companion object {
        fun parse(json: String?): CarRouteData? = try {
            val j = JSONObject(json ?: return null)
            val geo = j.optJSONArray("geometry").toLatLons()
            val steps = j.optJSONArray("maneuvers")?.let { a ->
                (0 until a.length()).mapNotNull {
                    val m = a.optJSONObject(it) ?: return@mapNotNull null
                    val pos = m.optLatLon("lat", "lon") ?: return@mapNotNull null
                    CarStep(
                        m.optString("symbol", "straight"), m.optString("instruction"), m.optString("road"),
                        m.optDouble("distanceMeters", 0.0), m.optDouble("durationSeconds", 0.0), pos,
                    )
                }
            } ?: emptyList()
            val end = j.optLatLon("endLat", "endLon") ?: geo.lastOrNull()
            if (geo.isEmpty() || end == null) null
            else CarRouteData(j.optString("targetId"), geo, steps, end, j.optDouble("offRoadMeters", 0.0))
        } catch (e: Exception) { null }
    }
}

/** Snapshot from Flutter. Parsing never throws: bad entries are skipped. */
class CarSnapshot(json: JSONObject?) {
    val waypoints: List<CarWaypoint>
    val camp: CarTarget?
    var recordingStatus: String
        private set
    var canStart: Boolean
        private set
    var recordingTrack: List<LatLon>
        private set
    val routes: List<List<LatLon>>
    val metric: Boolean

    init {
        val j = json ?: JSONObject()
        waypoints = j.optJSONArray("waypoints")?.let { a ->
            (0 until a.length()).mapNotNull {
                val w = a.optJSONObject(it) ?: return@mapNotNull null
                val pos = w.optLatLon("lat", "lon") ?: return@mapNotNull null
                CarWaypoint(w.optString("id"), w.optString("name"), w.optString("type"), pos,
                    w.optString("color", "#FF9800"))
            }
        } ?: emptyList()
        camp = j.optJSONObject("camp")?.let { c ->
            c.optLatLon("lat", "lon")?.let { CarTarget("__camp__", c.optString("label", "Back to Truck"), it) }
        }
        val r = j.optJSONObject("recording")
        recordingStatus = r?.optString("status", "idle") ?: "idle"
        canStart = r?.optBoolean("canStart", false) ?: false
        recordingTrack = r?.optJSONArray("points").toLatLons()
        routes = j.optJSONArray("routes")?.let { a ->
            (0 until a.length()).map { i -> a.optJSONObject(i)?.optJSONArray("points").toLatLons() }
        } ?: emptyList()
        metric = j.optBoolean("metric", true)
    }

    /** Applies a "recording" message (status-only update during a hike). */
    fun applyRecording(r: JSONObject) {
        recordingStatus = r.optString("status", recordingStatus)
        canStart = r.optBoolean("canStart", canStart)
        if (r.has("points")) {
            recordingTrack = r.optJSONArray("points").toLatLons()
        }
    }
}

/**
 * Bridge between Flutter (lib/services/car/car_bridge.dart) and Android Auto.
 * The snapshot and last route are cached under filesDir/car so the car screen
 * works when the phone UI and Flutter engine aren't running. They hold no
 * secrets: the Mapbox token comes from the atlix_car_mapbox_token resource.
 */
object CarBridge {
    const val CHANNEL = "dev.markcwatson.atlix/car"
    private const val ROUTE_TIMEOUT_MS = 20_000L
    private val main = Handler(Looper.getMainLooper())
    private var channel: MethodChannel? = null
    private var dir: File? = null
    private var routeSeq = 0
    var snapshot = CarSnapshot(null)
        private set

    /** Listener gets true when pins/routes changed, false for recording-only updates. */
    private val listeners = mutableSetOf<(Boolean) -> Unit>()
    /** Latest phone directions, in memory only. */
    var phoneDirections = CarPhoneDirections.inactive
        private set
    private val phoneListeners = mutableSetOf<(CarPhoneDirections) -> Unit>()

    val engineAttached get() = channel != null

    fun init(context: Context) {
        if (dir != null) return
        dir = File(context.filesDir, "car").apply { mkdirs() }
        read("snapshot.json")?.let { snapshot = CarSnapshot(runCatching { JSONObject(it) }.getOrNull()) }
    }

    fun attach(context: Context, messenger: BinaryMessenger) {
        init(context)
        val ch = MethodChannel(messenger, CHANNEL)
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "snapshot" -> {
                    val s = call.arguments as? String
                    val json = s?.let { runCatching { JSONObject(it) }.getOrNull() }
                    if (s != null && json != null) {
                        write("snapshot.json", s)
                        snapshot = CarSnapshot(json)
                        notify(true)
                    }
                    result.success(true)
                }
                "recording" -> {
                    val json = (call.arguments as? String)?.let { runCatching { JSONObject(it) }.getOrNull() }
                    if (json != null) {
                        snapshot.applyRecording(json)
                        notify(false)
                    }
                    result.success(true)
                }
                "phoneDirections" -> {
                    val pd = CarPhoneDirections.parse((call.arguments as? String)?.let { runCatching { JSONObject(it) }.getOrNull() })
                    if (pd != null) {
                        phoneDirections = pd
                        phoneListeners.toList().forEach { it(pd) }
                    }
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
        channel = ch
    }

    fun detach() { channel?.setMethodCallHandler(null); channel = null }

    private fun notify(staticChanged: Boolean) = listeners.toList().forEach { it(staticChanged) }
    fun addListener(l: (Boolean) -> Unit) { listeners.add(l) }
    fun removeListener(l: (Boolean) -> Unit) { listeners.remove(l) }

    fun addPhoneListener(l: (CarPhoneDirections) -> Unit) { phoneListeners.add(l) }
    fun removePhoneListener(l: (CarPhoneDirections) -> Unit) { phoneListeners.remove(l) }

    /** Asks Flutter to resend the phone's directions (car screen just started). */
    fun requestPhoneDirections() { main.post { channel?.invokeMethod("requestPhoneDirections", null) } }

    /** Tells Flutter the driver ended navigation on the car screen. */
    fun notifyNavigationEnded() { main.post { channel?.invokeMethod("carNavigationEnded", null) } }

    fun requestSnapshot() { main.post { channel?.invokeMethod("requestSnapshot", null) } }

    fun setRecording(on: Boolean, done: (String?) -> Unit) {
        val ch = channel ?: return done("Open Atlix on your phone to start or stop tracking.")
        ch.invokeMethod(if (on) "startRecording" else "stopRecording", null, object : MethodChannel.Result {
            override fun success(result: Any?) {
                val map = result as? Map<*, *>
                val ok = map?.get("ok") as? Boolean
                if (ok == true) {
                    done(null)
                } else if (ok == false) {
                    val msg = (map["message"] as? String)?.trim()
                    done(if (!msg.isNullOrEmpty()) msg else "Could not update tracking on your phone.")
                } else {
                    done("No response from Atlix on your phone. Open the app and try again.")
                }
            }
            override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) =
                done(errorMessage?.takeIf { it.isNotBlank() } ?: "Could not update tracking on your phone.")
            override fun notImplemented() = done("Tracking is not available. Open Atlix on your phone.")
        })
    }

    /**
     * Driving route via Flutter (Mapbox Directions). [done] gets the route and
     * whether it is fresh (false = cached route for the same target, used when
     * offline, detached, failed or timed out). Only the latest request
     * completes; stale replies are dropped.
     */
    /** Optional native route fetcher used when the phone UI / Flutter engine isn't running. */
    var fallbackRouteFetcher: ((CarTarget, LatLon, (CarRouteData?) -> Unit) -> Unit)? = null

    /** Reason from the latest straight-line answer from Flutter: (targetId, reason). */
    @Volatile var straightLineStatus: Pair<String, String>? = null

    private fun straightLineReason(s: String?): String? = try {
        val j = JSONObject(s ?: return null)
        if (j.optBoolean("straightLine", false)) j.optString("reason", "No road route") else null
    } catch (_: Exception) { null }

    fun requestRoute(target: CarTarget, from: LatLon, done: (CarRouteData?, Boolean) -> Unit) {
        val seq = ++routeSeq
        var finished = false
        val finish = { r: CarRouteData?, fresh: Boolean ->
            if (!finished && seq == routeSeq) { finished = true; done(r, fresh) }
        }
        val cached = {
            val json = read("route.json")
            CarRouteData.parse(json)?.takeIf { r ->
                if (r.targetId != target.id) false
                else runCatching {
                    val j = JSONObject(json!!)
                    if (j.has("targetLat") && j.has("targetLon")) {
                        CarGeo.distance(LatLon(j.getDouble("targetLat"), j.getDouble("targetLon")), target.pos) <= 10.0
                    } else if (target.id == "__camp__") {
                        kotlin.math.abs(CarGeo.distance(r.end, target.pos) - r.offRoadMeters) <= 10.0
                    } else true
                }.getOrDefault(false)
            }
        }
        val ch = channel
        if (ch == null) {
            val fallback = fallbackRouteFetcher ?: return finish(cached(), false)
            main.postDelayed({ finish(cached(), false) }, ROUTE_TIMEOUT_MS)
            fallback(target, from) { r ->
                if (r != null) finish(r, true) else finish(cached(), false)
            }
            return
        }
        val args = mapOf("targetId" to target.id, "fromLat" to from.lat, "fromLon" to from.lon,
            "toLat" to target.pos.lat, "toLon" to target.pos.lon)
        main.postDelayed({ finish(cached(), false) }, ROUTE_TIMEOUT_MS)
        ch.invokeMethod("requestRoute", args, object : MethodChannel.Result {
            override fun success(result: Any?) {
                // Ignore replaced, cancelled or timed-out replies before
                // changing shared status or the offline cache.
                if (finished || seq != routeSeq) return
                val s = result as? String
                val parsed = CarRouteData.parse(s)
                if (parsed != null && s != null) {
                    straightLineStatus = null
                    write("route.json", s); finish(parsed, true)
                } else {
                    straightLineStatus = straightLineReason(s)?.let { Pair(target.id, it) }
                    finish(cached(), false)
                }
            }
            override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) = finish(cached(), false)
            override fun notImplemented() = finish(cached(), false)
        })
    }

    /** Drops any pending route reply (navigation ended). */
    fun cancelRouteRequests() {
        routeSeq++
        val ch = channel ?: return
        if (android.os.Looper.myLooper() == android.os.Looper.getMainLooper()) {
            ch.invokeMethod("cancelRoute", null)
        } else {
            // Flutter channels must be called on the main thread.
            val cancelledAt = routeSeq
            main.post {
                if (routeSeq == cancelledAt) ch.invokeMethod("cancelRoute", null)
            }
        }
    }

    /** Atomic write: temp file, then rename over the old one. */
    private fun write(name: String, s: String) {
        runCatching {
            val d = dir ?: return
            val tmp = File(d, "$name.tmp")
            tmp.writeText(s)
            if (!tmp.renameTo(File(d, name))) { File(d, name).delete(); tmp.renameTo(File(d, name)) }
        }
    }

    private fun read(name: String): String? = runCatching { dir?.let { File(it, name).readText() } }.getOrNull()
}

object CarGeo {
    fun distance(a: LatLon, b: LatLon): Double {
        val r = 6371000.0
        val dLat = Math.toRadians(b.lat - a.lat); val dLon = Math.toRadians(b.lon - a.lon)
        val h = sin(dLat / 2).pow(2) + cos(Math.toRadians(a.lat)) * cos(Math.toRadians(b.lat)) * sin(dLon / 2).pow(2)
        return 2 * r * asin(min(1.0, sqrt(h)))
    }

    fun bearing(a: LatLon, b: LatLon): Double {
        val la1 = Math.toRadians(a.lat); val la2 = Math.toRadians(b.lat); val dl = Math.toRadians(b.lon - a.lon)
        val y = sin(dl) * cos(la2); val x = cos(la1) * sin(la2) - sin(la1) * cos(la2) * cos(dl)
        return (Math.toDegrees(atan2(y, x)) + 360) % 360
    }

    fun compass(b: Double): String {
        val p = listOf("N", "NNE", "NE", "ENE", "E", "ESE", "SE", "SSE", "S", "SSW", "SW", "WSW", "W", "WNW", "NW", "NNW")
        return p[(((b % 360) / 22.5).roundToInt()) % 16]
    }

    fun distanceToLine(p: LatLon, line: List<LatLon>): Double {
        if (line.size < 2) return line.firstOrNull()?.let { distance(p, it) } ?: Double.MAX_VALUE
        val r = 6371000.0; val k = cos(Math.toRadians(p.lat))
        fun xy(c: LatLon) = Pair(Math.toRadians(c.lon - p.lon) * r * k, Math.toRadians(c.lat - p.lat) * r)
        var best = Double.MAX_VALUE
        for (i in 0 until line.size - 1) {
            val (ax, ay) = xy(line[i]); val (bx, by) = xy(line[i + 1])
            val dx = bx - ax; val dy = by - ay; val len2 = dx * dx + dy * dy
            val t = if (len2 == 0.0) 0.0 else (-(ax * dx + ay * dy) / len2).coerceIn(0.0, 1.0)
            best = min(best, hypot(ax + t * dx, ay + t * dy))
        }
        return best
    }

    data class RouteProjection(val distance: Double, val segmentIndex: Int, val along: Double, val segmentBearing: Double)

    /** Same rules as projectOnPolyline() in lib/services/car/car_directions.dart. */
    fun project(p: LatLon, line: List<LatLon>): RouteProjection {
        if (line.size < 2) return RouteProjection(line.firstOrNull()?.let { distance(p, it) } ?: Double.MAX_VALUE, 0, 0.0, 0.0)
        val r = 6371000.0; val k = cos(Math.toRadians(p.lat))
        fun xy(c: LatLon) = Pair(Math.toRadians(c.lon - p.lon) * r * k, Math.toRadians(c.lat - p.lat) * r)
        val n = line.size - 1
        val dist = DoubleArray(n); val tOn = DoubleArray(n); val lens = DoubleArray(n)
        for (i in 0 until n) {
            val (ax, ay) = xy(line[i]); val (bx, by) = xy(line[i + 1])
            val dx = bx - ax; val dy = by - ay; val len2 = dx * dx + dy * dy
            lens[i] = sqrt(len2)
            val t = if (len2 == 0.0) 0.0 else (-(ax * dx + ay * dy) / len2).coerceIn(0.0, 1.0)
            tOn[i] = t
            dist[i] = hypot(ax + t * dx, ay + t * dy)
        }
        var best = 0
        for (i in 1 until n) if (dist[i] < dist[best] - 0.5) best = i
        while (best < n - 1 && tOn[best] >= 0.999 && tOn[best + 1] > 0.001 && dist[best + 1] <= dist[best] + 0.5) best++
        var along = 0.0
        for (i in 0 until best) along += lens[i]
        along += lens[best] * tOn[best]
        return RouteProjection(dist[best], best, along, bearing(line[best], line[best + 1]))
    }

    fun polylineLength(line: List<LatLon>): Double = (0 until max(0, line.size - 1)).sumOf { distance(line[it], line[it + 1]) }

    fun bearingDifference(a: Double, b: Double): Double {
        val d = ((a - b) % 360 + 360) % 360
        return if (d > 180) 360 - d else d
    }

    fun format(m: Double, metric: Boolean): String = if (metric) {
        if (m >= 1000) String.format("%.1f km", m / 1000) else m.roundToInt().toString() + " m"
    } else {
        val mi = m / 1609.344
        if (mi >= 0.2) String.format("%.1f mi", mi) else (m * 3.28084).roundToInt().toString() + " ft"
    }
}

/**
 * Route line trimming, guidance camera placement and maneuver text for the
 * Android Auto map. Same rules as CarGuidanceView in ios/Runner/CarBridge.swift.
 */
object CarGuidanceView {
    data class Padding(val top: Double = 0.0, val left: Double = 0.0, val bottom: Double = 0.0, val right: Double = 0.0) {
        companion object { val ZERO = Padding() }
    }

    /** Where the vehicle is placed vertically in the open area (below the middle). */
    const val VERTICAL_FRACTION = 0.60
    /** When the visible area doesn't reveal the maneuver card, assume it covers this share of the width. */
    const val FALLBACK_CARD_FRACTION = 0.50

    /**
     * The part of the route still ahead of the vehicle: from the point on the
     * route nearest to [here] to the end. Farther than [maxDistance] from the
     * route (off route), the whole route is returned.
     */
    fun remainingRoute(here: LatLon, line: List<LatLon>, maxDistance: Double = 60.0): List<LatLon> {
        if (line.size < 2) return line
        val proj = CarGeo.project(here, line)
        if (proj.distance > maxDistance) return line
        val i = proj.segmentIndex.coerceIn(0, line.size - 2)
        val a = line[i]; val b = line[i + 1]
        val r = 6371000.0; val k = cos(Math.toRadians(here.lat))
        fun xy(c: LatLon) = Pair(Math.toRadians(c.lon - here.lon) * r * k, Math.toRadians(c.lat - here.lat) * r)
        val (ax, ay) = xy(a); val (bx, by) = xy(b)
        val dx = bx - ax; val dy = by - ay; val len2 = dx * dx + dy * dy
        val t = if (len2 == 0.0) 0.0 else (-(ax * dx + ay * dy) / len2).coerceIn(0.0, 1.0)
        val snapped = LatLon(a.lat + (b.lat - a.lat) * t, a.lon + (b.lon - a.lon) * t)
        val out = ArrayList<LatLon>()
        out.add(snapped)
        for (j in (i + 1) until line.size) out.add(line[j])
        while (out.size >= 2 && CarGeo.distance(out[0], out[1]) < 0.3) out.removeAt(0)
        return if (out.size >= 2) out else emptyList()
    }

    /**
     * Padding that puts the vehicle halfway between the trailing edge of the
     * directions card and the trailing edge of the screen, slightly below the
     * vertical middle of the open area. [visible] is the surface's visible
     * area (SurfaceCallback.onVisibleAreaChanged), which Android Auto shrinks
     * to the part the routing card leaves visible. If it doesn't reveal a
     * card, the card is estimated on the leading side.
     */
    fun guidancePadding(
        width: Double, height: Double, visible: Rect?, rtl: Boolean = false,
    ): Padding {
        if (width <= 1 || height <= 1) return Padding.ZERO
        var safeLeft = 0.0; var safeTop = 0.0; var safeRight = 0.0; var safeBottom = 0.0
        if (visible != null && visible.width() > 0 && visible.height() > 0) {
            safeLeft = visible.left.toDouble().coerceIn(0.0, width)
            safeTop = visible.top.toDouble().coerceIn(0.0, height)
            safeRight = (width - visible.right).coerceIn(0.0, width)
            safeBottom = (height - visible.bottom).coerceIn(0.0, height)
        }
        var openLeft = safeLeft
        var openRight = width - safeRight
        val cardInset = width * 0.15
        if (safeLeft < cardInset && safeRight < cardInset) {
            val card = width * FALLBACK_CARD_FRACTION
            if (rtl) openRight = min(openRight, width - card) else openLeft = max(openLeft, card)
        }
        if (openRight - openLeft < width * 0.2) {
            openLeft = 0.0
            openRight = width
        }
        val desiredX = (openLeft + openRight) / 2
        val openTop = safeTop
        val openBottom = height - safeBottom
        val desiredY = if (openBottom > openTop) openTop + (openBottom - openTop) * VERTICAL_FRACTION else height * VERTICAL_FRACTION
        var left = 0.0; var right = 0.0; var top = 0.0; var bottom = 0.0
        val dx = 2 * desiredX - width
        if (dx >= 0) left = dx else right = -dx
        val dy = 2 * desiredY - height
        if (dy >= 0) top = dy else bottom = -dy
        return Padding(min(top, height * 0.9), min(left, width * 0.9), min(bottom, height * 0.9), min(right, width * 0.9))
    }

    /** Screen point where the camera centre is drawn for [p]. */
    fun cameraPoint(width: Double, height: Double, p: Padding): Pair<Double, Double> =
        Pair((width + p.left - p.right) / 2, (height + p.top - p.bottom) / 2)

    /** Shorter alternatives for a maneuver instruction, longest first. */
    fun instructionVariants(text: String): List<String> {
        val out = mutableListOf(text)
        val lower = text.lowercase()
        for (sep in listOf(" onto ", " toward ", " towards ")) {
            val idx = lower.indexOf(sep)
            if (idx >= 0) {
                val head = text.substring(0, idx).trim()
                if (head.length >= 4 && !out.contains(head)) out.add(head)
                break
            }
        }
        return out
    }
}
