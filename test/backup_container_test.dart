import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:atlix/services/backup/backup_container.dart';
import 'package:flutter_test/flutter_test.dart';

// Ported from Bill's review of PR #23 (T1-T10), plus the KDF limits.
const _pass = 'correct horse battery staple';
const _fast = BackupKdfParams(memoryKiB: 64, iterations: 1, parallelism: 1);
const _cs = 1024;
const _full = _cs + 16;

void main() {
  late Directory root;

  setUp(() => root = Directory.systemTemp.createTempSync('atlix_container_'));
  tearDown(() => root.deleteSync(recursive: true));

  Future<(File, Uint8List, int)> enc(int plainLen, {String name = 'a'}) async {
    final plain = File('${root.path}/$name.plain')
      ..writeAsBytesSync(
        List.generate(plainLen, (i) => (i * 7 + name.codeUnitAt(0)) & 0xff),
      );
    final out = File('${root.path}/$name.atlix');
    await encryptBackupFile(
      plain: plain,
      out: out,
      passphrase: _pass,
      headerFields: {'createdAt': 'x'},
      params: _fast,
      chunkSize: _cs,
    );
    final b = out.readAsBytesSync();
    final hlen = ByteData.sublistView(b).getUint32(8);
    return (out, b, 12 + hlen);
  }

  File outFile() => File('${root.path}/out.zip');

  Future<Object?> dec(File f, [String pass = _pass]) async {
    try {
      await decryptBackupFile(file: f, out: outFile(), passphrase: pass);
      return null;
    } catch (e) {
      return e;
    }
  }

  Uint8List withHeader(Uint8List b, int h, Map<String, dynamic> j) {
    final body = utf8.encode(jsonEncode(j));
    final bd = ByteData(4)..setUint32(0, body.length);
    return Uint8List.fromList([
      ...b.sublist(0, 8),
      ...bd.buffer.asUint8List(),
      ...body,
      ...b.sublist(h),
    ]);
  }

  Map<String, dynamic> header(Uint8List b, int h) =>
      jsonDecode(utf8.decode(b.sublist(12, h))) as Map<String, dynamic>;

  test('round trip incl. exact multiple of chunk size and empty', () async {
    for (final n in [0, 1, _cs, 3 * _cs, 3 * _cs + 5]) {
      final (f, _, _) = await enc(n, name: 'n$n');
      expect(await dec(f), isNull, reason: 'len $n');
      expect(outFile().lengthSync(), n);
    }
  });

  test('dropping the final chunk is detected', () async {
    final (f, b, h) = await enc(3 * _cs + 5);
    f.writeAsBytesSync(b.sublist(0, h + 3 * _full));
    expect(await dec(f), isA<BackupCorruptException>());
    final (g, c, h2) = await enc(3 * _cs, name: 'm');
    g.writeAsBytesSync(c.sublist(0, h2 + 2 * _full));
    expect(await dec(g), isA<BackupCorruptException>());
  });

  test('reordered, duplicated and transplanted chunks are detected', () async {
    final (f, b, h) = await enc(3 * _cs + 5);
    final c0 = b.sublist(h, h + _full),
        c1 = b.sublist(h + _full, h + 2 * _full);
    f.writeAsBytesSync([
      ...b.sublist(0, h),
      ...c1,
      ...c0,
      ...b.sublist(h + 2 * _full),
    ]);
    expect(await dec(f), isA<BackupCorruptException>());
    f.writeAsBytesSync([
      ...b.sublist(0, h + 2 * _full),
      ...c1,
      ...b.sublist(h + 2 * _full),
    ]);
    expect(await dec(f), isA<BackupCorruptException>());
    final (_, b2, h2) = await enc(3 * _cs + 5, name: 'a');
    f.writeAsBytesSync(
      Uint8List.fromList(b)..setRange(
        h + _full,
        h + 2 * _full,
        b2.sublist(h2 + _full, h2 + 2 * _full),
      ),
    );
    expect(await dec(f), isA<BackupCorruptException>());
  });

  test('appended data is detected', () async {
    for (final extra in [1, 16, 17, _full]) {
      final (f, b, _) = await enc(3 * _cs + 5, name: 'e$extra');
      f.writeAsBytesSync([...b, ...List.filled(extra, 0x41)]);
      expect(await dec(f), isA<BackupCorruptException>(), reason: '+$extra');
    }
    final (g, c, _) = await enc(2 * _cs, name: 'x');
    g.writeAsBytesSync([...c, ...c.sublist(c.length - _full)]);
    expect(await dec(g), isA<BackupCorruptException>());
  });

  test('header tampering is detected', () async {
    final (f, b, h) = await enc(2 * _cs + 3);
    final base = header(b, h);
    Map<String, dynamic> edit(void Function(Map<String, dynamic>) fn) {
      final j = jsonDecode(jsonEncode(base)) as Map<String, dynamic>;
      fn(j);
      return j;
    }

    f.writeAsBytesSync(withHeader(b, h, edit((j) => j['createdAt'] = 'y')));
    expect(await dec(f), isA<BackupCorruptException>());
    f.writeAsBytesSync(
      withHeader(b, h, edit((j) => (j['cipher'] as Map)['chunkSize'] = 2048)),
    );
    expect(await dec(f), isA<BackupCorruptException>());
    f.writeAsBytesSync(withHeader(b, h, edit((j) => j['plaintextLength'] = 1)));
    expect(await dec(f), isA<BackupCorruptException>());
    f.writeAsBytesSync(
      withHeader(b, h, edit((j) => (j['kdf'] as Map)['iterations'] = 2)),
    );
    expect(await dec(f), isA<BackupWrongPassphraseException>());
    f.writeAsBytesSync(
      withHeader(
        b,
        h,
        edit((j) {
          final kc = base64Decode(j['keyCheck'] as String)..[0] ^= 1;
          j['keyCheck'] = base64Encode(kc);
        }),
      ),
    );
    expect(await dec(f), isA<BackupWrongPassphraseException>());
    f.writeAsBytesSync(Uint8List.fromList(b)..[7] = 0);
    expect(await dec(f), isA<BackupCorruptException>());
  });

  test('wrong passphrase and header-only file', () async {
    final (f, b, h) = await enc(100);
    expect(await dec(f, 'nope nope'), isA<BackupWrongPassphraseException>());
    f.writeAsBytesSync(b.sublist(0, h));
    expect(await dec(f), isA<BackupCorruptException>());
  });

  group('KDF limits on import', () {
    for (final c in <(String, void Function(Map<String, dynamic>))>[
      ('memory 1 GiB', (k) => k['memoryKiB'] = 1 << 20),
      ('memory over 64 MiB', (k) => k['memoryKiB'] = 65537),
      ('iterations over 4', (k) => k['iterations'] = 5),
      ('parallelism 0', (k) => k['parallelism'] = 0),
      ('salt of 15 bytes', (k) => k['salt'] = base64Encode(List.filled(15, 1))),
      ('salt of 17 bytes', (k) => k['salt'] = base64Encode(List.filled(17, 1))),
      ('hash length 32', (k) => k['hashLength'] = 32),
    ]) {
      test('rejects ${c.$1} without running Argon2', () async {
        final (f, b, h) = await enc(100);
        final j = header(b, h);
        c.$2(j['kdf'] as Map<String, dynamic>);
        f.writeAsBytesSync(withHeader(b, h, j));
        final sw = Stopwatch()..start();
        expect(await dec(f), isA<BackupCorruptException>());
        expect(sw.elapsed, lessThan(const Duration(seconds: 5)));
      });
    }

    test('a short key check is rejected', () async {
      final (f, b, h) = await enc(100);
      final j = header(b, h)..['keyCheck'] = base64Encode(List.filled(8, 1));
      f.writeAsBytesSync(withHeader(b, h, j));
      expect(await dec(f), isA<BackupCorruptException>());
    });

    test('the recommended parameters are within the limits', () {
      const r = BackupKdfParams.recommended;
      expect(r.memoryKiB, lessThanOrEqualTo(BackupContainer.maxKdfMemoryKiB));
      expect(r.iterations, lessThanOrEqualTo(BackupContainer.maxKdfIterations));
    });
  });

  test(
    'nonces unique per chunk; salt and base nonce fresh per export',
    () async {
      final base = List<int>.filled(12, 0xAB);
      final seen = <String>{};
      for (var i = 0; i < 70000; i++) {
        expect(seen.add(base64Encode(chunkNonce(base, i))), isTrue);
      }
      final (_, b1, h1) = await enc(10, name: 'p');
      final (_, b2, h2) = await enc(10, name: 'p');
      final j1 = header(b1, h1), j2 = header(b2, h2);
      expect(j1['kdf']['salt'] == j2['kdf']['salt'], isFalse);
      expect(j1['cipher']['nonce'] == j2['cipher']['nonce'], isFalse);
      expect(base64Decode(j1['kdf']['salt'] as String).length, 16);
    },
  );

  test('a failed decrypt leaves no partial plaintext behind', () async {
    final (f, b, _) = await enc(3 * _cs + 5);
    f.writeAsBytesSync(Uint8List.fromList(b)..[b.length - 3] ^= 1);
    final out = File('${root.path}/partial.zip');
    await expectLater(
      decryptBackupFile(file: f, out: out, passphrase: _pass),
      throwsA(isA<BackupCorruptException>()),
    );
    expect(out.existsSync(), isFalse);
  });

  test('hasMagic', () async {
    final (_, b, _) = await enc(10);
    expect(BackupContainer.hasMagic(b), isTrue);
    expect(BackupContainer.hasMagic(utf8.encode('<gpx/>')), isFalse);
    expect(BackupContainer.hasMagic(const [65, 84]), isFalse);
  });
}
