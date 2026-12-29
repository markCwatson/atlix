import 'dart:io';

import 'package:atlix/models/poi.dart';
import 'package:atlix/screens/backup_screen.dart';
import 'package:atlix/screens/share_items_screen.dart';
import 'package:atlix/screens/waypoints_screen.dart';
import 'package:atlix/services/backup/backup_container.dart';
import 'package:atlix/services/backup/backup_service.dart';
import 'package:atlix/services/backup/share_data.dart';
import 'package:atlix/services/poi_service.dart';
import 'package:atlix/widgets/app_restarter.dart';
import 'package:atlix/widgets/share_selection.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'backup_fixtures.dart';

class _FakePois extends PoiService {
  @override
  Future<List<Poi>> loadAll() async => [
    Poi.fromJson(poiJson('w1', name: 'Parking')),
    Poi.fromJson(poiJson('w2', name: 'Creek')),
    Poi.fromJson(poiJson('w3', name: 'Stand')),
  ];
}

class _FakeService extends BackupService {
  final Directory dir;
  _FakeService(this.dir);

  Map<String, int>? counts;
  String? exportedPass;
  bool? exportedPhotos;
  ShareSelection? exportedShare;

  String? passphrase;
  BackupImportResult result = const BackupImportResult({}, {}, 0);
  int shareImports = 0;
  int applies = 0;

  @override
  Future<Map<String, int>> shareCounts(ShareSelection selection) async =>
      counts ??
      {for (final e in selection.items.entries) e.key: e.value.length};

  @override
  Future<File> export({
    required String passphrase,
    required BackupAppInfo app,
    bool includePhotos = true,
    DateTime? now,
    BackupProgress? onProgress,
    ShareSelection? share,
  }) async {
    exportedPass = passphrase;
    exportedPhotos = includePhotos;
    exportedShare = share;
    return File('${dir.path}/Atlix-share-test.atlix')..writeAsBytesSync([1]);
  }

  BackupSession _session() {
    final json = <String, dynamic>{'kind': 'share', 'includesPhotos': true};
    return BackupSession(
      BackupHeader(2, json, BackupHeader.encode(json, version: 2)),
      {'kind': 'share'},
      {
        'waypoints': [poiJson('w1'), poiJson('w2'), poiJson('w3')],
        'hikes': [hikeJson('h1')],
      },
      Directory('${dir.path}/work'),
      {'a.jpg': File('${dir.path}/a.jpg')},
    );
  }

  @override
  Future<BackupSession?> openWithDefaultKey(
    File file, {
    BackupProgress? onProgress,
  }) async => passphrase == null ? _session() : null;

  @override
  Future<BackupSession> open(
    File file,
    String passphrase, {
    BackupProgress? onProgress,
  }) async {
    if (passphrase != this.passphrase) {
      throw const BackupWrongPassphraseException();
    }
    return _session();
  }

  @override
  Future<BackupImportResult> importShare(
    BackupSession session, {
    BackupProgress? onProgress,
  }) async {
    shareImports++;
    return result;
  }

  @override
  Future<BackupImportResult> apply(
    BackupSession session,
    BackupImportMode mode, {
    BackupProgress? onProgress,
  }) async {
    applies++;
    return result;
  }
}

/// Lets real file IO started by the widget finish.
Future<void> _settleIo(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

void main() {
  late Directory dir;
  late _FakeService service;
  late List<String> shared;

  setUp(() {
    PackageInfo.setMockInitialValues(
      appName: 'Atlix',
      packageName: 'dev.markcwatson.atlix',
      version: '1.0.29',
      buildNumber: '60',
      buildSignature: '',
    );
    dir = Directory.systemTemp.createTempSync('atlix_share_ui_');
    service = _FakeService(dir);
    shared = [];
    debugShareService = service;
    debugShareSharer = (file, _) async => shared.add(file.path);
  });

  tearDown(() {
    debugShareService = null;
    debugShareSharer = null;
    dir.deleteSync(recursive: true);
  });

  Finder key(String k) => find.byKey(Key(k));
  Finder row(String id) => find.byKey(ValueKey('share-row-$id'));
  bool checked(WidgetTester t, String id) =>
      t.widget<Checkbox>(find.byKey(ValueKey('share-check-$id'))).value!;

  Future<void> openWaypoints(WidgetTester tester, {String? preselect}) async {
    await tester.pumpWidget(
      MaterialApp(
        home: WaypointsScreen(
          service: _FakePois(),
          onOpen: (_) {},
          preselect: preselect,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('multi-select', () {
    testWidgets('long-press starts, taps toggle, select all and cancel', (
      tester,
    ) async {
      await openWaypoints(tester);
      expect(key('share-count'), findsNothing);

      await tester.longPress(find.text('Parking'));
      await tester.pump();
      expect(find.text('1 selected'), findsOneWidget);
      expect(checked(tester, 'w1'), isTrue);
      expect(checked(tester, 'w2'), isFalse);

      await tester.tap(row('w2'));
      await tester.pump();
      expect(find.text('2 selected'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('share-check-w1')));
      await tester.pump();
      expect(find.text('1 selected'), findsOneWidget);
      expect(checked(tester, 'w1'), isFalse);

      await tester.tap(key('share-select-all'));
      await tester.pump();
      expect(find.text('3 selected'), findsOneWidget);

      await tester.tap(key('share-select-all'));
      await tester.pump();
      expect(find.text('0 selected'), findsOneWidget);
      expect(
        tester.widget<IconButton>(key('share-selected')).onPressed,
        isNull,
      );

      await tester.tap(key('share-cancel'));
      await tester.pump();
      expect(key('share-count'), findsNothing);
      expect(find.text('Waypoints'), findsOneWidget);
    });

    testWidgets('the select button starts empty and search keeps picks', (
      tester,
    ) async {
      await openWaypoints(tester);
      await tester.tap(key('share-select'));
      await tester.pump();
      expect(find.text('0 selected'), findsOneWidget);
      await tester.tap(row('w1'));
      await tester.pump();
      await tester.enterText(key('waypoints-search'), 'Creek');
      await tester.pump();
      expect(row('w1'), findsNothing);
      expect(find.text('1 selected'), findsOneWidget);
      await tester.tap(row('w2'));
      await tester.pump();
      expect(find.text('2 selected'), findsOneWidget);
    });

    testWidgets('a preselected waypoint opens in selection mode', (
      tester,
    ) async {
      await openWaypoints(tester, preselect: 'w3');
      expect(find.text('1 selected'), findsOneWidget);
      expect(checked(tester, 'w3'), isTrue);
    });
  });

  group('share action', () {
    testWidgets('shares the selection without a passphrase', (tester) async {
      await openWaypoints(tester, preselect: 'w1');
      await tester.tap(row('w3'));
      await tester.pump();
      await tester.tap(key('share-selected'));
      await tester.pumpAndSettle();

      expect(find.text('Share with a friend'), findsOneWidget);
      expect(find.text('2 waypoints'), findsOneWidget);
      expect(key('share-linked'), findsNothing);

      await tester.tap(key('share-send'));
      await _settleIo(tester);

      expect(service.exportedPass, '');
      expect(service.exportedPhotos, isTrue);
      expect(service.exportedShare!.items, {
        'waypoints': {'w1', 'w3'},
      });
      expect(shared.single, endsWith('Atlix-share-test.atlix'));
      expect(File(shared.single).existsSync(), isFalse);
      expect(find.byType(ShareItemsScreen), findsNothing);
      expect(key('share-count'), findsNothing);
    });

    testWidgets('a set passphrase must match; photos can be left out', (
      tester,
    ) async {
      service.counts = {'camping_trips': 1, 'my_camps': 2};
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: ShareItemButton(domain: 'camping_trips', id: 'ct1'),
          ),
        ),
      );
      await tester.tap(key('share-item-camping_trips'));
      await tester.pumpAndSettle();
      expect(find.text('1 camping trip, 2 camps'), findsOneWidget);
      expect(key('share-linked'), findsOneWidget);

      FilledButton send() => tester.widget<FilledButton>(key('share-send'));
      await tester.enterText(key('backup-pass'), 'moose tracks');
      await tester.pump();
      expect(send().onPressed, isNull);
      await tester.enterText(key('backup-confirm'), 'moose tracks');
      await tester.pump();
      expect(send().onPressed, isNotNull);

      await tester.tap(key('share-photos'));
      await tester.pump();
      await tester.ensureVisible(key('share-send'));
      await tester.tap(key('share-send'));
      await _settleIo(tester);

      expect(service.exportedPass, 'moose tracks');
      expect(service.exportedPhotos, isFalse);
      expect(service.exportedShare!.items, {
        'camping_trips': {'ct1'},
      });
      expect(shared, hasLength(1));
    });

    testWidgets('backing out keeps the selection', (tester) async {
      await openWaypoints(tester, preselect: 'w2');
      await tester.tap(key('share-selected'));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('1 selected'), findsOneWidget);
      expect(shared, isEmpty);
    });

    testWidgets('nothing left to share disables the button', (tester) async {
      service.counts = {};
      await tester.pumpWidget(
        MaterialApp(
          home: ShareItemsScreen(
            selection: ShareSelection.of('hikes', ['gone']),
            service: service,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Nothing'), findsOneWidget);
      expect(tester.widget<FilledButton>(key('share-send')).onPressed, isNull);
    });
  });

  group('import', () {
    Future<void> openImport(WidgetTester tester) async {
      final file = File('${dir.path}/in.atlix')
        ..writeAsBytesSync(
          BackupHeader.encode({
            'kind': 'share',
            'headerVersion': 2,
            'kdf': <String, dynamic>{},
            'cipher': <String, dynamic>{},
          }, version: 2),
        );
      await tester.pumpWidget(
        AppRestarter(
          builder: (nav) => MaterialApp(
            navigatorKey: nav,
            home: const Scaffold(body: Text('home')),
          ),
        ),
      );
      AppRestarter.navigatorKey.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => BackupImportScreen(file: file, service: service),
        ),
      );
      await tester.pump();
      await _settleIo(tester);
    }

    testWidgets('previews shared items and summarises the merge', (
      tester,
    ) async {
      service.result = const BackupImportResult(
        {'waypoints': 2, 'hikes': 1},
        {'waypoints': 1, 'hikes': 0},
        1,
      );
      await openImport(tester);

      expect(find.text('Import shared items'), findsOneWidget);
      expect(key('backup-import-pass'), findsNothing);
      expect(find.text('Shared with you'), findsOneWidget);
      expect(find.text('1 hike, 3 waypoints'), findsOneWidget);
      expect(find.text('Photos'), findsOneWidget);
      expect(key('backup-replace'), findsNothing);
      expect(key('backup-merge'), findsNothing);

      await tester.tap(key('share-import'));
      await tester.pumpAndSettle();
      expect(service.shareImports, 1);
      expect(service.applies, 0);
      expect(key('share-import-result'), findsOneWidget);
      expect(find.text('Import complete'), findsOneWidget);
      expect(
        find.textContaining('Added 3 items: 1 hike, 2 waypoints.'),
        findsOneWidget,
      );
      expect(find.textContaining('1 photo added.'), findsOneWidget);
      expect(find.textContaining('Skipped 1 duplicate.'), findsOneWidget);

      await tester.tap(key('share-import-done'));
      await tester.pumpAndSettle();
      expect(find.byType(BackupImportScreen), findsNothing);
      expect(find.text('home'), findsOneWidget);
    });

    testWidgets('a protected share asks for its passphrase', (tester) async {
      service.passphrase = 'moose tracks';
      service.result = const BackupImportResult(
        {'waypoints': 0, 'hikes': 0},
        {'waypoints': 3, 'hikes': 1},
        0,
      );
      await openImport(tester);
      expect(
        find.textContaining('These shared items are protected'),
        findsOneWidget,
      );

      await tester.enterText(key('backup-import-pass'), 'wrong');
      await tester.pump();
      await tester.tap(key('backup-unlock'));
      await tester.pumpAndSettle();
      expect(find.textContaining("doesn't open this file"), findsOneWidget);

      await tester.enterText(key('backup-import-pass'), 'moose tracks');
      await tester.pump();
      await tester.tap(key('backup-unlock'));
      await tester.pumpAndSettle();
      await tester.tap(key('share-import'));
      await tester.pumpAndSettle();
      expect(find.text('Nothing new to add'), findsOneWidget);
      expect(find.textContaining('Skipped 4 duplicates.'), findsOneWidget);

      await tester.tap(key('share-import-done'));
      await tester.pumpAndSettle();
      expect(find.byType(BackupImportScreen), findsNothing);
    });
  });
}
