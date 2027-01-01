part of 'map_screen.dart';

// ignore_for_file: invalid_use_of_protected_member, library_private_types_in_public_api

/// Saved weather snapshot playback: geo-anchored 10 km circle, saved
/// forecast sheet, wind overlay scoped to the saved area.
extension _MapScreenSavedWeather on _MapScreenState {
  static const _savedAreaSrc = 'saved-weather-area-src';
  static const _savedAreaFill = 'saved-weather-area-fill';
  static const _savedAreaLine = 'saved-weather-area-line';
  static const _savedAreaLabelLayer = 'saved-weather-area-label';
  static const _savedAreaCenter = 'saved-weather-area-center';

  bool get _isPro => context.read<SubscriptionCubit>().isPro;

  /// Default name for a new snapshot: nearby waypoint name, else region,
  /// else coordinates, plus the date.
  Future<String> _defaultSnapshotName(
    double lat,
    double lon,
    String? title,
  ) async {
    String? base = title?.trim();
    if (base == null || base.isEmpty) {
      try {
        final pois = await _poiService.loadAll();
        double best = 2000; // within 2 km
        for (final p in pois) {
          final d = SavedWeatherArea.distanceMeters(
            lat,
            lon,
            p.latitude,
            p.longitude,
          );
          final n = p.name?.trim();
          if (d < best && n != null && n.isNotEmpty) {
            best = d;
            base = n;
          }
        }
      } catch (_) {}
    }
    base ??= RegionLookup.lookup(lat, lon);
    base ??= LocationWeatherSheet.formatCoords(lat, lon);
    final now = DateTime.now();
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '$base · ${months[now.month - 1]} ${now.day}';
  }

  /// "Save for offline" from the weather sheet (Pro).
  Future<void> _saveWeatherSnapshot(
    double lat,
    double lon,
    LocationWeather weather, {
    String? title,
  }) async {
    if (!_isPro) {
      _showUpgradeSheet(context);
      return;
    }
    final name = await _defaultSnapshotName(lat, lon, title);
    if (!mounted) return;
    final profile = WeatherProfile.snapshot(
      id: 'wx-${DateTime.now().microsecondsSinceEpoch}',
      name: name,
      latitude: lat,
      longitude: lon,
      weather: weather,
    );
    await _weatherProfileService.save(profile);
    if (!mounted) return;
    AppNotification.success(
      context,
      'Saved "$name" for offline (10 km area).',
      duration: const Duration(seconds: 4),
    );
  }

  /// Starts playback of a saved snapshot on the map.
  Future<void> _startSavedWeatherPlayback(WeatherProfile p) async {
    if (!_isPro) {
      _showUpgradeSheet(context);
      return;
    }
    _closeMapMenu();
    await _removeSavedAreaLayers();
    final hour = _defaultSavedHour(p);
    setState(() {
      _savedPlayback = p;
      _savedPlaybackHour = hour;
      _savedCamCenter = null;
      // Legacy wind-only profiles keep their old behaviour: show the
      // saved wind. Snapshots show the saved forecast instead.
      if (!p.hasSnapshot) {
        _windSpeedMph = p.windSpeedMph;
        _windBearingDeg = p.windDirectionDeg;
        _windField = UniformWindField(
          WindVector(
            speedKmh: mphToKmh(p.windSpeedMph),
            bearingDeg: p.windDirectionDeg,
          ),
        );
        _windEnabled = true;
        _windManual = false;
        _windForecastTime = null;
      }
    });
    _syncDrapedFlowMode();
    if (p.hasSnapshot && _windEnabled && _windField != null) {
      _applySavedHourWind(hour);
    }
    if (_standWindConesEnabled) unawaited(_refreshStandWindCones());
    await _drawSavedArea(p);
    await _flyToSavedArea(p);
    if (!mounted) return;
    _openSavedWeatherSheet(p);
  }

  /// Hour of the snapshot closest to "now" in the saved location's clock,
  /// falling back to the first hour.
  HourlyWeather? _defaultSavedHour(WeatherProfile p) {
    final w = p.weather;
    if (w == null || w.hourly.isEmpty) return null;
    final offset = p.utcOffsetSeconds ?? w.utcOffsetSeconds;
    final local = DateTime.now().toUtc().add(Duration(seconds: offset));
    final wall = DateTime(local.year, local.month, local.day, local.hour);
    HourlyWeather best = w.hourly.first;
    var bestDiff = (best.time.difference(wall)).abs();
    for (final h in w.hourly) {
      final d = h.time.difference(wall).abs();
      if (d < bestDiff) {
        best = h;
        bestDiff = d;
      }
    }
    return best;
  }

  void _applySavedHourWind(HourlyWeather? h) {
    if (h == null) return;
    setState(() {
      _savedPlaybackHour = h;
      if (_windEnabled && !_windManual) {
        _windSpeedMph = h.windSpeedMph;
        _windBearingDeg = h.windDirectionDeg;
        _windField = UniformWindField(
          WindVector(
            speedKmh: mphToKmh(h.windSpeedMph),
            bearingDeg: h.windDirectionDeg,
          ),
        );
      }
    });
    _syncDrapedFlowMode();
    if (_standWindConesEnabled) unawaited(_refreshStandWindCones());
  }

  void _openSavedWeatherSheet(WeatherProfile p) {
    final subs = context.read<SubscriptionCubit>();
    LocationWeatherSheet.show(
      context,
      builder: (ctx) => BlocBuilder<SubscriptionCubit, SubscriptionState>(
        bloc: subs,
        builder: (ctx, state) => LocationWeatherSheet(
          latitude: p.latitude,
          longitude: p.longitude,
          isPro: state is SubscriptionPro,
          savedProfile: p,
          initialHour: _savedPlaybackHour?.time,
          windOverlayActive: _windEnabled && _windField != null,
          manualWindActive: _windEnabled && _windManual,
          thermalsActive: _thermalsEnabled,
          readThermalsActive: () => mounted && _thermalsEnabled,
          onThermalsChanged: (on) => unawaited(
            _setThermalDisplayMode(
              on ? ThermalDisplayMode.animated : ThermalDisplayMode.off,
            ),
          ),
          onUpgrade: () => _showUpgradeSheet(context),
          onHourSelected: _applySavedHourWind,
          onWindOverlayChanged: (on, _) {
            if (!on) {
              _clearWind();
              return;
            }
            if (!context.read<SubscriptionCubit>().isPro) {
              _showUpgradeSheet(context);
              return;
            }
            final h = _savedPlaybackHour;
            setState(() {
              _windEnabled = true;
              _windManual = false;
              _windForecastTime = null;
              final speed = h?.windSpeedMph ?? p.windSpeedMph;
              final dir = h?.windDirectionDeg ?? p.windDirectionDeg;
              _windSpeedMph = speed;
              _windBearingDeg = dir;
              _windField = UniformWindField(
                WindVector(speedKmh: mphToKmh(speed), bearingDeg: dir),
              );
            });
            _syncDrapedFlowMode();
            _syncCamera();
            if (_standWindConesEnabled) unawaited(_refreshStandWindCones());
          },
          onManualWind: _showManualWindEntry,
          onClearManualWind: _clearWind,
          onSavedProfiles: _openSavedWeather,
        ),
      ),
    );
  }

  Future<void> _flyToSavedArea(WeatherProfile p) async {
    final map = _mapboxMap;
    if (map == null) return;
    try {
      await map.flyTo(
        CameraOptions(
          center: Point(coordinates: Position(p.longitude, p.latitude)),
          zoom: SavedWeatherArea.fitZoom(
            centerLat: p.latitude,
            radiusMeters: p.radiusMeters,
          ),
          bearing: 0,
          pitch: 0,
        ),
        MapAnimationOptions(duration: 1200),
      );
    } catch (e) {
      debugPrint('[SavedWeather] fly-to failed: $e');
    }
  }

  String _savedAreaLabelText(WeatherProfile p) {
    final km = p.radiusMeters / 1000;
    final k = km == km.roundToDouble()
        ? km.toStringAsFixed(0)
        : km.toStringAsFixed(1);
    return '${p.displayName} · $k km area';
  }

  Future<void> _drawSavedArea(WeatherProfile p) async {
    final map = _mapboxMap;
    if (map == null) return;
    final style = map.style;
    try {
      await _removeSavedAreaLayers();
      await style.addSource(
        GeoJsonSource(
          id: _savedAreaSrc,
          data: SavedWeatherArea.geoJson(
            centerLat: p.latitude,
            centerLon: p.longitude,
            radiusMeters: p.radiusMeters,
            label: _savedAreaLabelText(p),
          ),
        ),
      );
      await style.addLayer(
        FillLayer(
          id: _savedAreaFill,
          sourceId: _savedAreaSrc,
          fillColor: Colors.orangeAccent.toARGB32(),
          fillOpacity: 0.08,
        ),
      );
      await style.setStyleLayerProperty(_savedAreaFill, 'filter', [
        '==',
        ['get', 'kind'],
        'area',
      ]);
      await style.addLayer(
        LineLayer(
          id: _savedAreaLine,
          sourceId: _savedAreaSrc,
          lineColor: Colors.orangeAccent.toARGB32(),
          lineWidth: 2.0,
          lineOpacity: 0.85,
          lineDasharray: [2.0, 1.5],
        ),
      );
      await style.setStyleLayerProperty(_savedAreaLine, 'filter', [
        '==',
        ['get', 'kind'],
        'area',
      ]);
      await style.addLayer(
        SymbolLayer(
          id: _savedAreaLabelLayer,
          sourceId: _savedAreaSrc,
          textFieldExpression: ['get', 'label'],
          textSize: 13,
          textColor: Colors.white.toARGB32(),
          textHaloColor: Colors.black.toARGB32(),
          textHaloWidth: 1.5,
          textOffset: [0, -1.0],
          textAnchor: TextAnchor.BOTTOM,
          textAllowOverlap: true,
        ),
      );
      await style.setStyleLayerProperty(_savedAreaLabelLayer, 'filter', [
        '==',
        ['get', 'kind'],
        'label',
      ]);
      await style.addLayer(
        CircleLayer(
          id: _savedAreaCenter,
          sourceId: _savedAreaSrc,
          circleRadius: 5.0,
          circleColor: Colors.orangeAccent.toARGB32(),
          circleStrokeColor: Colors.black.toARGB32(),
          circleStrokeWidth: 1.5,
        ),
      );
      await style.setStyleLayerProperty(_savedAreaCenter, 'filter', [
        '==',
        ['get', 'kind'],
        'center',
      ]);
    } catch (e) {
      debugPrint('[SavedWeather] area layers failed: $e');
    }
  }

  Future<void> _removeSavedAreaLayers() async {
    final map = _mapboxMap;
    if (map == null) return;
    final style = map.style;
    for (final id in [
      _savedAreaLabelLayer,
      _savedAreaCenter,
      _savedAreaLine,
      _savedAreaFill,
    ]) {
      try {
        if (await style.styleLayerExists(id)) await style.removeStyleLayer(id);
      } catch (_) {}
    }
    try {
      if (await style.styleSourceExists(_savedAreaSrc)) {
        await style.removeStyleSource(_savedAreaSrc);
      }
    } catch (_) {}
  }

  /// Leaves saved playback: removes the circle and turns off a wind
  /// overlay that was driven by the snapshot.
  Future<void> _exitSavedWeatherPlayback() async {
    final hadSnapshotWind = _savedPlayback != null && _windEnabled;
    setState(() {
      _savedPlayback = null;
      _savedPlaybackHour = null;
      _savedCamCenter = null;
      if (hadSnapshotWind && !_windManual) {
        _windEnabled = false;
        _windField = null;
        _windForecastTime = null;
      }
    });
    _syncDrapedFlowMode();
    if (_standWindConesEnabled) unawaited(_refreshStandWindCones());
    await _removeSavedAreaLayers();
  }

  /// Camera centre while playing back saved weather (for scoping wind).
  Future<void> _updateSavedCamCenter() async {
    final map = _mapboxMap;
    if (map == null || _savedPlayback == null) return;
    try {
      final cam = await map.getCameraState();
      if (!mounted || _savedPlayback == null) return;
      final c = (
        cam.center.coordinates.lat.toDouble(),
        cam.center.coordinates.lng.toDouble(),
      );
      if (c != _savedCamCenter) setState(() => _savedCamCenter = c);
    } catch (_) {}
  }

  /// Distance from the saved centre to the camera centre, or null.
  double? get _savedCamDistance {
    final p = _savedPlayback;
    final c = _savedCamCenter;
    if (p == null || c == null) return null;
    return SavedWeatherArea.distanceMeters(p.latitude, p.longitude, c.$1, c.$2);
  }

  /// Opacity of the wind overlay: 1 unless playing back saved weather with
  /// the camera outside the saved circle.
  double get _savedWindOpacity {
    final p = _savedPlayback;
    final d = _savedCamDistance;
    if (p == null || d == null) return 1;
    return SavedWeatherArea.windOpacity(d, p.radiusMeters);
  }

  bool get _savedOutsideArea {
    final p = _savedPlayback;
    final d = _savedCamDistance;
    return p != null && d != null && d > p.radiusMeters;
  }

  /// Top-centre pill while playing back saved weather: name + area, tap to
  /// reopen the saved forecast, X to exit. Turns into "Return to saved
  /// area" when the camera is outside the circle.
  Widget _savedWeatherPlaybackPill(double top) {
    final p = _savedPlayback!;
    final outside = _savedOutsideArea;
    final km = p.radiusMeters / 1000;
    final k = km == km.roundToDouble()
        ? km.toStringAsFixed(0)
        : km.toStringAsFixed(1);
    return Positioned(
      top: top,
      left: 16,
      right: 16,
      child: Center(
        child: Material(
          key: const ValueKey('saved-weather-playback-pill'),
          color: outside ? Colors.orangeAccent : Colors.black87,
          borderRadius: BorderRadius.circular(18),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: InkWell(
                  borderRadius: BorderRadius.circular(18),
                  onTap: outside
                      ? () => _flyToSavedArea(p)
                      : () => _openSavedWeatherSheet(p),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 7, 6, 7),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          outside ? Icons.my_location : Icons.bookmark,
                          size: 14,
                          color: outside ? Colors.black : Colors.orangeAccent,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            outside
                                ? 'Return to saved area'
                                : '${p.displayName} · $k km',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: outside ? Colors.black : Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              InkWell(
                key: const ValueKey('saved-weather-exit'),
                borderRadius: BorderRadius.circular(18),
                onTap: _exitSavedWeatherPlayback,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(4, 7, 10, 7),
                  child: Icon(
                    Icons.close,
                    size: 16,
                    color: outside ? Colors.black87 : Colors.white70,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
