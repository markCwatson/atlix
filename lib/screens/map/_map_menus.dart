part of 'map_screen.dart';

// ignore_for_file: invalid_use_of_protected_member, library_private_types_in_public_api

/// Which expandable map menu is open (only one at a time).
enum _MapMenu { none, tools, controls }

/// Collapsed map button menus: the left-hand tool buttons live in one
/// "Tools" menu at the bottom-left, the right-hand buttons in one
/// "Map Controls" menu at the bottom-right.
extension _MapScreenMenus on _MapScreenState {
  void _toggleMapMenu(_MapMenu menu) {
    setState(() => _openMapMenu = _openMapMenu == menu ? _MapMenu.none : menu);
  }

  void _closeMapMenu() {
    if (!mounted || _openMapMenu == _MapMenu.none) return;
    setState(() => _openMapMenu = _MapMenu.none);
  }

  void _onMapMenuEntryTap(bool collapse) {
    if (collapse) _closeMapMenu();
  }

  /// Turns off every overlay in the Layers sheet, each through its own
  /// toggle.
  Future<void> _removeAllOverlays() async {
    await removeAllMapOverlays(
      [
        MapOverlayToggle(
          isOn: () => mounted && _landOverlayEnabled,
          toggle: _toggleLandOverlay,
        ),
        MapOverlayToggle(
          isOn: () => mounted && _setbackOverlayEnabled,
          toggle: _toggleSetbackOverlay,
        ),
        MapOverlayToggle(
          isOn: () => mounted && _parcelOverlayEnabled,
          toggle: _toggleParcelOverlay,
        ),
        MapOverlayToggle(
          isOn: () => mounted && _huntingUnitOverlayEnabled,
          toggle: _toggleHuntingUnitOverlay,
        ),
        MapOverlayToggle(
          isOn: () => mounted && _trailOverlayEnabled,
          toggle: _toggleTrailOverlay,
        ),
        MapOverlayToggle(
          isOn: () => mounted && _campingOverlayEnabled,
          toggle: _toggleCampingOverlay,
        ),
        MapOverlayToggle(
          isOn: () => mounted && _contourOverlayEnabled,
          toggle: _toggleContourOverlay,
        ),
        MapOverlayToggle(
          isOn: () => mounted && _reliefOverlayEnabled,
          toggle: _toggleReliefOverlay,
        ),
        MapOverlayToggle(
          isOn: () => mounted && _slopeOverlayEnabled,
          toggle: _toggleSlopeOverlay,
        ),
        MapOverlayToggle(
          isOn: () => mounted && _naipOverlayEnabled,
          toggle: _toggleNaipOverlay,
        ),
        MapOverlayToggle(
          isOn: () => mounted && _waybackOverlayEnabled,
          toggle: _toggleWaybackOverlay,
        ),
        MapOverlayToggle(
          isOn: () => mounted && _radarOverlayEnabled,
          toggle: _toggleRadarOverlay,
        ),
        MapOverlayToggle(
          isOn: () => mounted && _thermalsEnabled,
          toggle: _toggleThermalsOverlay,
        ),
        MapOverlayToggle(
          isOn: () => mounted && _standWindConesEnabled,
          toggle: _toggleStandWindCones,
        ),
      ],
      onStarted: (_) {
        if (!mounted) return;
        AppNotification.info(
          context,
          'All overlays removed',
          duration: const Duration(seconds: 2),
        );
      },
    );
  }

  /// Full-screen tap catcher under the menus: tapping the map (or any other
  /// HUD element) closes whichever menu is open.
  Widget _mapMenuDismissBarrier() {
    if (_openMapMenu == _MapMenu.none) return const SizedBox.shrink();
    return Positioned.fill(
      child: MapMenuForeground(
        child: GestureDetector(
          key: const Key('map-menu-dismiss-barrier'),
          behavior: HitTestBehavior.opaque,
          onTap: _closeMapMenu,
        ),
      ),
    );
  }

  /// Bottom-left Tools menu.
  Widget _toolsMenu() => _toolsMenuBody();

  Widget _toolsMenuBody() {
    return BlocBuilder<HikeTrackCubit, HikeTrackState>(
      builder: (context, hikeState) {
        final hikeActive =
            hikeState is HikeTrackRecording || hikeState is HikeTrackPaused;
        // Layers and Measure live in Map Controls now, so their overlays
        // light the right-hand dot, not this one. Trails and Campsites stay
        // here too because they can also be turned on from Hikes / Camping.
        final anyActive =
            _trailOverlayEnabled ||
            _campingOverlayEnabled ||
            (_windEnabled && _windField != null) ||
            hikeActive;
        return MapExpandableMenu(
          side: MapMenuSide.left,
          expanded: _openMapMenu == _MapMenu.tools,
          icon: Icons.handyman,
          tooltip: 'Tools',
          toggleKey: const Key('map-tools-button'),
          showActiveDot: anyActive,
          onToggle: () => _toggleMapMenu(_MapMenu.tools),
          onEntryTap: _onMapMenuEntryTap,
          entries: _toolsMenuEntries(),
        );
      },
    );
  }

  Widget _layersButton({required bool isPro}) {
    final anyLayerOn =
        _landOverlayEnabled ||
        _setbackOverlayEnabled ||
        _parcelOverlayEnabled ||
        _huntingUnitOverlayEnabled ||
        _trailOverlayEnabled ||
        _campingOverlayEnabled ||
        _contourOverlayEnabled ||
        _reliefOverlayEnabled ||
        _slopeOverlayEnabled ||
        _naipOverlayEnabled ||
        _waybackOverlayEnabled ||
        _radarOverlayEnabled ||
            _thermalsEnabled ||
        _standWindConesEnabled;
    return SizedBox(
      width: 44,
      height: 44,
      child: FloatingActionButton(
        key: const Key('right-tool-layers'),
        heroTag: 'layers_menu',
        mini: true,
        tooltip: 'Layers',
        backgroundColor: anyLayerOn
            ? Colors.orangeAccent
            : (isPro ? Colors.black87 : Colors.grey[800]!),
        onPressed: () => _showLayersMenu(context, isPro: isPro),
        child: Stack(
          alignment: Alignment.center,
          children: [
            Icon(
              Icons.layers,
              color: anyLayerOn
                  ? Colors.black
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

  void _showLayersMenu(BuildContext context, {required bool isPro}) {
    showToolbarSheet<void>(
      context,
      builder: (ctx) => LayersMenuSheet(
        isPro: isPro,
        showHuntingLayers: _activityProfile.showSetback,
        landOverlayEnabled: _landOverlayEnabled,
        setbackOverlayEnabled: _setbackOverlayEnabled,
        parcelOverlayEnabled: _parcelOverlayEnabled,
        huntingUnitOverlayEnabled: _huntingUnitOverlayEnabled,
        trailsEnabled: _trailOverlayEnabled,
        campsitesEnabled: _campingOverlayEnabled,
        contoursEnabled: _contourOverlayEnabled,
        reliefEnabled: _reliefOverlayEnabled,
        slopeEnabled: _slopeOverlayEnabled,
        naipImageryEnabled: _naipOverlayEnabled,
        waybackImageryEnabled: _waybackOverlayEnabled,
        radarEnabled: _radarOverlayEnabled,
        thermalsEnabled: _thermalsEnabled,
        windOverlayEnabled: _windEnabled && _windField != null,
        readWindOverlayEnabled: () => mounted && _windEnabled && _windField != null,
        readThermalsEnabled: () => mounted && _thermalsEnabled,
        onWindOverlayChanged: (on) => unawaited(_setWindOverlayFromControls(on)),
        onThermalsChanged: (on) => unawaited(
          _setThermalDisplayMode(
            on ? ThermalDisplayMode.animated : ThermalDisplayMode.off,
          ),
        ),
        standWindConesEnabled: _standWindConesEnabled,
        onRemoveAll: () {
          Navigator.pop(ctx);
          _closeMapMenu();
          unawaited(_removeAllOverlays());
        },
        onLandOverlay: () {
          Navigator.pop(ctx);
          _closeMapMenu();
          if (_landOverlayEnabled) {
            _showLandOverlaySheet();
          } else {
            _toggleLandOverlay();
          }
        },
        onSetbacks: () {
          Navigator.pop(ctx);
          _closeMapMenu();
          _toggleSetbackOverlay();
        },
        onPropertyLines: () {
          Navigator.pop(ctx);
          _closeMapMenu();
          _toggleParcelOverlay();
        },
        onHuntingUnits: () {
          Navigator.pop(ctx);
          _closeMapMenu();
          _toggleHuntingUnitOverlay();
        },
        onTrails: () {
          Navigator.pop(ctx);
          _closeMapMenu();
          _toggleTrailOverlay();
        },
        onCampsites: () {
          Navigator.pop(ctx);
          _closeMapMenu();
          _toggleCampingOverlay();
        },
        onContours: () {
          Navigator.pop(ctx);
          _closeMapMenu();
          _toggleContourOverlay();
        },
        onRelief: () {
          Navigator.pop(ctx);
          _closeMapMenu();
          _toggleReliefOverlay();
        },
        onSlope: () {
          Navigator.pop(ctx);
          _closeMapMenu();
          _toggleSlopeOverlay();
        },
        onNaipImagery: () {
          Navigator.pop(ctx);
          _closeMapMenu();
          _toggleNaipOverlay();
        },
        onWaybackImagery: () {
          Navigator.pop(ctx);
          _closeMapMenu();
          unawaited(_toggleWaybackOverlay());
        },
        onRadar: () {
          Navigator.pop(ctx);
          _closeMapMenu();
          _toggleRadarOverlay();
        },
        onThermals: () {
          Navigator.pop(ctx);
          _closeMapMenu();
          _toggleThermalsOverlay();
        },
        onStandWindCones: () {
          Navigator.pop(ctx);
          _closeMapMenu();
          unawaited(_toggleStandWindCones());
        },
        onUpgrade: () {
          Navigator.pop(ctx);
          _showUpgradeSheet(context);
        },
      ),
    );
  }

  Widget _firearmsButton() {
    return BlocBuilder<ProfileCubit, ProfileState>(
      builder: (context, state) {
        final hasProfile = state is ProfileLoaded;
        return SizedBox(
          width: 44,
          height: 44,
          child: FloatingActionButton(
            key: const Key('left-tool-firearms'),
            heroTag: 'firearms_profile',
            mini: true,
            tooltip: hasProfile
                ? 'Firearms (${state.profile.name})'
                : 'Firearms',
            backgroundColor: Colors.black87,
            onPressed: _openProfileScreen,
            child: const Icon(Icons.gps_fixed, color: Colors.white, size: 20),
          ),
        );
      },
    );
  }

  List<MapMenuEntry> _toolsMenuEntries() {
    return [
      // Standalone Ballistic Calculator (free)
      if (_activityProfile.showBallistics)
        MapMenuEntry(
          id: 'ballistics',
          collapseOnTap: mapMenuCollapsesOnTap('ballistics'),
          label: 'Ballistics',
          button: _ballisticCalculatorButton(),
        ),
      // Firearms (rifle profiles): a firearm tool, not a map tool, so it lives
      // in Tools. Hidden in activity profiles without ballistics.
      if (_activityProfile.showBallistics)
        MapMenuEntry(
          id: 'firearms',
          collapseOnTap: mapMenuCollapsesOnTap('firearms'),
          label: 'Firearms',
          button: _firearmsButton(),
        ),
      // Weather (location forecast + wind tools)
      MapMenuEntry(
        id: 'weather',
        collapseOnTap: mapMenuCollapsesOnTap('weather'),
        label: 'Weather',
        button: _weatherButton(),
      ),
      // Best Stands Now (stand wind cones + hunt forecast ranking)
      if (_activityProfile.showSetback)
        MapMenuEntry(
          id: 'best-stands',
          collapseOnTap: mapMenuCollapsesOnTap('best-stands'),
          label: 'Stands',
          button: SizedBox(
            width: 44,
            height: 44,
            child: FloatingActionButton(
              key: const Key('left-tool-best-stands'),
              heroTag: 'best_stands',
              mini: true,
              tooltip: 'Best Stands Now',
              backgroundColor: _standWindConesEnabled
                  ? Colors.orangeAccent
                  : Colors.black87,
              onPressed: () => unawaited(_openBestStandsSheet()),
              child: Icon(
                Icons.explore,
                color: _standWindConesEnabled ? Colors.black : Colors.white,
                size: 20,
              ),
            ),
          ),
        ),
      // Night Sky (Pro): Tonight's Sky card & point-at-the-sky Star Finder
      MapMenuEntry(
        id: 'night-sky',
        collapseOnTap: mapMenuCollapsesOnTap('night-sky'),
        label: 'Night Sky',
        button: Builder(
          builder: (context) {
            final isPro = context.watch<SubscriptionCubit>().isPro;
            return _nightSkyButton(isPro: isPro);
          },
        ),
      ),
      // Camping (Pro): campsites layer, offline downloads, My Camps & trips
      MapMenuEntry(
        id: 'camping',
        collapseOnTap: mapMenuCollapsesOnTap('camping'),
        label: 'Camping',
        button: Builder(
          builder: (context) {
            final isPro = context.watch<SubscriptionCubit>().isPro;
            return _campingButton(isPro: isPro);
          },
        ),
      ),
      // Hike tracking
      MapMenuEntry(
        id: 'hikes',
        collapseOnTap: mapMenuCollapsesOnTap('hikes'),
        label: 'Hikes',
        button: BlocBuilder<HikeTrackCubit, HikeTrackState>(
          builder: (context, hikeState) {
            final isPro = context.watch<SubscriptionCubit>().isPro;
            return _hikeTrackButton(
              isPro: isPro,
              hikeState: hikeState,
              // Saved Hikes is free; starting/controlling a
              // hike is gated inside the handler.
              onTap: () =>
                  _handleHikeButtonTap(context, hikeState, isPro: isPro),
            );
          },
        ),
      ),
      // Field Manual (free): offline survival guides, moved from the Hikes
      // sheet so it is one tap from Tools.
      MapMenuEntry(
        id: 'field-manual',
        collapseOnTap: mapMenuCollapsesOnTap('field-manual'),
        label: 'Field Manual',
        button: _fieldManualButton(),
      ),
      // AI identify (plant, animal photo, footprint, scat + saved)
      MapMenuEntry(
        id: 'identify',
        collapseOnTap: mapMenuCollapsesOnTap('identify'),
        label: 'Identify',
        button: BlocConsumer<PlantCubit, PlantState>(
          listenWhen: (prev, curr) =>
              (curr is PlantDone && !curr.saved && prev is! PlantDone) ||
              curr is PlantError,
          listener: (context, state) {
            if (state is PlantDone) {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => BlocProvider.value(
                    value: context.read<PlantCubit>(),
                    child: PlantResultScreen(result: state.result),
                  ),
                ),
              );
            } else if (state is PlantError) {
              AppNotification.error(context, state.message);
            }
          },
          builder: (context, plantState) {
            return BlocConsumer<TrackCubit, TrackState>(
              listenWhen: (prev, curr) =>
                  (curr is TrackDone && !curr.saved && prev is! TrackDone) ||
                  curr is TrackError,
              listener: (context, state) {
                if (state is TrackDone) {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => BlocProvider.value(
                        value: context.read<TrackCubit>(),
                        child: TrackResultScreen(result: state.result),
                      ),
                    ),
                  );
                } else if (state is TrackError) {
                  AppNotification.error(context, state.message);
                }
              },
              builder: (context, trackState) {
                final isPro = context.watch<SubscriptionCubit>().isPro;
                return _aiButton(
                  isPro: isPro,
                  isBusy:
                      plantState is PlantClassifying ||
                      trackState is TrackDetecting,
                  // Saved identifications are free; New
                  // Identification is gated in the sheet.
                  onTap: () => _showAiMenu(context, isPro: isPro),
                );
              },
            );
          },
        ),
      ),
    ];
  }

  /// Bottom-right Map Controls menu.
  Widget _mapControlsMenu() {
    // Rebuild when measuring starts / stops (including from the Measure
    // panel's close button) so the active dot follows it.
    return ListenableBuilder(
      listenable: _hikerTools.measure,
      builder: (context, _) => _mapControlsMenuBody(),
    );
  }

  Widget _mapControlsMenuBody() {
    return BlocBuilder<ShooterOriginCubit, ShooterOriginState>(
      builder: (context, origin) {
        final anyActive =
            _is3DEnabled ||
            _compassEnabled ||
            _locationOverride ||
            origin.isCustom ||
            origin.isPicking ||
            _landOverlayEnabled ||
            _setbackOverlayEnabled ||
            _parcelOverlayEnabled ||
            _huntingUnitOverlayEnabled ||
            _trailOverlayEnabled ||
            _campingOverlayEnabled ||
            _contourOverlayEnabled ||
            _reliefOverlayEnabled ||
            _slopeOverlayEnabled ||
            _naipOverlayEnabled ||
            _waybackOverlayEnabled ||
            _radarOverlayEnabled ||
            _thermalsEnabled ||
            _measuring;
        return MapExpandableMenu(
          side: MapMenuSide.right,
          expanded: _openMapMenu == _MapMenu.controls,
          icon: Icons.map_outlined,
          tooltip: 'Map Controls',
          toggleKey: const Key('map-controls-button'),
          showActiveDot: anyActive,
          onToggle: () => _toggleMapMenu(_MapMenu.controls),
          onEntryTap: _onMapMenuEntryTap,
          entries: [
            MapMenuEntry(
              id: 'settings',
              collapseOnTap: mapMenuCollapsesOnTap('settings'),
              label: 'Settings',
              button: _settingsButton(),
            ),
            MapMenuEntry(
              id: 'offline-maps',
              collapseOnTap: mapMenuCollapsesOnTap('offline-maps'),
              label: 'Offline Maps',
              button: _offlineMapsButton(),
            ),
            // Map layers submenu (Land Overlay, Setbacks, Property Lines,
            // Hunting Units, Trails, Campsites), moved from Tools.
            MapMenuEntry(
              id: 'layers',
              collapseOnTap: mapMenuCollapsesOnTap('layers'),
              label: 'Layers',
              button: Builder(
                builder: (context) {
                  final isPro = context.watch<SubscriptionCubit>().isPro;
                  return _layersButton(isPro: isPro);
                },
              ),
            ),
            // Distance / elevation measuring (free), moved from Tools.
            MapMenuEntry(
              id: 'measure',
              collapseOnTap: mapMenuCollapsesOnTap('measure'),
              label: 'Measure',
              button: _measureButton(),
            ),
            // Collapses so the 3D exaggeration slider (above this button)
            // is visible right after switching to 3D.
            MapMenuEntry(
              id: 'terrain',
              collapseOnTap: mapMenuCollapsesOnTap('terrain'),
              label: '3D Terrain',
              button: _terrainButton(),
            ),
            MapMenuEntry(
              id: 'compass',
              collapseOnTap: mapMenuCollapsesOnTap('compass'),
              label: 'Compass',
              button: _compassButton(),
            ),
            MapMenuEntry(
              id: 'my-location',
              collapseOnTap: mapMenuCollapsesOnTap('my-location'),
              label: 'My Location',
              button: _myLocationButton(),
            ),
            if (_activityProfile.showBallistics)
              MapMenuEntry(
                id: 'shooter',
                collapseOnTap: mapMenuCollapsesOnTap('shooter'),
                label: 'Shooter',
                button: _shooterButton(),
              ),
          ],
        );
      },
    );
  }
}
