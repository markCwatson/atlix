package dev.markcwatson.atlix.car

import android.content.Intent
import java.net.URLDecoder
import java.util.Locale

/** Parsed destination from an Android Auto navigation intent (NF-6). */
sealed class NavigateRequest {
    data class Coordinates(
        val lat: Double,
        val lon: Double,
        val label: String? = null,
    ) : NavigateRequest() {
        val displayName: String
            get() = label?.takeIf { it.isNotBlank() }
                ?: String.format(Locale.US, "%.4f, %.4f", lat, lon)

        fun toTarget(): CarTarget = CarTarget(
            id = String.format(Locale.US, "nav_%.5f_%.5f", lat, lon),
            name = displayName,
            pos = LatLon(lat, lon),
        )
    }

    data class Search(
        val query: String,
        val bias: LatLon? = null,
    ) : NavigateRequest()
}

/**
 * Parses Android Auto navigation intents (CarContext.ACTION_NAVIGATE,
 * android.intent.action.NAVIGATE, and geo:/google.navigation: URIs).
 *
 * Supported URI forms:
 * - geo:lat,lng
 * - geo:0,0?q=<query>
 * - geo:lat,lng?q=<query>
 * - geo:0,0?q=lat,lng(label)  (and geo:0,0?q=lat,lng)
 * - geo.offline:...           (same forms as geo:)
 * - google.navigation:q=<query> | google.navigation:q=lat,lng[(label)]
 */
object CarNavigateIntent {
    const val ACTION_CAR_NAVIGATE = "androidx.car.app.action.NAVIGATE"
    const val ACTION_NAVIGATE = "android.intent.action.NAVIGATE"

    private val coordWithLabelRegex = Regex(
        """^\s*([+-]?\d+(?:\.\d+)?)\s*,\s*([+-]?\d+(?:\.\d+)?)\s*(?:\((.*)\))?\s*$"""
    )

    fun parse(intent: Intent?): NavigateRequest? {
        if (intent == null) return null
        val action = intent.action ?: return null
        val uri = intent.dataString ?: return null
        val acceptedAction = action == ACTION_CAR_NAVIGATE ||
            action == ACTION_NAVIGATE ||
            action == Intent.ACTION_VIEW
        if (!acceptedAction) return null
        return parseUri(uri)
    }

    fun parseUri(rawUri: String?): NavigateRequest? {
        val trimmed = rawUri?.trim().orEmpty()
        if (trimmed.isEmpty()) return null
        val colon = trimmed.indexOf(':')
        if (colon <= 0) return null
        val scheme = trimmed.substring(0, colon).lowercase(Locale.US)
        val ssp = trimmed.substring(colon + 1)
        return when (scheme) {
            "geo", "geo.offline" -> parseGeo(ssp)
            "google.navigation" -> parseGoogleNavigation(ssp)
            else -> null
        }
    }

    private fun parseGeo(ssp: String): NavigateRequest? {
        val qMark = ssp.indexOf('?')
        val pathRaw = if (qMark >= 0) ssp.substring(0, qMark) else ssp
        val queryRaw = if (qMark >= 0) ssp.substring(qMark + 1) else ""
        // Strip optional RFC 5870 parameters (e.g. ;u=35 or ;crs=wgs84)
        val coordPart = pathRaw.substringBefore(';').trim()
        val pathCoords = parseLatLon(coordPart)
        val params = parseQueryParams(queryRaw)
        val q = params["q"]?.trim()?.takeIf { it.isNotEmpty() }

        if (q != null) {
            // Check if q itself encodes coordinates: lat,lng or lat,lng(label)
            parseCoordWithLabel(q)?.let { return it }
            val bias = pathCoords?.takeUnless { it.lat == 0.0 && it.lon == 0.0 }
            return NavigateRequest.Search(query = q, bias = bias)
        }

        if (pathCoords != null && !(pathCoords.lat == 0.0 && pathCoords.lon == 0.0)) {
            return NavigateRequest.Coordinates(pathCoords.lat, pathCoords.lon, label = null)
        }
        return null
    }

    private fun parseGoogleNavigation(ssp: String): NavigateRequest? {
        // google.navigation:q=Halifax+Citadel&mode=d (no leading '?')
        val queryRaw = ssp.removePrefix("?")
        val params = parseQueryParams(queryRaw)
        val q = params["q"]?.trim()?.takeIf { it.isNotEmpty() } ?: return null
        parseCoordWithLabel(q)?.let { return it }
        return NavigateRequest.Search(query = q, bias = null)
    }

    private fun parseLatLon(raw: String): LatLon? {
        if (raw.isEmpty()) return null
        val parts = raw.split(',')
        if (parts.size < 2 || parts.size > 3) return null // allow optional altitude
        val lat = parts[0].trim().toDoubleOrNull() ?: return null
        val lon = parts[1].trim().toDoubleOrNull() ?: return null
        if (!isValidLatLon(lat, lon)) return null
        return LatLon(lat, lon)
    }

    private fun parseCoordWithLabel(raw: String): NavigateRequest.Coordinates? {
        val m = coordWithLabelRegex.matchEntire(raw) ?: return null
        val lat = m.groupValues[1].toDoubleOrNull() ?: return null
        val lon = m.groupValues[2].toDoubleOrNull() ?: return null
        if (!isValidLatLon(lat, lon)) return null
        val label = m.groupValues.getOrNull(3)?.trim()?.takeIf { it.isNotEmpty() }
        return NavigateRequest.Coordinates(lat, lon, label)
    }

    private fun isValidLatLon(lat: Double, lon: Double): Boolean =
        lat.isFinite() && lon.isFinite() && lat in -90.0..90.0 && lon in -180.0..180.0

    private fun parseQueryParams(query: String): Map<String, String> {
        if (query.isEmpty()) return emptyMap()
        val out = LinkedHashMap<String, String>()
        for (pair in query.split('&')) {
            if (pair.isEmpty()) continue
            val eq = pair.indexOf('=')
            if (eq <= 0) continue
            val k = decode(pair.substring(0, eq)).lowercase(Locale.US)
            val v = decode(pair.substring(eq + 1))
            if (!out.containsKey(k)) out[k] = v
        }
        return out
    }

    private fun decode(s: String): String =
        runCatching { URLDecoder.decode(s, "UTF-8") }.getOrElse { s.replace('+', ' ') }
}
