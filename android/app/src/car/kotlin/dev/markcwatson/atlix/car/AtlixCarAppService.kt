package dev.markcwatson.atlix.car

import android.content.Intent
import android.content.pm.ApplicationInfo
import android.graphics.*
import android.text.Spannable
import android.text.SpannableString
import androidx.car.app.*
import androidx.car.app.constraints.ConstraintManager
import androidx.car.app.model.*
import androidx.car.app.navigation.NavigationManager
import androidx.car.app.navigation.NavigationManagerCallback
import androidx.car.app.navigation.model.*
import androidx.car.app.validation.HostValidator
import androidx.core.graphics.drawable.IconCompat
import com.mapbox.common.MapboxOptions
import com.mapbox.geojson.Point
import com.mapbox.maps.CameraOptions
import com.mapbox.maps.MapInitOptions
import com.mapbox.maps.Style
import com.mapbox.maps.extension.androidauto.MapboxCarMapObserver
import com.mapbox.maps.extension.androidauto.MapboxCarMapSurface
import com.mapbox.maps.extension.androidauto.mapboxMapInstaller
import com.mapbox.maps.plugin.PuckBearing
import com.mapbox.maps.plugin.annotation.annotations
import com.mapbox.maps.plugin.annotation.generated.*
import com.mapbox.maps.plugin.locationcomponent.createDefault2DPuck
import com.mapbox.maps.plugin.locationcomponent.location
import java.util.TimeZone
import kotlin.math.max
import kotlin.math.min

/** Android Auto entry point (navigation category). Declared in the manifest
 *  only for debug builds and CARPLAY_ENABLED release builds. */
class AtlixCarAppService : CarAppService() {
    override fun createHostValidator(): HostValidator =
        if (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0) {
            HostValidator.ALLOW_ALL_HOSTS_VALIDATOR
        } else {
            HostValidator.Builder(applicationContext)
                .addAllowedHosts(dev.markcwatson.atlix.R.array.atlix_car_hosts_allowlist)
                .build()
        }

    override fun onCreateSession(): Session = AtlixCarSession()
}

/** Draws the map, puck, waypoints, routes and guidance line on the car surface. */
class CarMapRenderer(private val metricProvider: () -> Boolean) : MapboxCarMapObserver {
    var surface: MapboxCarMapSurface? = null
    var following = true
    var last: LatLon? = null
    var course = 0.0
    var onLocation: ((LatLon) -> Unit)? = null
    var simulating = false
        private set
    private var realLocation: LatLon? = null

    fun beginSimulatedDrive() {
        if (simulating) return
        realLocation = last
        simulating = true
        surface?.mapSurface?.location?.updateSettings { enabled = false }
    }

    fun setSimulatedLocation(here: LatLon) {
        last?.let { if (CarGeo.distance(it, here) > 1) course = CarGeo.bearing(it, here) }
        last = here
        if (following) followCamera(Point.fromLngLat(here.lon, here.lat),
            if (guidanceActive && guidanceFollow) guidancePadding else CarGuidanceView.Padding.ZERO)
        draw()
    }

    internal fun onRealIndicatorPosition(here: LatLon) {
        realLocation = here
        if (simulating) return
        last?.let { if (CarGeo.distance(it, here) > 3) course = CarGeo.bearing(it, here) }
        last = here
        if (following) {
            val pad = if (guidanceActive && guidanceFollow) guidancePadding else CarGuidanceView.Padding.ZERO
            followCamera(Point.fromLngLat(here.lon, here.lat), pad)
        }
        refreshGuidancePlacement()
        onLocation?.invoke(here)
    }

    fun clearSimulatedDrive() {
        if (!simulating) return
        simulating = false
        last = realLocation
        surface?.mapSurface?.location?.updateSettings { enabled = true }
        if (following && !guidanceActive) {
            last?.let { l ->
                surface?.mapSurface?.mapboxMap?.setCamera(
                    CameraOptions.Builder().center(Point.fromLngLat(l.lon, l.lat)).zoom(15.0)
                        .padding(paddingInsets(CarGuidanceView.Padding.ZERO)).build())
            }
        }
        draw()
    }
    private var circles: CircleAnnotationManager? = null
    private var lines: PolylineAnnotationManager? = null
    var guide: List<List<LatLon>> = emptyList()
        set(v) { field = v; draw() }

    /** Guidance active: the vehicle is placed beside the routing card. */
    var guidanceActive = false
    /** Following in the guidance placement (cleared when the user pans or zooms). */
    private var guidanceFollow = false
    private var guidancePadding = CarGuidanceView.Padding.ZERO
    private var visibleArea: Rect? = null
    private var stableArea: Rect? = null

    override fun onVisibleAreaChanged(visibleArea: Rect, edgeInsets: com.mapbox.maps.EdgeInsets) {
        this.visibleArea = Rect(visibleArea)
        refreshGuidancePlacement()
    }

    override fun onStableAreaChanged(stableArea: Rect, edgeInsets: com.mapbox.maps.EdgeInsets) {
        this.stableArea = Rect(stableArea)
        refreshGuidancePlacement()
    }

    private fun surfaceSize(): Pair<Double, Double>? {
        val sc = surface?.surfaceContainer ?: return null
        if (sc.width <= 0 || sc.height <= 0) return null
        return Pair(sc.width.toDouble(), sc.height.toDouble())
    }

    private fun computeGuidancePadding(): CarGuidanceView.Padding {
        val (w, h) = surfaceSize() ?: return CarGuidanceView.Padding.ZERO
        // Prefer the visible area; fall back to the stable area.
        val area = visibleArea?.takeIf { it.width() > 0 && it.height() > 0 } ?: stableArea
        val rtl = surface?.carContext?.resources?.configuration?.layoutDirection ==
            android.view.View.LAYOUT_DIRECTION_RTL
        return CarGuidanceView.guidancePadding(w, h, area, rtl)
    }

    private fun paddingInsets(p: CarGuidanceView.Padding) =
        com.mapbox.maps.EdgeInsets(p.top, p.left, p.bottom, p.right)

    private fun followCamera(p: Point, padding: CarGuidanceView.Padding) {
        surface?.mapSurface?.mapboxMap?.setCamera(
            CameraOptions.Builder().center(p).zoom(15.0).padding(paddingInsets(padding)).build())
    }

    /** Directions started, or recenter pressed: follow the vehicle placed in
     *  the open area beside the routing card. */
    fun placeVehicleForGuidance() {
        guidanceActive = true
        following = true
        guidanceFollow = true
        guidancePadding = computeGuidancePadding()
        last?.let { followCamera(Point.fromLngLat(it.lon, it.lat), guidancePadding) }
    }

    /** Guidance ended: back to the plain centred follow. */
    fun endGuidancePlacement() {
        val wasFollowing = following && guidanceFollow
        guidanceActive = false
        guidanceFollow = false
        guidancePadding = CarGuidanceView.Padding.ZERO
        if (wasFollowing) recenter()
    }

    /** Visible area or surface size changed. Re-place only while still
     *  following in the guidance placement; never move a map the user panned. */
    private fun refreshGuidancePlacement() {
        if (!guidanceActive || !guidanceFollow || !following) return
        val p = computeGuidancePadding()
        if (p == guidancePadding) return
        guidancePadding = p
        last?.let { followCamera(Point.fromLngLat(it.lon, it.lat), guidancePadding) }
    }

    /** The user moved the map (drag, pan or zoom): stop following. */
    fun userMovedMap() {
        following = false
        guidanceFollow = false
    }

    override fun onAttached(mapboxCarMapSurface: MapboxCarMapSurface) {
        surface = mapboxCarMapSurface
        val ms = mapboxCarMapSurface.mapSurface
        ms.mapboxMap.loadStyle(Style.SATELLITE_STREETS) {
            lines = ms.annotations.createPolylineAnnotationManager()
            circles = ms.annotations.createCircleAnnotationManager()
            draw()
        }
        ms.location.updateSettings {
            enabled = !simulating
            locationPuck = createDefault2DPuck(withBearing = true)
            puckBearingEnabled = true
            puckBearing = PuckBearing.COURSE
        }
        ms.location.addOnIndicatorPositionChangedListener { p ->
            onRealIndicatorPosition(LatLon(p.latitude(), p.longitude()))
        }
    }

    override fun onDetached(mapboxCarMapSurface: MapboxCarMapSurface) {
        surface = null; circles = null; lines = null
    }

    fun zoom(delta: Double) {
        val m = surface?.mapSurface?.mapboxMap ?: return
        userMovedMap()
        m.setCamera(CameraOptions.Builder().zoom(m.cameraState.zoom + delta).build())
    }

    fun pan(dx: Float, dy: Float) {
        val m = surface?.mapSurface?.mapboxMap ?: return
        userMovedMap()
        val c = m.cameraState.center
        val sc = m.pixelForCoordinate(c)
        val moved = m.coordinateForPixel(com.mapbox.maps.ScreenCoordinate(sc.x + dx, sc.y + dy))
        m.setCamera(CameraOptions.Builder().center(moved).build())
    }

    fun recenter() {
        if (guidanceActive) {
            placeVehicleForGuidance()
            return
        }
        following = true
        last?.let { l ->
            surface?.mapSurface?.mapboxMap?.setCamera(
                CameraOptions.Builder().center(Point.fromLngLat(l.lon, l.lat)).zoom(15.0)
                    .padding(paddingInsets(CarGuidanceView.Padding.ZERO)).build())
        }
    }

    fun draw() {
        val snap = CarBridge.snapshot
        circles?.let { m ->
            m.deleteAll()
            m.create(snap.waypoints.map {
                val circleColor = if (runCatching { Color.parseColor(it.color) }.isSuccess) it.color else "#FF9800"
                CircleAnnotationOptions().withPoint(Point.fromLngLat(it.pos.lon, it.pos.lat))
                    .withCircleColor(circleColor).withCircleRadius(8.0)
                    .withCircleStrokeColor("#FFFFFF").withCircleStrokeWidth(2.0)
            })
            snap.camp?.let {
                m.create(CircleAnnotationOptions().withPoint(Point.fromLngLat(it.pos.lon, it.pos.lat))
                    .withCircleColor("#4CAF50").withCircleRadius(10.0)
                    .withCircleStrokeColor("#FFFFFF").withCircleStrokeWidth(3.0))
            }
            if (simulating) {
                last?.let { here ->
                    m.create(CircleAnnotationOptions().withPoint(Point.fromLngLat(here.lon, here.lat))
                        .withCircleColor("#2196F3").withCircleRadius(10.0)
                        .withCircleStrokeColor("#FFFFFF").withCircleStrokeWidth(3.0))
                }
            }
        }
        lines?.let { m ->
            m.deleteAll()
            snap.routes.filter { it.size > 1 }.forEach { r ->
                m.create(PolylineAnnotationOptions().withPoints(r.map { Point.fromLngLat(it.lon, it.lat) })
                    .withLineColor("#FF9800").withLineWidth(4.0))
            }
            if (snap.recordingTrack.size > 1) {
                m.create(PolylineAnnotationOptions().withPoints(snap.recordingTrack.map { Point.fromLngLat(it.lon, it.lat) })
                    .withLineColor("#4CAF50").withLineWidth(5.0))
            }
            guide.forEachIndexed { i, r ->
                if (r.size > 1) m.create(PolylineAnnotationOptions().withPoints(r.map { Point.fromLngLat(it.lon, it.lat) })
                    .withLineColor(if (i == 0) "#2196F3" else "#FFEB3B").withLineWidth(if (i == 0) 7.0 else 4.0))
            }
        }
    }
}

class AtlixCarSession : Session() {
    val renderer = CarMapRenderer { CarBridge.snapshot.metric }
    private var mapScreen: CarMapScreen? = null

    init {
        val carMap = mapboxMapInstaller()
            .onCreated(renderer)
            .install { carContext ->
                CarBridge.init(carContext)
                // Token from the build (resValue from MAPBOX_PUBLIC_TOKEN in
                // .env), applied on every session so a fresh install works
                // before the phone app has ever run.
                val token = carContext.getString(dev.markcwatson.atlix.R.string.atlix_car_mapbox_token)
                if (token.isNotEmpty()) {
                    MapboxOptions.accessToken = token
                    CarBridge.fallbackRouteFetcher = { target, from, done ->
                        CarPlaceSearch.fetchDirectionsAsync(token, target, from, done)
                    }
                }
                MapInitOptions(carContext)
            }
        // Head-unit drags and flings move the map through the extension's
        // default handler; stop following so the next GPS fix doesn't snap
        // the map back to the vehicle. Recenter resumes following.
        val defaultGestures = com.mapbox.maps.extension.androidauto.DefaultMapboxCarMapGestureHandler()
        carMap.setGestureHandler(object : com.mapbox.maps.extension.androidauto.MapboxCarMapGestureHandler {
            override fun onScroll(
                mapboxCarMapSurface: MapboxCarMapSurface,
                visibleCenter: com.mapbox.maps.ScreenCoordinate, distanceX: Float, distanceY: Float,
            ) {
                renderer.userMovedMap()
                defaultGestures.onScroll(mapboxCarMapSurface, visibleCenter, distanceX, distanceY)
            }

            override fun onFling(mapboxCarMapSurface: MapboxCarMapSurface, velocityX: Float, velocityY: Float) {
                renderer.userMovedMap()
                defaultGestures.onFling(mapboxCarMapSurface, velocityX, velocityY)
            }

            override fun onScale(
                mapboxCarMapSurface: MapboxCarMapSurface, focusX: Float, focusY: Float, scaleFactor: Float,
            ) {
                renderer.userMovedMap()
                defaultGestures.onScale(mapboxCarMapSurface, focusX, focusY, scaleFactor)
            }
        })
    }

    private fun openSearchScreen(req: NavigateRequest.Search, root: CarMapScreen): NavigateSearchScreen {
        val sm = carContext.getCarService(ScreenManager::class.java)
        return NavigateSearchScreen(carContext, renderer, req, onPick = { target ->
            sm.push(NavigatePreviewScreen(carContext, renderer, target, onStartNavigation = { t, preloaded ->
                sm.popToRoot()
                root.startNavigation(t, preloaded)
            }))
        })
    }

    override fun onCreateScreen(intent: Intent): Screen {
        CarBridge.init(carContext)
        val token = runCatching {
            carContext.getString(dev.markcwatson.atlix.R.string.atlix_car_mapbox_token)
        }.getOrDefault("")
        if (token.isNotEmpty() && CarBridge.fallbackRouteFetcher == null) {
            CarBridge.fallbackRouteFetcher = { target, from, done ->
                CarPlaceSearch.fetchDirectionsAsync(token, target, from, done)
            }
        }
        val root = CarMapScreen(carContext, renderer)
        mapScreen = root
        val req = CarNavigateIntent.parse(intent)
        return when (req) {
            is NavigateRequest.Coordinates -> {
                root.startNavigation(req.toTarget())
                root
            }
            is NavigateRequest.Search -> {
                carContext.getCarService(ScreenManager::class.java).push(root)
                openSearchScreen(req, root)
            }
            null -> root
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        val req = CarNavigateIntent.parse(intent) ?: return
        val root = mapScreen ?: return
        val sm = carContext.getCarService(ScreenManager::class.java)
        sm.popToRoot()
        when (req) {
            is NavigateRequest.Coordinates -> root.startNavigation(req.toTarget())
            is NavigateRequest.Search -> sm.push(openSearchScreen(req, root))
        }
    }
}

/** Arrow/flag icons drawn in code so no extra drawables are needed. */
object CarIcons {
    fun arrow(ctx: CarContext, degrees: Float): CarIcon {
        val s = 96
        val bmp = Bitmap.createBitmap(s, s, Bitmap.Config.ARGB_8888)
        val c = Canvas(bmp)
        val p = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.WHITE; style = Paint.Style.FILL }
        c.rotate(degrees, s / 2f, s / 2f)
        val path = Path().apply {
            moveTo(s / 2f, 8f); lineTo(s - 16f, s - 12f); lineTo(s / 2f, s * 0.68f); lineTo(16f, s - 12f); close()
        }
        c.drawPath(path, p)
        return CarIcon.Builder(IconCompat.createWithBitmap(bmp)).build()
    }

    fun flag(ctx: CarContext): CarIcon {
        val s = 96
        val bmp = Bitmap.createBitmap(s, s, Bitmap.Config.ARGB_8888)
        val c = Canvas(bmp)
        val p = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.WHITE }
        c.drawCircle(s / 2f, s / 2f, s / 3f, p)
        return CarIcon.Builder(IconCompat.createWithBitmap(bmp)).build()
    }

    /** Plus (zoom in) or minus (zoom out) for the map action strip, which
     *  doesn't allow actions with custom titles. */
    fun zoom(zoomIn: Boolean): CarIcon {
        val s = 96
        val bmp = Bitmap.createBitmap(s, s, Bitmap.Config.ARGB_8888)
        val c = Canvas(bmp)
        val p = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.WHITE; style = Paint.Style.STROKE; strokeWidth = 12f; strokeCap = Paint.Cap.ROUND
        }
        c.drawLine(16f, s / 2f, s - 16f, s / 2f, p)
        if (zoomIn) c.drawLine(s / 2f, 16f, s / 2f, s - 16f, p)
        return CarIcon.Builder(IconCompat.createWithBitmap(bmp)).build()
    }

    /** Filled circle to start a hike, square to stop it (hike button is icon-only:
     *  the navigation action strip allows only one action with a custom title). */
    fun hike(recording: Boolean): CarIcon {
        val s = 96
        val bmp = Bitmap.createBitmap(s, s, Bitmap.Config.ARGB_8888)
        val c = Canvas(bmp)
        val p = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.WHITE; style = Paint.Style.FILL }
        if (recording) c.drawRect(22f, 22f, s - 22f, s - 22f, p) else c.drawCircle(s / 2f, s / 2f, s / 3f, p)
        return CarIcon.Builder(IconCompat.createWithBitmap(bmp)).build()
    }

    fun forSymbol(ctx: CarContext, symbol: String): Pair<Int, CarIcon> = when (symbol) {
        "left" -> Maneuver.TYPE_TURN_NORMAL_LEFT to arrow(ctx, -90f)
        "right" -> Maneuver.TYPE_TURN_NORMAL_RIGHT to arrow(ctx, 90f)
        "slight_left" -> Maneuver.TYPE_TURN_SLIGHT_LEFT to arrow(ctx, -45f)
        "slight_right" -> Maneuver.TYPE_TURN_SLIGHT_RIGHT to arrow(ctx, 45f)
        "sharp_left" -> Maneuver.TYPE_TURN_SHARP_LEFT to arrow(ctx, -135f)
        "sharp_right" -> Maneuver.TYPE_TURN_SHARP_RIGHT to arrow(ctx, 135f)
        "uturn" -> Maneuver.TYPE_U_TURN_LEFT to arrow(ctx, 180f)
        "roundabout" -> Maneuver.TYPE_ROUNDABOUT_ENTER_CCW to arrow(ctx, 45f)
        "arrive" -> Maneuver.TYPE_DESTINATION to flag(ctx)
        else -> Maneuver.TYPE_STRAIGHT to arrow(ctx, 0f)
    }
}

/** Root car screen: NavigationTemplate with map actions and guidance. */
class CarMapScreen(ctx: CarContext, private val renderer: CarMapRenderer) : Screen(ctx) {
    private val nav = ctx.getCarService(NavigationManager::class.java)
    private var target: CarTarget? = null
    private var route: CarRouteData? = null
    private var stepIndex = 0
    /** Past the end of the road: straight-line guidance for the final leg.
     *  Only set when the route's end is reached, never because a fetch failed. */
    private var pastRoadEnd = false
    /** The route came from Directions this trip (not the offline cache). */
    private var routeFresh = false
    private var routeInFlight = false
    /** Earliest next Directions request (backoff 5 s .. 60 s). */
    private var nextRouteAttempt = 0L
    private var step: Step? = null
    private var stepDistance = 0.0
    private var total = 0.0
    private var seconds = 0.0
    private val listener: (Boolean) -> Unit = { _ ->
        renderer.draw()
        invalidate()
    }
    private val phoneListener: (CarPhoneDirections) -> Unit = { applyPhoneDirections(it) }
    private var sessionFromPhone = false
    private var phoneTargetId: String? = null
    private var phoneTripDismissedId: String? = null
    private var endingFromPhone = false
    private var navStarted = false

    // Google Play review mode: only enabled by Android Auto's host callback.
    private val autoDriveHandler = android.os.Handler(android.os.Looper.getMainLooper())
    private var autoDriveEnabled = false
    private var autoDriveRunning = false
    private var autoDriveDestroyed = false
    private var autoDrivePath: List<LatLon> = emptyList()
    private var autoDriveRoute: CarRouteData? = null
    private var autoDriveAlong = 0.0
    private var autoDriveSpeed = 15.0
    private var autoDriveWait = 0
    private val autoDriveTick = object : Runnable {
        override fun run() {
            if (!autoDriveEnabled || !autoDriveRunning || autoDriveDestroyed || target == null) return
            if (advanceAutoDrive()) autoDriveHandler.postDelayed(this, 1000L)
            else autoDriveRunning = false
        }
    }

    private fun startAutoDrive() {
        autoDriveHandler.removeCallbacks(autoDriveTick)
        autoDriveRunning = autoDriveEnabled && !autoDriveDestroyed && target != null
        autoDrivePath = emptyList()
        autoDriveRoute = null
        autoDriveAlong = 0.0
        autoDriveWait = 0
        if (autoDriveRunning) autoDriveHandler.post(autoDriveTick)
    }

    private fun stopAutoDrive() {
        autoDriveHandler.removeCallbacks(autoDriveTick)
        autoDriveRunning = false
        autoDrivePath = emptyList()
        autoDriveRoute = null
        renderer.clearSimulatedDrive()
    }

    private fun interpolateDrive(a: LatLon, b: LatLon, fraction: Double): LatLon {
        var deltaLon = b.lon - a.lon
        if (deltaLon > 180) deltaLon -= 360
        if (deltaLon < -180) deltaLon += 360
        var lon = a.lon + deltaLon * fraction
        if (lon > 180) lon -= 360
        if (lon < -180) lon += 360
        return LatLon(a.lat + (b.lat - a.lat) * fraction, lon)
    }

    /** Move along the chosen route when the host requests a simulated drive.
     *  Returns false after reaching the destination. */
    private fun advanceAutoDrive(): Boolean {
        val t = target ?: return false
        renderer.beginSimulatedDrive()
        val here = renderer.last
        if (here == null) {
            val initial = route?.geometry?.firstOrNull()
                ?: LatLon(if (t.pos.lat > 89.9) t.pos.lat - 0.005 else t.pos.lat + 0.005, t.pos.lon)
            renderer.setSimulatedLocation(initial)
            onLocation(initial)
            return true
        }
        if (route == null) {
            if (routeInFlight && autoDriveWait < 15) {
                autoDriveWait++
                return true
            }
            if (!routeInFlight && autoDriveWait == 0) {
                autoDriveWait++
                onLocation(here)
                return true
            }
        }
        if (autoDrivePath.isEmpty() || autoDriveRoute !== route) {
            autoDriveRoute = route
            val points = mutableListOf(here)
            route?.geometry?.let { g ->
                if (g.size >= 2) {
                    val projection = CarGeo.project(here, g)
                    val i = projection.segmentIndex.coerceIn(0, g.size - 2)
                    val a = g[i]
                    val b = g[i + 1]
                    val k = kotlin.math.cos(Math.toRadians(here.lat))
                    fun longitudeDelta(from: Double, to: Double): Double {
                        var d = to - from
                        if (d > 180) d -= 360
                        if (d < -180) d += 360
                        return d
                    }
                    val dx = longitudeDelta(a.lon, b.lon) * k
                    val dy = b.lat - a.lat
                    val denominator = dx * dx + dy * dy
                    val f = if (denominator > 0) {
                        ((longitudeDelta(a.lon, here.lon) * k * dx + (here.lat - a.lat) * dy) / denominator)
                            .coerceIn(0.0, 1.0)
                    } else 0.0
                    points.add(interpolateDrive(a, b, f))
                    points.addAll(g.drop(i + 1))
                } else {
                    points.addAll(g)
                }
            }
            points.add(t.pos)
            autoDrivePath = points
            autoDriveAlong = 0.0
            // Complete even a long route within about 30 seconds for review.
            autoDriveSpeed = max(15.0, CarGeo.polylineLength(points) / 30.0)
        }
        val length = CarGeo.polylineLength(autoDrivePath)
        autoDriveAlong = min(length, autoDriveAlong + autoDriveSpeed)
        var remaining = autoDriveAlong
        var next = autoDrivePath.last()
        for (i in 0 until autoDrivePath.size - 1) {
            val a = autoDrivePath[i]
            val b = autoDrivePath[i + 1]
            val segment = CarGeo.distance(a, b)
            if (segment > 0 && remaining <= segment) {
                next = interpolateDrive(a, b, (remaining / segment).coerceIn(0.0, 1.0))
                break
            }
            remaining -= segment
        }
        renderer.setSimulatedLocation(next)
        onLocation(next)
        return autoDriveAlong < length
    }

    init {
        // Pan gestures from the head unit move the map (handled by the
        // extension's default gesture handler).
        marker = "atlix-map"
        nav.setNavigationManagerCallback(object : NavigationManagerCallback {
            override fun onStopNavigation() = endNavigation()
            override fun onAutoDriveEnabled() {
                autoDriveHandler.post {
                    if (autoDriveDestroyed) return@post
                    autoDriveEnabled = true
                    if (target != null && !autoDriveRunning) startAutoDrive()
                }
            }
        })
        CarBridge.addListener(listener)
        CarBridge.addPhoneListener(phoneListener)
        CarBridge.requestSnapshot()
        CarBridge.requestPhoneDirections()
        applyPhoneDirections(CarBridge.phoneDirections)
        renderer.onLocation = { onLocation(it) }
        lifecycle.addObserver(object : androidx.lifecycle.DefaultLifecycleObserver {
            override fun onDestroy(owner: androidx.lifecycle.LifecycleOwner) {
                autoDriveDestroyed = true
                autoDriveEnabled = false
                stopAutoDrive()
                CarBridge.removeListener(listener)
                CarBridge.removePhoneListener(phoneListener)
                if (navStarted) {
                    nav.navigationEnded()
                    navStarted = false
                }
                nav.clearNavigationManagerCallback()
            }
        })
    }

    private fun metric() = CarBridge.snapshot.metric

    private fun dist(raw: Double): Distance {
        val m = if (raw.isFinite() && raw >= 0.0) raw else 0.0
        return if (metric()) {
            if (m >= 1000) Distance.create(m / 1000, Distance.UNIT_KILOMETERS) else Distance.create(m, Distance.UNIT_METERS)
        } else {
            val mi = m / 1609.344
            if (mi >= 0.2) Distance.create(mi, Distance.UNIT_MILES) else Distance.create(m * 3.28084, Distance.UNIT_FEET)
        }
    }

    fun startNavigation(t: CarTarget, preloadedRoute: CarRouteData? = null) {
        sessionFromPhone = false
        startNavigationInternal(t, preloadedRoute)
    }

    private fun startNavigationInternal(t: CarTarget, preloadedRoute: CarRouteData? = null) {
        stopAutoDrive()
        CarBridge.cancelRouteRequests()
        target = t; route = preloadedRoute; step = null; stepIndex = 0
        pastRoadEnd = false; routeFresh = (preloadedRoute != null); routeInFlight = false
        nextRouteAttempt = 0L; resetRerouteTracking()
        if (!navStarted) {
            nav.navigationStarted()
            navStarted = true
        }
        renderer.placeVehicleForGuidance()
        // Fetches the road route now, or on the first GPS fix if there is none yet.
        renderer.last?.let { onLocation(it) }
        if (autoDriveEnabled) startAutoDrive()
        invalidate()
    }

    // Reroute tracking: mirrors WaypointDirectionsCubit on the phone.
    private var offRouteFixes = 0
    private var wrongWayFixes = 0
    private val recentFixes = ArrayList<Triple<LatLon, Double, Long>>()
    private var prevFix: LatLon? = null
    private var backoffIndex = 0
    private val rerouteBackoffSteps = longArrayOf(5_000L, 10_000L, 20_000L, 40_000L, 60_000L)
    private var rerouteFailed = false
    private var rerouteWasReroute = false
    private var wrongWayNow = false

    private fun resetRerouteTracking() {
        offRouteFixes = 0; wrongWayFixes = 0; recentFixes.clear(); prevFix = null
        backoffIndex = 0; rerouteFailed = false; wrongWayNow = false
    }

    private fun updateWrongWay(here: LatLon, r: CarRouteData): Boolean {
        val proj = CarGeo.project(here, r.geometry)
        val onLine = proj.distance <= 60
        val prev = prevFix
        if (prev != null && CarGeo.distance(prev, here) >= 5) {
            val wrong = onLine && CarGeo.bearingDifference(CarGeo.bearing(prev, here), proj.segmentBearing) >= 120
            wrongWayFixes = if (wrong) wrongWayFixes + 1 else 0
        }
        if (prev == null || CarGeo.distance(prev, here) >= 1) prevFix = here
        val now = System.currentTimeMillis()
        if (onLine) recentFixes.add(Triple(here, proj.along, now)) else { recentFixes.clear(); wrongWayFixes = 0 }
        recentFixes.removeAll { now - it.third > 20_000L }
        var dropping = false
        for (f in recentFixes) {
            val age = now - f.third
            if (age in 8_000L..15_000L) { if (f.second - proj.along >= 30) dropping = true; break }
        }
        return wrongWayFixes >= 3 || dropping
    }

    /** None yet, off route for 3 fixes, or wrong way; nothing in flight, backoff allows. */
    private fun shouldFetchRoute(here: LatLon): Boolean {
        if (target == null || routeInFlight || System.currentTimeMillis() < nextRouteAttempt) return false
        val r = route
        if (r == null || !routeFresh) return true
        if (pastRoadEnd && CarGeo.distance(here, r.end) < 100) return false
        if (CarGeo.distance(here, target!!.pos) < 25) return false
        val off = CarGeo.distanceToLine(here, r.geometry) > 60
        offRouteFixes = if (off) offRouteFixes + 1 else 0
        return offRouteFixes >= 3 || wrongWayNow
    }

    private fun backoff() {
        nextRouteAttempt = System.currentTimeMillis() + rerouteBackoffSteps[min(backoffIndex, rerouteBackoffSteps.size - 1)]
        backoffIndex++
    }

    private fun fetchRoute(here: LatLon) {
        val t = target ?: return
        routeInFlight = true
        rerouteWasReroute = route != null && routeFresh
        CarBridge.requestRoute(t, here) { r, fresh ->
            if (target?.id != t.id) return@requestRoute
            routeInFlight = false
            if (fresh && r != null) {
                route = r; routeFresh = true; stepIndex = 0; pastRoadEnd = false
                rerouteFailed = false; offRouteFixes = 0; wrongWayFixes = 0; recentFixes.clear()
                backoffIndex = 0
                // At least 15 s between successful reroutes (avoids route churn).
                nextRouteAttempt = System.currentTimeMillis() + 15_000L
            } else {
                if (route == null && r != null) {
                    route = r; stepIndex = 0 // cached copy until a fresh one arrives
                }
                if (rerouteWasReroute) rerouteFailed = true
                backoff()
            }
            renderer.last?.let { onLocation(it) }
        }
    }

    /** Mirrors the phone's in-app directions on Android Auto. */
    private fun applyPhoneDirections(pd: CarPhoneDirections) {
        if (pd.active) {
            if (target != null && sessionFromPhone && phoneTargetId == pd.id) return
            if (phoneTripDismissedId == pd.id) return
            phoneTripDismissedId = null
            if (target != null) {
                endingFromPhone = true
                endNavigation()
                endingFromPhone = false
            }
            runCatching { screenManager.popToRoot() }
            sessionFromPhone = true
            phoneTargetId = pd.id
            startNavigationInternal(CarTarget(pd.id, pd.name, pd.pos))
        } else {
            phoneTripDismissedId = null
            if (target != null && sessionFromPhone) {
                endingFromPhone = true
                endNavigation()
                endingFromPhone = false
            }
            phoneTargetId = null
        }
    }

    private fun endNavigation() {
        stopAutoDrive()
        val hadTarget = target != null
        val wasFromPhone = sessionFromPhone
        if (hadTarget && !endingFromPhone && (wasFromPhone || CarBridge.phoneDirections.active)) {
            if (wasFromPhone) phoneTripDismissedId = phoneTargetId
            CarBridge.notifyNavigationEnded()
        }
        sessionFromPhone = false
        if (navStarted) {
            nav.navigationEnded()
            navStarted = false
        }
        target = null; route = null; step = null
        routeFresh = false; routeInFlight = false; pastRoadEnd = false
        CarBridge.cancelRouteRequests()
        renderer.guide = emptyList()
        renderer.endGuidancePlacement()
        invalidate()
    }

    private fun setStep(symbol: String, text: String, d: Double, tot: Double, secs: Double, iconOverride: CarIcon? = null) {
        val (type, icon) = CarIcons.forSymbol(carContext, symbol)
        // Longest first; Android Auto shows the first variant that fits, so a
        // narrow card can drop "onto <road>".
        val variants = CarGuidanceView.instructionVariants(text)
        val cue = CarText.Builder(variants.first()).apply { variants.drop(1).forEach { addVariant(it) } }.build()
        val builtStep = Step.Builder(cue).setManeuver(Maneuver.Builder(type).setIcon(iconOverride ?: icon).build()).build()
        step = builtStep
        stepDistance = d; total = tot; seconds = secs
        val t = target
        if (navStarted && t != null) {
            val remSecs = if (secs.isFinite() && secs >= 0.0) secs.toLong() else 0L
            val arrive = DateTimeWithZone.create(System.currentTimeMillis() + remSecs * 1000L, TimeZone.getDefault())
            val destEstimate = TravelEstimate.Builder(dist(tot), arrive)
                .setRemainingTimeSeconds(remSecs)
                .build()
            val stepRemSecs = if (tot > 0.0 && d.isFinite() && d >= 0.0) {
                (remSecs * (d / tot).coerceIn(0.0, 1.0)).toLong()
            } else 0L
            val stepArrive = DateTimeWithZone.create(System.currentTimeMillis() + stepRemSecs * 1000L, TimeZone.getDefault())
            val stepEstimate = TravelEstimate.Builder(dist(d), stepArrive)
                .setRemainingTimeSeconds(stepRemSecs)
                .build()
            val trip = Trip.Builder()
                .addDestination(Destination.Builder().setName(t.name.ifBlank { "Destination" }).build(), destEstimate)
                .addStep(builtStep, stepEstimate)
                .setLoading(false)
                .build()
            nav.updateTrip(trip)
        }
        invalidate()
    }

    private fun onLocation(here: LatLon) {
        val t = target ?: return
        val toTarget = CarGeo.distance(here, t.pos)
        if (toTarget < 25) { route?.let { renderer.guide = listOf(CarGuidanceView.remainingRoute(here, it.geometry), emptyList()) }; return setStep("arrive", "Arrived at " + t.name, 0.0, 0.0, 0.0) }
        wrongWayNow = route?.let { r -> if (routeFresh && !pastRoadEnd) updateWrongWay(here, r) else false } ?: false
        route?.let { if (CarGeo.distanceToLine(here, it.geometry) <= 60 && !wrongWayNow) { backoffIndex = 0; rerouteFailed = false } }
        if (shouldFetchRoute(here)) fetchRoute(here)
        val r = route
        if (r != null) {
            val proj = CarGeo.project(here, r.geometry)
            val onRoute = proj.distance <= 60
            pastRoadEnd = false // recomputed every fix, so leaving the road end allows rerouting again
            if (onRoute && r.steps.size > 1) {
                if (stepIndex == 0) stepIndex = 1
                while (stepIndex < r.steps.size - 1) {
                    val mp = CarGeo.project(r.steps[stepIndex].pos, r.geometry)
                    val later = proj.segmentIndex > mp.segmentIndex || (proj.segmentIndex == mp.segmentIndex && proj.along > mp.along + 30)
                    if (proj.along > mp.along + 5 && later) stepIndex++ else break
                }
                while (stepIndex > 1) {
                    val pp = CarGeo.project(r.steps[stepIndex - 1].pos, r.geometry)
                    if (proj.along < pp.along - 10 && proj.segmentIndex <= pp.segmentIndex) stepIndex-- else break
                }
            }
            stepIndex = stepIndex.coerceIn(0, max(0, r.steps.size - 1))
            val toRoadEnd = CarGeo.distance(here, r.end)
            val nearRoadEnd = toRoadEnd < 100 && proj.along >= CarGeo.polylineLength(r.geometry) - 200
            if (nearRoadEnd && r.offRoadMeters <= 50 && toRoadEnd < 40 && onRoute) { renderer.guide = listOf(CarGuidanceView.remainingRoute(here, r.geometry), emptyList()); return setStep("arrive", "Arrived at " + t.name, 0.0, 0.0, 0.0) }
            if (nearRoadEnd && r.offRoadMeters > 50 && (toRoadEnd < 40 || onRoute)) pastRoadEnd = true
        }
        if (r != null && !pastRoadEnd && r.steps.isNotEmpty()) {
                val s = r.steps[stepIndex]
                val toStep = CarGeo.distance(here, s.pos)
                // Same formula as carRemaining() in lib/services/car/car_directions.dart:
                // steps start at their maneuver, so we're on step k-1 approaching k.
                val ahead = r.steps.drop(stepIndex)
                val rest = ahead.sumOf { it.distance }
                val prev = r.steps.getOrNull(stepIndex - 1)
                val approach = if (prev != null && prev.distance > 0) prev.duration * min(1.0, toStep / prev.distance) else 0.0
                val secs = approach + ahead.sumOf { it.duration } + r.offRoadMeters / 1.4
                // Hide the part of the route already driven.
                renderer.guide = listOf(CarGuidanceView.remainingRoute(here, r.geometry), if (r.offRoadMeters > 50) listOf(r.end, t.pos) else emptyList())
                val text = if (rerouteWasReroute && routeInFlight) "Recalculating…" else if (rerouteFailed) "Couldn't recalculate, retrying" else s.instruction.ifEmpty { s.road }
                return setStep(s.symbol, text, toStep, toStep + rest + r.offRoadMeters, secs)
        }
        val b = CarGeo.bearing(here, t.pos)
        val rel = ((b - renderer.course + 360) % 360).toFloat()
        renderer.guide = listOf(emptyList(), listOf(here, t.pos))
        val why = CarBridge.straightLineStatus?.takeIf { route == null && it.first == t.id }?.second
        setStep("straight", "Head " + CarGeo.compass(b) + " · " + CarGeo.format(toTarget, metric()) + " to " + t.name +
            (if (why != null) " · $why" else ""),
            toTarget, toTarget, toTarget / 1.4, CarIcons.arrow(carContext, rel))
    }

    private fun trackingAction(): Action {
        val snap = CarBridge.snapshot
        val recording = snap.recordingStatus == "recording" || snap.recordingStatus == "paused"
        // Icon only: next to "Waypoints" a second custom title breaks the
        // navigation action strip limit (1) and crashes the car screen.
        // Always shown so tapping explains why tracking cannot start.
        return Action.Builder().setIcon(CarIcons.hike(recording)).setOnClickListener {
            CarBridge.setRecording(!recording) { err ->
                CarToast.makeText(
                    carContext,
                    err ?: if (recording) "Tracking stopped. Save it on your phone when you're parked." else "Tracking started.",
                    CarToast.LENGTH_LONG,
                ).show()
            }
        }.build()
    }

    override fun onGetTemplate(): Template {
        val strip = ActionStrip.Builder()
        if (target != null) {
            strip.addAction(Action.Builder().setTitle("End").setOnClickListener { endNavigation() }.build())
        } else {
            strip.addAction(Action.Builder().setTitle("Waypoints").setOnClickListener {
                screenManager.push(WaypointListScreen(carContext, renderer) { startNavigation(it) })
            }.build())
            strip.addAction(trackingAction())
        }
        val mapStrip = ActionStrip.Builder()
            .addAction(Action.PAN)
            .addAction(Action.Builder().setIcon(CarIcons.arrow(carContext, 0f)).setOnClickListener { renderer.recenter() }.build())
            // Icon only: the map action strip allows no actions with custom
            // titles, so "+" / "-" titles threw IllegalArgumentException and
            // crashed Android Auto as soon as the map screen was shown.
            .addAction(Action.Builder().setIcon(CarIcons.zoom(true)).setOnClickListener { renderer.zoom(1.0) }.build())
            .addAction(Action.Builder().setIcon(CarIcons.zoom(false)).setOnClickListener { renderer.zoom(-1.0) }.build())
            .build()
        val b = NavigationTemplate.Builder().setActionStrip(strip.build()).setMapActionStrip(mapStrip)
        val s = step
        if (target != null && s != null) {
            b.setNavigationInfo(RoutingInfo.Builder().setCurrentStep(s, dist(stepDistance)).build())
            val remSecs = if (seconds.isFinite() && seconds >= 0.0) seconds.toLong() else 0L
            val arrive = DateTimeWithZone.create(System.currentTimeMillis() + remSecs * 1000L, TimeZone.getDefault())
            b.setDestinationTravelEstimate(
                TravelEstimate.Builder(dist(total), arrive).setRemainingTimeSeconds(remSecs).build())
        }
        b.setPanModeListener { }
        return b.build()
    }

}

/** Waypoints + Back to Truck/Camp sorted by distance. */
class WaypointListScreen(
    ctx: CarContext, private val renderer: CarMapRenderer, private val onPick: (CarTarget) -> Unit,
) : Screen(ctx) {
    override fun onGetTemplate(): Template {
        val snap = CarBridge.snapshot
        val here = renderer.last
        val limit = runCatching {
            carContext.getCarService(ConstraintManager::class.java)
                .getContentLimit(ConstraintManager.CONTENT_LIMIT_TYPE_PLACE_LIST)
        }.getOrDefault(6)
        val targets = mutableListOf<Pair<CarTarget, String>>()
        snap.camp?.let { targets.add(it to "Back to") }
        snap.waypoints.map { w -> w to (here?.let { CarGeo.distance(it, w.pos) } ?: 0.0) }
            .sortedBy { it.second }
            .forEach { (w, _) -> targets.add(CarTarget(w.id, w.name, w.pos) to w.type) }
        val items = ItemList.Builder()
        targets.take(limit.coerceAtLeast(1)).forEach { (t, label) ->
            val row = Row.Builder().setTitle(t.name.ifBlank { label.ifBlank { "Waypoint" } })
            // PlaceListNavigationTemplate requires a DistanceSpan on non-browsable rows.
            if (here != null) {
                val tail = label.ifBlank { null }?.let { " · $it" }.orEmpty()
                val distanceText = SpannableString(" $tail")
                distanceText.setSpan(
                    DistanceSpan.create(carDistance(CarGeo.distance(here, t.pos), snap.metric)),
                    0,
                    1,
                    Spannable.SPAN_INCLUSIVE_INCLUSIVE,
                )
                row.addText(distanceText)
            } else {
                row.setBrowsable(true)
                row.addText(listOfNotNull(label.ifBlank { null }, "Waiting for GPS fix").joinToString(" · "))
            }
            items.addItem(row
                .setMetadata(Metadata.Builder().setPlace(
                    Place.Builder(CarLocation.create(t.pos.lat, t.pos.lon)).setMarker(PlaceMarker.Builder().build()).build()
                ).build())
                .setOnClickListener { screenManager.pop(); onPick(t) }
                .build())
        }
        if (targets.isEmpty()) items.setNoItemsMessage("Save waypoints on your phone to see them here.")
        return PlaceListNavigationTemplate.Builder()
            .setTitle("Waypoints")
            .setHeaderAction(Action.BACK)
            .setItemList(items.build())
            .build()
    }
}
