import 'package:http/http.dart' as http;

import 'campsite_cache_transport.dart';

/// Web transport. Browsers transparently decompress gzip responses and do not
/// expose the compressed bytes, so tiles usually arrive as plain JSON and the
/// sha256 (computed over the gzip bytes) cannot be checked. The cache service
/// then relies on HTTPS plus the record count.
Future<CampCacheHttpResponse> platformCampCacheGet(
  Uri uri, {
  Map<String, String> headers = const {},
  required Duration timeout,
}) async {
  final client = http.Client();
  try {
    final resp = await client.get(uri, headers: headers).timeout(timeout);
    return CampCacheHttpResponse(
      statusCode: resp.statusCode,
      bodyBytes: resp.bodyBytes,
      headers: {
        for (final e in resp.headers.entries) e.key.toLowerCase(): e.value,
      },
    );
  } finally {
    client.close();
  }
}
