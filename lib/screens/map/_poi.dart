part of 'map_screen.dart';

// ignore_for_file: invalid_use_of_protected_member, library_private_types_in_public_api

/// POI pin methods for [_MapScreenState].
extension _MapScreenPoi on _MapScreenState {
  /// Pin icon size on the map (the bitmap is 48x62 pt at 3x).
  static const double _waypointIconSize = 0.9;

  /// Adds one accent teardrop pin image per waypoint type to the map style.
  Future<void> _registerPoiIcons() async {
    final map = _mapboxMap;
    if (map == null) return;
    for (final type in WaypointTypes.all) {
      final img = await WaypointPinRenderer.render(type);
      await map.style.addStyleImage(
        'wp-${type.id}',
        img.pixelRatio,
        MbxImage(width: img.width, height: img.height, data: img.png),
        false,
        [],
        [],
        null,
      );
    }
  }

  /// Opens the Add Waypoint sheet for a tapped map point. A preview pin is
  /// shown on the map (and follows the chosen type) while the sheet is open.
  Future<void> _showPoiTypePicker(
    double lat,
    double lon, {
    String? forTripId,
  }) async {
    final map = _mapboxMap;
    final recents = WaypointRecentsService();
    final recentIds = await recents.load();
    final trips = await _tripOptions();
    if (!mounted) return;
    final defaultTrip =
        forTripId ?? context.read<TripSessionCubit>().state.session?.tripId;
    if (!mounted) return;

    final geometry = Point(coordinates: Position(lon, lat));
    PointAnnotation? preview;
    CameraState? previousCamera;
    if (map != null) {
      previousCamera = await map.getCameraState();
      preview = await _poiManager?.create(
        PointAnnotationOptions(
          geometry: geometry,
          iconImage: 'wp-${WaypointTypes.defaultId}',
          iconSize: _waypointIconSize,
          iconAnchor: IconAnchor.BOTTOM,
        ),
      );
      if (!mounted) return;
      // Centre the pin in the map area left visible above the sheet.
      map.flyTo(
        CameraOptions(
          center: geometry,
          padding: MbxEdgeInsets(
            top: WaypointEditorSheet.topInset(context),
            left: 0,
            bottom: WaypointEditorSheet.collapsedHeight(context),
            right: 0,
          ),
        ),
        MapAnimationOptions(duration: 350),
      );
    }

    final result = await WaypointEditorSheet.show(
      context,
      initialName: WaypointTypes.defaultName(DateTime.now()),
      initialTypeId: WaypointTypes.defaultId,
      recentTypeIds: recentIds,
      latitude: lat,
      longitude: lon,
      userLatitude: _effectiveLat,
      userLongitude: _effectiveLon,
      trips: trips,
      initialTripIds: {?defaultTrip},
      onTypeChanged: (type) {
        final pin = preview;
        if (pin == null) return;
        pin.iconImage = 'wp-${type.id}';
        _poiManager?.update(pin);
      },
    );

    if (preview != null) await _poiManager?.delete(preview);
    if (map != null && previousCamera != null) {
      map.flyTo(
        CameraOptions(
          center: previousCamera.center,
          zoom: previousCamera.zoom,
          bearing: previousCamera.bearing,
          pitch: previousCamera.pitch,
          padding: previousCamera.padding,
        ),
        MapAnimationOptions(duration: 300),
      );
    }
    if (result == null) return;

    await recents.markUsed(result.typeId);
    final poi = await _dropPoiPin(
      result.typeId,
      lat,
      lon,
      name: result.name,
      note: result.note,
      tempPhotoPath: result.newPhotoPath,
    );
    final tripIds = result.tripIds;
    if (tripIds != null && tripIds.isNotEmpty && mounted) {
      await context.read<TripSessionCubit>().setWaypointTrips(poi.id, tripIds);
    }
  }

  /// Trips offered in the waypoint sheet's "Add to trip" row.
  Future<List<WaypointTripOption>> _tripOptions() async {
    try {
      final trips = await context.read<TripSessionCubit>().trips.loadAll();
      return [for (final t in trips) WaypointTripOption(t.id, t.name)];
    } catch (_) {
      return const [];
    }
  }

  /// Edit a saved waypoint's name and type with the same sheet.
  Future<void> _editWaypoint(Poi poi) async {
    final recents = WaypointRecentsService();
    final recentIds = await recents.load();
    final trips = await _tripOptions();
    if (!mounted) return;
    final session = context.read<TripSessionCubit>();
    final inTrips = await session.trips.tripsForWaypoint(poi.id);
    if (!mounted) return;
    final result = await WaypointEditorSheet.show(
      context,
      title: 'Edit Waypoint',
      initialName: poi.displayName,
      initialTypeId: poi.typeId,
      recentTypeIds: recentIds,
      latitude: poi.latitude,
      longitude: poi.longitude,
      userLatitude: _effectiveLat,
      userLongitude: _effectiveLon,
      initialNote: poi.note,
      initialPhotoPath: poi.photoPath,
      trips: trips,
      initialTripIds: inTrips,
    );
    if (result == null) return;
    await recents.markUsed(result.typeId);
    final tripIds = result.tripIds;
    if (tripIds != null) await session.setWaypointTrips(poi.id, tripIds);
    final edited = poi.copyWith(
      name: result.name,
      typeId: result.typeId,
      note: result.note,
      clearNote: result.note == null,
    );
    if (result.newPhotoPath != null || result.removePhoto) {
      // Saves the new photo first, then deletes the old stored copy.
      await _poiService.replacePhoto(edited, result.newPhotoPath);
    } else {
      await _poiService.update(edited);
    }
    _refreshPoiAnnotations();
  }

  /// Let the user choose camera or gallery.
  Future<ImageSource?> _pickImageSource(BuildContext ctx) async {
    return showModalBottomSheet<ImageSource>(
      context: ctx,
      backgroundColor: Colors.grey[850],
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.camera_alt, color: Colors.white),
              title: const Text(
                'Camera',
                style: TextStyle(color: Colors.white),
              ),
              onTap: () => Navigator.pop(c, ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library, color: Colors.white),
              title: const Text(
                'Gallery',
                style: TextStyle(color: Colors.white),
              ),
              onTap: () => Navigator.pop(c, ImageSource.gallery),
            ),
          ],
        ),
      ),
    );
  }

  Future<Poi> _dropPoiPin(
    String typeId,
    double lat,
    double lon, {
    String? name,
    String? note,
    String? tempPhotoPath,
  }) async {
    final id = DateTime.now().millisecondsSinceEpoch.toString();
    final hikeId = context.read<HikeTrackCubit>().activeHikeId;

    // Copy photo to permanent storage if provided
    String? photoPath;
    if (tempPhotoPath != null) {
      photoPath = await _poiService.savePhoto(tempPhotoPath, id);
    }

    final poi = Poi(
      id: id,
      typeId: typeId,
      name: name,
      latitude: lat,
      longitude: lon,
      timestamp: DateTime.now(),
      note: note,
      photoPath: photoPath,
      hikeId: hikeId,
    );

    await _poiService.save(poi);
    await _addPoiAnnotation(poi);
    return poi;
  }

  Future<void> _addPoiAnnotation(Poi poi) async {
    final label = poi.displayName;
    final annotation = await _poiManager?.create(
      PointAnnotationOptions(
        geometry: Point(coordinates: Position(poi.longitude, poi.latitude)),
        iconImage: 'wp-${poi.typeId}',
        iconSize: _waypointIconSize,
        iconAnchor: IconAnchor.BOTTOM,
        textField: label,
        textSize: 11,
        textColor: Colors.white.toARGB32(),
        textHaloColor: Colors.black.toARGB32(),
        textHaloWidth: 1.0,
        textAnchor: TextAnchor.TOP,
        textOffset: [0.0, 0.5],
      ),
    );
    if (annotation != null) {
      _poiAnnotations[annotation.id] = poi;
      _poiPinById[poi.id] = annotation;
    }
  }

  Future<void> _loadSavedPois() async {
    final pois = await _poiService.loadAll();
    for (final poi in pois) {
      await _addPoiAnnotation(poi);
    }
  }

  void _showPoiDetail(Poi poi, String annotationId) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.grey[900],
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Header
                Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      alignment: Alignment.center,
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        color: kWaypointAccent,
                      ),
                      child: WaypointGlyph(type: poi.waypointType, size: 26),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            poi.displayName,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 20,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          if (poi.displayName != poi.waypointType.label)
                            Text(
                              poi.waypointType.label,
                              style: const TextStyle(
                                color: Colors.white54,
                                fontSize: 14,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '${poi.latitude.toStringAsFixed(5)}, ${poi.longitude.toStringAsFixed(5)}',
                    style: const TextStyle(color: Colors.white54, fontSize: 13),
                  ),
                ),
                const SizedBox(height: 4),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    _formatTimestamp(poi.timestamp),
                    style: const TextStyle(color: Colors.white38, fontSize: 12),
                  ),
                ),

                // Photo
                if (poi.photoPath != null) ...[
                  const SizedBox(height: 16),
                  GestureDetector(
                    onTap: () => _showFullPhoto(poi.photoPath!),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Image.file(
                        File(poi.photoPath!),
                        height: 200,
                        width: double.infinity,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => const SizedBox(
                          height: 200,
                          child: MissingPhotoPlaceholder(),
                        ),
                      ),
                    ),
                  ),
                ],

                // Notes
                if (poi.note != null && poi.note!.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.grey[800],
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      poi.note!,
                      style: const TextStyle(color: Colors.white, fontSize: 15),
                    ),
                  ),
                ],

                const SizedBox(height: 16),
                _pinBackcountrySection(ctx, poi),

                const SizedBox(height: 20),

                // Action buttons
                _poiActionButton(
                  icon: Icons.edit_location_alt,
                  label: 'Edit Waypoint',
                  color: kWaypointAccent,
                  onTap: () {
                    Navigator.pop(ctx);
                    _editWaypoint(poi);
                  },
                ),
                const SizedBox(height: 8),
                _poiActionButton(
                  icon: Icons.open_with,
                  label: 'Move Waypoint',
                  color: Colors.amber,
                  onTap: () {
                    Navigator.pop(ctx);
                    _startPoiMove(poi);
                  },
                ),
                const SizedBox(height: 8),
                _poiActionButton(
                  icon: Icons.edit,
                  label: poi.note != null ? 'Edit Notes' : 'Add Notes',
                  color: Colors.orangeAccent,
                  onTap: () async {
                    Navigator.pop(ctx);
                    final updated = await _editPoiNote(poi);
                    if (updated != null) {
                      _refreshPoiAnnotations();
                    }
                  },
                ),
                const SizedBox(height: 8),
                _poiActionButton(
                  icon: Icons.camera_alt,
                  label: poi.photoPath != null ? 'Change Photo' : 'Add Photo',
                  color: Colors.lightBlue,
                  onTap: () async {
                    Navigator.pop(ctx);
                    await _addPoiPhoto(poi);
                  },
                ),
                const SizedBox(height: 8),
                _poiActionButton(
                  icon: Icons.directions,
                  label: 'Get Directions',
                  color: Colors.green,
                  onTap: () {
                    _openDirections(poi.latitude, poi.longitude);
                  },
                ),
                const SizedBox(height: 8),
                Builder(
                  builder: (anchor) => _poiActionButton(
                    icon: Icons.ios_share,
                    label: 'Share Waypoint',
                    color: Colors.tealAccent,
                    onTap: () => _sharePoi(poi, anchor),
                  ),
                ),
                const SizedBox(height: 8),
                _poiActionButton(
                  icon: Icons.delete,
                  label: 'Delete Pin',
                  color: Colors.red,
                  onTap: () async {
                    Navigator.pop(ctx);
                    await _poiService.delete(poi.id);
                    _poiManager?.deleteAll();
                    _poiAnnotations.clear();
                    _poiPinById.clear();
                    await _loadSavedPois();
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _poiActionButton({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return SizedBox(
      width: double.infinity,
      height: 48,
      child: ElevatedButton.icon(
        style: ElevatedButton.styleFrom(
          backgroundColor: color.withValues(alpha: 0.15),
          foregroundColor: color,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: color.withValues(alpha: 0.3)),
          ),
        ),
        icon: Icon(icon, size: 20),
        label: Text(label),
        onPressed: onTap,
      ),
    );
  }

  Future<Poi?> _editPoiNote(Poi poi) async {
    final controller = TextEditingController(text: poi.note ?? '');
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.grey[850],
        title: const Text('Edit Notes', style: TextStyle(color: Colors.white)),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLines: 4,
          style: const TextStyle(color: Colors.white),
          decoration: InputDecoration(
            hintText: 'Enter notes',
            hintStyle: const TextStyle(color: Colors.white38),
            filled: true,
            fillColor: Colors.grey[800],
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide.none,
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text(
              'Cancel',
              style: TextStyle(color: Colors.white54),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text(
              'Save',
              style: TextStyle(color: Colors.orangeAccent),
            ),
          ),
        ],
      ),
    );
    if (result == null) return null;
    final updated = poi.copyWith(note: result.isNotEmpty ? result : null);
    await _poiService.update(updated);
    return updated;
  }

  Future<void> _addPoiPhoto(Poi poi) async {
    final source = await _pickImageSource(context);
    if (source == null) return;
    final xFile = await ImagePicker().pickImage(
      source: source,
      maxWidth: 1920,
      imageQuality: 85,
    );
    if (xFile == null) return;

    // Saves the new photo first, then deletes the old stored copy.
    await _poiService.replacePhoto(poi, xFile.path);
    _refreshPoiAnnotations();
  }

  void _refreshPoiAnnotations() {
    _poiManager?.deleteAll();
    _poiAnnotations.clear();
    _poiPinById.clear();
    _loadSavedPois();
  }

  void _openDirections(double lat, double lon) {
    // Shared Apple Maps / Google Maps chooser (remembers the user's choice).
    MapsDirections.navigateTo(context, lat, lon);
  }

  void _showFullPhoto(String photoPath) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            iconTheme: const IconThemeData(color: Colors.white),
          ),
          body: Center(
            child: InteractiveViewer(
              child: Image.file(
                File(photoPath),
                errorBuilder: (_, _, _) => const MissingPhotoPlaceholder(),
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _formatTimestamp(DateTime dt) {
    final now = DateTime.now();
    final diff = now.difference(dt);
    if (diff.inDays == 0) {
      return 'Today ${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    } else if (diff.inDays == 1) {
      return 'Yesterday ${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    }
    return '${dt.month}/${dt.day}/${dt.year}';
  }
}
