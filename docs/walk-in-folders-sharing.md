# Walk-In Routes, Waypoint Folders & Group Sharing

## Waypoint Folders & Tags (100% Offline)
- Organise hundreds of waypoints by property or hunting area with colour-coded folders and tags.
- Filter the map directly to any folder and/or tag, search across names, notes, folders, and tags, or long-press in Waypoints to bulk-move and bulk-tag many pins at once.
- Deleting a folder never deletes its waypoints — they move safely to Unfiled.
- Existing waypoints saved before folders existed migrate automatically with `folderId = null` and `tags = []`.

## Stand Walk-In Routes, Red-Light Night Mode & Back-Track (100% Offline Follow)
- Open any stand or blind waypoint and tap **Plan Walk-In Route**. Online, Atlix uses Mapbox walking directions where trail/road data exists and appends the final woods leg to the stand; offline, it starts with a direct woods line you can shape by hand in the Route Builder with live distance and climb.
- Save the route directly to the stand (`targetPoiId`, `isWalkIn = true`).
- Tap **Night** on the active route card for a low-glare red-light night-vision palette and high-contrast crimson route line, with live **On route / Off route** distance readout.
- Tap **Back-Track Out** during an active hike or from any saved hike summary to reverse your exact walked-in path into a followable route out in the dark.

## Group Sharing (.atlix) & GPX Import (onX Hunt / HuntStand)
- Share any folder, stand (automatically bundling its linked walk-in routes), or multi-selection as an `.atlix` file.
- Use **Import GPX** from Waypoints or Routes to import waypoint-only, track-only, or mixed GPX files exported from onX Hunt or HuntStand (preserving names, `<desc>`/`<cmt>` notes, icons/symbols, colours, categories/folders, and multiple tracks while skipping duplicate waypoints on re-import).
