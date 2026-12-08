# Waypoints and Directions

Tapping the map opens the Add Waypoint sheet. It is modelled on the onX
sheet: a name field, a Recently Used row of types, and a More button that
opens a searchable grid of all types.

## Add Waypoint sheet

- **Types:** 52 hunting and outdoors types (tree stand, trail camera, blind,
  food plot, parking, camp and so on), defined in `lib/models/waypoint_types.dart`.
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

Saved pins are orange teardrops with the type's white icon and the name under
them, drawn by `lib/screens/map/waypoint_pin_renderer.dart`.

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

Icons are white glyphs from three open sets. Their SVGs are in
`assets/icons/waypoints/`:

- game-icons.net, CC BY 3.0 (most icons)
- Phosphor Icons, MIT
- Tabler Icons, MIT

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
