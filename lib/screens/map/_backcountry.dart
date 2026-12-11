part of 'map_screen.dart';

// ignore_for_file: invalid_use_of_protected_member, library_private_types_in_public_api

/// Campsite & Backcountry Essentials glue for [_MapScreenState]. All UI and
/// logic live in lib/widgets/backcountry/; this only wires it to the map.
extension _MapScreenBackcountry on _MapScreenState {
  /// Sun/moon/tonight card + Truck/Camp + Share Trip Plan for the pin sheet.
  Widget _pinBackcountrySection(BuildContext sheetCtx, Poi poi) {
    final target = _backToCamp.state.target;
    return PinBackcountrySection(
      latitude: poi.latitude,
      longitude: poi.longitude,
      activeKind: target != null && target.poiId == poi.id ? target.kind : null,
      onFullForecast: () {
        Navigator.pop(sheetCtx);
        _openLocationWeather(
          poi.latitude,
          poi.longitude,
          title: poi.displayName,
        );
      },
      onSetTarget: (kind) {
        Navigator.pop(sheetCtx);
        _backToCamp.setTarget(
          CampTarget(
            kind: kind,
            latitude: poi.latitude,
            longitude: poi.longitude,
            name: poi.displayName,
            poiId: poi.id,
          ),
        );
      },
      onShareTripPlan: () {
        Navigator.pop(sheetCtx);
        TripPlanSheet.show(
          context,
          latitude: poi.latitude,
          longitude: poi.longitude,
          title: poi.displayName,
          notes: poi.note,
        );
      },
    );
  }

  List<LatLon> _activeHikeCrumbs() {
    final s = context.read<HikeTrackCubit>().state;
    final points = s is HikeTrackRecording
        ? s.points
        : s is HikeTrackPaused
        ? s.points
        : const <HikePoint>[];
    return [for (final p in points) (lat: p.lat, lon: p.lon)];
  }

  /// Compact Back to Truck / Camp banner (only while toggled on).
  Widget _backToCampHud() {
    return BlocBuilder<BackToCampCubit, BackToCampState>(
      bloc: _backToCamp,
      builder: (context, s) {
        final target = s.target;
        if (!s.showHud || target == null) return const SizedBox.shrink();
        return Positioned(
          top: MediaQuery.of(context).padding.top + 76,
          left: 60,
          right: 60,
          child: Center(
            child: BackToCampHud(
              target: target,
              position: () {
                final lat = _effectiveLat;
                final lon = _effectiveLon;
                return lat == null || lon == null ? null : (lat: lat, lon: lon);
              },
              facing: () => _heading ?? _mapBearing,
              breadcrumbs: _activeHikeCrumbs,
              onClose: _backToCamp.hideHud,
            ),
          ),
        );
      },
    );
  }

  /// Opened from the hike control sheet.
  Future<void> _showBackToCampMenu() async {
    final crumbs = _activeHikeCrumbs();
    final action = await BackToCampSheet.show(
      context,
      target: _backToCamp.state.target,
      hudVisible: _backToCamp.state.hudVisible,
      hasHikeStart: crumbs.isNotEmpty,
    );
    if (!mounted) return;
    switch (action) {
      case null:
        return;
      case BackToCampAction.toggleHud:
        _backToCamp.state.hudVisible
            ? _backToCamp.hideHud()
            : _backToCamp.showHud();
      case BackToCampAction.useHikeStart:
        await _backToCamp.setTarget(
          CampTarget(
            kind: CampTargetKind.truck,
            latitude: crumbs.first.lat,
            longitude: crumbs.first.lon,
            name: 'Hike start',
          ),
        );
      case BackToCampAction.useCurrentSpot:
        final lat = _effectiveLat;
        final lon = _effectiveLon;
        if (lat == null || lon == null) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Waiting for your location')),
          );
          return;
        }
        await _backToCamp.setTarget(
          CampTarget(
            kind: CampTargetKind.camp,
            latitude: lat,
            longitude: lon,
            name: 'Marked spot',
          ),
        );
      case BackToCampAction.clear:
        await _backToCamp.clear();
    }
  }
}
