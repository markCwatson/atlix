part of 'map_screen.dart';

// ignore_for_file: invalid_use_of_protected_member, library_private_types_in_public_api

/// Compass cardinal/intercardinal label for a meteorological bearing.
String _compassLabel(double deg) => WeatherProfile.compassLabel(deg);

/// Wind / weather methods for [_MapScreenState].
extension _MapScreenWeather on _MapScreenState {
  /// Manual wind & weather entry dialog (available to all users).
  void _showManualWindEntry() {
    double speed = _windEnabled ? _windSpeedMph : 0;
    double direction = _windEnabled ? _windBearingDeg : 0;
    final speedController = TextEditingController(
      text: speed > 0 ? speed.round().toString() : '',
    );
    final dirController = TextEditingController(
      text: direction > 0 ? direction.round().toString() : '',
    );
    final tempController = TextEditingController(
      text: _manualTempF != null ? _manualTempF!.round().toString() : '',
    );
    final pressureController = TextEditingController(
      text: _manualPressureInHg != null
          ? _manualPressureInHg!.toStringAsFixed(2)
          : '',
    );
    final humidityController = TextEditingController(
      text: _manualHumidity != null ? _manualHumidity!.round().toString() : '',
    );

    showDialog<void>(
      context: context,
      builder: (ctx) {
        String? selectedCardinal;
        bool showWeather =
            _manualTempF != null ||
            _manualPressureInHg != null ||
            _manualHumidity != null;
        return StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            backgroundColor: Colors.grey[850],
            title: const Text(
              'Enter Conditions',
              style: TextStyle(color: Colors.white),
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: speedController,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    style: const TextStyle(color: Colors.white),
                    decoration: const InputDecoration(
                      labelText: 'Wind Speed (mph)',
                      labelStyle: TextStyle(color: Colors.white54),
                      enabledBorder: UnderlineInputBorder(
                        borderSide: BorderSide(color: Colors.white24),
                      ),
                      focusedBorder: UnderlineInputBorder(
                        borderSide: BorderSide(color: Colors.orangeAccent),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: dirController,
                    keyboardType: TextInputType.number,
                    style: const TextStyle(color: Colors.white),
                    decoration: const InputDecoration(
                      labelText: 'Wind FROM direction (0–360°)',
                      labelStyle: TextStyle(color: Colors.white54),
                      enabledBorder: UnderlineInputBorder(
                        borderSide: BorderSide(color: Colors.white24),
                      ),
                      focusedBorder: UnderlineInputBorder(
                        borderSide: BorderSide(color: Colors.orangeAccent),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final entry in {
                        'N': 0.0,
                        'NE': 45.0,
                        'E': 90.0,
                        'SE': 135.0,
                        'S': 180.0,
                        'SW': 225.0,
                        'W': 270.0,
                        'NW': 315.0,
                      }.entries)
                        ChoiceChip(
                          label: Text(entry.key),
                          selected: selectedCardinal == entry.key,
                          selectedColor: Colors.orangeAccent,
                          backgroundColor: Colors.grey[700],
                          labelStyle: TextStyle(
                            color: selectedCardinal == entry.key
                                ? Colors.black
                                : Colors.white70,
                            fontSize: 12,
                          ),
                          onSelected: (_) {
                            setDialogState(() {
                              selectedCardinal = entry.key;
                              dirController.text = entry.value
                                  .round()
                                  .toString();
                            });
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  GestureDetector(
                    onTap: () =>
                        setDialogState(() => showWeather = !showWeather),
                    child: Row(
                      children: [
                        Icon(
                          showWeather ? Icons.expand_less : Icons.expand_more,
                          color: Colors.white54,
                          size: 20,
                        ),
                        const SizedBox(width: 4),
                        const Text(
                          'Weather Conditions',
                          style: TextStyle(color: Colors.white54, fontSize: 13),
                        ),
                      ],
                    ),
                  ),
                  if (showWeather) ...[
                    const SizedBox(height: 12),
                    TextField(
                      controller: tempController,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                        signed: true,
                      ),
                      style: const TextStyle(color: Colors.white),
                      decoration: const InputDecoration(
                        labelText: 'Temperature (°F)',
                        hintText: '59',
                        hintStyle: TextStyle(color: Colors.white24),
                        labelStyle: TextStyle(color: Colors.white54),
                        enabledBorder: UnderlineInputBorder(
                          borderSide: BorderSide(color: Colors.white24),
                        ),
                        focusedBorder: UnderlineInputBorder(
                          borderSide: BorderSide(color: Colors.orangeAccent),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: pressureController,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      style: const TextStyle(color: Colors.white),
                      decoration: const InputDecoration(
                        labelText: 'Station Pressure (inHg)',
                        helperText: 'Absolute station pressure',
                        helperStyle: TextStyle(
                          color: Colors.white38,
                          fontSize: 11,
                        ),
                        hintText: '29.92',
                        hintStyle: TextStyle(color: Colors.white24),
                        labelStyle: TextStyle(color: Colors.white54),
                        enabledBorder: UnderlineInputBorder(
                          borderSide: BorderSide(color: Colors.white24),
                        ),
                        focusedBorder: UnderlineInputBorder(
                          borderSide: BorderSide(color: Colors.orangeAccent),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: humidityController,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      style: const TextStyle(color: Colors.white),
                      decoration: const InputDecoration(
                        labelText: 'Humidity (%)',
                        hintText: '50',
                        hintStyle: TextStyle(color: Colors.white24),
                        labelStyle: TextStyle(color: Colors.white54),
                        enabledBorder: UnderlineInputBorder(
                          borderSide: BorderSide(color: Colors.white24),
                        ),
                        focusedBorder: UnderlineInputBorder(
                          borderSide: BorderSide(color: Colors.orangeAccent),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text(
                  'Cancel',
                  style: TextStyle(color: Colors.white54),
                ),
              ),
              TextButton(
                onPressed: () {
                  final s = double.tryParse(speedController.text) ?? 0;
                  final d = double.tryParse(dirController.text) ?? 0;
                  final t = double.tryParse(tempController.text);
                  final p = double.tryParse(pressureController.text);
                  final h = double.tryParse(humidityController.text);
                  Navigator.pop(ctx);
                  _applyManualWind(
                    s,
                    d % 360,
                    tempF: t,
                    pressureInHg: p,
                    humidity: h,
                  );
                },
                child: const Text(
                  'Apply',
                  style: TextStyle(color: Colors.orangeAccent),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  /// Apply manually entered wind & weather (no animation).
  void _applyManualWind(
    double speedMph,
    double directionDeg, {
    double? tempF,
    double? pressureInHg,
    double? humidity,
  }) {
    setState(() {
      _windSpeedMph = speedMph;
      _windBearingDeg = directionDeg;
      _windEnabled = true;
      _windManual = true;
      _windField = null; // no animation for manual entry
      _manualTempF = tempF;
      _manualPressureInHg = pressureInHg;
      _manualHumidity = humidity;
    });
  }

  /// "Now — Current Location" flow: fetch weather at GPS position.
  Future<void> _fetchWindNow({
    required bool useGps,
    double? lat,
    double? lon,
  }) async {
    if (!context.read<SubscriptionCubit>().isPro) return;
    final targetLat = useGps ? _effectiveLat : lat;
    final targetLon = useGps ? _effectiveLon : lon;

    if (targetLat == null || targetLon == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Waiting for GPS location...'),
          backgroundColor: Colors.orange,
        ),
      );
      return;
    }

    setState(() => _windLoading = true);
    try {
      final weather = await WeatherService().fetchWeather(targetLat, targetLon);
      if (!mounted) return;

      if (weather.source == WeatherSource.estimated) {
        setState(() => _windLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Offline: No network connection. Use manual wind entry or saved profiles in the field.',
            ),
            backgroundColor: Colors.orange,
          ),
        );
        return;
      }

      final speedKmh = mphToKmh(weather.windSpeedMph);
      setState(() {
        _windSpeedMph = weather.windSpeedMph;
        _windBearingDeg = weather.windDirectionDeg;
        _windField = UniformWindField(
          WindVector(speedKmh: speedKmh, bearingDeg: weather.windDirectionDeg),
        );
        _windEnabled = true;
        _windLoading = false;
        _windForecastTime = null;
      });
      _syncCamera();
      // Auto-save as a profile
      _autoSaveProfile(
        targetLat,
        targetLon,
        weather.windSpeedMph,
        weather.windDirectionDeg,
        DateTime.now(),
      );
    } catch (_) {
      if (!mounted) return;
      setState(() => _windLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Offline: Could not connect to weather service. Use manual wind entry or saved profiles.',
          ),
          backgroundColor: Colors.orange,
        ),
      );
    }
  }

  /// Fetch forecast wind for "Later" flow.
  Future<void> _fetchWindForecast(
    double lat,
    double lon,
    DateTime targetUtc,
  ) async {
    if (!context.read<SubscriptionCubit>().isPro) return;
    setState(() => _windLoading = true);
    try {
      final result = await WeatherService().fetchWindForecast(
        lat,
        lon,
        targetUtc,
      );
      if (!mounted) return;
      if (result == null) throw Exception('forecast unavailable');

      final speedKmh = mphToKmh(result.speedMph);
      setState(() {
        _windSpeedMph = result.speedMph;
        _windBearingDeg = result.directionDeg;
        _windField = UniformWindField(
          WindVector(speedKmh: speedKmh, bearingDeg: result.directionDeg),
        );
        _windEnabled = true;
        _windLoading = false;
        _windForecastTime = targetUtc;
      });
      _syncCamera();
      _autoSaveProfile(
        lat,
        lon,
        result.speedMph,
        result.directionDeg,
        targetUtc,
      );
    } catch (_) {
      if (!mounted) return;
      setState(() => _windLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Offline: Forecast wind requires an active internet connection.',
          ),
          backgroundColor: Colors.orange,
        ),
      );
    }
  }

  /// Apply a saved weather profile directly (offline).
  void _applyWindProfile(WeatherProfile p) {
    final speedKmh = mphToKmh(p.windSpeedMph);
    setState(() {
      _windSpeedMph = p.windSpeedMph;
      _windBearingDeg = p.windDirectionDeg;
      _windField = UniformWindField(
        WindVector(speedKmh: speedKmh, bearingDeg: p.windDirectionDeg),
      );
      _windEnabled = true;
      _windForecastTime = null;
    });
    _syncCamera();
  }

  /// Auto-save the current wind fetch as a WeatherProfile.
  Future<void> _autoSaveProfile(
    double lat,
    double lon,
    double speedMph,
    double dirDeg,
    DateTime target,
  ) async {
    final label =
        '${_compassLabel(dirDeg)} ${speedMph.round()} mph — '
        '${target.month}/${target.day} ${target.hour}:${target.minute.toString().padLeft(2, '0')}';
    final profile = WeatherProfile(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      label: label,
      latitude: lat,
      longitude: lon,
      windSpeedMph: speedMph,
      windDirectionDeg: dirDeg,
      targetTime: target,
      fetchedAt: DateTime.now(),
    );
    await _weatherProfileService.save(profile);
  }

  /// Enter "pick location" mode. User taps the map to choose a wind location.
  void _startLocationPick({DateTime? forecastTime}) {
    if (!context.read<SubscriptionCubit>().isPro) return;
    setState(() {
      _windPickLocation = true;
      _windForecastTime = forecastTime;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Tap a location on the map'),
        backgroundColor: Colors.orangeAccent,
        duration: Duration(seconds: 3),
      ),
    );
  }

  /// Handle a map tap when in location-pick mode.
  void _handleWindLocationPick(double lat, double lon) {
    setState(() => _windPickLocation = false);
    if (_windForecastTime != null) {
      _fetchWindForecast(lat, lon, _windForecastTime!);
    } else {
      _fetchWindNow(useGps: false, lat: lat, lon: lon);
    }
  }

  /// Pick a future date + time for the "Later" flow.
  Future<void> _pickForecastDateTime() async {
    if (!context.read<SubscriptionCubit>().isPro) return;
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: now,
      firstDate: now,
      lastDate: now.add(const Duration(days: 7)),
      builder: (ctx, child) => Theme(
        data: ThemeData.dark().copyWith(
          colorScheme: const ColorScheme.dark(
            primary: Colors.orangeAccent,
            surface: Color(0xFF1E1E1E),
          ),
        ),
        child: child!,
      ),
    );
    if (date == null || !mounted) return;

    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(now.add(const Duration(hours: 1))),
      builder: (ctx, child) => Theme(
        data: ThemeData.dark().copyWith(
          colorScheme: const ColorScheme.dark(
            primary: Colors.orangeAccent,
            surface: Color(0xFF1E1E1E),
          ),
        ),
        child: child!,
      ),
    );
    if (time == null || !mounted) return;

    final target = DateTime(
      date.year,
      date.month,
      date.day,
      time.hour,
      time.minute,
    ).toUtc();
    _startLocationPick(forecastTime: target);
  }

  void _openSavedWeather() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) =>
            SavedWeatherScreen(onApply: (p) => _applyWindProfile(p)),
      ),
    );
  }

  // ── Location weather: top-right pill + sheet ─────────────────────────

  /// Show the top-right pill when we have live weather for the map focus,
  /// or when ballistics wind (manual / overlay) is active.
  bool get _showWeatherPill => _focusWeather != null || _windEnabled;

  /// Debounced refresh of the pill after the camera settles.
  void _scheduleFocusWeather() {
    _focusWeatherTimer?.cancel();
    _focusWeatherTimer = Timer(
      const Duration(milliseconds: 800),
      _refreshFocusWeather,
    );
  }

  Future<(double, double)?> _mapFocus() async {
    try {
      final cam = await _mapboxMap?.getCameraState();
      if (cam != null) {
        return (
          cam.center.coordinates.lat.toDouble(),
          cam.center.coordinates.lng.toDouble(),
        );
      }
    } catch (_) {}
    final lat = _effectiveLat;
    final lon = _effectiveLon;
    return lat == null || lon == null ? _focusCenter : (lat, lon);
  }

  Future<void> _refreshFocusWeather() async {
    if (!mounted || _mapboxMap == null) return;
    final focus = await _mapFocus();
    if (focus == null || !mounted) return;
    _focusCenter = focus;
    final w = await LocationWeatherService.instance.fetch(focus.$1, focus.$2);
    // Ignore stale results if the map moved on meanwhile.
    if (!mounted || _focusCenter != focus) return;
    if (w != _focusWeather) setState(() => _focusWeather = w);
  }

  /// Compact pill: `[icon] 32°F · 11 N` (+ ✎ for manual wind), in the
  /// user's temperature and speed units (e.g. `0°C · 18 N`).
  Widget _weatherPill() {
    final w = _focusWeather;
    final units = context.units;
    // Manual / overlay wind drives ballistics, so it wins over focus wind.
    final useBallisticWind = _windEnabled && (_windManual || w == null);
    final speed = useBallisticWind ? _windSpeedMph : w!.current.windSpeedMph;
    final dir = useBallisticWind
        ? _windBearingDeg
        : w!.current.windDirectionDeg;
    final parts = <String>[
      if (w != null) units.temperatureFromF(w.current.temperatureF),
      '${units.speedValueFromMph(speed).round()} ${_compassLabel(dir)}${_windManual && _windEnabled ? ' ✎' : ''}',
    ];
    return GestureDetector(
      key: const ValueKey('weather-pill'),
      onTap: _openLocationWeatherAtFocus,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: Colors.black87,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (w != null)
              Icon(
                w.current.condition.icon,
                color: Colors.orangeAccent,
                size: 14,
              )
            else
              WindArrow(directionDeg: dir, size: 13),
            const SizedBox(width: 5),
            Text(
              parts.join(' · '),
              style: const TextStyle(color: Colors.white, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }

  /// Opens the weather sheet for wherever the map is focused.
  Future<void> _openLocationWeatherAtFocus() async {
    final focus = await _mapFocus();
    if (!mounted) return;
    if (focus == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Waiting for the map to load...'),
          backgroundColor: Colors.orange,
        ),
      );
      return;
    }
    _openLocationWeather(focus.$1, focus.$2);
  }

  /// Location Weather Sheet for [lat]/[lon] (map focus, picked spot or pin).
  void _openLocationWeather(double lat, double lon, {String? title}) {
    final subs = context.read<SubscriptionCubit>();
    LocationWeatherSheet.show(
      context,
      builder: (ctx) => BlocBuilder<SubscriptionCubit, SubscriptionState>(
        bloc: subs,
        builder: (ctx, state) => LocationWeatherSheet(
          latitude: lat,
          longitude: lon,
          title: title,
          isPro: state is SubscriptionPro,
          windOverlayActive: _windEnabled && _windField != null,
          manualWindActive: _windEnabled && _windManual,
          onUpgrade: () => _showUpgradeSheet(context),
          onWindOverlayChanged: (on, w) =>
              on ? _enableWindOverlayAt(lat, lon, w) : _clearWind(),
          onManualWind: _showManualWindEntry,
          onClearManualWind: _clearWind,
          onSavedProfiles: _openSavedWeather,
          onForecastTime: _pickForecastDateTime,
          onPickOnMap: _startWeatherPick,
        ),
      ),
    );
  }

  /// Animated wind overlay (Pro) from a spot's current wind.
  void _enableWindOverlayAt(double lat, double lon, LocationWeather? w) {
    if (!context.read<SubscriptionCubit>().isPro) {
      _showUpgradeSheet(context);
      return;
    }
    if (w == null) {
      _fetchWindNow(useGps: false, lat: lat, lon: lon);
      return;
    }
    final speed = w.current.windSpeedMph;
    final dir = w.current.windDirectionDeg;
    setState(() {
      _windSpeedMph = speed;
      _windBearingDeg = dir;
      _windField = UniformWindField(
        WindVector(speedKmh: mphToKmh(speed), bearingDeg: dir),
      );
      _windEnabled = true;
      _windManual = false;
      _windForecastTime = null;
    });
    _syncCamera();
    _autoSaveProfile(lat, lon, speed, dir, DateTime.now());
  }

  /// Turns off ballistics wind (overlay or manual).
  void _clearWind() {
    setState(() {
      _windEnabled = false;
      _windField = null;
      _windManual = false;
      _windForecastTime = null;
    });
  }

  /// "Pick on map" (free): next map tap opens the weather sheet there.
  void _startWeatherPick() {
    setState(() {
      _weatherPickLocation = true;
      _windPickLocation = false;
    });
  }

  void _handleWeatherLocationPick(double lat, double lon) {
    setState(() => _weatherPickLocation = false);
    _openLocationWeather(lat, lon);
  }

  /// Left-sidebar Weather button (was the wind button).
  Widget _weatherButton() {
    final overlayOn = _windEnabled && _windField != null;
    return SizedBox(
      width: 44,
      height: 44,
      child: FloatingActionButton(
        heroTag: 'weather',
        mini: true,
        tooltip: 'Weather',
        backgroundColor: overlayOn ? Colors.orangeAccent : Colors.black87,
        onPressed: _openLocationWeatherAtFocus,
        child: _windLoading
            ? const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Colors.orangeAccent,
                ),
              )
            : Icon(
                Icons.wb_cloudy_outlined,
                color: overlayOn ? Colors.black : Colors.white,
                size: 20,
              ),
      ),
    );
  }
}
