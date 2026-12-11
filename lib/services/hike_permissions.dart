import 'package:permission_handler/permission_handler.dart' as perm;

/// Text of the prominent in-app disclosure Google Play requires before the
/// background ("Allow all the time") location request. Wording follows the
/// iOS NSLocationAlwaysAndWhenInUseUsageDescription.
const String kBackgroundLocationDisclosureTitle = 'Location in the background';
const String kBackgroundLocationDisclosureBody =
    'Atlix Outdoors uses your location to plot you on the map, compute ballistic '
    'solutions, and record your hiking path — even when the app is in the '
    'background or the screen is locked.\n\n'
    'To keep recording while a hike is running, Android will ask you to choose '
    '"Allow all the time". Your location is only used on your device, and only '
    'collected in the background while you are recording a hike.';

/// The permission calls the Android hike-start flow needs. Abstracted so the
/// ordering can be unit tested.
abstract class HikePermissionGateway {
  Future<bool> notificationsGranted();
  Future<bool> requestNotifications();
  Future<bool> foregroundLocationGranted();
  Future<bool> requestForegroundLocation();
  Future<bool> backgroundLocationGranted();
  Future<bool> requestBackgroundLocation();
}

class PermissionHandlerHikeGateway implements HikePermissionGateway {
  const PermissionHandlerHikeGateway();

  @override
  Future<bool> notificationsGranted() => perm.Permission.notification.isGranted;

  // Returns granted straight away below Android 13.
  @override
  Future<bool> requestNotifications() async =>
      (await perm.Permission.notification.request()).isGranted;

  @override
  Future<bool> foregroundLocationGranted() =>
      perm.Permission.locationWhenInUse.isGranted;

  @override
  Future<bool> requestForegroundLocation() async =>
      (await perm.Permission.locationWhenInUse.request()).isGranted;

  @override
  Future<bool> backgroundLocationGranted() =>
      perm.Permission.locationAlways.isGranted;

  @override
  Future<bool> requestBackgroundLocation() async =>
      (await perm.Permission.locationAlways.request()).isGranted;
}

/// Android equivalent of iOS requesting "Always" location when a hike starts.
///
/// Android requires a two-step flow: foreground location first, then the
/// background ("Allow all the time") request, which Play policy requires to be
/// preceded by a prominent in-app disclosure. Notifications (Android 13+) are
/// requested first so the foreground-service notification is visible.
///
/// The flow never blocks hiking: like iOS "While Using", a declined
/// background permission still records the hike through the foreground service.
class AndroidHikePermissionFlow {
  AndroidHikePermissionFlow({
    required this.gateway,
    required this.showDisclosure,
  });

  final HikePermissionGateway gateway;

  /// Shows the disclosure; returns true if the user chose to continue.
  final Future<bool> Function() showDisclosure;

  /// Returns true when background location ended up granted.
  Future<bool> run() async {
    if (!await gateway.notificationsGranted()) {
      await gateway.requestNotifications();
    }

    if (!await gateway.foregroundLocationGranted()) {
      if (!await gateway.requestForegroundLocation()) return false;
    }

    if (await gateway.backgroundLocationGranted()) return true;
    if (!await showDisclosure()) return false;
    return gateway.requestBackgroundLocation();
  }
}
