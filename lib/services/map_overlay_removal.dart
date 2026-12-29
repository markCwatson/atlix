/// One map overlay that can be switched off by "Remove all overlays".
class MapOverlayToggle {
  const MapOverlayToggle({required this.isOn, required this.toggle});

  /// Whether the overlay is currently on.
  final bool Function() isOn;

  /// The overlay's own toggle, the same one its Layers row uses.
  final Future<void> Function() toggle;
}

/// Turns off every overlay in [toggles] that is on, one after another, using
/// each overlay's own toggle so the off state is kept exactly as it is when
/// the user switches them off one by one. Returns how many were turned off.
Future<int> removeAllMapOverlays(Iterable<MapOverlayToggle> toggles) async {
  var removed = 0;
  for (final t in toggles) {
    if (!t.isOn()) continue;
    await t.toggle();
    removed++;
  }
  return removed;
}
