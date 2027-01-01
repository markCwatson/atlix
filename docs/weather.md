# Wind Overlay

Animated wind particle overlay on the map with manual entry for free users and live weather + animation for Pro.

## Free vs Pro

| Capability                              | Free | Pro |
| --------------------------------------- | ---- | --- |
| Manual wind entry (speed + direction)   | ✅   | ✅  |
| Wind used in ballistic calculations     | ✅   | ✅  |
| Wind speed badge on map                 | ✅   | ✅  |
| Live wind from Open-Meteo API           | —    | ✅  |
| Animated particle overlay (Windy-style) | —    | ✅  |
| Pick location on map                    | —    | ✅  |
| Forecast wind (date/time picker)        | —    | ✅  |
| Saved weather profiles (Hive, offline)  | —    | ✅  |

## Technical details

| Component                  | Detail                                                                                                                                                                             |
| -------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **Particle system**        | ~600 particles at 60fps via `CustomPainter` + `Ticker`, trailing lines with fade envelope                                                                                          |
| **Weather API**            | Open-Meteo current + hourly forecast (wind speed + direction at 10m, free for non-commercial)                                                                                      |
| **Ballistics integration** | When wind is set (manual or live), `SolutionCubit.compute()` overrides the API weather's wind fields via `WeatherData.withWind()` so the solution card and wind badge always agree |
| **Offline profiles**       | Each live fetch is auto-saved to Hive; dedicated Saved Weather screen for viewing, applying, or deleting                                                                           |

## Data flow

```
Wind button tap → _showWindSheet()
  ├─ Enter Manually (free) → speed + direction dialog → _applyManualWind() → no animation
  ├─ Now (GPS, Pro) → fetchWeather() → UniformWindField → particles
  ├─ Now (pick, Pro) → tap map → fetchWeather() → particles
  ├─ Later (Pro) → date/time picker → tap map → fetchWindForecast() → particles
  └─ Saved (Pro) → Hive → WeatherProfile → particles (offline)

Ballistics: cubit.compute(..., windSpeedMph, windDirectionDeg) → solver uses overlay/manual wind
```

## Architecture

| Component        | File                                          | Role                                                    |
| ---------------- | --------------------------------------------- | ------------------------------------------------------- |
| Wind data model  | `lib/models/wind_data.dart`                   | WindVector, WindField abstraction, UniformWindField      |
| Weather data     | `lib/models/weather_data.dart`                | Temperature, humidity, pressure, wind speed/direction    |
| Weather profile  | `lib/models/weather_profile.dart`             | Saved weather snapshot with label, location, timestamp   |
| Weather service  | `lib/services/weather_service.dart`           | Open-Meteo current + forecast API                       |
| Profile service  | `lib/services/weather_profile_service.dart`   | Hive persistence for saved weather profiles              |
| Particle system  | `lib/services/wind_particle_system.dart`      | Pool-based engine; spawn, update, recycle particles      |
| Particle         | `lib/services/wind_particle.dart`             | Individual particle state (position, age, speed)         |
| Wind overlay     | `lib/widgets/wind_overlay.dart`               | Ticker-driven CustomPainter rendering particles          |
| Saved weather UI | `lib/screens/saved_weather_screen.dart`       | Browse, apply, or delete saved weather profiles          |
| Map weather tab  | `lib/screens/map/_weather.dart`               | Wind sheet, manual entry, live fetch, forecast picker    |

## Hunt Movement Forecast

Inside the Location Weather sheet (and summarized on stand/blind waypoint detail cards and in Best Stands Now), Atlix computes a transparent 0–100 hunt forecast for Morning, Midday, and Evening using the existing Open-Meteo hourly forecast plus on-device `SunMoonCalc` and `AstronomyEngine` calculations (no extra API calls).

A **Deer / Coyote** toggle on the card picks the species. The choice is remembered in the `settings` Hive box (`hunt_forecast_species`). Stand cards default by waypoint type: `coyote_stand` uses the coyote score; `tree_stand`, `stand` (ladder stand), `blind` and `prepped_tree` use the deer score. Best Stands Now shows a badge for each species that has stands in the list.

Each factor is scored on its own scale and then scaled to the species weight below. The period score is the sum of factor points. The daily score is 50% of the better of morning/evening, 35% of the other, and 15% of midday. Ratings: Prime >= 85, Great >= 72, Good >= 58, Fair >= 42, otherwise Poor.

### Deer weights (per period, sum 100)

| Factor | Before research | Now |
| --- | --- | --- |
| Daylight / crepuscular window | 12 | 40 |
| Season & rut | — | 18 |
| Temperature & 24h change | 24 | 14 |
| Wind & precipitation | 20 | 12 |
| Barometric pressure & 6h trend | 28 | 8 |
| Moon phase & rise/set | 16 | 8 |

### Coyote weights (per period, sum 100)

| Factor | Points |
| --- | --- |
| Time of day (dawn/dusk vs midday) | 35 |
| Season (breeding, dispersal, pup rearing) | 20 |
| Wind (sound carry and scent) | 20 |
| Precipitation & snowfall | 9 |
| Temperature / cold | 8 |
| Moonlight | 8 |

Coyote wind: under 3 mph full points, 3–8 mph 85%, 8–15 mph 50%, over 15 mph 20%. Coyote season: Jan–Feb breeding 100%, March 80%, Oct–Dec dispersal 85%, Jul–Sep 65%, Apr–Jun pup rearing 50%. Deer season depends loosely on latitude: north of 37°N November is peak; 33–37°N November–December; south of 33°N December–January. These month bands are approximate.

The UI includes an expandable breakdown of every factor and an explicit disclaimer that this is a rule-of-thumb index, not a scientific prediction. Today's Hunt Forecast is free; future days follow the existing Pro day-tab gating, for both species.

### What the hunt forecast is based on

Deer:

- Webb, S. L. et al. (2010). Measuring Fine-Scale White-Tailed Deer Movements and Environmental Influences Using GPS Collars. *International Journal of Ecology*. https://doi.org/10.1155/2010/459610 — 32 GPS-collared deer in Oklahoma moved mostly at dawn and dusk; males moved about 20% more per day in the rut than after it; moon phase had no effect; short-term weather effects were inconsistent.
- Sullivan, J. D. et al. (2016). Movement with the Moon: White-tailed Deer Activity and Solunar Events. *Journal of the Southeastern Association of Fish and Wildlife Agencies* 3. — some association between moonrise/moonset and activity near new and full moon, but the authors caution the relationships may be misleading. Mixed evidence.
- Penn State Deer-Forest Study, "The Heat Is On" (2025) — about 98,000 buck locations, 2013–2023: no relationship between temperature deviations and buck movement during the rut. https://ecosystems.psu.edu/research/labs/deer
- Penn State Deer-Forest Study, "Deer and Rain" (2015) — males moved about 0.4 mile less per day when it rained; females showed no rain effect; no temperature effect found.
- Penn State Deer-Forest Study, "Sizzling Finish" (2018) — in early September warmer days had slightly more movement, but temperature explained only about 3% of variation; rain and wind explained little.
- Barometric pressure: no peer-reviewed GPS study supporting a pressure effect was found, so it keeps only a small weight.

Coyote:

- Melville, H. I. A. S. et al. (2020). Abiotic variables influencing the nocturnal movements of bobcats and coyotes. *Wildlife Biology*. https://doi.org/10.2981/wlb.00601 — coyote movement varied with biological season; moonlight intensity seemed to influence coyotes; lower crepuscular activity may reflect avoiding people.
- Kitchen, A. M., Gese, E. M. & Schauster, E. R. (2000). Changes in coyote activity patterns due to reduced exposure to human persecution. *Canadian Journal of Zoology* 78. https://doi.org/10.1139/z00-003 — coyotes exposed to heavy hunting and trapping were less active in daytime, so time-of-day patterns depend on hunting pressure.
- Petroelje, T. R. et al. (2013). Factors affecting the elicitation of vocal responses from coyotes. *Wildlife Biology*. https://doi.org/10.2981/12-022 — resident coyotes were about three times more likely to respond to calls than transients; responses were highest in August.
- USDA Forest Service Fire Effects Information System, *Canis latrans* — breeding usually January–March; juveniles often disperse October–February. https://research.fs.usda.gov/feis/species-reviews/cala
- MassWildlife, predator hunting tips — predators have a keen sense of smell; set up downwind; move if there is no response in 15–20 minutes. https://www.mass.gov/info-details/predator-hunting-tips
- Wind, cold and snow effects on calling success come mostly from hunter experience and agency advice, not controlled studies, so they are labelled as such in the app. Snow depth on the ground is not in the hourly forecast, so only falling snow is scored.

The in-app survival Field Manual is a fixed set of 46 survival guides with diagrams (enforced by its tests), so these citations live here and in the comments of `lib/services/hunt_forecast_service.dart` rather than as a new Field Manual guide.

## Rain Radar (Pro)

Animated precipitation radar overlay on the map. Pro only; toggled from
Layers → Rain Radar or from the weather sheet's "Animated Rain Radar" switch.
The choice is remembered in the Hive `settings` box (`rain_radar_enabled`).

### Sources

| Region shown                         | Source                                                                 | Product |
| ------------------------------------ | ---------------------------------------------------------------------- | ------- |
| Canada, Alaska and everywhere else   | Environment and Climate Change Canada (ECCC) MSC GeoMet WMS            | `RADAR_1KM_RRAI` 1 km North American composite, 6-minute cadence, 3-hour window |
| Continental US (map centre in CONUS) | NOAA nowCOAST GeoServer WMS (`nowcoast.noaa.gov/geoserver/observations/weather_radar/ows`) | `conus_base_reflectivity_mosaic`, NWS/OAR MRMS base reflectivity, 1 km, ~4-minute updates, ~8-hour window |

The US source was added so continental-US users have NOAA's own MRMS radar
mosaic; ECCC stays the source for Canada.

### Terms of use

- **ECCC GeoMet:** Open Government Licence – Canada. Commercial use permitted
  with attribution.
- **NOAA nowCOAST:** the GetCapabilities document declares `Fees: NONE` and
  `AccessConstraints: NONE`, and no API key is needed. nowCOAST is an NOAA
  National Ocean Service service; NWS web information is in the public domain
  and "may be used without charge for any lawful purpose" provided you do not
  claim it as your own, do not imply NOAA/NWS endorsement or affiliation, and
  do not present modified content as official government material
  (https://www.weather.gov/disclaimer). NWS may block clients whose request
  volume it considers abusive, so Atlix mounts only the 8 animation frames.
- RainViewer was rejected earlier because its free tier is personal-use only.
  No paid radar source is used.

### How the two sources are combined

- Each of the 8 animation frames mounts two raster sources: the ECCC frame and
  the nearest published NOAA scan. Both capabilities documents are fetched in
  parallel. The two services publish at different times, so the difference can
  exceed a few minutes (checked 2026-12-30 at 23:08 AT: ECCC 03:06:00Z, NOAA
  02:59:49Z). Frames outside NOAA's available range use its first or last scan,
  because nowCOAST returns a blank image for requests roughly 20 minutes or
  more outside that range. If NOAA capabilities cannot be fetched, the ECCC
  frame time is sent and nowCOAST chooses the nearest scan itself.
- Only one source is visible at a time. The visible source is chosen from the
  map centre: NOAA when the centre is inside a simplified continental-US
  outline (`RadarLayer.conusOutline`), ECCC otherwise. While the centre is within ~0.3° of the outline
  (`RadarLayer.distanceToConusOutlineDegrees`), the current source is held,
  which stops flicker when the centre sits on the border. The playback bar
  shows which source is active ("NOAA/NWS (US)" or "ECCC").
- Why not draw both at once: both mosaics contain cross-border precipitation,
  and overlapping them at 65 % opacity darkens shared precipitation. Mapbox
  raster layers cannot be clipped to a polygon, so a geographic split drawn at
  the same time is not possible. The trade-off is that a view straddling the
  border shows one source across the whole view; both sources carry
  precipitation on the other side of the border, so coverage is continuous.
- Outside the continental outline (Alaska, Hawaii, Canada, Mexico) the ECCC
  source is shown. nowCOAST also publishes Alaska and Hawaii mosaics, but they
  are not used yet.
- Playback controls, Pro gating, the saved toggle and offline behaviour are
  unchanged: when offline, tiles simply do not load.

### Code

| Component | File |
| --------- | ---- |
| Sources, frame times, tile URLs, US outline test | `lib/services/radar_layer.dart` |
| Layer mounting, playback, source switching | `lib/screens/map/_radar.dart` |
| Tests | `test/radar_layer_test.dart` |

## Solunar Times

The weather sheet shows a Solunar Times section under sunrise and sunset: major and minor periods, a 1-4 star rating, legal hunting hours and a 7-day outlook. See [solunar-coordinates-kmz.md](solunar-coordinates-kmz.md).
