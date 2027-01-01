import 'package:atlix/services/wayback_imagery_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('WaybackImageryService.parseConfigJson', () {
    test('parses releases, converts tile placeholders, and sorts oldest to newest', () {
      final raw = <String, dynamic>{
        '12718': {
          'itemTitle': 'World Imagery (Wayback 2026-12-17)',
          'itemURL':
              'https://wayback.maptiles.arcgis.com/arcgis/rest/services/World_Imagery/WMTS/1.0.0/default028mm/MapServer/tile/12718/{level}/{row}/{col}',
        },
        '10': {
          'itemTitle': 'World Imagery (Wayback 2014-02-20)',
          'itemURL':
              'https://wayback.maptiles.arcgis.com/arcgis/rest/services/World_Imagery/WMTS/1.0.0/default028mm/MapServer/tile/10/{level}/{row}/{col}',
        },
        '500': {
          'itemTitle': 'World Imagery (Wayback 2020-06-15)',
          'itemURL':
              'https://wayback.maptiles.arcgis.com/arcgis/rest/services/World_Imagery/WMTS/1.0.0/default028mm/MapServer/tile/500/{level}/{row}/{col}',
        },
        'bad-key': {'itemTitle': 'World Imagery (Wayback 2019-01-01)', 'itemURL': 'https://x'},
        '999': {'itemTitle': 'No date here', 'itemURL': 'https://x/{level}/{row}/{col}'},
      };

      final releases = WaybackImageryService.parseConfigJson(raw);
      expect(releases, hasLength(3));
      expect(releases.map((r) => r.date), ['2014-02-20', '2020-06-15', '2026-12-17']);
      expect(releases.first.releaseNum, 10);
      expect(releases.first.tileUrl, endsWith('/tile/10/{z}/{y}/{x}'));
      expect(releases.last.tileUrl, endsWith('/tile/12718/{z}/{y}/{x}'));
    });

    test('handles empty map gracefully', () {
      expect(WaybackImageryService.parseConfigJson(const {}), isEmpty);
    });
  });
}
