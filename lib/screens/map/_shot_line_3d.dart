part of 'map_screen.dart';

// ignore_for_file: invalid_use_of_protected_member, library_private_types_in_public_api

/// A shot line drawn on the map (rifle, shotgun, restored, calculator pick).
class _ShotLine3dEntry {
  _ShotLine3dEntry({
    required this.line,
    required this.sLat,
    required this.sLon,
    required this.tLat,
    required this.tLon,
    required this.color,
    required this.width,
  }) : shooter = ShotLineGround(sLat, sLon),
       target = ShotLineGround(tLat, tLon);

  final PolylineAnnotation line;
  final double sLat;
  final double sLon;
  final double tLat;
  final double tLon;
  final String color;
  final double width;

  final ShotLineGround shooter;
  final ShotLineGround target;

  double? get shooterGroundM => shooter.meters;
  double? get targetGroundM => target.meters;
  bool get shooterFromFallback => shooter.fromFallback;
  bool get targetFromFallback => target.fromFallback;
  bool get needsTerrain => shooter.needsMap || target.needsMap;

  /// The flat annotation is currently hidden (replaced by the 3D line).
  bool hidden = false;

  bool get hasElevation => shooterGroundM != null && targetGroundM != null;
}

/// Draws ballistics / shot lines in the air when 3D terrain is on.
///
/// In 2D nothing changes: the flat polyline annotations stay as they are.
/// In 3D each shot line whose endpoint elevations are known is redrawn as a
/// Mapbox elevated line (sea-level referenced, scaled with the terrain
/// exaggeration) running straight from the shooter's eye to the target on
/// the ground, and its flat annotation is hidden so the draped line does not
/// show underneath.
extension _MapScreenShotLine3d on _MapScreenState {
  static const _shotLine3dRed = '#f44336';
  static const _shotLine3dOrange = '#ffab40';
  static const _shotLine3dSpot = '#ff7043';

  /// Records a shot line annotation so it can be lifted into the air in 3D.
  void _track3dShotLine(
    PolylineAnnotation? line, {
    required double sLat,
    required double sLon,
    required double tLat,
    required double tLon,
    required String color,
    required double width,
  }) {
    if (line == null || !mounted) return;
    _shotLines3d[line.id] = _ShotLine3dEntry(
      line: line,
      sLat: sLat,
      sLon: sLon,
      tLat: tLat,
      tLon: tLon,
      color: color,
      width: width,
    );
    if (_is3DEnabled) unawaited(_syncShotLines3d());
  }

  void _untrack3dShotLine(String? lineId) {
    if (lineId == null) return;
    if (_shotLines3d.remove(lineId) != null && _is3DEnabled) {
      unawaited(_syncShotLines3d());
    }
  }

  void _untrackAll3dShotLines() {
    _shotLinesClearGen++;
    // The calculator pick line is not part of the cleared shot lines.
    final keep = _calcPickLine?.id;
    _shotLines3d.removeWhere((id, _) => id != keep);
    if (_is3DEnabled) unawaited(_syncShotLines3d());
  }

  void _disposeShotLines3d() {
    _shotLines3dResync = false;
    _shotLines3d.clear();
    _spotShotGround3d.clear();
  }

  /// True ground elevation from the rendered Mapbox terrain, or null.
  Future<double?> _shotLine3dMapGroundM(double lat, double lon) async {
    final map = _mapboxMap;
    if (map == null || !mounted || !_is3DEnabled) return null;
    try {
      final exaggeration = _elevationExaggeration;
      if (!exaggeration.isFinite || exaggeration <= 0) return null;
      // A style reload can briefly leave the map without its terrain source.
      if (!await map.style.styleSourceExists(_MapScreenTerrain._demSourceId)) {
        return null;
      }
      final e = await map.getElevation(
        Point(coordinates: Position(lon, lat)),
      );
      if (!mounted ||
          !identical(map, _mapboxMap) ||
          !_is3DEnabled ||
          exaggeration != _elevationExaggeration) {
        return null;
      }
      return ShotLine3d.trueGroundFromMapQuery(e, exaggeration);
    } catch (_) {
      return null;
    }
  }

  Future<double?> _shotLine3dServiceGroundM(double lat, double lon) async {
    try {
      return await ElevationService().getElevationMetersOrNull(lat, lon);
    } catch (_) {
      return null;
    }
  }

  Future<void> _fill3dGround(ShotLineGround a, ShotLineGround b) async {
    await Future.wait([
      a.fill(map: _shotLine3dMapGroundM, service: _shotLine3dServiceGroundM),
      b.fill(map: _shotLine3dMapGroundM, service: _shotLine3dServiceGroundM),
    ]);
  }

  /// Brings the shot lines in line with the current 2D / 3D state.
  ///
  /// Safe to call often (3D toggle, new or removed shot, style reload,
  /// camera idle): overlapping calls are coalesced into one more pass.
  Future<void> _syncShotLines3d() async {
    if (!mounted) return;
    if (_shotLines3dSyncing) {
      _shotLines3dResync = true;
      return;
    }
    _shotLines3dSyncing = true;
    try {
      do {
        _shotLines3dResync = false;
        await _applyShotLines3d();
      } while (mounted && _shotLines3dResync);
    } catch (e) {
      debugPrint('[ShotLine3D] sync failed: $e');
    } finally {
      _shotLines3dSyncing = false;
    }
  }

  Future<bool> _removeElevatedShotLines(StyleManager style) =>
      ShotLine3d.removeElevatedLayers(
        layerExists: style.styleLayerExists,
        removeLayer: style.removeStyleLayer,
        sourceExists: style.styleSourceExists,
        removeSource: style.removeStyleSource,
      );

  Future<void> _setFlatShotLine(_ShotLine3dEntry e, bool hide) async {
    if (!mounted || e.hidden == hide) return;
    final manager = _lineManager;
    if (manager == null) {
      _shotLines3dRetry = true;
      return;
    }
    try {
      e.line.lineOpacity = hide ? 0.0 : 1.0;
      await manager.update(e.line);
      e.hidden = hide;
    } catch (err) {
      // Keep the previous state so the next sync retries the change.
      _shotLines3dRetry = true;
      debugPrint('[ShotLine3D] flat line update failed: $err');
    }
  }

  Future<void> _showFlatShotLines(StyleManager style) async {
    for (final e in _shotLines3d.values.toList()) {
      if (!mounted) return;
      await _setFlatShotLine(e, false);
    }
    if (!mounted) return;
    await _setSpotBallisticOpacity(style, 1.0);
    if (!mounted) return;
    if (!await _removeElevatedShotLines(style)) {
      _shotLines3dRetry = true;
    }
  }

  Future<void> _applyShotLines3d() async {
    final map = _mapboxMap;
    if (map == null || !mounted) return;
    final style = map.style;
    _shotLines3dRetry = false;

    if (!_is3DEnabled) {
      // Back to 2D: show the flat lines again and drop the elevated layer.
      _spotShotGround3d.clear();
      await _showFlatShotLines(style);
      return;
    }

    final features = <ShotLine3dFeature>[];
    final liftedEntries = Set<_ShotLine3dEntry>.identity();
    for (final e in _shotLines3d.values.toList()) {
      await _fill3dGround(e.shooter, e.target);
      if (!mounted) return;
      if (!_is3DEnabled) {
        await _showFlatShotLines(style);
        return;
      }
      // Removed while its elevation was being looked up.
      if (!identical(_shotLines3d[e.line.id], e)) continue;
      final lifted = ShotLine3d.liftIn3d(
        is3D: _is3DEnabled,
        shooterGroundM: e.shooterGroundM,
        targetGroundM: e.targetGroundM,
      );
      if (lifted) {
        liftedEntries.add(e);
        features.add(
          ShotLine3dFeature(
            sLat: e.sLat,
            sLon: e.sLon,
            tLat: e.tLat,
            tLon: e.tLon,
            elevations: ShotLine3d.lineOfSightElevations(
              shooterGroundM: e.shooterGroundM!,
              targetGroundM: e.targetGroundM!,
            ),
            color: e.color,
            width: e.width + 2.0,
          ),
        );
      }
    }

    // Saved ballistic lines of the open hunting spot (style layer).
    final spot = _activeHuntingSpot;
    final spotFeatures = <ShotLine3dFeature>[];
    var allSpotLifted = true;
    if (spot != null && spot.visibility.showBallistics) {
      final active = <String>{};
      for (final b in spot.ballisticSolutions) {
        if (!b.hasMapCoordinates) continue;
        final key = _spotShotKey(b.shooterLat!, b.shooterLon!, b.targetLat!, b.targetLon!);
        active.add(key);
        final g = _spotShotGround3d.putIfAbsent(
          key,
          () => (
            ShotLineGround(b.shooterLat!, b.shooterLon!),
            ShotLineGround(b.targetLat!, b.targetLon!),
          ),
        );
        await _fill3dGround(g.$1, g.$2);
        if (!mounted) return;
        if (!_is3DEnabled) {
          await _showFlatShotLines(style);
          return;
        }
        final s = g.$1.meters;
        final t = g.$2.meters;
        if (!ShotLine3d.liftIn3d(
          is3D: true,
          shooterGroundM: s,
          targetGroundM: t,
        )) {
          allSpotLifted = false;
          continue;
        }
        spotFeatures.add(
          ShotLine3dFeature(
            sLat: b.shooterLat!,
            sLon: b.shooterLon!,
            tLat: b.targetLat!,
            tLon: b.targetLon!,
            elevations: ShotLine3d.lineOfSightElevations(
              shooterGroundM: s!,
              targetGroundM: t!,
            ),
            color: _shotLine3dSpot,
            width: 5.0,
          ),
        );
      }
      _spotShotGround3d.removeWhere((key, _) => !active.contains(key));
    } else {
      _spotShotGround3d.clear();
    }
    if (!mounted) return;
    if (!_is3DEnabled) {
      await _showFlatShotLines(style);
      return;
    }

    // The spot's flat lines share one layer opacity. Lift them only when all
    // of them have elevations; otherwise keep every flat spot line visible.
    final spotLifted =
        identical(spot, _activeHuntingSpot) &&
        allSpotLifted &&
        spotFeatures.isNotEmpty;
    if (spotLifted) features.addAll(spotFeatures);
    if (!identical(spot, _activeHuntingSpot)) _shotLines3dResync = true;

    var drawn = false;
    if (features.isEmpty) {
      if (!await _removeElevatedShotLines(style)) {
        _shotLines3dRetry = true;
      }
    } else {
      final data = ShotLine3d.featureCollection(features);
      try {
        if (await style.styleSourceExists(ShotLine3d.sourceId)) {
          await style.setStyleSourceProperty(
            ShotLine3d.sourceId,
            'data',
            data,
          );
        } else {
          await style.addSource(
            GeoJsonSource(
              id: ShotLine3d.sourceId,
              data: data,
              lineMetrics: true,
            ),
          );
        }
        if (!await style.styleLayerExists(ShotLine3d.layerId)) {
          await style.addLayer(
            LineLayer(
              id: ShotLine3d.layerId,
              sourceId: ShotLine3d.sourceId,
              lineZOffsetExpression: ShotLine3d.zOffsetExpression,
              lineElevationReference: LineElevationReference.SEA,
              lineElevationGroundScale: 1.0,
              lineColorExpression: ['get', 'color'],
              lineWidthExpression: ['get', 'width'],
              lineEmissiveStrength: 1.0,
              lineCap: LineCap.ROUND,
              lineJoin: LineJoin.ROUND,
            ),
          );
        }
        drawn = true;
      } catch (e) {
        debugPrint('[ShotLine3D] elevated layer failed: $e');
      }
      if (mounted && !drawn) {
        // The style may be reloading. Show the flat lines and retry later.
        _shotLines3dRetry = true;
        await _removeElevatedShotLines(style);
      }
    }
    if (!mounted) return;
    if (!_is3DEnabled) {
      await _showFlatShotLines(style);
      return;
    }

    // Hide a flat line only once its 3D replacement exists; show it again if
    // the elevation is unknown or the elevated layer could not be drawn.
    for (final e in _shotLines3d.values.toList()) {
      if (!mounted) return;
      await _setFlatShotLine(e, drawn && liftedEntries.contains(e));
    }
    if (!mounted) return;
    await _setSpotBallisticOpacity(style, drawn && spotLifted ? 0.0 : 1.0);
  }

  Future<void> _setSpotBallisticOpacity(StyleManager style, double v) async {
    try {
      if (await style.styleLayerExists(
        _MapScreenHuntingSpotMap._spotBallisticLayer,
      )) {
        await style.setStyleLayerProperty(
          _MapScreenHuntingSpotMap._spotBallisticLayer,
          'line-opacity',
          v,
        );
      }
    } catch (_) {}
  }

  /// Camera settled: retry shot lines whose terrain elevation was not
  /// available yet (terrain elevation is only known for the visible area),
  /// or whose elevated layer could not be written.
  void _onShotLine3dMapIdle() {
    if (!mounted || _shotLines3dSyncing) return;
    if (!_is3DEnabled) {
      if (_shotLines3dRetry) unawaited(_syncShotLines3d());
      return;
    }
    var missing =
        _shotLines3dRetry || _shotLines3d.values.any((e) => e.needsTerrain);
    final spot = _activeHuntingSpot;
    if (!missing && spot != null && spot.visibility.showBallistics) {
      for (final b in spot.ballisticSolutions) {
        if (!b.hasMapCoordinates) continue;
        final g = _spotShotGround3d[
          _spotShotKey(b.shooterLat!, b.shooterLon!, b.targetLat!, b.targetLon!)
        ];
        if (g == null || g.$1.needsMap || g.$2.needsMap) {
          missing = true;
          break;
        }
      }
    }
    if (missing) unawaited(_syncShotLines3d());
  }

  String _spotShotKey(double sLat, double sLon, double tLat, double tLon) =>
      '$sLat,$sLon>$tLat,$tLon';
}
