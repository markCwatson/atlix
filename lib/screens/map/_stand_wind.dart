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

  /// Toggles the Stand Wind Cones overlay on/off.
  Future<void> _toggleStandWindCones() async {
    final turningOn = !_standWindConesEnabled;
    setState(() => _standWindConesEnabled = turningOn);
    if (!turningOn) {
      await _clearStandWindLayers();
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

  /// Updates (or creates) the Mapbox GeoJSON scent cones & stand status rings.
  Future<void> _refreshStandWindCones() async {
    final map = _mapboxMap;
    if (map == null || !_standWindConesEnabled) return;
    final pois = await _poiService.loadAll();
    if (!mounted || !_standWindConesEnabled) return;
    final stands = [for (final p in pois) if (StandWindService.isStand(p)) p];
    if (!_standWindKnown) {
      await _clearStandWindLayers();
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
        StandWindService.rateStand(
          stand: s,
          windDirectionDeg: wind.dir,
          windSpeedMph: wind.speed,
        ),
    ];
    final conesJson = ratings.isEmpty
        ? _emptyFc
        : StandWindService.scentConesGeoJson(ratings);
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
            fillOpacity: 0.28,
            fillColorExpression: [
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
          ),
        );
        await style.addLayer(
          LineLayer(
            id: _coneLineId,
            sourceId: _coneSrcId,
            lineWidth: 2.0,
            lineOpacity: 0.85,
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
  }

  Future<void> _clearStandWindLayers() async {
    final map = _mapboxMap;
    if (map == null) return;
    final style = map.style;
    for (final layerId in [_statusCircleId, _coneLineId, _coneFillId]) {
      try {
        if (await style.styleLayerExists(layerId)) {
          await style.removeStyleLayer(layerId);
        }
      } catch (_) {}
    }
    for (final srcId in [_statusSrcId, _coneSrcId]) {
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
        onSelectStand: (stand) {
          if (!_standWindConesEnabled) {
            unawaited(_toggleStandWindCones());
          }
          _noteStartupExplicitTarget();
          _mapboxMap?.flyTo(
            CameraOptions(
              center: Point(
                coordinates: Position(stand.longitude, stand.latitude),
              ),
              zoom: 15.5,
            ),
            MapAnimationOptions(duration: 600),
          );
        },
        onEditGoodWinds: (stand) => unawaited(_editWaypoint(stand)),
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
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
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
}
