import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:atlix/services/land_http_client.dart';
import 'package:atlix/services/land_http_client_io.dart'
    show createCompatibleLandHttpClient;
import 'package:atlix/services/live_land_layers.dart';
import 'package:atlix/services/nl_crown_titles_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Redirects requests to a local raw socket server while recording them.
class _RedirectClient extends http.BaseClient {
  _RedirectClient(this.inner, this.port);
  final http.Client inner;
  final int port;
  final List<Uri> urls = [];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    urls.add(request.url);
    final uri = Uri(
      scheme: 'http',
      host: '127.0.0.1',
      port: port,
      path: request.url.path,
      query: request.url.hasQuery ? request.url.query : null,
    );
    return inner.send(
      http.Request(request.method, uri)..headers.addAll(request.headers),
    );
  }

  @override
  void close() {
    inner.close();
    super.close();
  }
}

class _RealHttpOverrides extends HttpOverrides {}

void main() {
  late ServerSocket server;
  late List<List<String>> requests;
  late String mode;

  const body =
      '{"type":"FeatureCollection","features":[{"type":"Feature",'
      '"properties":{"TITLENO":"12","TITLETYPE":"Issued - Grant"},'
      '"geometry":null}],'
      '"note":"Cache-Control : unchanged body"}';

  setUp(() async {
    HttpOverrides.global = _RealHttpOverrides();
    requests = [];
    mode = 'normal';
    server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((socket) {
      final buffer = <int>[];
      var handled = false;
      socket.listen((data) async {
        if (handled) return;
        buffer.addAll(data);
        final text = latin1.decode(buffer);
        if (!text.contains('\r\n\r\n')) return;
        handled = true;
        requests.add(text.split('\r\n'));
        final bytes = utf8.encode(body);
        final bad = switch (mode) {
          'invalid' => 'Bad(Header: x\r\n',
          'otherSpaced' => 'X-Other : value\r\n',
          'largeHeader' => 'X-Large: ${"x" * (70 * 1024)}\r\n',
          _ => '',
        };
        var head =
            'HTTP/1.1 200 OK\r\n'
            'Content-Type: application/json; charset=utf-8\r\n'
            'Cache-Control : no-cache \r\n$bad';
        List<int> payload;
        if (mode == 'chunked') {
          final compressed = gzip.encode(bytes);
          head += 'Transfer-Encoding: chunked\r\nContent-Encoding: gzip\r\n\r\n';
          payload = [
            ...ascii.encode('${compressed.length.toRadixString(16)}\r\n'),
            ...compressed,
            ...ascii.encode('\r\n0\r\n\r\n'),
          ];
        } else {
          head += 'Content-Length: ${bytes.length}\r\n\r\n';
          payload = bytes;
        }
        try {
          final response = [...latin1.encode(head), ...payload];
          if (mode == 'split') {
            for (var i = 0; i < response.length; i += 7) {
              final end = i + 7 < response.length ? i + 7 : response.length;
              socket.add(response.sublist(i, end));
              await socket.flush();
            }
          } else {
            socket.add(response);
            await socket.flush();
          }
          await socket.close();
        } catch (_) {
          socket.destroy();
        }
      }, onError: (_) => socket.destroy());
    });
  });

  tearDown(() async {
    await server.close();
    HttpOverrides.global = null;
  });

  Uri local() => Uri.parse('http://127.0.0.1:${server.port}/');

  void expectValidRequestHeaders() {
    expect(requests, isNotEmpty);
    for (final request in requests) {
      for (final line in request.skip(1)) {
        if (line.isEmpty) break;
        final colon = line.indexOf(':');
        expect(colon, greaterThan(0), reason: line);
        expect(
          isValidHttpHeaderName(line.substring(0, colon)),
          isTrue,
          reason: line,
        );
      }
    }
  }

  test('HTTP header names must be valid tokens', () {
    for (final name in ['Accept', 'User-Agent', 'content-type', 'X_Test.1']) {
      expect(isValidHttpHeaderName(name), isTrue, reason: name);
    }
    for (final name in [
      '',
      'Cache-Control ',
      ' Cache-Control',
      'User Agent',
      'Bad\tHeader',
      'Bad\r\nHeader',
      'Bad:Header',
      'Bad(Header',
    ]) {
      expect(isValidHttpHeaderName(name), isFalse, reason: name);
    }
  });

  test('standard Dart client rejects the NL response header', () async {
    final client = http.Client();
    addTearDown(client.close);
    await expectLater(
      client.get(local()),
      throwsA(
        isA<http.ClientException>().having(
          (e) => e.message,
          'message',
          contains('Invalid header field name, with 32'),
        ),
      ),
    );
  });

  for (final responseMode in ['normal', 'split', 'chunked']) {
    test('compatible client reads $responseMode response and keeps body', () async {
      mode = responseMode;
      final client = createCompatibleLandHttpClient(testEndpoint: local());
      addTearDown(client.close);
      for (var i = 0; i < 2; i++) {
        final response = await client.get(local());
        expect(response.statusCode, 200);
        expect(response.body, body);
        expect(response.headers['cache-control'], 'no-cache');
      }
      expectValidRequestHeaders();
    });
  }

  test('other invalid response header names are still rejected', () async {
    mode = 'invalid';
    final client = createCompatibleLandHttpClient(testEndpoint: local());
    addTearDown(client.close);
    await expectLater(
      client.get(local()),
      throwsA(isA<http.ClientException>()),
    );
  });

  test('NL viewport and point queries work with compatible client', () async {
    final client = _RedirectClient(
      createCompatibleLandHttpClient(testEndpoint: local()),
      server.port,
    );
    addTearDown(client.close);
    final service = NlCrownTitlesService(client: client);
    final geojson = await service.fetchViewport([-52.76, 47.54, -52.68, 47.60]);
    expect(geojson, isNotNull);
    final decoded = jsonDecode(geojson!) as Map;
    expect(
      (decoded['features'] as List).first['properties']['atlix_grant'],
      isTrue,
    );
    await service.queryPoint(47.56, -52.71);
    expect(client.urls, hasLength(2));
    expectValidRequestHeaders();
  });

  test('default land client keeps strict parsing for other hosts', () async {
    HttpOverrides.global = null;
    final client = createLandHttpClient();
    addTearDown(client.close);
    for (var i = 0; i < 2; i++) {
      await expectLater(
        client.get(local()),
        throwsA(
          isA<http.ClientException>().having(
            (e) => e.message,
            'message',
            contains('Invalid header field name, with 32'),
          ),
        ),
      );
    }
    expect(requests, hasLength(2));
    expectValidRequestHeaders();
  });

  test('other spaced response header names are still rejected', () async {
    mode = 'otherSpaced';
    final client = createCompatibleLandHttpClient(testEndpoint: local());
    addTearDown(client.close);
    await expectLater(
      client.get(local()),
      throwsA(isA<http.ClientException>()),
    );
  });

  for (final responseMode in ['normal', 'chunked']) {
    test('compatible client caps $responseMode response body', () async {
      mode = responseMode;
      final client = createCompatibleLandHttpClient(
        testEndpoint: local(),
        maxResponseBytes: 32,
      );
      addTearDown(client.close);
      await expectLater(
        client.get(local()),
        throwsA(
          isA<http.ClientException>().having(
            (e) => e.message,
            'message',
            contains('exceeds 32 bytes'),
          ),
        ),
      );
    });
  }

  test('compatible client rejects oversized response headers', () async {
    mode = 'largeHeader';
    final client = createCompatibleLandHttpClient(testEndpoint: local());
    addTearDown(client.close);
    await expectLater(
      client.get(local()),
      throwsA(
        isA<http.ClientException>().having(
          (e) => e.message,
          'message',
          isNot(contains('timed out')),
        ),
      ),
    );
  });

  test('compatible client enforces strict parsing on redirects', () async {
    final targetPort = server.port;
    final redirect = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(redirect.close);
    redirect.listen((socket) {
      socket.listen((_) async {
        try {
          socket.write(
            'HTTP/1.1 302 Found\r\n'
            'Location: http://127.0.0.1:$targetPort/\r\n'
            'Content-Length: 0\r\n\r\n',
          );
          await socket.flush();
          await socket.close();
        } catch (_) {
          socket.destroy();
        }
      }, onError: (_) => socket.destroy());
    });
    final uri = Uri.parse('http://127.0.0.1:${redirect.port}/');
    final client = createCompatibleLandHttpClient(testEndpoint: uri);
    addTearDown(client.close);
    await expectLater(
      client.get(uri),
      throwsA(
        isA<http.ClientException>().having(
          (e) => e.message,
          'message',
          contains('Invalid header field name, with 32'),
        ),
      ),
    );
    expect(requests, hasLength(1));
  });

  test('compatible client times out and closes stalled connections', () async {
    final stalled = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(stalled.close);
    final closed = Completer<void>();
    stalled.listen((socket) {
      socket.listen(
        (_) {},
        onDone: () {
          if (!closed.isCompleted) closed.complete();
          socket.destroy();
        },
        onError: (_) {
          if (!closed.isCompleted) closed.complete();
          socket.destroy();
        },
      );
    });
    final uri = Uri.parse('http://127.0.0.1:${stalled.port}/');
    final client = createCompatibleLandHttpClient(
      testEndpoint: uri,
      requestTimeout: const Duration(milliseconds: 300),
    );
    addTearDown(client.close);
    await expectLater(
      client.get(uri),
      throwsA(
        isA<http.ClientException>().having(
          (e) => e.message,
          'message',
          contains('timed out'),
        ),
      ),
    );
    await closed.future.timeout(const Duration(seconds: 3));
  });

  test('default land client rejects invalid outgoing header names', () async {
    HttpOverrides.global = null;
    final client = createLandHttpClient();
    addTearDown(client.close);
    await expectLater(
      client.get(local(), headers: {'Bad Header': 'x'}),
      throwsA(isA<http.ClientException>()),
    );
    expect(requests, isEmpty);
  });

  test('every live land request uses valid header names', () async {
    final captured = <http.BaseRequest>[];
    final client = MockClient((request) async {
      captured.add(request);
      return http.Response(
        '{"features":[],"results":[]}',
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);

    final nl = NlCrownTitlesService(client: client);
    await nl.fetchViewport([-52.76, 47.54, -52.68, 47.60]);
    await nl.queryPoint(47.56, -52.71);
    final nlCount = captured.length;
    expect(nlCount, 2);

    final live = LiveLandIdentifyService(client: client);
    final points = <(double, double)>[
      (44.6488, -63.5752), // Halifax, NS
      (45.9636, -66.6431), // Fredericton, NB
      (46.2382, -63.1311), // Charlottetown, PE
      (51.0447, -114.0719), // Calgary, AB
      (52.1332, -106.6700), // Saskatoon, SK
      (46.8139, -71.2080), // Quebec City
      (49.2827, -123.1207), // Vancouver, BC
      (60.7212, -135.0568), // Whitehorse, YT
      (62.4540, -114.3718), // Yellowknife, NT
      (63.7467, -68.5170), // Iqaluit, NU
    ];
    for (final p in points) {
      await live.identifyAt(p.$1, p.$2);
    }
    expect(captured.length, greaterThan(nlCount + 2));
    for (final request in captured) {
      for (final name in request.headers.keys) {
        expect(
          isValidHttpHeaderName(name),
          isTrue,
          reason: '$name in ${request.url}',
        );
      }
    }
  });
}
