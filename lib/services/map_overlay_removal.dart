import 'package:flutter/foundation.dart';

/// One map overlay that can be switched off by "Remove all overlays".
class MapOverlayToggle {
  const MapOverlayToggle({required this.isOn, required this.toggle});

  /// Whether the overlay is currently on.
  final bool Function() isOn;

  /// The overlay's own toggle, the same one its Layers row uses.
  final Future<void> Function() toggle;
}

/// Turns off every overlay in [toggles] that is on, using each overlay's own
/// toggle so the off state is kept exactly as it is when the user switches
/// them off one by one.
///
/// Every removal starts before this returns, so one slow removal can't hold
/// up the others. [onStarted] runs right after they start, with how many
/// were turned off. A removal that fails is logged and doesn't stop the
/// rest. Returns how many were turned off once every removal has finished.
Future<int> removeAllMapOverlays(
  Iterable<MapOverlayToggle> toggles, {
  void Function(int removed)? onStarted,
}) async {
  final pending = <Future<void>>[];
  for (final t in toggles) {
    if (!t.isOn()) continue;
    pending.add(
      Future<void>.sync(t.toggle).catchError((Object e) {
        debugPrint('[MapOverlayRemoval] could not remove an overlay: $e');
      }),
    );
  }
  if (pending.isNotEmpty) onStarted?.call(pending.length);
  await Future.wait(pending);
  return pending.length;
}
