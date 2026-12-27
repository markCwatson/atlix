import 'dart:typed_data';

import 'campsite_cache_transport_web.dart'
    if (dart.library.io) 'campsite_cache_transport_io.dart'
    as platform;

/// Raw HTTP response from the Atlix campsite cache.
class CampCacheHttpResponse {
  final int statusCode;
  final Uint8List bodyBytes;

  /// Response headers with lower-cased names.
  final Map<String, String> headers;

  CampCacheHttpResponse({
    required this.statusCode,
    required this.bodyBytes,
    this.headers = const {},
  });

  String? header(String name) => headers[name.toLowerCase()];
}

/// Performs a GET and returns the body bytes as delivered on the wire where
/// the platform allows it (see the io/web implementations).
typedef CampCacheGetter =
    Future<CampCacheHttpResponse> Function(
      Uri uri, {
      Map<String, String> headers,
      required Duration timeout,
    });

Future<CampCacheHttpResponse> defaultCampCacheGet(
  Uri uri, {
  Map<String, String> headers = const {},
  required Duration timeout,
}) => platform.platformCampCacheGet(uri, headers: headers, timeout: timeout);
