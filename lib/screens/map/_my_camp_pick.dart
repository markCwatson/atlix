part of 'map_screen.dart';

// ignore_for_file: invalid_use_of_protected_member, library_private_types_in_public_api

/// "Pick the camp spot on the map" for My Camps, and the long-press
/// "Save as My Camp" shortcut.
///
/// Pick mode marks the map centre with a crosshair and shows a banner with
/// Use This Spot / Cancel (the centre-crosshair variant of the app's other
/// pick modes, which use tap-to-place preview pins). The My Camp editor then
/// opens with the chosen spot; nothing is stored until Save Camp.
extension _MapScreenMyCampPick on _MapScreenState {
  MyCampPickController get _myCampPick => MyCampPickController.instance;

  /// Called from initState.
  void _attachMyCampPick() {
    void listener() {
      if (!mounted) return;
      final req = _myCampPick.request;
      if (req != null && !_myCampPickShown) {
        _myCampPickShown = true;
        _cancelOtherPickModes();
        if (_poiMove.active) _cancelPoiMove();
        if (_aiPlacement.active) _cancelAiPlacement();
        _myCampPickLat = req.startLat;
        _myCampPickLon = req.startLon;
        _mapboxMap?.flyTo(
          CameraOptions(
            center: Point(coordinates: Position(req.startLon, req.startLat)),
          ),
          MapAnimationOptions(duration: 350),
        );
      } else if (req == null) {
        _myCampPickShown = false;
      }
      setState(() {});
    }

    _myCampPickListener = listener;
    _myCampPick.addListener(listener);
    // A request started before this map existed is stale.
    if (_myCampPick.active) _myCampPick.finish();
  }

  /// Called from dispose.
  void _disposeMyCampPick() {
    final listener = _myCampPickListener;
    if (listener != null) _myCampPick.removeListener(listener);
    _myCampPickListener = null;
    if (_myCampPick.active) _myCampPick.finish();
  }

  /// Keeps the banner's live coordinates on the map centre.
  void _onMyCampPickCameraChanged(CameraChangedEventData e) {
    if (!_myCampPick.active) return;
    final c = e.cameraState.center.coordinates;
    final lat = c.lat.toDouble();
    final lon = c.lng.toDouble();
    if (lat == _myCampPickLat && lon == _myCampPickLon) return;
    setState(() {
      _myCampPickLat = lat;
      _myCampPickLon = lon;
    });
  }

  /// Centre crosshair and banner, under the profile chip.
  List<Widget> _myCampPickOverlay(BuildContext context) {
    final req = _myCampPick.request;
    if (req == null) return const [];
    return [
      const Positioned.fill(child: MyCampPickCrosshair()),
      Positioned(
        top: MediaQuery.of(context).padding.top + 82 + _gpsHudBand,
        left: 12,
        right: 12,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: MyCampPickBanner(
              moving: !req.isNewCamp,
              lat: _myCampPickLat,
              lon: _myCampPickLon,
              onUseSpot: _useMyCampPickSpot,
              onCancel: _cancelMyCampPick,
            ),
          ),
        ),
      ),
    ];
  }

  /// Use This Spot: the camp goes at the map centre.
  Future<void> _useMyCampPickSpot() async {
    final req = _myCampPick.request;
    if (req == null) return;
    double? lat;
    double? lon;
    try {
      final cam = await _mapboxMap?.getCameraState();
      lat = cam?.center.coordinates.lat.toDouble();
      lon = cam?.center.coordinates.lng.toDouble();
    } catch (_) {}
    lat ??= _myCampPickLat ?? req.startLat;
    lon ??= _myCampPickLon ?? req.startLon;
    if (!mounted) return;
    final taken = _myCampPick.finish();
    if (taken == null) return;
    final draft =
        taken.draft?.movedTo(lat, lon) ??
        MyCampDraft.fresh(id: newMyCampId(), lat: lat, lon: lon);
    await _openMyCampEditorOnMap(draft, returnToList: taken.returnToList);
  }

  /// Cancel: back to the editor being moved, or to the My Camps list.
  Future<void> _cancelMyCampPick() async {
    final req = _myCampPick.finish();
    if (req == null || !mounted) return;
    final draft = req.draft;
    if (draft != null) {
      // Keep the previous location and anything typed in the editor.
      await _openMyCampEditorOnMap(draft, returnToList: req.returnToList);
    } else if (req.returnToList) {
      await _openMyCamps();
    }
  }

  /// Opens the My Camp editor over the map, saves the result, and handles
  /// "Change location" by going back into pick mode with the draft kept.
  Future<void> _openMyCampEditorOnMap(
    MyCampDraft draft, {
    required bool returnToList,
  }) async {
    final result = await showMyCampEditor(context, draft);
    if (!mounted) return;
    if (result == null) {
      if (returnToList) await _openMyCamps();
      return;
    }
    if (result.changeLocation) {
      final d = result.draft;
      _myCampPick.begin(
        MyCampPickRequest(
          draft: d,
          startLat: d.lat,
          startLon: d.lon,
          returnToList: returnToList,
        ),
      );
      return;
    }
    final camp = result.camp;
    if (camp == null) return;
    await CampingStorageService.instance.saveMyCamp(camp);
    if (!mounted) return;
    // Show the new / moved pin on the map at its spot.
    await _focusOnCampsite(camp);
    if (!mounted) return;
    AppNotification.success(
      context,
      draft.isNew ? 'Saved "${camp.name}" to My Camps' : 'Updated "${camp.name}"',
    );
  }

  /// Long-press while the Campsites layer is on: offer the usual long-press
  /// action plus "Save as My Camp" at the pressed point.
  Future<void> _showCampingLongPressActions(double lat, double lon) async {
    final hiking = !_activityProfile.showBallistics;
    final isPro = context.read<SubscriptionCubit>().isPro;
    final action = await CampLongPressSheet.show(
      context,
      existingLabel: hiking ? 'Add waypoint' : 'Ballistics to this point',
      existingIcon: hiking ? Icons.add_location_alt : Icons.gps_fixed,
      isPro: isPro,
      lat: lat,
      lon: lon,
    );
    if (action == null || !mounted) return;
    switch (action) {
      case CampLongPressAction.existing:
        if (hiking) {
          await _showPoiTypePicker(lat, lon);
        } else {
          await _runShot(lat, lon);
        }
      case CampLongPressAction.saveMyCamp:
        if (!isPro) {
          _showUpgradeSheet(context);
          return;
        }
        await _openMyCampEditorOnMap(
          MyCampDraft.fresh(id: newMyCampId(), lat: lat, lon: lon),
          returnToList: false,
        );
    }
  }
}
