import 'dart:async';
import 'dart:io' show Platform;

import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart' as perm;
import 'package:uuid/uuid.dart';

import '../ballistics/conversions.dart';
import '../models/hike_calorie_profile.dart';
import '../models/hike_track.dart';
import '../services/gps_fix_store.dart';
import '../services/hike_calorie_calculator.dart';
import '../services/hike_track_service.dart';
import '../services/low_power_prefs.dart';
import '../services/trip_service.dart';
import 'hike_calorie_prefs_cubit.dart';

/// Where [HikeTrackCubit] gets GPS fixes (swappable in tests).
abstract class HikeLocationSource {
  /// Checks services / permissions; returns an error message, or null.
  Future<String?> ensureReady();

  /// Background-capable position stream.
  Stream<Position> positions();
}

/// The real device GPS via geolocator.
class GeolocatorHikeLocationSource implements HikeLocationSource {
  const GeolocatorHikeLocationSource();

  @override
  Future<String?> ensureReady() async {
    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      return 'Location services are disabled on this device. Please enable Location in Settings.';
    }
    LocationPermission permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      return 'Location permission is required to record hike paths. Please allow location access in Settings.';
    }
    // On iOS, request Always permission if possible. Even if the user stays
    // on "While Using", background location works with the indicator.
    if (Platform.isIOS && permission != LocationPermission.always) {
      try {
        await perm.Permission.locationAlways.request();
      } catch (e) {
        debugPrint('[HikeTrackCubit] Always permission request note: $e');
      }
    }
    return null;
  }

  @override
  Stream<Position> positions() {
    final lowPower = LowPowerPrefs.instance.enabled;
    final settings = LowPowerTuning.hikeLocationSettings(
      lowPower: lowPower,
      android: Platform.isAndroid,
    );
    debugPrint(
      '[LowPower] hike stream lowPower=$lowPower '
      'accuracy=${settings.accuracy.name} '
      'distanceFilter=${settings.distanceFilter}'
      '${settings is AndroidSettings ? ' interval=${settings.intervalDuration}' : ''}',
    );
    return Geolocator.getPositionStream(locationSettings: settings);
  }
}

// ── States ──────────────────────────────────────────────────────────────

abstract class HikeTrackState extends Equatable {
  const HikeTrackState();
  @override
  List<Object?> get props => [];
}

class HikeTrackIdle extends HikeTrackState {
  const HikeTrackIdle();
}

class HikeTrackRecording extends HikeTrackState {
  final List<HikePoint> points;
  final double distanceMeters;
  final int activeDurationSeconds;
  final double elevGainMeters;
  final double elevLossMeters;
  final double caloriesKcal;

  const HikeTrackRecording({
    required this.points,
    required this.distanceMeters,
    required this.activeDurationSeconds,
    required this.elevGainMeters,
    required this.elevLossMeters,
    this.caloriesKcal = 0,
  });

  @override
  List<Object?> get props => [
    points.length,
    distanceMeters,
    activeDurationSeconds,
    elevGainMeters,
    elevLossMeters,
    caloriesKcal.round(),
  ];
}

class HikeTrackPaused extends HikeTrackState {
  final List<HikePoint> points;
  final double distanceMeters;
  final int activeDurationSeconds;
  final double elevGainMeters;
  final double elevLossMeters;
  final double caloriesKcal;

  const HikeTrackPaused({
    required this.points,
    required this.distanceMeters,
    required this.activeDurationSeconds,
    required this.elevGainMeters,
    required this.elevLossMeters,
    this.caloriesKcal = 0,
  });

  @override
  List<Object?> get props => [
    points.length,
    distanceMeters,
    activeDurationSeconds,
    elevGainMeters,
    elevLossMeters,
    caloriesKcal.round(),
  ];
}

class HikeTrackStopped extends HikeTrackState {
  final HikeTrack track;

  /// Trip the hike will be attached to when saved (Start Trip), or null.
  final String? tripId;
  const HikeTrackStopped(this.track, {this.tripId});
  @override
  List<Object?> get props => [track, tripId];
}

class HikeTrackError extends HikeTrackState {
  final String message;
  const HikeTrackError(this.message);
  @override
  List<Object?> get props => [message];
}

// ── Cubit ───────────────────────────────────────────────────────────────

class HikeTrackCubit extends Cubit<HikeTrackState> {
  final HikeTrackService _service;
  static const _uuid = Uuid();

  /// Minimum distance in meters between consecutive saved points.
  static const _minDistanceMeters = 2.0;

  /// Dead-band for elevation filtering — ignore altitude changes smaller
  /// than this to reduce GPS altitude noise.
  static const _elevDeadBandMeters = 2.0;

  // ── Recording state ─────────────────────────────────────────────────

  StreamSubscription<Position>? _positionSub;
  StreamSubscription<HikeCalorieProfile>? _prefsSub;
  final List<HikePoint> _points = [];
  double _distanceMeters = 0;
  double _elevGainMeters = 0;
  double _elevLossMeters = 0;

  /// Cached track-level calorie base computed on the most recent GPS fix
  /// (or profile change), plus the active-seconds timestamp at which it was
  /// computed so 1-second timer ticks only add O(1) standing cost.
  double _baseCaloriesKcal = 0;
  int _baseCaloriesSeconds = 0;

  /// Wall-clock time when the current active segment started.
  DateTime? _segmentStart;

  /// Accumulated active seconds from completed (paused) segments.
  int _accumulatedSeconds = 0;

  /// Overall hike start time.
  DateTime? _hikeStartTime;

  /// Id the hike will be saved under, fixed at [start] so waypoints and
  /// identifications made during the hike can link to it.
  String? _activeHikeId;

  /// Timer that fires every second to update the displayed duration.
  Timer? _durationTimer;

  /// Trip the recording belongs to (Start Trip); the saved hike is attached
  /// to it automatically.
  String? _tripId;

  final TripService? _tripService;
  final HikeLocationSource _location;
  final HikeCaloriePrefsCubit? _caloriePrefs;

  HikeTrackCubit({
    required HikeTrackService service,
    TripService? tripService,
    HikeLocationSource location = const GeolocatorHikeLocationSource(),
    HikeCaloriePrefsCubit? caloriePrefs,
  }) : _service = service,
       _tripService = tripService,
       _location = location,
       _caloriePrefs = caloriePrefs,
       super(const HikeTrackIdle()) {
    _prefsSub = _caloriePrefs?.stream.listen((_) => _onCalorieProfileChanged());
    _lowPower = LowPowerPrefs.instance.enabled;
    LowPowerPrefs.instance.addListener(_onLowPowerChanged);
    // Don't start loading here: a constructor must not kick off async Hive
    // disk I/O (tests delete their temp Hive dir before it finishes). The
    // saved value is loaded once at app startup (main) and re-read by the
    // map screen and Settings; the listener above picks up any change.
  }

  /// Low Power Mode as last seen, to tell real changes from reloads.
  bool _lowPower = false;

  /// Low Power Mode was toggled. A recording hike keeps its points, distance
  /// and timer; only its GPS stream is restarted with the new settings.
  void _onLowPowerChanged() {
    final now = LowPowerPrefs.instance.enabled;
    if (now == _lowPower) return;
    _lowPower = now;
    if (state is HikeTrackRecording) {
      debugPrint('[LowPower] restarting hike stream (lowPower=$now)');
      unawaited(_subscribeToPosition());
    }
  }

  HikeCalorieProfile get _calorieProfile =>
      _caloriePrefs?.state ?? HikeCalorieProfile.defaults;

  /// Trip linked to the current recording, else null.
  String? get linkedTripId => _tripId;

  /// Link (or unlink) the hike being recorded to a trip.
  void linkToTrip(String? tripId) => _tripId = tripId;

  // ── Public API ──────────────────────────────────────────────────────

  /// Id of the hike being recorded or paused, else null.
  String? get activeHikeId =>
      (state is HikeTrackRecording || state is HikeTrackPaused)
      ? _activeHikeId
      : null;

  /// Start recording a hike. Requests location permissions,
  /// then begins a background-capable GPS stream.
  Future<void> start({String? tripId}) async {
    try {
      final error = await _location.ensureReady();
      if (error != null) {
        emit(HikeTrackError(error));
        return;
      }

      _tripId = tripId;
      _points.clear();
      _distanceMeters = 0;
      _elevGainMeters = 0;
      _elevLossMeters = 0;
      _baseCaloriesKcal = 0;
      _baseCaloriesSeconds = 0;
      _accumulatedSeconds = 0;
      _hikeStartTime = DateTime.now();
      _segmentStart = DateTime.now();
      _activeHikeId = _uuid.v4();

      await _subscribeToPosition();
      _startDurationTimer();

      _emitRecording();
    } catch (e) {
      emit(HikeTrackError('Failed to start tracking: $e'));
    }
  }

  /// Pause recording — stops the GPS stream and freezes the timer.
  void pause() {
    _positionSub?.cancel();
    _positionSub = null;
    _durationTimer?.cancel();
    _durationTimer = null;

    // Freeze the segment duration
    if (_segmentStart != null) {
      _accumulatedSeconds += DateTime.now()
          .difference(_segmentStart!)
          .inSeconds;
      _segmentStart = null;
    }

    _recomputeCalorieBase(_accumulatedSeconds);

    emit(
      HikeTrackPaused(
        points: List.unmodifiable(_points),
        distanceMeters: _distanceMeters,
        activeDurationSeconds: _accumulatedSeconds,
        elevGainMeters: _elevGainMeters,
        elevLossMeters: _elevLossMeters,
        caloriesKcal: _baseCaloriesKcal,
      ),
    );
  }

  /// Resume recording after a pause.
  Future<void> resume() async {
    _segmentStart = DateTime.now();
    await _subscribeToPosition();
    _startDurationTimer();
    _emitRecording();
  }

  /// Stop recording and emit the final summary.
  void stop() {
    _positionSub?.cancel();
    _positionSub = null;
    _durationTimer?.cancel();
    _durationTimer = null;

    if (_segmentStart != null) {
      _accumulatedSeconds += DateTime.now()
          .difference(_segmentStart!)
          .inSeconds;
      _segmentStart = null;
    }

    final now = DateTime.now();
    final estimate = HikeCalorieCalculator.estimateTrack(
      points: _points,
      activeDurationSeconds: _accumulatedSeconds,
      profile: _calorieProfile,
      fallbackDistanceMeters: _distanceMeters,
      fallbackElevGainMeters: _elevGainMeters,
      fallbackElevLossMeters: _elevLossMeters,
    );
    final track = HikeTrack(
      id: _activeHikeId ?? _uuid.v4(),
      name: _defaultName(now),
      points: List.unmodifiable(_points),
      startTime: _hikeStartTime ?? now,
      endTime: now,
      totalDistanceMeters: _distanceMeters,
      activeDurationSeconds: _accumulatedSeconds,
      elevationGainMeters: _elevGainMeters,
      elevationLossMeters: _elevLossMeters,
      caloriesKcal: estimate.totalKcal,
      bodyWeightKg: estimate.bodyWeightKg,
      packWeightKg: estimate.packWeightKg,
      terrainFactor: estimate.terrainFactor,
      usedDefaultBodyWeight: estimate.usedDefaultBodyWeight,
    );

    emit(HikeTrackStopped(track, tripId: _tripId));
  }

  /// Persist the stopped track with a user-provided name.
  Future<void> save(String name) async {
    final current = state;
    if (current is! HikeTrackStopped) return;

    final track = current.track.copyWith(
      name: name.trim().isEmpty ? current.track.name : name.trim(),
    );

    await _service.clearInProgress();
    await _service.save(track);
    final tripId = current.tripId;
    if (tripId != null) await _tripService?.attachHike(tripId, track.id);
    _tripId = null;
    emit(const HikeTrackIdle());
  }

  /// Discard the current recording without saving.
  void discard() {
    _service.clearInProgress();
    _positionSub?.cancel();
    _positionSub = null;
    _durationTimer?.cancel();
    _durationTimer = null;
    _points.clear();
    _baseCaloriesKcal = 0;
    _baseCaloriesSeconds = 0;
    _tripId = null;
    emit(const HikeTrackIdle());
  }

  /// Load all saved hike tracks, retroactively backfilling calorie estimates
  /// for legacy hikes (and refreshing default-weight estimates once the user
  /// sets their own body weight).
  Future<List<HikeTrack>> loadSaved() async {
    final all = await _service.loadAll();
    final profile = _calorieProfile;
    var changed = false;
    final updated = <HikeTrack>[];

    for (final track in all) {
      final needsBackfill = track.caloriesKcal == null;
      final canRefreshDefault =
          track.usedDefaultBodyWeight == true && profile.hasCustomBodyWeight;
      if (needsBackfill || canRefreshDefault) {
        final effectiveProfile = canRefreshDefault
            ? HikeCalorieProfile(
                bodyWeightKg: profile.bodyWeightKg,
                packWeightKg: track.packWeightKg ?? profile.packWeightKg,
                terrain: track.terrainFactor != null
                    ? HikeTerrain.fromFactor(track.terrainFactor)
                    : profile.terrain,
              )
            : profile;
        final est = HikeCalorieCalculator.estimateSavedTrack(
          track,
          effectiveProfile,
        );
        final next = track.copyWith(
          caloriesKcal: est.totalKcal,
          bodyWeightKg: est.bodyWeightKg,
          packWeightKg: est.packWeightKg,
          terrainFactor: est.terrainFactor,
          usedDefaultBodyWeight: est.usedDefaultBodyWeight,
        );
        updated.add(next);
        await _service.update(next);
        changed = true;
      } else {
        updated.add(track);
      }
    }

    if (changed) {
      debugPrint('[HikeTrackCubit] Backfilled calorie estimates for saved hikes');
    }
    return updated;
  }

  /// Recalculate and persist a saved hike's calories using [profile].
  Future<HikeTrack?> recalculateSaved(
    String id,
    HikeCalorieProfile profile,
  ) async {
    final all = await _service.loadAll();
    final idx = all.indexWhere((t) => t.id == id);
    if (idx < 0) return null;
    final old = all[idx];
    final est = HikeCalorieCalculator.estimateSavedTrack(old, profile);
    final next = old.copyWith(
      caloriesKcal: est.totalKcal,
      bodyWeightKg: est.bodyWeightKg,
      packWeightKg: est.packWeightKg,
      terrainFactor: est.terrainFactor,
      usedDefaultBodyWeight: est.usedDefaultBodyWeight,
    );
    await _service.update(next);
    return next;
  }

  /// Delete a saved hike track by ID.
  Future<void> deleteSaved(String id) => _service.delete(id);

  /// Rename a saved hike track; returns the renamed hike (null if gone).
  Future<HikeTrack?> renameSaved(String id, String newName) async {
    final all = await _service.loadAll();
    final idx = all.indexWhere((t) => t.id == id);
    if (idx < 0) return null;
    final old = all[idx];
    final updated = old.withName(
      newName.trim().isEmpty ? old.name : newName.trim(),
    );
    await _service.update(updated);
    return updated;
  }

  // ── Private ─────────────────────────────────────────────────────────

  int _currentActiveSeconds() =>
      _accumulatedSeconds +
      (_segmentStart != null
          ? DateTime.now().difference(_segmentStart!).inSeconds
          : 0);

  void _recomputeCalorieBase(int activeSeconds) {
    final est = HikeCalorieCalculator.estimateTrack(
      points: _points,
      activeDurationSeconds: activeSeconds,
      profile: _calorieProfile,
      fallbackDistanceMeters: _distanceMeters,
      fallbackElevGainMeters: _elevGainMeters,
      fallbackElevLossMeters: _elevLossMeters,
    );
    _baseCaloriesKcal = est.totalKcal;
    _baseCaloriesSeconds = activeSeconds;
  }

  double _liveCaloriesFor(int activeSeconds) {
    if (activeSeconds <= 0) return 0.0;
    if (activeSeconds < _baseCaloriesSeconds) {
      _recomputeCalorieBase(activeSeconds);
      return _baseCaloriesKcal;
    }
    final extraSec = (activeSeconds - _baseCaloriesSeconds).toDouble();
    if (extraSec <= 0) return _baseCaloriesKcal;
    return _baseCaloriesKcal +
        HikeCalorieCalculator.standingKcal(
          profile: _calorieProfile,
          durationSeconds: extraSec,
        );
  }

  void _onCalorieProfileChanged() {
    if (state is HikeTrackRecording) {
      final activeSec = _currentActiveSeconds();
      _recomputeCalorieBase(activeSec);
      _emitRecording();
    } else if (state is HikeTrackPaused) {
      _recomputeCalorieBase(_accumulatedSeconds);
      emit(
        HikeTrackPaused(
          points: List.unmodifiable(_points),
          distanceMeters: _distanceMeters,
          activeDurationSeconds: _accumulatedSeconds,
          elevGainMeters: _elevGainMeters,
          elevLossMeters: _elevLossMeters,
          caloriesKcal: _baseCaloriesKcal,
        ),
      );
    } else if (state is HikeTrackStopped) {
      final stopped = state as HikeTrackStopped;
      final est = HikeCalorieCalculator.estimateSavedTrack(
        stopped.track,
        _calorieProfile,
      );
      emit(
        HikeTrackStopped(
          stopped.track.copyWith(
            caloriesKcal: est.totalKcal,
            bodyWeightKg: est.bodyWeightKg,
            packWeightKg: est.packWeightKg,
            terrainFactor: est.terrainFactor,
            usedDefaultBodyWeight: est.usedDefaultBodyWeight,
          ),
          tripId: stopped.tripId,
        ),
      );
    }
  }

  Future<void> _subscribeToPosition() async {
    await _positionSub?.cancel();
    _positionSub = null;
    // Allow any pending stream cancel to fully clear in geolocator_apple
    await Future.delayed(const Duration(milliseconds: 50));

    _positionSub = _location.positions().listen(
      _onPosition,
      onError: (e) => debugPrint('[HikeTrackCubit] position error: $e'),
    );
  }

  void _onPosition(Position pos) {
    // The map's own stream is stopped while a hike records, so feed the
    // GPS HUD from the hike stream instead (no extra subscription).
    GpsFixStore.instance.report(pos);
    final point = HikePoint(
      lat: pos.latitude,
      lon: pos.longitude,
      altitudeMeters: pos.altitude,
      timestamp: DateTime.now(),
    );

    if (_points.isEmpty) {
      _points.add(point);
      _recomputeCalorieBase(_currentActiveSeconds());
      _emitRecording();
      return;
    }

    final last = _points.last;
    final dist = haversineMeters(last.lat, last.lon, point.lat, point.lon);

    if (dist < _minDistanceMeters) return;

    // Accumulate distance
    _distanceMeters += dist;

    // Accumulate elevation with dead-band filter
    final elevDelta = point.altitudeMeters - last.altitudeMeters;
    if (elevDelta.abs() >= _elevDeadBandMeters) {
      if (elevDelta > 0) {
        _elevGainMeters += elevDelta;
      } else {
        _elevLossMeters += elevDelta.abs();
      }
    }

    _points.add(point);
    final activeSec = _currentActiveSeconds();
    _recomputeCalorieBase(activeSec);
    _emitRecording();

    if (_points.length % 5 == 0) {
      final now = DateTime.now();
      final prof = _calorieProfile;
      _service.saveInProgress(
        HikeTrack(
          id: _activeHikeId ?? _uuid.v4(),
          name: _defaultName(_hikeStartTime ?? now),
          points: List.unmodifiable(_points),
          startTime: _hikeStartTime ?? now,
          endTime: now,
          totalDistanceMeters: _distanceMeters,
          activeDurationSeconds: activeSec,
          elevationGainMeters: _elevGainMeters,
          elevationLossMeters: _elevLossMeters,
          caloriesKcal: _baseCaloriesKcal,
          bodyWeightKg: prof.effectiveBodyWeightKg,
          packWeightKg: prof.effectivePackWeightKg,
          terrainFactor: prof.terrain.factor,
          usedDefaultBodyWeight: !prof.hasCustomBodyWeight,
        ),
      );
    }
  }

  void _emitRecording() {
    final activeSeconds = _currentActiveSeconds();
    final kcal = _liveCaloriesFor(activeSeconds);

    emit(
      HikeTrackRecording(
        points: List.unmodifiable(_points),
        distanceMeters: _distanceMeters,
        activeDurationSeconds: activeSeconds,
        elevGainMeters: _elevGainMeters,
        elevLossMeters: _elevLossMeters,
        caloriesKcal: kcal,
      ),
    );
  }

  void _startDurationTimer() {
    _durationTimer?.cancel();
    _durationTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (state is HikeTrackRecording) {
        _emitRecording();
      }
    });
  }

  String _defaultName(DateTime dt) {
    final month = dt.month.toString().padLeft(2, '0');
    final day = dt.day.toString().padLeft(2, '0');
    final hour = dt.hour > 12 ? dt.hour - 12 : (dt.hour == 0 ? 12 : dt.hour);
    final minute = dt.minute.toString().padLeft(2, '0');
    final ampm = dt.hour >= 12 ? 'PM' : 'AM';
    return 'Hike — $month/$day/${dt.year} $hour:$minute $ampm';
  }

  @override
  Future<void> close() {
    _positionSub?.cancel();
    _prefsSub?.cancel();
    LowPowerPrefs.instance.removeListener(_onLowPowerChanged);
    _durationTimer?.cancel();
    return super.close();
  }
}
