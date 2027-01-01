part of 'map_screen.dart';

// ignore_for_file: invalid_use_of_protected_member, library_private_types_in_public_api

/// Point-to-point ballistics: a custom shooter origin → target, on top of the
/// default "long-press from my current location" flow.
///
/// [ShooterOriginCubit] holds the origin (GPS by default) and any pending map
/// pick. This extension draws the shooter pin, handles the pick taps, and
/// recomputes the active shot when the shooter or target changes.
extension _MapScreenShooterOrigin on _MapScreenState {
  /// Height of the collapsed right-hand Map Controls button (44px).
  double get _sideButtonsHeight => 44.0;

  ShooterOriginCubit get _originCubit => context.read<ShooterOriginCubit>();

  /// The shot currently shown on a Target Solution / Pattern card, if any.
  String? get _activeLineId {
    final sol = context.read<SolutionCubit>().state;
    if (sol is SolutionReady) return sol.lineId;
    final pat = context.read<ShotgunPatternCubit>().state;
    if (pat is PatternReady) return pat.lineId;
    return null;
  }

  /// Removes a shot line that never got a result (error computing it).
  void _discardLine(PolylineAnnotation? line, PointAnnotation? pin) {
    if (line != null) _lineManager?.delete(line);
    _untrack3dShotLine(line?.id);
    if (pin != null) _annotationManager?.delete(pin);
  }

  // ── Pick flow ─────────────────────────────────────────────────────

  /// Waits for the next map tap/long-press to set the shooter or move the
  /// target. When [lineId] is given, that shot is recomputed afterwards.
  void _beginPick(ShotPickMode mode, {String? lineId}) {
    _closeMapMenu();
    _pickLineId = lineId;
    // Any ordinary pick replaces a pending calculator two-point pick.
    _calcPickActive = false;
    _calcPickInput = null;
    _calcPickRifleId = null;
    _cancelPoiMove();
    _originCubit.startPick(mode);
  }

  /// Starts a two-point map pick (shooter, then target) that feeds the
  /// resulting range and inclination angle back into [BallisticCalculatorScreen].
  void _beginCalculatorTwoPointPick(
    BallisticCalcInput currentInput,
    String? rifleId,
  ) {
    _beginPick(ShotPickMode.shooter);
    _calcPickActive = true;
    _calcPickInput = currentInput;
    _calcPickRifleId = rifleId;
  }

  void _cancelPick() {
    _pickLineId = null;
    _calcPickActive = false;
    _calcPickInput = null;
    _calcPickRifleId = null;
    _originCubit.cancelPick();
  }

  /// Completes a pending pick at ([lat], [lon]).
  void _handleShotPick(double lat, double lon) {
    final cubit = _originCubit;
    final mode = cubit.state.pickMode;
    final lineId = _pickLineId;
    final ep = lineId != null ? _lineEndpoints[lineId] : null;
    switch (mode) {
      case ShotPickMode.none:
        return;
      case ShotPickMode.shooter:
        cubit.setCustom(lat, lon);
        if (_calcPickActive) {
          // Calculator two-point flow: now ask the user to tap the target.
          cubit.startPick(ShotPickMode.target);
        } else if (ep != null) {
          _pickLineId = null;
          _runShot(ep.tLat, ep.tLon, replacingLineId: lineId);
        } else {
          _pickLineId = null;
          _showOriginSnack(
            'Shooter point set. Long-press a target to calculate from here.',
          );
        }
      case ShotPickMode.target:
        _pickLineId = null;
        cubit.cancelPick();
        if (_calcPickActive) {
          final baseInput = _calcPickInput ?? const BallisticCalcInput();
          final rifleId = _calcPickRifleId;
          _calcPickActive = false;
          _calcPickInput = null;
          _calcPickRifleId = null;
          _completeCalculatorTwoPointPick(
            targetLat: lat,
            targetLon: lon,
            baseInput: baseInput,
            rifleId: rifleId,
          );
        } else {
          _runShot(lat, lon, replacingLineId: lineId);
        }
    }
  }

  /// Removes the pin and line drawn by the last calculator two-point pick.
  Future<void> _clearCalculatorPickDrawing() async {
    final pin = _calcPickPin;
    final line = _calcPickLine;
    _untrack3dShotLine(line?.id);
    _calcPickPin = null;
    _calcPickLine = null;
    try {
      if (pin != null) await _annotationManager?.delete(pin);
      if (line != null) await _lineManager?.delete(line);
    } catch (_) {
      // Style reloaded or annotation already gone.
    }
  }

  /// Draws shooter-to-target markers/line, computes horizontal/slant distance
  /// and elevation angle (when elevation data is available), and re-opens the
  /// Ballistic Calculator with those values pre-filled.
  Future<void> _completeCalculatorTwoPointPick({
    required double targetLat,
    required double targetLon,
    required BallisticCalcInput baseInput,
    required String? rifleId,
  }) async {
    final origin = _originCubit.state.resolve(_effectiveLat, _effectiveLon);
    if (origin == null) {
      if (mounted) {
        AppNotification.warning(context, 'Shooter point unavailable');
      }
      return;
    }
    final (shooterLat, shooterLon) = origin;

    // Draw target marker and line between shooter and target on the map.
    // Replace the drawing from any earlier calculator pick so unmanaged
    // pins and lines never pile up on the map.
    await _clearCalculatorPickDrawing();
    try {
      _calcPickPin = await _annotationManager?.create(
        PointAnnotationOptions(
          geometry: Point(coordinates: Position(targetLon, targetLat)),
          iconSize: 1.5,
          iconImage: 'marker-15',
        ),
      );
      _calcPickLine = await _lineManager?.create(
        PolylineAnnotationOptions(
          geometry: LineString(
            coordinates: [
              Position(shooterLon, shooterLat),
              Position(targetLon, targetLat),
            ],
          ),
          lineColor: Colors.orangeAccent.toARGB32(),
          lineWidth: 4.0,
        ),
      );
      _track3dShotLine(
        _calcPickLine,
        sLat: shooterLat,
        sLon: shooterLon,
        tLat: targetLat,
        tLon: targetLon,
        color: _MapScreenShotLine3d._shotLine3dOrange,
        width: 4.0,
      );
    } catch (_) {}

    final horizYds = haversineYards(shooterLat, shooterLon, targetLat, targetLon);
    double rangeYds = horizYds;
    double angleDeg = 0.0;
    double? shooterElevFt;

    try {
      final elevPair = await ElevationService().getElevationPairFeetOrNull(
        shooterLat,
        shooterLon,
        targetLat,
        targetLon,
      );
      if (elevPair != null) {
        final (sElev, tElev) = elevPair;
        shooterElevFt = sElev;
        final deltaFt = tElev - sElev;
        final horizFt = horizYds * 3.0;
        if (horizFt > 0) {
          rangeYds = math.sqrt(horizFt * horizFt + deltaFt * deltaFt) / 3.0;
          angleDeg = (math.atan2(deltaFt, horizFt) * 180.0 / math.pi).clamp(
            -60.0,
            60.0,
          );
        }
      }
    } catch (_) {
      // Elevation unavailable (offline/timeout): keep horizontal distance & 0° angle.
    }

    if (!mounted) return;
    final clampedYds = rangeYds.clamp(10.0, 4000.0);
    final updated = baseInput.copyWith(
      distanceYards: clampedYds,
      shotAngleDeg: double.parse(angleDeg.toStringAsFixed(1)),
      altitudeFt: shooterElevFt ?? baseInput.altitudeFt,
    );
    _openBallisticCalculator(
      initialInput: updated,
      initialRifleId: rifleId,
    );
  }

  /// Shooter becomes the target and the target becomes the shooter.
  void _swapShooterAndTarget(String? lineId) {
    final ep = lineId != null ? _lineEndpoints[lineId] : null;
    if (ep == null) return;
    _originCubit.setCustom(ep.tLat, ep.tLon);
    _runShot(ep.sLat, ep.sLon, replacingLineId: lineId);
  }

  /// Back to the current GPS location; recomputes the shot on screen, if any.
  void _useGpsOrigin({String? lineId}) {
    _pickLineId = null;
    _originCubit.useGps();
    final ep = lineId != null ? _lineEndpoints[lineId] : null;
    if (ep != null) _runShot(ep.tLat, ep.tLon, replacingLineId: lineId);
    _showOriginSnack('Using your current location');
  }

  void _showOriginSnack(
    String message, {
    AppNotificationKind kind = AppNotificationKind.info,
  }) {
    AppNotification.show(context, kind, message);
  }

  /// Reacts to origin changes: keeps the shooter pin in sync.
  void _onOriginChanged(ShooterOriginState state) {
    if (!mounted) return;
    _syncShooterPin();
  }

  // ── Shooter pin ───────────────────────────────────────────────────

  Future<void> _syncShooterPin() async {
    final st = _originCubit.state;
    final manager = _annotationManager;
    if (manager == null) return;
    final (double, double)? want =
        st.isCustom && _activityProfile.showBallistics
        ? (st.customLat!, st.customLon!)
        : null;
    if (want == _shooterPinAt && (want == null || _shooterPin != null)) return;

    final seq = ++_shooterPinSeq;
    final old = _shooterPin;
    _shooterPin = null;
    _shooterPinAt = want;
    if (old != null) await manager.delete(old);
    if (want == null) return;

    final pin = await manager.create(
      PointAnnotationOptions(
        geometry: Point(coordinates: Position(want.$2, want.$1)),
        iconImage: 'shooter-origin',
        iconSize: 0.8,
        iconAnchor: IconAnchor.CENTER,
        textField: 'Shooter',
        textSize: 12,
        textColor: Colors.white.toARGB32(),
        textHaloColor: Colors.black.toARGB32(),
        textHaloWidth: 1.5,
        textAnchor: TextAnchor.TOP,
        textOffset: [0.0, 1.6],
      ),
    );
    if (seq != _shooterPinSeq || !mounted) {
      await manager.delete(pin);
      return;
    }
    _shooterPin = pin;
  }

  Future<void> _registerShooterOriginIcon() async {
    const double s = 96;
    const int size = 96;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, const Rect.fromLTWH(0, 0, s, s));
    const center = Offset(s / 2, s / 2);
    canvas.drawCircle(center, 40, Paint()..color = Colors.teal);
    canvas.drawCircle(
      center,
      40,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4,
    );
    const icon = Icons.person_pin_circle;
    final tp = TextPainter(
      text: TextSpan(
        text: String.fromCharCode(icon.codePoint),
        style: TextStyle(
          fontSize: 44,
          fontFamily: icon.fontFamily,
          package: icon.fontPackage,
          color: Colors.white,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(
      canvas,
      Offset(center.dx - tp.width / 2, center.dy - tp.height / 2),
    );

    final img = await recorder.endRecording().toImage(size, size);
    final byteData = await img.toByteData(format: ui.ImageByteFormat.png);
    await _mapboxMap!.style.addStyleImage(
      'shooter-origin',
      2.0,
      MbxImage(width: size, height: size, data: byteData!.buffer.asUint8List()),
      false,
      [],
      [],
      null,
    );
  }

  // ── Map controls ──────────────────────────────────────────────────

  /// Side-bar button that opens the shooter position sheet.
  Widget _shooterButton() {
    return BlocBuilder<ShooterOriginCubit, ShooterOriginState>(
      builder: (context, st) {
        final active = st.isCustom || st.isPicking;
        return SizedBox(
          width: 44,
          height: 44,
          child: FloatingActionButton(
            key: const Key('shooter-origin-button'),
            heroTag: 'shooter_origin',
            mini: true,
            backgroundColor: active ? Colors.tealAccent : Colors.black87,
            onPressed: _openShooterSheet,
            child: Icon(
              st.isCustom
                  ? Icons.person_pin_circle
                  : Icons.person_pin_circle_outlined,
              color: active ? Colors.black : Colors.white,
              size: 20,
            ),
          ),
        );
      },
    );
  }

  void _openShooterSheet() {
    final lineId = _activeLineId;
    showToolbarSheet<void>(
      context,
      builder: (sheetContext) => ShooterOriginSheet(
        customOrigin: _originCubit.state.isCustom,
        onPickOnMap: () {
          Navigator.of(sheetContext).pop();
          _beginPick(ShotPickMode.shooter, lineId: lineId);
        },
        onUseGps: () {
          Navigator.of(sheetContext).pop();
          _closeMapMenu();
          _useGpsOrigin(lineId: lineId);
        },
      ),
    );
  }

  /// Instruction banner content while a shooter / target pick is pending.
  /// Rendered inside the unified top-of-map HUD stack so it never overlaps
  /// the compass or weather pills.
  Widget _shotPickBannerContent() {
    return BlocBuilder<ShooterOriginCubit, ShooterOriginState>(
      builder: (context, st) {
        if (!st.isPicking) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: kTopBannerGap),
          child: Center(
            child: ShotPickBanner(mode: st.pickMode, onCancel: _cancelPick),
          ),
        );
      },
    );
  }

  /// Computes ballistics from the shooter origin to ([lat], [lon]) and draws
  /// the shot line, target pin and label.
  ///
  /// The origin is the custom shooter point when one is set, otherwise the
  /// user's current location. When [replacingLineId] is given, that shot is
  /// removed first (used when moving the target / shooter or swapping).
  Future<void> _runShot(
    double lat,
    double lon, {
    String? replacingLineId,
  }) async {
    final point = Point(coordinates: Position(lon, lat));

    final originState = context.read<ShooterOriginCubit>().state;
    final origin = originState.resolve(_effectiveLat, _effectiveLon);
    final customOrigin = originState.isCustom;

    // Check we have a profile
    final profileState = context.read<ProfileCubit>().state;
    if (profileState is! ProfileLoaded) {
      AppNotification.warning(context, 'Create a profile first');
      return;
    }

    // Check we have a shooter origin (custom point or GPS)
    if (origin == null) {
      AppNotification.info(context, 'Waiting for GPS location...');
      return;
    }
    final (shooterLat, shooterLon) = origin;

    // Max range: refuse shots farther than the weapon's limit before the old
    // shot is replaced or a new pin / line is drawn and saved. Covers the
    // long-press (GPS or custom origin) flow and the point-to-point picks.
    final weaponType = profileState.profile.weaponType;
    final rangeYds = haversineYards(shooterLat, shooterLon, lat, lon);
    if (exceedsMaxRange(rangeYds, weaponType)) {
      final message = targetTooFarMessage(weaponType);
      if (profileState.profile is ShotgunSetup) {
        context.read<ShotgunPatternCubit>().showTooFar(message);
      } else {
        context.read<SolutionCubit>().showTooFar(message);
      }
      return;
    }

    if (replacingLineId != null) _deleteEntry(replacingLineId);

    // Shotgun profiles → compute pattern, drop pin & line like rifle
    if (profileState.profile is ShotgunSetup) {
      final setup = profileState.profile as ShotgunSetup;
      final distYds = haversineYards(shooterLat, shooterLon, lat, lon);
      final cubit = context.read<ShotgunPatternCubit>();

      // Drop pin at target
      final pin = await _annotationManager?.create(
        PointAnnotationOptions(
          geometry: point,
          iconSize: 1.5,
          iconImage: 'marker-15',
        ),
      );

      // Draw orange line from shooter to target
      final line = await _lineManager?.create(
        PolylineAnnotationOptions(
          geometry: LineString(
            coordinates: [Position(shooterLon, shooterLat), Position(lon, lat)],
          ),
          lineColor: Colors.orangeAccent.toARGB32(),
          lineWidth: 4.0,
        ),
      );
      _track3dShotLine(
        line,
        sLat: shooterLat,
        sLon: shooterLon,
        tLat: lat,
        tLon: lon,
        color: _MapScreenShotLine3d._shotLine3dOrange,
        width: 4.0,
      );

      // Compute pattern
      cubit.predict(
        setup: setup,
        distanceYards: distYds,
        shooterLat: shooterLat,
        shooterLon: shooterLon,
        targetLat: lat,
        targetLon: lon,
        lineId: line?.id,
        customOrigin: customOrigin,
      );

      // Store results when ready
      if (line != null) {
        final midLat = (shooterLat + lat) / 2;
        final midLon = (shooterLon + lon) / 2;
        late final StreamSubscription<ShotgunPatternState> sub;
        sub = cubit.stream.listen((state) {
          if (state is PatternReady) {
            _linePatterns[line.id] = (result: state.result, setup: setup);
            final r = state.result;
            final label =
                '${r.distanceYards.round()} yd / ${r.spreadDiameterInches.toStringAsFixed(0)}" spread';
            _labelManager
                ?.create(
                  PointAnnotationOptions(
                    geometry: Point(coordinates: Position(midLon, midLat)),
                    textField: label,
                    textSize: 13,
                    textColor: Colors.white.toARGB32(),
                    textHaloColor: Colors.black.toARGB32(),
                    textHaloWidth: 1.5,
                    textAnchor: TextAnchor.CENTER,
                    iconSize: 0,
                  ),
                )
                .then((labelAnnotation) {
                  _annotationGroups[line.id] = _AnnotationGroup(
                    line: line,
                    pin: pin,
                    label: labelAnnotation,
                  );
                  _labelToLine[labelAnnotation.id] = line.id;
                  _lineEndpoints[line.id] = (
                    sLat: shooterLat,
                    sLon: shooterLon,
                    tLat: lat,
                    tLon: lon,
                  );
                  if (customOrigin) _customOriginLines.add(line.id);
                });
            _lineService.save(
              SavedLine(
                id: line.id,
                type: SavedLineType.shotgun,
                profileId: setup.id,
                shooterLat: shooterLat,
                shooterLon: shooterLon,
                targetLat: lat,
                targetLon: lon,
                pattern: state.result,
                customOrigin: customOrigin,
              ),
            );
            sub.cancel();
          } else if (state is PatternError) {
            _discardLine(line, pin);
            sub.cancel();
          }
        });
      }
      return;
    }

    // Drop pin on map
    final cubit = context.read<SolutionCubit>();
    final pin = await _annotationManager?.create(
      PointAnnotationOptions(
        geometry: point,
        iconSize: 1.5,
        iconImage: 'marker-15',
      ),
    );

    // Draw red line from user to target
    final line = await _lineManager?.create(
      PolylineAnnotationOptions(
        geometry: LineString(
          coordinates: [Position(shooterLon, shooterLat), Position(lon, lat)],
        ),
        lineColor: Colors.red.toARGB32(),
        lineWidth: 6.0,
      ),
    );
    _track3dShotLine(
      line,
      sLat: shooterLat,
      sLon: shooterLon,
      tLat: lat,
      tLon: lon,
      color: _MapScreenShotLine3d._shotLine3dRed,
      width: 6.0,
    );

    // Compute solution
    if (!mounted) return;
    final isPro = context.read<SubscriptionCubit>().isPro;
    final hasManualWeather =
        _manualTempF != null ||
        _manualPressureInHg != null ||
        _manualHumidity != null;
    cubit.compute(
      profile: profileState.profile as RifleProfile,
      shooterLat: shooterLat,
      shooterLon: shooterLon,
      targetLat: lat,
      targetLon: lon,
      lineId: line?.id,
      customOrigin: customOrigin,
      windSpeedMph: _windEnabled ? _windSpeedMph : 0,
      windDirectionDeg: _windEnabled ? _windBearingDeg : 0,
      skipWeatherApi: !isPro,
      manualWeather: (!isPro && hasManualWeather)
          ? WeatherData(
              temperatureF: _manualTempF ?? 59.0,
              pressureInHg: _manualPressureInHg ?? 29.92,
              humidityPercent: _manualHumidity ?? 50.0,
              windSpeedMph: _windEnabled ? _windSpeedMph : 0,
              windDirectionDeg: _windEnabled ? _windBearingDeg : 0,
              source: WeatherSource.estimated,
            )
          : null,
    );

    // Map the result to this line when it arrives
    if (line != null) {
      final midLat = (shooterLat + lat) / 2;
      final midLon = (shooterLon + lon) / 2;
      late final StreamSubscription<SolutionState> sub;
      sub = cubit.stream.listen((state) {
        if (state is SolutionReady) {
          _lineSolutions[line.id] = state.solution;
          final s = state.solution;
          final label =
              '${s.rangeYards.round()} / ${s.dropMoa.abs().toStringAsFixed(1)} / ${s.windDriftMoa.abs().toStringAsFixed(1)}';
          _labelManager
              ?.create(
                PointAnnotationOptions(
                  geometry: Point(coordinates: Position(midLon, midLat)),
                  textField: label,
                  textSize: 13,
                  textColor: Colors.white.toARGB32(),
                  textHaloColor: Colors.black.toARGB32(),
                  textHaloWidth: 1.5,
                  textAnchor: TextAnchor.CENTER,
                  iconSize: 0,
                ),
              )
              .then((labelAnnotation) {
                _annotationGroups[line.id] = _AnnotationGroup(
                  line: line,
                  pin: pin,
                  label: labelAnnotation,
                );
                _labelToLine[labelAnnotation.id] = line.id;
                _lineEndpoints[line.id] = (
                  sLat: shooterLat,
                  sLon: shooterLon,
                  tLat: lat,
                  tLon: lon,
                );
                if (customOrigin) _customOriginLines.add(line.id);
              });
          _lineService.save(
            SavedLine(
              id: line.id,
              type: SavedLineType.rifle,
              profileId: profileState.profile.id,
              shooterLat: shooterLat,
              shooterLon: shooterLon,
              targetLat: lat,
              targetLon: lon,
              solution: state.solution,
              customOrigin: customOrigin,
            ),
          );
          sub.cancel();
        } else if (state is SolutionError) {
          _discardLine(line, pin);
          sub.cancel();
        }
      });
    }
  }
}
