package dev.markcwatson.atlix

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.location.GnssStatus
import android.location.LocationManager
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel

/**
 * Streams GPS satellite status (satellites in view, used in fix, mean C/N0)
 * to the map GPS panel. Registered only while Dart listens, and it does not
 * request location updates itself: it observes the GNSS engine while the
 * app's existing location streams keep it running.
 */
class GnssStatusStreamHandler(private val context: Context) : EventChannel.StreamHandler {
    private var callback: GnssStatus.Callback? = null
    private var sink: EventChannel.EventSink? = null

    /** True while Dart listens but registration failed for lack of fine location. */
    private var waitingForPermission = false
    private val mainHandler = Handler(Looper.getMainLooper())
    private val permissionRetry = object : Runnable {
        override fun run() {
            if (!waitingForPermission) return
            val events = sink ?: return
            if (hasFineLocation()) {
                waitingForPermission = false
                register(events)
            } else {
                mainHandler.postDelayed(this, PERMISSION_RETRY_MS)
            }
        }
    }

    private fun hasFineLocation(): Boolean =
        context.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) ==
            PackageManager.PERMISSION_GRANTED

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        sink = events
        if (!hasFineLocation()) {
            // The map asks for location permission after this panel starts
            // listening, so on a first launch the permission is usually not
            // granted yet. Wait for it instead of giving up for good.
            events.success(null)
            waitingForPermission = true
            mainHandler.postDelayed(permissionRetry, PERMISSION_RETRY_MS)
            return
        }
        register(events)
    }

    private fun register(events: EventChannel.EventSink) {
        val lm = context.getSystemService(Context.LOCATION_SERVICE) as? LocationManager ?: return
        val cb = object : GnssStatus.Callback() {
            override fun onSatelliteStatusChanged(status: GnssStatus) {
                var used = 0
                var usedCn0 = 0.0
                var usedWithCn0 = 0
                var seenCn0 = 0.0
                var seen = 0
                for (i in 0 until status.satelliteCount) {
                    val cn0 = status.getCn0DbHz(i).toDouble()
                    if (cn0 > 0) {
                        seenCn0 += cn0
                        seen++
                    }
                    if (status.usedInFix(i)) {
                        used++
                        if (cn0 > 0) {
                            usedCn0 += cn0
                            usedWithCn0++
                        }
                    }
                }
                val avg: Double? = when {
                    usedWithCn0 > 0 -> usedCn0 / usedWithCn0
                    seen > 0 -> seenCn0 / seen
                    else -> null
                }
                events.success(
                    mapOf(
                        "inView" to status.satelliteCount,
                        "used" to used,
                        "avgCn0" to avg,
                    )
                )
            }

            override fun onStopped() {
                events.success(mapOf("inView" to 0, "used" to 0, "avgCn0" to null))
            }
        }
        try {
            @Suppress("DEPRECATION")
            val ok = lm.registerGnssStatusCallback(cb, Handler(Looper.getMainLooper()))
            if (ok) callback = cb
        } catch (e: SecurityException) {
            events.success(null)
            waitingForPermission = true
            mainHandler.postDelayed(permissionRetry, PERMISSION_RETRY_MS)
        }
    }

    override fun onCancel(arguments: Any?) {
        waitingForPermission = false
        mainHandler.removeCallbacks(permissionRetry)
        sink = null
        val cb = callback ?: return
        callback = null
        val lm = context.getSystemService(Context.LOCATION_SERVICE) as? LocationManager ?: return
        try {
            lm.unregisterGnssStatusCallback(cb)
        } catch (_: Exception) {
        }
    }

    companion object {
        const val CHANNEL = "dev.markcwatson.atlix/gnss_status"
        private const val PERMISSION_RETRY_MS = 2000L

        fun attach(context: Context, messenger: BinaryMessenger) {
            EventChannel(messenger, CHANNEL).setStreamHandler(
                GnssStatusStreamHandler(context.applicationContext)
            )
        }
    }
}
