package dev.markcwatson.atlix.car

import android.graphics.Rect
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class CarGuidanceViewTest {
    // A straight route east along latitude 44.65, about 1.4 km.
    private val route = (0..10).map { LatLon(44.65, -63.60 + it * 0.002) }

    @Test
    fun trimsTheRouteBehindTheVehicle() {
        // Halfway along the 3rd segment, slightly north of the line.
        val here = LatLon(44.6501, -63.595)
        val ahead = CarGuidanceView.remainingRoute(here, route)
        assertTrue(ahead.size >= 2)
        assertEquals(44.65, ahead[0].lat, 1e-6)
        assertEquals(-63.595, ahead[0].lon, 1e-5)
        // Nothing behind the vehicle remains.
        assertTrue(ahead.drop(1).all { it.lon > -63.595 })
        assertEquals(route.last().lon, ahead.last().lon, 1e-9)
        assertTrue(CarGeo.polylineLength(ahead) < CarGeo.polylineLength(route))
    }

    @Test
    fun keepsWholeRouteWhenOffRoute() {
        val off = LatLon(44.6520, -63.595) // ~220 m north of the route
        assertEquals(route, CarGuidanceView.remainingRoute(off, route))
    }

    @Test
    fun trimGrowsBackWhenDrivingBackAlongTheRoute() {
        val far = CarGuidanceView.remainingRoute(LatLon(44.65, -63.590), route)
        val back = CarGuidanceView.remainingRoute(LatLon(44.65, -63.596), route)
        assertTrue(CarGeo.polylineLength(back) > CarGeo.polylineLength(far))
    }

    @Test
    fun emptyAtTheEndOfTheRoute() {
        assertTrue(CarGuidanceView.remainingRoute(route.last(), route).isEmpty())
    }

    @Test
    fun centresVehicleBetweenCardAndRightEdgeUsingVisibleArea() {
        // 800x480 small screen, routing card covers the left 380 px.
        val p = CarGuidanceView.guidancePadding(800.0, 480.0, Rect(380, 0, 800, 480))
        val (x, y) = CarGuidanceView.cameraPoint(800.0, 480.0, p)
        assertEquals(380.0 + (800.0 - 380.0) / 2, x, 0.01)
        assertEquals(480.0 * 0.60, y, 0.01)
        assertTrue(x > 380.0)
    }

    @Test
    fun centresVehicleOnWideScreen() {
        val p = CarGuidanceView.guidancePadding(1280.0, 720.0, Rect(520, 60, 1200, 720))
        val (x, y) = CarGuidanceView.cameraPoint(1280.0, 720.0, p)
        assertEquals((520.0 + 1200.0) / 2, x, 0.01)
        assertEquals(60.0 + (720.0 - 60.0) * 0.60, y, 0.01)
    }

    @Test
    fun estimatesCardWhenVisibleAreaIsTheWholeSurface() {
        val p = CarGuidanceView.guidancePadding(800.0, 480.0, Rect(0, 0, 800, 480))
        val (x, _) = CarGuidanceView.cameraPoint(800.0, 480.0, p)
        assertEquals((400.0 + 800.0) / 2, x, 0.01)
        val none = CarGuidanceView.guidancePadding(800.0, 480.0, null)
        assertEquals(p, none)
    }

    @Test
    fun cardOnTheRightInRightToLeftLayout() {
        val p = CarGuidanceView.guidancePadding(800.0, 480.0, Rect(0, 0, 420, 480), rtl = true)
        val (x, _) = CarGuidanceView.cameraPoint(800.0, 480.0, p)
        assertEquals(210.0, x, 0.01)
    }

    @Test
    fun keepsVehicleOnScreenWithExtremeVisibleAreas() {
        val areas = listOf(null, Rect(0, 0, 800, 480), Rect(790, 0, 800, 480), Rect(0, 0, 10, 480),
            Rect(780, 470, 790, 475), Rect(400, 0, 401, 480))
        for (a in areas) {
            for (rtl in listOf(false, true)) {
                val p = CarGuidanceView.guidancePadding(800.0, 480.0, a, rtl)
                val (x, y) = CarGuidanceView.cameraPoint(800.0, 480.0, p)
                assertTrue("$a $rtl x=$x", x > 0 && x < 800)
                assertTrue("$a $rtl y=$y", y > 0 && y < 480)
            }
        }
        val p = CarGuidanceView.guidancePadding(800.0, 480.0, Rect(700, 0, 800, 480))
        assertEquals(400.0, CarGuidanceView.cameraPoint(800.0, 480.0, p).first, 0.01)
    }

    @Test
    fun remainingRouteAlwaysEndsAtTheDestination() {
        for (i in 0 until 10) {
            val here = LatLon(44.65005, -63.60 + i * 0.002 + 0.0005)
            val ahead = CarGuidanceView.remainingRoute(here, route)
            assertTrue(ahead.size >= 2)
            assertEquals(route.last().lon, ahead.last().lon, 1e-9)
            assertTrue(ahead.first().lon >= here.lon - 1e-6)
        }
    }

    @Test
    fun shorterInstructionVariants() {
        assertEquals(
            listOf("Turn left onto Lucasville Road.", "Turn left"),
            CarGuidanceView.instructionVariants("Turn left onto Lucasville Road."),
        )
        assertEquals(listOf("Recalculating…"), CarGuidanceView.instructionVariants("Recalculating…"))
    }
}
