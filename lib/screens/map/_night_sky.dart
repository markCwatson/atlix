part of 'map_screen.dart';

// ignore_for_file: invalid_use_of_protected_member, library_private_types_in_public_api

/// Night Sky (Tonight's Sky + Star Finder) and AR Compass handlers for [_MapScreenState].
extension _MapScreenNightSky on _MapScreenState {
  Widget _nightSkyButton({required bool isPro}) {
    return SizedBox(
      width: 44,
      height: 44,
      child: FloatingActionButton(
        key: const Key('left-tool-night-sky'),
        heroTag: 'night_sky_menu',
        mini: true,
        tooltip: 'Night Sky',
        backgroundColor: isPro ? Colors.black87 : Colors.grey[800]!,
        onPressed: () => _showNightSkyMenu(context, isPro: isPro),
        child: Stack(
          alignment: Alignment.center,
          children: [
            Icon(
              Icons.nights_stay,
              color: isPro ? Colors.white : Colors.white38,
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

  Future<({double lat, double lon})> _resolveSkyCoordinates() async {
    final cam = await _mapboxMap?.getCameraState();
    final lat = _effectiveLat ?? cam?.center.coordinates.lat.toDouble() ?? 44.6488;
    final lon = _effectiveLon ?? cam?.center.coordinates.lng.toDouble() ?? -63.5752;
    return (lat: lat, lon: lon);
  }

  static double _initialBearingDeg(
    double lat1Deg,
    double lon1Deg,
    double lat2Deg,
    double lon2Deg,
  ) {
    final lat1 = lat1Deg * math.pi / 180.0;
    final lat2 = lat2Deg * math.pi / 180.0;
    final dLon = (lon2Deg - lon1Deg) * math.pi / 180.0;
    final y = math.sin(dLon) * math.cos(lat2);
    final x = math.cos(lat1) * math.sin(lat2) - math.sin(lat1) * math.cos(lat2) * math.cos(dLon);
    return (math.atan2(y, x) * 180.0 / math.pi + 360.0) % 360.0;
  }

  void _showNightSkyMenu(BuildContext context, {required bool isPro}) {
    final nav = Navigator.of(context);
    showToolbarSheet<void>(
      context,
      builder: (ctx) => ToolbarSheetScaffold(
        title: 'Night Sky',
        children: [
          ToolbarSheetOption(
            icon: Icons.bedtime_outlined,
            color: Colors.white,
            label: "Tonight's Sky",
            subtitle: 'Twilight, moon phase, clouds, planets, meteors & ISS',
            locked: !isPro,
            onTap: () async {
              Navigator.pop(ctx);
              if (!isPro) {
                _showUpgradeSheet(context);
                return;
              }
              final pos = await _resolveSkyCoordinates();
              if (!mounted) return;
              nav.push(
                MaterialPageRoute(
                  builder: (_) => NightSkyScreen(
                    lat: pos.lat,
                    lon: pos.lon,
                    locationLabel: 'Current Location',
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 10),
          ToolbarSheetOption(
            icon: Icons.auto_awesome,
            color: Colors.white,
            label: 'Star Finder',
            subtitle: 'Point at the sky for stars, constellations & planets',
            locked: !isPro,
            onTap: () async {
              Navigator.pop(ctx);
              if (!isPro) {
                _showUpgradeSheet(context);
                return;
              }
              final pos = await _resolveSkyCoordinates();
              if (!mounted) return;
              nav.push(
                MaterialPageRoute(
                  builder: (_) => StarFinderScreen(lat: pos.lat, lon: pos.lon),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  void _showCompassMenu(BuildContext context) {
    final nav = Navigator.of(context);
    showToolbarSheet<void>(
      context,
      builder: (ctx) => ToolbarSheetScaffold(
        title: 'Compass',
        children: [
          ToolbarSheetOption(
            icon: Icons.explore,
            color: Colors.white,
            label: _compassEnabled ? 'Disable Map Compass' : 'Map Heading Mode',
            subtitle: 'Rotate the map to match device heading',
            active: _compassEnabled,
            onTap: () {
              Navigator.pop(ctx);
              if (_heading == null) {
                AppNotification.warning(
                  context,
                  'Compass not available on this device',
                );
                return;
              }
              setState(() => _compassEnabled = !_compassEnabled);
              if (!_compassEnabled) {
                _mapboxMap?.flyTo(
                  CameraOptions(bearing: 0),
                  MapAnimationOptions(duration: 300),
                );
              } else {
                _updateMapBearing();
              }
            },
          ),
          const SizedBox(height: 10),
          ToolbarSheetOption(
            icon: Icons.camera_alt_outlined,
            color: Colors.white,
            label: 'AR Compass',
            subtitle: 'Live camera heading ring with degrees, arcminutes & true north',
            onTap: () async {
              Navigator.pop(ctx);
              final pos = await _resolveSkyCoordinates();
              double? targetBearing;
              String? targetName;
              final dirState = _waypointDirections.state;
              if (dirState.targetLat != null && dirState.targetLon != null) {
                targetBearing = _initialBearingDeg(
                  pos.lat,
                  pos.lon,
                  dirState.targetLat!,
                  dirState.targetLon!,
                );
                targetName = dirState.targetName;
              }
              if (!mounted) return;
              nav.push(
                MaterialPageRoute(
                  builder: (_) => ArCompassScreen(
                    lat: pos.lat,
                    lon: pos.lon,
                    targetBearingDeg: targetBearing,
                    targetName: targetName,
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}
