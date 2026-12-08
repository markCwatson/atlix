import 'package:flutter/material.dart';

import 'package:hive_flutter/hive_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

/// Which maps app to hand driving directions to.
enum MapsApp { apple, google }

extension MapsAppLabel on MapsApp {
  String get label => switch (this) {
    MapsApp.apple => 'Apple Maps',
    MapsApp.google => 'Google Maps',
  };
}

/// Builds the free, key-less deep links used to open turn-by-turn driving
/// directions in Apple Maps or Google Maps. No paid routing APIs are used.
class DirectionsLinks {
  const DirectionsLinks._();

  static String _coord(double v) => v.toStringAsFixed(6);

  /// Apple Maps, driving directions to the point.
  static Uri appleMaps(double lat, double lng) => Uri.parse(
    'https://maps.apple.com/?daddr=${_coord(lat)},${_coord(lng)}&dirflg=d',
  );

  /// Google Maps iOS app, driving directions to the point.
  static Uri googleMapsApp(double lat, double lng) => Uri.parse(
    'comgooglemaps://?daddr=${_coord(lat)},${_coord(lng)}&directionsmode=driving',
  );

  /// Google Maps in the browser (used when the Google Maps app isn't installed).
  static Uri googleMapsWeb(double lat, double lng) => Uri.parse(
    'https://www.google.com/maps/dir/?api=1&destination=${_coord(lat)},${_coord(lng)}&travelmode=driving',
  );

  /// Probe URL for [canLaunchUrl]; needs `comgooglemaps` in
  /// LSApplicationQueriesSchemes.
  static final Uri googleMapsProbe = Uri.parse('comgooglemaps://');

  /// The URL to open for [app]. Google falls back to the web URL when the
  /// Google Maps app isn't installed.
  static Uri urlFor(
    MapsApp app,
    double lat,
    double lng, {
    required bool googleAppInstalled,
  }) => switch (app) {
    MapsApp.apple => appleMaps(lat, lng),
    MapsApp.google =>
      googleAppInstalled ? googleMapsApp(lat, lng) : googleMapsWeb(lat, lng),
  };
}

/// Persists the "Remember my choice" maps app in the shared `settings` box.
class MapsChoiceStore {
  static const boxName = 'settings';
  static const key = 'directions_maps_app';

  Future<MapsApp?> load() async {
    try {
      final box = await Hive.openBox(boxName);
      final raw = box.get(key);
      return decode(raw is String ? raw : null);
    } catch (_) {
      return null;
    }
  }

  Future<void> save(MapsApp? app) async {
    try {
      final box = await Hive.openBox(boxName);
      if (app == null) {
        await box.delete(key);
      } else {
        await box.put(key, app.name);
      }
    } catch (_) {
      // Preference is a convenience; ignore storage failures.
    }
  }

  static MapsApp? decode(String? raw) => switch (raw) {
    'apple' => MapsApp.apple,
    'google' => MapsApp.google,
    _ => null,
  };
}

/// Opens a directions URL in the external maps app / browser.
typedef UrlOpener = Future<bool> Function(Uri url);
typedef UrlChecker = Future<bool> Function(Uri url);

class NavigationLauncher {
  final UrlOpener _open;
  final UrlChecker _canOpen;

  NavigationLauncher({UrlOpener? open, UrlChecker? canOpen})
    : _open = open ?? _defaultOpen,
      _canOpen = canOpen ?? canLaunchUrl;

  static Future<bool> _defaultOpen(Uri url) =>
      launchUrl(url, mode: LaunchMode.externalApplication);

  Future<bool> isGoogleMapsInstalled() async {
    try {
      return await _canOpen(DirectionsLinks.googleMapsProbe);
    } catch (_) {
      return false;
    }
  }

  /// Opens driving directions to ([lat], [lng]) in [app]. Returns false if the
  /// platform refused to open it.
  Future<bool> openDirections(MapsApp app, double lat, double lng) async {
    final googleInstalled = app == MapsApp.google
        ? await isGoogleMapsInstalled()
        : false;
    final url = DirectionsLinks.urlFor(
      app,
      lat,
      lng,
      googleAppInstalled: googleInstalled,
    );
    try {
      if (await _open(url)) return true;
    } catch (_) {
      // Fall through to the web fallback below.
    }
    if (app == MapsApp.google && googleInstalled) {
      try {
        return await _open(DirectionsLinks.googleMapsWeb(lat, lng));
      } catch (_) {
        return false;
      }
    }
    return false;
  }
}

/// High-level entry point other screens (e.g. a waypoint sheet) can call:
///
/// ```dart
/// await MapsDirections.navigateTo(context, lat, lng);
/// ```
///
/// If the user previously ticked "Remember my choice", that maps app opens
/// straight away. Otherwise a small chooser offers Apple Maps and Google Maps
/// (the Google Maps app when installed, the Google Maps website otherwise),
/// with a "Remember my choice" checkbox.
class MapsDirections {
  const MapsDirections._();

  static final NavigationLauncher launcher = NavigationLauncher();
  static final MapsChoiceStore store = MapsChoiceStore();

  /// Decides whether to open directly. Returns the remembered app, if any.
  static Future<MapsApp?> rememberedChoice() => store.load();

  /// Opens driving directions to ([lat], [lng]), asking which maps app to use
  /// unless the user remembered a choice. [chooser] shows the UI and returns
  /// the picked app (and whether to remember it), or null if dismissed.
  static Future<void> navigateTo(
    BuildContext context,
    double lat,
    double lng, {
    MapsChooser chooser = showMapsAppChooser,
    bool forceChooser = false,
  }) async {
    final remembered = await store.load();
    MapsApp? app = remembered;
    if (app == null || forceChooser) {
      final googleInstalled = await launcher.isGoogleMapsInstalled();
      if (!context.mounted) return;
      final picked = await chooser(context, googleInstalled);
      if (picked == null) return;
      app = picked.app;
      // Ticking the box remembers; leaving it unticked (e.g. when changing
      // a remembered app) goes back to asking every time.
      await store.save(picked.remember ? app : null);
    }
    final ok = await launcher.openDirections(app, lat, lng);
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Could not open ${app.label}')));
    }
  }
}

/// Result of the chooser.
class MapsChoiceResult {
  final MapsApp app;
  final bool remember;
  const MapsChoiceResult(this.app, {required this.remember});
}

typedef MapsChooser =
    Future<MapsChoiceResult?> Function(
      BuildContext context,
      bool googleAppInstalled,
    );

/// Small dark action sheet matching the app's other bottom sheets.
Future<MapsChoiceResult?> showMapsAppChooser(
  BuildContext context,
  bool googleAppInstalled,
) {
  var remember = false;
  return showModalBottomSheet<MapsChoiceResult>(
    context: context,
    backgroundColor: Colors.grey[900],
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheetState) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 16),
                decoration: BoxDecoration(
                  color: Colors.grey[600],
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const Text(
                'Get directions with',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 16),
              _chooserTile(
                ctx,
                icon: Icons.map,
                color: Colors.lightBlueAccent,
                title: 'Apple Maps',
                subtitle: null,
                onTap: () => Navigator.pop(
                  ctx,
                  MapsChoiceResult(MapsApp.apple, remember: remember),
                ),
              ),
              const SizedBox(height: 8),
              _chooserTile(
                ctx,
                icon: Icons.directions,
                color: Colors.greenAccent,
                title: 'Google Maps',
                subtitle: googleAppInstalled ? null : 'Opens in your browser',
                onTap: () => Navigator.pop(
                  ctx,
                  MapsChoiceResult(MapsApp.google, remember: remember),
                ),
              ),
              const SizedBox(height: 4),
              CheckboxListTile(
                value: remember,
                onChanged: (v) => setSheetState(() => remember = v ?? false),
                controlAffinity: ListTileControlAffinity.leading,
                activeColor: Colors.orangeAccent,
                checkColor: Colors.black,
                contentPadding: EdgeInsets.zero,
                title: const Text(
                  'Remember my choice',
                  style: TextStyle(color: Colors.white70),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

Widget _chooserTile(
  BuildContext ctx, {
  required IconData icon,
  required Color color,
  required String title,
  required String? subtitle,
  required VoidCallback onTap,
}) {
  return ListTile(
    leading: Icon(icon, color: color),
    title: Text(title, style: const TextStyle(color: Colors.white)),
    subtitle: subtitle == null
        ? null
        : Text(subtitle, style: const TextStyle(color: Colors.white38)),
    trailing: const Icon(Icons.chevron_right, color: Colors.white38),
    tileColor: Colors.grey[800],
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    onTap: onTap,
  );
}
