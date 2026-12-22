import 'package:flutter/foundation.dart';

/// The phone's active in-app waypoint directions, as the car screen needs
/// them: where to go and what to call it.
@immutable
class CarPhoneDirectionsTarget {
  final String name;
  final double lat;
  final double lon;

  /// Phone travel mode ("driving" or "walking"). The car always routes by
  /// road like its own waypoint navigation.
  final String mode;

  const CarPhoneDirectionsTarget({
    required this.name,
    required this.lat,
    required this.lon,
    this.mode = 'driving',
  });

  /// Stable id for the car's route cache, derived from the coordinates.
  String get id => 'phone:${lat.toStringAsFixed(6)},${lon.toStringAsFixed(6)}';

  /// The "phoneDirections" message payload (JSON-encodable).
  Map<String, dynamic> toJson() => {
    'active': true,
    'id': id,
    'name': name,
    'lat': lat,
    'lon': lon,
    'mode': mode,
  };

  /// Payload for "no phone directions".
  static const Map<String, dynamic> inactiveJson = {'active': false};

  /// Same destination (within ~1 m) regardless of name or mode.
  bool sameDestination(CarPhoneDirectionsTarget other) =>
      (lat - other.lat).abs() < 1e-5 && (lon - other.lon).abs() < 1e-5;

  @override
  bool operator ==(Object other) =>
      other is CarPhoneDirectionsTarget &&
      other.name == name &&
      other.lat == lat &&
      other.lon == lon &&
      other.mode == mode;

  @override
  int get hashCode => Object.hash(name, lat, lon, mode);
}

/// Shared state between the phone's [WaypointDirectionsCubit] and the
/// [CarBridge]. The cubit publishes starts, target changes and ends here;
/// the bridge forwards them to CarPlay / Android Auto. When the driver ends
/// navigation on the car, the bridge calls [endFromCar], which the cubit
/// listens to so the phone ends its directions too.
///
/// Plain Dart (no platform channels), so it is inert when the car bridge is
/// disabled: publishing with no listener changes nothing on the phone.
class CarPhoneDirections extends ChangeNotifier {
  CarPhoneDirections();

  /// App-wide instance used by MapScreen's directions cubit and the bridge.
  static final CarPhoneDirections instance = CarPhoneDirections();

  CarPhoneDirectionsTarget? _target;
  final List<VoidCallback> _endFromCarListeners = [];

  /// Active phone directions, or null when none.
  CarPhoneDirectionsTarget? get target => _target;

  bool get active => _target != null;

  /// Called by the phone cubit when directions start, switch target or mode.
  void publish(CarPhoneDirectionsTarget t) {
    if (_target == t) return;
    _target = t;
    notifyListeners();
  }

  /// Called by the phone cubit when directions end (or the map closes).
  void publishEnded() {
    if (_target == null) return;
    _target = null;
    notifyListeners();
  }

  void addEndFromCarListener(VoidCallback cb) => _endFromCarListeners.add(cb);

  void removeEndFromCarListener(VoidCallback cb) =>
      _endFromCarListeners.remove(cb);

  /// The driver ended navigation on the car screen.
  void endFromCar() {
    if (_target == null) return;
    _target = null;
    for (final cb in List.of(_endFromCarListeners)) {
      cb();
    }
    notifyListeners();
  }
}
