import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:equatable/equatable.dart';

import '../ballistics/shot_geometry.dart';
import '../ballistics/solver.dart';
import '../models/rifle_profile.dart';
import '../models/shot_solution.dart';
import '../models/weather_data.dart';
import '../services/elevation_service.dart';
import '../services/weather_service.dart';

// --- States ---

abstract class SolutionState extends Equatable {
  const SolutionState();
  @override
  List<Object?> get props => [];
}

class SolutionIdle extends SolutionState {
  const SolutionIdle();
}

class SolutionComputing extends SolutionState {
  const SolutionComputing();
}

class SolutionReady extends SolutionState {
  final ShotSolution solution;
  final String? lineId;

  /// True when the shot was computed from a user-picked origin instead of the
  /// current location.
  final bool customOrigin;

  /// False when terrain elevation could not be looked up (e.g. offline) and
  /// the shot was computed as level.
  final bool elevationAvailable;
  const SolutionReady(
    this.solution, {
    this.lineId,
    this.customOrigin = false,
    this.elevationAvailable = true,
  });
  @override
  List<Object?> get props => [
    solution,
    lineId,
    customOrigin,
    elevationAvailable,
  ];
}

class SolutionError extends SolutionState {
  final String message;
  const SolutionError(this.message);
  @override
  List<Object?> get props => [message];
}

// --- Cubit ---

class SolutionCubit extends Cubit<SolutionState> {
  final WeatherService _weather;
  final ElevationService _elevation;

  SolutionCubit({
    required WeatherService weatherService,
    required ElevationService elevationService,
  }) : _weather = weatherService,
       _elevation = elevationService,
       super(const SolutionIdle());

  /// Compute a shot solution from shooter → target.
  ///
  /// If [manualWeather] is provided, it is used directly instead of fetching
  /// from the weather API (free-tier users or manual entry).
  ///
  /// Terrain elevation is sampled at BOTH the shooter and the target, so the
  /// shot angle and density altitude are right for any origin. When
  /// [customOrigin] is true the shooter is a user-picked point (not the
  /// current location), so live weather is fetched where the shooter stands.
  ///
  /// Otherwise, if [skipWeatherApi] is true, standard atmosphere defaults are
  /// used. Wind overrides via [windSpeedMph]/[windDirectionDeg] are applied
  /// on top of whatever weather source is used.
  Future<void> compute({
    required RifleProfile profile,
    required double shooterLat,
    required double shooterLon,
    required double targetLat,
    required double targetLon,
    String? lineId,
    bool customOrigin = false,
    double? windSpeedMph,
    double? windDirectionDeg,
    bool skipWeatherApi = false,
    WeatherData? manualWeather,
  }) async {
    emit(const SolutionComputing());
    try {
      // Elevation is always needed (free API, not weather-related)
      final elevFuture = _elevation.getElevationPairFeetOrNull(
        shooterLat,
        shooterLon,
        targetLat,
        targetLon,
      );

      WeatherData weather;
      (double, double)? elevPair;

      if (manualWeather != null) {
        // Manual entry: use the user-provided weather data directly
        weather = manualWeather;
        elevPair = await elevFuture;
      } else if (skipWeatherApi) {
        // Free tier: use standard atmosphere at shooter's elevation, no weather API call
        elevPair = await elevFuture;
        weather = WeatherData.standard(altitudeFt: elevPair?.$1 ?? 0);
      } else {
        // Pro tier: fetch live weather in parallel with elevation
        final results = await Future.wait([
          customOrigin
              ? _weather.fetchWeather(shooterLat, shooterLon)
              : _weather.fetchWeather(targetLat, targetLon),
          elevFuture,
        ]);
        weather = results[0] as WeatherData;
        elevPair = results[1] as (double, double)?;
      }

      // Offline / failed lookup: fall back to a level shot.
      final elevationAvailable = elevPair != null;
      final (shooterElevFt, targetElevFt) = elevPair ?? (0.0, 0.0);

      // Override wind when provided (on top of any weather source)
      if (windSpeedMph != null && windDirectionDeg != null) {
        weather = weather.withWind(
          windSpeedMph: windSpeedMph,
          windDirectionDeg: windDirectionDeg,
        );
      }

      // Geometry (origin → target, so wind is relative to the shot line)
      final geometry = ShotGeometry.compute(
        originLat: shooterLat,
        originLon: shooterLon,
        targetLat: targetLat,
        targetLon: targetLon,
        originElevationFt: shooterElevFt,
        targetElevationFt: targetElevFt,
      );

      if (geometry.horizontalRangeYards < 1) {
        emit(const SolutionError('Target too close'));
        return;
      }

      final solution = BallisticSolver.solve(
        profile: profile,
        weather: weather,
        horizontalRangeYards: geometry.horizontalRangeYards,
        elevationDiffFt: geometry.elevationDiffFt,
        shootingAzimuthDeg: geometry.azimuthDeg,
      );

      emit(
        SolutionReady(
          solution,
          lineId: lineId,
          customOrigin: customOrigin,
          elevationAvailable: elevationAvailable,
        ),
      );
    } catch (e) {
      emit(SolutionError('Computation failed: $e'));
    }
  }

  void clear() => emit(const SolutionIdle());

  void show(
    ShotSolution solution, {
    String? lineId,
    bool customOrigin = false,
  }) =>
      emit(SolutionReady(solution, lineId: lineId, customOrigin: customOrigin));
}
