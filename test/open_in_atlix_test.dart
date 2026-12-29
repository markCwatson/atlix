import 'dart:async';
import 'dart:io';

import 'package:atlix/screens/backup_screen.dart';
import 'package:atlix/screens/share_items_screen.dart';
import 'package:atlix/services/backup/backup_container.dart';
import 'package:atlix/services/backup/backup_intake.dart';
import 'package:atlix/services/backup/backup_service.dart';
import 'package:atlix/services/backup/share_data.dart';
import 'package:atlix/widgets/app_restarter.dart';
import 'package:atlix/widgets/share_selection.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:share_plus/share_plus.dart';
import 'package:xml/xml.dart';

class _Service extends BackupService {
  final Directory dir;
  _Service(this.dir);
  ShareSelection? exported;

  @override
  Future<Map<String, int>> shareCounts(ShareSelection selection) async => {
    for (final e in selection.items.entries) e.key: e.value.length,
  };

  @override
  Future<File> export({
    required String passphrase,
    required BackupAppInfo app,
    bool includePhotos = true,
    DateTime? now,
    BackupProgress? onProgress,
    ShareSelection? share,
  }) async {
    exported = share;
    return File('${dir.path}/Atlix-share-test.atlix')..writeAsBytesSync([1]);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  final intake = BackupIntake.instance;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('atlix_open_in_');
    PackageInfo.setMockInitialValues(
      appName: 'Atlix',
      packageName: 'dev.markcwatson.atlix',
      version: '1.0.29',
      buildNumber: '60',
      buildSignature: '',
    );
  });

  tearDown(() async {
    debugShareService = null;
    debugShareSharer = null;
    await intake.stop();
    dir.deleteSync(recursive: true);
  });

  group('sharing out', () {
    test('the share sheet gets only the .atlix file, typed as Atlix', () {
      final file = File('${dir.path}/Atlix-share-2026-12-29.atlix');
      final p = atlixShareParams(file, null);
      expect(p.text, isNull);
      expect(p.uri, isNull);
      expect(p.subject, 'Open in Atlix');
      expect(p.fileNameOverrides, isNull);
      final f = p.files!.single;
      expect(f.path, endsWith('.atlix'));
      expect(f.mimeType, 'application/x-atlix');
    });

    test('a file without the extension is renamed to .atlix', () {
      final p = atlixShareParams(File('${dir.path}/share'), null);
      expect(p.fileNameOverrides, ['share.atlix']);
    });

    testWidgets('the file share comes before the secondary option', (
      tester,
    ) async {
      final service = _Service(dir);
      final sent = <ShareParams>[];
      var alternatives = 0;
      debugShareService = service;
      debugShareSharer = (file, origin) async =>
          sent.add(atlixShareParams(file, origin));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ShareItemButton(
              domain: 'hikes',
              id: 'h1',
              alternative: ShareAlternative(
                key: 'alt',
                label: 'Export GPX',
                description: 'Other apps',
                icon: Icons.route,
                onShare: (_) async => alternatives++,
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('share-item-hikes')));
      await tester.pumpAndSettle();
      final send = find.byKey(const Key('share-send'));
      final alt = find.byKey(const Key('alt'));
      expect(find.text('Share file (opens in Atlix)'), findsOneWidget);
      await tester.ensureVisible(alt);
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(send).dy, lessThan(tester.getTopLeft(alt).dy));
      await tester.tap(alt);
      await tester.pump();
      expect(alternatives, 1);
      expect(sent, isEmpty);

      await tester.ensureVisible(send);
      await tester.pumpAndSettle();
      await tester.tap(send);
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(service.exported!.items, {
        'hikes': {'h1'},
      });
      expect(sent.single.files!.single.path, endsWith('.atlix'));
      expect(sent.single.text, isNull);
    });
  });

  group('opening an .atlix file', () {
    test('cold start claims the launching file before start returns', () async {
      final links = StreamController<Uri>.broadcast();
      addTearDown(links.close);
      final uri = Uri.file('${dir.path}/Inbox/trip.atlix');
      await intake.start(stream: links.stream, initial: () async => uri);
      expect(intake.pending.value?.file.path, uri.toFilePath());
      expect(intake.pending.value?.deleteWhenDone, isTrue);

      // The stream repeats the launch link; it is not opened twice.
      intake.pending.value = null;
      links.add(uri);
      await Future<void>.delayed(Duration.zero);
      expect(intake.pending.value, isNull);
    });

    test('warm start routes later files and ignores other links', () async {
      final links = StreamController<Uri>.broadcast();
      addTearDown(links.close);
      await intake.start(stream: links.stream, initial: () async => null);
      links.add(Uri.parse('atlix://pin?lat=1&lng=2'));
      await Future<void>.delayed(Duration.zero);
      expect(intake.pending.value, isNull);

      final uri = Uri.file('${dir.path}/Inbox/Warm.ATLIX');
      links.add(uri);
      await Future<void>.delayed(Duration.zero);
      expect(intake.pending.value?.file.path, uri.toFilePath());
    });

    test('an Android content URI is copied through the channel', () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      MethodCall? seen;
      final copy = '${dir.path}/incoming-1-trip.atlix';
      messenger.setMockMethodCallHandler(BackupIntake.channel, (call) async {
        seen = call;
        return copy;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(BackupIntake.channel, null),
      );
      final links = StreamController<Uri>.broadcast();
      addTearDown(links.close);
      final uri = Uri.parse(
        'content://com.google.android.apps.docs.storage/document/acc%3D1%3Bdoc%3D42',
      );
      await intake.start(stream: links.stream, initial: () async => uri);
      expect(seen?.method, 'copyToCache');
      expect((seen!.arguments as Map)['uri'], uri.toString());
      expect(intake.pending.value?.file.path, copy);
      expect(intake.pending.value?.deleteWhenDone, isTrue);
    });

    testWidgets('cold and warm files open the import screen', (tester) async {
      final cold = File('${dir.path}/cold.atlix')..writeAsBytesSync([1]);
      final warm = File('${dir.path}/warm.atlix')..writeAsBytesSync([1]);
      await tester.runAsync(() => intake.handle(Uri.file(cold.path)));
      await tester.pumpWidget(
        AppRestarter(
          builder: (navigatorKey) => MaterialApp(
            navigatorKey: navigatorKey,
            home: const Scaffold(body: Text('home')),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        tester
            .widget<BackupImportScreen>(find.byType(BackupImportScreen))
            .file
            ?.path,
        cold.path,
      );
      AppRestarter.navigatorKey.currentState!.pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      await tester.runAsync(() => intake.handle(Uri.file(warm.path)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        tester
            .widget<BackupImportScreen>(find.byType(BackupImportScreen))
            .file
            ?.path,
        warm.path,
      );
    });
  });

  group('platform declarations', () {
    test('Info.plist owns the .atlix type and copies on open', () {
      final plist = XmlDocument.parse(
        File('ios/Runner/Info.plist').readAsStringSync(),
      );
      final root = plist.rootElement.getElement('dict')!;
      XmlElement value(XmlElement dict, String key) {
        final kids = dict.childElements.toList();
        final i = kids.indexWhere(
          (e) => e.name.local == 'key' && e.innerText == key,
        );
        expect(i, isNonNegative, reason: key);
        return kids[i + 1];
      }

      List<String> strings(XmlElement a) =>
          a.childElements.map((e) => e.innerText).toList();

      final type = value(
        root,
        'UTExportedTypeDeclarations',
      ).childElements.single;
      expect(value(type, 'UTTypeIdentifier').innerText, BackupService.fileUti);
      expect(strings(value(type, 'UTTypeConformsTo')), contains('public.data'));
      final tags = value(type, 'UTTypeTagSpecification');
      expect(strings(value(tags, 'public.filename-extension')), ['atlix']);
      expect(
        strings(value(tags, 'public.mime-type')),
        containsAll([
          BackupService.fileMimeType,
          BackupService.legacyFileMimeType,
        ]),
      );

      final doc = value(root, 'CFBundleDocumentTypes').childElements.single;
      expect(strings(value(doc, 'LSItemContentTypes')), [
        BackupService.fileUti,
      ]);
      expect(value(doc, 'LSHandlerRank').innerText, 'Owner');
      expect(value(doc, 'CFBundleTypeName').innerText, isNotEmpty);
      expect(
        value(root, 'LSSupportsOpeningDocumentsInPlace').name.local,
        'false',
      );
      expect(value(root, 'UISupportsDocumentBrowser').name.local, 'false');
    });

    test('the Android manifest accepts .atlix files', () {
      final manifest = XmlDocument.parse(
        File('android/app/src/main/AndroidManifest.xml').readAsStringSync(),
      );
      String? attr(XmlElement e, String n) => e.getAttribute('android:$n');
      final filters = manifest.findAllElements('intent-filter').toList();
      List<XmlElement> withAction(String a) => filters
          .where(
            (f) => f
                .findElements('action')
                .any((e) => attr(e, 'name') == 'android.intent.action.$a'),
          )
          .toList();
      Set<String> data(XmlElement f, String n) => f
          .findElements('data')
          .map((e) => attr(e, n))
          .whereType<String>()
          .toSet();

      final views = withAction(
        'VIEW',
      ).where((f) => data(f, 'scheme').contains('content')).toList();
      expect(views, hasLength(3));
      for (final f in views) {
        expect(data(f, 'scheme'), {'content', 'file'});
      }
      expect(
        data(views[0], 'mimeType'),
        containsAll([
          BackupService.fileMimeType,
          BackupService.legacyFileMimeType,
          'application/octet-stream',
        ]),
      );
      expect(data(views[1], 'mimeType'), {'*/*'});
      expect(data(views[1], 'pathPattern'), contains(r'.*\\.atlix'));
      expect(data(views[2], 'mimeType'), isEmpty);
      expect(data(views[2], 'pathPattern'), contains(r'.*\\.atlix'));
      expect(
        data(withAction('SEND').single, 'mimeType'),
        contains(BackupService.fileMimeType),
      );
    });
  });
}
