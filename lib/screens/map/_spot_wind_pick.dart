part of 'map_screen.dart';

// ignore_for_file: invalid_use_of_protected_member, library_private_types_in_public_api

/// On-map good-wind selector and parking-spot picker for hunting stands.
extension _MapScreenSpotWindPick on _MapScreenState {
  /// Starts the on-map 8-sector good-wind picker centered over [stand].
  Future<void> _startGoodWindMapPicker(Poi stand) async {
    await _startGoodWindMapPickerInternal(
      lat: stand.latitude,
      lon: stand.longitude,
      standName: stand.displayName,
      initialGoodWinds: stand.goodWinds,
      onComplete: (picked) async {
        if (picked == null) return;
        // Re-read the stand so edits made while the picker was open (a move,
        // a rename from another sheet) are not overwritten by this snapshot.
        final latest =
            (await _poiService.loadAll())
                .where((p) => p.id == stand.id)
                .firstOrNull ??
            stand;
        final updated = latest.copyWith(goodWinds: picked);
        await _poiService.update(updated);
        await HuntingSpotService.instance.runSafely(
          () => HuntingSpotService.instance.ensureSpotForStand(updated),
        );
        await _redrawPoiPins();
        if (_standWindOverlayActive) {
          unawaited(_refreshStandWindCones());
        }
        if (_activeHuntingSpot != null) {
          await _refreshActiveHuntingSpot();
        }
        if (!mounted) return;
        AppNotification.success(
          context,
          picked.isEmpty
              ? 'Cleared good winds for ${updated.displayName}'
              : 'Good winds for ${updated.displayName}: ${picked.join(', ')}',
        );
      },
    );
  }

  Future<void> _startGoodWindMapPickerInternal({
    required double lat,
    required double lon,
    required String standName,
    required List<String> initialGoodWinds,
    required Future<void> Function(List<String>? picked) onComplete,
  }) async {
    _closeMapMenu();
    _cancelPoiMove();
    _cancelSpotParkingPick();
    if (_hikerTools.measure.active) _stopMeasureMode();
    if (_originCubit.state.isPicking) _cancelPick();

    setState(() {
      _spotWindPickActive = true;
      _spotWindPickLat = lat;
      _spotWindPickLon = lon;
      _spotWindPickName = standName;
      _spotWindPickSelected = StandWindService.normalizeGoodWinds(
        initialGoodWinds,
      );
      _spotWindPickComplete = onComplete;
      _spotWindPickScreenCenter = null;
      _spotWindPickBearingDeg = 0;
    });

    final map = _mapboxMap;
    if (map != null) {
      _noteStartupExplicitTarget();
      final targetZoom = _mapZoom < 15.5 ? 15.5 : _mapZoom;
      await map.flyTo(
        CameraOptions(
          center: Point(coordinates: Position(lon, lat)),
          zoom: targetZoom,
          bearing: 0,
          pitch: 0,
          padding: MbxEdgeInsets(top: 0, left: 0, bottom: 0, right: 0),
        ),
        MapAnimationOptions(duration: 450),
      );
      await _syncSpotWindPickScreenCenter();
    }
  }

  /// Projects the stand's geographic coordinate to screen pixels so the
  /// translucent compass ring stays locked onto the stand marker.
  Future<void> _syncSpotWindPickScreenCenter() async {
    if (!_spotWindPickActive || !mounted) return;
    final map = _mapboxMap;
    final lat = _spotWindPickLat;
    final lon = _spotWindPickLon;
    if (map == null || lat == null || lon == null) return;
    // Camera-change events can overlap; only the newest projection wins.
    final gen = ++_spotWindPickSyncGen;
    try {
      final px = await map.pixelForCoordinate(
        Point(coordinates: Position(lon, lat)),
      );
      final cam = await map.getCameraState();
      if (!mounted || !_spotWindPickActive || gen != _spotWindPickSyncGen) {
        return;
      }
      setState(() {
        _spotWindPickScreenCenter = Offset(px.x.toDouble(), px.y.toDouble());
        _spotWindPickBearingDeg = cam.bearing;
      });
    } catch (_) {}
  }

  Future<void> _finishGoodWindMapPicker({required bool save}) async {
    // Ignore a second Done/Cancel tap while the first is still closing.
    if (!_spotWindPickActive) return;
    final cb = _spotWindPickComplete;
    final picked = List<String>.from(_spotWindPickSelected);
    setState(() {
      _spotWindPickActive = false;
      _spotWindPickLat = null;
      _spotWindPickLon = null;
      _spotWindPickName = '';
      _spotWindPickSelected = const [];
      _spotWindPickComplete = null;
      _spotWindPickScreenCenter = null;
    });
    if (cb != null) {
      await cb(save ? picked : null);
    }
  }

  Widget _spotWindPickOverlay(BuildContext context) {
    if (!_spotWindPickActive) return const SizedBox.shrink();
    return Positioned.fill(
      child: MapGoodWindOverlay(
        standName: _spotWindPickName,
        standCenter: _spotWindPickScreenCenter,
        mapBearingDeg: _spotWindPickBearingDeg,
        selected: _spotWindPickSelected,
        currentWindDirectionDeg:
            (_spotWindPickLat != null && _spotWindPickLon != null)
            ? _editorWindDirectionDeg(_spotWindPickLat!, _spotWindPickLon!)
            : null,
        onChanged: (next) => setState(() => _spotWindPickSelected = next),
        topBannerOffset: MediaQuery.of(context).padding.top + 68 + _gpsHudBand,
        bottomOffset: _floatingCardBottom(context),
        onCancel: () => unawaited(_finishGoodWindMapPicker(save: false)),
        onDone: () => unawaited(_finishGoodWindMapPicker(save: true)),
      ),
    );
  }

  // ── Parking spot picker for a stand ──────────────────────────────────

  Future<void> _pickParkingForStand(Poi stand) async {
    final spot = await HuntingSpotService.instance.ensureSpotForStand(stand);
    if (!mounted || spot == null) return;
    final allPois = await _poiService.loadAll();
    if (!mounted) return;
    final candidates = allPois.where((p) => p.id != stand.id).toList()
      ..sort((a, b) {
        final aPark = a.typeId == 'parking' ? 0 : 1;
        final bPark = b.typeId == 'parking' ? 0 : 1;
        if (aPark != bPark) return aPark.compareTo(bPark);
        return a.displayName.toLowerCase().compareTo(
          b.displayName.toLowerCase(),
        );
      });

    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.grey[900],
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(ctx).size.height * 0.65,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Text(
                  'Parking spot · ${stand.displayName}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              ListTile(
                key: const ValueKey('parking-pick-on-map'),
                leading: const Icon(
                  Icons.add_location_alt_outlined,
                  color: Colors.orangeAccent,
                ),
                title: const Text(
                  'Tap map to drop new parking spot',
                  style: TextStyle(color: Colors.white),
                ),
                subtitle: const Text(
                  'Creates a Parking waypoint and links it to this stand',
                  style: TextStyle(color: Colors.white60, fontSize: 12),
                ),
                onTap: () => Navigator.pop(ctx, '__map__'),
              ),
              if (spot.parkingPoiId != null)
                ListTile(
                  key: const ValueKey('parking-clear'),
                  leading: const Icon(
                    Icons.link_off,
                    color: Colors.redAccent,
                  ),
                  title: const Text(
                    'Clear parking spot',
                    style: TextStyle(color: Colors.redAccent),
                  ),
                  onTap: () => Navigator.pop(ctx, '__clear__'),
                ),
              if (candidates.isNotEmpty) ...[
                const Divider(color: Colors.white12, height: 1),
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 10, 16, 4),
                  child: Text(
                    'OR CHOOSE EXISTING WAYPOINT',
                    style: TextStyle(
                      color: Colors.white54,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.8,
                    ),
                  ),
                ),
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: candidates.length,
                    itemBuilder: (_, i) {
                      final p = candidates[i];
                      final isCurrent = p.id == spot.parkingPoiId;
                      return ListTile(
                        leading: Icon(
                          p.typeId == 'parking'
                              ? Icons.local_parking
                              : Icons.place_outlined,
                          color: isCurrent
                              ? Colors.greenAccent
                              : Colors.white70,
                        ),
                        title: Text(
                          p.displayName,
                          style: const TextStyle(color: Colors.white),
                        ),
                        subtitle: Text(
                          p.waypointType.label,
                          style: const TextStyle(
                            color: Colors.white54,
                            fontSize: 12,
                          ),
                        ),
                        trailing: isCurrent
                            ? const Icon(
                                Icons.check_circle,
                                color: Colors.greenAccent,
                              )
                            : null,
                        onTap: () => Navigator.pop(ctx, p.id),
                      );
                    },
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );

    if (!mounted || choice == null) return;
    if (choice == '__map__') {
      _closeMapMenu();
      _cancelPoiMove();
      setState(() => _spotParkingPickStand = stand);
      AppNotification.info(
        context,
        'Tap the map to place the parking spot for ${stand.displayName}.',
      );
      return;
    }
    if (choice == '__clear__') {
      await HuntingSpotService.instance.setParkingPoi(spot.id, null);
      if (!mounted) return;
      AppNotification.success(context, 'Cleared parking spot');
      return;
    }
    await HuntingSpotService.instance.setParkingPoi(spot.id, choice);
    final chosen = candidates.where((p) => p.id == choice).firstOrNull;
    if (!mounted) return;
    AppNotification.success(
      context,
      'Linked parking spot: ${chosen?.displayName ?? 'Saved'}',
    );
  }

  Future<void> _handleSpotParkingMapTap(double lat, double lon) async {
    final stand = _spotParkingPickStand;
    if (stand == null) return;
    setState(() => _spotParkingPickStand = null);
    final parkingPoi = await _dropPoiPin(
      'parking',
      lat,
      lon,
      name: '${stand.displayName} Parking',
    );
    await _linkParkingToStand(stand, parkingPoi);
    await _spotCardParkingPickFinished();
  }

  /// Links [parking] as the parking spot of [stand]'s hunting spot.
  Future<void> _linkParkingToStand(Poi stand, Poi parking) async {
    await HuntingSpotService.instance.runSafely(() async {
      final spot = await HuntingSpotService.instance.ensureSpotForStand(stand);
      if (spot != null) {
        await HuntingSpotService.instance.setParkingPoi(spot.id, parking.id);
      }
      return null;
    });
    if (!mounted) return;
    AppNotification.success(
      context,
      'Saved parking spot ${parking.displayName} for ${stand.displayName}',
    );
  }

  /// While picking a parking spot, tapping an existing waypoint links that
  /// waypoint instead of dropping a new parking pin on top of it.
  Future<void> _handleSpotParkingPoiTap(Poi poi) async {
    final stand = _spotParkingPickStand;
    if (stand == null) return;
    if (poi.id == stand.id) {
      AppNotification.info(
        context,
        'That is the stand itself. Tap where you park for ${stand.displayName}.',
      );
      return;
    }
    setState(() => _spotParkingPickStand = null);
    await _linkParkingToStand(stand, poi);
    await _spotCardParkingPickFinished();
  }

  void _cancelSpotParkingPick() {
    if (_spotParkingPickStand != null) {
      setState(() => _spotParkingPickStand = null);
    }
    unawaited(_spotCardParkingPickFinished());
  }

  Widget _spotParkingPickBanner(BuildContext context) {
    final stand = _spotParkingPickStand;
    if (stand == null) return const SizedBox.shrink();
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
            padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.local_parking,
                  color: Colors.orangeAccent,
                  size: 18,
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    'Tap map to set parking for ${stand.displayName}',
                    maxLines: 1,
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
                  key: const ValueKey('parking-pick-cancel'),
                  onPressed: _cancelSpotParkingPick,
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.orangeAccent,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(0, 30),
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
