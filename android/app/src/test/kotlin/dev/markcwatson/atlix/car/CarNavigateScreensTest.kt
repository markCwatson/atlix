package dev.markcwatson.atlix.car

import androidx.car.app.OnDoneCallback
import androidx.car.app.model.Action
import androidx.car.app.model.Row
import androidx.car.app.navigation.model.PlaceListNavigationTemplate
import androidx.car.app.navigation.model.RoutePreviewNavigationTemplate
import androidx.car.app.testing.ScreenController
import androidx.car.app.testing.TestCarContext
import androidx.lifecycle.Lifecycle
import androidx.test.core.app.ApplicationProvider
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class CarNavigateScreensTest {
    private val noOpDone = object : OnDoneCallback {}

    private fun testContext(): TestCarContext =
        TestCarContext.createCarContext(ApplicationProvider.getApplicationContext())

    @Test
    fun searchScreenShowsLoadingThenResultsAndPicksDestination() {
        val ctx = testContext()
        val renderer = CarMapRenderer { true }.apply { last = LatLon(44.6488, -63.5752) }
        var deliveredCallback: ((CarPlaceSearchOutcome) -> Unit)? = null
        var picked: CarTarget? = null

        val screen = NavigateSearchScreen(
            ctx = ctx,
            renderer = renderer,
            request = NavigateRequest.Search("Halifax Citadel"),
            onPick = { picked = it },
            searchProvider = { _, _, _, cb -> deliveredCallback = cb },
        )
        ScreenController(screen).moveToState(Lifecycle.State.RESUMED)

        val loadingTpl = screen.onGetTemplate() as PlaceListNavigationTemplate
        assertTrue(loadingTpl.isLoading)

        deliveredCallback!!.invoke(
            CarPlaceSearchOutcome.Success(
                listOf(
                    CarPlaceResult(
                        id = "poi.1",
                        name = "Halifax Citadel",
                        subtitle = "5425 Sackville St, Halifax, NS",
                        pos = LatLon(44.6476, -63.5803),
                    )
                )
            )
        )

        val resultsTpl = screen.onGetTemplate() as PlaceListNavigationTemplate
        assertFalse(resultsTpl.isLoading)
        val rows = resultsTpl.itemList!!.items
        assertEquals(1, rows.size)
        val row = rows[0] as Row
        assertEquals("Halifax Citadel", row.title.toString())
        row.onClickDelegate!!.sendClick(noOpDone)
        assertNotNull(picked)
        assertEquals("Halifax Citadel", picked!!.name)
        assertEquals(44.6476, picked!!.pos.lat, 1e-6)
    }

    @Test
    fun searchScreenShowsNoResultsMessage() {
        val ctx = testContext()
        val renderer = CarMapRenderer { true }
        val screen = NavigateSearchScreen(
            ctx = ctx,
            renderer = renderer,
            request = NavigateRequest.Search("ZzzNowhere"),
            onPick = {},
            searchProvider = { _, _, _, cb -> cb(CarPlaceSearchOutcome.Success(emptyList())) },
        )
        ScreenController(screen).moveToState(Lifecycle.State.RESUMED)

        val tpl = screen.onGetTemplate() as PlaceListNavigationTemplate
        assertFalse(tpl.isLoading)
        assertTrue(tpl.itemList!!.items.isEmpty())
        assertEquals("No results for \"ZzzNowhere\"", tpl.itemList!!.noItemsMessage.toString())
    }

    @Test
    fun searchScreenShowsErrorWithRetryAction() {
        val ctx = testContext()
        val renderer = CarMapRenderer { true }
        var attempts = 0
        val screen = NavigateSearchScreen(
            ctx = ctx,
            renderer = renderer,
            request = NavigateRequest.Search("Halifax"),
            onPick = {},
            searchProvider = { _, _, _, cb ->
                attempts++
                if (attempts == 1) {
                    cb(CarPlaceSearchOutcome.Failure("You appear to be offline.", offline = true))
                } else {
                    cb(
                        CarPlaceSearchOutcome.Success(
                            listOf(CarPlaceResult("p1", "Halifax", "NS", LatLon(44.6488, -63.5752)))
                        )
                    )
                }
            },
        )
        ScreenController(screen).moveToState(Lifecycle.State.RESUMED)

        val errTpl = screen.onGetTemplate() as PlaceListNavigationTemplate
        assertEquals("You appear to be offline.", errTpl.itemList!!.noItemsMessage.toString())
        val retryAction: Action = errTpl.actionStrip!!.actions.first { it.title.toString() == "Retry" }
        retryAction.onClickDelegate!!.sendClick(noOpDone)

        assertEquals(2, attempts)
        val okTpl = screen.onGetTemplate() as PlaceListNavigationTemplate
        assertEquals(1, okTpl.itemList!!.items.size)
    }

    @Test
    fun previewScreenDrawsRouteAndStartsNavigation() {
        val ctx = testContext()
        val renderer = CarMapRenderer { true }.apply { last = LatLon(44.6488, -63.5752) }
        val target = CarTarget("poi.1", "Halifax Citadel", LatLon(44.6476, -63.5803))
        val fakeRoute = CarRouteData(
            targetId = "poi.1",
            geometry = listOf(LatLon(44.6488, -63.5752), LatLon(44.6476, -63.5803)),
            steps = listOf(CarStep("left", "Turn left", "Sackville St", 500.0, 90.0, LatLon(44.648, -63.577))),
            end = LatLon(44.6476, -63.5803),
            offRoadMeters = 0.0,
        )
        var startedTarget: CarTarget? = null
        var startedRoute: CarRouteData? = null

        val screen = NavigatePreviewScreen(
            ctx = ctx,
            renderer = renderer,
            target = target,
            onStartNavigation = { t, r -> startedTarget = t; startedRoute = r },
            routeProvider = { _, _, cb -> cb(fakeRoute, true) },
        )
        ScreenController(screen).moveToState(Lifecycle.State.RESUMED)

        val tpl = screen.onGetTemplate() as RoutePreviewNavigationTemplate
        assertFalse(tpl.isLoading)
        assertEquals(1, tpl.itemList!!.items.size)
        assertTrue(renderer.guide.isNotEmpty())

        tpl.navigateAction!!.onClickDelegate!!.sendClick(noOpDone)
        assertEquals(target, startedTarget)
        assertEquals(fakeRoute, startedRoute)
    }

    @Test
    fun previewScreenHandlesOfflineAndNoGpsGracefully() {
        val ctx = testContext()
        val renderer = CarMapRenderer { true } // last == null (no GPS fix yet)
        val target = CarTarget("poi.1", "Halifax Citadel", LatLon(44.6476, -63.5803))
        var started = false

        val screen = NavigatePreviewScreen(
            ctx = ctx,
            renderer = renderer,
            target = target,
            onStartNavigation = { _, r -> started = true; assertNull(r) },
            routeProvider = { _, _, cb -> cb(null, false) },
        )
        ScreenController(screen).moveToState(Lifecycle.State.RESUMED)

        val tpl = screen.onGetTemplate() as RoutePreviewNavigationTemplate
        assertFalse(tpl.isLoading)
        assertEquals(1, tpl.itemList!!.items.size)
        tpl.navigateAction!!.onClickDelegate!!.sendClick(noOpDone)
        assertTrue(started)
    }

    @Test
    fun parsesAndroidNavigateIntentsAndIgnoresLauncherIntents() {
        val searchIntent = android.content.Intent(
            androidx.car.app.CarContext.ACTION_NAVIGATE,
            android.net.Uri.parse("geo:0,0?q=Halifax+Citadel"),
        )
        assertEquals(
            NavigateRequest.Search("Halifax Citadel", bias = null),
            CarNavigateIntent.parse(searchIntent),
        )

        val coordIntent = android.content.Intent(
            androidx.car.app.CarContext.ACTION_NAVIGATE,
            android.net.Uri.parse("geo:0,0?q=44.6476,-63.5803(Halifax+Citadel)"),
        )
        val parsedCoord = CarNavigateIntent.parse(coordIntent) as NavigateRequest.Coordinates
        assertEquals("Halifax Citadel", parsedCoord.displayName)
        assertEquals(44.6476, parsedCoord.lat, 1e-6)

        val mainIntent = android.content.Intent(android.content.Intent.ACTION_MAIN)
        assertNull(CarNavigateIntent.parse(mainIntent))
    }
}
