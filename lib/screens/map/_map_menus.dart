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
    if (_openMapMenu == _MapMenu.none) return;
    setState(() => _openMapMenu = _MapMenu.none);
  }

  void _onMapMenuEntryTap(bool collapse) {
    if (collapse) _closeMapMenu();
  }

  /// Full-screen tap catcher under the menus: tapping the map (or any other
  /// HUD element) closes whichever menu is open.
  Widget _mapMenuDismissBarrier() {
    if (_openMapMenu == _MapMenu.none) return const SizedBox.shrink();
    return Positioned.fill(
      child: GestureDetector(
        key: const Key('map-menu-dismiss-barrier'),
        behavior: HitTestBehavior.opaque,
        onTap: _closeMapMenu,
      ),
    );
  }

  /// Bottom-left Tools menu.
  Widget _toolsMenu() {
    // Rebuild when measuring starts / stops so the active dot follows it.
    return ListenableBuilder(
      listenable: _hikerTools.measure,
      builder: (context, _) => _toolsMenuBody(),
    );
  }

  Widget _toolsMenuBody() {
    return BlocBuilder<HikeTrackCubit, HikeTrackState>(
      builder: (context, hikeState) {
        final hikeActive =
            hikeState is HikeTrackRecording || hikeState is HikeTrackPaused;
        final anyActive =
            _landOverlayEnabled ||
            _setbackOverlayEnabled ||
            _parcelOverlayEnabled ||
            _huntingUnitOverlayEnabled ||
            _trailOverlayEnabled ||
            (_windEnabled && _windField != null) ||
            hikeActive ||
            _measuring;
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

  List<MapMenuEntry> _toolsMenuEntries() {
    return [
      // Land overlay
      MapMenuEntry(
        id: 'land',
        label: 'Land Overlay',
        collapseOnTap: false,
        button: Builder(
          builder: (context) {
            final isPro = context.watch<SubscriptionCubit>().isPro;
            return _landOverlayButton(isPro: isPro);
          },
        ),
      ),
      // Setback (no-hunt zone) overlay
      if (_activityProfile.showSetback)
        MapMenuEntry(
          id: 'setbacks',
          label: 'Setbacks',
          collapseOnTap: false,
          button: Builder(
            builder: (context) {
              final isPro = context.watch<SubscriptionCubit>().isPro;
              return _setbackOverlayButton(isPro: isPro);
            },
          ),
        ),
      // Private property parcel lines overlay
      MapMenuEntry(
        id: 'property-lines',
        label: 'Property Lines',
        collapseOnTap: false,
        button: Builder(
          builder: (context) {
            final isPro = context.watch<SubscriptionCubit>().isPro;
            return _parcelOverlayButton(isPro: isPro);
          },
        ),
      ),
      // Hunting unit / WMU boundaries overlay
      if (_activityProfile.showSetback)
        MapMenuEntry(
          id: 'hunting-units',
          label: 'Hunting Units',
          collapseOnTap: false,
          button: Builder(
            builder: (context) {
              final isPro = context.watch<SubscriptionCubit>().isPro;
              return _huntingUnitOverlayButton(isPro: isPro);
            },
          ),
        ),
      // Trails & woods tracks overlay
      MapMenuEntry(
        id: 'trails',
        label: 'Trails',
        collapseOnTap: false,
        button: Builder(
          builder: (context) {
            final isPro = context.watch<SubscriptionCubit>().isPro;
            return _trailOverlayButton(isPro: isPro);
          },
        ),
      ),
      // Standalone Ballistic Calculator (free)
      if (_activityProfile.showBallistics)
        MapMenuEntry(
          id: 'ballistics',
          label: 'Ballistics',
          button: _ballisticCalculatorButton(),
        ),
      // Weather (location forecast + wind tools)
      MapMenuEntry(id: 'weather', label: 'Weather', button: _weatherButton()),
      // Distance / elevation measuring (free, every activity profile)
      MapMenuEntry(id: 'measure', label: 'Measure', button: _measureButton()),
      // Hike tracking
      MapMenuEntry(
        id: 'hikes',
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
      // AI identify (plant, animal photo, footprint, scat + saved)
      MapMenuEntry(
        id: 'identify',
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
    return BlocBuilder<ShooterOriginCubit, ShooterOriginState>(
      builder: (context, origin) {
        final anyActive =
            _is3DEnabled ||
            _compassEnabled ||
            _locationOverride ||
            origin.isCustom ||
            origin.isPicking;
        return MapExpandableMenu(
          side: MapMenuSide.right,
          expanded: _openMapMenu == _MapMenu.controls,
          icon: Icons.tune,
          tooltip: 'Map Controls',
          toggleKey: const Key('map-controls-button'),
          showActiveDot: anyActive,
          onToggle: () => _toggleMapMenu(_MapMenu.controls),
          onEntryTap: _onMapMenuEntryTap,
          entries: [
            MapMenuEntry(
              id: 'settings',
              label: 'Settings',
              button: _settingsButton(),
            ),
            MapMenuEntry(
              id: 'offline-maps',
              label: 'Offline Maps',
              button: _offlineMapsButton(),
            ),
            // Collapses so the 3D exaggeration slider (above this button)
            // is visible right after switching to 3D.
            MapMenuEntry(
              id: 'terrain',
              label: '3D Terrain',
              button: _terrainButton(),
            ),
            MapMenuEntry(
              id: 'compass',
              label: 'Compass',
              button: _compassButton(),
            ),
            MapMenuEntry(
              id: 'my-location',
              label: 'My Location',
              button: _myLocationButton(),
            ),
            if (_activityProfile.showBallistics)
              MapMenuEntry(
                id: 'shooter',
                label: 'Shooter',
                button: _shooterButton(),
              ),
          ],
        );
      },
    );
  }
}
