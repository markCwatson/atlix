# Campsite & Backcountry Essentials

Three features, all reachable from existing sheets — no new permanent map
buttons.

| Feature | Where |
| --- | --- |
| Sun, Moon & Tonight card | Waypoint detail sheet (collapsible, above the actions) |
| Set as Truck / Camp | Waypoint detail sheet, and the hike control sheet ("Back to Truck / Camp") |
| Back-to HUD | Compact banner under the status bar while toggled on; ✕ hides it |
| Share Trip Plan | Waypoint detail sheet → form → native share sheet |

## Sun & moon (offline)

`lib/services/sun_moon_calc.dart` — pure Dart (SunCalc / Astronomy Answers
formulas). Sunrise/sunset (-0.833°), civil twilight (-6°), golden hour
(sunrise → +6°, +6° → sunset), solar noon, moon cycle fraction, phase name and
illumination. Times are UTC; the day is the local *solar* day at the pin, so
results don't depend on the phone's time zone. Polar day/night return null
times plus `PolarCondition`.

## Overnight weather (online)

`lib/services/overnight_weather_service.dart` — same Open-Meteo endpoint and
unit conversions as `WeatherService`. Window = tonight's sunset → tomorrow's
sunrise (or now → sunrise before dawn; 6 pm–8 am solar fallback at the poles).
Summary: low °F, max wind mph + direction, max gust, precip inches, max
precip probability. Returns null offline; the card says "Forecast unavailable
offline". Fetched only when the card is expanded.

## Back to Truck / Camp

- State: `BackToCampCubit` (owned by the map screen). The target persists in
  the Hive `settings` box under `back_to_camp_target`; the HUD toggle does not.
- Math: `lib/services/back_to_camp_math.dart` — straight-line distance and
  bearing (reusing `PinDirectionsMath`), arrow rotation relative to the phone
  heading (or map bearing when there's no compass), and reverse-breadcrumb
  guidance along the active hike: trail distance back, next crumb ~35 yd
  ahead, off-track (> 50 yd) → "rejoin" direction to the nearest crumb.

## Trip plan link — query contract (v=1)

`https://markcwatson.dev/atlix/trip?v=1&lat=…&lng=…&title=…&ret=…&notes=…&emerg=…`

| Param | Required | Format |
| --- | --- | --- |
| `v` | yes | `1` (reject anything else) |
| `lat` | yes | trailhead latitude, decimal degrees, -90..90, 5 dp |
| `lng` | yes | trailhead longitude, decimal degrees, -180..180, 5 dp |
| `title` | no | text, ≤ 80 chars |
| `ret` | no | expected return, UTC ISO-8601 minute precision, e.g. `2026-12-12T22:30Z` |
| `notes` | no | text, ≤ 500 chars (may contain newlines) |
| `emerg` | no | emergency note, ≤ 300 chars |

Values are UTF-8, percent-encoded (spaces may arrive as `+`; use
`URLSearchParams`). Empty optional values are omitted; unknown params should be
ignored. The page should treat every value as untrusted text (render with
`textContent`, never `innerHTML`), show the time in the viewer's local zone,
and link the trailhead to a map. The path may arrive as `/atlix/trip` or
`/atlix/trip/` (nginx redirects keep the query string). Codec:
`lib/services/trip_plan_link.dart` (`TripPlanLink.encode` / `decode` /
`tryDecode`).
