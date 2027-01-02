part of 'map_screen.dart';

// ignore_for_file: invalid_use_of_protected_member, library_private_types_in_public_api

/// POI pin methods for [_MapScreenState].
extension _MapScreenPoi on _MapScreenState {
  /// Pin icon size on the map (the bitmap is 48x62 pt at 3x).
  static const double _waypointIconSize = 0.9;

  /// Pin images added to the current style (default-colour ones plus any
  /// custom-colour ones created on demand).
  static final Set<String> _registeredPinImages = {};

  /// Adds one accent teardrop pin image per waypoint type to the map style.
  Future<void> _registerPoiIcons() async {
    final map = _mapboxMap;
    if (map == null) return;
    _registeredPinImages.clear();
    for (final type in WaypointTypes.all) {
      _registeredPinImages.add('wp-${type.id}');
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

  /// Style image id for [typeId] in [colorHex], registering the coloured pin
  /// the first time it is needed (cached by type + colour).
  Future<String> _pinImageFor(String typeId, String? colorHex) async {
    final id = WaypointPinRenderer.imageId(typeId, colorHex);
    final map = _mapboxMap;
    if (map == null || _registeredPinImages.contains(id)) return id;
    _registeredPinImages.add(id);
    try {
      final img = await WaypointPinRenderer.render(
        WaypointTypes.byId(typeId),
        color: WaypointColors.resolve(colorHex),
      );
      await map.style.addStyleImage(
        id,
        img.pixelRatio,
        MbxImage(width: img.width, height: img.height, data: img.png),
        false,
        [],
        [],
        null,
      );
    } catch (e) {
      _registeredPinImages.remove(id);
      debugPrint('[Poi] pin image $id failed: $e');
      return 'wp-$typeId';
    }
    return id;
  }

  /// Opens the Add Waypoint sheet for a tapped map point. A preview pin is
  /// shown on the map (and follows the chosen type) while the sheet is open.
  Future<void> _showPoiTypePicker(
    double lat,
    double lon, {
    String? forTripId,
    String initialTypeId = WaypointTypes.defaultId,
    Future<void> Function(Poi poi)? onSaved,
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
    var previewType = initialTypeId;
    String? previewColor;
    PointAnnotation? preview;
    CameraState? previousCamera;
    if (map != null) {
      previousCamera = await map.getCameraState();
      preview = await _poiManager?.create(
        PointAnnotationOptions(
          geometry: geometry,
          iconImage: 'wp-$initialTypeId',
          iconSize: _waypointIconSize,
          iconAnchor: IconAnchor.BOTTOM,
        ),
      );
      if (!mounted) return;
      // Centre the pin in the map area left visible above the sheet.
      _noteStartupExplicitTarget();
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

    final folders = await _waypointFolderService.loadAll();
    final suggestedTags = await _poiService.allTags();
    if (!mounted) return;
    final defaultFolder =
        (_waypointFilter.folderId != null &&
            _waypointFilter.folderId != kUnfiledFolderId)
        ? _waypointFilter.folderId
        : null;
    final result = await WaypointEditorSheet.show(
      context,
      initialName: onSaved != null && initialTypeId != WaypointTypes.defaultId
          ? WaypointTypes.byId(initialTypeId).label
          : WaypointTypes.defaultName(DateTime.now()),
      initialTypeId: initialTypeId,
      recentTypeIds: recentIds,
      latitude: lat,
      longitude: lon,
      userLatitude: _effectiveLat,
      userLongitude: _effectiveLon,
      onDirections: () => _startInAppDirections(lat, lon),
      currentWindDirectionDeg: _editorWindDirectionDeg(lat, lon),
      trips: trips,
      initialTripIds: {?defaultTrip},
      folders: folders,
      initialFolderId: defaultFolder,
      suggestedTags: suggestedTags,
      onCreateFolder: _createWaypointFolderInline,
      onTypeChanged: (type) async {
        previewType = type.id;
        final pin = preview;
        if (pin == null) return;
        pin.iconImage = await _pinImageFor(type.id, previewColor);
        _poiManager?.update(pin);
      },
      onColorChanged: (color) async {
        previewColor = WaypointColors.toHex(color);
        final pin = preview;
        if (pin == null) return;
        pin.iconImage = await _pinImageFor(previewType, previewColor);
        _poiManager?.update(pin);
      },
    );

    if (preview != null) await _poiManager?.delete(preview);
    // A follow-up hunting-spot action (good winds on the map, walk-in,
    // parking) moves the camera itself, so don't fly back first.
    final followUp =
        result != null && result.action != WaypointEditorAction.save;
    if (map != null && previousCamera != null && !followUp) {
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
      tempPhotoPaths: result.newPhotoPaths,
      colorHex: result.colorHex,
      folderId: result.folderId,
      tags: result.tags,
      goodWinds: result.goodWinds,
    );
    final tripIds = result.tripIds;
    if (tripIds != null && tripIds.isNotEmpty && mounted) {
      await context.read<TripSessionCubit>().setWaypointTrips(poi.id, tripIds);
    }
    if (onSaved != null) await onSaved(poi);
    if (!mounted) return;
    await _handleWaypointEditorAction(result.action, poi);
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
    final folders = await _waypointFolderService.loadAll();
    final suggestedTags = await _poiService.allTags();
    String? walkInName;
    String? parkingName;
    if (StandWindService.isStand(poi)) {
      final spot = await HuntingSpotService.instance.ensureSpotForStand(poi);
      if (spot != null && mounted) {
        final routes = context.read<GpxRouteCubit>().state.routes;
        final route =
            (spot.walkInRouteId != null
                ? routes.where((r) => r.id == spot.walkInRouteId).firstOrNull
                : null) ??
            // A walk-in the hunter deliberately cleared stays cleared.
            (spot.walkInRouteDetached
                ? null
                : routes.where((r) => r.targetPoiId == poi.id).firstOrNull);
        walkInName = route?.name;
        if (spot.parkingPoiId != null) {
          final allPois = await _poiService.loadAll();
          parkingName = allPois
              .where((p) => p.id == spot.parkingPoiId)
              .firstOrNull
              ?.displayName;
        }
      }
    }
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
      onDirections: () => _startInAppDirections(
        poi.latitude,
        poi.longitude,
        name: poi.displayName,
      ),
      initialNote: poi.note,
      initialPhotoPaths: poi.photoPaths,
      initialColorHex: poi.colorHex,
      initialGoodWinds: poi.goodWinds,
      currentWindDirectionDeg: _editorWindDirectionDeg(
        poi.latitude,
        poi.longitude,
      ),
      initialWalkInRouteName: walkInName,
      initialParkingName: parkingName,
      trips: trips,
      initialTripIds: inTrips,
      folders: folders,
      initialFolderId: poi.folderId,
      initialTags: poi.tags,
      suggestedTags: suggestedTags,
      onCreateFolder: _createWaypointFolderInline,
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
      colorHex: result.colorHex,
      clearColor: result.colorHex == null,
      folderId: result.folderId,
      clearFolder: result.folderId == null,
      tags: result.tags,
      goodWinds: result.goodWinds,
    );
    if (result.photosChangedFrom(poi.photoPaths)) {
      // Saves new photos first, then deletes stored copies that were removed.
      await _poiService.updatePhotos(
        edited,
        keep: result.keptPhotoPaths,
        newSources: result.newPhotoPaths,
      );
    } else {
      await _poiService.update(edited);
    }
    if (StandWindService.isStand(edited)) {
      await HuntingSpotService.instance.runSafely(
        () => HuntingSpotService.instance.ensureSpotForStand(edited),
      );
    }
    // Changing a stand to another type keeps its hunting-spot data, so
    // changing it back restores measurements, links and ballistics.
    _refreshPoiAnnotations();
    if (!mounted) return;
    await _handleWaypointEditorAction(result.action, edited);
  }

  Future<void> _handleWaypointEditorAction(
    WaypointEditorAction action,
    Poi poi,
  ) async {
    switch (action) {
      case WaypointEditorAction.save:
        return;
      case WaypointEditorAction.pickGoodWindsOnMap:
        await _startGoodWindMapPicker(poi);
      case WaypointEditorAction.setWalkInRoute:
        await _planWalkInRouteTo(poi);
      case WaypointEditorAction.setParkingSpot:
        await _pickParkingForStand(poi);
    }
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
    List<String> tempPhotoPaths = const [],
    String? colorHex,
    String? folderId,
    List<String> tags = const [],
    List<String> goodWinds = const [],
  }) async {
    final id = DateTime.now().millisecondsSinceEpoch.toString();
    final hikeId = context.read<HikeTrackCubit>().activeHikeId;

    // Copy photos to permanent storage.
    final photoPaths = <String>[];
    for (final temp in tempPhotoPaths) {
      photoPaths.add(await _poiService.savePhoto(temp, id));
    }

    final poi = Poi(
      id: id,
      typeId: typeId,
      name: name,
      latitude: lat,
      longitude: lon,
      timestamp: DateTime.now(),
      note: note,
      photoPaths: photoPaths,
      colorHex: colorHex,
      hikeId: hikeId,
      folderId: folderId,
      tags: tags,
      goodWinds: goodWinds,
    );

    await _poiService.save(poi);
    if (StandWindService.isStand(poi)) {
      await HuntingSpotService.instance.runSafely(
        () => HuntingSpotService.instance.ensureSpotForStand(poi),
      );
    }
    await _addPoiAnnotation(poi);
    if (_standWindConesEnabled && StandWindService.isStand(poi)) {
      unawaited(_refreshStandWindCones());
    }
    return poi;
  }

  Future<void> _addPoiAnnotation(Poi poi, {int? gen}) async {
    bool stale() => gen != null && (_poiPinGen[this] ?? 0) != gen;
    if (_poiPinHidden(poi)) return;
    final iconImage = await _pinImageFor(poi.typeId, poi.colorHex);
    if (_poiPinHidden(poi) || stale()) return;
    // Icon only: waypoint names are not drawn on the map (labels overlap).
    final annotation = await _poiManager?.create(
      waypointMapAnnotationOptions(
        latitude: poi.latitude,
        longitude: poi.longitude,
        iconImage: iconImage,
        iconSize: poiIconSizeForHuntingSpot(
          poi,
          _activeHuntingSpot,
          _waypointIconSize,
        ),
      ),
    );
    if (annotation != null && (stale() || _poiPinHidden(poi))) {
      await _poiManager?.delete(annotation);
      return;
    }
    if (annotation != null) {
      _poiAnnotations[annotation.id] = poi;
      _poiPinById[poi.id] = annotation;
    }
  }

  Future<void> _loadSavedPois() async {
    final gen = _poiPinGen[this] ?? 0;
    final pois = await _poiService.loadAll();
    unawaited(
      HuntingSpotService.instance.runSafely(
        HuntingSpotService.instance.syncFromStorage,
      ),
    );
    for (final poi in pois) {
      // A later redraw superseded this load.
      if ((_poiPinGen[this] ?? 0) != gen) return;
      await _addPoiAnnotation(poi, gen: gen);
    }
  }

  /// Redraws the base waypoint pins and waits for them.
  Future<void> _redrawPoiPins() async {
    // Imports, bulk edits, filters and trip visibility use this redraw.
    if (mounted && _standWindConesEnabled) {
      unawaited(_refreshStandWindCones());
    }
    final manager = _poiManager;
    if (manager == null) return;
    final gen = _poiPinGen[this] = (_poiPinGen[this] ?? 0) + 1;
    _poiAnnotations.clear();
    _poiPinById.clear();
    try {
      await manager.deleteAll();
      if (_poiPinGen[this] != gen) return;
      await _loadSavedPois();
    } catch (e) {
      debugPrint('[Waypoints] redraw failed: $e');
    }
  }

  Future<void> _showPoiDetail(Poi poi, String annotationId) async {
    WaypointFolder? folder;
    if (poi.folderId != null) {
      final folders = await _waypointFolderService.loadAll();
      folder = folders.where((f) => f.id == poi.folderId).firstOrNull;
    }
    if (!mounted) return;
    final savedWalkIn = context
        .read<GpxRouteCubit>()
        .state
        .routes
        .where((r) => r.targetPoiId == poi.id)
        .firstOrNull;
    final isStand = StandWindService.isStand(poi);
    var linkedSpotNames = const <String>[];
    if (!isStand) {
      final allPois = await _poiService.loadAll();
      final allSpots = await HuntingSpotService.instance.loadVisible(
        pois: allPois,
      );
      final poiById = {for (final p in allPois) p.id: p};
      linkedSpotNames = [
        for (final s in allSpots)
          if (s.linkedPoiIds.contains(poi.id))
            (s.name?.trim().isNotEmpty == true
                ? s.name!
                : (poiById[s.standPoiId]?.displayName ?? 'Hunting Spot')),
      ];
      if (!mounted) return;
    }
    showWaypointDetailSheet<void>(
      context,
      builder: (ctx) => WaypointDetailSheet(
        poi: poi,
        folderName: folder?.name,
        folderColor: folder?.color,
        savedWalkInRouteName: savedWalkIn?.name,
        onWalkInRoute: () {
          Navigator.pop(ctx);
          if (savedWalkIn != null) {
            context.read<GpxRouteCubit>().activate(savedWalkIn.id);
          } else {
            unawaited(_planWalkInRouteTo(poi));
          }
        },
        onPlanNewWalkInRoute: savedWalkIn == null
            ? null
            : () {
                Navigator.pop(ctx);
                unawaited(_planWalkInRouteTo(poi));
              },
        standWindSection: _buildStandWindSection(poi, annotationId),
        linkedSpotNames: linkedSpotNames,
        onLinkToHuntingSpot: isStand
            ? null
            : () {
                Navigator.pop(ctx);
                unawaited(_linkPoiToHuntingSpots(poi));
              },
        timestampLabel: _formatTimestamp(poi.timestamp),
        backcountrySection: _pinBackcountrySection(ctx, poi),
        onPhotoTapAt: poi.photoPaths.isEmpty
            ? null
            : (i) => WaypointPhotoGallery.open(
                context,
                poi.photoPaths,
                initialIndex: i,
              ),
        onEdit: () {
          Navigator.pop(ctx);
          _editWaypoint(poi);
        },
        onMove: () {
          Navigator.pop(ctx);
          _startPoiMove(poi);
        },
        onEditNotes: () async {
          Navigator.pop(ctx);
          final updated = await _editPoiNote(poi);
          if (updated != null) {
            _refreshPoiAnnotations();
          }
        },
        onChangePhoto: () async {
          Navigator.pop(ctx);
          await _addPoiPhoto(poi);
        },
        onDirections: () {
          Navigator.pop(ctx);
          _startInAppDirections(
            poi.latitude,
            poi.longitude,
            name: poi.displayName,
          );
        },
        onShare: (anchor) => _choosePoiShare(ctx, poi, anchor),
        onDelete: () async {
          Navigator.pop(ctx);
          await _poiService.delete(poi.id);
          await HuntingSpotService.instance.runSafely(
            () => HuntingSpotService.instance.pruneDeletedPoi(poi.id),
          );
          if (mounted && _standWindConesEnabled) {
            unawaited(_refreshStandWindCones());
          }
          _poiManager?.deleteAll();
          _poiAnnotations.clear();
          _poiPinById.clear();
          await _loadSavedPois();
        },
      ),
    );
  }

  Future<void> _linkPoiToHuntingSpots(Poi poi) async {
    final allPois = await _poiService.loadAll();
    await HuntingSpotService.instance.syncFromStorage();
    final spots = await HuntingSpotService.instance.loadVisible(pois: allPois);
    if (!mounted) return;
    final picked = await showLinkPoiToSpotsSheet(
      context,
      poi: poi,
      spots: spots,
      allPois: allPois,
    );
    if (!mounted || picked == null) return;
    for (final s in spots) {
      final shouldLink = picked.contains(s.id);
      final isLinked = s.linkedPoiIds.contains(poi.id);
      if (shouldLink && !isLinked) {
        await HuntingSpotService.instance.linkPoi(s.id, poi.id);
      } else if (!shouldLink && isLinked) {
        await HuntingSpotService.instance.unlinkPoi(s.id, poi.id);
      }
    }
    if (!mounted) return;
    AppNotification.success(
      context,
      picked.isEmpty
          ? 'Unlinked "${poi.displayName}" from hunting spots'
          : 'Linked "${poi.displayName}" to ${picked.length} hunting spot${picked.length == 1 ? '' : 's'}',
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

    // Adds the photo after the waypoint's existing ones.
    await _poiService.addPhotos(poi, [xFile.path]);
    _refreshPoiAnnotations();
  }

  void _refreshPoiAnnotations() {
    if (_standWindConesEnabled) unawaited(_refreshStandWindCones());
    _poiManager?.deleteAll();
    _poiAnnotations.clear();
    _poiPinById.clear();
    _loadSavedPois();
  }

  WaypointFolderService get _waypointFolderService =>
      _waypointFolderServices[this] ??= WaypointFolderService();

  WaypointMapFilter get _waypointFilter =>
      _waypointFilters[this] ?? WaypointMapFilter.none;

  List<WaypointFolder> get _cachedWaypointFolders =>
      _waypointFolderCache[this] ?? const [];

  Future<WaypointFolder?> _createWaypointFolderInline(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return null;
    final folder = WaypointFolder(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      name: trimmed,
      createdAt: DateTime.now(),
    );
    await _waypointFolderService.save(folder);
    _waypointFolderCache[this] = await _waypointFolderService.loadAll();
    return folder;
  }

  /// Plans a walk-in route to [stand]: uses Mapbox walking directions online
  /// where trail/road data exists and appends the final woods leg, or falls
  /// back to a direct woods line offline. Opens the Route Builder so the user
  /// can adjust vertices by hand and save the route to the stand.
  Future<void> _planWalkInRouteTo(Poi stand) async {
    _closeMapMenu();
    _cancelPoiMove();
    final fromLat = _effectiveLat;
    final fromLon = _effectiveLon;
    if (fromLat == null || fromLon == null) {
      _hikerTools.measure.start(
        mode: MeasureMode.plan,
        targetPoiId: stand.id,
        targetPoiName: stand.displayName,
        initialPoints: [GpxPoint(lat: stand.latitude, lon: stand.longitude)],
      );
      if (mounted) {
        AppNotification.info(
          context,
          'Tap the map to draw your walk-in route to ${stand.displayName}.',
        );
      }
      return;
    }
    final plan = await WalkInRoutePlanner.buildRoute(
      fromLat: fromLat,
      fromLon: fromLon,
      stand: stand,
    );
    if (!mounted) return;
    _hikerTools.measure.start(
      mode: MeasureMode.plan,
      targetPoiId: stand.id,
      targetPoiName: stand.displayName,
      initialPoints: plan.points,
    );
    AppNotification.info(
      context,
      plan.usedWalkingDirections
          ? 'Trail walk-in ready for ${stand.displayName}. Tap or long-press points to adjust, then Save.'
          : 'Offline woods route ready for ${stand.displayName}. Tap the map to shape your path, then Save.',
    );
  }

  Future<void> _applyWaypointFilter(WaypointMapFilter filter) async {
    _waypointFilters[this] = filter;
    _waypointFolderCache[this] = await _waypointFolderService.loadAll();
    if (mounted) setState(() {});
    await _redrawPoiPins();
  }

  Widget _waypointFilterBanner(BuildContext context) {
    final filter = _waypointFilter;
    if (!filter.isActive) return const SizedBox.shrink();
    final label = filter.label(_cachedWaypointFolders);
    return Positioned(
      top: MediaQuery.of(context).padding.top + 56 + _gpsHudBand,
      left: 0,
      right: 0,
      child: Center(
        child: Material(
          color: Colors.grey[900]?.withValues(alpha: 0.92),
          borderRadius: BorderRadius.circular(20),
          elevation: 4,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.filter_alt,
                  size: 15,
                  color: Colors.orangeAccent,
                ),
                const SizedBox(width: 6),
                Text(
                  label,
                  key: const Key('map-waypoint-filter-label'),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(width: 6),
                GestureDetector(
                  key: const Key('map-waypoint-filter-clear'),
                  onTap: () => _applyWaypointFilter(WaypointMapFilter.none),
                  child: const Icon(
                    Icons.close,
                    size: 16,
                    color: Colors.white70,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  bool _poiPinHidden(Poi poi) {
    final spot = _activeHuntingSpot;
    if (spot != null && !isPoiVisibleForHuntingSpot(poi, spot)) {
      return true;
    }
    final shown = _campingTrip.shown;
    if (shown != null && !shown.trip.waypointIds.contains(poi.id)) {
      return true;
    }
    return !_waypointFilter.matches(poi);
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

final _poiPinGen = Expando<int>('poiPinGen');
final _waypointFolderServices = Expando<WaypointFolderService>('wpFolderSvc');
final _waypointFilters = Expando<WaypointMapFilter>('wpFilter');
final _waypointFolderCache = Expando<List<WaypointFolder>>('wpFolderCache');
