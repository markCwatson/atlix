import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:atlix/services/trail_pack_service.dart';
import 'package:flutter_test/flutter_test.dart';

const _indexJson = '''
{
  "version": 1,
  "packs": [
    {
      "id": "ca-pe",
      "name": "PEI Trails",
      "file": "ca-pe.pmtiles",
      "names_file": "ca-pe-names.json",
      "size": 0,
      "sha256": "abc",
      "bounds": [-64.41, 45.95, -62.06, 47.06]
    }
  ]
}
''';

const _namesJson =
    '[{"n":"Confederation Trail","t":"trail","s":"osm","r":"","m":273000,'
    '"lat":46.35,"lon":-63.3}]';

/// Serves the trail index and the names file; [namesStatus] controls the
/// names response and [namesHits] counts names requests.
class _FakeHttpOverrides extends HttpOverrides {
  int namesStatus = 200;
  int namesHits = 0;

  @override
  HttpClient createHttpClient(SecurityContext? context) => _FakeClient(this);
}

class _FakeClient implements HttpClient {
  _FakeClient(this.owner);
  final _FakeHttpOverrides owner;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _FakeRequest(owner, url);

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeRequest implements HttpClientRequest {
  _FakeRequest(this.owner, this.url);
  final _FakeHttpOverrides owner;
  final Uri url;

  @override
  bool followRedirects = true;
  @override
  int maxRedirects = 5;
  @override
  int contentLength = -1;
  @override
  bool persistentConnection = true;
  @override
  bool bufferOutput = true;

  @override
  Future<void> addStream(Stream<List<int>> stream) => stream.drain<void>();
  @override
  void add(List<int> data) {}

  @override
  HttpHeaders get headers => _FakeHeaders();

  @override
  Future<HttpClientResponse> close() async {
    final path = url.path;
    if (path.endsWith('trails-index.json')) {
      return _FakeResponse(200, utf8.encode(_indexJson));
    }
    if (path.endsWith('ca-pe-names.json')) {
      owner.namesHits++;
      if (owner.namesStatus != 200) {
        return _FakeResponse(owner.namesStatus, utf8.encode('nope'));
      }
      return _FakeResponse(200, utf8.encode(_namesJson));
    }
    return _FakeResponse(404, utf8.encode('missing'));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHeaders implements HttpHeaders {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeResponse extends Stream<List<int>> implements HttpClientResponse {
  _FakeResponse(this.statusCode, this.bytes);
  @override
  final int statusCode;
  final List<int> bytes;

  @override
  int get contentLength => bytes.length;

  @override
  HttpHeaders get headers => _FakeHeaders();

  @override
  bool get isRedirect => false;

  @override
  List<RedirectInfo> get redirects => const [];

  @override
  bool get persistentConnection => false;

  @override
  String get reasonPhrase => '';

  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream<List<int>>.value(bytes).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late Directory packs;
  late _FakeHttpOverrides fake;
  final svc = TrailPackService.instance;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('atlix_trail_names_');
    packs = Directory('${root.path}/trail_packs')..createSync();
    // An installed pack whose companion names file never arrived.
    File(
      'test/fixtures/land_tiny.pmtiles',
    ).copySync('${packs.path}/ca-pe.pmtiles');
    fake = _FakeHttpOverrides();
    HttpOverrides.global = fake;
    await svc.debugReset(dir: packs);
  });

  tearDown(() async {
    HttpOverrides.global = null;
    await svc.debugReset();
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  File namesFile() => File('${packs.path}/ca-pe-names.json');

  test('retries a missing trail-name index', () async {
    await svc.loadInstalled();
    expect(svc.isInstalled('ca-pe'), isTrue);
    // loadInstalled starts a background retry; let it finish.
    await svc.ensureAllNamesIndexes();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(svc.hasNamesIndex('ca-pe'), isTrue);
    expect(namesFile().existsSync(), isTrue);
    expect(File('${namesFile().path}.part').existsSync(), isFalse);
    expect(
      svc.allInstalledNamedTrails.map((e) => e.name),
      contains('Confederation Trail'),
    );
  });

  test(
    'a failed names fetch is not repeated within the retry window',
    () async {
      fake.namesStatus = 500;
      await svc.loadInstalled();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(svc.hasNamesIndex('ca-pe'), isFalse);

      final hitsAfterFailure = fake.namesHits;
      expect(hitsAfterFailure, greaterThan(0));
      expect(await svc.ensureNamesIndex('ca-pe'), isFalse);
      expect(fake.namesHits, hitsAfterFailure);
      expect(namesFile().existsSync(), isFalse);
    },
  );

  test(
    'a damaged trail-name index is left alone when the retry fails',
    () async {
      namesFile().writeAsStringSync('[{"n":"Confed');
      fake.namesStatus = 500;
      await svc.loadInstalled();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(svc.hasNamesIndex('ca-pe'), isFalse);
      expect(fake.namesHits, greaterThan(0));
      expect(namesFile().readAsStringSync(), '[{"n":"Confed');
    },
  );

  test('replaces a damaged trail-name index when the retry succeeds', () async {
    namesFile().writeAsStringSync('[{"n":"Confed');
    await svc.loadInstalled();
    await svc.ensureAllNamesIndexes();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(svc.hasNamesIndex('ca-pe'), isTrue);
    expect(namesFile().readAsStringSync(), _namesJson);
    expect(File('${namesFile().path}.part').existsSync(), isFalse);
  });

  test('replaces an empty trail-name index', () async {
    namesFile().writeAsStringSync('[]');
    await svc.loadInstalled();
    await svc.ensureAllNamesIndexes();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(svc.hasNamesIndex('ca-pe'), isTrue);
    expect(namesFile().readAsStringSync(), _namesJson);
  });

  test('listeners are notified when the names index arrives', () async {
    var notified = 0;
    void listener() => notified++;
    svc.revision.addListener(listener);
    await svc.loadInstalled();
    await svc.ensureAllNamesIndexes();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    svc.revision.removeListener(listener);
    expect(svc.hasNamesIndex('ca-pe'), isTrue);
    expect(notified, greaterThan(0));
  });
}
