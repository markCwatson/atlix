# Waypoints and Directions

Tapping the map opens the Add Waypoint sheet. It is modelled on the onX
sheet: a name field, a Recently Used row of types, and a More button that
opens a searchable grid of all types.

## Add Waypoint sheet

- **Types:** 103 types: all 97 onX waypoint types plus Grouse, Trailhead,
  Bridge and Fence (kept from earlier builds), and Coyote Stand and
  Electronic Caller (both under Hunting Sign & Stands), defined in
  `lib/models/waypoint_types.dart`. Every type id from earlier builds still
  loads with its own icon.
- **Categories:** the All Types grid is split into sections: General, Big
  Game, Small Game & Predators, Birds & Waterfowl, Hunting Sign & Stands,
  Vehicles, Trails & Access, Camp & Structures, Terrain & Water, and Fishing &
  Foraging. Search filters within the sections (and matches section names).
- **Color:** a row of swatches (orange default, red-orange, red, amber, lime,
  forest green, teal, aqua, blue, purple, pink, brown, black, white). The
  choice is saved on the pin as `color` ("#RRGGBB"); pins without it use the
  default orange. Light colours (white, aqua, amber) get a dark glyph.
- **Photos:** any number of photos per pin, shown as a thumbnail strip with an
  Add tile and an x on each photo; tap a photo for a swipeable fullscreen
  viewer. Pins store `photoPaths` (and still write the first photo as
  `photoPath` for older builds); pins saved with only `photoPath` load as a
  one-photo list. Removed photos are deleted from storage after the pin is
  saved.
- **Recently Used:** the last four types saved, kept in Hive (`waypoint_prefs`
  box). New installs start with a default set.
- **All types:** a search field above a 5-column grid.
- **Name:** optional. If it is empty the pin shows its note, or failing that its type, as the label.
- **Distance and bearing:** under the title, the sheet shows the straight-line
  distance from the user, a compass bearing and the coordinates. This works
  offline.
- **Directions:** a button on the sheet, so a pin can be used for directions
  without saving it.
- The sheet also appears as Edit Waypoint from the pin detail sheet, to change
  a pin's name or type.

## Pins

Saved pins are teardrops in the pin's colour (orange by default) with the
type's icon and the name under them, drawn by
`lib/screens/map/waypoint_pin_renderer.dart`. Default-colour pins use the style
image `wp-<type>`; custom colours are rendered on demand as `wp-<type>-RRGGBB`
and cached per type and colour.

Pins saved before types existed are migrated the first time they load: each
is mapped to the closest new type from its old one. The untouched original list is copied once to the Hive
key `pins_pre_waypoint_types` in the `poi_pins` box, in case it's ever needed.

## Directions

`lib/services/navigation_launcher.dart` opens driving directions in the
user's choice of Apple Maps or Google Maps using plain links, with no routing
API or key.

- Directions asks "Apple Maps or Google Maps?". A "Remember my choice" box
  saves the answer (Hive `settings` box, key `directions_maps_app`), and after
  that Directions opens straight away. `MapsDirections.navigateTo` can be
  called with `forceChooser` to ask again, but no screen offers that yet.
- If the Google Maps app isn't installed, Google opens in the browser.
  `comgooglemaps` is listed in `LSApplicationQueriesSchemes` in `Info.plist`
  so the app can check.
- Saved waypoints use the same chooser (Get Directions on the pin sheet).
- Distance, bearing and coordinate formatting are in
  `lib/services/pin_directions_math.dart`, reusing the ballistics haversine
  and bearing code.

The old toolbar "pick a point" mode for directions was removed; tapping the
map replaces it. Long-press still places the ballistics target.

## Icons

Icons are glyphs from open sets, tinted at draw time. Their SVGs are in
`assets/icons/waypoints/`:

- game-icons.net, CC BY 3.0 (most icons)
- Phosphor Icons, Tabler Icons and Fluent Emoji High Contrast, MIT
- Material Design Icons, Apache 2.0
- Temaki, CC0

A few variants are composites made by the generator: a glyph with a letter
badge (Doe, Cow Elk, Elk Shed, Turkey Gobbler / Hen / Jake), a glyph in a
ring (Turkey Strut Zone), or a glyph with a smaller second glyph in the
bottom right corner (Coyote Stand: the coyote head with a crosshair).

Credits and licence texts are in the repo's `NOTICE` file, and the sheet has an
"Icon credits" link that opens the same list in the app.

`tools/waypoint_icons/mapping.json` maps each waypoint type to an icon, and
`tools/waypoint_icons/generate.js` regenerates the SVGs and the icon part of
the notice. Its header comment explains the inputs (the Iconify packages for
the three sets).

## Files

| File | Purpose |
|------|---------|
| `lib/models/waypoint_types.dart`, `waypoint_type_data.dart` | The type list, ids and icon credits |
| `lib/screens/map/waypoint_editor_sheet.dart` | Add / Edit Waypoint sheet |
| `lib/screens/map/waypoint_pin_renderer.dart` | Teardrop pin drawing |
| `lib/screens/map/_poi.dart` | Tap handling, pin detail sheet, edit |
| `lib/services/waypoint_recents_service.dart` | Recently Used types |
| `lib/services/poi_service.dart` | Pin storage and migration |
| `lib/services/navigation_launcher.dart` | Maps chooser and links |
| `lib/services/pin_directions_math.dart` | Distance, bearing, coordinates |

## Sharing waypoints

**Share Waypoint** on the pin detail sheet opens the native iOS / Android
share sheet with the waypoint name, a short note excerpt, the coordinates and
a link such as:

```
https://markcwatson.dev/atlix/pin?v=1&lat=44.6488&lng=-63.5752&name=North+Stand&icon=tree_stand&notes=By+the+creek
```

If the pin has a photo we still have on disk, it is attached alongside the
text; otherwise only the text and link are shared.

- **No backend.** Everything is in the link (`lib/services/waypoint_share_codec.dart`).
  Coordinates are rounded to 6 decimals, names are capped at 80 characters
  and notes are shortened (with an ellipsis) so the link stays under 1,800
  characters for SMS / iMessage.
- **People without Atlix** open a static page on markcwatson.dev
  (`/atlix/pin/index.html` in the markcwatson.dev repo) showing the pin on a
  map with Open in Apple Maps, Open in Google Maps, Copy Coordinates and
  Open in Atlix buttons.
- **People with Atlix** open the same link straight into the app (Universal
  Links on iOS, verified App Links on Android). `atlix://pin?...` works too
  and is what the web page's Open in Atlix button uses.
- **Opening a link** (cold start or while running) is handled by
  `WaypointLinkService` (`app_links`) and `_share.dart` on the map screen: the
  map flies to the spot with a temporary pin and the **Shared Waypoint** sheet
  shows the name, icon, notes and coordinates with **Save Waypoint**,
  Directions and Dismiss. Nothing is saved without tapping Save, and a pin
  already saved at the same coordinates shows "Already in Your Waypoints".
  Unknown icon names fall back to Location; links with missing or invalid
  coordinates are ignored.

### Platform setup

- iOS: `ios/Runner/Runner.entitlements` has `applinks:markcwatson.dev`
  (Associated Domains; automatic signing adds the capability to the App ID),
  `Info.plist` registers the `atlix` URL scheme and sets
  `FlutterDeepLinkingEnabled` to false so Flutter's router doesn't also try to
  handle the link.
- Android: `AndroidManifest.xml` has an `autoVerify` intent filter for
  `https://markcwatson.dev/atlix/pin` and one for `atlix://pin`, and sets
  `flutter_deeplinking_enabled` to false.
- Website: `/.well-known/apple-app-site-association` (app ID
  `N2YD8MQU26.dev.markcwatson.atlix`) and `/.well-known/assetlinks.json`
  (package `dev.markcwatson.atlix`). `assetlinks.json` lists the upload key
  SHA-256; once Play App Signing is set up, the **App signing key** SHA-256
  from Play Console (Setup > App signing) must be added there too, or App
  Links won't verify for Play installs.

### Testing links

```sh
# Android (emulator or device)
adb shell am start -a android.intent.action.VIEW \
  -d "https://markcwatson.dev/atlix/pin?v=1\&lat=44.6488\&lng=-63.5752\&name=Test\&icon=buck"
adb shell am start -a android.intent.action.VIEW -d "atlix://pin?lat=44.6488\&lng=-63.5752"

# iOS simulator
xcrun simctl openurl booted "atlix://pin?lat=44.6488&lng=-63.5752&name=Test"
```

## Stand & Blind Wind Cones and Best Stands Now

Hunting stand and blind waypoint types (`tree_stand`, `stand`, `blind`, `prepped_tree`, `coyote_stand`) support:

- **Good Wind Directions:** interactive compass rose in the waypoint editor, split into 8 wedge slices (N, NE, E, SE, S, SW, W, NW; wind FROM). Tap a slice to toggle it; any number can be selected, and selected slices fill green. Saved stands reopen with their winds selected. When a wind is known, an amber marker on the rim shows the current wind direction. Each slice has a screen-reader label and a 48 pt target. Stored in `Poi.goodWinds`.
- **Stand Wind Cones layer:** Drawn in Mapbox GeoJSON downwind of each stand, with cone spread and reach scaled by wind speed (wider/shorter in calm air, narrower/longer in stronger wind) and colored by suitability (green = Good, amber = Marginal/calm, red = Wrong Wind, blue = Unconfigured), plus a status ring under each stand pin. While the layer is on, each stand that has good winds also shows small arrow ticks around its marker, one per picked good wind. Each tick sits on the side the wind comes from and points in toward the stand, so the stand's good winds can be read without tapping it. The tick matching the current wind (its 8-point compass sector) is drawn larger and amber. Ticks come from saved waypoint data, so they work offline and still show when no wind is known (then none is highlighted). They follow waypoint edits, moves, deletes and the folder/tag filter, and disappear when the layer is turned off. Stand wind cones are not Pro-gated, and neither are the ticks.
- **Best Stands Now sheet:** Accessible from Tools → Stands, ranking all saved stands for current wind (free) or forecast slots (`+3 hrs`, `Tomorrow AM`, `Tomorrow PM`, Pro) with 12-hour lookahead good-hour counts and one-tap fly-to.

## Coordinate formats and KMZ export

Waypoint details show coordinates in decimal degrees, DMS, UTM or MGRS (Settings > Coordinates, or long-press the coordinates). The globe button on the Waypoints screen exports waypoints, tracks and routes as KMZ for Google Earth. See [solunar-coordinates-kmz.md](solunar-coordinates-kmz.md).
