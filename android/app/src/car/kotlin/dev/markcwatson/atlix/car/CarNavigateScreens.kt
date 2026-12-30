package dev.markcwatson.atlix.car

import android.text.Spannable
import android.text.SpannableString
import androidx.car.app.CarContext
import androidx.car.app.Screen
import androidx.car.app.constraints.ConstraintManager
import androidx.car.app.model.*
import androidx.car.app.navigation.model.PlaceListNavigationTemplate
import androidx.car.app.navigation.model.RoutePreviewNavigationTemplate
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner

/**
 * Displays place search results for an Android Auto "Navigate to X" intent.
 * Picking a result opens [NavigatePreviewScreen] to preview the route and
 * start turn-by-turn navigation.
 */
class NavigateSearchScreen(
    ctx: CarContext,
    private val renderer: CarMapRenderer,
    private val request: NavigateRequest.Search,
    private val onPick: (CarTarget) -> Unit,
    private val searchProvider: (String, LatLon?, Int, (CarPlaceSearchOutcome) -> Unit) -> Unit =
        { q, bias, limit, cb -> CarPlaceSearch.searchAsync(ctx, q, bias, limit, cb) },
) : Screen(ctx) {
    private var loading = true
    private var results: List<CarPlaceResult> = emptyList()
    private var errorMessage: String? = null
    private var destroyed = false
    private var searchSeq = 0

    init {
        marker = "atlix-nav-search"
        lifecycle.addObserver(object : DefaultLifecycleObserver {
            override fun onDestroy(owner: LifecycleOwner) {
                destroyed = true
            }
        })
        runSearch()
    }

    private fun contentLimit(): Int = runCatching {
        carContext.getCarService(ConstraintManager::class.java)
            .getContentLimit(ConstraintManager.CONTENT_LIMIT_TYPE_PLACE_LIST)
    }.getOrDefault(6).coerceAtLeast(1)

    private fun runSearch() {
        val seq = ++searchSeq
        loading = true
        errorMessage = null
        results = emptyList()
        invalidate()
        val bias = request.bias ?: renderer.last
        searchProvider(request.query, bias, contentLimit()) { outcome ->
            if (destroyed || seq != searchSeq) return@searchProvider
            loading = false
            when (outcome) {
                is CarPlaceSearchOutcome.Success -> {
                    results = outcome.results
                    errorMessage = null
                }
                is CarPlaceSearchOutcome.Failure -> {
                    results = emptyList()
                    errorMessage = outcome.message
                }
            }
            invalidate()
        }
    }

    override fun onGetTemplate(): Template {
        val title = "Navigate to ${request.query}"
        val builder = PlaceListNavigationTemplate.Builder()
            .setTitle(title)
            .setHeaderAction(Action.BACK)

        if (loading) {
            return builder.setLoading(true).build()
        }

        val err = errorMessage
        if (err != null) {
            builder.setItemList(ItemList.Builder().setNoItemsMessage(err).build())
            builder.setActionStrip(
                ActionStrip.Builder()
                    .addAction(Action.Builder().setTitle("Retry").setOnClickListener { runSearch() }.build())
                    .build()
            )
            return builder.build()
        }

        val items = ItemList.Builder()
        if (results.isEmpty()) {
            items.setNoItemsMessage("No results for \"${request.query}\"")
        } else {
            val here = renderer.last
            val metric = CarBridge.snapshot.metric
            results.take(contentLimit()).forEach { r ->
                val row = Row.Builder()
                    .setTitle(r.name)
                    .setBrowsable(true)
                if (here != null) {
                    val meters = CarGeo.distance(here, r.pos)
                    val tail = r.subtitle.ifBlank { null }?.let { " · $it" }.orEmpty()
                    val span = SpannableString(" $tail")
                    span.setSpan(
                        DistanceSpan.create(carDistance(meters, metric)),
                        0,
                        1,
                        Spannable.SPAN_INCLUSIVE_INCLUSIVE,
                    )
                    row.addText(span)
                } else if (r.subtitle.isNotBlank()) {
                    row.addText(r.subtitle)
                }
                items.addItem(
                    row.setMetadata(
                        Metadata.Builder().setPlace(
                            Place.Builder(CarLocation.create(r.pos.lat, r.pos.lon))
                                .setMarker(PlaceMarker.Builder().build())
                                .build()
                        ).build()
                    ).setOnClickListener {
                        onPick(r.toTarget())
                    }.build()
                )
            }
        }
        return builder.setItemList(items.build()).build()
    }
}

/**
 * Route preview screen shown after picking a search result from
 * [NavigateSearchScreen]. Fetches the driving route, draws it on the car map,
 * and lets the driver tap "Navigate" to begin turn-by-turn guidance.
 */
class NavigatePreviewScreen(
    ctx: CarContext,
    private val renderer: CarMapRenderer,
    private val target: CarTarget,
    private val onStartNavigation: (CarTarget, CarRouteData?) -> Unit,
    private val routeProvider: (CarTarget, LatLon, (CarRouteData?, Boolean) -> Unit) -> Unit =
        { t, here, cb -> CarBridge.requestRoute(t, here, cb) },
) : Screen(ctx) {
    private var loading = false
    private var route: CarRouteData? = null
    private var routeFailed = false
    private var navStarted = false
    private var destroyed = false

    init {
        marker = "atlix-nav-preview"
        lifecycle.addObserver(object : DefaultLifecycleObserver {
            override fun onDestroy(owner: LifecycleOwner) {
                destroyed = true
                if (!navStarted) renderer.guide = emptyList()
            }
        })
        val here = renderer.last
        if (here != null) {
            loading = true
            routeProvider(target, here) { r, _ ->
                if (destroyed) return@routeProvider
                loading = false
                route = r
                routeFailed = (r == null)
                if (r != null) {
                    renderer.guide = listOf(
                        r.geometry,
                        if (r.offRoadMeters > 50) listOf(r.end, target.pos) else emptyList(),
                    )
                }
                invalidate()
            }
        }
    }

    // uses internal carDistance helper
        override fun onGetTemplate(): Template {
        val builder = RoutePreviewNavigationTemplate.Builder()
            .setTitle(target.name)
            .setHeaderAction(Action.BACK)

        if (loading) {
            return builder.setLoading(true).build()
        }

        val metric = CarBridge.snapshot.metric
        val here = renderer.last
        val r = route
        val titleSpan: CharSequence
        val subtitle: String
        if (r != null) {
            val totalMeters = r.steps.sumOf { it.distance } + r.offRoadMeters
            val totalSecs = (r.steps.sumOf { it.duration } + r.offRoadMeters / 1.4).toLong().coerceAtLeast(60L)
            val s = SpannableString("   ·   ")
            s.setSpan(DurationSpan.create(totalSecs), 0, 1, Spannable.SPAN_INCLUSIVE_INCLUSIVE)
            s.setSpan(
                DistanceSpan.create(carDistance(totalMeters, metric)),
                s.length - 1,
                s.length,
                Spannable.SPAN_INCLUSIVE_INCLUSIVE,
            )
            titleSpan = s
            subtitle = if (r.offRoadMeters > 50) "Road + off-road to ${target.name}" else "Driving route"
        } else if (here != null) {
            val d = CarGeo.distance(here, target.pos)
            val s = SpannableString("  direct")
            s.setSpan(DistanceSpan.create(carDistance(d, metric)), 0, 1, Spannable.SPAN_INCLUSIVE_INCLUSIVE)
            titleSpan = s
            subtitle = if (routeFailed) "Offline — direct guidance" else "Direct route"
        } else {
            val s = SpannableString("  Ready to navigate")
            s.setSpan(DurationSpan.create(0L), 0, 1, Spannable.SPAN_INCLUSIVE_INCLUSIVE)
            titleSpan = s
            subtitle = "Waiting for GPS fix"
        }

        val row = Row.Builder()
            .setTitle(titleSpan)
            .addText(subtitle)
            .build()

        val itemList = ItemList.Builder()
            .addItem(row)
            .setOnSelectedListener { /* single route */ }
            .build()

        val navAction = Action.Builder()
            .setTitle("Navigate")
            .setOnClickListener {
                navStarted = true
                onStartNavigation(target, route)
            }
            .build()

        return builder
            .setItemList(itemList)
            .setNavigateAction(navAction)
            .build()
    }
}

internal fun carDistance(rawMeters: Double, metric: Boolean): Distance {
    val m = if (rawMeters.isFinite() && rawMeters >= 0.0) rawMeters else 0.0
    return if (metric) {
        if (m >= 1000) Distance.create(m / 1000.0, Distance.UNIT_KILOMETERS)
        else Distance.create(m, Distance.UNIT_METERS)
    } else {
        val mi = m / 1609.344
        if (mi >= 0.2) Distance.create(mi, Distance.UNIT_MILES)
        else Distance.create(m * 3.28084, Distance.UNIT_FEET)
    }
}
