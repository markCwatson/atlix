part of 'map_screen.dart';

// ignore_for_file: invalid_use_of_protected_member, library_private_types_in_public_api

/// Hike tracking methods for [_MapScreenState].
extension _MapScreenHiking on _MapScreenState {
  String _pointsGeoJson(List<HikePoint> points) {
    final features = points
        .map(
          (p) =>
              '{"type":"Feature","geometry":{"type":"Point","coordinates":[${p.lon},${p.lat}]},"properties":{}}',
        )
        .join(',');
    return '{"type":"FeatureCollection","features":[$features]}';
  }

  Future<void> _updateHikeTrackPath(List<HikePoint> points) async {
    if (_mapboxMap == null || points.length < 2) return;

    final coords = points.map((p) => Position(p.lon, p.lat)).toList();
    final lineString = LineString(coordinates: coords);
    final geojson =
        '{"type":"Feature","geometry":${lineString.toJson()},"properties":{}}';

    if (!_hikeTrackLayerReady) {
      // Create source + layers the first time
      await _mapboxMap!.style.addSource(
        GeoJsonSource(id: 'hike-track-source', data: geojson),
      );
      // Thin semi-transparent line as backbone
      await _mapboxMap!.style.addLayer(
        LineLayer(
          id: 'hike-track-line',
          sourceId: 'hike-track-source',
          lineColor: Colors.teal.toARGB32(),
          lineWidth: 3.0,
          lineOpacity: 0.5,
        ),
      );
      // Point markers along the path (circle layer on a separate point source)
      await _mapboxMap!.style.addSource(
        GeoJsonSource(id: 'hike-track-pts', data: _pointsGeoJson(points)),
      );
      await _mapboxMap!.style.addLayer(
        CircleLayer(
          id: 'hike-track-circles',
          sourceId: 'hike-track-pts',
          circleRadius: 4.0,
          circleColor: Colors.teal.toARGB32(),
          circleStrokeWidth: 1.5,
          circleStrokeColor: Colors.white.toARGB32(),
          circleOpacity: 0.9,
        ),
      );
      _hikeTrackLayerReady = true;
    } else {
      // Update existing source data
      final source =
          await _mapboxMap!.style.getSource('hike-track-source')
              as GeoJsonSource;
      await source.updateGeoJSON(geojson);
      final ptSource =
          await _mapboxMap!.style.getSource('hike-track-pts') as GeoJsonSource;
      await ptSource.updateGeoJSON(_pointsGeoJson(points));
    }
  }

  Future<void> _clearHikeTrackPath() async {
    if (!_hikeTrackLayerReady || _mapboxMap == null) return;
    try {
      await _mapboxMap!.style.removeStyleLayer('hike-track-circles');
      await _mapboxMap!.style.removeStyleLayer('hike-track-line');
      await _mapboxMap!.style.removeStyleSource('hike-track-pts');
      await _mapboxMap!.style.removeStyleSource('hike-track-source');
    } catch (_) {}
    _hikeTrackLayerReady = false;
  }

  Widget _hikeTrackButton({
    required bool isPro,
    required HikeTrackState hikeState,
    required VoidCallback onTap,
  }) {
    final isRecording = hikeState is HikeTrackRecording;
    final isPaused = hikeState is HikeTrackPaused;
    final isActive = isRecording || isPaused;

    Color bgColor;
    if (!isPro) {
      bgColor = Colors.grey[800]!;
    } else if (isRecording) {
      bgColor = Colors.teal;
    } else if (isPaused) {
      bgColor = Colors.amber;
    } else {
      bgColor = Colors.black87;
    }

    return SizedBox(
      width: 44,
      height: 44,
      child: FloatingActionButton(
        heroTag: 'hike_track',
        mini: true,
        backgroundColor: bgColor,
        onPressed: onTap,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Icon(
              Icons.directions_walk,
              color: isActive
                  ? Colors.white
                  : (isPro ? Colors.white : Colors.white38),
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

  void _handleHikeButtonTap(
    BuildContext context,
    HikeTrackState hikeState, {
    required bool isPro,
  }) {
    final cubit = context.read<HikeTrackCubit>();

    // No active hike: the menu is open to everyone (Saved Hikes is free;
    // Start New Hike is locked behind the paywall for free users).
    if (hikeState is HikeTrackIdle || hikeState is HikeTrackError) {
      _showHikeMenu(context, cubit, isPro: isPro);
      return;
    }

    // Recording/paused controls stay Pro-only, as before.
    if (!isPro) {
      _showUpgradeSheet(context);
      return;
    }

    if (hikeState is HikeTrackRecording) {
      _showHikeControlSheet(
        context,
        isRecording: true,
        caloriesKcal: hikeState.caloriesKcal,
        onBacktrack: hikeState.points.length >= 2
            ? () => _startBacktrackFromPoints(hikeState.points)
            : null,
        onPause: cubit.pause,
        onStop: cubit.stop,
      );
      return;
    }

    if (hikeState is HikeTrackPaused) {
      _showHikeControlSheet(
        context,
        isRecording: false,
        caloriesKcal: hikeState.caloriesKcal,
        onBacktrack: hikeState.points.length >= 2
            ? () => _startBacktrackFromPoints(hikeState.points)
            : null,
        onResume: () {
          _stopPositionStream();
          cubit.resume();
        },
        onStop: cubit.stop,
        onDiscard: () {
          cubit.discard();
          Navigator.pop(context);
        },
      );
      return;
    }
  }

  /// Hike button with no active hike: start a new one or open saved hikes.
  void _showHikeMenu(
    BuildContext context,
    HikeTrackCubit cubit, {
    required bool isPro,
  }) {
    showToolbarSheet<void>(
      context,
      builder: (ctx) => HikeMenuSheet(
        isPro: isPro,
        onStart: () {
          Navigator.pop(ctx);
          _closeMapMenu();
          if (!this.context.read<SubscriptionCubit>().isPro) {
            _showUpgradeSheet(this.context);
            return;
          }
          _stopPositionStream();
          _startHikeWithPermissions(
            cubit,
            tripId: this.context.read<TripSessionCubit>().state.session?.tripId,
          );
        },
        onUpgrade: () {
          Navigator.pop(ctx);
          _showUpgradeSheet(context);
        },
        onSaved: () => _openSavedHikeTracks(ctx),
        onTrips: () => _openTrips(ctx),
        onWaypoints: () => _openWaypoints(ctx),
        onRoutes: () => _openGpxRoutes(ctx),
        onPlanRoute: () {
          Navigator.pop(ctx);
          _startPlanRoute();
        },
        trailsEnabled: _trailOverlayEnabled,
        onTrails: () {
          Navigator.pop(ctx);
          _closeMapMenu();
          _toggleTrailOverlay();
        },
        onSearchTrails: () {
          Navigator.pop(ctx);
          _showTrailSearchSheet();
        },
      ),
    );
  }

  /// iOS asks for "Always" location inside [HikeTrackCubit.start]. On Android
  /// the equivalent (notifications, foreground then background location, with
  /// the Play-required disclosure) has to run here, where there is a context.
  Future<void> _startHikeWithPermissions(
    HikeTrackCubit cubit, {
    String? tripId,
  }) async {
    if (Platform.isAndroid) {
      await AndroidHikePermissionFlow(
        gateway: const PermissionHandlerHikeGateway(),
        showDisclosure: _showBackgroundLocationDisclosure,
      ).run();
    }
    await cubit.start(tripId: tripId);
  }

  Future<bool> _showBackgroundLocationDisclosure() async {
    if (!mounted) return false;
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dCtx) => AlertDialog(
        backgroundColor: Colors.grey[900],
        title: const Text(
          kBackgroundLocationDisclosureTitle,
          style: TextStyle(color: Colors.white),
        ),
        content: const Text(
          kBackgroundLocationDisclosureBody,
          style: TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx, false),
            child: const Text('Not now'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dCtx, true),
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    return ok ?? false;
  }

  Future<void> _startBacktrackFromPoints(List<HikePoint> points) async {
    final route = BacktrackRoute.fromPoints(points);
    if (route == null || !mounted) return;
    await context.read<GpxRouteCubit>().saveRoute(route, activate: true);
    if (mounted) {
      AppNotification.success(
        context,
        'Back-track route ready. Follow the line out to your starting point.',
      );
    }
  }

  void _showHikeControlSheet(
    BuildContext context, {
    required bool isRecording,
    required double caloriesKcal,
    VoidCallback? onBacktrack,
    VoidCallback? onPause,
    VoidCallback? onResume,
    required VoidCallback onStop,
    VoidCallback? onDiscard,
  }) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.grey[900],
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                isRecording ? 'Recording Hike' : 'Hike Paused',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 8),
              InkWell(
                key: const ValueKey('hike-control-calories-info'),
                borderRadius: BorderRadius.circular(16),
                onTap: () {
                  Navigator.pop(ctx);
                  showHikeCalorieInfoSheet(
                    context,
                    liveCaloriesKcal: caloriesKcal,
                  );
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.local_fire_department,
                        color: Colors.orangeAccent,
                        size: 16,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        '${caloriesKcal.round()} kcal burned',
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(width: 4),
                      const Icon(
                        Icons.info_outline,
                        color: Colors.tealAccent,
                        size: 15,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              if (onBacktrack != null)
                _hikeActionTile(
                  icon: Icons.u_turn_left,
                  label: 'Back-Track Out',
                  color: Colors.deepOrangeAccent,
                  onTap: () {
                    Navigator.pop(ctx);
                    _closeMapMenu();
                    onBacktrack();
                  },
                ),
              if (isRecording && onPause != null)
                _hikeActionTile(
                  icon: Icons.pause,
                  label: 'Pause',
                  color: Colors.amber,
                  onTap: () {
                    Navigator.pop(ctx);
                    _closeMapMenu();
                    onPause();
                  },
                ),
              if (!isRecording && onResume != null)
                _hikeActionTile(
                  icon: Icons.play_arrow,
                  label: 'Resume',
                  color: Colors.teal,
                  onTap: () {
                    Navigator.pop(ctx);
                    _closeMapMenu();
                    onResume();
                  },
                ),
              const SizedBox(height: 8),
              _hikeActionTile(
                icon: Icons.u_turn_left,
                label: 'Back to Truck / Camp',
                color: Colors.lightGreenAccent,
                onTap: () {
                  Navigator.pop(ctx);
                  _closeMapMenu();
                  _showBackToCampMenu();
                },
              ),
              const SizedBox(height: 8),
              _hikeActionTile(
                icon: Icons.stop,
                label: 'End',
                color: Colors.redAccent,
                onTap: () {
                  Navigator.pop(ctx);
                  _closeMapMenu();
                  onStop();
                },
              ),
              if (onDiscard != null) ...[
                const SizedBox(height: 8),
                _hikeActionTile(
                  icon: Icons.delete_outline,
                  label: 'Discard',
                  color: Colors.white38,
                  onTap: () {
                    _closeMapMenu();
                    onDiscard();
                  },
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _hikeActionTile({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return ListTile(
      leading: Icon(icon, color: color),
      title: Text(label, style: TextStyle(color: color)),
      onTap: onTap,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      tileColor: Colors.grey[800],
    );
  }

  /// The "Hike Complete!" summary after End: Save or Discard.
  void _openHikeSummary(HikeTrack track) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => HikeSummaryScreen(
          track: track,
          onSave: (name) async {
            await context.read<HikeTrackCubit>().save(name);
            if (mounted) {
              AppNotification.success(context, 'Hike saved');
            }
          },
          onDiscard: () {
            context.read<HikeTrackCubit>().discard();
          },
        ),
      ),
    );
  }

  void _openSavedHikeTracks(BuildContext context) {
    Navigator.of(
      context,
      rootNavigator: true,
    ).popUntil((route) => route is! PopupRoute);
    Navigator.of(this.context).push(
      MaterialPageRoute(
        builder: (_) => BlocProvider.value(
          value: this.context.read<HikeTrackCubit>(),
          child: const SavedHikeTracksScreen(),
        ),
      ),
    );
  }

  /// Field Manual button in the bottom-left Tools menu (free).
  Widget _fieldManualButton() {
    return SizedBox(
      width: 44,
      height: 44,
      child: FloatingActionButton(
        key: const Key('left-tool-field-manual'),
        heroTag: 'field_manual',
        mini: true,
        tooltip: 'Field Manual',
        backgroundColor: Colors.black87,
        onPressed: _openFieldManual,
        child: const Icon(Icons.menu_book, color: Colors.white, size: 20),
      ),
    );
  }

  /// Opens the offline Field Manual, auto-detecting the bioregion from the
  /// current GPS fix (or the location override).
  void _openFieldManual() {
    const routeName = 'field-manual';
    Navigator.of(context).push(
      MaterialPageRoute(
        settings: const RouteSettings(name: routeName),
        builder: (_) => FieldManualScreen(
          latitude: _effectiveLat,
          longitude: _effectiveLon,
          onOpenPlantId: () {
            final nav = Navigator.of(context);
            nav.popUntil((r) => r.settings.name == routeName);
            nav.pop();
            if (context.read<SubscriptionCubit>().isPro) {
              _showPlantPartPicker(context);
            } else {
              _showUpgradeSheet(context);
            }
          },
        ),
      ),
    );
  }

  void _openWaypoints(BuildContext context, {String? preselect}) {
    Navigator.of(
      context,
      rootNavigator: true,
    ).popUntil((route) => route is! PopupRoute);
    Navigator.of(this.context).push(
      MaterialPageRoute(
        builder: (_) => WaypointsScreen(
          service: _poiService,
          folderService: _waypointFolderService,
          initialFilter: _waypointFilter,
          onApplyFilter: _applyWaypointFilter,
          onChanged: () => unawaited(_redrawPoiPins()),
          preselect: preselect,
          onOpen: (poi) {
            _mapboxMap?.flyTo(
              CameraOptions(
                center: Point(
                  coordinates: Position(poi.longitude, poi.latitude),
                ),
                zoom: _mapZoom < 14 ? 15 : _mapZoom,
              ),
              MapAnimationOptions(duration: 800),
            );
            _showPoiDetail(poi, _poiPinById[poi.id]?.id ?? '');
          },
        ),
      ),
    );
  }

  void _openTrips(BuildContext context) {
    Navigator.of(
      context,
      rootNavigator: true,
    ).popUntil((route) => route is! PopupRoute);
    Navigator.of(
      this.context,
    ).push(MaterialPageRoute(builder: (_) => const TripsScreen()));
  }
}
