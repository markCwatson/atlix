# Solunar Times, Coordinate Formats and KMZ Export

Three offline tools. All are computed or built on the phone.

## Solunar Times

The location weather sheet has a **Solunar Times** section below sunrise and
sunset. It uses the sheet's location (map centre, picked spot or pin).

- **Major periods** (about 2 hours) are centred on the moon overhead (upper
  transit) and the moon underfoot (lower transit).
- **Minor periods** (about 1 hour) are centred on moonrise and moonset.
- A star marks a period that comes within an hour of sunrise or sunset.
- The **day rating** is 1 to 4 stars from the moon phase: 4 near new or full
  moon, 1 near the quarters.
- **Legal hunting hours** are shown as 30 minutes before sunrise to 30 minutes
  after sunset, labelled as a general guide that varies by province and state.
- The moon row lists moonrise, moonset and the overhead time.
- The day chips and the **7-day outlook** switch days. Today is free; later
  days are Pro, like the forecast day tabs.
- Times use the location's clock when the weather gives its UTC offset,
  otherwise the phone's time zone.

Moonrise, moonset and transits come from the Star Finder astronomy engine
(Meeus lunar theory with topocentric parallax). Rise and set use the moon's
centre at -0.825 degrees. Transits are found from the moon's topocentric hour
angle (0 overhead, 180 underfoot). Checked against timeanddate.com for
Halifax: within one minute. Solunar theory is popular but not proven.

Code: `lib/services/solunar_service.dart`, `lib/widgets/weather/solunar_section.dart`.

## Coordinate formats

Coordinates can be shown as **Decimal** degrees, **DMS** (degrees, minutes,
seconds), **UTM** or **MGRS**.

- Pick the format in **Settings > Coordinates > Coordinate format**.
- Or long-press the coordinates in the GPS panel, the waypoint detail sheet or
  a shared waypoint preview to switch to the next format.
- Tapping coordinates copies them in the chosen format.
- The choice is saved in the `settings` Hive box (`coordinate_format`).

UTM uses WGS 84 and includes the south-west Norway zone exception (zone 32
widened to 3-12 E between 56 N and 64 N) and the Svalbard exceptions (zones
31, 33, 35 and 37 between 72 N and 84 N). UTM and MGRS only cover 80 S to
84 N; outside that the readout falls back to DMS. Reference values in the
tests come from PROJ and proj4js/mgrs.

Code: `lib/services/coordinate_format.dart`,
`lib/services/coordinate_format_prefs.dart`, `lib/widgets/coordinate_text.dart`.

## KMZ export (Google Earth)

KMZ files open in Google Earth. They hold `doc.kml` plus PNG pin icons for
each waypoint type and colour, drawn with the same teardrop pins as the map.

- **Waypoints** screen: the globe button in the app bar exports all
  waypoints (grouped by folder, with type, notes and tags in the
  description), saved hike tracks and routes.
- **Routes** list: the route menu has **Export KMZ (Google Earth)**, with the
  route line and its waypoints.
- **Saved hikes** and the hike summary: the share screen lists
  **Export KMZ (Google Earth)** under Export GPX.

Exports use the existing share sheet. KMZ export is free, like GPX export.

Code: `lib/services/gpx/kmz_writer.dart`, `lib/services/gpx/kmz_export.dart`.
