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
        await _syncThermalCameraFromMap();
        _scheduleThermalRebuild(immediate: true);
      }
    }());
  }

  Future<void> _toggleThermalsOverlay() async {
    final next = _thermalsEnabled
        ? ThermalDisplayMode.off
        : ThermalDisplayMode.animated;
    await _setThermalDisplayMode(next);
  }

  Future<void> _setThermalDisplayMode(ThermalDisplayMode mode) async {
    _thermalsToggledByUser = true;
    if (_thermalDisplayMode == mode) return;
    _thermalRebuildTimer?.cancel();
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

    if (mode == ThermalDisplayMode.off) {
      if (_standWindOverlayActive) {
        unawaited(_refreshStandWindCones());
      }
      return;
    }

    await _syncThermalCameraFromMap();
    _scheduleThermalRebuild(immediate: true);
  }

  Future<void> _syncThermalCameraFromMap() async {
    final map = _mapboxMap;
    if (map == null) return;
    try {
      final cam = await map.getCameraState();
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
    if (!_thermalsEnabled) return;
    _scheduleThermalRebuild();
  }

  void _onThermalOffsetHoursChanged(double hours) {
    final clamped = hours.clamp(0.0, ThermalModel.maxForecastHours);
    if ((clamped - _thermalForecastOffsetHours).abs() < 0.01) return;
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
    final gen = ++_thermalBuildGen;

    // Make sure we have the freshest camera state before computing.
    await _syncThermalCameraFromMap();
    if (!mounted || !_thermalsEnabled || gen != _thermalBuildGen) return;

    final cam = _thermalCamera.value;
    if (cam.zoom < ThermalModel.fadeOutZoom) {
      if (_thermalLoading) setState(() => _thermalLoading = false);
      return;
    }

    final size = MediaQuery.maybeOf(context)?.size ?? const Size(390, 844);
    final targetUtc = DateTime.now().toUtc().add(
      Duration(minutes: (_thermalForecastOffsetHours * 60.0).round()),
    );

    if (mounted) setState(() => _thermalLoading = true);

    // Fetch / reuse cached hourly forecast for the map centre.
    LocationWeather? weather = _thermalWeather;
    final needWeather = weather == null ||
        _approxKm(
              weather.latitude,
              weather.longitude,
              cam.centerLat,
              cam.centerLon,
            ) >
            5.0;
    if (needWeather) {
      final fetched = await LocationWeatherService.instance.fetch(
        cam.centerLat,
        cam.centerLon,
      );
      if (fetched != null) {
        weather = fetched;
        _thermalWeather = fetched;
      } else {
        // Offline graceful fallback: reuse stand/focus weather if available.
        weather ??= _standWindWeather ?? _focusWeather;
      }
    }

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
    );

    if (!mounted || !_thermalsEnabled || gen != _thermalBuildGen) return;

    setState(() {
      _thermalField = field;
      _thermalLoading = false;
    });

    // If stand scent cones are active, update them with the new wind+thermal field.
    if (_standWindOverlayActive) {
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
