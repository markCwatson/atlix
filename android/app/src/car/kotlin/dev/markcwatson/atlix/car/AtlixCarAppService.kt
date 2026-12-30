package dev.markcwatson.atlix.car

import android.content.Intent
import android.content.pm.ApplicationInfo
import android.graphics.*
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
    private var circles: CircleAnnotationManager? = null
    private var lines: PolylineAnnotationManager? = null
    var guide: List<List<LatLon>> = emptyList()
        set(v) { field = v; draw() }

    override fun onAttached(mapboxCarMapSurface: MapboxCarMapSurface) {
        surface = mapboxCarMapSurface
        val ms = mapboxCarMapSurface.mapSurface
        ms.mapboxMap.loadStyle(Style.SATELLITE_STREETS) {
            lines = ms.annotations.createPolylineAnnotationManager()
            circles = ms.annotations.createCircleAnnotationManager()
            draw()
        }
        ms.location.updateSettings {
            enabled = true
            locationPuck = createDefault2DPuck(withBearing = true)
            puckBearingEnabled = true
            puckBearing = PuckBearing.COURSE
        }
        ms.location.addOnIndicatorPositionChangedListener { p ->
            val here = LatLon(p.latitude(), p.longitude())
            last?.let { if (CarGeo.distance(it, here) > 3) course = CarGeo.bearing(it, here) }
            last = here
            if (following) ms.mapboxMap.setCamera(CameraOptions.Builder().center(p).zoom(15.0).build())
            onLocation?.invoke(here)
        }
    }

    override fun onDetached(mapboxCarMapSurface: MapboxCarMapSurface) {
        surface = null; circles = null; lines = null
    }

    fun zoom(delta: Double) {
        val m = surface?.mapSurface?.mapboxMap ?: return
        m.setCamera(CameraOptions.Builder().zoom(m.cameraState.zoom + delta).build())
    }

    fun pan(dx: Float, dy: Float) {
        val m = surface?.mapSurface?.mapboxMap ?: return
        following = false
        val c = m.cameraState.center
        val sc = m.pixelForCoordinate(c)
        val moved = m.coordinateForPixel(com.mapbox.maps.ScreenCoordinate(sc.x + dx, sc.y + dy))
        m.setCamera(CameraOptions.Builder().center(moved).build())
    }

    fun recenter() {
        following = true
        last?.let { l ->
            surface?.mapSurface?.mapboxMap?.setCamera(
                CameraOptions.Builder().center(Point.fromLngLat(l.lon, l.lat)).zoom(15.0).build())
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
        mapboxMapInstaller()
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
    /** Earliest next Directions request, and the backoff (15 s .. 5 min). */
    private var nextRouteAttempt = 0L
    private var routeBackoffMs = 15_000L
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

    init {
        // Pan gestures from the head unit move the map (handled by the
        // extension's default gesture handler).
        marker = "atlix-map"
        nav.setNavigationManagerCallback(object : NavigationManagerCallback {
            override fun onStopNavigation() = endNavigation()
        })
        CarBridge.addListener(listener)
        CarBridge.addPhoneListener(phoneListener)
        CarBridge.requestSnapshot()
        CarBridge.requestPhoneDirections()
        applyPhoneDirections(CarBridge.phoneDirections)
        renderer.onLocation = { onLocation(it) }
        lifecycle.addObserver(object : androidx.lifecycle.DefaultLifecycleObserver {
            override fun onDestroy(owner: androidx.lifecycle.LifecycleOwner) {
                CarBridge.removeListener(listener)
                CarBridge.removePhoneListener(phoneListener)
                if (target != null) nav.navigationEnded()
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
        CarBridge.cancelRouteRequests()
        target = t; route = preloadedRoute; step = null; stepIndex = 0
        pastRoadEnd = false; routeFresh = (preloadedRoute != null); routeInFlight = false
        nextRouteAttempt = 0L; routeBackoffMs = 15_000L
        nav.navigationStarted()
        // Fetches the road route now, or on the first GPS fix if there is none yet.
        renderer.last?.let { onLocation(it) }
        invalidate()
    }

    /** None yet or off route, not past the road end, nothing in flight, backoff allows. */
    private fun shouldFetchRoute(here: LatLon): Boolean {
        if (target == null || pastRoadEnd || routeInFlight || System.currentTimeMillis() < nextRouteAttempt) return false
        val r = route
        if (r == null || !routeFresh) return true
        return CarGeo.distanceToLine(here, r.geometry) > 60
    }

    private fun backoff() {
        nextRouteAttempt = System.currentTimeMillis() + routeBackoffMs
        routeBackoffMs = (routeBackoffMs * 2).coerceAtMost(300_000L)
    }

    private fun fetchRoute(here: LatLon) {
        val t = target ?: return
        routeInFlight = true
        CarBridge.requestRoute(t, here) { r, fresh ->
            if (target?.id != t.id) return@requestRoute
            routeInFlight = false
            if (fresh && r != null) {
                route = r; routeFresh = true; stepIndex = 0
            } else if (route == null && r != null) {
                route = r; stepIndex = 0 // cached copy until a fresh one arrives
            }
            backoff()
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
        val hadTarget = target != null
        val wasFromPhone = sessionFromPhone
        if (hadTarget && !endingFromPhone && (wasFromPhone || CarBridge.phoneDirections.active)) {
            if (wasFromPhone) phoneTripDismissedId = phoneTargetId
            CarBridge.notifyNavigationEnded()
        }
        sessionFromPhone = false
        if (target != null) nav.navigationEnded()
        target = null; route = null; step = null
        routeFresh = false; routeInFlight = false; pastRoadEnd = false
        CarBridge.cancelRouteRequests()
        renderer.guide = emptyList()
        invalidate()
    }

    private fun setStep(symbol: String, text: String, d: Double, tot: Double, secs: Double, iconOverride: CarIcon? = null) {
        val (type, icon) = CarIcons.forSymbol(carContext, symbol)
        step = Step.Builder(text).setManeuver(Maneuver.Builder(type).setIcon(iconOverride ?: icon).build()).build()
        stepDistance = d; total = tot; seconds = secs
        invalidate()
    }

    private fun onLocation(here: LatLon) {
        val t = target ?: return
        val toTarget = CarGeo.distance(here, t.pos)
        if (toTarget < 25) return setStep("arrive", "Arrived at " + t.name, 0.0, 0.0, 0.0)
        route?.let { if (CarGeo.distanceToLine(here, it.geometry) <= 60) routeBackoffMs = 15_000L }
        if (shouldFetchRoute(here)) fetchRoute(here)
        val r = route
        if (r != null && !pastRoadEnd) {
            while (stepIndex < r.steps.size - 1 && CarGeo.distance(here, r.steps[stepIndex].pos) < 30) stepIndex++
            if (CarGeo.distance(here, r.end) < 40 || stepIndex >= r.steps.size) {
                pastRoadEnd = true
                if (r.offRoadMeters <= 50) return setStep("arrive", "Arrived at " + t.name, 0.0, 0.0, 0.0)
            } else {
                val s = r.steps[stepIndex]
                val toStep = CarGeo.distance(here, s.pos)
                // Same formula as carRemaining() in lib/services/car/car_directions.dart:
                // steps start at their maneuver, so we're on step k-1 approaching k.
                val ahead = r.steps.drop(stepIndex)
                val rest = ahead.sumOf { it.distance }
                val prev = r.steps.getOrNull(stepIndex - 1)
                val approach = if (prev != null && prev.distance > 0) prev.duration * min(1.0, toStep / prev.distance) else 0.0
                val secs = approach + ahead.sumOf { it.duration } + r.offRoadMeters / 1.4
                renderer.guide = listOf(r.geometry, if (r.offRoadMeters > 50) listOf(r.end, t.pos) else emptyList())
                return setStep(s.symbol, s.instruction.ifEmpty { s.road }, toStep, toStep + rest + r.offRoadMeters, secs)
            }
        }
        val b = CarGeo.bearing(here, t.pos)
        val rel = ((b - renderer.course + 360) % 360).toFloat()
        renderer.guide = listOf(emptyList(), listOf(here, t.pos))
        setStep("straight", "Head " + CarGeo.compass(b) + " · " + CarGeo.format(toTarget, metric()) + " to " + t.name,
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
            val d = here?.let { CarGeo.format(CarGeo.distance(it, t.pos), snap.metric) }
            val sub = listOfNotNull(d, label.ifBlank { null }).joinToString(" · ")
            val row = Row.Builder().setTitle(t.name.ifBlank { label.ifBlank { "Waypoint" } })
            if (sub.isNotBlank()) row.addText(sub)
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
