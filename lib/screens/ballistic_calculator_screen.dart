import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:geolocator/geolocator.dart';

import '../ballistics/conversions.dart';
import '../ballistics/solver.dart';
import '../ballistics/standalone_calculator.dart';
import '../blocs/profile_cubit.dart';
import '../blocs/shotgun_pattern_cubit.dart';
import '../blocs/subscription_cubit.dart';
import '../blocs/units_cubit.dart';
import '../models/hunting_spot.dart';
import '../models/rifle_profile.dart';
import '../models/unit_system.dart';
import '../models/weather_data.dart';
import '../services/hunting_spot_service.dart';
import '../services/units.dart';
import '../services/weather_service.dart';
import '../widgets/app_notification.dart';
import '../widgets/stands/hunting_spot_pickers.dart';
import 'profile_list_screen.dart';
import 'profile_screen.dart';

/// Callback signature for fetching live weather (injectable for tests).
typedef WeatherFetcher = Future<WeatherData> Function(double lat, double lon);

/// Standalone Ballistic Calculator screen — completely free for all users.
///
/// Uses the exact same [BallisticSolver] engine as the map mode, allowing
/// hunters and shooters to enter range, angle, wind, and atmospheric data
/// directly without picking points on the map.
class BallisticCalculatorScreen extends StatefulWidget {
  /// Optional coordinates (e.g. from the map's current GPS/focus) used when
  /// the user taps "Use Live Weather".
  final double? initialLat;
  final double? initialLon;

  /// Optional weather fetcher override for testing.
  final WeatherFetcher? weatherFetcher;

  /// Optional initial calculator input (e.g. when opened from a map shot).
  final BallisticCalcInput? initialInput;

  /// Optional rifle profile id to pre-select (e.g. the rifle used on the map).
  final String? initialRifleId;

  /// Optional callback to pick shooter and target points on the map and return
  /// to the calculator with the computed range and elevation angle.
  final void Function(BallisticCalcInput currentInput, String? selectedRifleId)?
      onPickOnMap;

  /// When set (opened from a hunting spot card's "New shot"), "Save to
  /// Hunting Spot" saves straight to this spot without the spot picker, and
  /// records the stand as the shooter position.
  final String? directSaveSpotId;
  final String? directSaveSpotName;
  final double? directSaveShooterLat;
  final double? directSaveShooterLon;

  const BallisticCalculatorScreen({
    super.key,
    this.initialLat,
    this.initialLon,
    this.weatherFetcher,
    this.initialInput,
    this.initialRifleId,
    this.onPickOnMap,
    this.directSaveSpotId,
    this.directSaveSpotName,
    this.directSaveShooterLat,
    this.directSaveShooterLon,
  });

  @override
  State<BallisticCalculatorScreen> createState() =>
      _BallisticCalculatorScreenState();
}

class _BallisticCalculatorScreenState extends State<BallisticCalculatorScreen> {
  static final RifleProfile _sampleRifle = RifleProfile.default308();

  late BallisticCalcInput _input;
  ScopeUnit _scopeUnit = ScopeUnit.moa;
  String? _selectedRifleId;
  int _rangeCardStep = 100;
  bool _atmoExpanded = false;
  bool _loadingWeather = false;

  late final TextEditingController _distCtrl;
  late final TextEditingController _angleCtrl;
  late final TextEditingController _windSpeedCtrl;
  late final TextEditingController _tempCtrl;
  late final TextEditingController _pressureCtrl;
  late final TextEditingController _humidityCtrl;
  late final TextEditingController _altitudeCtrl;

  Units _lastUnits = Units.imperial;
  bool _didInitUnits = false;

  // Memoized range card to avoid recomputing on every unrelated UI rebuild.
  List<RangeCardRow>? _cachedRangeCard;
  Object? _cachedRangeCardKey;

  @override
  void initState() {
    super.initState();
    _input = widget.initialInput ?? const BallisticCalcInput();
    _selectedRifleId = widget.initialRifleId;
    _distCtrl = TextEditingController();
    _angleCtrl = TextEditingController();
    _windSpeedCtrl = TextEditingController();
    _tempCtrl = TextEditingController();
    _pressureCtrl = TextEditingController();
    _humidityCtrl = TextEditingController();
    _altitudeCtrl = TextEditingController();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final units = context.read<UnitsCubit>().state;
    if (!_didInitUnits || units != _lastUnits) {
      _lastUnits = units;
      _didInitUnits = true;
      _syncControllersFromInput(units);
    }
  }

  @override
  void dispose() {
    _distCtrl.dispose();
    _angleCtrl.dispose();
    _windSpeedCtrl.dispose();
    _tempCtrl.dispose();
    _pressureCtrl.dispose();
    _humidityCtrl.dispose();
    _altitudeCtrl.dispose();
    super.dispose();
  }

  void _syncControllersFromInput(Units units) {
    final metric = units.isMetric;
    final distVal = metric
        ? yardsToMetersExact(_input.distanceYards)
        : _input.distanceYards;
    _distCtrl.text = distVal.round().toString();
    _angleCtrl.text = _input.shotAngleDeg == _input.shotAngleDeg.roundToDouble()
        ? _input.shotAngleDeg.round().toString()
        : _input.shotAngleDeg.toStringAsFixed(1);
    final windVal = units.speedValueFromMph(_input.windSpeedMph);
    _windSpeedCtrl.text = windVal == windVal.roundToDouble()
        ? windVal.round().toString()
        : windVal.toStringAsFixed(1);
    final tempVal = units.temperatureValueFromF(_input.temperatureF);
    _tempCtrl.text = tempVal.round().toString();
    final pressVal = metric
        ? Units.inHgToHpa(_input.pressureInHg)
        : _input.pressureInHg;
    _pressureCtrl.text = metric
        ? pressVal.round().toString()
        : pressVal.toStringAsFixed(2);
    _humidityCtrl.text = _input.humidityPercent.round().toString();
    final altVal = metric
        ? feetToMeters(_input.altitudeFt)
        : _input.altitudeFt;
    _altitudeCtrl.text = altVal.round().toString();
  }

  void _updateInput(
    BallisticCalcInput next, {
    bool syncControllers = false,
  }) {
    setState(() {
      _input = next;
      if (syncControllers) {
        _syncControllersFromInput(_lastUnits);
      }
    });
  }

  ({RifleProfile rifle, int? profileIndex, bool isSample, List<RifleProfile> rifles})
  _resolveRifle(ProfileState profileState) {
    if (profileState is! ProfileLoaded) {
      return (
        rifle: _sampleRifle,
        profileIndex: null,
        isSample: true,
        rifles: const [],
      );
    }

    final rifles = profileState.profiles.whereType<RifleProfile>().toList();
    if (rifles.isEmpty) {
      return (
        rifle: _sampleRifle,
        profileIndex: null,
        isSample: true,
        rifles: const [],
      );
    }

    RifleProfile selected;
    if (_selectedRifleId != null) {
      selected = rifles.firstWhere(
        (r) => r.id == _selectedRifleId,
        orElse: () => _defaultSavedRifle(profileState, rifles),
      );
    } else {
      selected = _defaultSavedRifle(profileState, rifles);
    }

    final idx = profileState.profiles.indexWhere((p) => p.id == selected.id);
    return (
      rifle: selected,
      profileIndex: idx >= 0 ? idx : null,
      isSample: false,
      rifles: rifles,
    );
  }

  RifleProfile _defaultSavedRifle(
    ProfileLoaded state,
    List<RifleProfile> rifles,
  ) {
    final active = state.profile;
    if (active is RifleProfile) return active;
    return rifles.first;
  }

  List<RangeCardRow> _getRangeCard(RifleProfile rifle, bool metric) {
    final key = Object.hash(
      rifle,
      _input.shotAngleDeg,
      _input.windSpeedMph,
      _input.windClockDeg,
      _input.temperatureF,
      _input.pressureInHg,
      _input.humidityPercent,
      _input.altitudeFt,
      metric,
      _rangeCardStep,
    );
    if (_cachedRangeCardKey != key || _cachedRangeCard == null) {
      _cachedRangeCardKey = key;
      _cachedRangeCard = StandaloneBallisticCalculator.computeRangeCard(
        profile: rifle,
        input: _input,
        metric: metric,
        minRange: 100,
        maxRange: 1000,
        step: _rangeCardStep,
      );
    }
    return _cachedRangeCard!;
  }

  Future<void> _fetchLiveWeather() async {
    if (_loadingWeather) return;
    setState(() => _loadingWeather = true);
    try {
      double? lat = widget.initialLat;
      double? lon = widget.initialLon;

      if (lat == null || lon == null) {
        try {
          final last = await Geolocator.getLastKnownPosition();
          if (last != null) {
            lat = last.latitude;
            lon = last.longitude;
          }
        } catch (_) {
          // Location unavailable on this platform or permission not granted.
        }
      }

      if (lat == null || lon == null) {
        if (mounted) {
          AppNotification.warning(
            context,
            'Location unavailable — enter weather manually',
          );
        }
        return;
      }

      final fetcher = widget.weatherFetcher ?? WeatherService().fetchWeather;
      final weather = await fetcher(lat, lon);
      if (!mounted) return;

      if (weather.source == WeatherSource.live) {
        _updateInput(_input.withLiveWeather(weather), syncControllers: true);
        AppNotification.success(context, 'Loaded live local weather');
      } else {
        AppNotification.warning(
          context,
          'Could not reach weather service — keeping current values',
        );
      }
    } catch (_) {
      if (mounted) {
        AppNotification.warning(
          context,
          'Could not fetch live weather — keeping current values',
        );
      }
    } finally {
      if (mounted) setState(() => _loadingWeather = false);
    }
  }

  void _resetIcaoAtmosphere() {
    _updateInput(
      _input.copyWith(
        temperatureF: 59.0,
        pressureInHg: 29.92,
        humidityPercent: 50.0,
        altitudeFt: 0.0,
        atmoSource: AtmoSource.icao,
      ),
      syncControllers: true,
    );
  }

  void _openCreateRifle(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => MultiBlocProvider(
          providers: [
            BlocProvider.value(value: context.read<ProfileCubit>()),
            BlocProvider.value(value: context.read<SubscriptionCubit>()),
            BlocProvider.value(value: context.read<ShotgunPatternCubit>()),
          ],
          child: const ProfileScreen(),
        ),
      ),
    );
  }

  void _openEditRifle(
    BuildContext context,
    RifleProfile rifle,
    int index,
  ) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => MultiBlocProvider(
          providers: [
            BlocProvider.value(value: context.read<ProfileCubit>()),
            BlocProvider.value(value: context.read<SubscriptionCubit>()),
            BlocProvider.value(value: context.read<ShotgunPatternCubit>()),
          ],
          child: ProfileScreen(editProfile: rifle, editIndex: index),
        ),
      ),
    );
  }

  void _openProfilesList(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => MultiBlocProvider(
          providers: [
            BlocProvider.value(value: context.read<ProfileCubit>()),
            BlocProvider.value(value: context.read<SubscriptionCubit>()),
            BlocProvider.value(value: context.read<ShotgunPatternCubit>()),
          ],
          child: const ProfileListScreen(),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final units = context.watch<UnitsCubit>().state;
    if (units != _lastUnits) {
      _lastUnits = units;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _syncControllersFromInput(units);
      });
    }
    final metric = units.isMetric;

    return GestureDetector(
      onTap: () => FocusScope.of(context).unfocus(),
      child: Scaffold(
        backgroundColor: Colors.grey[900],
        appBar: AppBar(
          title: const Text('Ballistic Calculator'),
          backgroundColor: Colors.grey[850],
          foregroundColor: Colors.white,
          elevation: 0,
          actions: [
            IconButton(
              key: const Key('ballistic-calc-profiles-btn'),
              icon: const Icon(Icons.tune),
              tooltip: 'Manage Profiles',
              onPressed: () => _openProfilesList(context),
            ),
          ],
        ),
        body: BlocBuilder<ProfileCubit, ProfileState>(
          builder: (context, profileState) {
            final resolved = _resolveRifle(profileState);
            final rifle = resolved.rifle;

            BallisticCalcResult? result;
            bool targetUnreachable = false;
            try {
              result = StandaloneBallisticCalculator.compute(
                profile: rifle,
                input: _input,
              );
            } on TargetNotReachedException {
              targetUnreachable = true;
            }

            final rangeCard = _getRangeCard(rifle, metric);

            return ListView(
              key: const Key('ballistic-calc-scroll'),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 32),
              children: [
                _buildRifleCard(context, resolved, metric),
                const SizedBox(height: 12),
                _buildSolutionCard(
                  result: result,
                  targetUnreachable: targetUnreachable,
                  units: units,
                ),
                const SizedBox(height: 12),
                _buildShotCard(units),
                const SizedBox(height: 12),
                _buildWindCard(units, result),
                const SizedBox(height: 12),
                _buildAtmosphereCard(units),
                const SizedBox(height: 12),
                _buildRangeCard(rangeCard, units),
              ],
            );
          },
        ),
      ),
    );
  }

  // ── 1. Rifle / Load Selector Card ────────────────────────────────────

  Widget _buildRifleCard(
    BuildContext context,
    ({
      RifleProfile rifle,
      int? profileIndex,
      bool isSample,
      List<RifleProfile> rifles,
    })
    resolved,
    bool metric,
  ) {
    final rifle = resolved.rifle;
    final zeroStr = metric
        ? '${yardsToMetersExact(rifle.zeroDistanceYards).round()} m'
        : '${rifle.zeroDistanceYards.round()} yd';
    final mvStr = metric
        ? '${fpsToMs(rifle.muzzleVelocityFps).round()} m/s'
        : '${rifle.muzzleVelocityFps.round()} fps';
    final dragStr = rifle.dragModel.name.toUpperCase();

    return _sectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.gps_fixed, color: Colors.orangeAccent, size: 18),
              const SizedBox(width: 8),
              const Text(
                'RIFLE & LOAD',
                style: TextStyle(
                  color: Colors.white54,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.1,
                ),
              ),
              const Spacer(),
              if (resolved.isSample)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.orangeAccent.withAlpha(35),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Text(
                    'SAMPLE',
                    style: TextStyle(
                      color: Colors.orangeAccent,
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 0.8,
                    ),
                  ),
                ),
              if (!resolved.isSample && resolved.profileIndex != null)
                IconButton(
                  key: const Key('ballistic-calc-edit-rifle'),
                  icon: const Icon(
                    Icons.edit_outlined,
                    color: Colors.white60,
                    size: 18,
                  ),
                  tooltip: 'Edit rifle profile',
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 32,
                    minHeight: 32,
                  ),
                  onPressed: () =>
                      _openEditRifle(context, rifle, resolved.profileIndex!),
                ),
            ],
          ),
          const SizedBox(height: 6),
          if (resolved.rifles.length > 1)
            DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                key: const Key('ballistic-calc-rifle-dropdown'),
                value: rifle.id,
                isExpanded: true,
                dropdownColor: Colors.grey[850],
                iconEnabledColor: Colors.orangeAccent,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
                items: [
                  for (final r in resolved.rifles)
                    DropdownMenuItem(
                      value: r.id,
                      child: Text(
                        r.name,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (id) {
                  if (id != null) {
                    setState(() => _selectedRifleId = id);
                  }
                },
              ),
            )
          else
            Text(
              rifle.name,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 15,
                fontWeight: FontWeight.w600,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          const SizedBox(height: 4),
          Text(
            '${rifle.caliber}  •  $mvStr  •  $dragStr ${rifle.ballisticCoefficient}  •  Zero $zeroStr',
            style: const TextStyle(color: Colors.white60, fontSize: 12),
          ),
          if (resolved.isSample) ...[
            const SizedBox(height: 10),
            Container(
              key: const Key('ballistic-calc-empty-rifle-banner'),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.grey[900],
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.orangeAccent.withAlpha(70)),
              ),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'No rifle profile saved yet. Using .308 Win 175gr sample.',
                      style: TextStyle(color: Colors.white70, fontSize: 12),
                    ),
                  ),
                  const SizedBox(width: 8),
                  TextButton(
                    key: const Key('ballistic-calc-create-rifle-btn'),
                    style: TextButton.styleFrom(
                      backgroundColor: Colors.orangeAccent,
                      foregroundColor: Colors.black,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    onPressed: () => _openCreateRifle(context),
                    child: const Text(
                      'Add Rifle',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ── 2. High-Contrast Firing Solution Card ────────────────────────────

  Widget _buildSolutionCard({
    required BallisticCalcResult? result,
    required bool targetUnreachable,
    required Units units,
  }) {
    final metric = units.isMetric;
    final rangeDisplay = metric
        ? '${yardsToMetersExact(_input.distanceYards).round()} m'
        : '${_input.distanceYards.round()} yds';
    final angleText = _input.shotAngleDeg.abs() < 0.05
        ? ''
        : ' • ${_input.shotAngleDeg > 0 ? '+' : ''}${_input.shotAngleDeg.toStringAsFixed(0)}°';

    return Container(
      key: const Key('ballistic-calc-solution-card'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF1A1D21),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.orangeAccent.withAlpha(90), width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'FIRING SOLUTION',
                    style: TextStyle(
                      color: Colors.orangeAccent,
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.2,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '$rangeDisplay$angleText',
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
              const Spacer(),
              _buildScopeUnitToggle(),
            ],
          ),
          const SizedBox(height: 12),
          if (targetUnreachable || result == null)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.redAccent.withAlpha(30),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.redAccent.withAlpha(90)),
              ),
              child: const Row(
                children: [
                  Icon(Icons.warning_amber_rounded, color: Colors.amberAccent),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Target distance exceeds maximum trajectory for this load.',
                      style: TextStyle(color: Colors.white, fontSize: 13),
                    ),
                  ),
                ],
              ),
            )
          else ...[
            Row(
              children: [
                Expanded(
                  child: _buildDialBox(
                    key: const Key('solution-elevation-box'),
                    title: 'ELEVATION',
                    primaryValue: result.formatElevation(_scopeUnit),
                    direction: result.solution.dropMoa.abs() < 0.05
                        ? 'ZERO'
                        : result.solution.elevationDirection,
                    accentColor: result.solution.dropInches < 0
                        ? Colors.orangeAccent
                        : Colors.cyan,
                    secondaryLine: _formatElevationSecondary(result, metric),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _buildDialBox(
                    key: const Key('solution-windage-box'),
                    title: 'WINDAGE',
                    primaryValue: result.formatWindage(_scopeUnit),
                    direction: result.solution.windDirection.isEmpty
                        ? 'HOLD'
                        : result.solution.windDirection,
                    accentColor: Colors.lightBlueAccent,
                    secondaryLine: _formatWindageSecondary(result, metric),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            _buildTelemetryRow(result, metric),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                key: const Key('ballistic-calc-save-to-spot'),
                onPressed: () => _saveCalculationToSpot(result, rangeDisplay),
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.amberAccent,
                  side: BorderSide(color: Colors.amberAccent.withAlpha(150)),
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                icon: const Icon(Icons.bookmark_add_outlined, size: 18),
                label: Text(
                  widget.directSaveSpotName != null
                      ? 'Save to ${widget.directSaveSpotName}'
                      : 'Save to Hunting Spot',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  bool _savingCalculationToSpot = false;

  Future<void> _saveCalculationToSpot(
    BallisticCalcResult result,
    String rangeDisplay,
  ) async {
    if (_savingCalculationToSpot) return;
    _savingCalculationToSpot = true;
    try {
      await _saveCalculationToSpotNow(result, rangeDisplay);
    } finally {
      _savingCalculationToSpot = false;
    }
  }

  Future<void> _saveCalculationToSpotNow(
    BallisticCalcResult result,
    String rangeDisplay,
  ) async {
    final directId = widget.directSaveSpotId;
    final HuntingSpot? spot;
    if (directId != null) {
      spot = await HuntingSpotService.instance.getById(directId);
    } else {
      spot = await showHuntingSpotPickerSheet(
        context,
        title: 'Save Ballistics to Hunting Spot',
        subtitle: 'Attach this firing solution so it travels with the spot.',
      );
    }
    if (!mounted) return;
    if (spot == null) {
      if (directId != null) {
        AppNotification.error(context, 'This hunting spot no longer exists.');
      }
      return;
    }
    final rifle = _resolveRifle(context.read<ProfileCubit>().state).rifle;
    final defaultLabel = '${rifle.name} @ $rangeDisplay';
    final label = await showSaveToSpotLabelDialog(
      context,
      title: 'Save Ballistics Solution',
      defaultLabel: defaultLabel,
    );
    if (!mounted || label == null) return;
    final s = result.solution;
    final saved = SpotBallisticSolution(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      label: label,
      rifleName: rifle.name,
      profileId: rifle.id,
      rangeYards: s.rangeYards,
      shotAngleDeg: s.shotAngleDeg,
      dropInches: s.dropInches,
      dropMoa: s.dropMoa,
      dropClicks: s.dropClicks,
      windDriftInches: s.windDriftInches,
      windDriftMoa: s.windDriftMoa,
      windDriftClicks: s.windDriftClicks,
      headwindMph: s.headwindMph,
      crosswindMph: s.crosswindMph,
      velocityAtTargetFps: s.velocityAtTargetFps,
      energyAtTargetFtLbs: s.energyAtTargetFtLbs,
      timeOfFlightSec: s.timeOfFlightSec,
      shooterLat: directId != null ? widget.directSaveShooterLat : null,
      shooterLon: directId != null ? widget.directSaveShooterLon : null,
      createdAt: DateTime.now(),
    );
    final updated = await HuntingSpotService.instance.addBallisticSolution(
      spot.id,
      saved,
    );
    if (!mounted) return;
    if (updated == null) {
      AppNotification.error(context, 'This hunting spot no longer exists.');
      return;
    }
    AppNotification.success(
      context,
      directId != null && widget.directSaveSpotName != null
          ? 'Saved "$label" to ${widget.directSaveSpotName}'
          : 'Saved "$label" to hunting spot',
    );
    if (directId != null) Navigator.of(context).maybePop();
  }

  Widget _buildScopeUnitToggle() {
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: Colors.grey[850],
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final unit in ScopeUnit.values)
            GestureDetector(
              key: Key('scope-unit-${unit.name}'),
              onTap: () => setState(() => _scopeUnit = unit),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 9,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: _scopeUnit == unit
                      ? Colors.orangeAccent
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  unit.label,
                  style: TextStyle(
                    color: _scopeUnit == unit ? Colors.black : Colors.white70,
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  String _formatElevationSecondary(BallisticCalcResult r, bool metric) {
    final linear = metric
        ? '${inchesToCm(r.solution.dropInches.abs()).toStringAsFixed(1)} cm'
        : '${r.solution.dropInches.abs().toStringAsFixed(1)}"';
    final alt = switch (_scopeUnit) {
      ScopeUnit.moa => '${r.solution.dropClicks.abs()} clk',
      ScopeUnit.mil => '${r.solution.dropClicks.abs()} clk',
      ScopeUnit.clicks => '${r.solution.dropMoa.abs().toStringAsFixed(1)} MOA',
    };
    return '$linear  •  $alt';
  }

  String _formatWindageSecondary(BallisticCalcResult r, bool metric) {
    final linear = metric
        ? '${inchesToCm(r.solution.windDriftInches.abs()).toStringAsFixed(1)} cm'
        : '${r.solution.windDriftInches.abs().toStringAsFixed(1)}"';
    final alt = switch (_scopeUnit) {
      ScopeUnit.moa => '${r.solution.windDriftClicks.abs()} clk',
      ScopeUnit.mil => '${r.solution.windDriftClicks.abs()} clk',
      ScopeUnit.clicks =>
        '${r.solution.windDriftMoa.abs().toStringAsFixed(1)} MOA',
    };
    return '$linear  •  $alt';
  }

  Widget _buildDialBox({
    Key? key,
    required String title,
    required String primaryValue,
    required String direction,
    required Color accentColor,
    required String secondaryLine,
  }) {
    return Container(
      key: key,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.grey[900],
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                title,
                style: const TextStyle(
                  color: Colors.white54,
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.0,
                ),
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: accentColor.withAlpha(40),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  direction,
                  style: TextStyle(
                    color: accentColor,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              primaryValue,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 24,
                fontWeight: FontWeight.w800,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            secondaryLine,
            style: const TextStyle(
              color: Colors.white60,
              fontSize: 12,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTelemetryRow(BallisticCalcResult r, bool metric) {
    final velStr = metric
        ? '${fpsToMs(r.solution.velocityAtTargetFps).round()} m/s'
        : '${r.solution.velocityAtTargetFps.round()} fps';
    final energyStr = metric
        ? '${ftLbsToJoules(r.solution.energyAtTargetFtLbs).round()} J'
        : '${r.solution.energyAtTargetFtLbs.round()} ft-lb';
    final tofStr = '${r.solution.timeOfFlightSec.toStringAsFixed(2)}s';
    final daStr = metric
        ? '${feetToMeters(r.solution.densityAltitudeFt).round()} m'
        : '${r.solution.densityAltitudeFt.round()} ft';

    final regimeColor = switch (r.flightRegime) {
      FlightRegime.supersonic => Colors.greenAccent,
      FlightRegime.transonic => Colors.amberAccent,
      FlightRegime.subsonic => Colors.redAccent,
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.grey[900],
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white10),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          _telemetryTile(
            label: 'Velocity',
            value: velStr,
            badge: r.flightRegime.label,
            badgeColor: regimeColor,
          ),
          _telemetryTile(label: 'Energy', value: energyStr),
          _telemetryTile(label: 'TOF', value: tofStr),
          _telemetryTile(label: 'DA', value: daStr),
        ],
      ),
    );
  }

  Widget _telemetryTile({
    required String label,
    required String value,
    String? badge,
    Color? badgeColor,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(color: Colors.white38, fontSize: 10),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 13,
            fontWeight: FontWeight.w600,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
        if (badge != null) ...[
          const SizedBox(height: 2),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  color: badgeColor,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 4),
              Text(
                badge,
                style: TextStyle(
                  color: badgeColor,
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  // ── 3. Shot Inputs Card (Distance + Angle) ───────────────────────────

  Widget _buildShotCard(Units units) {
    final metric = units.isMetric;
    final distUnit = metric ? 'm' : 'yds';
    final displayDist = metric
        ? yardsToMetersExact(_input.distanceYards)
        : _input.distanceYards;
    final sliderMin = 50.0;
    final sliderMax = metric ? 1400.0 : 1500.0;
    final sliderVal = displayDist.clamp(sliderMin, sliderMax);

    void setDisplayDistance(double newDisplayVal) {
      final clamped = newDisplayVal.clamp(10.0, 4000.0);
      final yds = metric ? metersToYardsExact(clamped) : clamped;
      _updateInput(_input.copyWith(distanceYards: yds));
      _distCtrl.text = clamped.round().toString();
    }

    return _sectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.straighten, color: Colors.orangeAccent, size: 18),
              SizedBox(width: 8),
              Text(
                'SHOT GEOMETRY',
                style: TextStyle(
                  color: Colors.white54,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.1,
                ),
              ),
            ],
          ),
          if (widget.onPickOnMap != null) ...[
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                key: const Key('ballistic-calc-pick-on-map'),
                onPressed: () {
                  final cb = widget.onPickOnMap!;
                  Navigator.of(context).pop();
                  cb(_input, _selectedRifleId);
                },
                icon: const Icon(Icons.pin_drop_outlined, size: 18),
                label: const Text('Pick Shooter & Target on Map'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.orangeAccent,
                  side: const BorderSide(color: Colors.orangeAccent),
                  padding: const EdgeInsets.symmetric(vertical: 10),
                ),
              ),
            ),
          ],
          const SizedBox(height: 10),
          // Target distance row
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Target Distance',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              SizedBox(
                width: 112,
                child: _numericField(
                  key: const Key('input-distance'),
                  controller: _distCtrl,
                  suffix: distUnit,
                  onChanged: (raw) {
                    final v = double.tryParse(raw);
                    if (v != null && v >= 10 && v <= 4000) {
                      final yds = metric ? metersToYardsExact(v) : v;
                      _updateInput(_input.copyWith(distanceYards: yds));
                    }
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              _stepperChip('-50', () => setDisplayDistance(displayDist - 50)),
              const SizedBox(width: 6),
              _stepperChip('-10', () => setDisplayDistance(displayDist - 10)),
              const SizedBox(width: 6),
              _stepperChip('+10', () => setDisplayDistance(displayDist + 10)),
              const SizedBox(width: 6),
              _stepperChip('+50', () => setDisplayDistance(displayDist + 50)),
            ],
          ),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              activeTrackColor: Colors.orangeAccent,
              inactiveTrackColor: Colors.white12,
              thumbColor: Colors.orangeAccent,
              overlayColor: Colors.orangeAccent.withAlpha(40),
              trackHeight: 3,
            ),
            child: Slider(
              key: const Key('slider-distance'),
              min: sliderMin,
              max: sliderMax,
              value: sliderVal,
              onChanged: (v) => setDisplayDistance((v / 5).round() * 5.0),
            ),
          ),
          const Divider(color: Colors.white12, height: 18),
          // Shot angle row
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Shot Angle (Incline)',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    Text(
                      _input.shotAngleDeg.abs() < 0.05
                          ? 'Level shot'
                          : (_input.shotAngleDeg > 0
                                ? 'Uphill (+${_input.shotAngleDeg.toStringAsFixed(0)}°)'
                                : 'Downhill (${_input.shotAngleDeg.toStringAsFixed(0)}°)'),
                      style: const TextStyle(
                        color: Colors.white54,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(
                width: 96,
                child: _numericField(
                  key: const Key('input-angle'),
                  controller: _angleCtrl,
                  suffix: '°',
                  signed: true,
                  onChanged: (raw) {
                    final v = double.tryParse(raw);
                    if (v != null && v >= -60 && v <= 60) {
                      _updateInput(_input.copyWith(shotAngleDeg: v));
                    }
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              for (final deg in [-20.0, -10.0, 0.0, 10.0, 20.0]) ...[
                Expanded(
                  child: _presetChip(
                    label: deg == 0
                        ? '0°'
                        : '${deg > 0 ? '+' : ''}${deg.round()}°',
                    selected: (_input.shotAngleDeg - deg).abs() < 0.5,
                    onTap: () {
                      _updateInput(_input.copyWith(shotAngleDeg: deg));
                      _angleCtrl.text = deg.round().toString();
                    },
                  ),
                ),
                if (deg != 20.0) const SizedBox(width: 6),
              ],
            ],
          ),
        ],
      ),
    );
  }

  // ── 4. Wind Card (Speed + Interactive Wind Clock) ────────────────────

  Widget _buildWindCard(Units units, BallisticCalcResult? result) {
    final metric = units.isMetric;
    final speedUnit = metric ? 'km/h' : 'mph';
    final displaySpeed = units.speedValueFromMph(_input.windSpeedMph);

    void setDisplayWindSpeed(double val) {
      final clamped = val.clamp(0.0, metric ? 120.0 : 75.0);
      final mph = metric ? kmhToMph(clamped) : clamped;
      _updateInput(_input.copyWith(windSpeedMph: mph));
      _windSpeedCtrl.text = clamped == clamped.roundToDouble()
          ? clamped.round().toString()
          : clamped.toStringAsFixed(1);
    }

    final clockText = StandaloneBallisticCalculator.clockLabel(
      _input.windClockDeg,
    );
    final windType = StandaloneBallisticCalculator.windTypeLabel(
      _input.windClockDeg,
    );

    final crossVal = result != null
        ? units.speedValueFromMph(result.solution.crosswindMph.abs())
        : 0.0;
    final headVal = result != null
        ? units.speedValueFromMph(result.solution.headwindMph)
        : 0.0;

    return _sectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.air, color: Colors.lightBlueAccent, size: 18),
              const SizedBox(width: 8),
              const Text(
                'WIND',
                style: TextStyle(
                  color: Colors.white54,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.1,
                ),
              ),
              const Spacer(),
              Text(
                '$clockText • $windType',
                style: const TextStyle(
                  color: Colors.lightBlueAccent,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Wind Speed',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              SizedBox(
                width: 112,
                child: _numericField(
                  key: const Key('input-wind-speed'),
                  controller: _windSpeedCtrl,
                  suffix: speedUnit,
                  onChanged: (raw) {
                    final v = double.tryParse(raw);
                    if (v != null && v >= 0 && v <= 150) {
                      final mph = metric ? kmhToMph(v) : v;
                      _updateInput(_input.copyWith(windSpeedMph: mph));
                    }
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              _stepperChip('-5', () => setDisplayWindSpeed(displaySpeed - 5)),
              const SizedBox(width: 6),
              _stepperChip('-1', () => setDisplayWindSpeed(displaySpeed - 1)),
              const SizedBox(width: 6),
              _stepperChip('+1', () => setDisplayWindSpeed(displaySpeed + 1)),
              const SizedBox(width: 6),
              _stepperChip('+5', () => setDisplayWindSpeed(displaySpeed + 5)),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              _WindClockPicker(
                key: const Key('wind-clock-picker'),
                angleDeg: _input.windClockDeg,
                onChanged: (deg) =>
                    _updateInput(_input.copyWith(windClockDeg: deg)),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Wind From (Clock)',
                      style: TextStyle(color: Colors.white54, fontSize: 11),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final entry in const [
                          ('12', 0.0),
                          ('1:30', 45.0),
                          ('3', 90.0),
                          ('4:30', 135.0),
                          ('6', 180.0),
                          ('7:30', 225.0),
                          ('9', 270.0),
                          ('10:30', 315.0),
                        ])
                          _clockQuickChip(
                            label: entry.$1,
                            deg: entry.$2,
                            selected:
                                ((_input.windClockDeg - entry.$2 + 540) %
                                        360 -
                                    180)
                                .abs() <
                                8,
                            onTap: () => _updateInput(
                              _input.copyWith(windClockDeg: entry.$2),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Cross: ${crossVal.toStringAsFixed(1)} $speedUnit  •  ${headVal >= 0 ? 'Head' : 'Tail'}: ${headVal.abs().toStringAsFixed(1)} $speedUnit',
                      style: const TextStyle(
                        color: Colors.white60,
                        fontSize: 11,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ── 5. Atmosphere / Environment Card (Collapsible) ───────────────────

  Widget _buildAtmosphereCard(Units units) {
    final metric = units.isMetric;
    final tempUnit = units.temperature == TemperatureUnit.celsius ? '°C' : '°F';
    final pressUnit = metric ? 'hPa' : 'inHg';
    final altUnit = metric ? 'm' : 'ft';

    final tempDisp = units.temperatureValueFromF(_input.temperatureF).round();
    final pressDisp = metric
        ? Units.inHgToHpa(_input.pressureInHg).round().toString()
        : _input.pressureInHg.toStringAsFixed(2);
    final altDisp =
        (metric ? feetToMeters(_input.altitudeFt) : _input.altitudeFt).round();

    final sourceLabel = _input.atmoSource.label;
    final sourceColor = switch (_input.atmoSource) {
      AtmoSource.live => Colors.greenAccent,
      AtmoSource.custom => Colors.orangeAccent,
      AtmoSource.icao => Colors.white54,
    };

    return _sectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            key: const Key('atmosphere-toggle'),
            onTap: () => setState(() => _atmoExpanded = !_atmoExpanded),
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                children: [
                  const Icon(
                    Icons.thermostat_outlined,
                    color: Colors.orangeAccent,
                    size: 18,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Text(
                              'ENVIRONMENT',
                              style: TextStyle(
                                color: Colors.white54,
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 1.1,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: sourceColor.withAlpha(30),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                sourceLabel,
                                style: TextStyle(
                                  color: sourceColor,
                                  fontSize: 9,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '$tempDisp$tempUnit  •  $pressDisp $pressUnit  •  ${_input.humidityPercent.round()}% RH  •  $altDisp $altUnit',
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    _atmoExpanded
                        ? Icons.keyboard_arrow_up
                        : Icons.keyboard_arrow_down,
                    color: Colors.white54,
                  ),
                ],
              ),
            ),
          ),
          if (_atmoExpanded) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _labeledNumericField(
                    key: const Key('input-temperature'),
                    label: 'Temperature',
                    controller: _tempCtrl,
                    suffix: tempUnit,
                    signed: true,
                    onChanged: (raw) {
                      final v = double.tryParse(raw);
                      if (v == null) return;
                      final f = units.temperature == TemperatureUnit.celsius
                          ? celsiusToFahrenheit(v)
                          : v;
                      if (f >= -60 && f <= 150) {
                        _updateInput(
                          _input.copyWith(
                            temperatureF: f,
                            atmoSource: AtmoSource.custom,
                          ),
                        );
                      }
                    },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _labeledNumericField(
                    key: const Key('input-pressure'),
                    label: 'Pressure',
                    controller: _pressureCtrl,
                    suffix: pressUnit,
                    onChanged: (raw) {
                      final v = double.tryParse(raw);
                      if (v == null) return;
                      final inHg = metric ? hpaToInHg(v) : v;
                      if (inHg >= 15.0 && inHg <= 35.0) {
                        _updateInput(
                          _input.copyWith(
                            pressureInHg: inHg,
                            atmoSource: AtmoSource.custom,
                          ),
                        );
                      }
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: _labeledNumericField(
                    key: const Key('input-humidity'),
                    label: 'Humidity',
                    controller: _humidityCtrl,
                    suffix: '%',
                    onChanged: (raw) {
                      final v = double.tryParse(raw);
                      if (v != null && v >= 0 && v <= 100) {
                        _updateInput(
                          _input.copyWith(
                            humidityPercent: v,
                            atmoSource: AtmoSource.custom,
                          ),
                        );
                      }
                    },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _labeledNumericField(
                    key: const Key('input-altitude'),
                    label: 'Altitude',
                    controller: _altitudeCtrl,
                    suffix: altUnit,
                    signed: true,
                    onChanged: (raw) {
                      final v = double.tryParse(raw);
                      if (v == null) return;
                      final ft = metric ? metersToFeetExact(v) : v;
                      if (ft >= -1500 && ft <= 20000) {
                        _updateInput(
                          _input.copyWith(
                            altitudeFt: ft,
                            atmoSource: AtmoSource.custom,
                          ),
                        );
                      }
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    key: const Key('btn-live-weather'),
                    onPressed: _loadingWeather ? null : _fetchLiveWeather,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.orangeAccent,
                      side: BorderSide(
                        color: Colors.orangeAccent.withAlpha(140),
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 10),
                    ),
                    icon: _loadingWeather
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.orangeAccent,
                            ),
                          )
                        : const Icon(Icons.my_location, size: 16),
                    label: const Text(
                      'Use Live Weather',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                OutlinedButton(
                  key: const Key('btn-reset-icao'),
                  onPressed: _resetIcaoAtmosphere,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white70,
                    side: const BorderSide(color: Colors.white24),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                  ),
                  child: const Text(
                    'Reset ICAO',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  // ── 6. Range Card / DOPE Table ───────────────────────────────────────

  Widget _buildRangeCard(List<RangeCardRow> rows, Units units) {
    final metric = units.isMetric;
    final distUnit = metric ? 'm' : 'yd';
    final velUnit = metric ? 'm/s' : 'fps';
    final energyUnit = metric ? 'J' : 'ft-lb';
    final currentDisplayDist = metric
        ? yardsToMetersExact(_input.distanceYards)
        : _input.distanceYards;

    return _sectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.table_chart_outlined,
                color: Colors.orangeAccent,
                size: 18,
              ),
              const SizedBox(width: 8),
              const Text(
                'RANGE CARD (DOPE)',
                style: TextStyle(
                  color: Colors.white54,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.1,
                ),
              ),
              const Spacer(),
              _stepChoiceChip('50 $distUnit', 50),
              const SizedBox(width: 6),
              _stepChoiceChip('100 $distUnit', 100),
            ],
          ),
          const SizedBox(height: 10),
          // Table header
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            child: Row(
              children: [
                _dopeHeader('Range', flex: 2, align: TextAlign.left),
                _dopeHeader('Elev (${_scopeUnit.label})', flex: 3),
                _dopeHeader('Wind', flex: 3),
                _dopeHeader('Vel ($velUnit)', flex: 2),
                _dopeHeader('Energy', flex: 2),
              ],
            ),
          ),
          const Divider(color: Colors.white12, height: 6),
          for (final row in rows) ...[
            _buildRangeCardRow(
              row: row,
              isHighlighted:
                  (row.displayRange - currentDisplayDist).abs() <=
                  _rangeCardStep / 2.0,
              metric: metric,
              distUnit: distUnit,
              energyUnit: energyUnit,
            ),
          ],
        ],
      ),
    );
  }

  Widget _stepChoiceChip(String label, int step) {
    final selected = _rangeCardStep == step;
    return GestureDetector(
      key: Key('range-step-$step'),
      onTap: () => setState(() => _rangeCardStep = step),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: selected ? Colors.orangeAccent : Colors.grey[800],
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? Colors.black : Colors.white70,
            fontSize: 11,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
    );
  }

  Widget _dopeHeader(
    String text, {
    required int flex,
    TextAlign align = TextAlign.right,
  }) {
    return Expanded(
      flex: flex,
      child: Text(
        text,
        textAlign: align,
        style: const TextStyle(
          color: Colors.white38,
          fontSize: 10,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  Widget _buildRangeCardRow({
    required RangeCardRow row,
    required bool isHighlighted,
    required bool metric,
    required String distUnit,
    required String energyUnit,
  }) {
    final res = row.result;
    final velText = res == null
        ? '—'
        : (metric
              ? fpsToMs(res.solution.velocityAtTargetFps).round().toString()
              : res.solution.velocityAtTargetFps.round().toString());
    final energyText = res == null
        ? '—'
        : (metric
              ? ftLbsToJoules(res.solution.energyAtTargetFtLbs).round().toString()
              : res.solution.energyAtTargetFtLbs.round().toString());

    return InkWell(
      onTap: () {
        _updateInput(
          _input.copyWith(distanceYards: row.rangeYards),
          syncControllers: true,
        );
      },
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
        decoration: BoxDecoration(
          color: isHighlighted
              ? Colors.orangeAccent.withAlpha(28)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          children: [
            Expanded(
              flex: 2,
              child: Text(
                '${row.displayRange}',
                style: TextStyle(
                  color: isHighlighted ? Colors.orangeAccent : Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
            Expanded(
              flex: 3,
              child: Text(
                res?.compactElevation(_scopeUnit) ?? '—',
                textAlign: TextAlign.right,
                style: const TextStyle(
                  color: Colors.orangeAccent,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
            Expanded(
              flex: 3,
              child: Text(
                res?.compactWindage(_scopeUnit) ?? '—',
                textAlign: TextAlign.right,
                style: const TextStyle(
                  color: Colors.lightBlueAccent,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
            Expanded(
              flex: 2,
              child: Text(
                velText,
                textAlign: TextAlign.right,
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 12,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
            Expanded(
              flex: 2,
              child: Text(
                energyText,
                textAlign: TextAlign.right,
                style: const TextStyle(
                  color: Colors.white60,
                  fontSize: 12,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── Shared UI Helpers ────────────────────────────────────────────────

  Widget _sectionCard({required Widget child}) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.grey[850],
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white10),
      ),
      child: child,
    );
  }

  Widget _numericField({
    Key? key,
    required TextEditingController controller,
    required String suffix,
    required ValueChanged<String> onChanged,
    bool signed = false,
  }) {
    return TextField(
      key: key,
      controller: controller,
      keyboardType: TextInputType.numberWithOptions(
        decimal: true,
        signed: signed,
      ),
      inputFormatters: [
        FilteringTextInputFormatter.allow(
          RegExp(signed ? r'[-0-9.]' : r'[0-9.]'),
        ),
      ],
      textAlign: TextAlign.right,
      style: const TextStyle(
        color: Colors.white,
        fontSize: 15,
        fontWeight: FontWeight.w600,
        fontFeatures: [FontFeature.tabularFigures()],
      ),
      decoration: InputDecoration(
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        suffixText: ' $suffix',
        suffixStyle: const TextStyle(color: Colors.white54, fontSize: 12),
        filled: true,
        fillColor: Colors.grey[900],
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: Colors.white12),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: Colors.white12),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: Colors.orangeAccent),
        ),
      ),
      onChanged: onChanged,
    );
  }

  Widget _labeledNumericField({
    Key? key,
    required String label,
    required TextEditingController controller,
    required String suffix,
    required ValueChanged<String> onChanged,
    bool signed = false,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(color: Colors.white54, fontSize: 11),
        ),
        const SizedBox(height: 4),
        _numericField(
          key: key,
          controller: controller,
          suffix: suffix,
          signed: signed,
          onChanged: onChanged,
        ),
      ],
    );
  }

  Widget _stepperChip(String label, VoidCallback onTap) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 7),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: Colors.grey[800],
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: Colors.white10),
          ),
          child: Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }

  Widget _presetChip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 6),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? Colors.orangeAccent : Colors.grey[800],
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? Colors.black : Colors.white70,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }

  Widget _clockQuickChip({
    required String label,
    required double deg,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      key: Key('wind-clock-$label'),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? Colors.lightBlueAccent : Colors.grey[800],
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? Colors.black : Colors.white70,
            fontSize: 11,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
    );
  }
}

/// Interactive 12-hour wind clock widget.
///
/// Tap or drag anywhere on the dial to set the wind direction (0° = 12 o'clock
/// headwind, 90° = 3 o'clock from right, 180° = 6 o'clock tailwind,
/// 270° = 9 o'clock from left).
class _WindClockPicker extends StatelessWidget {
  final double angleDeg;
  final ValueChanged<double> onChanged;

  const _WindClockPicker({
    super.key,
    required this.angleDeg,
    required this.onChanged,
  });

  static const double _size = 104;

  void _handlePoint(Offset localPosition) {
    final center = const Offset(_size / 2, _size / 2);
    final dx = localPosition.dx - center.dx;
    final dy = localPosition.dy - center.dy;
    if (dx * dx + dy * dy < 16) return;
    // 0° at top (12 o'clock), increasing clockwise.
    final rad = atan2(dx, -dy);
    var deg = (rad * 180.0 / pi + 360.0) % 360.0;
    // Snap to 15° (half-hour) increments for quick field entry.
    deg = ((deg / 15.0).round() * 15.0) % 360.0;
    onChanged(deg);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTapDown: (d) => _handlePoint(d.localPosition),
      onPanUpdate: (d) => _handlePoint(d.localPosition),
      child: SizedBox(
        width: _size,
        height: _size,
        child: CustomPaint(
          painter: _WindClockPainter(
            angleDeg: angleDeg,
            fontFamily: Theme.of(context).textTheme.bodySmall?.fontFamily,
          ),
        ),
      ),
    );
  }
}

class _WindClockPainter extends CustomPainter {
  final double angleDeg;
  final String? fontFamily;

  const _WindClockPainter({required this.angleDeg, this.fontFamily});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2 - 4;

    // Dial background
    canvas.drawCircle(
      center,
      radius,
      Paint()..color = const Color(0xFF1A1D21),
    );
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = Colors.white24
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );

    // 12 hour tick marks
    final tickPaint = Paint()
      ..color = Colors.white24
      ..strokeWidth = 1.2;
    for (int i = 0; i < 12; i++) {
      final a = i * pi / 6.0;
      final isCardinal = i % 3 == 0;
      final inner = radius - (isCardinal ? 7 : 4);
      final p1 = Offset(
        center.dx + sin(a) * inner,
        center.dy - cos(a) * inner,
      );
      final p2 = Offset(
        center.dx + sin(a) * radius,
        center.dy - cos(a) * radius,
      );
      canvas.drawLine(p1, p2, tickPaint);
    }

    // Cardinal clock labels (12, 3, 6, 9)
    const labels = [
      ('12', 0.0),
      ('3', pi / 2),
      ('6', pi),
      ('9', 3 * pi / 2),
    ];
    for (final (text, a) in labels) {
      final tp = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            color: Colors.white54,
            fontSize: 9,
            fontWeight: FontWeight.bold,
            fontFamily: fontFamily,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final pos = Offset(
        center.dx + sin(a) * (radius - 15) - tp.width / 2,
        center.dy - cos(a) * (radius - 15) - tp.height / 2,
      );
      tp.paint(canvas, pos);
    }

    // Wind arrow pointing FROM selected clock direction toward center
    final rad = angleDeg * pi / 180.0;
    final fromPt = Offset(
      center.dx + sin(rad) * (radius - 4),
      center.dy - cos(rad) * (radius - 4),
    );
    final toPt = Offset(
      center.dx + sin(rad) * 10,
      center.dy - cos(rad) * 10,
    );

    final arrowPaint = Paint()
      ..color = Colors.lightBlueAccent
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(fromPt, toPt, arrowPaint);

    // Arrowhead pointing toward center
    final inwardRad = rad + pi;
    const headLen = 8.0;
    const headAngle = 0.5;
    final leftWing = Offset(
      toPt.dx - sin(inwardRad - headAngle) * headLen,
      toPt.dy + cos(inwardRad - headAngle) * headLen,
    );
    final rightWing = Offset(
      toPt.dx - sin(inwardRad + headAngle) * headLen,
      toPt.dy + cos(inwardRad + headAngle) * headLen,
    );
    canvas.drawLine(toPt, leftWing, arrowPaint);
    canvas.drawLine(toPt, rightWing, arrowPaint);

    // Origin dot on rim
    canvas.drawCircle(
      fromPt,
      4.5,
      Paint()..color = Colors.lightBlueAccent,
    );

    // Center shooter/target dot
    canvas.drawCircle(
      center,
      3.5,
      Paint()..color = Colors.orangeAccent,
    );
  }

  @override
  bool shouldRepaint(covariant _WindClockPainter oldDelegate) =>
      oldDelegate.angleDeg != angleDeg || oldDelegate.fontFamily != fontFamily;
}
