part of 'map_screen.dart';

// ignore_for_file: invalid_use_of_protected_member, library_private_types_in_public_api

/// Asset editing started from the Hunting Spot map card: add / edit / redraw /
/// remove the walk-in route, add / move / remove parking, link / add / unlink
/// waypoints, add / rename / delete measurements, add / rename / delete shots
/// and give a shot without coordinates a target point. Every flow that takes
/// over the map hides the card and brings the same card (Assets still open)
/// back when it ends.
enum _SpotCardFlow { walkIn, measure, newPoi, shotTarget }

class _SpotCardAssetState {
  bool assetsExpanded = false;
  bool cardMinimized = false;
  RouteProfile? walkInProfile;
  bool walkInElevationLoading = false;
  int walkInElevationGen = 0;

  /// Flow that hid the card, if any.
  _SpotCardFlow? flow;

  /// Stand whose card should come back when [flow] ends.
  String? returnStandId;

  /// Walk-in route being edited or redrawn (updated in place on save).
  String? editingWalkInId;

  /// Spot a measurement finished in measure mode is saved to directly.
  String? measureSpotId;

  /// Spot a shot saved from the calculator is saved to directly.
  String? shotSpotId;
  String? shotSpotName;
  double? shotShooterLat;
  double? shotShooterLon;

  /// New-POI pick: stand to link the dropped waypoint to.
  Poi? newPoiStand;

  /// Shot target pick.
  String? targetSpotId;
  String? targetShotId;
  Poi? targetStand;

  bool listeningToMeasure = false;

  /// A map pick is being saved; further taps and Cancel are ignored.
  bool completingPick = false;
  bool planningWalkIn = false;
  bool parkingPick = false;
  bool saving = false;
  int flowVersion = 0;
}

final _spotCardAssetStates = Expando<_SpotCardAssetState>('spotCardAssets');

extension _MapScreenSpotCardAssets on _MapScreenState {
  _SpotCardAssetState get _spotCardAssets =>
      _spotCardAssetStates[this] ??= _SpotCardAssetState();

  /// True while a card-started flow owns the map, so the card is hidden.
  bool get _spotCardHiddenForFlow =>
      _spotCardAssets.flow != null || _spotParkingPickStand != null;

  void _beginSpotCardFlow(_SpotCardFlow flow) {
    final a = _spotCardAssets;
    a.flowVersion++;
    a.completingPick = false;
    a.flow = flow;
    a.returnStandId = _activeHuntingSpotStand?.id ?? a.returnStandId;
    if (mounted) setState(() {});
  }

  /// Leaves a card flow without reopening its card, because another stand or
  /// map tool is taking over the map.
  void _abandonSpotCardFlow({bool onlyPicks = false}) {
    final a = _spotCardAssetStates[this];
    if (a == null || a.flow == null) return;
    final flow = a.flow;
    final pick =
        flow == _SpotCardFlow.newPoi || flow == _SpotCardFlow.shotTarget;
    if (onlyPicks && !pick) return;
    a.flowVersion++;
    a.flow = null;
    a.completingPick = false;
    a.returnStandId = null;
    a.editingWalkInId = null;
    a.measureSpotId = null;
    a.newPoiStand = null;
    a.targetSpotId = null;
    a.targetShotId = null;
    a.targetStand = null;
    if (!pick && _hikerTools.measure.active) _hikerTools.measure.stop();
    if (mounted) setState(() {});
  }

  /// Ends the current card flow and brings the same card back, refreshed.
  Future<void> _endSpotCardFlow() async {
    final a = _spotCardAssets;
    final standId = a.returnStandId;
    a.flow = null;
    a.parkingPick = false;
    a.returnStandId = null;
    a.editingWalkInId = null;
    a.measureSpotId = null;
    a.newPoiStand = null;
    a.targetSpotId = null;
    a.targetShotId = null;
    a.targetStand = null;
    if (!mounted) return;
    setState(() {});
    if (standId == null) return;
    if (_activeHuntingSpot != null) {
      await _refreshActiveHuntingSpot();
      return;
    }
    final stand = (await _poiService.loadAll())
        .where((p) => p.id == standId)
        .firstOrNull;
    if (!mounted || stand == null) return;
    await _openHuntingSpotOnMap(stand);
  }

  void _watchMeasureForSpotCard() {
    final a = _spotCardAssets;
    if (a.listeningToMeasure) return;
    a.listeningToMeasure = true;
    _hikerTools.measure.addListener(() {
      final flow = a.flow;
      if (flow != _SpotCardFlow.walkIn && flow != _SpotCardFlow.measure) return;
      if (_hikerTools.measure.active) return;
      unawaited(_endSpotCardFlow());
    });
  }

  Future<bool> _confirmSpotCardAction({
    required String title,
    required String message,
    required String action,
  }) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.grey[900],
        title: Text(title, style: const TextStyle(color: Colors.white)),
        content: Text(message, style: const TextStyle(color: Colors.white70)),
        actions: [
          TextButton(
            key: const ValueKey('spot-card-confirm-cancel'),
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text(
              'Cancel',
              style: TextStyle(color: Colors.white54),
            ),
          ),
          TextButton(
            key: const ValueKey('spot-card-confirm-ok'),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              action,
              style: const TextStyle(color: Colors.redAccent),
            ),
          ),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _refreshSpotCardAfterChange() async {
    if (!mounted || _activeHuntingSpot == null) return;
    await _refreshActiveHuntingSpot();
  }

  // ── Walk-in route ───────────────────────────────────────────────────

  /// Opens the walk-in planner for the open card's stand. [existing] with
  /// [redraw] false reopens the planner with that route's points; otherwise
  /// the route is planned from the parking spot (if set) to the stand.
  Future<void> _spotCardPlanWalkIn({
    GpxRoute? existing,
    bool redraw = false,
  }) async {
    final stand = _activeHuntingSpotStand;
    if (stand == null) return;
    final a = _spotCardAssets;
    if (a.planningWalkIn || a.flow != null) return;
    _closeMapMenu();
    _cancelPoiMove();
    _cancelSpotParkingPick();
    List<GpxPoint>? initial;
    String message;
    if (existing != null && !redraw && existing.points.length >= 2) {
      initial = existing.points;
      message =
          'Editing the walk-in to ${stand.displayName}. Tap or long-press points to adjust, then Save.';
    } else {
      initial = null;
      message =
          'Tap the map to place your starting point for ${stand.displayName}, or tap Auto route.';
    }
    a.returnStandId = stand.id;
    a.editingWalkInId = existing?.id;
    _watchMeasureForSpotCard();
    _beginSpotCardFlow(_SpotCardFlow.walkIn);
    _hikerTools.measure.start(
      mode: MeasureMode.plan,
      targetPoiId: stand.id,
      targetPoiName: stand.displayName,
      initialPoints: initial,
    );
    if (mounted) AppNotification.info(context, message);
  }

  /// Auto-plans a walk-in route to the active planner's target stand from
  /// either the first dropped point or the user's current location.
  Future<void> _autoPlanWalkInRoute() async {
    final m = _hikerTools.measure;
    final a = _spotCardAssets;
    if (!m.isPlanning || a.planningWalkIn) return;
    final targetId = m.targetPoiId;
    if (targetId == null) return;
    final stand = (_activeHuntingSpotStand?.id == targetId
            ? _activeHuntingSpotStand
            : null) ??
        (await _poiService.loadAll()).where((p) => p.id == targetId).firstOrNull;
    if (!mounted || stand == null) return;

    final hasFirst = m.points.isNotEmpty;
    final hasGps = _effectiveLat != null && _effectiveLon != null;
    if (!hasFirst && !hasGps) {
      if (mounted) {
        AppNotification.info(
          context,
          'Tap a starting point on the map first (no GPS location available).',
        );
      }
      return;
    }

    late final double fromLat;
    late final double fromLon;
    late final String startLabel;
    if (hasFirst && hasGps) {
      final choice = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          key: const Key('walkin-auto-origin-dialog'),
          title: const Text('Auto-plan walk-in route'),
          content: const Text(
            'Choose where to start the automatic route to this stand:',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            TextButton(
              key: const Key('walkin-auto-from-gps'),
              onPressed: () => Navigator.pop(ctx, 'gps'),
              child: const Text('Current location'),
            ),
            FilledButton(
              key: const Key('walkin-auto-from-first'),
              onPressed: () => Navigator.pop(ctx, 'first'),
              child: const Text('First point'),
            ),
          ],
        ),
      );
      if (choice == null || !mounted || !m.isPlanning) return;
      if (choice == 'first') {
        fromLat = m.points.first.lat;
        fromLon = m.points.first.lon;
        startLabel = 'your first point';
      } else {
        fromLat = _effectiveLat!;
        fromLon = _effectiveLon!;
        startLabel = 'your location';
      }
    } else if (hasFirst) {
      fromLat = m.points.first.lat;
      fromLon = m.points.first.lon;
      startLabel = 'your first point';
    } else {
      fromLat = _effectiveLat!;
      fromLon = _effectiveLon!;
      startLabel = 'your location';
    }

    a.planningWalkIn = true;
    if (mounted) setState(() {});
    final WalkInPlanResult plan;
    try {
      plan = await WalkInRoutePlanner.buildRoute(
        fromLat: fromLat,
        fromLon: fromLon,
        stand: stand,
      );
    } finally {
      a.planningWalkIn = false;
      if (mounted) setState(() {});
    }
    if (!mounted || !m.isPlanning || m.targetPoiId != stand.id) return;
    m.replacePoints(plan.points);
    AppNotification.info(
      context,
      plan.usedWalkingDirections
          ? 'Walk-in from $startLabel to ${stand.displayName} ready. Adjust points, then Save.'
          : 'Offline woods route from $startLabel to ${stand.displayName}. Tap the map to shape it, then Save.',
    );
  }

  /// Runs one card save at a time so a double tap cannot create duplicates.
  Future<void> _guardSpotCardSave(Future<void> Function() save) async {
    final a = _spotCardAssets;
    if (a.saving) return;
    a.saving = true;
    try {
      await save();
    } finally {
      a.saving = false;
    }
  }

  /// Saves the planned walk-in from a card flow. Editing or redrawing updates
  /// the existing route in place; adding creates one and attaches it.
  Future<void> _saveSpotCardWalkIn() =>
      _guardSpotCardSave(_saveSpotCardWalkInNow);

  Future<void> _saveSpotCardWalkInNow() async {
    final m = _hikerTools.measure;
    if (!m.canSave) return;
    final a = _spotCardAssets;
    final standId = a.returnStandId ?? m.targetPoiId;
    final cubit = context.read<GpxRouteCubit>();
    final editingId = a.editingWalkInId;
    final existing = editingId == null
        ? null
        : cubit.state.routes.where((r) => r.id == editingId).firstOrNull;
    final now = DateTime.now();
    if (existing != null) {
      final edited = m.toGpxRoute(
        id: existing.id,
        name: existing.name,
        now: now,
      );
      await cubit.updateGeometry(existing.copyWith(segments: edited.segments));
      if (standId != null) {
        await HuntingSpotService.instance.runSafely(() async {
          final spot = await HuntingSpotService.instance.getByStandPoiId(
            standId,
          );
          if (spot != null) {
            await HuntingSpotService.instance.setWalkInRoute(
              spot.id,
              existing.id,
            );
          }
          return null;
        });
      }
      m.stop();
      if (mounted) {
        AppNotification.success(context, 'Updated "${existing.name}".');
      }
      return;
    }
    final defaultName = m.targetPoiName != null
        ? 'Walk-in: ${m.targetPoiName}'
        : MeasureController.defaultRouteName(now);
    final name = await showRouteNameDialog(context, defaultName);
    if (name == null || !mounted) return;
    if (a.flow != _SpotCardFlow.walkIn || !m.active || !m.canSave) return;
    final route = m.toGpxRoute(id: const Uuid().v4(), name: name, now: now);
    await cubit.saveRoute(route, activate: false);
    if (standId != null) {
      await HuntingSpotService.instance.runSafely(() async {
        var spot = await HuntingSpotService.instance.getByStandPoiId(standId);
        if (spot == null) {
          final stand = (await _poiService.loadAll())
              .where((p) => p.id == standId)
              .firstOrNull;
          if (stand != null) {
            spot = await HuntingSpotService.instance.ensureSpotForStand(stand);
          }
        }
        if (spot != null) {
          await HuntingSpotService.instance.setWalkInRoute(spot.id, route.id);
        }
        return null;
      });
    }
    m.stop();
    if (mounted) AppNotification.success(context, 'Saved "${route.name}".');
  }

  Future<void> _spotCardRemoveWalkIn() async {
    final spot = _activeHuntingSpot;
    final route = _activeHuntingSpotWalkIn;
    if (spot == null || route == null) return;
    final ok = await _confirmSpotCardAction(
      title: 'Remove walk-in route?',
      message:
          'Removes "${route.name}" from this hunting spot. The route stays saved in Routes.',
      action: 'Remove',
    );
    if (!ok || !mounted) return;
    // Detach only: the route itself stays saved in Routes.
    await HuntingSpotService.instance.setWalkInRoute(spot.id, null);
    await _refreshSpotCardAfterChange();
  }

  // ── Parking ─────────────────────────────────────────────────────────

  Future<void> _spotCardSetParking() async {
    final stand = _activeHuntingSpotStand;
    if (stand == null) return;
    final a = _spotCardAssets;
    if (a.parkingPick || a.flow != null) return;
    a.parkingPick = true;
    a.returnStandId = stand.id;
    try {
      await _pickParkingForStand(stand);
    } catch (_) {
      a.parkingPick = false;
      a.returnStandId = null;
      rethrow;
    }
    if (!mounted) return;
    if (_spotParkingPickStand != null) {
      // Map pick mode: hide the card until the tap or Cancel.
      a.flow = null;
      setState(() {});
      return;
    }
    a.parkingPick = false;
    a.returnStandId = null;
    await _refreshSpotCardAfterChange();
  }

  /// Called after a parking map/waypoint pick or its Cancel finishes.
  Future<void> _spotCardParkingPickFinished() async {
    final a = _spotCardAssets;
    if (!a.parkingPick || a.returnStandId == null || a.flow != null) return;
    if (_spotParkingPickStand != null) return;
    final standId = a.returnStandId;
    a.parkingPick = false;
    a.returnStandId = null;
    if (!mounted) return;
    if (_activeHuntingSpot != null) {
      await _refreshActiveHuntingSpot();
    } else if (standId != null) {
      final stand = (await _poiService.loadAll())
          .where((p) => p.id == standId)
          .firstOrNull;
      if (mounted && stand != null) await _openHuntingSpotOnMap(stand);
    }
  }

  Future<void> _spotCardRemoveParking() async {
    final spot = _activeHuntingSpot;
    if (spot == null || spot.parkingPoiId == null) return;
    // Unlink only: the parking waypoint itself is kept.
    await HuntingSpotService.instance.setParkingPoi(spot.id, null);
    await _refreshSpotCardAfterChange();
    if (mounted) {
      AppNotification.success(context, 'Parking removed from this spot');
    }
  }

  // ── Linked waypoints ────────────────────────────────────────────────

  Future<void> _spotCardFocusPoi(Poi poi) async {
    final map = _mapboxMap;
    if (map == null) return;
    _noteStartupExplicitTarget();
    await map.flyTo(
      CameraOptions(
        center: Point(coordinates: Position(poi.longitude, poi.latitude)),
        zoom: 16.0,
        padding: MbxEdgeInsets(top: 90, left: 32, bottom: 320, right: 32),
      ),
      MapAnimationOptions(duration: 600),
    );
  }

  Future<void> _spotCardEditPoi(Poi poi) async {
    final fresh = (await _poiService.loadAll())
        .where((p) => p.id == poi.id)
        .firstOrNull;
    if (!mounted) return;
    if (fresh != null) await _editWaypoint(fresh);
    await _refreshSpotCardAfterChange();
  }

  Future<void> _spotCardUnlinkPoi(Poi poi) async {
    final spot = _activeHuntingSpot;
    if (spot == null) return;
    await HuntingSpotService.instance.unlinkPoi(spot.id, poi.id);
    await _refreshSpotCardAfterChange();
  }

  void _spotCardStartNewPoi() {
    final stand = _activeHuntingSpotStand;
    if (stand == null) return;
    _cancelPoiMove();
    _cancelSpotParkingPick();
    final a = _spotCardAssets;
    a.newPoiStand = stand;
    _beginSpotCardFlow(_SpotCardFlow.newPoi);
    AppNotification.info(
      context,
      'Tap the map to drop a new waypoint linked to ${stand.displayName}.',
    );
  }

  Future<void> _spotCardNewPoiMapTap(double lat, double lon) async {
    final a = _spotCardAssets;
    final stand = a.newPoiStand;
    if (stand == null || a.completingPick) return;
    final version = a.flowVersion;
    setState(() => a.completingPick = true);
    try {
      final poi = await _dropPoiPin('location', lat, lon);
      await _spotCardLinkNewPoi(stand, poi, openEditor: true);
    } catch (e) {
      debugPrint('[HuntingSpot] adding waypoint failed: $e');
      if (mounted) {
        AppNotification.error(context, 'Could not add the waypoint.');
      }
    } finally {
      if (version == a.flowVersion) {
        a.completingPick = false;
        await _endSpotCardFlow();
      }
    }
  }

  Future<void> _spotCardNewPoiPoiTap(Poi poi) async {
    final a = _spotCardAssets;
    final stand = a.newPoiStand;
    if (stand == null || a.completingPick) return;
    if (poi.id == stand.id) {
      AppNotification.info(context, 'That is the stand itself.');
      return;
    }
    // Same candidates as the Link waypoint sheet.
    if (StandWindService.isStand(poi)) {
      AppNotification.info(
        context,
        'Stands cannot be linked as waypoints. Choose another waypoint.',
      );
      return;
    }
    if (poi.id == _activeHuntingSpot?.parkingPoiId) {
      AppNotification.info(
        context,
        "That waypoint is already this spot's parking.",
      );
      return;
    }
    final version = a.flowVersion;
    setState(() => a.completingPick = true);
    try {
      await _spotCardLinkNewPoi(stand, poi);
    } finally {
      if (version == a.flowVersion) {
        a.completingPick = false;
        await _endSpotCardFlow();
      }
    }
  }

  Future<void> _spotCardLinkNewPoi(
    Poi stand,
    Poi poi, {
    bool openEditor = false,
  }) async {
    final svc = HuntingSpotService.instance;
    var linked = false;
    await svc.runSafely(() async {
      final spot = await svc.ensureSpotForStand(stand);
      if (spot != null) {
        final updated = await svc.linkPoi(spot.id, poi.id);
        linked = updated != null && updated.linkedPoiIds.contains(poi.id);
      }
      return null;
    });
    if (mounted) {
      if (linked) {
        AppNotification.success(
          context,
          'Linked ${poi.displayName} to ${stand.displayName}',
        );
      } else {
        AppNotification.error(
          context,
          'Could not link ${poi.displayName} to ${stand.displayName}.',
        );
      }
    }
    // A freshly dropped waypoint opens the normal editor so the hunter can
    // set its name and type before the card comes back.
    if (openEditor && mounted) {
      final fresh = (await _poiService.loadAll())
          .where((p) => p.id == poi.id)
          .firstOrNull;
      if (mounted) await _editWaypoint(fresh ?? poi);
    }
  }

  void _spotCardCancelNewPoi() {
    if (_spotCardAssets.flow != _SpotCardFlow.newPoi) return;
    if (_spotCardAssets.completingPick) return;
    unawaited(_endSpotCardFlow());
  }

  // ── Measurements ────────────────────────────────────────────────────

  void _spotCardStartMeasurement() {
    final spot = _activeHuntingSpot;
    final stand = _activeHuntingSpotStand;
    if (spot == null || stand == null) return;
    _closeMapMenu();
    final a = _spotCardAssets;
    a.returnStandId = stand.id;
    a.measureSpotId = spot.id;
    _watchMeasureForSpotCard();
    _beginSpotCardFlow(_SpotCardFlow.measure);
    _hikerTools.measure.start();
    AppNotification.info(
      context,
      'Tap the map to measure, then tap Save to store it on ${stand.displayName}.',
    );
  }

  /// Saves the current measurement straight to the card's spot (no picker).
  Future<void> _saveSpotCardMeasurement() =>
      _guardSpotCardSave(_saveSpotCardMeasurementNow);

  Future<void> _saveSpotCardMeasurementNow() async {
    final m = _hikerTools.measure;
    final spotId = _spotCardAssets.measureSpotId;
    if (!m.canSave || spotId == null) return;
    final units = context.readUnits;
    final defaultLabel = '${units.distance(m.totalMeters)} measurement';
    final label = await showSaveToSpotLabelDialog(
      context,
      title: 'Save Measurement',
      defaultLabel: defaultLabel,
    );
    if (!mounted || label == null) return;
    if (_spotCardAssets.flow != _SpotCardFlow.measure ||
        _spotCardAssets.measureSpotId != spotId ||
        !m.active ||
        !m.canSave) {
      return;
    }
    final pts = m.points;
    final elevs = m.elevations;
    final measurement = SpotMeasurement(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      label: label,
      points: [
        for (var i = 0; i < pts.length; i++)
          SpotPoint(
            lat: pts[i].lat,
            lon: pts[i].lon,
            elevationMeters: i < elevs.length ? elevs[i] : null,
          ),
      ],
      totalMeters: m.totalMeters,
      bearingDeg: m.lastBearingDegrees,
      createdAt: DateTime.now(),
    );
    final saved = await HuntingSpotService.instance.addMeasurement(
      spotId,
      measurement,
    );
    if (!mounted) return;
    m.stop();
    if (saved == null) {
      AppNotification.error(context, 'This hunting spot no longer exists.');
    } else {
      AppNotification.success(context, 'Saved "$label" to this hunting spot');
    }
  }

  Future<void> _spotCardRenameMeasurement(String id) async {
    final spot = _activeHuntingSpot;
    final m = spot?.measurements.where((x) => x.id == id).firstOrNull;
    if (spot == null || m == null) return;
    final label = await showSaveToSpotLabelDialog(
      context,
      title: 'Rename Measurement',
      defaultLabel: m.displayLabel,
    );
    if (!mounted || label == null) return;
    await HuntingSpotService.instance.addMeasurement(
      spot.id,
      SpotMeasurement(
        id: m.id,
        label: label,
        points: m.points,
        totalMeters: m.totalMeters,
        bearingDeg: m.bearingDeg,
        createdAt: m.createdAt,
      ),
    );
    await _refreshSpotCardAfterChange();
  }

  Future<void> _spotCardDeleteMeasurement(String id) async {
    final spot = _activeHuntingSpot;
    final m = spot?.measurements.where((x) => x.id == id).firstOrNull;
    if (spot == null || m == null) return;
    final ok = await _confirmSpotCardAction(
      title: 'Delete measurement?',
      message: 'Deletes "${m.displayLabel}" from this hunting spot.',
      action: 'Delete',
    );
    if (!ok) return;
    await HuntingSpotService.instance.removeMeasurement(spot.id, id);
    await _refreshSpotCardAfterChange();
  }

  Future<void> _spotCardShowPoints(List<SpotPoint> pts) async {
    final map = _mapboxMap;
    if (map == null || pts.isEmpty) return;
    _noteStartupExplicitTarget();
    final lats = pts.map((p) => p.lat);
    final lons = pts.map((p) => p.lon);
    try {
      final cam = await map.cameraForCoordinateBounds(
        CoordinateBounds(
          southwest: Point(
            coordinates: Position(lons.reduce(math.min), lats.reduce(math.min)),
          ),
          northeast: Point(
            coordinates: Position(lons.reduce(math.max), lats.reduce(math.max)),
          ),
          infiniteBounds: false,
        ),
        MbxEdgeInsets(top: 100, left: 48, bottom: 320, right: 48),
        0,
        0,
        17.0,
        null,
      );
      await map.flyTo(cam, MapAnimationOptions(duration: 600));
    } catch (_) {}
  }

  Future<void> _spotCardShowMeasurement(SpotMeasurement m) async {
    final spot = _activeHuntingSpot;
    if (spot != null && !spot.visibility.showMeasurements) {
      await _updateActiveSpotVisibility(
        spot.visibility.copyWith(showMeasurements: true),
      );
    }
    await _spotCardShowPoints(m.points);
  }

  // ── Shots / ballistics ──────────────────────────────────────────────

  Future<void> _spotCardAddShot() async {
    final spot = _activeHuntingSpot;
    final stand = _activeHuntingSpotStand;
    if (spot == null || stand == null) return;
    final a = _spotCardAssets;
    a.shotSpotId = spot.id;
    a.shotSpotName = stand.displayName;
    a.shotShooterLat = stand.latitude;
    a.shotShooterLon = stand.longitude;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => MultiBlocProvider(
          providers: [
            BlocProvider.value(value: context.read<ProfileCubit>()),
            BlocProvider.value(value: context.read<UnitsCubit>()),
            BlocProvider.value(value: context.read<SubscriptionCubit>()),
            BlocProvider.value(value: context.read<ShotgunPatternCubit>()),
          ],
          child: BallisticCalculatorScreen(
            initialLat: stand.latitude,
            initialLon: stand.longitude,
            directSaveSpotId: spot.id,
            directSaveSpotName: stand.displayName,
            directSaveShooterLat: stand.latitude,
            directSaveShooterLon: stand.longitude,
          ),
        ),
      ),
    );
    a.shotSpotId = null;
    await _refreshSpotCardAfterChange();
  }

  Future<void> _spotCardRenameShot(String id) async {
    final spot = _activeHuntingSpot;
    final b = spot?.ballisticSolutions.where((x) => x.id == id).firstOrNull;
    if (spot == null || b == null) return;
    final label = await showSaveToSpotLabelDialog(
      context,
      title: 'Rename Shot',
      defaultLabel: b.displayLabel,
    );
    if (!mounted || label == null) return;
    await HuntingSpotService.instance.addBallisticSolution(
      spot.id,
      _copyShot(b, label: label),
    );
    await _refreshSpotCardAfterChange();
  }

  Future<void> _spotCardDeleteShot(String id) async {
    final spot = _activeHuntingSpot;
    final b = spot?.ballisticSolutions.where((x) => x.id == id).firstOrNull;
    if (spot == null || b == null) return;
    final ok = await _confirmSpotCardAction(
      title: 'Delete shot?',
      message: 'Deletes "${b.displayLabel}" from this hunting spot.',
      action: 'Delete',
    );
    if (!ok) return;
    await HuntingSpotService.instance.removeBallisticSolution(spot.id, id);
    await _refreshSpotCardAfterChange();
  }

  Future<void> _spotCardShowShot(SpotBallisticSolution b) async {
    if (!b.hasMapCoordinates) return;
    final spot = _activeHuntingSpot;
    if (spot != null && !spot.visibility.showBallistics) {
      await _updateActiveSpotVisibility(
        spot.visibility.copyWith(showBallistics: true),
      );
    }
    await _spotCardShowPoints([
      SpotPoint(lat: b.shooterLat!, lon: b.shooterLon!),
      SpotPoint(lat: b.targetLat!, lon: b.targetLon!),
    ]);
  }

  void _spotCardStartShotTarget(String shotId) {
    final spot = _activeHuntingSpot;
    final stand = _activeHuntingSpotStand;
    if (spot == null || stand == null) return;
    final a = _spotCardAssets;
    a.targetSpotId = spot.id;
    a.targetShotId = shotId;
    a.targetStand = stand;
    _beginSpotCardFlow(_SpotCardFlow.shotTarget);
    AppNotification.info(
      context,
      'Tap the target on the map. The shot is drawn from ${stand.displayName}.',
    );
  }

  Future<void> _spotCardShotTargetTap(double lat, double lon) async {
    final a = _spotCardAssets;
    final spotId = a.targetSpotId;
    final shotId = a.targetShotId;
    final stand = a.targetStand;
    if (spotId == null || shotId == null || stand == null) return;
    if (a.completingPick) return;
    final version = a.flowVersion;
    setState(() => a.completingPick = true);
    try {
      final spot = await HuntingSpotService.instance.getById(spotId);
      final b = spot?.ballisticSolutions
          .where((x) => x.id == shotId)
          .firstOrNull;
      if (b != null) {
        final hasShooter = b.shooterLat != null && b.shooterLon != null;
        await HuntingSpotService.instance.addBallisticSolution(
          spotId,
          _copyShot(
            b,
            shooterLat: hasShooter ? b.shooterLat : stand.latitude,
            shooterLon: hasShooter ? b.shooterLon : stand.longitude,
            targetLat: lat,
            targetLon: lon,
          ),
        );
      }
    } catch (e) {
      debugPrint('[HuntingSpot] setting shot target failed: $e');
      if (mounted) {
        AppNotification.error(context, 'Could not save the shot target.');
      }
    } finally {
      if (version == a.flowVersion) {
        a.completingPick = false;
        await _endSpotCardFlow();
      }
    }
  }

  void _spotCardCancelShotTarget() {
    if (_spotCardAssets.flow != _SpotCardFlow.shotTarget) return;
    if (_spotCardAssets.completingPick) return;
    unawaited(_endSpotCardFlow());
  }

  SpotBallisticSolution _copyShot(
    SpotBallisticSolution b, {
    String? label,
    double? shooterLat,
    double? shooterLon,
    double? targetLat,
    double? targetLon,
  }) => SpotBallisticSolution(
    id: b.id,
    label: label ?? b.label,
    rifleName: b.rifleName,
    profileId: b.profileId,
    rangeYards: b.rangeYards,
    shotAngleDeg: b.shotAngleDeg,
    dropInches: b.dropInches,
    dropMoa: b.dropMoa,
    dropClicks: b.dropClicks,
    windDriftInches: b.windDriftInches,
    windDriftMoa: b.windDriftMoa,
    windDriftClicks: b.windDriftClicks,
    headwindMph: b.headwindMph,
    crosswindMph: b.crosswindMph,
    velocityAtTargetFps: b.velocityAtTargetFps,
    energyAtTargetFtLbs: b.energyAtTargetFtLbs,
    timeOfFlightSec: b.timeOfFlightSec,
    shooterLat: shooterLat ?? b.shooterLat,
    shooterLon: shooterLon ?? b.shooterLon,
    targetLat: targetLat ?? b.targetLat,
    targetLon: targetLon ?? b.targetLon,
    createdAt: b.createdAt,
  );

  // ── Banners ─────────────────────────────────────────────────────────

  Widget _spotCardFlowBanner(BuildContext context) {
    final a = _spotCardAssets;
    final flow = a.flow;
    if (flow != _SpotCardFlow.newPoi && flow != _SpotCardFlow.shotTarget) {
      return const SizedBox.shrink();
    }
    final newPoi = flow == _SpotCardFlow.newPoi;
    final name = (newPoi ? a.newPoiStand : a.targetStand)?.displayName ?? '';
    return Positioned(
      top: MediaQuery.of(context).padding.top + 82 + _gpsHudBand,
      left: 16,
      right: 16,
      child: Center(
        child: Material(
          color: const Color(0xF0181A1F),
          borderRadius: BorderRadius.circular(24),
          elevation: 6,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 4, 8, 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  newPoi ? Icons.add_location_alt_outlined : Icons.gps_fixed,
                  color: Colors.orangeAccent,
                  size: 18,
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    newPoi
                        ? 'Tap map to add a waypoint to $name'
                        : 'Tap the target for this shot from $name',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                TextButton(
                  key: const ValueKey('spot-card-flow-cancel'),
                  onPressed: a.completingPick
                      ? null
                      : newPoi
                      ? _spotCardCancelNewPoi
                      : _spotCardCancelShotTarget,
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.orangeAccent,
                    minimumSize: const Size(44, 44),
                  ),
                  child: const Text('Cancel'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
