part of 'map_screen.dart';

// ignore_for_file: invalid_use_of_protected_member, library_private_types_in_public_api

/// AI identification entry point for [_MapScreenState]: one button that
/// covers plant, animal photo, footprint and scat identification plus the
/// saved identifications.
extension _MapScreenAiId on _MapScreenState {
  Widget _aiButton({
    required bool isPro,
    required bool isBusy,
    required VoidCallback onTap,
  }) {
    return SizedBox(
      width: 44,
      height: 44,
      child: FloatingActionButton(
        heroTag: 'ai_identify',
        mini: true,
        backgroundColor: isPro ? Colors.black87 : Colors.grey[800],
        onPressed: isBusy ? null : onTap,
        child: isBusy
            ? const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Colors.purpleAccent,
                ),
              )
            : Stack(
                alignment: Alignment.center,
                children: [
                  Icon(
                    Icons.auto_awesome,
                    color: isPro ? Colors.purpleAccent : Colors.white38,
                    size: 20,
                  ),
                  if (!isPro)
                    const Positioned(
                      right: -2,
                      bottom: -2,
                      child: Icon(Icons.lock, color: Colors.white54, size: 10),
                    ),
                ],
              ),
      ),
    );
  }

  /// First level: new identification (Pro) vs saved identifications (free).
  void _showAiMenu(BuildContext context, {required bool isPro}) {
    showToolbarSheet<void>(
      context,
      builder: (ctx) => AiMenuSheet(
        isPro: isPro,
        onNew: () {
          Navigator.pop(ctx);
          _showAiTypePicker();
        },
        onUpgrade: () {
          Navigator.pop(ctx);
          _showUpgradeSheet(context);
        },
        onSaved: () {
          Navigator.pop(ctx);
          _showSavedIdentifications();
        },
      ),
    );
  }

  /// New identification: pick plant or one of the animal classifiers.
  void _showAiTypePicker() {
    if (!context.read<SubscriptionCubit>().isPro) {
      _showUpgradeSheet(context);
      return;
    }
    showToolbarSheet<void>(
      context,
      builder: (ctx) => AiTypeSheet(
        onPlant: () {
          Navigator.pop(ctx);
          _showPlantPartPicker(context);
        },
        onTrace: (type, source) => _startCapture(ctx, type, source),
      ),
    );
  }

  /// Saved identifications: the plant and animal lists formerly in History.
  void _showSavedIdentifications() {
    showToolbarSheet<void>(
      context,
      builder: (ctx) => SavedIdentificationsSheet(
        onPlants: () => _openSavedPlants(ctx),
        onAnimals: () => _openSavedTracks(ctx),
      ),
    );
  }
}
