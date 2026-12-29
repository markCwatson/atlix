import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:cryptography/dart.dart';

/// Low-level `.atlix` container: plaintext header + chunked AES-256-GCM.
///
/// See docs/atlix-backup-format.md for the byte layout.
class BackupContainer {
  BackupContainer._();

  /// `ATLIX\0`
  static const magic = [0x41, 0x54, 0x4C, 0x49, 0x58, 0x00];

  /// Container (binary layout) version written for full backups.
  static const containerVersion = 1;

  /// Container version written for share files. Older builds refuse it
  /// instead of offering to Replace data with a partial share.
  static const shareContainerVersion = 2;

  /// Newest container version this build reads.
  static const maxContainerVersion = shareContainerVersion;

  /// Version of the header fields added for sharing and optional
  /// passphrases (`kind`, `itemTypes`, `passphraseProtected`).
  static const headerVersion = 2;

  static const kindBackup = 'backup';
  static const kindShare = 'share';

  /// Built-in key used when the user sets no passphrase. It is compiled into
  /// the app and never shown, so it only keeps casual snooping out: anyone
  /// with Atlix can open such a file.
  static const defaultKey = 'atlix-default-v1:7c1e94b2d05a4f6e8b3c2a9d71f04e56';

  /// Plaintext bytes per encrypted chunk.
  static const defaultChunkSize = 1024 * 1024;

  static const tagLength = 16;
  static const nonceLength = 12;
  static const saltLength = 16;
  static const keyCheckLength = 16;
  static const hashLength = 64;

  /// Upper bounds accepted from a file's header, so a crafted file can't make
  /// the pure-Dart KDF exhaust a low-end phone. This build writes 32 MiB / 3.
  static const maxKdfMemoryKiB = 65536;
  static const maxKdfIterations = 4;
  static const maxKdfParallelism = 4;
  static const maxHeaderJsonBytes = 64 * 1024;

  /// True when [bytes] start with the `ATLIX\0` magic.
  static bool hasMagic(List<int> bytes) {
    if (bytes.length < magic.length) return false;
    for (var i = 0; i < magic.length; i++) {
      if (bytes[i] != magic[i]) return false;
    }
    return true;
  }
}

/// Argon2id parameters. [recommended] runs in well under a second on a
/// mid-range phone (about 0.2-0.3 s on a desktop CPU in AOT Dart).
class BackupKdfParams {
  final int memoryKiB;
  final int iterations;
  final int parallelism;

  const BackupKdfParams({
    required this.memoryKiB,
    required this.iterations,
    required this.parallelism,
  });

  static const recommended = BackupKdfParams(
    memoryKiB: 32768,
    iterations: 3,
    parallelism: 1,
  );

  Map<String, dynamic> toJson(List<int> salt) => {
    'name': 'argon2id',
    'version': 19,
    'memoryKiB': memoryKiB,
    'iterations': iterations,
    'parallelism': parallelism,
    'hashLength': BackupContainer.hashLength,
    'salt': base64Encode(salt),
  };
}

/// Base class for every backup error. [message] is safe to show the user.
sealed class BackupException implements Exception {
  final String message;
  const BackupException(this.message);
  @override
  String toString() => '$runtimeType: $message';
}

class BackupNotAtlixFileException extends BackupException {
  const BackupNotAtlixFileException()
    : super("This file isn't an Atlix backup.");
}

class BackupWrongPassphraseException extends BackupException {
  const BackupWrongPassphraseException()
    : super(
        "That passphrase doesn't open this backup. Check it and try again.",
      );
}

class BackupCorruptException extends BackupException {
  const BackupCorruptException([String? detail])
    : super(
        detail ??
            "This backup is damaged or has been modified, so it can't be "
                'restored. Try exporting it again from the old device.',
      );
}

class BackupUnsupportedVersionException extends BackupException {
  const BackupUnsupportedVersionException()
    : super(
        'This backup was made by a newer version of Atlix. Update Atlix from '
        'the App Store or Google Play, then try again.',
      );
}

class BackupInsufficientSpaceException extends BackupException {
  const BackupInsufficientSpaceException()
    : super(
        "There isn't enough free storage on this phone. Free up some space "
        'and try again.',
      );
}

/// A restore failed and everything was put back as it was.
class BackupRestoreFailedException extends BackupException {
  const BackupRestoreFailedException()
    : super(
        "Couldn't restore the backup. Nothing on this phone was changed. "
        'Please try again.',
      );
}

/// Progress callback: [fraction] is 0-1, or null when unknown.
typedef BackupProgress = void Function(String stage, double? fraction);

/// The parsed plaintext header of a `.atlix` file.
class BackupHeader {
  final int containerVersion;
  final Map<String, dynamic> json;

  /// Exact header bytes (magic through end of JSON), used as AAD.
  final Uint8List bytes;

  BackupHeader(this.containerVersion, this.json, this.bytes);

  Map<String, dynamic> get kdf => (json['kdf'] as Map).cast<String, dynamic>();
  Map<String, dynamic> get cipher =>
      (json['cipher'] as Map).cast<String, dynamic>();
  bool get includesPhotos => json['includesPhotos'] == true;

  /// `backup` or `share`. Files from before sharing are backups.
  String get kind {
    final k = json['kind'];
    return k is String ? k : BackupContainer.kindBackup;
  }

  bool get isShare => kind == BackupContainer.kindShare;

  /// Domain ids a share file says it holds.
  List<String> get itemTypes {
    final t = json['itemTypes'];
    return t is List ? t.whereType<String>().toList() : const [];
  }

  /// Whether the exporter set a passphrase. Null for older files.
  bool? get passphraseProtected {
    final p = json['passphraseProtected'];
    return p is bool ? p : null;
  }

  int get headerVersion {
    final v = json['headerVersion'];
    return v is num ? v.toInt() : 1;
  }

  static Uint8List encode(
    Map<String, dynamic> json, {
    int version = BackupContainer.containerVersion,
  }) {
    final body = utf8.encode(jsonEncode(json));
    final out = BytesBuilder()
      ..add(BackupContainer.magic)
      ..add(_u16(version))
      ..add(_u32(body.length))
      ..add(body);
    return out.toBytes();
  }

  /// Reads and validates the header at the start of [raf]. Leaves the file
  /// position at the first ciphertext byte.
  static Future<BackupHeader> read(RandomAccessFile raf) async {
    final fixed = await raf.read(12);
    if (fixed.length < 12 || !BackupContainer.hasMagic(fixed)) {
      throw const BackupNotAtlixFileException();
    }
    final bd = ByteData.sublistView(fixed);
    final version = bd.getUint16(6);
    if (version > BackupContainer.maxContainerVersion) {
      throw const BackupUnsupportedVersionException();
    }
    if (version < 1) throw const BackupCorruptException();
    final len = bd.getUint32(8);
    if (len == 0 || len > BackupContainer.maxHeaderJsonBytes) {
      throw const BackupCorruptException();
    }
    final body = await raf.read(len);
    if (body.length != len) throw const BackupCorruptException();
    Map<String, dynamic> json;
    try {
      json = (jsonDecode(utf8.decode(body)) as Map).cast<String, dynamic>();
      (json['kdf'] as Map).cast<String, dynamic>();
      (json['cipher'] as Map).cast<String, dynamic>();
    } catch (_) {
      throw const BackupCorruptException();
    }
    final hv = json['headerVersion'];
    if (hv is num && hv > BackupContainer.headerVersion) {
      throw const BackupUnsupportedVersionException();
    }
    final kind = json['kind'];
    if (kind != null &&
        kind != BackupContainer.kindBackup &&
        kind != BackupContainer.kindShare) {
      throw const BackupUnsupportedVersionException();
    }
    return BackupHeader(version, json, Uint8List.fromList([...fixed, ...body]));
  }

  static List<int> _u16(int v) => [(v >> 8) & 0xff, v & 0xff];
  static List<int> _u32(int v) => [
    (v >> 24) & 0xff,
    (v >> 16) & 0xff,
    (v >> 8) & 0xff,
    v & 0xff,
  ];
}

/// Keys derived from a passphrase. Call [destroy] when done.
class DerivedKeys {
  final SecretKeyData encryptionKey;
  final List<int> keyCheck;
  DerivedKeys(this.encryptionKey, this.keyCheck);

  /// Best-effort wipe of the key bytes (Dart can't guarantee no copies).
  void destroy() => encryptionKey.destroy();
}

/// Argon2id gives 64 bytes. Bytes 0-31 are the AES key; bytes 32-63 feed the
/// key-check value (first 16 bytes of SHA-256("atlix-key-check-v1" || k2)),
/// which lets import tell a wrong passphrase apart from a damaged file.
Future<DerivedKeys> deriveBackupKeys({
  required String passphrase,
  required List<int> salt,
  required BackupKdfParams params,
}) async {
  final m = params.memoryKiB, t = params.iterations, p = params.parallelism;
  final saltCopy = List<int>.from(salt);
  // Pure-Dart Argon2id is CPU heavy: keep it off the UI isolate.
  final bytes = await Isolate.run(() async {
    final k = await DartArgon2id(
      parallelism: p,
      memory: m,
      iterations: t,
      hashLength: BackupContainer.hashLength,
    ).deriveKeyFromPassword(password: passphrase, nonce: saltCopy);
    final out = Uint8List.fromList(await k.extractBytes());
    if (k is SecretKeyData) k.destroy();
    return out;
  });
  final check = await Sha256().hash([
    ...utf8.encode('atlix-key-check-v1'),
    ...bytes.sublist(32, 64),
  ]);
  final keys = DerivedKeys(
    SecretKeyData(Uint8List.fromList(bytes.sublist(0, 32))),
    check.bytes.sublist(0, BackupContainer.keyCheckLength),
  );
  bytes.fillRange(0, bytes.length, 0);
  return keys;
}

List<int> randomBytes(int n) {
  final r = Random.secure();
  return List<int>.generate(n, (_) => r.nextInt(256));
}

/// Nonce for chunk [index]: the base nonce with its last 4 bytes XORed with
/// the big-endian chunk counter.
List<int> chunkNonce(List<int> base, int index) {
  final n = List<int>.from(base);
  n[8] ^= (index >> 24) & 0xff;
  n[9] ^= (index >> 16) & 0xff;
  n[10] ^= (index >> 8) & 0xff;
  n[11] ^= index & 0xff;
  return n;
}

/// AAD for chunk [index]: SHA-256(header bytes) || uint32 index || final flag.
List<int> chunkAad(List<int> headerHash, int index, bool last) => [
  ...headerHash,
  (index >> 24) & 0xff,
  (index >> 16) & 0xff,
  (index >> 8) & 0xff,
  index & 0xff,
  last ? 1 : 0,
];

bool _constEq(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var d = 0;
  for (var i = 0; i < a.length; i++) {
    d |= a[i] ^ b[i];
  }
  return d == 0;
}

/// Encrypts [plain] (a zip on disk) into [out] as a `.atlix` file, one chunk
/// at a time. [headerFields] is merged into the JSON header.
Future<void> encryptBackupFile({
  required File plain,
  required File out,
  required String passphrase,
  required Map<String, dynamic> headerFields,
  BackupKdfParams params = BackupKdfParams.recommended,
  int chunkSize = BackupContainer.defaultChunkSize,
  BackupProgress? onProgress,
  int version = BackupContainer.containerVersion,
}) async {
  final salt = randomBytes(BackupContainer.saltLength);
  final baseNonce = randomBytes(BackupContainer.nonceLength);
  onProgress?.call('key', null);
  final keys = await deriveBackupKeys(
    passphrase: passphrase,
    salt: salt,
    params: params,
  );
  final total = await plain.length();
  final chunks = total == 0 ? 1 : (total + chunkSize - 1) ~/ chunkSize;
  // The counter lives in 4 nonce bytes; unreachable at 1 MiB chunks (4 PiB).
  assert(chunks < (1 << 32), 'too many chunks for the nonce counter');
  final header = BackupHeader.encode({
    ...headerFields,
    'kdf': params.toJson(salt),
    'keyCheck': base64Encode(keys.keyCheck),
    'cipher': {
      'name': 'aes-256-gcm',
      'nonce': base64Encode(baseNonce),
      'chunkSize': chunkSize,
      'tagLength': BackupContainer.tagLength,
      'plaintextLength': total,
    },
  }, version: version);
  final headerHash = (await Sha256().hash(header)).bytes;
  final aes = AesGcm.with256bits();
  final src = await plain.open();
  final sink = await out.open(mode: FileMode.write);
  try {
    await sink.writeFrom(header);
    for (var i = 0; i < chunks; i++) {
      final data = await src.read(chunkSize);
      final box = await aes.encrypt(
        data,
        secretKey: keys.encryptionKey,
        nonce: chunkNonce(baseNonce, i),
        aad: chunkAad(headerHash, i, i == chunks - 1),
      );
      await sink.writeFrom(box.cipherText);
      await sink.writeFrom(box.mac.bytes);
      onProgress?.call('encrypt', (i + 1) / chunks);
    }
    await sink.flush();
  } finally {
    keys.destroy();
    await src.close();
    await sink.close();
  }
}

/// Reads just the header of [file] (no passphrase needed).
Future<BackupHeader> readBackupHeader(File file) async {
  final RandomAccessFile raf;
  try {
    raf = await file.open();
  } on FileSystemException {
    throw const BackupNotAtlixFileException();
  }
  try {
    return await BackupHeader.read(raf);
  } finally {
    await raf.close();
  }
}

/// Decrypts a `.atlix` file into [out] (the zip). Throws a [BackupException].
/// On any failure [out] is deleted, so no partial plaintext is left behind.
Future<BackupHeader> decryptBackupFile({
  required File file,
  required File out,
  required String passphrase,
  BackupProgress? onProgress,
}) async {
  final raf = await file.open();
  RandomAccessFile? sink;
  DerivedKeys? keys;
  var ok = false;
  try {
    final header = await BackupHeader.read(raf);
    final kdf = header.kdf;
    final cipher = header.cipher;
    if (kdf['name'] != 'argon2id' || cipher['name'] != 'aes-256-gcm') {
      throw const BackupUnsupportedVersionException();
    }
    final List<int> salt, baseNonce, keyCheck;
    final int memory, iterations, parallelism, chunkSize, hashLength;
    final int? plaintextLength;
    try {
      salt = base64Decode(kdf['salt'] as String);
      memory = (kdf['memoryKiB'] as num).toInt();
      iterations = (kdf['iterations'] as num).toInt();
      parallelism = (kdf['parallelism'] as num).toInt();
      hashLength =
          (kdf['hashLength'] as num?)?.toInt() ?? BackupContainer.hashLength;
      baseNonce = base64Decode(cipher['nonce'] as String);
      chunkSize = (cipher['chunkSize'] as num).toInt();
      plaintextLength = (cipher['plaintextLength'] as num?)?.toInt();
      keyCheck = base64Decode(header.json['keyCheck'] as String);
    } catch (_) {
      throw const BackupCorruptException();
    }
    if (memory < 8 ||
        memory > BackupContainer.maxKdfMemoryKiB ||
        iterations < 1 ||
        iterations > BackupContainer.maxKdfIterations ||
        parallelism < 1 ||
        parallelism > BackupContainer.maxKdfParallelism ||
        hashLength != BackupContainer.hashLength ||
        baseNonce.length != BackupContainer.nonceLength ||
        salt.length != BackupContainer.saltLength ||
        keyCheck.length != BackupContainer.keyCheckLength ||
        chunkSize < 1024 ||
        chunkSize > 64 * 1024 * 1024) {
      throw const BackupCorruptException();
    }
    onProgress?.call('key', null);
    keys = await deriveBackupKeys(
      passphrase: passphrase,
      salt: salt,
      params: BackupKdfParams(
        memoryKiB: memory,
        iterations: iterations,
        parallelism: parallelism,
      ),
    );
    if (!_constEq(keys.keyCheck, keyCheck)) {
      throw const BackupWrongPassphraseException();
    }
    final headerHash = (await Sha256().hash(header.bytes)).bytes;
    final aes = AesGcm.with256bits();
    final remaining = await raf.length() - await raf.position();
    final full = chunkSize + BackupContainer.tagLength;
    if (remaining < BackupContainer.tagLength) {
      throw const BackupCorruptException();
    }
    final chunks = (remaining + full - 1) ~/ full;
    sink = await out.open(mode: FileMode.write);
    var written = 0;
    for (var i = 0; i < chunks; i++) {
      final buf = await raf.read(full);
      if (buf.length < BackupContainer.tagLength) {
        throw const BackupCorruptException();
      }
      final ct = buf.sublist(0, buf.length - BackupContainer.tagLength);
      final tag = buf.sublist(buf.length - BackupContainer.tagLength);
      try {
        final plain = await aes.decrypt(
          SecretBox(ct, nonce: chunkNonce(baseNonce, i), mac: Mac(tag)),
          secretKey: keys.encryptionKey,
          aad: chunkAad(headerHash, i, i == chunks - 1),
        );
        await sink.writeFrom(plain);
        written += plain.length;
      } on SecretBoxAuthenticationError {
        throw const BackupCorruptException();
      }
      onProgress?.call('decrypt', (i + 1) / chunks);
    }
    if (plaintextLength != null && plaintextLength != written) {
      throw const BackupCorruptException();
    }
    await sink.flush();
    ok = true;
    return header;
  } on BackupException {
    rethrow;
  } catch (_) {
    // Platform AES errors and I/O problems surface as "damaged".
    throw const BackupCorruptException();
  } finally {
    keys?.destroy();
    await raf.close();
    await sink?.close();
    if (!ok) {
      try {
        if (await out.exists()) await out.delete();
      } catch (_) {}
    }
  }
}
