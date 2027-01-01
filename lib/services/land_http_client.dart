import 'package:http/http.dart' as http;

import 'land_http_client_web.dart'
    if (dart.library.io) 'land_http_client_io.dart' as platform;

/// Client for live land services. Some government servers send response
/// headers such as "Cache-Control : no-cache", which Dart rejects.
http.Client createLandHttpClient() => platform.createPlatformLandHttpClient();

final RegExp _token = RegExp(r"^[A-Za-z0-9!#$%&'*+.^_`|~-]+$");

/// Whether [name] is a valid HTTP header field name (an RFC 9110 token).
bool isValidHttpHeaderName(String name) => _token.hasMatch(name);
