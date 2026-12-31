# Atlix backup format (`.atlix`)

Atlix has no accounts or backend, so moving to a new phone (including iPhone ↔ Android) goes through one encrypted file the user sends to themselves. Code: `lib/services/backup/` (container: `backup_container.dart`, data: `backup_service.dart`, OS file intake: `backup_intake.dart`). Tests: `test/backup_test.dart`.

## File layout

```
offset  size  field
0       6     magic "ATLIX\0" (41 54 4C 49 58 00)
6       2     container version, uint16 big-endian (1 for backups, 2 for shares)
8       4     header JSON length N, uint32 big-endian (max 64 KiB)
12      N     header JSON, UTF-8
12+N    ...   ciphertext chunks
```

Bytes 0 … 12+N-1 are the **header bytes**. They are authenticated: every chunk's AAD starts with SHA-256(header bytes), so changing any header byte fails decryption.

### Header JSON

```json
{
  "format": "atlix-backup",
  "schemaVersion": 1,
  "app": {"version": "1.0.25", "build": "30"},
  "platform": "ios",
  "createdAt": "2026-12-13T19:41:00.000Z",
  "includesPhotos": true,
  "kdf": {"name": "argon2id", "version": 19, "memoryKiB": 32768, "iterations": 3,
          "parallelism": 1, "hashLength": 64, "salt": "<16 bytes, base64>"},
  "keyCheck": "<16 bytes, base64>",
  "cipher": {"name": "aes-256-gcm", "nonce": "<12-byte base nonce, base64>",
             "chunkSize": 1048576, "tagLength": 16, "plaintextLength": 123456}
}
```

### Key derivation

- Argon2id (v1.3), **m = 32 MiB (32768 KiB), t = 3, p = 1**, 64-byte output, 16-byte random salt per export.
- Measured about 0.2-0.3 s on a desktop CPU (AOT Dart); expected well under ~1 s on a mid-range phone. It runs in a background isolate so the UI never freezes.
- Output bytes 0-31: AES-256 key. Bytes 32-63: **key check** = first 16 bytes of SHA-256("atlix-key-check-v1" ‖ bytes 32-63). The key check lets import say "wrong passphrase" instead of "damaged file". It gives an attacker nothing beyond what the ciphertext already gives (both need the Argon2id work per guess).
- On import the KDF parameters come from the header but are checked before Argon2 runs: memory ≤ 64 MiB (65536 KiB), iterations ≤ 4, parallelism 1-4, hashLength exactly 64, salt exactly 16 bytes, key check exactly 16 bytes. Anything else → "damaged or modified". Key bytes are wiped after use.

### Chunked AES-256-GCM

The plaintext (a zip, below) is encrypted in chunks of `chunkSize` bytes (1 MiB) so a few-hundred-MB backup never sits in memory:

- chunk i ciphertext = AES-256-GCM(key, nonce_i, plaintext_i, aad_i) followed by its 16-byte tag; every chunk except the last has exactly `chunkSize` plaintext bytes.
- nonce_i = base nonce with its last 4 bytes XORed with i (uint32 big-endian). The base nonce is random per export and the key is unique per export (fresh salt), so nonces never repeat under one key.
- aad_i = SHA-256(header bytes) ‖ uint32 BE i ‖ final flag (1 for the last chunk, else 0). This binds the header, stops chunks being reordered, and makes truncation (dropping trailing chunks) fail.

On iOS/Android AES-GCM uses the platform implementation through `cryptography_flutter` (registered automatically); tests use the pure-Dart one.

## Payload (zip, stored uncompressed)

```
manifest.json
data/<domain>.json
media/<file name>
```

- `manifest.json`: `format`, `schemaVersion`, `createdAt`, `app`, `platform`, `includesPhotos`, `counts` (records per domain), `photoCount`, and `entries`: for every data and media entry its `sha256` (hex) and `bytes`. Import checks every hash.
- `data/<domain>.json`: `{"domain": "...", "schemaVersion": 1, "records": [...]}`. Records are the app's own stored JSON, unchanged except photo fields, which hold bare file names. Every list record has a stable `id` (records from very old builds without one are matched by a SHA-256 of their content).
- `media/<name>`: original photo files. `<name>` is the stored file name (`<recordId>.jpg` or `<waypointId>_<micros>.jpg`), which is what the records reference. On restore they go into `<Documents>/identification_photos/` or `<Documents>/waypoint_photos/` on the new device; records only store the file name and the app rebuilds the full path from the current documents directory, so iOS/Android path differences don't matter.

### Domains

| Domain id | Hive box / key | Notes |
|---|---|---|
| `waypoints` | `poi_pins` / `pins` | all metadata, `photoPaths` + legacy `photoPath` → media |
| `track_ids` | `track_results` / `results` | track/scat/animal AI results with detections, confidences, location, time, `imagePath` → media |
| `plant_ids` | `plant_results` / `results` | plant AI results with top matches, `imagePath` → media |
| `trips` | `trips` / `trips` | trip plans, packing lists, linked hikes/waypoints/routes |
| `hikes` | `hike_tracks` / `tracks` | recorded hikes |
| `lines` | `saved_lines` / `lines` | saved lines & measurements |
| `weapon_profiles` | `profiles` / `profile_list` | rifle and shotgun profiles |
| `weather_profiles` | `weather_profiles` / `profiles` | saved weather |
| `gpx_routes` | `gpx_routes` / `route:<id>` | imported GPX routes, one record per key: `{"key","value"}` |
| `shotgun_calibrations` | `shotgun_calibrations` / `cal_<id>`, `sessions_<id>` | pattern calibration records and session history |
| `my_camps` | `camping_my_camps_v1` / `<campId>` | private My Camps pins with `photoPath` → media (`waypoint_photos/`) |
| `camping_trips` | `camping_trips_v1` / `<tripId>` | multi-night camping trips, start date, party size, nightly camps, saved night forecasts, linked route, hike and waypoint ids, day plans, packing lists, status, start and end times, offline region id, sleeping bag rating, fire restriction reminder, nightly site and permit numbers, and trip `photoPaths` → media (`waypoint_photos/`) |
| `settings` | see below | `{"box","key","value"}` entries (including file-backed preferences) |

Settings entries: `settings` box (`units_system`, `units_temperature`, `activity_profile`, `back_to_camp_target`, `directions_maps_app`, `hike_calorie_body_weight_kg`, `hike_calorie_pack_weight_kg`, `hike_calorie_terrain`, `gps_hud_visible`, `gps_hud_collapsed`, `low_power_mode`), `profiles/active_index`, `gpx_routes/active_route_id`, `waypoint_prefs/recent_types`, `pattern_prefs/hidden_circles`, and `file/star_finder_prefs_v1.json` (Night Sky / Star Finder preferences in Documents).

The **field journal** has no store of its own: it is built from waypoints, plant and track results (by hike id or time window), so it comes back with them, photos included.

## Store inventory

| Store | Included? | Why |
|---|---|---|
| `poi_pins` (`pins`) + `waypoint_photos/` | Yes | waypoints and their photos |
| `poi_pins` (`pins_pre_waypoint_types`) | No | one-time internal migration backup |
| `track_results` + `identification_photos/` | Yes | AI track/scat/animal history with photos |
| `plant_results` + `identification_photos/` | Yes | AI plant history with photos |
| `trips` | Yes | trips |
| `hike_tracks` (`tracks`) | Yes | recorded hikes |
| `hike_tracks` (`active_track_recovery`) | No | crash recovery for a hike in progress on the old device |
| `saved_lines` | Yes | lines / measurements |
| `gpx_routes` (routes, `active_route_id`) | Yes | imported routes and the active one |
| `profiles` (`profile_list`, `active_index`) | Yes | rifle/shotgun profiles |
| `shotgun_calibrations` | Yes | pattern/calibration results |
| `weather_profiles` | Yes | saved weather |
| `waypoint_prefs` (`recent_types`) | Yes | recent waypoint types |
| `pattern_prefs` (`hidden_circles`) | Yes | pattern display preference |
| `camping_my_camps_v1` + `waypoint_photos/` | Yes | private My Camps pins and photos |
| `camping_trips_v1` | Yes | multi-night camping trips, packing lists, trip progress and photos |
| `hunting_spots_v1` | Yes | hunting spots (linked stand, parking, walk-in route, POIs, measurements & ballistics) |
| `camping_offline_areas_v1`, `camping_offline_sites_v1`, `camping_cache_tiles_v1` | No | re-downloadable offline campsite caches |
| `settings`: units, activity profile, back-to-camp target, directions app, hike calorie prefs, GPS HUD prefs, Low Power Mode | Yes | user preferences |
| `file/star_finder_prefs_v1.json` | Yes | Night Sky / Star Finder preferences |
| `settings`: `setback_disclaimer_vintage` | No | legal acknowledgement; the user should see the disclaimer again on the new device |
| `settings`: `on_device_data_notice_acknowledged_v1` | No | first-launch on-device data notice acknowledgement; each new installation shows the notice once, and restoring keeps the local acknowledgement |
| `settings`: `last_known_location`, `last_map_viewport` | No | ephemeral last GPS fix / camera viewport |
| Offline map regions / Mapbox tile store | No | large; downloaded again |
| `land_packs/`, `setback_packs/` (app support dir) | No | large; downloaded again |
| Subscription / purchase stat## Import

1. Read and validate the header (magic, container version, bounds, KDF limits). Unknown magic → "not an Atlix backup"; container version > 1 → "made by a newer version of Atlix". Files opened from other apps are header-checked before the passphrase is asked for.
2. Check free space (about 2× the file size), derive keys, compare the key check → "wrong passphrase".
3. Decrypt chunk by chunk into a temp zip; any tag failure, truncation or `plaintextLength` mismatch → "damaged or modified", and the partial plaintext is deleted.
4. Unzip (off the UI thread), verify every SHA-256 in the manifest, extract photos to a temp folder, delete the plaintext zip.
5. **Migrate**: `BackupMigrations.steps[n]` upgrades schema n → n+1 (v1 is the baseline, no steps yet). A `schemaVersion` newer than the app's → "made by a newer version of Atlix".
6. **Validate everything before any write**: per-domain record counts must match the manifest (checked on the data as stored, before migrations); every record must decode through its model's `fromJson`; keyed keys/values must decode; settings must have the right type and an allowed value; every referenced photo must be in `media/` (or listed in `missingPhotos`) when `includesPhotos`. Unknown domains are ignored. Any failure → nothing changes.
7. Preview counts per domain, then:
   - **Merge**: add records whose stable id (or key, for keyed domains and settings) isn't on the phone; keep everything local; lists are re-sorted newest first. Weapon profiles are appended after the local ones, so local indices never move and `active_index` is left alone; only when the phone has no profiles is the backup's active profile used. Shotgun calibration sessions merge per key (`sessions_<id>`), not per session.
   - **Replace all** (confirmed): only domains present in the backup are replaced. `profiles/active_index` belongs to `weapon_profiles` and `gpx_routes/active_route_id` to `gpx_routes`: they are written (or cleared) only when that domain is restored, never by the settings domain alone; others are untouched, along with excluded stores. From a no-photos backup, local photos still referenced by restored records are kept (the confirm dialog says so); others in the replaced folders are deleted.
8. **Transactional apply** (`<appSupport>/backup_restore/`):
   1. Precompute every write; check free space.
   2. Snapshot just the keys being written (and the photo folders involved) to `rollback.json`. It and `journal.json` are always written atomically (temp file, flush, rename).
   3. `journal.json` = `applying`.
   4. Photos: build `<folder>.staging`, rename the live and legacy folders to `*.rollback`, rename staging to live (Merge copies new files into the live folder and records them).
   5. Hive puts, flush, `journal` = `committed`, delete `*.rollback`/`*.staging` and the restore folder.
   Any error before commit rolls back the snapshot and folders and shows "Nothing on this phone was changed". A cleanup error after commit is still a success (the app restarts; the next launch finishes the cleanup). At startup, before any service opens Hive, a journal still saying `applying` (or unreadable) is rolled back; `committed` just finishes the cleanup. Recovery never throws and never blocks launch: each rollback step is tried on its own; if `rollback.json` is unreadable, the `*.rollback` photo folders are still renamed back and the restore folder is cleared; a step that keeps failing is retried on up to 3 launches, then dropped.
9. The app is rebuilt with a fresh navigator key so every screen reloads the restored data and the import screen is gone. Temp files (and the iOS Inbox / Android cache copy) are deleted.

Free space is read from the OS (iOS `volumeAvailableCapacityForImportantUsage`, Android `StatFs`) over the `dev.markcwatson.atlix/backup_files` channel; only if that's unavailable is a reservation probe written, in the temp folder.

Startup also sweeps leftovers older than an hour (including `.atlix_space_probe_*` files that older builds left in Documents): `atlix_export_*` / `atlix_import_*` temp folders, `Atlix-backup-*.atlix` and `Atlix-share-*.atlix` exports, `incoming_backups`, picked `.atlix` copies and `Documents/Inbox/*.atlix`.
nup removes.
7. The app tree is rebuilt so every screen reloads the restored data. Temp files (and the iOS Inbox / Android cache copy) are deleted.

## Opening a file from another app

- Files are shared as `.atlix` attachments with MIME `application/x-atlix` and the subject "Open in Atlix" (no body text). The older MIME `application/vnd.markcwatson.atlix-backup` is still accepted.
- iOS: `CFBundleDocumentTypes` + `UTExportedTypeDeclarations` declare `dev.markcwatson.atlix.backup` ("Atlix File", extension `atlix`, MIME `application/x-atlix` and the older type, conforms to `public.data` and `public.content`). `LSSupportsOpeningDocumentsInPlace` and `UISupportsDocumentBrowser` are false, so iOS copies the file into `Documents/Inbox` and hands Atlix a `file://` URL via `app_links`. The file that launched the app is claimed before the startup sweep, which leaves it alone.
- Android: `VIEW` intent filters for the Atlix MIME types, `application/octet-stream` (what Gmail/Drive usually report) and `*.atlix` paths (with any type or none), plus a `SEND` filter for the Atlix MIME types that `MainActivity` rewrites to `VIEW`. The provider's display name is kept in the cached copy's name. `app_links` delivers the `content://` URI and `MainActivity` copies it into the cache over the `dev.markcwatson.atlix/backup_files` channel, on a background thread (shut down with the activity), only after checking the `ATLIX\0` header, a 2 GB size cap and free space (partial copies are deleted). A file without the header shows "That file isn't an Atlix backup." The filters are not `BROWSABLE`, so web pages can't trigger them. Repeated deliveries of the same URI within 5 s are ignored; opening the same attachment again later works.

## Export

Optional passphrase (min 10 characters, strength hint) entered twice, a clear "forgotten passphrase = unrecoverable" warning when one is set, an "Include photos" toggle (on by default; off drops waypoint photos and media, identification records keep their file name and show the placeholder), and the estimated size (free space is checked first; progress is shown and back is blocked while busy), with a note to use AirDrop/Files/Drive above ~20 MB. The file (`Atlix-backup-YYYY-MM-DD.atlix`) is written to temp storage, shared with the system share sheet, then deleted. The plaintext zip only exists in the app's temp folder during export and is always deleted.

## Sharing and optional passphrase (header v2)

Share files (`Atlix-share-YYYY-MM-DD.atlix`) use the same `.atlix` container. Code: `lib/services/backup/share_data.dart`. Tests: `test/share_data_test.dart`, `test/share_widgets_test.dart`.

- **Container version**: full backups stay at 1. Shares are written as 2, so older builds refuse them as newer instead of offering Replace all with a partial file.
- **Header v2 fields**: `headerVersion: 2`, `kind` (`backup` or `share`), `itemTypes` (shares only: the domain ids inside) and `passphraseProtected`. `kind` and `itemTypes` are repeated in `manifest.json`, and a mismatch in `kind` is treated as damaged. A missing `kind` means `backup`. A newer `headerVersion` or an unknown `kind` is refused as made by a newer version.
- **Default key**: with no passphrase the file is still encrypted, using the built-in `BackupContainer.defaultKey` and a cheap Argon2id setting (1 MiB, 1 iteration). This only keeps casual snooping out, because anyone with Atlix can open such a file. Import always tries the default key first and asks for a passphrase only when that fails or `passphraseProtected` is true. Older passphrase backups have no v2 fields and import as before.
- **Contents**: a share holds only the selected items from the shareable domains (waypoints, hikes, routes, My Camps, trips, camping trips, track and plant IDs), plus what they link to: a trip's camps, routes, hikes and waypoints, and the waypoints and identifications recorded on a hike. Settings and personal profiles are never included. Offline region links are dropped, and an active camping trip is shared as a plan.
- **Merge only**: importing a share never changes or deletes existing data. An item whose id is free is added as is. If the id is taken and the content matches, the item is skipped. If it differs, the item is added as a copy under a new id derived from its content, so importing the same file again finds that copy and skips it. Links inside the share are remapped to the ids used on this phone. Links to items outside the share are dropped, except campsite ids that no local My Camp uses. Photos whose file names are taken get new names. The import then goes through the normal transactional Merge.
