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

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        val fine = context.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION)
        if (fine != PackageManager.PERMISSION_GRANTED) {
            events.success(null)
            return
        }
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
        }
    }

    override fun onCancel(arguments: Any?) {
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

        fun attach(context: Context, messenger: BinaryMessenger) {
            EventChannel(messenger, CHANNEL).setStreamHandler(
                GnssStatusStreamHandler(context.applicationContext)
            )
        }
    }
}
