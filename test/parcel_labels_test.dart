import 'dart:io';

import 'package:atlix/services/parcel_labels.dart';
import 'package:atlix/services/parcel_pack_service.dart';
import 'package:flutter_test/flutter_test.dart';

String section(String source, String start, String end) {
  final a = source.indexOf(start);
  expect(a, greaterThanOrEqualTo(0), reason: start);
  final b = source.indexOf(end, a + start.length);
  expect(b, greaterThan(a), reason: end);
  return source.substring(a, b);
}

void main() {
  for (final pack in [
    'ca-ns-central',
    'ca-pe',
    'ca-bc-0',
    'ca-nb-0',
    'ca-mb-south',
    'us-ar-0',
  ]) {
    test('offline parcel pack $pack shows PID labels from zoom 16', () {
      final layer = ParcelLabels.layer(
        packId: pack,
        sourceId: 'parcel-pack-$pack-src',
      );
      expect(layer.id, ParcelLabels.layerId(pack));
      expect(layer.sourceId, 'parcel-pack-$pack-src');
      expect(layer.sourceLayer, kParcelSourceLayer);
      expect(layer.minZoom, 16.0);
      expect(layer.textFieldExpression, [
        'to-string',
        [
          'coalesce',
          ['get', 'pid'],
          '',
        ],
      ]);
      expect(layer.filter!.first, 'all');
      expect(layer.filter![1], ['has', 'pid']);
      expect(layer.textAllowOverlap, isFalse);
    });
  }

  test('labels are added, removed and restored with parcel outlines', () {
    final overlay = File(
      'lib/screens/map/_parcel_overlay.dart',
    ).readAsStringSync();
    final add = section(
      overlay,
      'Future<void> _addParcelPackLayer(',
      'Future<void> _restoreParcelPacksAfterStyleReload(',
    );
    final line = add.indexOf('id: _parcelLineId(pack.id)');
    final label = add.indexOf(
      'ParcelLabels.layer(packId: pack.id, sourceId: src)',
    );
    expect(line, greaterThanOrEqualTo(0));
    expect(label, greaterThan(line));

    final remove = section(
      overlay,
      'Future<void> _removeParcelOverlayLayers(',
      'Future<void> _ensureLiveParcelLayersForPoint(',
    );
    final removeLabel = remove.indexOf('ParcelLabels.layerId(id)');
    expect(removeLabel, greaterThanOrEqualTo(0));
    expect(remove, contains('_parcelLineId(id)'));
    expect(
      remove.indexOf('removeStyleSource(_parcelSourceId(id))'),
      greaterThan(removeLabel),
    );

    final restore = section(
      overlay,
      'Future<void> _restoreParcelPacksAfterStyleReload(',
      'Future<void> _removeParcelOverlayLayers(',
    );
    expect(restore, contains('_addParcelPackLayer(pack)'));

    final toggle = section(
      overlay,
      'Future<void> _toggleParcelOverlay(',
      'Future<bool> _tryInspectParcel(',
    );
    expect(toggle, contains('_removeParcelOverlayLayers()'));
    expect(toggle, contains('_addParcelOverlayLayers()'));
  });
}
