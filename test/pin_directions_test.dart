import 'package:atlix/services/navigation_launcher.dart';
import 'package:atlix/services/pin_directions_math.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('distance (haversine)', () {
    test('same point is zero', () {
      expect(PinDirectionsMath.distanceYards(44.65, -63.57, 44.65, -63.57), 0);
    });

    test('one degree of latitude is about 69.1 miles', () {
      final yards = PinDirectionsMath.distanceYards(0, 0, 1, 0);
      expect(yards / 1760, closeTo(69.1, 0.2));
    });

    test('Denver to Boulder is about 24-25 miles', () {
      final yards = PinDirectionsMath.distanceYards(
        39.7392,
        -104.9903,
        40.0150,
        -105.2705,
      );
      expect(yards / 1760, closeTo(24.5, 0.6));
    });

    test('is symmetric', () {
      final a = PinDirectionsMath.distanceYards(44.65, -63.57, 45.0, -63.0);
      final b = PinDirectionsMath.distanceYards(45.0, -63.0, 44.65, -63.57);
      expect(a, closeTo(b, 1e-6));
    });
  });

  group('initial bearing', () {
    test('due north', () {
      expect(
        PinDirectionsMath.bearingDegrees(10, 20, 11, 20),
        closeTo(0, 0.01),
      );
    });
    test('due east on the equator', () {
      expect(PinDirectionsMath.bearingDegrees(0, 0, 0, 1), closeTo(90, 0.01));
    });
    test('due south', () {
      expect(
        PinDirectionsMath.bearingDegrees(11, 20, 10, 20),
        closeTo(180, 0.01),
      );
    });
    test('due west on the equator', () {
      expect(PinDirectionsMath.bearingDegrees(0, 1, 0, 0), closeTo(270, 0.01));
    });
    test('always within 0-360', () {
      final b = PinDirectionsMath.bearingDegrees(44.65, -63.57, 44.60, -63.60);
      expect(b, inInclusiveRange(0, 360));
      expect(b, greaterThan(180)); // south-west
    });
  });

  group('cardinal and formatting', () {
    test('16-point compass', () {
      expect(PinDirectionsMath.cardinal(0), 'N');
      expect(PinDirectionsMath.cardinal(45), 'NE');
      expect(PinDirectionsMath.cardinal(214), 'SW');
      expect(PinDirectionsMath.cardinal(359), 'N');
      expect(PinDirectionsMath.cardinal(-90), 'W');
      expect(PinDirectionsMath.cardinal(101.25), 'ESE');
    });

    test('bearing text', () {
      expect(PinDirectionsMath.formatBearing(214.4), '214° SW');
      expect(PinDirectionsMath.formatBearing(359.8), '0° N');
    });

    test('distance text uses yards under a mile, miles after', () {
      expect(PinDirectionsMath.formatDistance(842.4), '842 yd');
      expect(PinDirectionsMath.formatDistance(4.26), '4.3 yd');
      expect(PinDirectionsMath.formatDistance(1760 * 2.345), '2.35 mi');
      expect(PinDirectionsMath.formatDistance(1760 * 12.34), '12.3 mi');
    });

    test('coordinates', () {
      expect(
        PinDirectionsMath.formatCoordinates(39.7392, -104.9903),
        '39.73920, -104.99030',
      );
    });
  });

  group('directions URLs', () {
    test('Apple Maps driving', () {
      expect(
        DirectionsLinks.appleMaps(39.7392, -104.9903).toString(),
        'https://maps.apple.com/?daddr=39.739200,-104.990300&dirflg=d',
      );
    });
    test('Google Maps app driving', () {
      expect(
        DirectionsLinks.googleMapsApp(39.7392, -104.9903).toString(),
        'comgooglemaps://?daddr=39.739200,-104.990300&directionsmode=driving',
      );
    });
    test('Google Maps web driving', () {
      expect(
        DirectionsLinks.googleMapsWeb(44.6488, -63.5752).toString(),
        'https://www.google.com/maps/dir/?api=1&destination=44.648800,-63.575200&travelmode=driving',
      );
    });
    test('urlFor picks app vs web for Google', () {
      expect(
        DirectionsLinks.urlFor(MapsApp.google, 1, 2, googleAppInstalled: true),
        DirectionsLinks.googleMapsApp(1, 2),
      );
      expect(
        DirectionsLinks.urlFor(MapsApp.google, 1, 2, googleAppInstalled: false),
        DirectionsLinks.googleMapsWeb(1, 2),
      );
      expect(
        DirectionsLinks.urlFor(MapsApp.apple, 1, 2, googleAppInstalled: false),
        DirectionsLinks.appleMaps(1, 2),
      );
    });
  });

  group('remembered choice storage', () {
    test('decode', () {
      expect(MapsChoiceStore.decode('apple'), MapsApp.apple);
      expect(MapsChoiceStore.decode('google'), MapsApp.google);
      expect(MapsChoiceStore.decode(null), isNull);
      expect(MapsChoiceStore.decode('bing'), isNull);
    });
  });

  group('launcher', () {
    test('opens Google app when installed', () async {
      final opened = <Uri>[];
      final l = NavigationLauncher(
        canOpen: (_) async => true,
        open: (u) async {
          opened.add(u);
          return true;
        },
      );
      expect(await l.openDirections(MapsApp.google, 10, 20), isTrue);
      expect(opened, [DirectionsLinks.googleMapsApp(10, 20)]);
    });

    test('falls back to Google web when app missing', () async {
      final opened = <Uri>[];
      final l = NavigationLauncher(
        canOpen: (_) async => false,
        open: (u) async {
          opened.add(u);
          return true;
        },
      );
      expect(await l.openDirections(MapsApp.google, 10, 20), isTrue);
      expect(opened, [DirectionsLinks.googleMapsWeb(10, 20)]);
    });

    test('falls back to Google web when app launch fails', () async {
      final opened = <Uri>[];
      final l = NavigationLauncher(
        canOpen: (_) async => true,
        open: (u) async {
          opened.add(u);
          return u.scheme != 'comgooglemaps';
        },
      );
      expect(await l.openDirections(MapsApp.google, 10, 20), isTrue);
      expect(opened, [
        DirectionsLinks.googleMapsApp(10, 20),
        DirectionsLinks.googleMapsWeb(10, 20),
      ]);
    });

    test('opens Apple Maps', () async {
      final opened = <Uri>[];
      final l = NavigationLauncher(
        canOpen: (_) async => false,
        open: (u) async {
          opened.add(u);
          return true;
        },
      );
      expect(await l.openDirections(MapsApp.apple, 10, 20), isTrue);
      expect(opened, [DirectionsLinks.appleMaps(10, 20)]);
    });
  });
}
