package dev.markcwatson.atlix.car

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class CarPlaceSearchTest {
    @Test
    fun buildsGeocodingUrlWithAndWithoutBias() {
        val u1 = CarPlaceSearch.buildGeocodingUrl("Halifax Citadel", "pk.test", null, limit = 6)
        assertTrue(u1.startsWith("https://api.mapbox.com/geocoding/v5/mapbox.places/Halifax%20Citadel.json?"))
        assertTrue(u1.contains("limit=6"))
        assertTrue(u1.contains("access_token=pk.test"))
        assertFalse(u1.contains("proximity="))

        val u2 = CarPlaceSearch.buildGeocodingUrl("coffee shop", "pk.test", LatLon(44.6488, -63.5752), limit = 5)
        assertTrue(u2.contains("coffee%20shop.json"))
        assertTrue(u2.contains("proximity=-63.575200,44.648800"))
        assertTrue(u2.contains("limit=5"))
    }

    @Test
    fun parsesMapboxGeocodingFeatures() {
        val body = """
            {
              "type": "FeatureCollection",
              "features": [
                {
                  "id": "poi.1",
                  "text": "Halifax Citadel",
                  "place_name": "Halifax Citadel, 5425 Sackville St, Halifax, NS",
                  "center": [-63.5803, 44.6476]
                },
                {
                  "id": "poi.bad",
                  "text": "Broken",
                  "center": [999.0, 999.0]
                },
                {
                  "id": "poi.2",
                  "text": "Citadel Hill",
                  "place_name": "Citadel Hill",
                  "center": [-63.5810, 44.6470],
                  "properties": {"address": "Sackville St"}
                }
              ]
            }
        """.trimIndent()
        val results = CarPlaceSearch.parseGeocodingResponse(body)
        assertEquals(2, results.size)
        assertEquals("Halifax Citadel", results[0].name)
        assertEquals("5425 Sackville St, Halifax, NS", results[0].subtitle)
        assertEquals(44.6476, results[0].pos.lat, 1e-6)
        assertEquals(-63.5803, results[0].pos.lon, 1e-6)

        assertEquals("Citadel Hill", results[1].name)
        assertEquals("Sackville St", results[1].subtitle)
    }

    @Test
    fun matchesLocalWaypointsAndCampSortedByDistance() {
        val snap = CarSnapshot(
            JSONObject(
                """
                {
                  "camp": {"label": "Back to Camp", "lat": 44.65, "lon": -63.58},
                  "waypoints": [
                    {"id": "w1", "name": "North Ridge Camp", "type": "Camp", "lat": 44.90, "lon": -63.58},
                    {"id": "w2", "name": "South Lake", "type": "Water", "lat": 44.60, "lon": -63.58}
                  ]
                }
                """.trimIndent()
            )
        )
        val matches = CarPlaceSearch.matchLocalWaypoints("camp", snap, LatLon(44.64, -63.58))
        assertEquals(2, matches.size)
        assertEquals("Back to Camp", matches[0].name)
        assertEquals("North Ridge Camp", matches[1].name)
        assertTrue(matches[0].isSavedWaypoint)
    }

    @Test
    fun parsesMapboxDirectionsResponse() {
        val body = """
            {
              "code": "Ok",
              "routes": [
                {
                  "distance": 1200.0,
                  "duration": 180.0,
                  "geometry": {
                    "type": "LineString",
                    "coordinates": [[-63.575, 44.648], [-63.5803, 44.6476]]
                  },
                  "legs": [
                    {
                      "steps": [
                        {
                          "name": "Sackville St",
                          "distance": 1200.0,
                          "duration": 180.0,
                          "maneuver": {
                            "type": "turn",
                            "modifier": "left",
                            "instruction": "Turn left onto Sackville St",
                            "location": [-63.575, 44.648]
                          }
                        }
                      ]
                    }
                  ]
                }
              ]
            }
        """.trimIndent()
        val route = CarPlaceSearch.parseMapboxDirectionsResponse(body, "t1", LatLon(44.6476, -63.5803))
        assertNotNull(route)
        assertEquals("t1", route!!.targetId)
        assertEquals(2, route.geometry.size)
        assertEquals(1, route.steps.size)
        assertEquals("left", route.steps[0].symbol)
        assertEquals("Turn left onto Sackville St", route.steps[0].instruction)
        assertEquals(0.0, route.offRoadMeters, 1e-6)
    }
}
