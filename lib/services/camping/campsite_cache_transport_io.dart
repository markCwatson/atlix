import 'dart:async';
import 'dart:typed_data';
import 'dart:io';

import 'campsite_cache_transport.dart';

/// dart:io transport. [HttpClient.autoUncompress] is disabled so tile bodies
/// arrive as the gzip bytes the server hashed, which lets the app verify the
/// manifest sha256. The manifest is small and requested uncompressed.
Future<CampCacheHttpResponse> platformCampCacheGet(
  Uri uri, {
  Map<String, String> headers = const {},
  required Duration timeout,
}) async {
  final client = HttpClient()
    ..autoUncompress = false
    ..connectionTimeout = timeout;
  try {
    final req = await client.getUrl(uri).timeout(timeout);
    headers.forEach(req.headers.set);
    final resp = await req.close().timeout(timeout);
    final builder = await resp
        .fold<BytesBuilder>(
          BytesBuilder(copy: false),
          (b, chunk) => b..add(chunk),
        )
        .timeout(timeout);
    final h = <String, String>{};
    resp.headers.forEach((name, values) {
      h[name.toLowerCase()] = values.join(', ');
    });
    return CampCacheHttpResponse(
      statusCode: resp.statusCode,
      bodyBytes: builder.takeBytes(),
      headers: h,
    );
  } finally {
    client.close(force: true);
  }
}
