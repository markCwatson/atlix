import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

/// What the next map tap should set while the user is picking a point.
enum ShotPickMode {
  /// Not picking; map taps behave normally.
  none,

  /// The next tap (or long-press) sets the shooter / origin point.
  shooter,

  /// The next tap (or long-press) moves the target of the active shot.
  target,
}

/// Where ballistics are computed *from*.
///
/// By default the shooter origin is the user's current location (GPS). When
/// [customLat]/[customLon] are set, shots are computed from that point
/// instead, e.g. to plan a shot from a stand or across a valley.
class ShooterOriginState extends Equatable {
  final double? customLat;
  final double? customLon;
  final ShotPickMode pickMode;

  const ShooterOriginState({
    this.customLat,
    this.customLon,
    this.pickMode = ShotPickMode.none,
  });

  /// True when a custom origin replaces the current location.
  bool get isCustom => customLat != null && customLon != null;

  bool get isPicking => pickMode != ShotPickMode.none;

  /// The origin to use: the custom point when set, otherwise the given
  /// current location (which may be null while GPS is still acquiring).
  (double, double)? resolve(double? currentLat, double? currentLon) {
    if (isCustom) return (customLat!, customLon!);
    if (currentLat == null || currentLon == null) return null;
    return (currentLat, currentLon);
  }

  @override
  List<Object?> get props => [customLat, customLon, pickMode];
}

class ShooterOriginCubit extends Cubit<ShooterOriginState> {
  ShooterOriginCubit() : super(const ShooterOriginState());

  /// Use [lat]/[lon] as the shooter origin. Ends any pending pick.
  void setCustom(double lat, double lon) =>
      emit(ShooterOriginState(customLat: lat, customLon: lon));

  /// Back to the user's current location. Ends any pending pick.
  void useGps() => emit(const ShooterOriginState());

  /// Wait for the next map tap to set the shooter or move the target.
  /// Keeps the current custom origin (if any) while picking.
  void startPick(ShotPickMode mode) => emit(
    ShooterOriginState(
      customLat: state.customLat,
      customLon: state.customLon,
      pickMode: mode,
    ),
  );

  /// Abort a pending pick without changing the origin.
  void cancelPick() => startPick(ShotPickMode.none);
}
