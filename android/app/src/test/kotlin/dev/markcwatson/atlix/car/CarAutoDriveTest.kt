package dev.markcwatson.atlix.car

import android.os.Looper
import androidx.car.app.navigation.model.NavigationTemplate
import androidx.car.app.navigation.model.RoutingInfo
import androidx.car.app.testing.ScreenController
import androidx.car.app.testing.TestCarContext
import androidx.car.app.testing.navigation.TestNavigationManager
import androidx.lifecycle.Lifecycle
import androidx.test.core.app.ApplicationProvider
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import java.util.concurrent.TimeUnit

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class CarAutoDriveTest {
    private val start = LatLon(44.6488, -63.5752)
    private val mid = LatLon(44.6530, -63.5752)
    private val dest = LatLon(44.6570, -63.5700)

    private fun testContext(): TestCarContext =
        TestCarContext.createCarContext(ApplicationProvider.getApplicationContext())

    private fun setSnapshot(metric: Boolean = true) {
        val f = CarBridge::class.java.getDeclaredField("snapshot")
        f.isAccessible = true
        f.set(
            CarBridge,
            CarSnapshot(
                JSONObject(
                    """{"metric":$metric,"waypoints":[{"id":"w1","name":"Stand 1","type":"Stand","lat":${dest.lat},"lon":${dest.lon}}]}"""
                )
            ),
        )
    }

    private fun sampleRoute(targetId: String = "w1"): CarRouteData = CarRouteData(
        targetId = targetId,
        geometry = listOf(start, mid, dest),
        steps = listOf(
            CarStep("straight", "Head north on Main St", "Main St", 470.0, 35.0, start),
            CarStep("right", "Turn right onto Forest Rd", "Forest Rd", 600.0, 45.0, mid),
            CarStep("arrive", "Arrive at Stand 1", "", 0.0, 0.0, dest),
        ),
        end = dest,
        offRoadMeters = 0.0,
    )

    @Before
    fun setUp() {
        setSnapshot(true)
        CarBridge.fallbackRouteFetcher = null
        CarBridge.straightLineStatus = null
    }

    @After
    fun tearDown() {
        CarBridge.fallbackRouteFetcher = null
        CarBridge.cancelRouteRequests()
    }

    private fun currentCue(screen: CarMapScreen): String? {
        val tpl = screen.onGetTemplate() as NavigationTemplate
        val info = tpl.navigationInfo as? RoutingInfo ?: return null
        return info.currentStep?.cue?.toString()
    }

    @Test
    fun doesNotSimulateWithoutHostCallback() {
        val ctx = testContext()
        val nav = ctx.getCarService(TestNavigationManager::class.java)
        val renderer = CarMapRenderer { true }.apply { last = start }
        val screen = CarMapScreen(ctx, renderer)
        val controller = ScreenController(screen).also { it.moveToState(Lifecycle.State.RESUMED) }

        screen.startNavigation(CarTarget("w1", "Stand 1", dest), sampleRoute())
        shadowOf(Looper.getMainLooper()).idleFor(10, TimeUnit.SECONDS)

        assertFalse("Must not simulate unless host calls onAutoDriveEnabled", renderer.simulating)
        assertEquals(start, renderer.last)
        assertEquals(1, nav.navigationStartedCount)
        assertTrue("NavigationManager.updateTrip should be called", nav.tripsSent.isNotEmpty())

        controller.moveToState(Lifecycle.State.DESTROYED)
        assertEquals(1, nav.navigationEndedCount)
    }

    @Test
    fun autoDriveMovesAlongRouteUpdatesTripsAndArrivesWithin30Seconds() {
        val ctx = testContext()
        val nav = ctx.getCarService(TestNavigationManager::class.java)
        val renderer = CarMapRenderer { true }.apply { last = start }
        val screen = CarMapScreen(ctx, renderer)
        val controller = ScreenController(screen).also { it.moveToState(Lifecycle.State.RESUMED) }

        // Enable auto drive before starting navigation (host often enables at session start).
        nav.navigationManagerCallback!!.onAutoDriveEnabled()
        shadowOf(Looper.getMainLooper()).idle()
        assertFalse("No simulation before navigation starts", renderer.simulating)

        screen.startNavigation(CarTarget("w1", "Stand 1", dest), sampleRoute())
        shadowOf(Looper.getMainLooper()).idle()

        assertTrue("Simulation should start with navigation", renderer.simulating)
        val posAfterTick0 = renderer.last!!
        assertNotEquals("Position should advance immediately", start, posAfterTick0)

        // Advance 10 seconds: should be moving closer to destination with updated trips.
        shadowOf(Looper.getMainLooper()).idleFor(10, TimeUnit.SECONDS)
        val posMid = renderer.last!!
        assertTrue(
            "Should move closer to destination",
            CarGeo.distance(posMid, dest) < CarGeo.distance(posAfterTick0, dest),
        )
        val tripsMid = nav.tripsSent.size
        assertTrue("Multiple trip updates should be sent during simulated drive", tripsMid >= 5)

        // Advance another 25 seconds (35s total): should reach arrival within ~30s.
        shadowOf(Looper.getMainLooper()).idleFor(25, TimeUnit.SECONDS)
        val finalPos = renderer.last!!
        assertTrue("Should arrive at destination", CarGeo.distance(finalPos, dest) < 25.0)
        assertEquals("Arrived at Stand 1", currentCue(screen))
        assertEquals("Arrived at Stand 1", nav.tripsSent.last().steps.first().cue?.toString())

        // Stopping navigation restores real location and clears simulation.
        nav.navigationManagerCallback!!.onStopNavigation()
        shadowOf(Looper.getMainLooper()).idle()
        assertFalse("Simulation should stop on endNavigation", renderer.simulating)
        assertEquals("Real location should be restored", start, renderer.last)
        assertEquals(1, nav.navigationEndedCount)

        controller.moveToState(Lifecycle.State.DESTROYED)
    }

    @Test
    fun autoDriveTriggeredDuringActiveNavigationAndSecondTripStartsFromRealLocation() {
        val ctx = testContext()
        val nav = ctx.getCarService(TestNavigationManager::class.java)
        val renderer = CarMapRenderer { true }.apply { last = start }
        val screen = CarMapScreen(ctx, renderer)
        val controller = ScreenController(screen).also { it.moveToState(Lifecycle.State.RESUMED) }

        screen.startNavigation(CarTarget("w1", "Stand 1", dest), sampleRoute())
        assertFalse(renderer.simulating)

        // Trigger auto drive after navigation has already started.
        nav.navigationManagerCallback!!.onAutoDriveEnabled()
        shadowOf(Looper.getMainLooper()).idleFor(35, TimeUnit.SECONDS)
        assertTrue(renderer.simulating)
        assertTrue(CarGeo.distance(renderer.last!!, dest) < 25.0)

        // End trip, then start a second trip: should simulate again from real location.
        nav.navigationManagerCallback!!.onStopNavigation()
        assertEquals(start, renderer.last)
        assertFalse(renderer.simulating)

        val dest2 = LatLon(44.6520, -63.5710)
        screen.startNavigation(CarTarget("w2", "Stand 2", dest2), null)
        shadowOf(Looper.getMainLooper()).idleFor(35, TimeUnit.SECONDS)
        assertTrue(renderer.simulating)
        assertTrue(CarGeo.distance(renderer.last!!, dest2) < 25.0)
        assertEquals("Arrived at Stand 2", currentCue(screen))

        controller.moveToState(Lifecycle.State.DESTROYED)
        assertFalse("onDestroy must clear simulation", renderer.simulating)
        assertEquals(start, renderer.last)
        assertEquals(2, nav.navigationEndedCount)
    }

    @Test
    fun autoDriveWorksWithoutInitialGpsOrRouteAndStopsOnDestroy() {
        val ctx = testContext()
        val nav = ctx.getCarService(TestNavigationManager::class.java)
        val renderer = CarMapRenderer { true } // last == null
        val screen = CarMapScreen(ctx, renderer)
        val controller = ScreenController(screen).also { it.moveToState(Lifecycle.State.RESUMED) }

        nav.navigationManagerCallback!!.onAutoDriveEnabled()
        screen.startNavigation(CarTarget("w1", "Stand 1", dest), null)
        shadowOf(Looper.getMainLooper()).idleFor(5, TimeUnit.SECONDS)

        assertTrue(renderer.simulating)
        assertNotNull("Should synthesize an initial position when GPS is null", renderer.last)

        val posBeforeDestroy = renderer.last
        controller.moveToState(Lifecycle.State.DESTROYED)
        assertFalse(renderer.simulating)
        assertNull("Real location was null and should be restored to null", renderer.last)

        // Advancing looper after destroy must not crash or restart simulation.
        shadowOf(Looper.getMainLooper()).idleFor(15, TimeUnit.SECONDS)
        assertFalse(renderer.simulating)
        assertNotNull(posBeforeDestroy)
    }

    @Test
    fun realGpsUpdatesDoNotFightSimulatedPositionAndAreRestoredOnStop() {
        val ctx = testContext()
        val nav = ctx.getCarService(TestNavigationManager::class.java)
        val renderer = CarMapRenderer { true }.apply { last = start }
        val screen = CarMapScreen(ctx, renderer)
        val controller = ScreenController(screen).also { it.moveToState(Lifecycle.State.RESUMED) }

        nav.navigationManagerCallback!!.onAutoDriveEnabled()
        screen.startNavigation(CarTarget("w1", "Stand 1", dest), sampleRoute())
        shadowOf(Looper.getMainLooper()).idleFor(5, TimeUnit.SECONDS)

        val simPos = renderer.last!!
        assertTrue(renderer.simulating)
        assertNotEquals(start, simPos)

        // Real GPS arrives mid-simulation at a completely different location.
        val realMoved = LatLon(44.6400, -63.5900)
        renderer.onRealIndicatorPosition(realMoved)
        assertEquals("Simulated position must not be overwritten by real GPS", simPos, renderer.last)

        // Ending navigation restores the latest real GPS location.
        nav.navigationManagerCallback!!.onStopNavigation()
        shadowOf(Looper.getMainLooper()).idle()
        assertFalse(renderer.simulating)
        assertEquals("Latest real GPS fix should be restored after stopping", realMoved, renderer.last)

        controller.moveToState(Lifecycle.State.DESTROYED)
    }

    @Test
    fun autoDriveWaitsForInFlightRouteThenDrivesAlongItAndUpdatesManeuvers() {
        val ctx = testContext()
        val nav = ctx.getCarService(TestNavigationManager::class.java)
        val renderer = CarMapRenderer { true }.apply { last = start }
        var routeCallback: ((CarRouteData?) -> Unit)? = null
        CarBridge.fallbackRouteFetcher = { _, _, done -> routeCallback = done }

        val screen = CarMapScreen(ctx, renderer)
        val controller = ScreenController(screen).also { it.moveToState(Lifecycle.State.RESUMED) }

        nav.navigationManagerCallback!!.onAutoDriveEnabled()
        screen.startNavigation(CarTarget("w1", "Stand 1", dest), null)
        shadowOf(Looper.getMainLooper()).idleFor(2, TimeUnit.SECONDS)

        // Still waiting on the in-flight route, so hasn't fallen back to straight-line yet.
        assertNotNull("Route fetch should be in flight", routeCallback)
        assertEquals(start, renderer.last)

        // Deliver the road route; simulated drive should follow it and show road maneuvers.
        routeCallback!!.invoke(sampleRoute())
        shadowOf(Looper.getMainLooper()).idleFor(5, TimeUnit.SECONDS)
        val cueMid = currentCue(screen)
        assertNotNull(cueMid)
        assertTrue("Expected road maneuver cue, got: $cueMid", cueMid!!.contains("Forest Rd") || cueMid.contains("Main St"))

        // Complete the drive within 30s.
        shadowOf(Looper.getMainLooper()).idleFor(30, TimeUnit.SECONDS)
        assertEquals("Arrived at Stand 1", currentCue(screen))

        controller.moveToState(Lifecycle.State.DESTROYED)
    }
}
