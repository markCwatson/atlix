package dev.markcwatson.atlix.car

import androidx.car.app.model.DistanceSpan
import androidx.car.app.model.Row
import androidx.car.app.navigation.model.NavigationTemplate
import androidx.car.app.navigation.model.PlaceListNavigationTemplate
import androidx.car.app.navigation.model.RoutePreviewNavigationTemplate
import androidx.car.app.testing.ScreenController
import androidx.car.app.testing.TestCarContext
import androidx.lifecycle.Lifecycle
import androidx.test.core.app.ApplicationProvider
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** Builds every Android Auto template the app can show, with and without a
 *  GPS fix, and checks the androidx.car.app model validation accepts it. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class CarTemplatesTest {
    private fun testContext(): TestCarContext =
        TestCarContext.createCarContext(ApplicationProvider.getApplicationContext())

    private fun setSnapshot(json: String) {
        val f = CarBridge::class.java.getDeclaredField("snapshot")
        f.isAccessible = true
        f.set(CarBridge, CarSnapshot(JSONObject(json)))
    }

    private fun saved(metric: Boolean) = """
        {"metric":$metric,
         "camp":{"kind":"truck","label":"Back to Truck","lat":44.6400,"lon":-63.5700},
         "waypoints":[
           {"id":"w1","name":"Stand 1","type":"Stand","lat":44.6500,"lon":-63.5800},
           {"id":"w2","name":"","type":"Camp","lat":44.6488,"lon":-63.5752},
           {"id":"w3","name":"Trailhead","type":"","lat":44.6600,"lon":-63.5600},
           {"id":"w4","name":"Far","type":"Parking","lat":45.0,"lon":-64.0},
           {"id":"w5","name":"A","type":"Pin","lat":44.1,"lon":-63.1},
           {"id":"w6","name":"B","type":"Pin","lat":44.2,"lon":-63.2},
           {"id":"w7","name":"C","type":"Pin","lat":44.3,"lon":-63.3},
           {"id":"w8","name":"D","type":"Pin","lat":44.4,"lon":-63.4}
         ]}
    """.trimIndent()

    private val here = LatLon(44.6488, -63.5752)

    @Before
    fun reset() = setSnapshot(saved(false))

    private fun resumed(screen: androidx.car.app.Screen) =
        ScreenController(screen).also { it.moveToState(Lifecycle.State.RESUMED) }

    private fun waypoints(fix: LatLon?): PlaceListNavigationTemplate {
        val renderer = CarMapRenderer { false }.apply { last = fix }
        val screen = WaypointListScreen(testContext(), renderer) {}
        resumed(screen)
        return screen.onGetTemplate() as PlaceListNavigationTemplate
    }

    private fun hasDistance(row: Row): Boolean {
        fun has(t: CharSequence?) = t is android.text.Spanned &&
            t.getSpans(0, t.length, DistanceSpan::class.java).isNotEmpty()
        return has(row.title?.toCharSequence()) || row.texts.any { has(it.toCharSequence()) }
    }

    private fun rows(tpl: PlaceListNavigationTemplate) = tpl.itemList!!.items.map { it as Row }

    @Test
    fun waypointsWithGpsFixBuildWithDistanceOnEveryRow() {
        for (metric in listOf(true, false)) {
            setSnapshot(saved(metric))
            val rows = rows(waypoints(here))
            assertEquals(6, rows.size) // host place-list limit
            assertEquals("Back to Truck", rows[0].title.toString())
            rows.forEach {
                assertTrue("row without distance: " + it.title, hasDistance(it))
                assertFalse(it.isBrowsable)
            }
        }
    }

    @Test
    fun waypointsWithoutGpsFixBuild() {
        val rows = rows(waypoints(null))
        assertEquals(6, rows.size)
        rows.forEach {
            assertTrue(it.isBrowsable || hasDistance(it))
            assertNotNull(it.onClickDelegate)
        }
        assertTrue(rows[0].texts.any { it.toString().contains("Waiting for GPS fix") })
    }

    @Test
    fun waypointsCampOnlyBuilds() {
        setSnapshot("""{"camp":{"kind":"camp","label":"Back to Camp","lat":44.64,"lon":-63.57}}""")
        assertEquals(1, rows(waypoints(here)).size)
        assertEquals(1, rows(waypoints(null)).size)
    }

    @Test
    fun waypointsEmptyListBuilds() {
        setSnapshot("{}")
        assertTrue(rows(waypoints(null)).isEmpty())
        assertTrue(rows(waypoints(here)).isEmpty())
    }

    @Test
    fun waypointsAtCurrentPositionBuild() {
        // Distance 0 must still be a valid DistanceSpan.
        assertEquals(6, rows(waypoints(LatLon(44.6500, -63.5800))).size)
    }

    @Test
    fun pickingAWaypointCallsBack() {
        val renderer = CarMapRenderer { false }.apply { last = here }
        var picked: CarTarget? = null
        val screen = WaypointListScreen(testContext(), renderer) { picked = it }
        resumed(screen)
        val tpl = screen.onGetTemplate() as PlaceListNavigationTemplate
        (tpl.itemList!!.items[1] as Row).onClickDelegate!!.sendClick(object : androidx.car.app.OnDoneCallback {})
        assertNotNull(picked)
    }

    private fun search(fix: LatLon?, outcome: CarPlaceSearchOutcome?): PlaceListNavigationTemplate {
        val renderer = CarMapRenderer { true }.apply { last = fix }
        val screen = NavigateSearchScreen(
            ctx = testContext(),
            renderer = renderer,
            request = NavigateRequest.Search("camp"),
            onPick = {},
            searchProvider = { _, _, _, cb -> outcome?.let(cb) },
        )
        resumed(screen)
        return screen.onGetTemplate() as PlaceListNavigationTemplate
    }

    private val results = CarPlaceSearchOutcome.Success(
        listOf(
            CarPlaceResult("p1", "Halifax Citadel", "Sackville St", LatLon(44.6476, -63.5803)),
            CarPlaceResult("p2", "Stand 1", "", LatLon(44.65, -63.58)),
        )
    )

    @Test
    fun searchScreenStatesBuildWithAndWithoutGpsFix() {
        for (fix in listOf(here, null)) {
            assertTrue(search(fix, null).isLoading)
            val ok = search(fix, results)
            assertEquals(2, rows(ok).size)
            rows(ok).forEach { assertTrue(it.isBrowsable || hasDistance(it)) }
            assertTrue(rows(search(fix, CarPlaceSearchOutcome.Success(emptyList()))).isEmpty())
            val err = search(fix, CarPlaceSearchOutcome.Failure("You appear to be offline.", offline = true))
            assertEquals("You appear to be offline.", err.itemList!!.noItemsMessage.toString())
        }
    }

    private fun preview(fix: LatLon?, route: CarRouteData?, name: String = "Stand 1"): RoutePreviewNavigationTemplate {
        val renderer = CarMapRenderer { false }.apply { last = fix }
        val screen = NavigatePreviewScreen(
            ctx = testContext(),
            renderer = renderer,
            target = CarTarget("w1", name, LatLon(44.65, -63.58)),
            onStartNavigation = { _, _ -> },
            routeProvider = { _, _, cb -> cb(route, route != null) },
        )
        resumed(screen)
        return screen.onGetTemplate() as RoutePreviewNavigationTemplate
    }

    private val roadRoute = CarRouteData(
        targetId = "w1",
        geometry = listOf(LatLon(44.6488, -63.5752), LatLon(44.65, -63.58)),
        steps = listOf(CarStep("left", "Turn left", "Sackville St", 500.0, 90.0, LatLon(44.648, -63.577))),
        end = LatLon(44.65, -63.58),
        offRoadMeters = 0.0,
    )

    @Test
    fun previewScreenStatesBuild() {
        assertFalse(preview(here, roadRoute).isLoading)
        assertFalse(preview(here, roadRoute.copy(offRoadMeters = 300.0)).isLoading)
        assertFalse(preview(here, null).isLoading) // offline / direct
        assertFalse(preview(null, null).isLoading) // no GPS fix
        assertFalse(preview(here, roadRoute, name = "").isLoading) // blank name
        assertFalse(preview(null, null, name = " ").isLoading)
    }

    @Test
    fun mapScreenTemplatesBuild() {
        val renderer = CarMapRenderer { false }
        val screen = CarMapScreen(testContext(), renderer)
        resumed(screen)
        assertTrue(screen.onGetTemplate() is NavigationTemplate) // idle, no fix
        renderer.last = here
        assertTrue(screen.onGetTemplate() is NavigationTemplate)
        screen.startNavigation(CarTarget("w1", "Stand 1", LatLon(44.65, -63.58)))
        assertTrue(screen.onGetTemplate() is NavigationTemplate) // navigating, no step yet
        renderer.onLocation?.invoke(here)
        val nav = screen.onGetTemplate() as NavigationTemplate
        assertNotNull(nav.navigationInfo)
        renderer.onLocation?.invoke(LatLon(44.65, -63.58)) // arrived
        assertTrue(screen.onGetTemplate() is NavigationTemplate)
    }
}
