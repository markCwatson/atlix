package dev.markcwatson.atlix.car

import android.content.Context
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

data class CarStep(
    val symbol: String, val instruction: String, val road: String,
    val distance: Double, val duration: Double, val pos: LatLon,
)

data class CarRouteData(
    val targetId: String, val geometry: List<LatLon>, val steps: List<CarStep>,
    val end: LatLon, val offRoadMeters: Double,
) {
    companion object {
        fun parse(json: String?): CarRouteData? = try {
            val j = JSONObject(json ?: return null)
            val geo = j.getJSONArray("geometry").let { a ->
                (0 until a.length()).map { a.getJSONArray(it).let { p -> LatLon(p.getDouble(0), p.getDouble(1)) } }
            }
            val steps = j.optJSONArray("maneuvers")?.let { a ->
                (0 until a.length()).map {
                    val m = a.getJSONObject(it)
                    CarStep(
                        m.optString("symbol", "straight"), m.optString("instruction"), m.optString("road"),
                        m.optDouble("distanceMeters", 0.0), m.optDouble("durationSeconds", 0.0),
                        LatLon(m.optDouble("lat"), m.optDouble("lon")),
                    )
                }
            } ?: emptyList()
            if (geo.isEmpty()) null else CarRouteData(
                j.optString("targetId"), geo, steps,
                LatLon(j.getDouble("endLat"), j.getDouble("endLon")), j.optDouble("offRoadMeters", 0.0),
            )
        } catch (e: Exception) { null }
    }
}

class CarSnapshot(json: JSONObject?) {
    val waypoints: List<CarWaypoint>
    val camp: CarTarget?
    val recordingStatus: String
    val canStart: Boolean
    val routes: List<List<LatLon>>
    val metric: Boolean
    val mapboxToken: String

    init {
        val j = json ?: JSONObject()
        waypoints = j.optJSONArray("waypoints")?.let { a ->
            (0 until a.length()).mapNotNull {
                val w = a.optJSONObject(it) ?: return@mapNotNull null
                if (!w.has("lat") || !w.has("lon")) return@mapNotNull null
                CarWaypoint(w.optString("id"), w.optString("name"), w.optString("type"),
                    LatLon(w.getDouble("lat"), w.getDouble("lon")), w.optString("color", "#FF9800"))
            }
        } ?: emptyList()
        camp = j.optJSONObject("camp")?.let {
            CarTarget("__camp__", it.optString("label", "Back to Truck"), LatLon(it.getDouble("lat"), it.getDouble("lon")))
        }
        val r = j.optJSONObject("recording")
        recordingStatus = r?.optString("status", "idle") ?: "idle"
        canStart = r?.optBoolean("canStart", false) ?: false
        routes = j.optJSONArray("routes")?.let { a ->
            (0 until a.length()).map { i ->
                val pts = a.getJSONObject(i).optJSONArray("points") ?: JSONArray()
                (0 until pts.length()).map { pts.getJSONArray(it).let { p -> LatLon(p.getDouble(0), p.getDouble(1)) } }
            }
        } ?: emptyList()
        metric = j.optBoolean("metric", true)
        mapboxToken = j.optString("mapboxToken", "")
    }
}

/**
 * Bridge between Flutter (lib/services/car/car_bridge.dart) and Android Auto.
 * The snapshot and last route are saved under filesDir/car so the car screen
 * works when the phone UI (and Flutter engine) isn't running.
 */
object CarBridge {
    const val CHANNEL = "dev.markcwatson.atlix/car"
    private val main = Handler(Looper.getMainLooper())
    private var channel: MethodChannel? = null
    private var dir: File? = null
    var snapshot = CarSnapshot(null)
        private set
    private val listeners = mutableSetOf<() -> Unit>()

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
                    if (s != null) {
                        write("snapshot.json", s)
                        snapshot = CarSnapshot(runCatching { JSONObject(s) }.getOrNull())
                        listeners.toList().forEach { it() }
                    }
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
        channel = ch
    }

    fun detach() { channel?.setMethodCallHandler(null); channel = null }

    fun addListener(l: () -> Unit) { listeners.add(l) }
    fun removeListener(l: () -> Unit) { listeners.remove(l) }

    fun requestSnapshot() { main.post { channel?.invokeMethod("requestSnapshot", null) } }

    fun setRecording(on: Boolean, done: (String?) -> Unit) {
        val ch = channel ?: return done("Open Atlix on your phone to start or stop a hike.")
        ch.invokeMethod(if (on) "startRecording" else "stopRecording", null, object : MethodChannel.Result {
            override fun success(result: Any?) = done(result as? String)
            override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) = done(errorMessage ?: errorCode)
            override fun notImplemented() = done("Not available")
        })
    }

    /** Driving route via Flutter (Mapbox Directions); cached route when offline. */
    fun requestRoute(target: CarTarget, from: LatLon, done: (CarRouteData?) -> Unit) {
        val cached = { CarRouteData.parse(read("route.json"))?.takeIf { it.targetId == target.id } }
        val ch = channel ?: return done(cached())
        val args = mapOf("targetId" to target.id, "fromLat" to from.lat, "fromLon" to from.lon,
            "toLat" to target.pos.lat, "toLon" to target.pos.lon)
        ch.invokeMethod("requestRoute", args, object : MethodChannel.Result {
            override fun success(result: Any?) {
                val parsed = CarRouteData.parse(result as? String)
                if (parsed != null) write("route.json", result as String)
                done(parsed ?: cached())
            }
            override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) = done(cached())
            override fun notImplemented() = done(cached())
        })
    }

    private fun write(name: String, s: String) { runCatching { dir?.let { File(it, name).writeText(s) } } }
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

    fun format(m: Double, metric: Boolean): String = if (metric) {
        if (m >= 1000) String.format("%.1f km", m / 1000) else m.roundToInt().toString() + " m"
    } else {
        val mi = m / 1609.344
        if (mi >= 0.2) String.format("%.1f mi", mi) else (m * 3.28084).roundToInt().toString() + " ft"
    }
}
