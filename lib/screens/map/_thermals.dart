part of 'map_screen.dart';

// ignore_for_file: invalid_use_of_protected_member, library_private_types_in_public_api

/// Animated Thermals terrain-flow overlay (Pro) for [_MapScreenState].
extension _MapScreenThermals on _MapScreenState {
  bool get _thermalsEnabled => _thermalDisplayMode != ThermalDisplayMode.off;

  Future<void> _restoreThermalsPreference() async {
    await (_thermalsPrefRestore ??= () async {
      final saved = await ThermalLayerPrefs.loadMode();
      if (!mounted) return;
      final isPro = context.read<SubscriptionCubit>().isPro;
      if (isPro &&
          saved != ThermalDisplayMode.off &&
          !_thermalsEnabled &&
          !_thermalsToggledByUser) {
        setState(() => _thermalDisplayMode = saved);
        _syncDrapedFlowMode();
        await _syncThermalCameraFromMap();
        _scheduleThermalRebuild(immediate: true);
      }
    }());
  }

  Future<void> _onThermalsSubscriptionChanged(SubscriptionState state) async {
    if (!mounted) return;
    if (state is SubscriptionFree && _thermalsEnabled) {
      // Hide the layer but keep the saved preference for when Pro returns.
      _thermalDisableForSubscription = true;
      _thermalRebuildTimer?.cancel();
      _thermalBuildGen++;
      _thermalRebuildPending = false;
      setState(() {
        _thermalDisplayMode = ThermalDisplayMode.off;
        _thermalField = null;
        _thermalLoading = false;
        _thermalForecastOffsetHours = 0.0;
      });
      _syncDrapedFlowMode();
      if (_standWindOverlayActive && _standWindKnown) {
        unawaited(_refreshStandWindCones());
      }
    } else if (state is SubscriptionPro && !_thermalsEnabled) {
      if (_thermalsToggledByUser && !_thermalDisableForSubscription) return;
      await _thermalsPrefRestore;
      final saved = await ThermalLayerPrefs.loadMode();
      if (!mounted ||
          _thermalsEnabled ||
          !context.read<SubscriptionCubit>().isPro ||
          saved == ThermalDisplayMode.off) {
        return;
      }
      if (_thermalsToggledByUser && !_thermalDisableForSubscription) return;
      _thermalDisableForSubscription = false;
      _thermalRebuildPending = true;
      setState(() => _thermalDisplayMode = saved);
      _syncDrapedFlowMode();
      await _syncThermalCameraFromMap();
      _scheduleThermalRebuild(immediate: true);
    }
  }

  Future<void> _toggleThermalsOverlay() async {
    final next = _thermalsEnabled
        ? ThermalDisplayMode.off
        : ThermalDisplayMode.animated;
    await _setThermalDisplayMode(next);
  }

  Future<void> _setThermalDisplayMode(ThermalDisplayMode mode) async {
    if (!mounted) return;
    if (mode != ThermalDisplayMode.off &&
        !context.read<SubscriptionCubit>().isPro) {
      return;
    }
    _thermalsToggledByUser = true;
    _thermalDisableForSubscription = false;
    if (_thermalDisplayMode == mode) return;
    _thermalRebuildTimer?.cancel();
    if (mode == ThermalDisplayMode.off) {
      _thermalBuildGen++;
      _thermalRebuildPending = false;
    }
    setState(() {
      _thermalDisplayMode = mode;
      if (mode == ThermalDisplayMode.off) {
        _thermalField = null;
        _thermalLoading = false;
        _thermalForecastOffsetHours = 0.0;
      } else {
        _thermalPanelCollapsed = false;
      }
    });
    unawaited(ThermalLayerPrefs.saveMode(mode));
    _syncDrapedFlowMode();

    if (mode == ThermalDisplayMode.off) {
      if (_standWindOverlayActive && _standWindKnown) {
        unawaited(_refreshStandWindCones());
      }
      return;
    }

    _thermalRebuildPending = true;
    await _syncThermalCameraFromMap();
    _scheduleThermalRebuild(immediate: true);
  }

  Future<void> _syncThermalCameraFromMap() async {
    final map = _mapboxMap;
    if (map == null) return;
    try {
      final cam = await map.getCameraState();
      if (!mounted) return;
      _thermalCamera.value = ThermalCamera(
        centerLat: cam.center.coordinates.lat.toDouble(),
        centerLon: cam.center.coordinates.lng.toDouble(),
        zoom: cam.zoom,
        bearingDeg: cam.bearing,
        pitchDeg: cam.pitch,
      );
    } catch (_) {}
  }

  /// Called synchronously on every Mapbox camera frame while the map pans,
  /// zooms or rotates. Updates the camera ValueNotifier with zero widget
  /// rebuilds so the thermal particles stay locked at 60 fps.
  void _onThermalsCameraChanged(CameraChangedEventData e) {
    if (!_thermalsEnabled) return;
    final cam = e.cameraState;
    final prevZoom = _thermalCamera.value.zoom;
    final next = ThermalCamera(
      centerLat: cam.center.coordinates.lat.toDouble(),
      centerLon: cam.center.coordinates.lng.toDouble(),
      zoom: cam.zoom,
      bearingDeg: cam.bearing,
      pitchDeg: cam.pitch,
    );
    _thermalCamera.value = next;

    // Only rebuild the panel if crossing the zoom-in threshold.
    final wasOut = prevZoom < ThermalModel.minFullZoom;
    final nowOut = next.zoom < ThermalModel.minFullZoom;
    if (wasOut != nowOut && mounted) {
      setState(() {});
    }
  }

  /// Called when the camera settles. Recomputes the thermal flow field for
  /// the settled viewport (debounced slightly to coalesce rapid gestures).
  void _onThermalsMapIdle() {
    if (!_thermalsEnabled || !mounted) return;
    if (_drapedFlowActive) {
      unawaited(_rebuildThermalFieldIfVisibleGroundMissed());
    }
    // Map idle also fires when tiles or other layers finish loading.
    // Keep a pending slider update and skip work if nothing has changed.
    if (_thermalRebuildTimer?.isActive ?? false) return;
    final last = _thermalBuiltCamera;
    final builtAt = _thermalBuiltAt;
    final field = _thermalField;
    if (!_thermalRebuildPending &&
        last != null &&
        builtAt != null &&
        field != null) {
      final cam = _thermalCamera.value;
      final age = DateTime.now().difference(builtAt);
      final fresh = field.hasTerrain
          ? age < const Duration(minutes: 2)
          : age < const Duration(seconds: 45);
      final size = MediaQuery.maybeOf(context)?.size ?? const Size(390, 844);
      if (fresh &&
          last.centerLat == cam.centerLat &&
          last.centerLon == cam.centerLon &&
          last.zoom == cam.zoom &&
          last.bearingDeg == cam.bearingDeg &&
          _thermalBuiltSize == size &&
          _thermalBuiltOffset == _thermalForecastOffsetHours &&
          (_thermalBuiltCoverage -
                      thermalCoverageScale(cam.pitchDeg, _is3DEnabled))
                  .abs() <
              0.15) {
        return;
      }
    }
    _thermalRebuildPending = true;
    _scheduleThermalRebuild();
  }

  void _onThermalOffsetHoursChanged(double hours) {
    final clamped = hours.clamp(0.0, ThermalModel.maxForecastHours);
    if ((clamped - _thermalForecastOffsetHours).abs() < 0.01) return;
    _thermalRebuildPending = true;
    setState(() => _thermalForecastOffsetHours = clamped);
    _scheduleThermalRebuild(debounceMs: 120);
  }

  void _scheduleThermalRebuild({bool immediate = false, int debounceMs = 260}) {
    _thermalRebuildTimer?.cancel();
    if (!_thermalsEnabled) return;
    if (immediate) {
      unawaited(_rebuildThermalField());
    } else {
      _thermalRebuildTimer = Timer(
        Duration(milliseconds: debounceMs),
        () => unawaited(_rebuildThermalField()),
      );
    }
  }

  Future<void> _rebuildThermalField() async {
    if (!_thermalsEnabled || !mounted) return;
    // The map's creation callback starts the first build.
    if (_mapboxMap == null) return;
    final gen = ++_thermalBuildGen;
    _thermalRebuildPending = true;

    // Make sure we have the freshest camera state before computing.
    await _syncThermalCameraFromMap();
    if (!mounted || !_thermalsEnabled || gen != _thermalBuildGen) return;

    final cam = _thermalCamera.value;
    if (cam.zoom < ThermalModel.fadeOutZoom) {
      _thermalRebuildPending = false;
      if (_thermalField != null || _thermalLoading) {
        final hadField = _thermalField != null;
        setState(() {
          _thermalField = null;
          _thermalLoading = false;
        });
        if (hadField && _standWindOverlayActive && _standWindKnown) {
          unawaited(_refreshStandWindCones());
        }
      }
      return;
    }

    final size = MediaQuery.maybeOf(context)?.size ?? const Size(390, 844);
    final targetUtc = DateTime.now().toUtc().add(
      Duration(minutes: (_thermalForecastOffsetHours * 60.0).round()),
    );

    if (mounted) setState(() => _thermalLoading = true);

    // Fetch / reuse cached hourly forecast for the map centre.
    LocationWeather? weather = _thermalWeather;
    final now = DateTime.now();
    final fetchedAt = _thermalWeatherFetchedAt;
    final needWeather =
        weather == null ||
        fetchedAt == null ||
        now.difference(fetchedAt) >= LocationWeatherService.cacheTtl ||
        _approxKm(
              weather.latitude,
              weather.longitude,
              cam.centerLat,
              cam.centerLon,
            ) >
            5.0;
    if (needWeather) {
      final failedAt = _thermalWeatherFailedAt;
      final backingOff =
          failedAt != null &&
          now.difference(failedAt) < const Duration(seconds: 45) &&
          _approxKm(
                _thermalWeatherFailedLat,
                _thermalWeatherFailedLon,
                cam.centerLat,
                cam.centerLon,
              ) <=
              5.0;
      final fetched = backingOff
          ? null
          : await LocationWeatherService.instance.fetch(
              cam.centerLat,
              cam.centerLon,
            );
      if (!mounted || !_thermalsEnabled || gen != _thermalBuildGen) return;
      if (fetched != null) {
        weather = fetched;
        _thermalWeather = fetched;
        _thermalWeatherFetchedAt = DateTime.now();
        _thermalWeatherFailedAt = null;
      } else {
        if (!backingOff) {
          _thermalWeatherFailedAt = DateTime.now();
          _thermalWeatherFailedLat = cam.centerLat;
          _thermalWeatherFailedLon = cam.centerLon;
        }
        // Offline graceful fallback: reuse stand/focus weather if available.
        weather ??= _standWindWeather ?? _focusWeather;
      }
    }

    if (!mounted || !_thermalsEnabled || gen != _thermalBuildGen) return;

    // In a pitched / 3D view, size the field to the ground actually shown.
    final coverBounds = _drapedFlowActive
        ? await _drapedVisibleGroundBounds()
        : null;
    if (!mounted || !_thermalsEnabled || gen != _thermalBuildGen) return;

    final field = await ThermalFieldBuilder.build(
      camera: cam,
      viewportWidth: size.width,
      viewportHeight: size.height,
      utcTime: targetUtc,
      elevationSource: TerrariumDemService.instance,
      weather: weather,
      fallbackWindSpeedMph: _windEnabled ? _windSpeedMph : null,
      fallbackWindFromDeg: _windEnabled ? _windBearingDeg : null,
      coverageScale: thermalCoverageScale(cam.pitchDeg, _is3DEnabled),
      coverMercatorBounds: coverBounds,
    );

    if (!mounted || !_thermalsEnabled || gen != _thermalBuildGen) return;

    _thermalBuiltCamera = cam;
    _thermalBuiltSize = size;
    _thermalBuiltAt = DateTime.now();
    _thermalBuiltOffset = _thermalForecastOffsetHours;
    _thermalBuiltCoverage = thermalCoverageScale(cam.pitchDeg, _is3DEnabled);
    _thermalRebuildPending = _thermalRebuildTimer?.isActive ?? false;
    setState(() {
      _thermalField = field;
      _thermalLoading = false;
    });
    if (_drapedFlowActive) {
      _scheduleThermalProjectionRefresh();
      unawaited(_syncDrapedFlowLayers());
    }

    // If stand scent cones are active, update them with the new wind+thermal field.
    // Avoid repeating the "no wind" warning on every rebuild while offline.
    if (_standWindOverlayActive && _standWindKnown) {
      unawaited(_refreshStandWindCones());
    }
  }

  double _approxKm(double lat1, double lon1, double lat2, double lon2) {
    final dLat = (lat2 - lat1) * 111.32;
    final dLon =
        (lon2 - lon1) * 111.32 * math.cos(lat1 * math.pi / 180.0);
    return math.sqrt(dLat * dLat + dLon * dLon);
  }

  Widget _thermalControlPanelWidget(BuildContext context) {
    final cam = _thermalCamera.value;
    final nowUtc = DateTime.now().toUtc();
    final utcOff = _thermalWeather?.utcOffsetSeconds ??
        DateTime.now().timeZoneOffset.inSeconds;
    final selectedLocal = nowUtc
        .add(Duration(minutes: (_thermalForecastOffsetHours * 60.0).round()))
        .add(Duration(seconds: utcOff));
    final shortcuts = ThermalModel.computeTimeShortcuts(
      nowUtc: nowUtc,
      lat: cam.centerLat,
      lon: cam.centerLon,
    );

    return ThermalControlPanel(
      mode: _thermalDisplayMode,
      field: _thermalField,
      zoom: cam.zoom,
      forecastOffsetHours: _thermalForecastOffsetHours,
      selectedLocalTime: selectedLocal,
      shortcuts: shortcuts,
      loading: _thermalLoading,
      collapsed: _thermalPanelCollapsed,
      useMetricWind: context.units.isMetric,
      onModeChanged: (m) => unawaited(_setThermalDisplayMode(m)),
      onOffsetHoursChanged: _onThermalOffsetHoursChanged,
      onToggleCollapsed: () =>
          setState(() => _thermalPanelCollapsed = !_thermalPanelCollapsed),
    );
  }
}
