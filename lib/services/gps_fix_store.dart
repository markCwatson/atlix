import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart' as geo;

/// The latest GPS fix the app already received, shared with the GPS HUD.
///
/// This never starts its own location subscription. The map's position
/// stream, its initial `getCurrentPosition`, and the hike tracker's stream
/// (which replaces the map stream while a hike records) push their fixes
/// here, so the HUD adds no extra GPS wake-ups.
class GpsFixStore extends ChangeNotifier {
  GpsFixStore._();

  static final GpsFixStore instance = GpsFixStore._();

  GpsFix? _latest;
  bool _denied = false;

  GpsFix? get latest => _latest;

  /// True when location permission is denied or services are off.
  bool get denied => _denied;

  void report(geo.Position p, {DateTime? receivedAt}) {
    _denied = false;
    _latest = GpsFix.fromPosition(p, receivedAt: receivedAt ?? DateTime.now());
    notifyListeners();
  }

  /// A fix without accuracy data (e.g. a restored hike point).
  void reportPoint({
    required double latitude,
    required double longitude,
    double? altitude,
    required DateTime timestamp,
  }) {
    _denied = false;
    _latest = GpsFix(
      latitude: latitude,
      longitude: longitude,
      altitude: altitude,
      timestamp: timestamp,
      receivedAt: DateTime.now(),
    );
    notifyListeners();
  }

  void reportDenied() {
    if (_denied) return;
    _denied = true;
    notifyListeners();
  }

  @visibleForTesting
  void reset() {
    _latest = null;
    _denied = false;
  }
}

/// One GPS fix as shown by the HUD. Null fields mean "not reported".
@immutable
class GpsFix {
  final double latitude;
  final double longitude;

  /// Horizontal accuracy radius in meters.
  final double? accuracy;
  final double? altitude;
  final double? altitudeAccuracy;

  /// Ground speed in m/s.
  final double? speed;

  /// Course over ground in degrees (true north), when moving.
  final double? heading;
  final DateTime timestamp;
  final DateTime receivedAt;

  const GpsFix({
    required this.latitude,
    required this.longitude,
    this.accuracy,
    this.altitude,
    this.altitudeAccuracy,
    this.speed,
    this.heading,
    required this.timestamp,
    required this.receivedAt,
  });

  factory GpsFix.fromPosition(geo.Position p, {required DateTime receivedAt}) {
    // geolocator 13 on this app has no hasX flags: unknown values arrive as
    // 0 (accuracy) or are otherwise inferred from validity.
    double? positive(double v) => v.isFinite && v > 0 ? v : null;
    return GpsFix(
      latitude: p.latitude,
      longitude: p.longitude,
      accuracy: positive(p.accuracy),
      altitude: p.altitude.isFinite ? p.altitude : null,
      altitudeAccuracy: positive(p.altitudeAccuracy),
      speed: p.speed.isFinite && p.speed >= 0 ? p.speed : null,
      heading: p.heading.isFinite && p.heading >= 0 ? p.heading : null,
      timestamp: p.timestamp,
      receivedAt: receivedAt,
    );
  }

  /// Age of the fix at [now]. Uses the platform timestamp when it is sane,
  /// otherwise when the app received it.
  Duration ageAt(DateTime now) {
    var ref = timestamp;
    // Some platforms report epoch 0 or a clock far from ours.
    if (ref.millisecondsSinceEpoch <= 0 ||
        ref.difference(receivedAt).abs() > const Duration(minutes: 10)) {
      ref = receivedAt;
    }
    final d = now.difference(ref);
    return d.isNegative ? Duration.zero : d;
  }
}
