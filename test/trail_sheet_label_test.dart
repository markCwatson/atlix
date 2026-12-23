import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:atlix/screens/map/map_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

/// Answers the Open-Meteo elevation request with a small profile
/// (110 m up to 120 m and back), so the sheet shows Climb and Elevation.
class _ElevationHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) => _FakeClient();
}

class _FakeClient implements HttpClient {
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _FakeRequest(url);

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeRequest implements HttpClientRequest {
  _FakeRequest(this.url);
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
    if (url.host == 'api.open-meteo.com' && url.path == '/v1/elevation') {
      final n = (url.queryParameters['latitude'] ?? '').split(',').length;
      final elevs = [for (var i = 0; i < n; i++) 110.0 + (i.isEven ? 0 : 10)];
      return _FakeResponse(200, utf8.encode(jsonEncode({'elevation': elevs})));
    }
    return _FakeResponse(404, utf8.encode('missing'));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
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

class _FakeHeaders implements HttpHeaders {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  testWidgets('trail sheet labels stay on one line at a 390 px phone width', (
    tester,
  ) async {
    final previous = HttpOverrides.current;
    HttpOverrides.global = _ElevationHttpOverrides();
    addTearDown(() => HttpOverrides.global = previous);

    // iPhone 16e logical size.
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    const info = TrailFeatureInfo(
      name: 'Whopper MTB Trails',
      highway: 'cycleway',
      lengthMeters: 10312,
      coordinates: [
        (44.6500, -63.6870),
        (44.6505, -63.6875),
        (44.651, -63.688),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          backgroundColor: Colors.grey[900],
          body: Align(
            alignment: Alignment.bottomCenter,
            child: TrailInfoSheet(
              info: info,
              onSearchTrails: () {},
              onDropWaypoint: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Climb'), findsOneWidget);
    expect(find.text('Elevation'), findsOneWidget);
    expect(
      find.text('Climb and elevation are for the tapped segment only.'),
      findsOneWidget,
    );
    expect(find.textContaining('(tapped segment)'), findsNothing);

    double lines(String label) {
      final rp = tester.renderObject<RenderParagraph>(find.text(label));
      return rp.size.height / rp.preferredLineHeight;
    }

    expect(lines('Type'), closeTo(1, 0.01));
    expect(lines('Climb'), closeTo(1, 0.01));
    expect(lines('Elevation'), closeTo(1, 0.01));
  });
}
