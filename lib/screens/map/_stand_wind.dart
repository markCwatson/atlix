part of 'map_screen.dart';

// ignore_for_file: invalid_use_of_protected_member, library_private_types_in_public_api

/// Mapbox scent-cone & stand-wind suitability overlay and Best Stands sheet
/// methods for [_MapScreenState].
extension _MapScreenStandWind on _MapScreenState {
  static const _coneSrcId = 'stand-wind-cones-src';
  static const _coneFillId = 'stand-wind-cones-fill';
  static const _coneLineId = 'stand-wind-cones-line';
  static const _statusSrcId = 'stand-wind-status-src';
  static const _statusCircleId = 'stand-wind-status-ring';
  static const _emptyFc = '{"type":"FeatureCollection","features":[]}';
  static const _tickSrcId = 'stand-good-wind-ticks-src';
  static const _tickLayerId = 'stand-good-wind-ticks';
  static const _tickImageId = 'stand-good-wind-tick';
  static const _tickCurrentImageId = 'stand-good-wind-tick-current';

  /// Distance in points from the stand's coordinate (the pin tip) to the
  /// centre of each good-wind tick. The pin is 62 pt tall at icon size 0.9
  /// and stays upright on screen, so a ring this wide clears the pin whichever
  /// way the map is rotated.
  static const double _tickRingRadius = 64.0;

  /// Toggles the Stand Wind Cones overlay on/off.
  Future<void> _toggleStandWindCones() async {
    final turningOn = !_standWindConesEnabled;
    setState(() => _standWindConesEnabled = turningOn);
    if (!turningOn) {
      // Wait for any in-flight refresh so it cannot recreate the layers
      // after they have been removed.
      await _standWindLayerQueue.clear(_clearStandWindLayers);
      // An open Hunting Spot card may still want this stand's cone or ticks.
      if (_spotCardWantsStandWind) await _refreshStandWindCones();
      return;
    }
    // Ensure we have wind data; reuse active wind or fetch live weather.
    await _ensureStandWindWeather();
    await _refreshStandWindCones();
  }

  /// Ensures we have wind data for stand cones / Best Stands.
  Future<({double dir, double speed, LocationWeather? weather})> _ensureStandWindWeather() async {
    // Keep the forecast loaded even when the user set a map wind, so the
    // Best Stands forecast slots still work.
    await _fetchStandWindWeather();
    if (_standWindUserWindActive) {
      return (dir: _windBearingDeg, speed: _windSpeedMph, weather: _standWindWeather);
    }
    final existing = _standWindWeather;
    if (existing != null) {
      return (
        dir: existing.current.windDirectionDeg,
        speed: existing.current.windSpeedMph,
        weather: existing,
      );
    }
    return (dir: _windBearingDeg, speed: _windSpeedMph, weather: null);
  }

  Future<void> _fetchStandWindWeather() async {
    double lat = 44.65;
    double lon = -63.57;
    if (_effectiveLat != null && _effectiveLon != null) {
      lat = _effectiveLat!;
      lon = _effectiveLon!;
    } else if (_mapboxMap != null) {
      try {
        final cam = await _mapboxMap!.getCameraState();
        lat = cam.center.coordinates.lat.toDouble();
        lon = cam.center.coordinates.lng.toDouble();
      } catch (_) {}
    }
    final fetched = await LocationWeatherService.instance.fetch(lat, lon);
    if (fetched != null && mounted) {
      setState(() => _standWindWeather = fetched);
    }
  }

  /// True when the user has a wind set on the map: the animated overlay, a
  /// forecast hour, saved weather playback, or manual entry (manual wind
  /// has no animated field, so [_windField] is null for it).
  bool get _standWindUserWindActive =>
      _windEnabled && (_windField != null || _windManual);

  /// Whether any wind is known for rating stands.
  bool get _standWindKnown =>
      _standWindUserWindActive || _standWindWeather != null;

  ({double dir, double speed}) _activeStandWindVector() {
    if (_standWindUserWindActive) {
      return (dir: _windBearingDeg, speed: _windSpeedMph);
    }
    final w = _standWindWeather;
    if (w != null) {
      return (dir: w.current.windDirectionDeg, speed: w.current.windSpeedMph);
    }
    return (dir: _windBearingDeg, speed: _windSpeedMph);
  }

  /// Current wind direction (wind FROM) for the good-wind compass in the
  /// waypoint editor, or null when no wind is known. Uses the same wind as
  /// the stand card: a wind set on the map wins, otherwise the loaded or
  /// cached forecast for this spot.
  double? _editorWindDirectionDeg(double lat, double lon) {
    if (_standWindUserWindActive) return _windBearingDeg;
    final weather = _standWindWeather ?? LocationWeatherService.instance.peek(lat, lon);
    return weather?.current.windDirectionDeg;
  }

  StandWindLayerQueue get _standWindLayerQueue =>
      _standWindLayerQueues[this] ??= StandWindLayerQueue();

  /// Serializes overlay updates; bursts of changes share one pending refresh.
  /// The overlay is drawn when the Layers toggle is on, or while a Hunting
  /// Spot card wants this spot's cone or ticks shown.
  bool get _standWindOverlayActive =>
      _standWindConesEnabled || _spotCardWantsStandWind;

  bool get _spotCardWantsStandWind {
    final spot = _activeHuntingSpot;
    if (spot == null || _activeHuntingSpotStand == null) return false;
    return spot.visibility.showScentCone || spot.visibility.showGoodWindTicks;
  }

  bool _isActiveSpotStand(Poi s) =>
      _activeHuntingSpot != null && _activeHuntingSpotStand?.id == s.id;

  /// Scent cones: all stands when the Layers toggle is on; while a spot card
  /// is open only its stand is shown (following the card's Cone toggle).
  bool _standConeShown(Poi s) {
    if (_isActiveSpotStand(s)) return _activeHuntingSpot!.visibility.showScentCone;
    if (_activeHuntingSpot != null) return false;
    return _standWindConesEnabled;
  }

  /// Good-wind ticks, same rule with the card's Ticks toggle.
  bool _standTicksShown(Poi s) {
    if (_isActiveSpotStand(s)) {
      return _activeHuntingSpot!.visibility.showGoodWindTicks;
    }
    if (_activeHuntingSpot != null) return false;
    return _standWindConesEnabled;
  }

  Future<void> _refreshStandWindCones() {
    if (_mapboxMap == null || !_standWindOverlayActive) {
      return Future<void>.value();
    }
    return _standWindLayerQueue.refresh(_refreshStandWindConesNow);
  }

  /// Updates (or creates) the Mapbox GeoJSON scent cones & stand status rings.
  Future<void> _refreshStandWindConesNow() async {
    final map = _mapboxMap;
    if (map == null || !_standWindOverlayActive) return;
    final pois = await _poiService.loadAll();
    if (!mounted || !_standWindOverlayActive) return;
    final stands = [for (final p in pois) if (StandWindService.isStand(p)) p];
    if (!_standWindKnown) {
      // Cones and status rings need a wind, but the saved good winds do not.
      await _clearStandWindLayers(keepTicks: true);
      await _updateGoodWindTicks(
        map,
        [for (final s in stands) if (_standTicksShown(s)) s],
        windDirectionDeg: null,
      );
      if (mounted) {
        AppNotification.warning(
          context,
          'No wind available. Turn on wind in Weather, or connect to load the forecast.',
        );
      }
      return;
    }
    final wind = _activeStandWindVector();
    final ratings = [
      for (final s in stands)
        if (_standConeShown(s))
          StandWindService.rateStand(
          stand: s,
          windDirectionDeg: wind.dir,
          windSpeedMph: wind.speed,
        ),
    ];
    final conesJson = ratings.isEmpty
        ? _emptyFc
        : StandWindService.scentConesGeoJson(
            ratings,
            scentBearingOverride:
                _thermalsEnabled ? _thermalField?.blendedScentBearingAt : null,
          );
    final pointsJson = ratings.isEmpty
        ? _emptyFc
        : StandWindService.standStatusPointsGeoJson(ratings);
    try {
      final style = map.style;
      final hasConeSrc = await style.styleSourceExists(_coneSrcId);
      if (hasConeSrc) {
        final src = await style.getSource(_coneSrcId) as GeoJsonSource;
        await src.updateGeoJSON(conesJson);
      } else {
        await style.addSource(GeoJsonSource(id: _coneSrcId, data: conesJson));
        await style.addLayer(
          FillLayer(
            id: _coneFillId,
            sourceId: _coneSrcId,
            fillOpacityExpression: [
              'coalesce',
              ['get', 'opacity'],
              0.28,
            ],
            fillColorExpression: [
              'coalesce',
              ['get', 'color'],
              [
                'match',
                ['get', 'status'],
                'good',
                '#4CAF50',
                'marginal',
                '#FFB74D',
                'bad',
                '#EF5350',
                '#4FC3F7',
              ],
            ],
          ),
        );
        await style.addLayer(
          LineLayer(
            id: _coneLineId,
            sourceId: _coneSrcId,
            filter: ['==', ['get', 'outline'], true],
            lineWidth: 1.5,
            lineOpacity: 0.45,
            lineColorExpression: [
              'match',
              ['get', 'status'],
              'good',
              '#66BB6A',
              'marginal',
              '#FFCA28',
              'bad',
              '#EF5350',
              '#4FC3F7',
            ],
          ),
        );
      }

      final hasStatusSrc = await style.styleSourceExists(_statusSrcId);
      if (hasStatusSrc) {
        final src = await style.getSource(_statusSrcId) as GeoJsonSource;
        await src.updateGeoJSON(pointsJson);
      } else {
        await style.addSource(GeoJsonSource(id: _statusSrcId, data: pointsJson));
        await style.addLayer(
          CircleLayer(
            id: _statusCircleId,
            sourceId: _statusSrcId,
            circleRadius: 11.0,
            circleOpacity: 0.35,
            circleStrokeWidth: 2.5,
            circleColorExpression: [
              'match',
              ['get', 'status'],
              'good',
              '#4CAF50',
              'marginal',
              '#FFB74D',
              'bad',
              '#EF5350',
              '#4FC3F7',
            ],
            circleStrokeColorExpression: [
              'match',
              ['get', 'status'],
              'good',
              '#66BB6A',
              'marginal',
              '#FFCA28',
              'bad',
              '#EF5350',
              '#4FC3F7',
            ],
          ),
        );
      }
    } catch (e) {
      debugPrint('[StandWind] layer update failed: $e');
    }
    // Draw ticks after the cones so a cone never covers a tick.
    await _raiseGoodWindTicks(map);
    await _updateGoodWindTicks(
      map,
      [for (final s in stands) if (_standTicksShown(s)) s],
      windDirectionDeg: wind.dir,
    );
  }

  /// Moves cone layers below the ticks if the ticks were already created,
  /// for example when ticks were drawn before any wind was known.
  Future<void> _raiseGoodWindTicks(MapboxMap map) async {
    final style = map.style;
    try {
      if (!await style.styleLayerExists(_tickLayerId)) return;
      final layers = await style.getStyleLayers();
      final ids = [for (final l in layers) if (l != null) l.id];
      final tick = ids.indexOf(_tickLayerId);
      if (tick < 0) return;
      for (final id in [_coneFillId, _coneLineId, _statusCircleId]) {
        final i = ids.indexOf(id);
        if (i > tick) {
          await style.moveStyleLayer(id, LayerPosition(below: _tickLayerId));
        }
      }
    } catch (e) {
      debugPrint('[StandWind] layer ordering failed: $e');
    }
  }

  /// Draws or updates the good-wind ticks around stand markers.
  Future<void> _updateGoodWindTicks(
    MapboxMap map,
    List<Poi> stands, {
    required double? windDirectionDeg,
  }) async {
    final visible = [
      for (final s in stands)
        if (!_poiPinHidden(s)) s,
    ];
    final json = StandWindService.goodWindTicksGeoJson(
      visible,
      windDirectionDeg: windDirectionDeg,
    );
    try {
      final style = map.style;
      if (await style.styleSourceExists(_tickSrcId)) {
        final src = await style.getSource(_tickSrcId) as GeoJsonSource;
        await src.updateGeoJSON(json);
        if (await style.styleLayerExists(_tickLayerId)) return;
      } else {
        await style.addSource(GeoJsonSource(id: _tickSrcId, data: json));
      }
      await _ensureGoodWindTickImages(style);
      await style.addLayer(
        SymbolLayer(
          id: _tickLayerId,
          sourceId: _tickSrcId,
          iconImageExpression: [
            'case',
            ['get', 'current'],
            _tickCurrentImageId,
            _tickImageId,
          ],
          iconRotateExpression: ['get', 'bearing'],
          iconRotationAlignment: IconRotationAlignment.MAP,
          iconPitchAlignment: IconPitchAlignment.MAP,
          // Offset is applied in the icon's rotated frame, so a negative y
          // moves each tick out along its own good-wind bearing.
          iconOffset: [0.0, -_tickRingRadius],
          iconAllowOverlap: true,
          iconIgnorePlacement: true,
        ),
      );
    } catch (e) {
      debugPrint('[StandWind] good-wind ticks update failed: $e');
    }
  }

  /// Registers the two tick arrow images (normal and current wind) if the
  /// style does not already have them.
  Future<void> _ensureGoodWindTickImages(StyleManager style) async {
    for (final current in [false, true]) {
      final id = current ? _tickCurrentImageId : _tickImageId;
      try {
        if (await style.hasStyleImage(id)) continue;
      } catch (_) {}
      final img = await _renderGoodWindTickImage(current: current);
      await style.addStyleImage(
        id,
        3.0,
        MbxImage(width: img.width, height: img.height, data: img.png),
        false,
        [],
        [],
        null,
      );
    }
  }

  /// Draws a small arrow pointing down (toward the stand once rotated and
  /// offset onto the upwind side), with a dark outline so it reads on both
  /// satellite and topo maps. The current-wind tick is larger and amber.
  static Future<({int width, int height, Uint8List png})>
  _renderGoodWindTickImage({required bool current}) async {
    const pixelRatio = 3.0;
    final logicalW = current ? 20.0 : 16.0;
    final logicalH = current ? 22.0 : 18.0;
    final w = (logicalW * pixelRatio).round();
    final h = (logicalH * pixelRatio).round();
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(
      recorder,
      Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
    );
    canvas.scale(pixelRatio);
    // Arrow pointing down: tip at the bottom centre.
    final path = Path()
      ..moveTo(logicalW / 2, logicalH - 1.5)
      ..lineTo(logicalW - 1.5, 2.0)
      ..lineTo(logicalW / 2, logicalH * 0.38)
      ..lineTo(1.5, 2.0)
      ..close();
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.0
        ..strokeJoin = StrokeJoin.round
        ..color = const Color(0xE6000000),
    );
    canvas.drawPath(
      path,
      Paint()..color = current ? const Color(0xFFFFD54F) : Colors.white,
    );
    final image = await recorder.endRecording().toImage(w, h);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return (width: w, height: h, png: bytes!.buffer.asUint8List());
  }

  Future<void> _clearStandWindLayers({bool keepTicks = false}) async {
    final map = _mapboxMap;
    if (map == null) return;
    final style = map.style;
    for (final layerId in [
      if (!keepTicks) _tickLayerId,
      _statusCircleId,
      _coneLineId,
      _coneFillId,
    ]) {
      try {
        if (await style.styleLayerExists(layerId)) {
          await style.removeStyleLayer(layerId);
        }
      } catch (_) {}
    }
    for (final srcId in [
      if (!keepTicks) _tickSrcId,
      _statusSrcId,
      _coneSrcId,
    ]) {
      try {
        if (await style.styleSourceExists(srcId)) {
          await style.removeStyleSource(srcId);
        }
      } catch (_) {}
    }
  }

  /// Opens the 'Best Stands Now' sheet ranked for current or forecast wind.
  Future<void> _openBestStandsSheet() async {
    final pois = await _poiService.loadAll();
    final windData = await _ensureStandWindWeather();
    if (!mounted) return;
    final isPro = context.read<SubscriptionCubit>().isPro;
    await BestStandsSheet.show(
      context,
      builder: (ctx) => BestStandsSheet(
        allPois: pois,
        windDirectionDeg: windData.dir,
        windSpeedMph: windData.speed,
        weather: windData.weather,
        windKnown: _standWindKnown,
        isPro: isPro,
        conesEnabled: _standWindConesEnabled,
        onUpgrade: () {
          Navigator.of(ctx).pop();
          _showUpgradeSheet(context);
        },
        onToggleCones: () {
          Navigator.of(ctx).pop();
          unawaited(_toggleStandWindCones());
        },
        onManageGroups: () {
          Navigator.of(ctx).pop();
          unawaited(_openStandGroupsSheet());
        },
        onSelectStand: (stand) {
          _closeMapMenu();
          unawaited(_openHuntingSpotOnMap(stand));
        },
        onEditGoodWinds: (stand) => unawaited(_startGoodWindMapPicker(stand)),
      ),
    );
  }

  /// Builds the per-stand wind status & hunt forecast card shown inside
  /// [WaypointDetailSheet] when viewing a stand or blind waypoint.
  Widget? _buildStandWindSection(Poi poi, String annotationId) {
    if (!StandWindService.isStand(poi)) return null;
    final wind = _activeStandWindVector();
    final weather = _standWindWeather ??
        LocationWeatherService.instance.peek(poi.latitude, poi.longitude);
    final hasWindData = weather != null || _standWindUserWindActive;
    final dir = weather != null && !_standWindUserWindActive
        ? weather.current.windDirectionDeg
        : wind.dir;
    final speed = weather != null && !_standWindUserWindActive
        ? weather.current.windSpeedMph
        : wind.speed;
    final rating = hasWindData
        ? StandWindService.rateStand(
            stand: poi,
            windDirectionDeg: dir,
            windSpeedMph: speed,
          )
        : null;
    final statusColor = rating != null
        ? BestStandsSheet.colorForStatus(rating.status)
        : Colors.orangeAccent;
    final goodWinds = StandWindService.normalizeGoodWinds(poi.goodWinds);
    final HuntForecastDay? hunt = weather != null && weather.dayKeys.isNotEmpty
        ? HuntForecastService.forDay(
            weather: weather,
            dateKey: weather.dayKeys.first,
            latitude: poi.latitude,
            longitude: poi.longitude,
            species: HuntSpecies.forStandType(poi.typeId),
          )
        : null;

    return Container(
      key: const ValueKey('stand-wind-detail-card'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.grey[850],
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: statusColor.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.air, color: statusColor, size: 18),
              const SizedBox(width: 6),
              const Expanded(
                child: Text(
                  'Stand Wind & Hunt Forecast',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  rating?.status.label ?? 'No Wind Yet',
                  style: TextStyle(
                    color: statusColor,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            rating?.reason ?? 'Open Weather or Show Cones to rate this stand against live wind.',
            style: const TextStyle(color: Colors.white70, fontSize: 12.5),
          ),
          if (goodWinds.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              'Good winds: ${goodWinds.join(', ')}',
              style: const TextStyle(color: Colors.white54, fontSize: 11.5),
            ),
          ],
          if (hunt != null) ...[
            const SizedBox(height: 6),
            Text(
              'Today\'s ${hunt.species.label} Forecast: ${hunt.overallScore}/100 (${hunt.rating.label}) · Best: ${hunt.bestPeriod.label}',
              style: const TextStyle(
                color: Colors.orangeAccent,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          const SizedBox(height: 8),
          Builder(
            builder: (_) {
              final isFocusedAll =
                  _activeHuntingSpotStand?.id == poi.id &&
                  (_activeHuntingSpot?.visibility.allVisible ?? false);
              return FilledButton.icon(
                key: const ValueKey('stand-detail-show-all'),
                onPressed: () {
                  Navigator.of(context).pop();
                  if (isFocusedAll) {
                    unawaited(_closeHuntingSpotOnMap());
                  } else {
                    unawaited(_openHuntingSpotOnMap(poi, showAll: true));
                  }
                },
                icon: Icon(
                  isFocusedAll
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                  size: 16,
                ),
                label: Text(
                  isFocusedAll
                      ? 'Hide Stand Assets'
                      : 'Show All for This Stand',
                ),
                style: FilledButton.styleFrom(
                  backgroundColor: isFocusedAll
                      ? Colors.white12
                      : Colors.orangeAccent,
                  foregroundColor: isFocusedAll ? Colors.white : Colors.black,
                  visualDensity: VisualDensity.compact,
                ),
              );
            },
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              OutlinedButton.icon(
                key: const ValueKey('stand-detail-set-good-winds-map'),
                onPressed: () {
                  Navigator.of(context).pop();
                  unawaited(_startGoodWindMapPicker(poi));
                },
                icon: const Icon(Icons.air, size: 15),
                label: Text(
                  goodWinds.isEmpty ? 'Set Good Winds' : 'Edit Good Winds',
                ),
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.greenAccent,
                  side: const BorderSide(color: Colors.white24),
                  visualDensity: VisualDensity.compact,
                ),
              ),
              OutlinedButton.icon(
                onPressed: () {
                  Navigator.of(context).pop();
                  _openLocationWeather(
                    poi.latitude,
                    poi.longitude,
                    title: poi.displayName,
                  );
                },
                icon: const Icon(Icons.wb_sunny_outlined, size: 15),
                label: const Text('Weather & Forecast'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.orangeAccent,
                  side: const BorderSide(color: Colors.white24),
                  visualDensity: VisualDensity.compact,
                ),
              ),
              OutlinedButton.icon(
                key: const ValueKey('stand-detail-linked-pois'),
                onPressed: () {
                  Navigator.of(context).pop();
                  unawaited(_manageSpotLinkedPois(poi));
                },
                icon: const Icon(Icons.link, size: 15),
                label: const Text('Linked POIs'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.amberAccent,
                  side: const BorderSide(color: Colors.white24),
                  visualDensity: VisualDensity.compact,
                ),
              ),
              OutlinedButton.icon(
                onPressed: () {
                  Navigator.of(context).pop();
                  unawaited(_toggleStandWindCones());
                },
                icon: Icon(
                  _standWindConesEnabled ? Icons.visibility : Icons.visibility_off,
                  size: 15,
                ),
                label: Text(_standWindConesEnabled ? 'Hide Cones' : 'Show Cones'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white70,
                  side: const BorderSide(color: Colors.white24),
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _manageSpotLinkedPois(Poi stand) async {
    final spot = await HuntingSpotService.instance.ensureSpotForStand(stand);
    if (!mounted || spot == null) return;
    final allPois = await _poiService.loadAll();
    if (!mounted) return;
    final updatedIds = await showLinkPoisToSpotSheet(
      context,
      spot: spot,
      stand: stand,
      allPois: allPois,
    );
    if (!mounted || updatedIds == null) return;
    // Apply only the changes made in the sheet, against the stored spot, so
    // measurements, ballistics or links saved while it was open are kept.
    final before = spot.linkedPoiIds.toSet();
    final after = updatedIds.toSet();
    await HuntingSpotService.instance.runSafely(() async {
      for (final id in after.difference(before)) {
        await HuntingSpotService.instance.linkPoi(spot.id, id);
      }
      for (final id in before.difference(after)) {
        await HuntingSpotService.instance.unlinkPoi(spot.id, id);
      }
      return null;
    });
    if (!mounted) return;
    AppNotification.success(
      context,
      'Updated linked waypoints (${updatedIds.length}) for ${stand.displayName}',
    );
  }

  Future<void> _saveMapShotToSpot(
    ShotSolution solution, {
    String? lineId,
    String? profileId,
  }) async {
    final spot = await showHuntingSpotPickerSheet(
      context,
      title: 'Save Shot Solution to Hunting Spot',
      subtitle: 'Saves this ballistics calculation and shot line to the spot.',
    );
    if (!mounted || spot == null) return;
    String? rifleName;
    if (profileId != null) {
      final pState = context.read<ProfileCubit>().state;
      if (pState is ProfileLoaded) {
        rifleName = pState.profiles
            .where((p) => p.id == profileId)
            .firstOrNull
            ?.name;
      }
    }
    final rangeStr = '${solution.rangeYards.round()} yd';
    final defaultLabel = rifleName != null ? '$rifleName @ $rangeStr' : 'Shot @ $rangeStr';
    final label = await showSaveToSpotLabelDialog(
      context,
      title: 'Save Shot Solution',
      defaultLabel: defaultLabel,
    );
    if (!mounted || label == null) return;
    SavedLine? savedLine;
    if (lineId != null) {
      final lines = await _lineService.loadAll();
      savedLine = lines.where((l) => l.id == lineId).firstOrNull;
    }
    final entry = SpotBallisticSolution(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      label: label,
      rifleName: rifleName,
      profileId: profileId,
      rangeYards: solution.rangeYards,
      shotAngleDeg: solution.shotAngleDeg,
      dropInches: solution.dropInches,
      dropMoa: solution.dropMoa,
      dropClicks: solution.dropClicks,
      windDriftInches: solution.windDriftInches,
      windDriftMoa: solution.windDriftMoa,
      windDriftClicks: solution.windDriftClicks,
      headwindMph: solution.headwindMph,
      crosswindMph: solution.crosswindMph,
      velocityAtTargetFps: solution.velocityAtTargetFps,
      energyAtTargetFtLbs: solution.energyAtTargetFtLbs,
      timeOfFlightSec: solution.timeOfFlightSec,
      shooterLat: savedLine?.shooterLat,
      shooterLon: savedLine?.shooterLon,
      targetLat: savedLine?.targetLat,
      targetLon: savedLine?.targetLon,
      createdAt: DateTime.now(),
    );
    await HuntingSpotService.instance.addBallisticSolution(spot.id, entry);
    if (!mounted) return;
    AppNotification.success(context, 'Saved "$label" to hunting spot');
  }
}

final _standWindLayerQueues = Expando<StandWindLayerQueue>('standWindLayerQueue');
