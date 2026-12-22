# CarPlay and Android Auto

Atlix shows a navigation-style map on the car screen, similar to onX: the
satellite map following your position, your saved waypoints and the active
route, a Waypoints / Back to Truck list, turn-by-turn driving directions to a
pin, then straight-line guidance for the off-road part, and Start/Stop hike.
No typing, photos, AI or ballistics appear on the car screen.

Apple approved the CarPlay navigation entitlement for
`dev.markcwatson.atlix` on 2026-12-21, and `Runner.entitlements` now includes
`com.apple.developer.carplay-maps`. Car features are still **off in store
builds unless they are built with `--dart-define=CARPLAY_ENABLED=true`**.
See [Feature switch](#feature-switch).

## Architecture

```
Flutter (Dart)                               Native
lib/services/car/car_bridge.dart  ──snapshot──▶  CarBridge.swift / CarBridge.kt
  reads Hive (poi_pins, settings)                saves car/snapshot.json
  listens to cubits                              CarPlaySceneDelegate.swift (CarPlay)
  Mapbox Directions (driving)  ◀─requestRoute─   AtlixCarAppService.kt (Android Auto)
  HikeTrackCubit.start/stop    ◀─start/stopRecording─
```

- **Channel:** `dev.markcwatson.atlix/car` (MethodChannel, both directions).
  - Dart → native: `snapshot` (JSON string, schema below).
  - Native → Dart: `requestSnapshot`, `requestRoute` {targetId, fromLat,
    fromLon, toLat, toLon} → route JSON or null (also null for bad
    arguments, never an exception), `recording` (Dart → native, JSON
    status), `startRecording` → error
    message or null, `stopRecording`.
- **Read-only on app data.** `CarBridge` reads the saved pins straight from the
  `poi_pins` Hive box and the Back-to target from `settings`
  (`back_to_camp_target`), and watches both boxes for changes. It doesn't touch
  `PoiService`, `TripService` or the cubits' storage. The only writes are the
  hike cubit's normal `start()` / `stop()` when the driver taps those buttons.
- **Phone UI closed.** Native saves every snapshot to
  `Application Support/car/snapshot.json` (iOS, excluded from backup) or
  `filesDir/car/snapshot.json` (Android, atomic temp-file + rename, tolerant
  parsing), so the car screen opens with the last pins and camp even if the
  Flutter engine isn't running. In that case Start/Stop hike is disabled
  ("Open Atlix on your phone") and routing uses the cached route.
- **Mapbox token** is never in the snapshot. Native reads it from the build:
  iOS `MBXAccessToken` in the built Info.plist (set by the *Car Info.plist*
  build phase, `ios/scripts/car_info_plist.sh`, from `MAPBOX_PUBLIC_TOKEN` in
  Flutter's DART_DEFINES); Android string resource `atlix_car_mapbox_token`
  (`resValue` in `build.gradle.kts` from the same define). So a fresh install
  shows the map even if the car connects before Atlix was ever opened. The token
  should stay a public `pk.` token with default public scopes (styles, tiles,
  Directions); check URL/app restrictions in the Mapbox account.
- **Logging:** debug builds only, never exception text from HTTP (it contains
  the request URI); anything logged goes through `redactCarSecrets`.
- **Remounts:** a restore (PR #23's AppRestarter) mounts a new `CarBridgeHost`
  before disposing the old one. Only the bridge that currently owns the
  MethodChannel handler (`CarBridge.owner`) clears it, and a bridge disposed
  mid-`start()` stops after each await, so no stale watchers or timers stay.
- **Messages are deltas:** `snapshot` is only sent when its content changed;
  hike ticks send a small `recording` message (status, canStart, distance,
  time) at most every 5 s, and native then updates only the hike button
  instead of rewriting the file and redrawing every annotation.
- **Wiring:** `CarBridgeHost` wraps `MaterialApp` in `main.dart`.
  `AppDelegate` attaches the iOS bridge in `didInitializeImplicitFlutterEngine`
  and `MainActivity.configureFlutterEngine` attaches the Android one.
- **UIScene:** the app already used the UIScene lifecycle (`SceneDelegate:
  FlutterSceneDelegate`), so CarPlay is only a second scene role
  (`CPTemplateApplicationSceneSessionRoleApplication`) in `Info.plist`.

### Snapshot JSON (version 1)

```json
{
  "version": 1, "generatedAt": "2026-12-13T20:00:00.000Z",
  "metric": true, "mapboxToken": "pk...",
  "waypoints": [{"id": "…", "name": "Stand 3", "type": "Tree Stand", "lat": 44.6, "lon": -63.6, "color": "#FF9800"}],
  "camp": {"kind": "truck", "label": "Truck · Gate", "lat": 44.6, "lon": -63.6, "poiId": "…"},
  "recording": {"status": "idle|recording|paused|stopped", "canStart": true, "distanceMeters": 0, "durationSeconds": 0},
  "routes": [{"id": "…", "name": "Ridge loop", "points": [[44.6, -63.6], …]}],
  "activeTrip": "Moose trip"
}
```

Waypoints carry no notes, photos or AI data. Routes are thinned to 400 points.
Recording is pushed at most every 5 s while a hike ticks. `canStart` is true
only for Pro users with location already allowed, so the car never triggers a
permission prompt.

### Guidance

1. Picking a waypoint (or Back to Truck / Camp) shows a trip preview on CarPlay
   (Android Auto starts guidance straight away).
2. **Road part:** native asks Dart for a route; Dart calls Mapbox Directions
   (`mapbox/driving`, `steps=true`, GeoJSON geometry, same public token) and
   `parseCarDirections` turns each step into a maneuver (instruction, road,
   distance, duration, location, arrow symbol). CarPlay shows them as
   `CPManeuver` + `CPTravelEstimates`; Android Auto as `Step` / `Maneuver` in
   `RoutingInfo` plus a `TravelEstimate`. The step advances within 30 m of
   the next maneuver point.
3. **Fetching and rerouting** (same logic on both platforms): the car keeps
   *needs a route* separate from *past the road end*. While a target is set,
   the road end hasn't been reached and either there is no fresh route yet or
   you're more than 60 m off it, it requests a route, with one request in
   flight at a time (sequence-checked, 20 s native timeout) and a backoff of
   15 s → 30 s → 60 s … up to 5 min after failures or repeated off-route
   replies; the backoff resets once you're back on the route. Starting
   guidance before the first GPS fix simply fetches on the first fix. A
   failed or offline request never switches the trip to straight-line for
   good: it uses the cached route (or straight-line if none) and retries.
4. **Off-road part:** only at the end of the road (within 40 m), if the target is
   more than 50 m away, guidance switches to "Head NE · 450 m to Camp" with an
   arrow rotated to the target relative to your course. A yellow line joins
   the road end and the target.
5. **No route / no network / engine not running:** the last fetched route for
   the same target is reused from `car/route.json`; if there is none, it's
   straight-line guidance the whole way.
6. Arrival within 25 m. **End** finishes the trip.

## Feature switch

| Layer | Off (default) | On |
|---|---|---|
| Dart | `CarConfig.enabled == false`: bridge never starts, nothing is sent | `--dart-define=CARPLAY_ENABLED=true` |
| iOS signing | Device and Release builds use `Runner.entitlements` (no CarPlay) | Debug **simulator** builds always use `RunnerCarPlay.entitlements` (`CODE_SIGN_ENTITLEMENTS[sdk=iphonesimulator*]`) |
| iOS scene | The *Car Info.plist* build phase deletes the CarPlay scene from the built Info.plist unless `CARPLAY_ENABLED=true`, so store builds declare no CarPlay scene | Kept; appears in CarPlay once signed with `carplay-maps` |
| iOS code | `CarPlay.framework` and the Swift files are always compiled (Swift can't drop files per Dart define); without the scene nothing runs | Same |
| Android | Release: no car service, meta-data, car Kotlin code (`src/car/kotlin`) or Mapbox Android Auto extension / androidx.car.app dependency | Debug builds always; Release when built with `CARPLAY_ENABLED=true` (`build.gradle.kts` decodes Flutter's `dart-defines`, adds `src/car/AndroidManifest.xml`, `src/car/kotlin` and `releaseImplementation` of the extension) |

Notes:
- The simulator-only CarPlay entitlement (Debug, `[sdk=iphonesimulator*]`) is
  not tied to the define: entitlements can't be switched from a Dart define.
  With the define off the scene is removed anyway, so it has no effect.
- Debug APKs always contain the Android Auto service. Without the define the
  Dart bridge doesn't run, so the DHU shows an empty map with no pins. Build
  with the define for DHU testing.

### Enabling once Apple approves

Status: steps 1 and 4 are done (Apple approved on 2026-12-21). Steps 2, 3
and 5 still have to happen for each store build.

1. Apple approves the CarPlay **Navigation** request for `dev.markcwatson.atlix`. ✅
2. developer.apple.com → Identifiers → `dev.markcwatson.atlix` → Capabilities:
   confirm *CarPlay Navigation* (`com.apple.developer.carplay-maps`) is listed.
3. Profiles → regenerate (or let Xcode automatic signing refresh) the
   development and App Store profiles so they include the entitlement.
   `xcodebuild -exportArchive ... -allowProvisioningUpdates` lets automatic
   signing refresh the App Store profile.
4. ✅ Add the key to `ios/Runner/Runner.entitlements` (or point
   `CODE_SIGN_ENTITLEMENTS` for Debug/Release/Profile at
   `Runner/RunnerCarPlay.entitlements` and drop the simulator-only override):
   ```xml
   <key>com.apple.developer.carplay-maps</key>
   <true/>
   ```
   Debug/Release/Profile keep `CODE_SIGN_ENTITLEMENTS = Runner/Runner.entitlements`;
   the Debug simulator override to `RunnerCarPlay.entitlements` stays (it has
   the same keys). No other CarPlay entitlement is combined.
5. Build store releases with `--dart-define=CARPLAY_ENABLED=true` (alongside
   `--dart-define-from-file=.env`), for both `flutter build ipa` and
   `flutter build appbundle`. Without it the *Car Info.plist* phase removes
   the CarPlay scene and the app won't show on CarPlay even though it is
   signed with the entitlement.
6. Android: the same define adds the Android Auto service to the release AAB.
   Before the first upload, read the Google Play notes below.

## Google Play (Android Auto) notes

- Category `androidx.car.app.category.NAVIGATION`, `minCarApiLevel` 3,
  permissions `androidx.car.app.NAVIGATION_TEMPLATES` and `ACCESS_SURFACE`.
- The first AAB with the car service goes through Android Auto review against
  the [car app quality guidelines](https://developer.android.com/docs/quality-guidelines/car-app-quality).
  It can be rejected separately from the phone app, so ship it in its own
  release, and opt in under Play Console → Release → Advanced settings →
  Form factors → Android Auto.
- Release builds only accept the Android Auto / Automotive hosts in our own
  `res/values/car_hosts_allowlist.xml` (copied from androidx.car.app 1.4.0's
  sample list so a library update can't change it); debug builds accept all
  hosts.
- Navigation apps must show turn-by-turn guidance (Directions) and handle
  `onStopNavigation`; both are implemented.

## How to test

### Dart

`flutter test test/car_bridge_payloads_test.dart` covers the payloads, the
Directions → maneuver mapping, arrow symbols, the off-road leg and the geo
helpers.

### CarPlay Simulator (Mac)

1. `flutter build ios --simulator --debug --dart-define-from-file=.env --dart-define=CARPLAY_ENABLED=true`
2. Boot an iPhone simulator, `xcrun simctl install booted build/ios/iphonesimulator/Runner.app`,
   open Atlix once (sets the token and pushes waypoints), allow location.
3. Simulator → I/O → External Displays → CarPlay. Tap the Atlix icon.
4. Features → Location → Freeway Drive (or a custom GPX) to move.
5. Expected: satellite map following the puck; pins and the truck marker;
   Waypoints list sorted by distance with Back to Truck first; picking one →
   preview → Go → turn arrows and distances; drive past the road end →
   "Head … to …" arrow; End clears it. Turn Wi-Fi off and pick the same
   target again → cached route, or straight-line if none.

For a full CarPlay check outside the simulator, the separate CarPlay Simulator
app (Additional Tools for Xcode) works with a physical iPhone once the
entitlement is in the device profile.

### Android Auto Desktop Head Unit

1. `flutter build apk --debug --dart-define-from-file=.env --dart-define=CARPLAY_ENABLED=true`
   and install on a phone (debug builds always include the car service).
2. On the phone: Android Auto settings → tap the version 10× → Developer
   settings → *Start head unit server*; enable *Unknown sources*.
3. `adb forward tcp:5277 tcp:5277` then run
   `$ANDROID_HOME/extras/google/auto/desktop-head-unit` (SDK Manager →
   Android Auto Desktop Head Unit Emulator).
4. Open Atlix on the DHU. Expected: the same map, Waypoints list
   (`PlaceListNavigationTemplate`), guidance with maneuver arrows and an ETA,
   and End.

### Device test: starting a hike from the car with the phone app in the background

Needs a real phone (not covered by unit tests):
- Android 12+: `hike.start()` starts geolocator's location foreground
  service. Starting a foreground service from the background can throw
  `ForegroundServiceStartNotAllowedException`, and a bound car session isn't a
  documented exemption for the phone app. Test: open Atlix, background it,
  connect the DHU, tap Start hike. Expected: recording starts, or a clear
  message on the car screen. If it fails, the fix is to return a message
  ("Start the hike on your phone") instead of a HikeTrackError.
- iOS: starting background location while the app is backgrounded needs
  "Always" location permission. Test the same way with "While Using" and
  with "Always".

## Known limits (v1)

- Waypoint labels are drawn on CarPlay only; Android Auto shows coloured dots
  (names are in the list).
- Android Auto starts guidance without a separate route preview screen.
- When the phone app process isn't running, routing uses only the cache and
  hike buttons are disabled.
- Stopping a hike from the car ends recording; the save/discard summary waits
  on the phone.
