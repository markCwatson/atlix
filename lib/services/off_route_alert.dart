import 'package:equatable/equatable.dart';

/// Tuning for [OffRouteDetector].
class OffRouteConfig {
  /// Distance from the route that counts as off route.
  final double thresholdMeters;

  /// Back within this distance clears the alert (and any mute).
  final double clearMeters;

  /// Consecutive off-route GPS fixes that trigger the alert.
  final int requiredSamples;

  /// Or: off route this long (with at least [minSamplesForSustain] fixes).
  final Duration sustain;
  final int minSamplesForSustain;

  /// While alerting and not muted, buzz again this often.
  final Duration repeatEvery;

  const OffRouteConfig({
    this.thresholdMeters = 50,
    this.clearMeters = 35,
    this.requiredSamples = 3,
    this.sustain = const Duration(seconds: 8),
    this.minSamplesForSustain = 2,
    this.repeatEvery = const Duration(seconds: 45),
  });
}

/// Where the off-route alert stands.
class OffRouteStatus extends Equatable {
  final bool alerting;
  final bool muted;

  /// Latest distance from the route, in meters (null when unknown).
  final double? offRouteMeters;

  /// Consecutive off-route fixes seen before the alert fired.
  final int strikes;
  final DateTime? firstStrikeAt;
  final DateTime? lastBuzzAt;

  /// Increments every time the phone should vibrate.
  final int buzzCount;

  const OffRouteStatus({
    this.alerting = false,
    this.muted = false,
    this.offRouteMeters,
    this.strikes = 0,
    this.firstStrikeAt,
    this.lastBuzzAt,
    this.buzzCount = 0,
  });

  static const idle = OffRouteStatus();

  /// Banner is visible while alerting and not muted.
  bool get showBanner => alerting && !muted;

  OffRouteStatus _copy({
    bool? muted,
    double? offRouteMeters,
    int? strikes,
    DateTime? firstStrikeAt,
    DateTime? lastBuzzAt,
    int? buzzCount,
  }) => OffRouteStatus(
    alerting: alerting,
    muted: muted ?? this.muted,
    offRouteMeters: offRouteMeters ?? this.offRouteMeters,
    strikes: strikes ?? this.strikes,
    firstStrikeAt: firstStrikeAt ?? this.firstStrikeAt,
    lastBuzzAt: lastBuzzAt ?? this.lastBuzzAt,
    buzzCount: buzzCount ?? this.buzzCount,
  );

  @override
  List<Object?> get props => [
    alerting,
    muted,
    offRouteMeters,
    strikes,
    firstStrikeAt,
    lastBuzzAt,
    buzzCount,
  ];
}

/// Debounced off-route state machine fed with RouteProgress.offRouteMeters
/// on every GPS fix. A single jittery fix never alerts; the alert fires
/// after [OffRouteConfig.requiredSamples] consecutive fixes at or beyond the
/// threshold (or a sustained departure), stays on until the user is back
/// within [OffRouteConfig.clearMeters] (hysteresis), and Mute silences it
/// until then.
class OffRouteDetector {
  final OffRouteConfig config;
  const OffRouteDetector([this.config = const OffRouteConfig()]);

  OffRouteStatus step(OffRouteStatus s, double? meters, DateTime now) {
    if (meters == null || meters.isNaN) return s;
    if (s.alerting) {
      if (meters < config.clearMeters) {
        // Back on route: clear the alert and reset the mute.
        return OffRouteStatus(offRouteMeters: meters, buzzCount: s.buzzCount);
      }
      final due =
          !s.muted &&
          (s.lastBuzzAt == null ||
              now.difference(s.lastBuzzAt!) >= config.repeatEvery);
      return s._copy(
        offRouteMeters: meters,
        lastBuzzAt: due ? now : null,
        buzzCount: due ? s.buzzCount + 1 : null,
      );
    }
    if (meters >= config.thresholdMeters) {
      final strikes = s.strikes + 1;
      final first = s.firstStrikeAt ?? now;
      final trigger =
          strikes >= config.requiredSamples ||
          (strikes >= config.minSamplesForSustain &&
              now.difference(first) >= config.sustain);
      if (trigger) {
        return OffRouteStatus(
          alerting: true,
          offRouteMeters: meters,
          strikes: strikes,
          firstStrikeAt: first,
          lastBuzzAt: now,
          buzzCount: s.buzzCount + 1,
        );
      }
      return s._copy(
        offRouteMeters: meters,
        strikes: strikes,
        firstStrikeAt: first,
      );
    }
    return OffRouteStatus(offRouteMeters: meters, buzzCount: s.buzzCount);
  }

  /// Silences the current alert until the user is back on route.
  OffRouteStatus mute(OffRouteStatus s) =>
      s.alerting ? s._copy(muted: true) : s;
}
