// main.dart is purely wiring. It connects services to cubits, cubits to the
// ... widget tree, and sets the home screen.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart';

import 'blocs/activity_profile_cubit.dart';
import 'blocs/gpx_route_cubit.dart';
import 'blocs/hike_calorie_prefs_cubit.dart';
import 'blocs/hike_track_cubit.dart';
import 'blocs/shown_hike_cubit.dart';
import 'blocs/plant_cubit.dart';
import 'blocs/profile_cubit.dart';
import 'blocs/shooter_origin_cubit.dart';
import 'blocs/shotgun_pattern_cubit.dart';
import 'blocs/solution_cubit.dart';
import 'blocs/subscription_cubit.dart';
import 'blocs/track_cubit.dart';
import 'blocs/trip_session_cubit.dart';
import 'blocs/units_cubit.dart';
import 'config.dart';
import 'screens/map/map_screen.dart';
import 'services/activity_profile_service.dart';
import 'services/backup/backup_intake.dart';
import 'services/backup/backup_service.dart';
import 'services/car/car_bridge.dart';
import 'services/elevation_service.dart';
import 'services/gpx/gpx_route_service.dart';
import 'services/hike_calorie_prefs_service.dart';
import 'services/hike_track_service.dart';
import 'ballistics/pattern_engine.dart';
import 'services/photo_cleanup.dart';
import 'services/plant_classifier.dart';
import 'services/plant_reranker.dart';
import 'services/plant_service.dart';
import 'services/profile_service.dart';
import 'services/shotgun_service.dart';
import 'services/subscription_service.dart';
import 'services/track_detector.dart';
import 'services/track_service.dart';
import 'services/trip_service.dart';
import 'services/low_power_prefs.dart';
import 'services/units_service.dart';
import 'services/camping/camping_trip_weather_sync.dart';
import 'services/weather_service.dart';
import 'widgets/app_notification.dart';
import 'widgets/app_restarter.dart';
import 'widgets/on_device_data_notice.dart';

void main() async {
  // required whenever you call native platform code before runApp()
  WidgetsFlutterBinding.ensureInitialized();

  // Initialization order matters. Hive first (other services may need it),
  //... then ads, then subscriptions, then Mapbox token
  await Hive.initFlutter();
  // Undo a backup restore that was interrupted (before any box is used),
  // then drop leftover backup temp files from a killed run.
  // Never let this block the app from starting: log and carry on.
  final backups = BackupService();
  try {
    await backups.recoverInterruptedRestore();
  } catch (e) {
    debugPrint('[main] backup restore recovery failed: $e');
  }
  // Opening an .atlix file from Files, Mail, Messages or Drive starts an
  // import. The launching file is claimed before leftovers are swept.
  final intake = BackupIntake.instance;
  final intakeStarted = intake.start();
  var intakeClaimed = true;
  try {
    await intakeStarted.timeout(const Duration(seconds: 2));
  } catch (e) {
    intakeClaimed = e is! TimeoutException;
    debugPrint('[main] incoming file check failed: $e');
  }
  try {
    // If the launch file isn't claimed yet, leave the iOS Inbox alone and
    // sweep it once the claim finishes, keeping that file.
    await backups.sweepLeftovers(
      keep: intake.pending.value?.file.path,
      sweepInbox: intakeClaimed,
    );
  } catch (e) {
    debugPrint('[main] backup leftover sweep failed: $e');
  }
  if (!intakeClaimed) {
    unawaited(
      intakeStarted
          .then(
            (_) =>
                backups.sweepLeftovers(keep: intake.pending.value?.file.path),
          )
          .catchError((Object e) {
            debugPrint('[main] backup leftover sweep failed: $e');
            return 0;
          }),
    );
  }
  // Migrate saved-photo paths and drop photos no saved record references.
  await cleanupOrphanPhotos();
  await MobileAds.instance.initialize();

  // The subscription service is created outside the widget tree and passed in
  //... this is because it needs to start listening to the App Store's purchase
  //... stream immediately, before any UI exists.
  final subscriptionService = SubscriptionService();
  await subscriptionService.init();

  // Low Power Mode: read the saved setting before any GPS stream starts.
  await LowPowerPrefs.instance.load();

  MapboxOptions.setAccessToken(AppConfig.mapboxPublicToken);
  MapboxMapsOptions.setTileStoreUsageMode(TileStoreUsageMode.READ_AND_UPDATE);

  await OnDeviceDataNotice.prepare();

  // Camping trips fetch their forecast in the background when saved.
  CampingTripWeatherSync.instance.enabled = true;

  runApp(
    AppRestarter(
      waitForDataNotice: true,
      builder: (navigatorKey) => AtlixApp(
        subscriptionService: subscriptionService,
        navigatorKey: navigatorKey,
      ),
    ),
  );
}

class AtlixApp extends StatelessWidget {
  final SubscriptionService subscriptionService;
  final GlobalKey<NavigatorState>? navigatorKey;
  const AtlixApp({
    super.key,
    required this.subscriptionService,
    this.navigatorKey,
  });

  @override
  Widget build(BuildContext context) {
    // every screen in the app can access any of these cubits.
    // Manual DI (no framework) — Each cubit receives its services as
    //... constructor arguments. No GetIt, no Riverpod, no service locator.
    return MultiBlocProvider(
      providers: [
        // note: Each cubit is created lazily (only when first accessed)
        BlocProvider(create: (_) => ProfileCubit(ProfileService())..load()),
        BlocProvider(
          create: (_) => ActivityProfileCubit(ActivityProfileService())..load(),
        ),
        BlocProvider(
          create: (_) => SolutionCubit(
            weatherService: WeatherService(),
            elevationService: ElevationService(),
          ),
        ),
        BlocProvider(create: (_) => UnitsCubit(UnitsService())..load()),
        BlocProvider(create: (_) => ShooterOriginCubit()),
        BlocProvider(
          create: (_) => SubscriptionCubit(subscriptionService)..load(),
        ),
        BlocProvider(
          create: (_) =>
              TrackCubit(detector: TrackDetector(), service: TrackService()),
        ),
        BlocProvider(
          create: (_) => PlantCubit(
            classifier: PlantClassifier(),
            service: PlantService(),
            reranker: PlantReranker(),
          ),
        ),
        BlocProvider(
          create: (_) =>
              HikeCaloriePrefsCubit(HikeCaloriePrefsService())..load(),
        ),
        BlocProvider(
          create: (ctx) => HikeTrackCubit(
            service: HikeTrackService(),
            tripService: TripService(),
            caloriePrefs: ctx.read<HikeCaloriePrefsCubit>(),
          ),
        ),
        BlocProvider(create: (_) => ShownHikeCubit()),
        BlocProvider(
          create: (_) => GpxRouteCubit(service: GpxRouteService())..load(),
        ),
        BlocProvider(
          create: (ctx) => TripSessionCubit(
            trips: TripService(),
            gpxRoutes: ctx.read<GpxRouteCubit>(),
          ),
        ),
        BlocProvider(
          create: (_) => ShotgunPatternCubit(
            engine: PatternEngine(),
            service: ShotgunService(),
          ),
        ),
      ],
      // Feeds CarPlay / Android Auto (no-op unless CARPLAY_ENABLED).
      child: CarBridgeHost(
        child: MaterialApp(
          navigatorKey: navigatorKey,
          title: 'Atlix Outdoors',
          debugShowCheckedModeBanner: false,
          theme: ThemeData.dark().copyWith(
            colorScheme: ColorScheme.fromSeed(
              seedColor: Colors.orangeAccent,
              brightness: Brightness.dark,
            ),
            snackBarTheme: AppNotification.theme(),
          ),
          home: const OnDeviceDataGate(child: MapScreen()),
        ),
      ),
    );
  }
}
