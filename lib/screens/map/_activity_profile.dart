part of 'map_screen.dart';

// ignore_for_file: invalid_use_of_protected_member, library_private_types_in_public_api

/// Activity Profile wiring for the map: hides hunting-only tools in
/// Hiking & Camping and opens the Settings sheet.
extension _MapScreenActivityProfile on _MapScreenState {
  ActivityProfile get _activityProfile =>
      context.read<ActivityProfileCubit>().state;

  /// Applies a profile change: dismisses hunting-only overlays it hides and
  /// restores shot lines when ballistics comes back.
  Future<void> _onActivityProfileChanged(
    ActivityProfile previous,
    ActivityProfile next,
  ) async {
    if (!mounted) return;
    if (!next.showSetback && _setbackOverlayEnabled) {
      await _toggleSetbackOverlay(); // turns it off
      if (!mounted) return;
    }
    if (!next.showBallistics && previous.showBallistics) {
      _cancelPick();
      _clearAllLines();
    }
    setState(() {});
    _syncShooterPin(); // hidden with ballistics, back when it returns
    if (next.showBallistics && !previous.showBallistics) {
      final ps = context.read<ProfileCubit>().state;
      if (ps is ProfileLoaded && _mapboxMap != null) {
        await _loadSavedLines(profileId: ps.profile.id);
      }
    }
  }

  Widget _settingsButton() => _mapButton(Icons.settings, _openSettings);

  void _openSettings() {
    final cubit = context.read<ActivityProfileCubit>();
    showToolbarSheet<void>(
      context,
      builder: (_) =>
          SettingsSheet(current: cubit.state, onSelect: cubit.select),
    );
  }
}
