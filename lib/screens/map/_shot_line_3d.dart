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
  });

  final PolylineAnnotation line;
  final double sLat;
  final double sLon;
  final double tLat;
  final double tLon;
  final String color;
  final double width;

  double? shooterGroundM;
  double? targetGroundM;
  bool shooterFromFallback = false;
  bool targetFromFallback = false;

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
    if (line == null) return;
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

  /// True ground elevation from the rendered Mapbox terrain, or null.
  Future<double?> _shotLine3dMapGroundM(double lat, double lon) async {
    final map = _mapboxMap;
    if (map == null) return null;
    try {
      final exaggeration = _elevationExaggeration;
      final e = await map.getElevation(
        Point(coordinates: Position(lon, lat)),
      );
      if (exaggeration != _elevationExaggeration) return null;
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

  /// Ground elevation in metres: the rendered Mapbox terrain when it is
  /// available at that point, otherwise the elevation service.
  Future<double?> _shotLine3dGroundM(double lat, double lon) async =>
      await _shotLine3dMapGroundM(lat, lon) ??
      await _shotLine3dServiceGroundM(lat, lon);

  Future<void> _fill3dShotLineElevations(_ShotLine3dEntry e) async {
    Future<void> fill(bool shooter) async {
      final lat = shooter ? e.sLat : e.tLat;
      final lon = shooter ? e.sLon : e.tLon;
      final current = shooter ? e.shooterGroundM : e.targetGroundM;
      final fallback =
          shooter ? e.shooterFromFallback : e.targetFromFallback;
      if (current != null && !fallback) return;
      final fromMap = await _shotLine3dMapGroundM(lat, lon);
      var value = current;
      var isFallback = fallback;
      if (fromMap != null) {
        value = fromMap;
        isFallback = false;
      } else if (current == null) {
        value = await _shotLine3dServiceGroundM(lat, lon);
        isFallback = value != null;
      }
      if (shooter) {
        e.shooterGroundM = value;
        e.shooterFromFallback = isFallback;
      } else {
        e.targetGroundM = value;
        e.targetFromFallback = isFallback;
      }
    }

    await Future.wait([fill(true), fill(false)]);
  }

  /// Brings the shot lines in line with the current 2D / 3D state.
  ///
  /// Safe to call often (3D toggle, new or removed shot, style reload,
  /// camera idle): overlapping calls are coalesced into one more pass.
  Future<void> _syncShotLines3d() async {
    if (_shotLines3dSyncing) {
      _shotLines3dResync = true;
      return;
    }
    _shotLines3dSyncing = true;
    try {
      do {
        _shotLines3dResync = false;
        await _applyShotLines3d();
      } while (_shotLines3dResync);
    } catch (e) {
      debugPrint('[ShotLine3D] sync failed: $e');
    } finally {
      _shotLines3dSyncing = false;
    }
  }

  Future<void> _applyShotLines3d() async {
    final map = _mapboxMap;
    if (map == null) return;
    final style = map.style;

    if (!_is3DEnabled) {
      // Back to 2D: show the flat lines again and drop the elevated layer.
      for (final e in _shotLines3d.values) {
        if (!e.hidden) continue;
        e.hidden = false;
        try {
          e.line.lineOpacity = 1.0;
          await _lineManager?.update(e.line);
        } catch (_) {}
      }
      await _setSpotBallisticOpacity(style, 1.0);
      try {
        if (await style.styleLayerExists(ShotLine3d.layerId)) {
          await style.removeStyleLayer(ShotLine3d.layerId);
        }
        if (await style.styleSourceExists(ShotLine3d.sourceId)) {
          await style.removeStyleSource(ShotLine3d.sourceId);
        }
      } catch (_) {}
      return;
    }

    final features = <ShotLine3dFeature>[];
    for (final e in _shotLines3d.values.toList()) {
      await _fill3dShotLineElevations(e);
      if (!_is3DEnabled) return _applyShotLines3d();
      // Removed while its elevation was being looked up.
      if (!identical(_shotLines3d[e.line.id], e)) continue;
      final lifted = ShotLine3d.liftIn3d(
        is3D: _is3DEnabled,
        shooterGroundM: e.shooterGroundM,
        targetGroundM: e.targetGroundM,
      );
      if (lifted) {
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
      // Hide the flat line only once its 3D replacement exists; show it
      // again if the elevation could not be found.
      if (e.hidden != lifted) {
        e.hidden = lifted;
        try {
          e.line.lineOpacity = lifted ? 0.0 : 1.0;
          await _lineManager?.update(e.line);
        } catch (_) {}
      }
    }

    // Saved ballistic lines of the open hunting spot (style layer).
    final spot = _activeHuntingSpot;
    var spotLifted = false;
    if (spot != null && spot.visibility.showBallistics) {
      for (final b in spot.ballisticSolutions) {
        if (!b.hasMapCoordinates) continue;
        final key = '${b.shooterLat},${b.shooterLon}>${b.targetLat},${b.targetLon}';
        var g = _spotShotGround3d[key];
        if (g == null) {
          final r = await Future.wait([
            _shotLine3dGroundM(b.shooterLat!, b.shooterLon!),
            _shotLine3dGroundM(b.targetLat!, b.targetLon!),
          ]);
          if (r[0] != null && r[1] != null) {
            g = (r[0]!, r[1]!);
            _spotShotGround3d[key] = g;
          }
        }
        if (g == null) continue;
        spotLifted = true;
        features.add(
          ShotLine3dFeature(
            sLat: b.shooterLat!,
            sLon: b.shooterLon!,
            tLat: b.targetLat!,
            tLon: b.targetLon!,
            elevations: ShotLine3d.lineOfSightElevations(
              shooterGroundM: g.$1,
              targetGroundM: g.$2,
            ),
            color: _shotLine3dSpot,
            width: 5.0,
          ),
        );
      }
    }
    if (!_is3DEnabled) return _applyShotLines3d();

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
    } catch (e) {
      debugPrint('[ShotLine3D] elevated layer failed: $e');
    }
    await _setSpotBallisticOpacity(style, spotLifted ? 0.0 : 1.0);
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
  /// available yet (terrain elevation is only known for the visible area).
  void _onShotLine3dMapIdle() {
    if (!_is3DEnabled) return;
    final missing = _shotLines3d.values.any(
      (e) => !e.hasElevation || e.shooterFromFallback || e.targetFromFallback,
    );
    final spot = _activeHuntingSpot;
    if (missing || (spot != null && spot.visibility.showBallistics)) {
      unawaited(_syncShotLines3d());
    }
  }
}
