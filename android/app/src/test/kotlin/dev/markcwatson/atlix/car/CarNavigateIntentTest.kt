package dev.markcwatson.atlix.car

import org.junit.Assert.*
import org.junit.Test

class CarNavigateIntentTest {
    @Test
    fun parsesPlainGeoCoordinates() {
        val req = CarNavigateIntent.parseUri("geo:44.6476,-63.5803")
        assertTrue(req is NavigateRequest.Coordinates)
        val c = req as NavigateRequest.Coordinates
        assertEquals(44.6476, c.lat, 1e-6)
        assertEquals(-63.5803, c.lon, 1e-6)
        assertNull(c.label)
        assertEquals("44.6476, -63.5803", c.displayName)
    }

    @Test
    fun parsesGeoCoordinatesWithParams() {
        val req = CarNavigateIntent.parseUri("geo:44.6476,-63.5803;u=35?mode=d&intent=navigation")
        assertTrue(req is NavigateRequest.Coordinates)
        val c = req as NavigateRequest.Coordinates
        assertEquals(44.6476, c.lat, 1e-6)
        assertEquals(-63.5803, c.lon, 1e-6)
    }

    @Test
    fun parsesGeoZeroZeroQuery() {
        val req = CarNavigateIntent.parseUri("geo:0,0?q=Halifax+Citadel")
        assertEquals(NavigateRequest.Search("Halifax Citadel", bias = null), req)
    }

    @Test
    fun parsesGeoZeroZeroAddressWithExtraParams() {
        val req = CarNavigateIntent.parseUri("geo:0,0?q=1600+Amphitheatre+Parkway,+Mountain+View&mode=d&intent=navigation")
        assertEquals(NavigateRequest.Search("1600 Amphitheatre Parkway, Mountain View", bias = null), req)
    }

    @Test
    fun parsesGeoLatLngWithQueryAsBiasedSearch() {
        val req = CarNavigateIntent.parseUri("geo:44.6488,-63.5752?q=coffee+shop&intent=navigation")
        assertTrue(req is NavigateRequest.Search)
        val s = req as NavigateRequest.Search
        assertEquals("coffee shop", s.query)
        assertNotNull(s.bias)
        assertEquals(44.6488, s.bias!!.lat, 1e-6)
        assertEquals(-63.5752, s.bias!!.lon, 1e-6)
    }

    @Test
    fun parsesGeoZeroZeroCoordWithLabel() {
        val req = CarNavigateIntent.parseUri("geo:0,0?q=44.6476,-63.5803(Halifax+Citadel)")
        assertTrue(req is NavigateRequest.Coordinates)
        val c = req as NavigateRequest.Coordinates
        assertEquals(44.6476, c.lat, 1e-6)
        assertEquals(-63.5803, c.lon, 1e-6)
        assertEquals("Halifax Citadel", c.label)
        assertEquals("Halifax Citadel", c.displayName)
    }

    @Test
    fun parsesGeoZeroZeroCoordWithPercentEncodedLabel() {
        val req = CarNavigateIntent.parseUri("geo:0,0?q=44.6476,-63.5803%20(Halifax%20Citadel)")
        assertTrue(req is NavigateRequest.Coordinates)
        val c = req as NavigateRequest.Coordinates
        assertEquals(44.6476, c.lat, 1e-6)
        assertEquals(-63.5803, c.lon, 1e-6)
        assertEquals("Halifax Citadel", c.label)
    }

    @Test
    fun parsesGeoZeroZeroCoordWithoutLabel() {
        val req = CarNavigateIntent.parseUri("geo:0,0?q=44.6476,-63.5803")
        assertTrue(req is NavigateRequest.Coordinates)
        val c = req as NavigateRequest.Coordinates
        assertEquals(44.6476, c.lat, 1e-6)
        assertEquals(-63.5803, c.lon, 1e-6)
        assertNull(c.label)
    }

    @Test
    fun parsesGeoOfflineScheme() {
        val req = CarNavigateIntent.parseUri("geo.offline:0,0?q=Base+Camp")
        assertEquals(NavigateRequest.Search("Base Camp", bias = null), req)
    }

    @Test
    fun parsesGoogleNavigationQuery() {
        val req = CarNavigateIntent.parseUri("google.navigation:q=Halifax+Citadel&mode=d")
        assertEquals(NavigateRequest.Search("Halifax Citadel", bias = null), req)
    }

    @Test
    fun parsesGoogleNavigationCoordinates() {
        val req = CarNavigateIntent.parseUri("google.navigation:q=44.6476,-63.5803(Camp)&mode=d")
        assertTrue(req is NavigateRequest.Coordinates)
        val c = req as NavigateRequest.Coordinates
        assertEquals(44.6476, c.lat, 1e-6)
        assertEquals(-63.5803, c.lon, 1e-6)
        assertEquals("Camp", c.label)
    }

    @Test
    fun rejectsInvalidAndEmptyUris() {
        assertNull(CarNavigateIntent.parseUri(null))
        assertNull(CarNavigateIntent.parseUri(""))
        assertNull(CarNavigateIntent.parseUri("geo:0,0"))
        assertNull(CarNavigateIntent.parseUri("geo:0,0?q="))
        assertNull(CarNavigateIntent.parseUri("geo:0,0?q=+++"))
        assertNull(CarNavigateIntent.parseUri("geo:95.0,-63.0"))
        assertNull(CarNavigateIntent.parseUri("geo:44.0,200.0"))
        assertNull(CarNavigateIntent.parseUri("geo:abc,def"))
        assertNull(CarNavigateIntent.parseUri("google.navigation:mode=d"))
        assertNull(CarNavigateIntent.parseUri("https://maps.google.com/?q=Halifax"))
    }
}
