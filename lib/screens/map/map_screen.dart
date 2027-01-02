import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_compass/flutter_compass.dart';
import 'package:geolocator/geolocator.dart' as geo;
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart'
    hide Size, ImageSource;
import 'package:uuid/uuid.dart';

import '../../blocs/activity_profile_cubit.dart';
import '../../blocs/gpx_route_cubit.dart';
import '../../blocs/hike_track_cubit.dart';
import '../../blocs/profile_cubit.dart';
import '../../blocs/shown_hike_cubit.dart';
import '../../blocs/solution_cubit.dart';
import '../../blocs/subscription_cubit.dart';
import '../../blocs/plant_cubit.dart';
import '../../blocs/track_cubit.dart';
import '../../blocs/trip_session_cubit.dart';
import '../../models/trip.dart';
import '../../services/hike_track_service.dart';
import '../../services/poi_move_controller.dart';
import '../../services/map_banner_ad_controller.dart';
import '../../widgets/waypoint_move_banner.dart';
import '../../widgets/waypoint_photo_gallery.dart';
import '../../widgets/trip/route_builder_panel.dart';
import '../../widgets/trip/trip_hud.dart';
import '../../blocs/units_cubit.dart';
import '../../blocs/waypoint_directions_cubit.dart';
import '../../services/screen_wake.dart';
import '../../services/waypoint_directions_service.dart';
import '../../widgets/waypoint_directions_hud.dart';
import '../../blocs/shooter_origin_cubit.dart';
import '../../blocs/shotgun_pattern_cubit.dart';
import '../../models/activity_profile.dart';
import '../../models/gpx_route.dart';
import '../../models/hike_track.dart';
import '../../services/gpx/route_fit.dart';
import '../../services/gpx/route_math.dart';
import '../../services/gpx/route_edit_controller.dart';
import '../../services/gpx/route_edit_geometry.dart';
import '../../widgets/gpx/route_edit_banner.dart';
import '../../services/units.dart';
import '../../services/contour_layer.dart';
import '../../services/radar_layer.dart';
import '../../services/terrain_layers.dart';
import '../../widgets/calibrated_sigma_builder.dart';
import '../../widgets/gpx/active_route_card.dart';
import '../gpx_routes_screen.dart';
import '../../models/pattern_result.dart';
import '../../models/plant_result.dart';
import '../../models/poi.dart';
import '../../models/waypoint_folder.dart';
import '../../models/waypoint_colors.dart';
import '../../models/waypoint_types.dart';
import '../../models/rifle_profile.dart';
import '../../models/shotgun_setup.dart';
import '../../models/weapon_profile.dart';
import '../../models/saved_line.dart';
import '../../models/shot_solution.dart';
import '../../models/track_result.dart';
import '../../models/weather_data.dart';
import '../../models/location_weather.dart';
import '../../ballistics/conversions.dart';
import '../../ballistics/max_range.dart';
import '../../models/weather_profile.dart';
import '../../models/wind_data.dart';
import '../../services/ad_service.dart';
import '../../services/ai_waypoint_service.dart';
import '../../services/elevation_service.dart';
import '../../services/shot_line_3d.dart';
import '../../services/measure_controller.dart';
import '../../widgets/measure_panel.dart';
import '../../widgets/upgrade_sheet.dart';
import '../../services/line_service.dart';
import '../../services/hike_permissions.dart';
import '../../services/poi_service.dart';
import '../../services/waypoint_folder_service.dart';
import '../../services/waypoint_recents_service.dart';
import '../../services/waypoint_link_service.dart';
import '../../services/waypoint_share_codec.dart';
import '../../services/waypoint_share_service.dart';
import 'shared_waypoint_sheet.dart';
import 'waypoint_detail_sheet.dart';
import 'waypoint_editor_sheet.dart';
import 'waypoint_map_annotation.dart';
import 'waypoint_pin_renderer.dart';
import '../../services/profile_service.dart';
import '../../services/weather_profile_service.dart';
import '../../services/weather_service.dart';
import '../../services/last_location_store.dart';
import '../../services/hunt_forecast_service.dart';
import '../../services/location_weather_service.dart';
import '../../services/hunting_spot_service.dart';
import '../../services/stand_group_service.dart';
import '../../services/pending_map_focus.dart';
import '../../services/stands/measurement_map_labels.dart';
import '../../services/stand_wind_service.dart';
import '../../services/sun_moon_calc.dart';
import '../../widgets/stands/best_stands_sheet.dart';
import '../../models/hunting_spot.dart';
import '../../models/stand_group.dart';
import '../../widgets/stands/hunting_spot_pickers.dart';
import '../../widgets/stands/save_measurement_to_spot.dart';
import '../../services/stands/stand_focus_helper.dart';
import '../../widgets/stands/hunting_spot_map_card.dart';
import '../../widgets/stands/stand_groups_sheet.dart';
import '../../widgets/stands/stand_route_detail_sheet.dart';
import '../../widgets/stands/map_good_wind_overlay.dart';
import '../../services/saved_weather_area.dart';
import '../../services/region_lookup.dart';
import '../../services/startup_camera_controller.dart';
import '../../ballistics/shotgun_ballistics.dart';
import '../../widgets/bullet_arc_overlay.dart';
import '../../widgets/compass_overlay.dart';
import '../../widgets/zoom_scale_bar.dart';
import '../../widgets/gps_hud.dart';
import '../../services/low_power_prefs.dart';
import '../../services/thermals/thermal_dem_service.dart';
import '../../services/thermals/thermal_model.dart';
import '../../services/thermals/thermal_projection_grid.dart';
import '../../services/thermals/draped_flow.dart';
import '../../widgets/thermals/thermal_overlay.dart';
import '../../widgets/thermals/thermal_panel.dart';
import '../../widgets/low_power_indicator.dart';
import '../../services/gps_fix_store.dart';
import '../../widgets/map_expandable_menu.dart';
import '../../widgets/map_menu_layers.dart';
import '../../widgets/map_floating_bottom_card.dart';
import '../../widgets/map_menu_behavior.dart';
import '../../services/map_overlay_removal.dart';
import '../../widgets/lethal_range_overlay.dart';
import '../../widgets/ai_placement_banner.dart';
import '../../services/ai_placement_controller.dart';
import '../../widgets/pattern_card.dart';
import '../../widgets/pellet_spray_overlay.dart';
import '../../widgets/solution_card.dart';
import '../../widgets/spread_cone_overlay.dart';
import '../../widgets/hike_calorie_info_sheet.dart';
import '../../widgets/settings_sheet.dart';
import '../../widgets/shown_hike_card.dart';
import '../../widgets/shooter_origin_sheet.dart';
import '../../widgets/shot_pick_banner.dart';
import '../../widgets/toolbar_sheets.dart';
import '../../widgets/map_brand_mark.dart';
import '../../widgets/wind_overlay.dart';
import '../../widgets/weather/location_weather_sheet.dart';
import '../../widgets/map_hud_layout.dart';
import '../../widgets/weather/wind_pill.dart';
import '../field_manual_screen.dart';
import '../plant_result_screen.dart';
import '../pattern_result_screen.dart';
import '../hike_summary_screen.dart';
import '../trips_screen.dart';
import '../sky/ar_compass_screen.dart';
import '../sky/night_sky_screen.dart';
import '../sky/star_finder_screen.dart';
import '../../ballistics/standalone_calculator.dart';
import '../ballistic_calculator_screen.dart';
import '../profile_list_screen.dart';
import '../saved_hike_tracks_screen.dart';
import '../share_items_screen.dart';
import '../waypoints_screen.dart';
import '../../services/backup/share_data.dart';
import '../saved_plants_screen.dart';
import '../saved_tracks_screen.dart';
import '../offline_regions_screen.dart';
import '../../services/land_pack_service.dart';
import '../../services/offline_crown_land.dart';
import '../../services/hunting_unit_pack_service.dart';
import '../../services/trail_pack_service.dart';
import '../../services/parcel_pack_service.dart';
import '../../services/parcel_labels.dart';
import '../../services/live_land_layers.dart';
import '../../services/nl_crown_titles_service.dart';
import '../../services/wayback_imagery_service.dart';
import '../../services/setback_pack_service.dart';
import '../../services/setback_rules.dart';
import '../../services/navigation_launcher.dart';
import '../saved_weather_screen.dart';
import '../track_result_screen.dart';
import '../../widgets/backcountry/backcountry.dart';
import '../../widgets/app_notification.dart';

import '../../models/camping_trip.dart';
import '../../models/campsite.dart';
import '../../services/camping/camping_storage_service.dart';
import '../../services/camping/campsite_cache_service.dart';
import '../../services/camping/campsite_fetch_service.dart';
import '../../services/camping/campsite_parsers.dart';
import '../../services/saved_photo_store.dart';
import '../camping/camping_trips_screen.dart';
import '../camping/camping_trip_detail_screen.dart';
import '../../services/camping/camping_trip_links.dart';
import '../../services/gpx/backtrack_route.dart';
import '../../services/gpx/gpx_files.dart';
import '../../services/gpx/walk_in_route_planner.dart';
import '../../services/gpx/gpx_parser.dart';
import '../../widgets/camping/camping_trip_status.dart';
import '../../widgets/camping/shown_camping_trip_card.dart';
import '../camping/my_camps_screen.dart';
import '../camping/my_camp_editor_sheet.dart';
import '../../services/camping/my_camp_pick_controller.dart';
import '../../widgets/camping/my_camp_pick_banner.dart';
import '../camping/nearest_camps_screen.dart';
import '../../widgets/camping/camping_menu_sheet.dart';
import '../../widgets/camping/campsite_filter_sheet.dart';
import '../../widgets/camping/campsite_info_sheet.dart';
import '../../widgets/camping/offline_camping_areas_sheet.dart';

part '_weather.dart';
part '_hiking.dart';
part '_track_id.dart';
part '_plant_id.dart';
part '_ai_id.dart';
part '_poi.dart';
part '_poi_move.dart';
part '_share.dart';
part '_land_overlay.dart';
part '_setback_overlay.dart';
part '_hunting_unit_overlay.dart';
part '_trail_overlay.dart';
part '_parcel_overlay.dart';
part '_backcountry.dart';
part '_terrain.dart';
part '_contours.dart';
part '_radar.dart';
part '_thermals.dart';
part '_thermals_3d.dart';
part '_terrain_overlays.dart';
part '_wayback_imagery.dart';
part '_activity_profile.dart';
part '_hiker_tools.dart';
part '_ai_placement.dart';
part '_gpx_route.dart';
part '_shooter_origin.dart';
part '_trip.dart';
part '_shown_hike.dart';
part '_saved_weather.dart';
part '_map_menus.dart';
part '_directions.dart';
part '_camping_overlay.dart';
part '_camping_trip_map.dart';
part '_night_sky.dart';
part '_my_camp_pick.dart';
part '_route_edit.dart';
part '_stand_wind.dart';
part '_spot_wind_pick.dart';
part '_hunting_spot_map.dart';
part '_stand_groups_map.dart';
part '_spot_card_assets.dart';
part '_shot_line_3d.dart';

class MapScreen extends StatefulWidget {
  const MapScreen({super.key, this.debugBannerSlot});

  /// Test-only stand-in for a loaded banner ad, shown in the banner slot
  /// below the map. Always null in the app.
  @visibleForTesting
  final Widget? debugBannerSlot;

  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> with WidgetsBindingObserver {
  MapboxMap? _mapboxMap;
  PointAnnotationManager? _annotationManager;
  PolylineAnnotationManager? _lineManager;
  PointAnnotationManager? _labelManager;

  /// Measured height of the GPS panel (0 when hidden), so the zoom scale
  /// bar and top banners sit below it.
  double _gpsHudHeight = 0;

  /// Height of the map area (the body minus the banner ad below it).
  double? _mapAreaHeight;

  double get _gpsHudBand => gpsHudBandBelowCompass(_gpsHudHeight);
  double? _userLat;
  double? _userLon;
  bool _locationReady = false;
  bool _standWindConesEnabled = false;
  LocationWeather? _standWindWeather;
  final Map<String, ShotSolution> _lineSolutions = {};
  final Map<String, ({BallisticCalcInput input, String? profileId})>
  _lineCalcInputs = {};
  final Map<String, ({PatternResult result, ShotgunSetup setup})>
  _linePatterns = {};
  final Map<String, _AnnotationGroup> _annotationGroups = {};
  final Map<String, String> _labelToLine = {}; // label annot ID → line annot ID
  final Map<String, ({double sLat, double sLon, double tLat, double tLon})>
  _lineEndpoints = {};

  // ── Point-to-point ballistics (see _shooter_origin.dart) ──────────
  final Set<String> _customOriginLines = {}; // shots from a custom shooter

  // ── 3D shot lines (see _shot_line_3d.dart) ────────────────────────
  final Map<String, _ShotLine3dEntry> _shotLines3d = {};
  final Map<String, (ShotLineGround, ShotLineGround)> _spotShotGround3d = {};
  bool _shotLines3dRetry = false;
  final ShotLineRestoreQueue _shotLineRestoreQueue = ShotLineRestoreQueue();
  int _shotLinesClearGen = 0;
  bool _shotLines3dSyncing = false;
  bool _shotLines3dResync = false;
  PointAnnotation? _shooterPin; // pin at the custom shooter point
  (double, double)? _shooterPinAt; // where _shooterPin was drawn (lat, lon)
  int _shooterPinSeq = 0; // guards against racing pin updates
  String? _pickLineId; // shot to recompute when a shooter/target pick lands
  StreamSubscription<ShooterOriginState>? _originSub;
  late final MapBannerAdController _bannerAds = MapBannerAdController(
    adUnitId: () => AdService.bannerAdUnitId,
    onChanged: () {
      if (!mounted) return;
      setState(() {});
      // Android places the Mapbox ornaments with the bottom inset added;
      // re-apply them when the banner appears or goes away so they follow
      // the map area's own bottom edge (see mapAreaPadding).
      final map = _mapboxMap;
      if (map != null) {
        _applyMapOrnaments(map, context.read<UnitsCubit>().state);
      }
    },
  );
  BannerAd? get _bannerAd => _bannerAds.visibleAd;

  /// Whether the banner slot below the map is showing.
  bool get _bannerVisible =>
      _bannerAd != null || widget.debugBannerSlot != null;

  double _floatingCardBottom(BuildContext context) =>
      bottomCardAboveButtons(_mapAreaPadding(context));

  /// Tallest a raised bottom card may be: below the top safe area, with a
  /// little space left so the card never runs off a small or landscape screen.
  double _floatingCardMaxHeight(BuildContext context) {
    final mq = MediaQuery.of(context);
    final area = _mapAreaHeight ?? mq.size.height;
    final h = area - _floatingCardBottom(context) - gpsHudTop(mq.padding);
    if (_is3DEnabled) {
      // Leave room above the scrollable card for the 3D controller, keeping
      // the card at its full width. On a very short screen, keep at least
      // 160 pt for the card; the map stack then narrows it if necessary.
      final controllerHeight =
          16 + 16 + 2 + 120 + 2 + mq.textScaler.scale(10) * 1.5;
      final reserve = mq.padding.top + 8 + controllerHeight + 8;
      final in3D = area - _floatingCardBottom(context) - reserve;
      final limited = in3D >= 160 ? in3D : (h < 160 ? h : 160.0);
      if (limited <= 0) return 0;
      return limited < h ? limited : (h > 0 ? h : 0);
    }
    return h > 0 ? h : 0;
  }

  /// Safe-area padding as it applies to the map area (bottom inset dropped
  /// while the banner is shown below the map).
  EdgeInsets _mapAreaPadding(BuildContext context) => mapAreaPadding(
    MediaQuery.of(context).padding,
    bannerVisible: _bannerVisible,
  );
  StreamSubscription<SubscriptionState>? _subSub;
  bool _compassEnabled = false;
  double? _heading;
  double? _magnetHeading;
  double? _gpsHeading;
  double _speed = 0;
  StreamSubscription<CompassEvent>? _compassSub;
  DateTime? _lastCompassAppliedAt;
  double? _lastCompassApplied;
  bool _lowPower = LowPowerPrefs.instance.enabled;
  StreamSubscription<geo.Position>? _positionSub;
  PointAnnotationManager? _poiManager;
  final PoiService _poiService = PoiService();
  final LineService _lineService = LineService();
  final WeatherProfileService _weatherProfileService = WeatherProfileService();
  final Map<String, Poi> _poiAnnotations = {};
  final Map<String, PointAnnotation> _poiPinById = {}; // poi id -> pin
  final PoiMoveController _poiMove = PoiMoveController(); // Move waypoint mode
  // On-map good-wind selector state
  bool _spotWindPickActive = false;
  double? _spotWindPickLat;
  double? _spotWindPickLon;
  String _spotWindPickName = '';
  List<String> _spotWindPickSelected = const [];
  Future<void> Function(List<String>? picked)? _spotWindPickComplete;
  Offset? _spotWindPickScreenCenter;
  double _spotWindPickBearingDeg = 0;
  int _spotWindPickSyncGen = 0;
  // On-map parking-spot pick mode
  Poi? _spotParkingPickStand;
  // Active Hunting Spot map card state
  HuntingSpot? _activeHuntingSpot;
  Poi? _activeHuntingSpotStand;
  Poi? _activeHuntingSpotParking;
  GpxRoute? _activeHuntingSpotWalkIn;
  List<Poi> _activeHuntingSpotLinkedPois = const [];
  StandWindRating? _activeHuntingSpotRating;
  HuntForecastDay? _activeHuntingSpotForecast;
  SunTimes? _activeHuntingSpotSunTimes;
  int? _activeHuntingSpotUtcOffsetSec;
  int _huntingSpotOpenGen = 0;
  // Active Stand Group map view state
  StandGroup? _activeStandGroup;
  List<Poi> _activeStandGroupStands = const [];
  List<HuntingSpot> _activeStandGroupSpots = const [];
  List<GpxRoute> _activeStandGroupWalkIns = const [];
  PointAnnotation? _poiMovePin; // the pin being moved
  final _HikerTools _hikerTools = _HikerTools(); // AI pins + measuring
  bool _windEnabled = false;
  bool _windLoading = false;
  bool _windManual =
      false; // true when wind was entered manually (no animation)
  WindField? _windField;
  double _windBearingDeg = 0;
  double _windSpeedMph = 0;
  double? _manualTempF;
  double? _manualPressureInHg;
  double? _manualHumidity;
  double _mapBearing = 0;
  double _mapZoom = 14;
  bool _lineTapped = false; // suppress POI picker when a line is tapped

  /// Last pointer-down position on the map (map-local logical pixels).
  /// Annotation tap callbacks carry no touch position, so route editing
  /// uses this to recover where an annotation-consumed tap actually landed.
  Offset? _lastMapPointer;

  /// The map widget's box, used to convert overlay drag positions into
  /// map-local logical pixels.
  final GlobalKey _mapBoxKey = GlobalKey();
  bool _windPickLocation = false; // true while user is tapping a wind location
  DateTime? _windForecastTime; // non-null when "Later" flow is active

  // ── Location weather (see _weather.dart) ──────────────────────────
  bool _weatherPickLocation = false; // next map tap opens weather sheet
  LocationWeather? _focusWeather; // live weather at the map focus
  (double, double)? _focusCenter; // where _focusWeather was requested
  Timer? _focusWeatherTimer; // debounces pill refreshes

  // ── Saved weather playback (see _saved_weather.dart) ─────────────
  WeatherProfile? _savedPlayback; // snapshot being played back, if any
  HourlyWeather? _savedPlaybackHour; // hour selected in the saved sheet
  (double, double)? _savedCamCenter; // camera centre during playback

  // ── 3D terrain state ──────────────────────────────────────────────
  bool _is3DEnabled = false;
  /// True while a 3D enable/disable is applying to the map.
  bool _terrainBusy = false;
  /// A 3D tap arrived while [_terrainBusy]; reconcile afterwards.
  bool _terrainRetoggle = false;

  /// Open expandable button menu (Tools bottom-left / Map Controls
  /// bottom-right). See _map_menus.dart.
  _MapMenu _openMapMenu = _MapMenu.none;

  // ── Ballistic calculator two-point map pick state ────────────────
  bool _calcPickActive = false;
  BallisticCalcInput? _calcPickInput;
  String? _calcPickRifleId;
  PointAnnotation? _calcPickPin;
  PolylineAnnotation? _calcPickLine;
  // ── Camping overlay state (see _camping_overlay.dart) ────────────
  bool _campingOverlayEnabled = false;
  CampsiteFilter _campingFilter = CampsiteFilter.empty;
  List<Campsite> _campingVisibleSites = const [];
  List<Campsite> _campingLiveCache = const [];
  final Map<String, Campsite> _campingById = {};
  Timer? _campingIdleTimer;
  // ── My Camp pick-on-map state (see _my_camp_pick.dart) ───────────
  VoidCallback? _myCampPickListener;
  bool _myCampPickShown = false;
  double? _myCampPickLat;
  double? _myCampPickLon;
  /// Default 3D terrain exaggeration for a fresh map.
  double _elevationExaggeration = 3.0;

  // ── Land overlay state ────────────────────────────────────────────
  bool _landOverlayEnabled = false;
  Set<String> _landOverlayFilters = _MapScreenLandOverlay
      .allManagerCategories
      .keys
      .toSet();
  final Set<String> _landPackIds = {}; // land data sources on the map
  Timer? _landViewTimer; // debounces background land-data fetches
  (double, double)? _landPrefetchAt; // last point land data was prefetched for

  // ── Setback overlay state ─────────────────────────────────────────
  bool _setbackOverlayEnabled = false;
  final Set<String> _setbackPackIds = {}; // setback packs on the map
  bool _setbackLegacyOn = false; // legacy Mapbox tileset fallback shown
  Timer? _setbackViewTimer; // debounces background setback fetches
  String? _setbackRegionId; // region under the map centre (legend rules)
  SetbackManifest? _setbackManifest; // building-data vintage + attribution
  bool _setbackNoData = false; // no pack/fallback for the active region

  // ── Property parcel overlay state ─────────────────────────────────
  bool _parcelOverlayEnabled = false;
  final Set<String> _parcelPackIds = {}; // parcel packs on the map
  Timer? _parcelViewTimer; // debounces background parcel pack fetches
  bool _parcelNoCoverageNotified = false;

  // ── Hunting unit overlay state ────────────────────────────────────
  bool _huntingUnitOverlayEnabled = false;
  final Set<String> _huntingUnitPackIds = {}; // hunting unit packs on the map
  Timer? _huntingUnitViewTimer; // debounces background hunting unit fetches
  bool _huntingUnitNoCoverageNotified = false;

  // ── Trail & woods-track overlay state ─────────────────────────────
  bool _trailOverlayEnabled = false;
  final Set<String> _trailPackIds = {}; // trail packs on the map
  /// Bumped on every Trails toggle so in-flight adds/removes can tell they
  /// were superseded by a newer toggle.
  int _trailOverlayGeneration = 0;

  // ── Topographic contour lines ─────────────────────────────────────
  bool _contourOverlayEnabled = false;
  /// Serialises contour layer add / remove operations.
  Future<void> _contourLayerQueue = Future<void>.value();

  /// The saved-choice restore, started once (from initState or style load).
  Future<void>? _contourPrefRestore;
  bool _contourToggledByUser = false;

  // ── Shaded relief, slope angle & US NAIP aerial imagery ───────────
  bool _reliefOverlayEnabled = false;
  bool _slopeOverlayEnabled = false;
  bool _naipOverlayEnabled = false;
  // ── Live ArcGIS parcel & Crown land gap overlays ──────────────────
  final Set<String> _liveParcelSourceIds = {};
  final Set<String> _livePublicLandSourceIds = {};
  bool _nlCrownTitlesShown = false;
  bool _nlCrownTitlesMayExist = false;
  int _nlCrownTitlesSeq = 0;
  Future<void> _nlCrownTitlesMapQueue = Future<void>.value();
  // ── Historical Imagery (Esri World Imagery Wayback, Pro) ──────────
  bool _waybackOverlayEnabled = false;
  bool _waybackLoading = false;
  List<WaybackRelease> _waybackReleases = const [];
  int _waybackIndex = 0;
  Timer? _waybackSliderDebounce;
  Future<void> _waybackLayerQueue = Future<void>.value();
  Future<void> _terrainOverlayQueue = Future<void>.value();
  Future<void>? _terrainOverlayPrefRestore;
  bool _reliefToggledByUser = false;
  bool _slopeToggledByUser = false;
  bool _naipToggledByUser = false;

  // ── Animated Rain Radar (Pro) ─────────────────────────────────────
  bool _radarOverlayEnabled = false;
  Future<void> _radarLayerQueue = Future<void>.value();
  Future<void>? _radarPrefRestore;
  bool _radarToggledByUser = false;
  List<DateTime> _radarFrames = const [];
  int _radarFrameIndex = 0;
  bool _radarPlaying = false;
  int _radarHoldTicks = 0;

  /// True while the NOAA nowCOAST US source is the visible radar source.
  bool _radarUseUsSource = false;
  bool _radarOpacityDirty = false;
  DateTime? _radarSourceCheckAt;
  Timer? _radarSourceCheckTimer;
  Timer? _radarAnimTimer;

  // ── Animated Thermals (Pro) ───────────────────────────────────────
  ThermalDisplayMode _thermalDisplayMode = ThermalDisplayMode.off;
  Future<void>? _thermalsPrefRestore;
  bool _thermalsToggledByUser = false;
  final ValueNotifier<ThermalCamera> _thermalCamera = ValueNotifier<ThermalCamera>(
    const ThermalCamera(centerLat: 44.65, centerLon: -63.57, zoom: 14),
  );
  ThermalField? _thermalField;
  final ValueNotifier<ThermalProjectionGrid?> _thermalProjection =
      ValueNotifier<ThermalProjectionGrid?>(null);
  bool _thermalProjBusy = false;
  bool _thermalProjAgain = false;

  /// True while thermals / wind are drawn as terrain-draped style layers
  /// (pitched or 3D view) instead of the flat Canvas overlays.
  bool _drapedFlowActive = false;
  double _drapedVisibleAreaRatio = 1.0;
  bool _drapedSyncRunning = false;
  bool _drapedSyncAgain = false;
  bool _drapedTickBusy = false;
  Timer? _drapedFlowTimer;
  DateTime? _drapedLastTick;
  final DrapedWindBuilder _wind3dFlow = DrapedWindBuilder();
  double _thermalBuiltCoverage = 1.0;

  /// Camera position for which a visible-ground miss already forced one
  /// thermal field rebuild (see _rebuildThermalFieldIfVisibleGroundMissed).
  String? _thermalVisibleMissKey;
  Timer? _drapedVisibleCheckTimer;
  LocationWeather? _thermalWeather;
  double _thermalForecastOffsetHours = 0.0;
  bool _thermalLoading = false;
  bool _thermalPanelCollapsed = false;
  bool _appResumed = true;
  Timer? _thermalRebuildTimer;
  int _thermalBuildGen = 0;
  DateTime? _thermalWeatherFetchedAt;
  DateTime? _thermalWeatherFailedAt;
  double _thermalWeatherFailedLat = 0;
  double _thermalWeatherFailedLon = 0;
  bool _thermalRebuildPending = false;
  bool _thermalDisableForSubscription = false;
  ThermalCamera? _thermalBuiltCamera;
  Size? _thermalBuiltSize;
  DateTime? _thermalBuiltAt;
  double _thermalBuiltOffset = 0;
  /// Generation that added (or last claimed) each pack in [_trailPackIds].
  final Map<String, int> _trailPackGenerations = {};
  /// Packs whose layers a stale add is still removing; a newer add of the
  /// same pack waits for that removal so it doesn't skip and lose the pack.
  final Map<String, Future<void>> _trailPackRemovals = {};
  /// Serializes trail layer adds and removes so they never interleave.
  Future<void> _trailLayerQueue = Future<void>.value();
  Timer? _trailViewTimer; // debounces background trail pack fetches
  bool _trailNoCoverageNotified = false;

  // ── Manual location override ──────────────────────────────────────
  bool _locationOverride = false;
  bool _locationPickMode = false;
  double? _overrideLat;
  double? _overrideLon;
  PointAnnotation? _overridePin;

  double? get _effectiveLat => _locationOverride ? _overrideLat : _userLat;
  double? get _effectiveLon => _locationOverride ? _overrideLon : _userLon;

  // ── Startup camera (open on the user's location, not the USA centre) ──
  final StartupCameraController _startupCamera = StartupCameraController();
  final LastLocationStore _lastLocationStore = const LastLocationStore();
  bool _initialCameraResolved = false; // last known location lookup finished
  DateTime? _lastLocationSavedAt;
  LatLonPoint? _lastLocationSaved;
  Timer? _viewportSaveTimer;
  MapViewport? _lastSeenViewport; // latest camera read from the map

  // Zoom-only scale bar under the top-left profile pill (see ZoomScaleBar).
  final ZoomScaleVisibility _zoomScale = ZoomScaleVisibility();
  double _scaleZoom = 14;
  double _scaleLat = 0;

  void _onScaleCameraChanged(CameraChangedEventData e) {
    final cam = e.cameraState;
    final lat = cam.center.coordinates.lat.toDouble();
    final wasVisible = _zoomScale.visible;
    _zoomScale.onCameraChanged(cam.zoom);
    final moved = cam.zoom != _scaleZoom || lat != _scaleLat;
    if (!mounted) return;
    if (_zoomScale.visible && (moved || !wasVisible)) {
      setState(() {
        _scaleZoom = cam.zoom;
        _scaleLat = lat;
      });
    } else {
      _scaleZoom = cam.zoom;
      _scaleLat = lat;
    }
  }

  // ── Hike tracking state ───────────────────────────────────────────
  bool _hikeTrackLayerReady = false; // true once GeoJSON source + layers exist
  StreamSubscription<HikeTrackState>? _hikeTrackSub;
  StreamSubscription<ProfileState>? _profileSub;
  StreamSubscription<ActivityProfile>? _activitySub;
  StreamSubscription<Units>? _unitsSub;
  StreamSubscription<ShotgunPatternState>? _patternSub;

  // ── Back to Truck / Camp (see _backcountry.dart) ──────────────────
  final BackToCampCubit _backToCamp = BackToCampCubit()..load();

  // ── In-app waypoint directions (see _directions.dart) ─────────────
  final WaypointDirectionsCubit _waypointDirections = WaypointDirectionsCubit();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    LowPowerPrefs.instance.addListener(_onLowPowerChanged);
    unawaited(LowPowerPrefs.instance.load());
    unawaited(_restoreContourPreference());
    unawaited(_restoreTerrainOverlayPreferences());
    unawaited(_restoreRadarPreference());
    unawaited(_restoreThermalsPreference());
    _resolveInitialCamera();
    _initLocation();
    _initSharedWaypointLinks();
    _attachHikerTools();
    _attachTripTools();
    _attachShownHikeTools();
    _attachCampingTripTools();
    _attachMyCampPick();
    PendingMapFocus.pending.addListener(_onPendingMapFocus);
    // Keep the native Mapbox scale bar disabled if units change.
    _unitsSub = context.read<UnitsCubit>().stream.listen((units) {
      final map = _mapboxMap;
      if (mounted && map != null) _applyMapOrnaments(map, units);
      // Contour elevation labels follow the feet / metres setting.
      if (mounted) unawaited(_refreshContourLabels());
      if (mounted && _activeHuntingSpot != null) {
        unawaited(_renderActiveHuntingSpotLayers());
      } else if (mounted && _activeStandGroup != null) {
        unawaited(_renderActiveStandGroupLayers());
      }
    });
    _compassSub = FlutterCompass.events?.listen((event) {
      if (mounted && event.heading != null) {
        final now = DateTime.now();
        if (!LowPowerTuning.shouldApplyCompass(
          lowPower: LowPowerPrefs.instance.enabled,
          now: now,
          lastAppliedAt: _lastCompassAppliedAt,
          heading: event.heading!,
          lastHeading: _lastCompassApplied,
        )) {
          return;
        }
        _lastCompassAppliedAt = now;
        _lastCompassApplied = event.heading;
        _magnetHeading = event.heading;
        // Use magnetometer when stationary (speed < 2 m/s)
        if (_speed < 2) {
          setState(() => _heading = _magnetHeading);
          _updateMapBearing();
        }
      }
    });
    // Only load ads for free-tier users
    final subCubit = context.read<SubscriptionCubit>();
    if (subCubit.state is! SubscriptionPro) {
      _bannerAds.enable();
      // Defer ad loading until after the first frame so MediaQuery is available
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _syncBannerAd();
      });
    }
    // Listen for subscription changes to hide ads after purchase
    _subSub = subCubit.stream.listen((state) {
      if (state is SubscriptionPro && _bannerAds.enabled) {
        _bannerAds.disableAndDisposeAd();
      }
      unawaited(_onThermalsSubscriptionChanged(state));
    });
    // Adjust zoom when profile loads/changes (shotgun → closer)
    // Also swap visible lines to match the new profile.
    String? lastProfileId;
    _profileSub = context.read<ProfileCubit>().stream.listen((state) {
      if (!mounted || _mapboxMap == null) return;
      if (state is ProfileLoaded && _activityProfile.showBallistics) {
        _adjustZoomForProfile(state.profile);
        // Only clear & reload lines when switching to a different profile.
        if (state.profile.id != lastProfileId) {
          lastProfileId = state.profile.id;
          _clearAllLines();
          _loadSavedLines(profileId: state.profile.id);
        }
      }
    });
    // Hide/restore hunting-only tools when the Activity Profile changes.
    var lastActivity = context.read<ActivityProfileCubit>().state;
    _activitySub = context.read<ActivityProfileCubit>().stream.listen((next) {
      final previous = lastActivity;
      lastActivity = next;
      _onActivityProfileChanged(previous, next);
    });
    // Redraw the shooter pin whenever the custom shooter origin changes.
    _originSub = context.read<ShooterOriginCubit>().stream.listen(
      _onOriginChanged,
    );
    // Keep _linePatterns in sync when pattern result screen re-predicts.
    _patternSub = context.read<ShotgunPatternCubit>().stream.listen((state) {
      if (!mounted) return;
      if (state is PatternReady &&
          state.lineId != null &&
          _linePatterns.containsKey(state.lineId)) {
        _linePatterns[state.lineId!] = (
          result: state.result,
          setup: state.setup,
        );
      }
    });
    // Listen for hike track state changes to update the path on the map
    _hikeTrackSub = context.read<HikeTrackCubit>().stream.listen((state) {
      if (!mounted) return;
      _onTripHikeState(state);
      if (state is HikeTrackRecording) {
        _stopPositionStream();
        if (state.points.isNotEmpty) {
          final last = state.points.last;
          _userLat = last.lat;
          _userLon = last.lon;
          if (!_locationReady) {
            setState(() => _locationReady = true);
          }
          _onLiveFix(last.lat, last.lon);
        }
        _updateHikeTrackPath(state.points);
        setState(() {});
      } else if (state is HikeTrackPaused) {
        setState(() {});
      } else if (state is HikeTrackStopped) {
        _startPositionStream();
        _updateHikeTrackPath(state.track.points);
        setState(() {});
        _openHikeSummary(state.track);
      } else if (state is HikeTrackIdle) {
        _startPositionStream();
        _clearHikeTrackPath();
        setState(() {});
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      if (_appResumed) {
        _appResumed = false;
        if (mounted && _thermalsEnabled) setState(() {});
      }
      _syncDrapedFlowTimer();
      _viewportSaveTimer?.cancel();
      _saveViewportNow();
    }
    if (state == AppLifecycleState.resumed) {
      if (!_appResumed) {
        _appResumed = true;
        if (mounted && _thermalsEnabled) {
          setState(() {});
          _onThermalsMapIdle();
        }
        _syncDrapedFlowTimer();
      }
      // iOS may reclaim the loopback socket while suspended.
      if (_landPackIds.isNotEmpty ||
          _setbackPackIds.isNotEmpty ||
          _parcelPackIds.isNotEmpty ||
          _huntingUnitPackIds.isNotEmpty ||
          _trailPackIds.isNotEmpty) {
        LandPackService.instance.ensureServer();
      }
      _landPrefetch();
      _scheduleFocusWeather();
      final hikeState = context.read<HikeTrackCubit>().state;
      if (hikeState is HikeTrackRecording && hikeState.points.isNotEmpty) {
        final last = hikeState.points.last;
        _userLat = last.lat;
        _userLon = last.lon;
        _updateHikeTrackPath(hikeState.points);
        setState(() {});
      }
    }
  }

  @override
  void dispose() {
    _disposeShotLines3d();
    WidgetsBinding.instance.removeObserver(this);
    LowPowerPrefs.instance.removeListener(_onLowPowerChanged);
    _viewportSaveTimer?.cancel();
    _waybackSliderDebounce?.cancel();
    _zoomScale.dispose();
    // The map view may already be gone; persist the last camera we saw.
    final seen = _lastSeenViewport;
    if (seen != null && _startupCamera.shouldSaveViewport(seen)) {
      _lastLocationStore.saveViewport(seen);
    }
    _landViewTimer?.cancel();
    _setbackViewTimer?.cancel();
    _parcelViewTimer?.cancel();
    _huntingUnitViewTimer?.cancel();
    _trailViewTimer?.cancel();
    _campingIdleTimer?.cancel();
    _radarAnimTimer?.cancel();
    _radarSourceCheckTimer?.cancel();
    _thermalRebuildTimer?.cancel();
    _drapedFlowTimer?.cancel();
    _drapedVisibleCheckTimer?.cancel();
    _thermalBuildGen++;
    _thermalCamera.dispose();
    _thermalProjection.dispose();
    _focusWeatherTimer?.cancel();
    _compassSub?.cancel();
    _stopPositionStream();
    _subSub?.cancel();
    _hikeTrackSub?.cancel();
    _patternSub?.cancel();
    _profileSub?.cancel();
    _activitySub?.cancel();
    _unitsSub?.cancel();
    _originSub?.cancel();
    _disposeSharedWaypointLinks();
    _bannerAds.dispose();
    _backToCamp.close();
    _waypointDirections.close();
    unawaited(ScreenWake.setEnabled(false));
    _disposeCampingTripTools();
    _disposeHikerTools();
    _disposeTripTools();
    _disposeShownHikeTools();
    _disposeMyCampPick();
    PendingMapFocus.pending.removeListener(_onPendingMapFocus);
    _poiMove.dispose();
    super.dispose();
  }

  /// Loads the banner for the current orientation, or reloads it when the
  /// orientation changed: portrait keeps the anchored adaptive banner sized
  /// to the screen width, landscape uses the slim fixed 320x50 banner.
  void _onPendingMapFocus() {
    if (!mounted || _mapboxMap == null) return;
    unawaited(_consumePendingMapFocus());
  }

  Future<void> _consumePendingMapFocus() async {
    final map = _mapboxMap;
    if (map == null || !mounted) return;
    final target = PendingMapFocus.take();
    if (target == null) return;
    _noteStartupExplicitTarget();
    _startupCamera.markUserMovedMap();
    switch (target.kind) {
      case MapFocusKind.stand:
        final spot = await HuntingSpotService.instance.getById(target.id);
        final allPois = await _poiService.loadAll();
        if (!mounted) return;
        final standPoi = spot != null
            ? allPois.where((p) => p.id == spot.standPoiId).firstOrNull
            : allPois.where((p) => p.id == target.id).firstOrNull;
        if (standPoi != null) {
          await _openHuntingSpotOnMap(standPoi, showAll: true);
        }
        return;
      case MapFocusKind.gpxRoute:
        final cubit = context.read<GpxRouteCubit>();
        if (cubit.state.routes.isEmpty) {
          await cubit.load();
        }
        if (!mounted) return;
        final route = cubit.state.routes
            .where((r) => r.id == target.id)
            .firstOrNull;
        if (route != null) {
          cubit.activate(route.id);
          await _flyToGpxRoute(route);
        }
        return;
      case MapFocusKind.hikeTrack:
        final tracks = await HikeTrackService().loadAll();
        if (!mounted) return;
        final track = tracks.where((t) => t.id == target.id).firstOrNull;
        if (track != null) {
          _shownHikeCubit.show(track);
        }
        return;
      case MapFocusKind.poi:
        final allPois = await _poiService.loadAll();
        if (!mounted) return;
        final poi = allPois.where((p) => p.id == target.id).firstOrNull;
        if (poi == null) return;
        if (poi.typeId == 'stand') {
          await _openHuntingSpotOnMap(poi, showAll: true);
        } else {
          await map.flyTo(
            CameraOptions(
              center: Point(coordinates: Position(poi.longitude, poi.latitude)),
              zoom: 15.5,
            ),
            MapAnimationOptions(duration: 600),
          );
        }
        return;
    }
  }

  void _syncBannerAd() {
    if (!mounted) return;
    _bannerAds.sync(
      orientation: MediaQuery.orientationOf(context),
      portraitWidth: MediaQuery.sizeOf(context).width.truncate(),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Reload the banner at the right size after a rotation. The controller
    // ignores repeats for the orientation it already requested. Deferred to
    // after the frame because syncing can retire an ad and ask for a rebuild,
    // which is not allowed while dependencies are changing.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncBannerAd();
    });
  }

  /// Low Power Mode toggled: show/hide the indicator and, unless a hike is
  /// recording (its own stream feeds the map then), restart the live
  /// position stream with the new distance filter.
  void _onLowPowerChanged() {
    if (!mounted) return;
    final now = LowPowerPrefs.instance.enabled;
    if (now == _lowPower) return;
    _lowPower = now;
    final hikeState = context.read<HikeTrackCubit>().state;
    if (hikeState is! HikeTrackRecording && _positionSub != null) {
      _startPositionStream();
    }
    setState(() {});
  }

  void _stopPositionStream() {
    _positionSub?.cancel();
    _positionSub = null;
  }

  void _startPositionStream() {
    final lowPower = LowPowerPrefs.instance.enabled;
    debugPrint(
      '[LowPower] map stream lowPower=$lowPower accuracy=high '
      'distanceFilter=${LowPowerTuning.mapDistanceFilter(lowPower)}',
    );
    final hikeState = context.read<HikeTrackCubit>().state;
    if (hikeState is HikeTrackRecording) return;
    _stopPositionStream();
    _positionSub =
        geo.Geolocator.getPositionStream(
          locationSettings: LowPowerTuning.mapLocationSettings(
            LowPowerPrefs.instance.enabled,
          ),
        ).listen(
          (pos) {
            if (!mounted) return;
            GpsFixStore.instance.report(pos);
            _speed = pos.speed;
            _userLat = pos.latitude;
            _userLon = pos.longitude;
            _maybeLandPrefetchOnMove(pos.latitude, pos.longitude);
            _reportTripPosition();
            // First position from stream → mark ready & centre (once)
            if (!_locationReady) {
              setState(() => _locationReady = true);
            }
            _onLiveFix(pos.latitude, pos.longitude);
            // Use GPS bearing when moving (speed >= 2 m/s) and bearing is valid
            if (_speed >= 2 && pos.heading >= 0) {
              _gpsHeading = pos.heading;
              setState(() => _heading = _gpsHeading);
              _updateMapBearing();
            }
          },
          onError: (error) {
            debugPrint('[MapScreen] location stream error: $error');
          },
        );
  }

  Future<void> _initLocation() async {
    bool serviceEnabled = await geo.Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      GpsFixStore.instance.reportDenied();
      return;
    }

    geo.LocationPermission permission = await geo.Geolocator.checkPermission();
    if (permission == geo.LocationPermission.denied) {
      permission = await geo.Geolocator.requestPermission();
      if (permission == geo.LocationPermission.denied) {
        GpsFixStore.instance.reportDenied();
        return;
      }
    }
    if (permission == geo.LocationPermission.deniedForever) {
      GpsFixStore.instance.reportDenied();
      return;
    }

    // Start position stream only after location permission is granted
    _startPositionStream();

    // getCurrentPosition can be slow (10+ s on iOS waiting for GPS lock).
    // The position stream already triggers the initial fly on the first
    // emission, so we only use this as a fallback for a more accurate fix.
    try {
      final pos = await geo.Geolocator.getCurrentPosition(
        locationSettings: const geo.LocationSettings(
          accuracy: geo.LocationAccuracy.high,
        ),
      );
      if (mounted) {
        GpsFixStore.instance.report(pos);
        _userLat = pos.latitude;
        _userLon = pos.longitude;
        if (!_locationReady) {
          setState(() => _locationReady = true);
        }
        _onLiveFix(pos.latitude, pos.longitude);
      }
    } catch (_) {
      // Stream-based fallback handles the initial centring.
    }
  }

  /// Loads the persisted / OS cached location before the map is built so the
  /// map's initial camera can open there instead of the middle of the USA.
  Future<void> _resolveInitialCamera() async {
    // Never hold the map back for long if storage or the OS cache is slow.
    final timeout = Timer(const Duration(seconds: 2), () {
      if (mounted && !_initialCameraResolved) {
        setState(() => _initialCameraResolved = true);
      }
    });
    SavedLocation? best;
    MapViewport? viewport;
    try {
      viewport = await _lastLocationStore.loadViewport();
      best = await _lastLocationStore.load();
      final permission = await geo.Geolocator.checkPermission();
      if (permission == geo.LocationPermission.always ||
          permission == geo.LocationPermission.whileInUse) {
        final cached = await geo.Geolocator.getLastKnownPosition();
        if (cached != null) {
          best = newestSavedLocation(
            best,
            SavedLocation(
              LatLonPoint(cached.latitude, cached.longitude),
              cached.timestamp,
            ),
          );
        }
      }
    } catch (e) {
      debugPrint('[MapScreen] last known location unavailable: $e');
    }
    if (!mounted) return;
    _startupCamera.setSavedViewport(viewport);
    if (best != null) _startupCamera.setLastKnown(best.point);
    timeout.cancel();
    if (!_initialCameraResolved) {
      setState(() => _initialCameraResolved = true);
    }
    // If the 2 s timeout already built the map at the fallback camera, the
    // saved viewport / last known location is applied now.
    _applyStartupCamera();
  }

  /// Caps an expanded Tools / Map Controls menu at the space between the
  /// bottom of the top HUD row (compass, GPS panel and weather pill) and the
  /// menu's toggle, so on short screens (landscape) the entries scroll
  /// instead of running up over the top HUD. The limit reaches
  /// [MapExpandableMenu] through [MapMenuHeightLimit].
  Widget _menuHeightLimit(BuildContext context, Widget menu) {
    final mq = MediaQuery.of(context);
    // The banner ad sits below the map in the body Column, so the map (and
    // its menus) is shorter than the screen. Measure the map area itself.
    final areaHeight = _mapAreaHeight ?? mq.size.height;
    final topHudBottom =
        gpsHudTop(mq.padding) +
        math.max(kMapCompassSize, _gpsHudHeight) +
        kTopBannerGap;
    final maxHeight =
        areaHeight - topHudBottom - sideButtonsBottom(_mapAreaPadding(context));
    return MapMenuHeightLimit(
      maxHeight: maxHeight > 0 ? maxHeight : 0,
      child: menu,
    );
  }

  /// Max height of the expanded GPS panel: keeps it above the collapsed
  /// left Tools button (and the bottom ornament strip) on short screens.
  double _gpsHudMaxHeight(BuildContext context) {
    final mq = MediaQuery.of(context);
    final bottomReserved = sideButtonsBottom(_mapAreaPadding(context)) + 44 + 12;
    final h =
        mq.size.height -
        gpsHudTop(mq.padding) -
        bottomReserved -
        _gpsHudScaleBand;
    return h.clamp(60.0, 400.0);
  }

  static const double _gpsHudScaleBand = kGpsHudScaleBarBand + kGpsHudBottomGap;

  /// A live position arrived (stream, getCurrentPosition or hike track).
  void _onLiveFix(double lat, double lon) {
    _persistLastLocation(LatLonPoint(lat, lon));
    _startupCamera.setLiveFix(LatLonPoint(lat, lon));
    _applyStartupCamera();
  }

  /// Saves the last known location, at most once a minute unless it moved.
  void _persistLastLocation(LatLonPoint point) {
    if (!point.isValid) return;
    final now = DateTime.now();
    final prev = _lastLocationSaved;
    final prevAt = _lastLocationSavedAt;
    if (prev != null &&
        prevAt != null &&
        now.difference(prevAt) < const Duration(minutes: 1) &&
        (prev.lat - point.lat).abs() < 0.001 &&
        (prev.lon - point.lon).abs() < 0.001) {
      return;
    }
    _lastLocationSaved = point;
    _lastLocationSavedAt = now;
    _lastLocationStore.save(point, recordedAt: now);
  }

  double _startupZoom() {
    final ps = context.read<ProfileCubit>().state;
    return ps is ProfileLoaded && ps.profile is ShotgunSetup ? 17.0 : 15.0;
  }

  /// Applies whatever startup camera move is pending (idempotent).
  Future<void> _applyStartupCamera() async {
    final map = _mapboxMap;
    if (map == null || !mounted) return;
    final move = _startupCamera.takeNextMove();
    if (move == StartupCameraMove.none) return;
    if (move == StartupCameraMove.restoreViewport) {
      final vp = _startupCamera.savedViewport;
      if (vp == null) return;
      await _setStartupCamera(map, vp.center, live: false, zoom: vp.zoom);
      return;
    }
    final target = move == StartupCameraMove.centerOnLiveFix
        ? _startupCamera.liveFix
        : _startupCamera.lastKnown;
    if (target == null) return;
    await _setStartupCamera(
      map,
      target,
      live: move == StartupCameraMove.centerOnLiveFix,
    );
  }

  Future<void> _setStartupCamera(
    MapboxMap map,
    LatLonPoint target, {
    required bool live,
    double? zoom,
  }) async {
    final lat = _locationOverride ? (_overrideLat ?? target.lat) : target.lat;
    final lon = _locationOverride ? (_overrideLon ?? target.lon) : target.lon;
    final camera = CameraOptions(
      center: Point(coordinates: Position(lon, lat)),
      zoom: zoom ?? _startupZoom(),
      bearing: _compassEnabled && _heading != null ? _heading! : null,
    );
    try {
      if (live && _startupCamera.lastKnown != null) {
        // Already showing the last known spot: animate to the fresh fix.
        await map.flyTo(camera, MapAnimationOptions(duration: 800));
      } else {
        await map.setCamera(camera);
      }
    } catch (e) {
      debugPrint('[MapScreen] startup camera failed: $e');
    }
  }

  /// Re-applies the startup camera once the style has loaded, in case an
  /// earlier camera change was dropped (style not loaded yet, or the iOS
  /// platform view not sized yet when the map was created).
  Future<void> _onStyleLoaded(StyleLoadedEventData _) async {
    final map = _mapboxMap;
    if (map == null || !mounted) return;
    // Style (re)loads drop custom layers: restore the saved-area circle.
    final savedPlayback = _savedPlayback;
    if (savedPlayback != null) unawaited(_drawSavedArea(savedPlayback));
    if (_campingOverlayEnabled) unawaited(_refreshCampingLayer(fetchOnline: false));
    // Style (re)loads drop the contour, terrain, and radar layers too.
    unawaited(_restoreContourPreference());
    unawaited(_restoreTerrainOverlayPreferences());
    unawaited(_restoreRadarPreference());
    // Style (re)loads drop the live land/parcel rasters and Wayback imagery.
    if (_waybackOverlayEnabled) unawaited(_applyWaybackLayer());
    if (_landOverlayEnabled) {
      _livePublicLandSourceIds.clear();
      unawaited(_ensureLandForView());
    }
    if (_parcelOverlayEnabled) {
      _liveParcelSourceIds.clear();
      unawaited(_restoreParcelPacksAfterStyleReload());
    }
    // Style (re)loads drop the saved-route and route-edit layers too.
    unawaited(_restoreRouteEditAfterStyleReload());
    // Style (re)loads drop the shown saved hike layers too.
    unawaited(_restoreShownHikeAfterStyleLoad());
    unawaited(_consumePendingMapFocus());
    unawaited(_restoreCampingTripAfterStyleLoad());
    if (_standWindConesEnabled || _activeHuntingSpot != null) {
      unawaited(_refreshStandWindCones());
    }
    // Style (re)loads drop the draped 3D thermals / wind layers too.
    _restoreDrapedFlowAfterStyleLoad();
    // Style (re)loads drop the hunting spot route, measurement and ring layers.
    if (_activeHuntingSpot != null) {
      unawaited(_renderActiveHuntingSpotLayers());
    }
    // Style (re)loads drop the elevated 3D shot line layer too.
    unawaited(_syncShotLines3d());
    await _applyStartupCamera();
    final applied = _startupCamera.appliedTarget;
    if (applied == null || !mounted) return;
    try {
      final cam = await map.getCameraState();
      final c = cam.center.coordinates;
      final off =
          (c.lat.toDouble() - applied.lat).abs() > 0.01 ||
          (c.lng.toDouble() - applied.lon).abs() > 0.01;
      // Only correct a camera that fell back to the default view; never
      // fight a camera the user or another feature has moved.
      if (off && cam.zoom <= 4.5 && !_startupCamera.suppressed) {
        await _setStartupCamera(
          map,
          applied,
          live: false,
          zoom: _startupCamera.restoredViewport
              ? _startupCamera.savedViewport?.zoom
              : null,
        );
      }
    } catch (e) {
      debugPrint('[MapScreen] startup camera check failed: $e');
    }
  }

  void _onUserMovedMap(MapContentGestureContext _) {
    _startupCamera.markUserMovedMap();
    // Don't let a delayed saved-hike re-fit undo the user's own pan/zoom.
    _shownHike.fitSeq++;
  }

  /// Initial camera: the live fix or last known location if already known,
  /// otherwise the previous fallback (middle of the USA, zoomed out).
  CameraOptions _initialCameraOptions() {
    final c = _startupCamera.initialCenter;
    if (c == null) {
      return CameraOptions(
        center: Point(coordinates: Position(-98.5795, 39.8283)),
        zoom: 4.0,
      );
    }
    return CameraOptions(
      center: Point(coordinates: Position(c.lon, c.lat)),
      zoom: _startupCamera.initialZoom ?? _startupZoom(),
    );
  }

  /// Another feature is centring the map on a specific target.
  void _noteStartupExplicitTarget() => _startupCamera.markExplicitTarget();

  /// Debounced save of the current map viewport after the camera settles.
  void _scheduleViewportSave() {
    _viewportSaveTimer?.cancel();
    _viewportSaveTimer = Timer(
      const Duration(milliseconds: 800),
      _saveViewportNow,
    );
  }

  /// Saves where the map is looking (centre + zoom) so the next launch opens
  /// there. Never saves the untouched middle-of-USA fallback.
  Future<void> _saveViewportNow() async {
    final map = _mapboxMap;
    if (map == null) return;
    try {
      final cam = await map.getCameraState();
      final c = cam.center.coordinates;
      final vp = MapViewport(
        LatLonPoint(c.lat.toDouble(), c.lng.toDouble()),
        cam.zoom,
      );
      _lastSeenViewport = vp;
      if (_startupCamera.shouldSaveViewport(vp)) {
        await _lastLocationStore.saveViewport(vp);
      }
    } catch (e) {
      debugPrint('[MapScreen] viewport save failed: $e');
    }
  }

  Future<void> _flyToUser() async {
    final lat = _effectiveLat;
    final lon = _effectiveLon;
    if (_mapboxMap == null || lat == null || lon == null) return;
    final ps = context.read<ProfileCubit>().state;
    final isShotgun = ps is ProfileLoaded && ps.profile is ShotgunSetup;
    await _mapboxMap!.flyTo(
      CameraOptions(
        center: Point(coordinates: Position(lon, lat)),
        zoom: isShotgun ? 17.0 : 15.0,
        bearing: _compassEnabled && _heading != null ? _heading! : null,
      ),
      MapAnimationOptions(duration: 1500),
    );
  }

  /// Adjust zoom when the active profile changes (shotgun needs closer view).
  Future<void> _adjustZoomForProfile(WeaponProfile profile) async {
    if (_mapboxMap == null || !_locationReady) return;
    final cam = await _mapboxMap!.getCameraState();
    if (profile.weaponType == WeaponType.shotgun && cam.zoom < 16) {
      await _mapboxMap!.flyTo(
        CameraOptions(zoom: 17.0),
        MapAnimationOptions(duration: 600),
      );
    } else if (profile.weaponType == WeaponType.rifle && cam.zoom >= 16.5) {
      await _mapboxMap!.flyTo(
        CameraOptions(zoom: 15.0),
        MapAnimationOptions(duration: 600),
      );
    }
  }

  void _handleMyLocationTap() {
    if (_locationOverride) {
      if (_overridePin != null) {
        _annotationManager?.delete(_overridePin!);
        _overridePin = null;
      }
      setState(() {
        _locationOverride = false;
        _overrideLat = null;
        _overrideLon = null;
      });
      AppNotification.success(
        context,
        'GPS location restored',
        duration: const Duration(seconds: 2),
      );
      _flyToUser();
    } else {
      _flyToUser();
    }
    _startupCamera.markShowingRealPlace();
    _scheduleViewportSave();
  }

  void _handleMyLocationLongPress() {
    _cancelPoiMove();
    setState(() => _locationPickMode = true);
    AppNotification.info(
      context,
      'Tap a location on the map to set your position',
      duration: const Duration(seconds: 3),
    );
  }

  void _handleLocationOverridePick(double lat, double lon) async {
    // Remove previous override pin if any
    if (_overridePin != null) {
      _annotationManager?.delete(_overridePin!);
      _overridePin = null;
    }
    setState(() {
      _locationPickMode = false;
      _locationOverride = true;
      _overrideLat = lat;
      _overrideLon = lon;
    });
    // Drop a pin at the override location
    _overridePin = await _annotationManager?.create(
      PointAnnotationOptions(
        geometry: Point(coordinates: Position(lon, lat)),
        iconImage: 'override-location',
        iconSize: 0.8,
        iconAnchor: IconAnchor.CENTER,
      ),
    );
    _flyToUser();
  }

  void _updateMapBearing() {
    if (!_compassEnabled || _heading == null || _mapboxMap == null) return;
    _mapboxMap!.setCamera(CameraOptions(bearing: _heading!));
    if (_windEnabled) _syncCamera();
  }

  /// Bottom ornament strip + scale-bar units in one update. The units are sent
  /// together with the position because the iOS plugin resets the scale bar to
  /// top-left whenever a settings update carries no position.
  Future<void> _applyMapOrnaments(MapboxMap map, Units units) async {
    final pad = _mapAreaPadding(context);
    final android = Platform.isAndroid;
    try {
      await map.logo.updateSettings(mapLogoSettings(pad, android: android));
      await map.attribution.updateSettings(
        mapAttributionSettings(pad, android: android),
      );
      await map.scaleBar.updateSettings(
        mapScaleBarSettings(pad, android: android, isMetric: units.isMetric),
      );
    } catch (_) {
      // Cosmetic; the map may already be disposed.
    }
  }

  void _onMapCreated(MapboxMap map) async {
    _mapboxMap = map;
    if (_thermalsEnabled) _scheduleThermalRebuild();
    // Map HUD ornaments (see map_hud_layout.dart): bottom strip with the
    // Mapbox wordmark (left) and a subtle (i) beside it; native scale bar
    // off (the app draws a zoom-only one top-left); compass
    // always visible top-right so the top-right HUD column (topRightHudTop)
    // sits cleanly below it. Android draws edge-to-edge, so the safe-area
    // insets are added there.
    final pad = MediaQuery.of(context).padding;
    _applyMapOrnaments(map, context.read<UnitsCubit>().state);
    map.compass.updateSettings(
      mapCompassSettings(pad, android: Platform.isAndroid),
    );
    // Quiet land-data prefetch once the map and location have settled.
    Future.delayed(const Duration(seconds: 6), _landPrefetch);

    // Enable user location puck with bearing indicator
    await map.location.updateSettings(
      LocationComponentSettings(
        enabled: true,
        pulsingEnabled: true,
        puckBearingEnabled: true,
        puckBearing: PuckBearing.HEADING,
      ),
    );

    // Set up annotation managers for target pins and line
    _annotationManager = await map.annotations.createPointAnnotationManager();
    _lineManager = await map.annotations.createPolylineAnnotationManager();
    _labelManager = await map.annotations.createPointAnnotationManager();
    _poiManager = await map.annotations.createPointAnnotationManager();
    _poiManager?.tapEvents(
      onTap: (annotation) {
        // While a pin is being moved, taps place it instead of opening pins.
        if (!mounted || _poiMove.active) return;
        // The good-wind ring is modal: ignore pin taps underneath it.
        if (_spotWindPickActive) return;
        // Mapbox consumes annotation taps when Dart listens to them, so
        // while a route is being edited hand the tap to the route editor.
        if (_routeEditController.active) {
          unawaited(_forwardAnnotationTapToRouteEdit());
          return;
        }
        final poi = _poiAnnotations[annotation.id];
        if (poi == null) return;
        if (_spotParkingPickStand != null) {
          unawaited(_handleSpotParkingPoiTap(poi));
          return;
        }
        if (_spotCardAssets.flow == _SpotCardFlow.newPoi) {
          unawaited(_spotCardNewPoiPoiTap(poi));
          return;
        }
        if (_spotCardAssets.flow == _SpotCardFlow.shotTarget) {
          unawaited(_spotCardShotTargetTap(poi.latitude, poi.longitude));
          return;
        }
        // While dropping a camping trip waypoint, a pin tap drops beside it.
        if (_campingTrip.pickTripId != null) {
          unawaited(_handleCampingWaypointPick(poi.latitude, poi.longitude));
          return;
        }
        // While placing an identification, tapping a pin picks its spot.
        if (_aiPlacement.active) {
          _setAiPlacementSpot(poi.latitude, poi.longitude);
          return;
        }
        _showPoiDetail(poi, annotation.id);
      },
    );
    _attachPoiMoveDrag();
    _lineManager?.tapEvents(
      onTap: (annotation) {
        if (!mounted) return;
        if (_routeEditController.active) {
          unawaited(_forwardAnnotationTapToRouteEdit());
          return;
        }
        _lineTapped = true;
        final solution = _lineSolutions[annotation.id];
        if (solution != null) {
          context.read<SolutionCubit>().show(
            solution,
            lineId: annotation.id,
            customOrigin: _customOriginLines.contains(annotation.id),
          );
          return;
        }
        final pattern = _linePatterns[annotation.id];
        final ep = _lineEndpoints[annotation.id];
        if (pattern != null && ep != null) {
          context.read<ShotgunPatternCubit>().show(
            pattern.result,
            setup: pattern.setup,
            shooterLat: ep.sLat,
            shooterLon: ep.sLon,
            targetLat: ep.tLat,
            targetLon: ep.tLon,
            lineId: annotation.id,
            customOrigin: _customOriginLines.contains(annotation.id),
          );
        }
      },
    );
    _labelManager?.tapEvents(
      onTap: (annotation) {
        if (!mounted) return;
        if (_routeEditController.active) {
          unawaited(_forwardAnnotationTapToRouteEdit());
          return;
        }
        final lineId = _labelToLine[annotation.id];
        if (lineId == null) return;
        _lineTapped = true;
        final solution = _lineSolutions[lineId];
        if (solution != null) {
          context.read<SolutionCubit>().show(
            solution,
            lineId: lineId,
            customOrigin: _customOriginLines.contains(lineId),
          );
          return;
        }
        final pattern = _linePatterns[lineId];
        final ep = _lineEndpoints[lineId];
        if (pattern != null && ep != null) {
          context.read<ShotgunPatternCubit>().show(
            pattern.result,
            setup: pattern.setup,
            shooterLat: ep.sLat,
            shooterLon: ep.sLon,
            targetLat: ep.tLat,
            targetLon: ep.tLon,
            lineId: lineId,
            customOrigin: _customOriginLines.contains(lineId),
          );
        }
      },
    );

    // Centre on the user (or last known location) if it is already known;
    // otherwise the next fix / style load applies it.
    _startupCamera.markMapReady();
    await _applyStartupCamera();

    // Register custom POI pin images
    await _registerPoiIcons();

    // Register custom override-location pin
    await _registerOverrideLocationIcon();

    // Register the custom shooter-origin pin and draw it if one is set
    await _registerShooterOriginIcon();
    _syncShooterPin();

    // Load saved POIs
    await _loadSavedPois();

    // Show any waypoint share link that opened the app.
    _flushSharedWaypointLinks();

    // Load saved lines for the active profile
    if (!mounted) return;
    final ps = context.read<ProfileCubit>().state;
    if (ps is ProfileLoaded) {
      await _loadSavedLines(profileId: ps.profile.id);
    }

    // Draw the active GPX route, if any.
    if (mounted) _syncGpxRoute(context.read<GpxRouteCubit>().state);

    // Draw active in-app waypoint directions, if any.
    if (mounted && _waypointDirections.state.active) {
      _syncWaypointDirections(_waypointDirections.state);
    }

    // Draw the saved hike shown on the map, if any.
    if (mounted && _shownHikeCubit.track != null) {
      _syncShownHike(_shownHikeCubit.track);
    }
  }

  Future<void> _registerOverrideLocationIcon() async {
    const double s = 96;
    const int size = 96;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, const Rect.fromLTWH(0, 0, s, s));
    const double cx = s / 2;
    const double cy = s / 2;
    const double radius = 40;

    // Outer circle fill
    canvas.drawCircle(
      const Offset(cx, cy),
      radius,
      Paint()..color = Colors.orangeAccent,
    );

    // Outer circle stroke
    canvas.drawCircle(
      const Offset(cx, cy),
      radius,
      Paint()
        ..color = Colors.black54
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3,
    );

    // Crosshair icon inside circle
    const icon = Icons.my_location;
    final tp = TextPainter(
      text: TextSpan(
        text: String.fromCharCode(icon.codePoint),
        style: TextStyle(
          fontSize: 40,
          fontFamily: icon.fontFamily,
          package: icon.fontPackage,
          color: Colors.white,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(cx - tp.width / 2, cy - tp.height / 2));

    final picture = recorder.endRecording();
    final img = await picture.toImage(size, size);
    final byteData = await img.toByteData(format: ui.ImageByteFormat.png);

    await _mapboxMap!.style.addStyleImage(
      'override-location',
      2.0,
      MbxImage(width: size, height: size, data: byteData!.buffer.asUint8List()),
      false,
      [],
      [],
      null,
    );
  }

  void _onMapLongTap(MapContentGestureContext gesture) async {
    final point = gesture.point;
    final lat = point.coordinates.lat.toDouble();
    final lon = point.coordinates.lng.toDouble();

    // Editing a saved route: ignore long-presses so pins/shots do not trigger.
    if (_routeEditController.active) return;

    // Plan Route: long-press selects an existing vertex to drag/move/delete.
    if (_hikerTools.measure.isPlanning) {
      _handleRouteBuilderLongPress(lat, lon);
      return;
    }

    if (_spotWindPickActive) return;

    if (_spotParkingPickStand != null) {
      unawaited(_handleSpotParkingMapTap(lat, lon));
      return;
    }
    if (_spotCardAssets.flow == _SpotCardFlow.newPoi) {
      unawaited(_spotCardNewPoiMapTap(lat, lon));
      return;
    }
    if (_spotCardAssets.flow == _SpotCardFlow.shotTarget) {
      unawaited(_spotCardShotTargetTap(lat, lon));
      return;
    }

    // Moving a waypoint: a long-press places it like a tap.
    if (_poiMove.active) {
      _placePoiMove(lat, lon);
      return;
    }

    // Placing an AI identification: a long-press counts as a tap.
    if (_aiPlacement.active) {
      _setAiPlacementSpot(lat, lon);
      return;
    }

    // Picking a shooter / target point: a long-press counts as a tap.
    if (_originCubit.state.isPicking) {
      _handleShotPick(lat, lon);
      return;
    }

    // Picking a My Camp spot: the crosshair marks the centre; ignore.
    if (_myCampPick.active) return;

    // Campsites layer on: offer the usual long-press action plus
    // "Save as My Camp" at the pressed point.
    if (_campingOverlayEnabled) {
      _showCampingLongPressActions(lat, lon);
      return;
    }

    // Land or Property Lines on: offer Parcel & Land Info alongside the
    // usual long-press action.
    if ((_parcelOverlayEnabled || _landOverlayEnabled) &&
        (LiveLandIdentifyService.supportsRegion(
              LiveLandLayers.regionForPoint(lat, lon),
            ) ||
            (_landOverlayEnabled && _nlCrownTitlesShown))) {
      await _showLandLongPressActions(lat, lon);
      return;
    }

    // Ballistics hidden (Hiking & Camping): long-press drops a waypoint.
    if (!_activityProfile.showBallistics) {
      _showPoiTypePicker(lat, lon);
      return;
    }

    // Long-press a target: ballistics from the shooter origin (the user's
    // current location unless a custom shooter point is set).
    await _runShot(lat, lon);
  }

  Future<void> _showLandLongPressActions(double lat, double lon) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.grey[900],
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Map Location',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 10),
              ListTile(
                key: const Key('longpress-parcel-info'),
                leading: const Icon(Icons.grid_on, color: Colors.amberAccent),
                title: const Text('Parcel & Land Info', style: TextStyle(color: Colors.white)),
                subtitle: const Text(
                  'Check Crown vs private status, PID & acreage',
                  style: TextStyle(color: Colors.white60, fontSize: 12),
                ),
                onTap: () => Navigator.of(ctx).pop('parcel'),
              ),
              ListTile(
                leading: Icon(
                  _activityProfile.showBallistics ? Icons.gps_fixed : Icons.add_location_alt_outlined,
                  color: Colors.orangeAccent,
                ),
                title: Text(
                  _activityProfile.showBallistics ? 'Ballistics Shot Here' : 'Drop Waypoint Here',
                  style: const TextStyle(color: Colors.white),
                ),
                onTap: () => Navigator.of(ctx).pop('default'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'parcel') {
      if (_landOverlayEnabled &&
          _nlCrownTitlesShown &&
          !LiveLandIdentifyService.supportsRegion(
            LiveLandLayers.regionForPoint(lat, lon),
          )) {
        await _inspectNlCrownTitleAt(lat, lon);
        return;
      }
      await _inspectLiveParcelAt(lat, lon);
    } else if (_activityProfile.showBallistics) {
      await _runShot(lat, lon);
    } else {
      _showPoiTypePicker(lat, lon);
    }
  }

  void _onMapTap(MapContentGestureContext gesture) {
    final point = gesture.point;
    final lat = point.coordinates.lat.toDouble();
    final lon = point.coordinates.lng.toDouble();

    // Placing an AI identification: every tap moves its preview pin.
    if (_aiPlacement.active) {
      _lineTapped = false;
      _setAiPlacementSpot(lat, lon);
      return;
    }

    // Editing a saved route: taps pick a segment or place the new point.
    if (_routeEditController.active) {
      _lineTapped = false;
      unawaited(_handleRouteEditTap(gesture));
      return;
    }

    // Skip POI picker if a line annotation was just tapped
    if (_lineTapped) {
      _lineTapped = false;
      return;
    }

    if (_spotWindPickActive) return;

    if (_spotParkingPickStand != null) {
      _lineTapped = false;
      unawaited(_handleSpotParkingMapTap(lat, lon));
      return;
    }
    if (_spotCardAssets.flow == _SpotCardFlow.newPoi) {
      _lineTapped = false;
      unawaited(_spotCardNewPoiMapTap(lat, lon));
      return;
    }
    if (_spotCardAssets.flow == _SpotCardFlow.shotTarget) {
      _lineTapped = false;
      unawaited(_spotCardShotTargetTap(lat, lon));
      return;
    }

    // Moving a waypoint: the tap is its new position
    if (_poiMove.active) {
      _placePoiMove(lat, lon);
      return;
    }

    // Intercept tap for picking the shooter / target of a shot
    if (_originCubit.state.isPicking) {
      _handleShotPick(lat, lon);
      return;
    }

    // Picking a My Camp spot uses the centre crosshair; ignore taps.
    if (_myCampPick.active) return;

    // Intercept tap for manual location override picking
    if (_locationPickMode) {
      _handleLocationOverridePick(lat, lon);
      return;
    }

    // Intercept tap for weather location picking ("Pick on map")
    if (_weatherPickLocation) {
      _handleWeatherLocationPick(lat, lon);
      return;
    }

    // Intercept tap for wind location picking
    if (_windPickLocation) {
      _handleWindLocationPick(lat, lon);
      return;
    }

    // Dropping a waypoint for a camping trip.
    if (_campingTrip.pickTripId != null) {
      unawaited(_handleCampingWaypointPick(lat, lon));
      return;
    }

    // Placing a waypoint for a trip (Trip Detail → Add waypoint on map)
    if (_tripLayer.pickWaypoint) {
      _handleTripWaypointPick(lat, lon);
      return;
    }

    // Plan Route: add / select / move route vertices
    if (_hikerTools.measure.isPlanning) {
      _handleRouteBuilderTap(lat, lon);
      return;
    }

    // Measuring: taps add route points instead of dropping waypoints
    if (_hikerTools.measure.active) {
      _hikerTools.measure.addPoint(lat, lon);
      return;
    }

    // A tap on the active stand's walk-in route opens its elevation & stats sheet.
    if (_activeHuntingSpot != null &&
        _activeHuntingSpotWalkIn != null &&
        _activeHuntingSpot!.visibility.showWalkInRoute) {
      unawaited(() async {
        if (await _handleSpotWalkInRouteTap(gesture)) return;
        if (!mounted) return;
        final gpxState = context.read<GpxRouteCubit>().state;
        if (gpxState.activeRoute != null && gpxState.visible && _gpx.ready) {
          if (await _handleRouteEditTap(gesture)) return;
        }
        if (mounted) _onMapTapAwayFromRoute(gesture, lat, lon);
      }());
      return;
    }

    // A tap on the shown route's line offers to split that segment.
    final gpxState = context.read<GpxRouteCubit>().state;
    if (gpxState.activeRoute != null && gpxState.visible && _gpx.ready) {
      unawaited(() async {
        if (await _handleRouteEditTap(gesture)) return;
        if (mounted) _onMapTapAwayFromRoute(gesture, lat, lon);
      }());
      return;
    }

    _onMapTapAwayFromRoute(gesture, lat, lon);
  }

  /// The rest of a map tap when it did not land on the shown route.
  void _onMapTapAwayFromRoute(
    MapContentGestureContext gesture,
    double lat,
    double lon,
  ) {
    if (_campingOverlayEnabled ||
        (_trailOverlayEnabled && _trailPackIds.isNotEmpty) ||
        (_parcelOverlayEnabled &&
            (_parcelPackIds.isNotEmpty || _liveParcelSourceIds.isNotEmpty)) ||
        (_huntingUnitOverlayEnabled && _huntingUnitPackIds.isNotEmpty) ||
        (_landOverlayEnabled && _nlCrownTitlesShown)) {
      unawaited(() async {
        if (_campingOverlayEnabled) {
          if (await _tryInspectCampsite(gesture, lat, lon)) return;
        }
        if (_trailOverlayEnabled && _trailPackIds.isNotEmpty) {
          if (await _tryInspectTrail(gesture, lat, lon)) return;
        }
        if (_parcelOverlayEnabled &&
            (_parcelPackIds.isNotEmpty || _liveParcelSourceIds.isNotEmpty)) {
          if (await _tryInspectParcel(gesture, lat, lon)) return;
        }
        if (_huntingUnitOverlayEnabled && _huntingUnitPackIds.isNotEmpty) {
          if (await _tryInspectHuntingUnit(gesture, lat, lon)) return;
        }
        if (_landOverlayEnabled && _nlCrownTitlesShown) {
          if (await _tryInspectNlCrownTitle(gesture, lat, lon)) return;
        }
        if (mounted) _showPoiTypePicker(lat, lon);
      }());
      return;
    }

    _showPoiTypePicker(lat, lon);
  }

  void _deleteEntry(String lineId) {
    _untrack3dShotLine(lineId);
    final group = _annotationGroups.remove(lineId);
    if (group != null) {
      _lineManager?.delete(group.line);
      if (group.pin != null) _annotationManager?.delete(group.pin!);
      _labelToLine.remove(group.label.id);
      _labelManager?.delete(group.label);
    }
    _lineSolutions.remove(lineId);
    _lineCalcInputs.remove(lineId);
    _linePatterns.remove(lineId);
    _lineEndpoints.remove(lineId);
    _customOriginLines.remove(lineId);
    _lineService.delete(lineId);
    context.read<SolutionCubit>().clear();
    context.read<ShotgunPatternCubit>().clear();
  }

  void _clearAllLines() {
    _untrackAll3dShotLines();
    for (final group in _annotationGroups.values) {
      _lineManager?.delete(group.line);
      if (group.pin != null) _annotationManager?.delete(group.pin!);
      _labelToLine.remove(group.label.id);
      _labelManager?.delete(group.label);
    }
    _annotationGroups.clear();
    _labelToLine.clear();
    _lineSolutions.clear();
    _lineCalcInputs.clear();
    _linePatterns.clear();
    _lineEndpoints.clear();
    _customOriginLines.clear();
    context.read<SolutionCubit>().clear();
    context.read<ShotgunPatternCubit>().clear();
  }

  /// Startup, profile changes and activity changes can all ask to restore
  /// saved shots. Run those one at a time and never draw a shot that is
  /// already on the map.
  Future<void> _loadSavedLines({required String profileId}) =>
      _shotLineRestoreQueue.run(() => _restoreSavedLines(profileId: profileId));

  Future<void> _restoreSavedLines({required String profileId}) async {
    if (!mounted || !_activityProfile.showBallistics) return;
    final gen = _shotLinesClearGen;
    final allLines = await _lineService.loadAll();
    final lines = allLines.where((l) => l.profileId == profileId).toList();
    // Load all profiles so we can look up shotgun setups by ID
    final allProfiles = await ProfileService().loadProfiles();
    final setupById = <String, ShotgunSetup>{};
    for (final p in allProfiles) {
      if (p is ShotgunSetup) setupById[p.id] = p;
    }
    for (final saved in lines) {
      // Shots saved before the max-range limit existed: don't redraw ones
      // beyond the weapon's limit (their stored solution can be bogus).
      // They stay in storage untouched.
      final savedType = saved.type == SavedLineType.shotgun
          ? WeaponType.shotgun
          : WeaponType.rifle;
      final savedRangeYds = haversineYards(
        saved.shooterLat,
        saved.shooterLon,
        saved.targetLat,
        saved.targetLon,
      );
      if (exceedsMaxRange(savedRangeYds, savedType)) continue;
      if (!mounted || gen != _shotLinesClearGen) return;
      if (_shotLines3d.containsKey(saved.id) ||
          _annotationGroups.containsKey(saved.id)) {
        continue;
      }

      // Draw pin at target
      final pin = await _annotationManager?.create(
        PointAnnotationOptions(
          geometry: Point(
            coordinates: Position(saved.targetLon, saved.targetLat),
          ),
          iconSize: 1.5,
          iconImage: 'marker-15',
        ),
      );

      // Draw line from shooter to target
      final isShotgun = saved.type == SavedLineType.shotgun;
      final line = await _lineManager?.create(
        PolylineAnnotationOptions(
          geometry: LineString(
            coordinates: [
              Position(saved.shooterLon, saved.shooterLat),
              Position(saved.targetLon, saved.targetLat),
            ],
          ),
          lineColor: isShotgun
              ? Colors.orangeAccent.toARGB32()
              : Colors.red.toARGB32(),
          lineWidth: isShotgun ? 4.0 : 6.0,
        ),
      );
      if (!mounted || gen != _shotLinesClearGen) {
        if (line != null) await _lineManager?.delete(line);
        if (pin != null) await _annotationManager?.delete(pin);
        return;
      }
      _track3dShotLine(
        line,
        sLat: saved.shooterLat,
        sLon: saved.shooterLon,
        tLat: saved.targetLat,
        tLon: saved.targetLon,
        color: isShotgun
            ? _MapScreenShotLine3d._shotLine3dOrange
            : _MapScreenShotLine3d._shotLine3dRed,
        width: isShotgun ? 4.0 : 6.0,
      );
      if (line == null) continue;

      // Build label text
      final String label;
      if (isShotgun && saved.pattern != null) {
        final r = saved.pattern!;
        label =
            '${r.distanceYards.round()} yd / ${r.spreadDiameterInches.toStringAsFixed(0)}" spread';
      } else if (saved.solution != null) {
        final s = saved.solution!;
        label =
            '${s.rangeYards.round()} / ${s.dropMoa.abs().toStringAsFixed(1)} / ${s.windDriftMoa.abs().toStringAsFixed(1)}';
      } else {
        continue;
      }

      final midLat = (saved.shooterLat + saved.targetLat) / 2;
      final midLon = (saved.shooterLon + saved.targetLon) / 2;
      final labelAnnotation = await _labelManager?.create(
        PointAnnotationOptions(
          geometry: Point(coordinates: Position(midLon, midLat)),
          textField: label,
          textSize: 13,
          textColor: Colors.white.toARGB32(),
          textHaloColor: Colors.black.toARGB32(),
          textHaloWidth: 1.5,
          textAnchor: TextAnchor.CENTER,
          iconSize: 0,
        ),
      );
      if (labelAnnotation == null) continue;
      if (!mounted || gen != _shotLinesClearGen) {
        _shotLines3d.remove(line.id);
        await _lineManager?.delete(line);
        if (pin != null) await _annotationManager?.delete(pin);
        await _labelManager?.delete(labelAnnotation);
        if (mounted) unawaited(_syncShotLines3d());
        return;
      }

      _annotationGroups[line.id] = _AnnotationGroup(
        line: line,
        pin: pin,
        label: labelAnnotation,
      );
      _labelToLine[labelAnnotation.id] = line.id;
      _lineEndpoints[line.id] = (
        sLat: saved.shooterLat,
        sLon: saved.shooterLon,
        tLat: saved.targetLat,
        tLon: saved.targetLon,
      );
      if (saved.customOrigin) _customOriginLines.add(line.id);

      if (saved.solution != null) {
        _lineSolutions[line.id] = saved.solution!;
      }
      if (saved.pattern != null) {
        final setup = setupById[saved.profileId];
        if (setup != null) {
          _linePatterns[line.id] = (result: saved.pattern!, setup: setup);
        }
      }

      // Remap the Hive-persisted ID → the new Mapbox annotation ID
      if (saved.id != line.id) {
        await _lineService.delete(saved.id);
        await _lineService.save(
          SavedLine(
            id: line.id,
            type: saved.type,
            profileId: saved.profileId,
            shooterLat: saved.shooterLat,
            shooterLon: saved.shooterLon,
            targetLat: saved.targetLat,
            targetLon: saved.targetLon,
            solution: saved.solution,
            pattern: saved.pattern,
            createdAt: saved.createdAt,
            customOrigin: saved.customOrigin,
          ),
        );
      }
    }
  }

  void _openBallisticCalculator({
    BallisticCalcInput? initialInput,
    String? initialRifleId,
  }) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => MultiBlocProvider(
          providers: [
            BlocProvider.value(value: context.read<ProfileCubit>()),
            BlocProvider.value(value: context.read<UnitsCubit>()),
            BlocProvider.value(value: context.read<SubscriptionCubit>()),
            BlocProvider.value(value: context.read<ShotgunPatternCubit>()),
          ],
          child: BallisticCalculatorScreen(
            initialLat: _effectiveLat,
            initialLon: _effectiveLon,
            initialInput: initialInput,
            initialRifleId: initialRifleId,
            onPickOnMap: _beginCalculatorTwoPointPick,
          ),
        ),
      ),
    );
  }

  /// Left-sidebar standalone Ballistic Calculator button (free for all users).
  Widget _ballisticCalculatorButton() {
    return SizedBox(
      width: 44,
      height: 44,
      child: FloatingActionButton(
        key: const Key('left-tool-ballistic-calculator'),
        heroTag: 'ballistic_calculator',
        mini: true,
        tooltip: 'Ballistic Calculator',
        backgroundColor: Colors.black87,
        onPressed: _openBallisticCalculator,
        child: const Icon(
          Icons.calculate_outlined,
          color: Colors.white,
          size: 20,
        ),
      ),
    );
  }

  void _openProfileScreen() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) {
          return MultiBlocProvider(
            providers: [
              BlocProvider.value(value: context.read<ProfileCubit>()),
              BlocProvider.value(value: context.read<SubscriptionCubit>()),
              BlocProvider.value(value: context.read<ShotgunPatternCubit>()),
            ],
            child: const ProfileListScreen(),
          );
        },
      ),
    );
    if (!mounted || _mapboxMap == null) return;
    final ps = context.read<ProfileCubit>().state;
    if (ps is ProfileLoaded && ps.profile is ShotgunSetup) {
      final cam = await _mapboxMap!.getCameraState();
      if (cam.zoom < 16) {
        await _mapboxMap!.flyTo(
          CameraOptions(zoom: 17.0),
          MapAnimationOptions(duration: 600),
        );
      }
    }
  }

  void _syncCamera() async {
    if (_mapboxMap == null) return;
    final cam = await _mapboxMap!.getCameraState();
    if (!mounted) return;
    setState(() {
      _mapBearing = cam.bearing;
      _mapZoom = cam.zoom;
      if (_savedPlayback != null) {
        _savedCamCenter = (
          cam.center.coordinates.lat.toDouble(),
          cam.center.coordinates.lng.toDouble(),
        );
      }
    });
  }

  Widget _compassButton() {
    return SizedBox(
      width: 44,
      height: 44,
      child: FloatingActionButton(
        heroTag: 'compass',
        mini: true,
        backgroundColor: _compassEnabled ? Colors.orangeAccent : Colors.black87,
        onPressed: () => _showCompassMenu(context),
        child: Icon(
          Icons.explore,
          color: _compassEnabled ? Colors.black : Colors.white,
          size: 20,
        ),
      ),
    );
  }

  Widget _myLocationButton() {
    return SizedBox(
      width: 44,
      height: 44,
      child: GestureDetector(
        onLongPress: _handleMyLocationLongPress,
        child: FloatingActionButton(
          heroTag: 'my_location',
          mini: true,
          backgroundColor: _locationOverride
              ? Colors.orangeAccent
              : Colors.black87,
          onPressed: _handleMyLocationTap,
          child: Icon(
            _locationOverride ? Icons.edit_location_alt : Icons.my_location,
            color: _locationOverride ? Colors.black : Colors.white,
            size: 20,
          ),
        ),
      ),
    );
  }

  Widget _mapButton(IconData icon, VoidCallback onPressed) {
    return SizedBox(
      width: 44,
      height: 44,
      child: FloatingActionButton(
        heroTag: icon.hashCode.toString(),
        mini: true,
        backgroundColor: Colors.black87,
        onPressed: onPressed,
        child: Icon(icon, color: Colors.white, size: 20),
      ),
    );
  }

  void _showUpgradeSheet(BuildContext context) {
    showUpgradeBottomSheet(context);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      // Keep the map and its HUD fixed when the keyboard opens for a sheet
      // shown over the map (e.g. trail search). The side button columns are
      // anchored to the bottom, so shrinking the body would push the left
      // column up over the Create Profile chip. Sheets pad themselves for
      // the keyboard; no text field lives directly on the map screen.
      resizeToAvoidBottomInset: false,
      body: Column(
        children: [
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                _mapAreaHeight = constraints.maxHeight.isFinite
                    ? constraints.maxHeight
                    : null;
                return MapMenuLayerStack(
              menuOpen: _openMapMenu != _MapMenu.none,
              children: [
                // Map. Built only once the last known location lookup has
                // finished so its initial camera opens there (the creation
                // camera can't be changed afterwards without a jump).
                if (!_initialCameraResolved)
                  const Positioned.fill(child: ColoredBox(color: Colors.black))
                else
                  Listener(
                    key: _mapBoxKey,
                    onPointerDown: (e) => _lastMapPointer = e.localPosition,
                    child: MapWidget(
                    key: const ValueKey('mapWidget'),
                    cameraOptions: _initialCameraOptions(),
                    styleUri: MapboxStyles.SATELLITE_STREETS,
                    onMapCreated: _onMapCreated,
                    onStyleLoadedListener: _onStyleLoaded,
                    onScrollListener: _onUserMovedMap,
                    onZoomListener: (g) {
                      // Pinch / double-tap / quick zoom: startup is over, so
                      // later camera zoom changes may show the scale bar.
                      _zoomScale.onUserZoomGesture();
                      _onUserMovedMap(g);
                    },
                    onTapListener: _onMapTap,
                    onLongTapListener: _onMapLongTap,
                    onCameraChangeListener: (e) {
                      _onScaleCameraChanged(e);
                      // Keep the vertex drag handle over its vertex.
                      if (_routeEditController.active) {
                        _scheduleRouteEditHandleSync();
                      }
                      // Keep the good-wind ring locked on the stand while
                      // the map pans, zooms or rotates.
                      if (_spotWindPickActive) {
                        unawaited(_syncSpotWindPickScreenCenter());
                      }
                      if (_windEnabled ||
                          _is3DEnabled ||
                          _savedPlayback != null) {
                        _syncCamera();
                      }
                      _onLandMapIdle(); // debounced; no-op when overlay is off
                      _onSetbackMapIdle();
                      _onParcelMapIdle();
                      _onHuntingUnitMapIdle();
                      _onTrailMapIdle();
                      _onCampingMapIdle();
                      _onMyCampPickCameraChanged(e);
                      _scheduleFocusWeather(); // debounced weather pill
                      _onRadarCameraChanged();
                      _onThermalsCameraChanged(e);
                      _onDrapedFlowCameraChanged(e);
                    },
                    onMapIdleListener: (_) {
                    if (_spotWindPickActive) {
                      unawaited(_syncSpotWindPickScreenCenter());
                    }
                      _zoomScale.onMapIdle();
                      if (_savedPlayback != null) _updateSavedCamCenter();
                      _scheduleViewportSave();
                      _onLandMapIdle();
                      _onSetbackMapIdle();
                      _onParcelMapIdle();
                      _onHuntingUnitMapIdle();
                      _onTrailMapIdle();
                      _onCampingMapIdle();
                      _onShotLine3dMapIdle();
                      // Re-thin the edit vertices for the new zoom.
                      if (_routeEditController.active) {
                        unawaited(_drawRouteEdit());
                      }
                      _scheduleFocusWeather();
                      _onThermalsMapIdle();
                      _syncDrapedFlowMode();
                    },
                  ),
                  ),

                // Route editing: drag handle over the selected vertex.
                _routeEditVertexHandle(),

                // Saved weather playback pill (name + 10 km area / return / exit)
                if (_savedPlayback != null)
                  _savedWeatherPlaybackPill(
                    // Below the top-left profile pill + zoom scale bar band
                    // and below the top-right weather / wind pills.
                    zoomScaleBarTop(MediaQuery.of(context).padding) +
                        _gpsHudBand +
                        84,
                  ),

                // Zoom-only scale bar (top left, under the compass):
                // shows while zooming and fades out 3 s after zooming stops.
                Positioned(
                  top:
                      zoomScaleBarTop(MediaQuery.of(context).padding) +
                      _gpsHudBand,
                  left: 12,
                  child: ZoomScaleBar(
                    visibility: _zoomScale,
                    zoom: _scaleZoom,
                    latitude: _scaleLat,
                    units: context.units,
                  ),
                ),

                // GPS readout panel, top left, immediately right of the
                // compass and level with it. The zoom scale bar and top
                // banners move below the panel (see _gpsHudBand).
                Positioned(
                  top: gpsHudTop(MediaQuery.of(context).padding),
                  left: gpsHudLeft(MediaQuery.of(context).padding),
                  child: GpsHudSizeReporter(
                    onHeight: (h) {
                      if (!mounted || (h - _gpsHudHeight).abs() < 0.5) return;
                      setState(() => _gpsHudHeight = h);
                    },
                    child: GpsHud(
                      maxHeight: _gpsHudMaxHeight(context),
                      width: gpsHudWidth(
                        MediaQuery.of(context).size,
                        MediaQuery.of(context).padding,
                        // Leave room for the Low Power Mode badge beside it.
                        reserveRight: LowPowerPrefs.instance.enabled
                            ? kLowPowerIndicatorBand
                            : 0,
                      ),
                    ),
                  ),
                ),

                // Low Power Mode badge, just right of the GPS panel.
                LowPowerMapIndicatorSlot(
                  onOpenSettings: _openSettings,
                ),

                // Tap outside an open Tools / Map Controls menu closes it.
                _mapMenuDismissBarrier(),

                // Tools (left side): one button at the bottom-left that
                // expands upward into the labelled tool buttons.
                Positioned(
                  left: 12,
                  // Same elevation as the right-hand menu, above the
                  // bottom ornament strip (Mapbox wordmark and (i)).
                  bottom: leftButtonsBottom(_mapAreaPadding(context)),
                  child: MapMenuForeground(child: _menuHeightLimit(context, _toolsMenu())),
                ),

                // Atlix Outdoors brand mark, lower right, opposite the
                // Mapbox wordmark and (i). Sits in the ornament strip below
                // the right-hand Map Controls button; ignores pointers.
                Positioned(
                  right: kMapBrandMarkRightMargin,
                  bottom: mapBrandMarkBottom(_mapAreaPadding(context)),
                  child: const MapBrandMark(),
                ),

                // Map controls (right side): one button at the bottom-right
                // that expands upward into the labelled control buttons.
                Positioned(
                  right: 12,
                  bottom: rightButtonsBottom(_mapAreaPadding(context)),
                  child: MapMenuForeground(child: _menuHeightLimit(context, _mapControlsMenu())),
                ),

                // Compass overlay
                if (_compassEnabled && _heading != null)
                  CompassOverlay(heading: _heading!),

                // Wind particle overlay (scoped to the saved 10 km area
                // while a saved snapshot is played back)
                if (_windEnabled && _windField != null && !_drapedFlowActive)
                  AnimatedOpacity(
                    opacity: _savedWindOpacity,
                    duration: const Duration(milliseconds: 250),
                    child: WindOverlay(
                      windField: _windField!,
                      mapBearingDeg: _mapBearing,
                      zoom: _mapZoom,
                    ),
                  ),

                // Animated / static terrain thermals overlay (Pro).
                // In 3D / pitched views, positions are projected through the
                // Mapbox 3D terrain mesh so streaks match 2D styling.
                if (_thermalsEnabled)
                  Positioned.fill(
                    child: ThermalOverlay(
                      mode: _thermalDisplayMode,
                      field: _thermalField,
                      cameraListenable: _thermalCamera,
                      projectionListenable: _thermalProjection,
                      requireProjection: _drapedFlowActive,
                      appResumed: _appResumed,
                    ),
                  ),

                // Bullet arc animation for active solution
                BlocBuilder<SolutionCubit, SolutionState>(
                  builder: (context, state) {
                    if (state is SolutionReady &&
                        state.lineId != null &&
                        _mapboxMap != null) {
                      final ep = _lineEndpoints[state.lineId];
                      if (ep != null) {
                        return BulletArcOverlay(
                          key: ValueKey(state.lineId),
                          mapboxMap: _mapboxMap!,
                          shooterLat: ep.sLat,
                          shooterLon: ep.sLon,
                          targetLat: ep.tLat,
                          targetLon: ep.tLon,
                          crosswindMph: state.solution.crosswindMph,
                          rangeYards: state.solution.rangeYards,
                        );
                      }
                    }
                    return const SizedBox.shrink();
                  },
                ),

                // Shotgun lethal range circle (visible with shotgun profile,
                // except while a camping trip is shown on the map)
                BlocBuilder<ProfileCubit, ProfileState>(
                  builder: (context, profileState) {
                    if (_activityProfile.showBallistics &&
                        _campingTrip.shown == null &&
                        profileState is ProfileLoaded &&
                        profileState.profile is ShotgunSetup &&
                        _effectiveLat != null &&
                        _mapboxMap != null) {
                      final sg = profileState.profile as ShotgunSetup;
                      // Use this profile's own calibrated pattern σ so the
                      // lethal circle reflects how the gun really patterns.
                      return CalibratedSigmaBuilder(
                        setup: sg,
                        builder: (context, cal) => LethalRangeOverlay(
                          mapboxMap: _mapboxMap!,
                          centerLat: _effectiveLat!,
                          centerLon: _effectiveLon!,
                          rangeYards: ShotgunBallistics.effectiveRangeYards(
                            sg,
                            null,
                            cal?.sigmaMultiplier ?? 1.0,
                          ),
                          gameLabel: sg.gameTarget.label,
                        ),
                      );
                    }
                    return const SizedBox.shrink();
                  },
                ),

                // Shotgun spread cone overlay + pellet spray
                BlocBuilder<ShotgunPatternCubit, ShotgunPatternState>(
                  builder: (context, state) {
                    if (state is PatternReady &&
                        state.shooterLat != null &&
                        _mapboxMap != null) {
                      return Stack(
                        children: [
                          // Spread cone (colour zones)
                          SpreadConeOverlay(
                            mapboxMap: _mapboxMap!,
                            shooterLat: state.shooterLat!,
                            shooterLon: state.shooterLon!,
                            targetLat: state.targetLat!,
                            targetLon: state.targetLon!,
                            result: state.result,
                          ),
                          // Animated pellet spray
                          PelletSprayOverlay(
                            key: ValueKey(
                              'spray_${state.result.distanceYards}',
                            ),
                            mapboxMap: _mapboxMap!,
                            shooterLat: state.shooterLat!,
                            shooterLon: state.shooterLon!,
                            targetLat: state.targetLat!,
                            targetLon: state.targetLon!,
                            pelletCount: state.setup.pelletCount,
                            spreadDiameterInches:
                                state.result.spreadDiameterInches,
                            distanceYards: state.result.distanceYards,
                          ),
                        ],
                      );
                    }
                    return const SizedBox.shrink();
                  },
                ),

                // Location override pick-mode banner
                if (_locationPickMode)
                  Positioned(
                    top: MediaQuery.of(context).padding.top + 82 + _gpsHudBand,
                    left: 0,
                    right: 0,
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.orangeAccent,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.edit_location_alt,
                              color: Colors.black87,
                              size: 16,
                            ),
                            const SizedBox(width: 6),
                            const Text(
                              'Tap to set your location',
                              style: TextStyle(
                                color: Colors.black87,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(width: 8),
                            GestureDetector(
                              onTap: () =>
                                  setState(() => _locationPickMode = false),
                              child: const Icon(
                                Icons.close,
                                color: Colors.black54,
                                size: 18,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),

                // Slope-angle legend chip while Slope Angle is active
                if (_slopeOverlayEnabled)
                  Positioned(
                    top: MediaQuery.of(context).padding.top + 82 + _gpsHudBand,
                    left: 12,
                    child: _slopeLegendChip(),
                  ),

                // Rain Radar playback bar while Rain Radar is active
                if (_radarOverlayEnabled)
                  Positioned(
                    bottom: _floatingCardBottom(context),
                    left: 12,
                    right: 12,
                    child: MapMenuCard(stackOrder: MapCardOrder.radar, child: Center(heightFactor: 1, child: _radarControlBar(context))),
                  ),

                // Animated Thermals control panel while Thermals is active
                if (_thermalsEnabled)
                  Positioned(
                    bottom: _floatingCardBottom(context) +
                        (_radarOverlayEnabled ? 74 : 0),
                    left: 12,
                    right: 12,
                    child: MapMenuCard(stackOrder: MapCardOrder.thermals, child: Center(heightFactor: 1, child: _thermalControlPanelWidget(context))),
                  ),
                // Historical Imagery (Esri Wayback) date slider bar
                if (_waybackOverlayEnabled)
                  Positioned(
                    bottom: _floatingCardBottom(context) + (_radarOverlayEnabled ? 74 : 0) + (_thermalsEnabled ? 150 : 0),
                    left: 12,
                    right: 12,
                    child: MapMenuCard(stackOrder: MapCardOrder.historicalImagery, child: Center(heightFactor: 1, child: _waybackControlBar(context))),
                  ),

                // Distance / elevation measuring read-out
                _measureOverlay(context),

                // Trip pick banner, "Show on map" badge, HUD + off-route
                // (hidden while moving a waypoint or placing an identification
                // so their cards have the space)
                if (!_poiMove.active && !_aiPlacement.active)
                  ..._tripOverlayWidgets(context),

                // Saved hike shown on the map: bottom card with Back, stats and ✕
                if (!_poiMove.active && !_aiPlacement.active)
                  ..._shownHikeOverlayWidgets(context),

                // Camping trip underway: opens the trip
                _activeCampingTripChip(context),

                // Camping trip on the map, or its drop-waypoint banner
                if (!_poiMove.active && !_aiPlacement.active)
                  ..._campingTripOverlayWidgets(context),

                // Active waypoint folder/tag filter pill
                _waypointFilterBanner(context),

                // "Move waypoint" card (drag the pin or tap the map)
                _poiMoveBanner(context),

                // Active Hunting Spot map card (opened from Stands page)
                _huntingSpotMapCardOverlay(context),
                // Active Stand Group map card (showing all stands in a group)
                _standGroupMapCardOverlay(context),

                // On-map good-wind selector and parking-spot pick banner
                _spotParkingPickBanner(context),
                _spotCardFlowBanner(context),
                _spotWindPickOverlay(context),

                // Route editing: step instructions, Undo / Cancel / Save
                _routeEditBanner(context),

                // Pick-a-spot banner for an AI identification waypoint
                ..._aiPlacementOverlay(context),

                // My Camp pick mode: centre crosshair + Use This Spot
                ..._myCampPickOverlay(context),

                // Wind / weather location-pick mode banner
                if (_windPickLocation || _weatherPickLocation)
                  Positioned(
                    top: MediaQuery.of(context).padding.top + 82 + _gpsHudBand,
                    left: 0,
                    right: 0,
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.orangeAccent,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.pin_drop,
                              color: Colors.black87,
                              size: 16,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              _weatherPickLocation
                                  ? 'Tap a location for weather'
                                  : 'Tap a location for wind',
                              style: const TextStyle(
                                color: Colors.black87,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(width: 8),
                            GestureDetector(
                              onTap: () => setState(() {
                                _windPickLocation = false;
                                _weatherPickLocation = false;
                              }),
                              child: const Icon(
                                Icons.close,
                                color: Colors.black54,
                                size: 18,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),

                // Back to Truck / Camp HUD (only while toggled on)
                _backToCampHud(),

                // Unified top-of-map HUD stack:
                // Row 1: reserves top-left space for the native Mapbox compass
                //        and aligns the weather pill top-right.
                // Below: full-width banners (guided directions, shooter/target
                //        pick) followed by any secondary right-side pills so
                //        nothing ever overlaps.
                BlocBuilder<HikeTrackCubit, HikeTrackState>(
                  builder: (context, hikeState) {
                    final hikeActive =
                        hikeState is HikeTrackRecording ||
                        hikeState is HikeTrackPaused;
                    // While a trip / follow-route session runs, its HUD
                    // owns the hike readout: the big card, or this pill
                    // once the card is minimized.
                    final tripSession = context
                        .select<TripSessionCubit, ActiveTripSession?>(
                          (c) => c.state.session,
                        );
                    return Positioned(
                      top: topRightHudTop(MediaQuery.of(context).padding),
                      left: 12,
                      right: 12,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // Row 1: top-left reserved for compass, top-right weather pill
                          ConstrainedBox(
                            constraints: const BoxConstraints(
                              minHeight: kMapCompassSize,
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const SizedBox(
                                  width: kMapCompassSize + kMapCompassMargin,
                                ),
                                Expanded(
                                  child: Align(
                                    alignment: Alignment.topRight,
                                    child: _showWeatherPill
                                        ? _weatherPill()
                                        : const SizedBox.shrink(),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          // Space the GPS panel (beside the compass) takes
                          // below the compass.
                          SizedBox(height: _gpsHudBand),
                          // Guided waypoint directions card (full width, below row 1)
                          _waypointDirectionsHudContent(),
                          // Shooter / target pick banner (centered, below row 1)
                          _shotPickBannerContent(),
                          // Secondary right-side badges (wind, trip, hike, manual loc, legend)
                          Align(
                            alignment: Alignment.topRight,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (_windEnabled) ...[
                                  const SizedBox(height: 6),
                            WindPill(
                              speedMph: _windSpeedMph,
                              bearingDeg: _windBearingDeg,
                              manual: _windManual,
                              onTap: _openLocationWeatherAtFocus,
                            ),
                            const SizedBox(height: 6),
                          ],
                          // Minimized trip HUD (tap → big card again)
                          const TripHudPillSlot(),
                          // Hike tracking badge (plain hike, no trip session)
                          if (hikeActive && tripSession == null) ...[
                            Builder(
                              builder: (context) {
                                final isRecording =
                                    hikeState is HikeTrackRecording;
                                final double dist;
                                final int secs;
                                final double kcal;
                                if (hikeState is HikeTrackRecording) {
                                  dist = hikeState.distanceMeters;
                                  secs = hikeState.activeDurationSeconds;
                                  kcal = hikeState.caloriesKcal;
                                } else {
                                  final p = hikeState as HikeTrackPaused;
                                  dist = p.distanceMeters;
                                  secs = p.activeDurationSeconds;
                                  kcal = p.caloriesKcal;
                                }
                                final h = secs ~/ 3600;
                                final m = (secs % 3600) ~/ 60;
                                final s = secs % 60;
                                final timeStr =
                                    '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
                                final distStr = context.units.distance(dist);
                                final calStr = '${kcal.round()} kcal';
                                return GestureDetector(
                                  // Badge only shows during an active hike;
                                  // it never had a Pro check, so keep that.
                                  onTap: () => _handleHikeButtonTap(
                                    context,
                                    hikeState,
                                    isPro: true,
                                  ),
                                  child: Container(
                                    key: const ValueKey('hike-tracking-card'),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 6,
                                    ),
                                    decoration: BoxDecoration(
                                      color: isRecording
                                          ? Colors.teal.withAlpha(220)
                                          : Colors.amber.withAlpha(220),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          isRecording
                                              ? Icons.fiber_manual_record
                                              : Icons.pause,
                                          color: isRecording
                                              ? Colors.redAccent
                                              : Colors.black87,
                                          size: 12,
                                        ),
                                        const SizedBox(width: 6),
                                        Flexible(
                                          child: Text(
                                            '$distStr  •  $timeStr  •  $calStr',
                                            overflow: TextOverflow.ellipsis,
                                            maxLines: 1,
                                            style: TextStyle(
                                              color: isRecording
                                                  ? Colors.white
                                                  : Colors.black87,
                                              fontSize: 12,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                            const SizedBox(height: 6),
                          ],
                          // Manual location badge
                          if (_locationOverride && !_locationPickMode)
                            GestureDetector(
                              onTap: _handleMyLocationTap,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.orangeAccent,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.edit_location_alt,
                                      color: Colors.black87,
                                      size: 14,
                                    ),
                                    SizedBox(width: 4),
                                    Text(
                                      'Manual location',
                                      style: TextStyle(
                                        color: Colors.black87,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                                // Setback zone legend
                                if (_setbackOverlayEnabled) ...[
                                  const SizedBox(height: 6),
                                  _setbackLegend(),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),

                // Active GPX route card (between the toolbars)
                _gpxRouteCard(),

                // Elevation exaggeration slider (3D mode only)
                // Hidden while either map menu is expanded so the
                // slider never covers the labelled entries.
                if (_is3DEnabled)
                  Positioned(
                    right: 12,
                    // 12 pt above the collapsed Map Controls button at the
                    // bottom-right (the right sidebar buttons were folded
                    // into that menu).
                    bottom: exaggerationSliderBottom(
                      _mapAreaPadding(context),
                      _sideButtonsHeight,
                    ),
                    child: MapMenuCard(isTerrainController: true, child: _exaggerationSlider()),
                  ),



                // Solution computing indicator
                BlocBuilder<SolutionCubit, SolutionState>(
                  builder: (context, state) {
                    if (state is SolutionComputing) {
                      return const Center(
                        child: Card(
                          color: Colors.black87,
                          child: Padding(
                            padding: EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                CircularProgressIndicator(
                                  color: Colors.orangeAccent,
                                ),
                                SizedBox(height: 12),
                                Text(
                                  'Computing solution...',
                                  style: TextStyle(color: Colors.white70),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    }
                    return const SizedBox.shrink();
                  },
                ),

                // Shot errors ("Target too far", "Target too close",
                // computation failures) show as the dark auto-dismissing
                // AppNotification toast instead of a static red card, and the
                // cubit is reset to idle so the toast never sticks and a
                // repeated out-of-range long press shows it again.
                BlocListener<SolutionCubit, SolutionState>(
                  listenWhen: (_, state) => state is SolutionError,
                  listener: (context, state) {
                    final message = (state as SolutionError).message;
                    if (isRangeLimitMessage(message)) {
                      AppNotification.warning(context, message);
                    } else {
                      AppNotification.error(context, message);
                    }
                    final cubit = context.read<SolutionCubit>();
                    // Reset after this emission has reached every listener
                    // (e.g. the shot-line listener that discards the line).
                    scheduleMicrotask(() {
                      if (!cubit.isClosed && cubit.state is SolutionError) {
                        cubit.clear();
                      }
                    });
                  },
                  child: const SizedBox.shrink(),
                ),
                BlocListener<ShotgunPatternCubit, ShotgunPatternState>(
                  listenWhen: (_, state) => state is PatternError,
                  listener: (context, state) {
                    final message = (state as PatternError).message;
                    if (isRangeLimitMessage(message)) {
                      AppNotification.warning(context, message);
                    } else {
                      AppNotification.error(context, message);
                    }
                    final cubit = context.read<ShotgunPatternCubit>();
                    scheduleMicrotask(() {
                      if (!cubit.isClosed && cubit.state is PatternError) {
                        cubit.clear();
                      }
                    });
                  },
                  child: const SizedBox.shrink(),
                ),

                // Solution card (bottom sheet)
                BlocBuilder<SolutionCubit, SolutionState>(
                  builder: (context, state) {
                    if (state is SolutionReady) {
                      if (state.lineId != null &&
                          state.calculatorInput != null) {
                        _lineCalcInputs[state.lineId!] = (
                          input: state.calculatorInput!,
                          profileId: state.profileId,
                        );
                      }
                      final calcInput =
                          state.calculatorInput ??
                          BallisticCalcInput.fromSolutionFallback(
                            state.solution,
                          );
                      return Positioned(
                        left: 12,
                        right: 12,
                        bottom: _floatingCardBottom(context),
                        child: MapMenuCard(stackOrder: MapCardOrder.detail, child: MapFloatingBottomCard(maxHeight: _floatingCardMaxHeight(context), child: _DismissibleSolutionCard(
                          solution: state.solution,
                          fromCustomOrigin: state.customOrigin,
                          elevationAvailable: state.elevationAvailable,
                          onDismiss: () =>
                              context.read<SolutionCubit>().clear(),
                          onDelete: state.lineId != null
                              ? () => _deleteEntry(state.lineId!)
                              : null,
                          onSetShooter: () => _beginPick(
                            ShotPickMode.shooter,
                            lineId: state.lineId,
                          ),
                          onMoveTarget: state.lineId != null
                              ? () => _beginPick(
                                  ShotPickMode.target,
                                  lineId: state.lineId,
                                )
                              : null,
                          onSwap: state.lineId != null
                              ? () => _swapShooterAndTarget(state.lineId)
                              : null,
                          onUseGps: () => _useGpsOrigin(lineId: state.lineId),
                          onSaveToSpot: () => unawaited(
                            _saveMapShotToSpot(
                              state.solution,
                              lineId: state.lineId,
                              profileId: state.profileId,
                            ),
                          ),
                          onOpenCalculator: () => _openBallisticCalculator(
                            initialInput: calcInput,
                            initialRifleId: state.profileId,
                          ),
                        ))),
                      );
                    }
                    return const SizedBox.shrink();
                  },
                ),

                // Shotgun pattern card (bottom sheet)
                BlocBuilder<ShotgunPatternCubit, ShotgunPatternState>(
                  builder: (context, state) {
                    if (state is PatternReady) {
                      return Positioned(
                        left: 12,
                        right: 12,
                        bottom: _floatingCardBottom(context),
                        child: MapMenuCard(stackOrder: MapCardOrder.detail, child: MapFloatingBottomCard(maxHeight: _floatingCardMaxHeight(context), child: _DismissiblePatternCard(
                          result: state.result,
                          setup: state.setup,
                          fromCustomOrigin: state.customOrigin,
                          onDismiss: () =>
                              context.read<ShotgunPatternCubit>().clear(),
                          onDelete: state.lineId != null
                              ? () => _deleteEntry(state.lineId!)
                              : null,
                          onSetShooter: () => _beginPick(
                            ShotPickMode.shooter,
                            lineId: state.lineId,
                          ),
                          onMoveTarget: state.lineId != null
                              ? () => _beginPick(
                                  ShotPickMode.target,
                                  lineId: state.lineId,
                                )
                              : null,
                          onSwap: state.lineId != null
                              ? () => _swapShooterAndTarget(state.lineId)
                              : null,
                          onUseGps: () => _useGpsOrigin(lineId: state.lineId),
                        ))),
                      );
                    }
                    return const SizedBox.shrink();
                  },
                ),
              ],
                );
              },
            ),
          ),
          // Banner ad
          if (_bannerVisible)
            SafeArea(
              top: false,
              child: widget.debugBannerSlot ??
                  SizedBox(
                    width: _bannerAd!.size.width.toDouble(),
                    height: _bannerAd!.size.height.toDouble(),
                    // Keyed by ad so a replacement ad gets a fresh AdWidget
                    // instead of reusing the previous ad's element.
                    child: AdWidget(key: ObjectKey(_bannerAd), ad: _bannerAd!),
                  ),
            ),
        ],
      ),
    );
  }
}

/// Wraps the solution card with swipe-to-dismiss and a close button.
class _DismissibleSolutionCard extends StatefulWidget {
  final ShotSolution solution;
  final VoidCallback onDismiss;
  final VoidCallback? onDelete;
  final bool fromCustomOrigin;
  final bool elevationAvailable;
  final VoidCallback? onSetShooter;
  final VoidCallback? onMoveTarget;
  final VoidCallback? onSwap;
  final VoidCallback? onUseGps;
  final VoidCallback? onOpenCalculator;
  final VoidCallback? onSaveToSpot;

  const _DismissibleSolutionCard({
    required this.solution,
    required this.onDismiss,
    this.onDelete,
    this.fromCustomOrigin = false,
    this.elevationAvailable = true,
    this.onSetShooter,
    this.onMoveTarget,
    this.onSwap,
    this.onUseGps,
    this.onOpenCalculator,
    this.onSaveToSpot,
  });

  @override
  State<_DismissibleSolutionCard> createState() =>
      _DismissibleSolutionCardState();
}

class _DismissibleSolutionCardState extends State<_DismissibleSolutionCard> {
  double _dragOffset = 0;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onVerticalDragUpdate: (details) {
        setState(() {
          _dragOffset = (_dragOffset + details.delta.dy).clamp(0.0, 400.0);
        });
      },
      onVerticalDragEnd: (details) {
        if (_dragOffset > 80 || details.primaryVelocity! > 300) {
          widget.onDismiss();
        } else {
          setState(() => _dragOffset = 0);
        }
      },
      child: Transform.translate(
        offset: Offset(0, _dragOffset),
        child: MapFloatingCardScroll(child: SolutionCard(
          solution: widget.solution,
          onDismiss: widget.onDismiss,
          onDelete: widget.onDelete,
          fromCustomOrigin: widget.fromCustomOrigin,
          elevationAvailable: widget.elevationAvailable,
          onSetShooter: widget.onSetShooter,
          onMoveTarget: widget.onMoveTarget,
          onSwap: widget.onSwap,
          onUseGps: widget.onUseGps,
          onOpenCalculator: widget.onOpenCalculator,
          onSaveToSpot: widget.onSaveToSpot,
        )),
      ),
    );
  }
}

class _AnnotationGroup {
  final PolylineAnnotation line;
  final PointAnnotation? pin;
  final PointAnnotation label;

  _AnnotationGroup({required this.line, this.pin, required this.label});
}

/// Wraps the pattern card with swipe-to-dismiss and an expand-to-full-view button.
class _DismissiblePatternCard extends StatefulWidget {
  final PatternResult result;
  final ShotgunSetup setup;
  final VoidCallback onDismiss;
  final VoidCallback? onDelete;
  final bool fromCustomOrigin;
  final VoidCallback? onSetShooter;
  final VoidCallback? onMoveTarget;
  final VoidCallback? onSwap;
  final VoidCallback? onUseGps;

  const _DismissiblePatternCard({
    required this.result,
    required this.setup,
    required this.onDismiss,
    this.onDelete,
    this.fromCustomOrigin = false,
    this.onSetShooter,
    this.onMoveTarget,
    this.onSwap,
    this.onUseGps,
  });

  @override
  State<_DismissiblePatternCard> createState() =>
      _DismissiblePatternCardState();
}

class _DismissiblePatternCardState extends State<_DismissiblePatternCard> {
  double _dragOffset = 0;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onVerticalDragUpdate: (details) {
        setState(() {
          _dragOffset = (_dragOffset + details.delta.dy).clamp(0.0, 400.0);
        });
      },
      onVerticalDragEnd: (details) {
        if (_dragOffset > 80 || details.primaryVelocity! > 300) {
          widget.onDismiss();
        } else {
          setState(() => _dragOffset = 0);
        }
      },
      child: Transform.translate(
        offset: Offset(0, _dragOffset),
        child: MapFloatingCardScroll(child: PatternCard(
          result: widget.result,
          onDismiss: widget.onDismiss,
          onDelete: widget.onDelete,
          fromCustomOrigin: widget.fromCustomOrigin,
          onSetShooter: widget.onSetShooter,
          onMoveTarget: widget.onMoveTarget,
          onSwap: widget.onSwap,
          onUseGps: widget.onUseGps,
          onExpand: () {
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => MultiBlocProvider(
                  providers: [
                    BlocProvider.value(
                      value: context.read<ShotgunPatternCubit>(),
                    ),
                    BlocProvider.value(
                      value: context.read<SubscriptionCubit>(),
                    ),
                  ],
                  child: PatternResultScreen(
                    initialResult: widget.result,
                    setup: widget.setup,
                  ),
                ),
              ),
            );
          },
        )),
      ),
    );
  }
}
