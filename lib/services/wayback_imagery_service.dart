import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:http/http.dart' as http;

/// Single archived satellite imagery release from Esri World Imagery Wayback.
class WaybackRelease {
  final int releaseNum;
  final String date; // YYYY-MM-DD
  final String title;
  final String tileUrl; // XYZ template with {z}/{y}/{x}

  const WaybackRelease({
    required this.releaseNum,
    required this.date,
    required this.title,
    required this.tileUrl,
  });

  Map<String, dynamic> toJson() => {
    'n': releaseNum,
    'd': date,
    't': title,
    'u': tileUrl,
  };

  factory WaybackRelease.fromJson(Map<String, dynamic> j) => WaybackRelease(
    releaseNum: (j['n'] as num).toInt(),
    date: j['d'] as String,
    title: (j['t'] as String?) ?? '',
    tileUrl: j['u'] as String,
  );
}

/// Pure config parser and Hive-cached loader for Esri World Imagery Wayback
/// historical satellite imagery (2014-present).
class WaybackImageryService {
  WaybackImageryService({http.Client? client})
    : _client = client ?? http.Client();

  static final WaybackImageryService instance = WaybackImageryService();

  static const String configUrl =
      'https://s3-us-west-2.amazonaws.com/config.maptiles.arcgis.com/waybackconfig.json';

  static const String sourceId = 'atlix-wayback-imagery-src';
  static const String layerId = 'atlix-wayback-imagery';
  static const String attribution =
      'Historical Imagery: Esri, Maxar, Earthstar Geographics (World Imagery Wayback)';

  static const double minZoom = 2.0;
  static const double maxZoom = 18.0;

  static const String _settingsBox = 'settings';
  static const String _cacheDataKey = 'wayback_releases_v1';
  static const String _cacheTimeKey = 'wayback_releases_ts_v1';
  static const Duration _cacheTtl = Duration(days: 7);
  static const Duration _requestTimeout = Duration(seconds: 12);

  final http.Client _client;
  List<WaybackRelease>? _memoryCache;

  /// Parses Esri's waybackconfig.json map into a list sorted oldest-to-newest
  /// so a date slider naturally moves left (2014) -> right (latest).
  static List<WaybackRelease> parseConfigJson(Map<String, dynamic> raw) {
    final dateRe = RegExp(r'(\d{4}-\d{2}-\d{2})');
    final out = <WaybackRelease>[];
    for (final entry in raw.entries) {
      final numId = int.tryParse(entry.key);
      if (numId == null) continue;
      final val = entry.value;
      if (val is! Map) continue;
      final title = val['itemTitle']?.toString() ?? '';
      final itemUrl = val['itemURL']?.toString() ?? '';
      final match = dateRe.firstMatch(title);
      if (match == null || itemUrl.isEmpty) continue;
      final tileUrl = itemUrl
          .replaceAll('{level}', '{z}')
          .replaceAll('{row}', '{y}')
          .replaceAll('{col}', '{x}');
      out.add(
        WaybackRelease(
          releaseNum: numId,
          date: match.group(1)!,
          title: title,
          tileUrl: tileUrl,
        ),
      );
    }
    out.sort((a, b) {
      final cmp = a.date.compareTo(b.date);
      return cmp != 0 ? cmp : a.releaseNum.compareTo(b.releaseNum);
    });
    return out;
  }

  /// Loads archived Wayback releases, preferring memory/Hive cache (7-day TTL)
  /// and falling back gracefully to stale cache if offline.
  Future<List<WaybackRelease>> loadReleases({bool forceRefresh = false}) async {
    if (!forceRefresh && _memoryCache != null && _memoryCache!.isNotEmpty) {
      return _memoryCache!;
    }

    List<WaybackRelease>? cached;
    bool cacheFresh = false;
    try {
      final box = Hive.isBoxOpen(_settingsBox)
          ? Hive.box(_settingsBox)
          : await Hive.openBox(_settingsBox);
      final rawStr = box.get(_cacheDataKey);
      final tsMs = box.get(_cacheTimeKey);
      if (rawStr is String && rawStr.isNotEmpty) {
        final decoded = jsonDecode(rawStr);
        if (decoded is List) {
          cached = decoded
              .whereType<Map>()
              .map(
                (m) => WaybackRelease.fromJson(Map<String, dynamic>.from(m)),
              )
              .toList();
          if (tsMs is int) {
            final age = DateTime.now().difference(
              DateTime.fromMillisecondsSinceEpoch(tsMs),
            );
            cacheFresh = age < _cacheTtl && cached.isNotEmpty;
          }
        }
      }
    } catch (e) {
      debugPrint('[Wayback] cache read failed: $e');
    }

    if (!forceRefresh && cacheFresh && cached != null) {
      _memoryCache = cached;
      return cached;
    }

    try {
      final resp = await _client
          .get(Uri.parse(configUrl))
          .timeout(_requestTimeout);
      if (resp.statusCode != 200) {
        throw Exception('HTTP ${resp.statusCode}');
      }
      final decoded = jsonDecode(resp.body);
      if (decoded is! Map<String, dynamic>) {
        throw Exception('Unexpected Wayback config format');
      }
      final releases = parseConfigJson(decoded);
      if (releases.isNotEmpty) {
        _memoryCache = releases;
        await _saveCache(releases);
        return releases;
      }
    } catch (e) {
      debugPrint('[Wayback] config fetch failed: $e');
      if (cached != null && cached.isNotEmpty) {
        _memoryCache = cached;
        return cached;
      }
      rethrow;
    }

    if (cached != null && cached.isNotEmpty) {
      _memoryCache = cached;
      return cached;
    }
    return const [];
  }

  Future<void> _saveCache(List<WaybackRelease> releases) async {
    try {
      final box = Hive.isBoxOpen(_settingsBox)
          ? Hive.box(_settingsBox)
          : await Hive.openBox(_settingsBox);
      await box.put(
        _cacheDataKey,
        jsonEncode(releases.map((r) => r.toJson()).toList()),
      );
      await box.put(_cacheTimeKey, DateTime.now().millisecondsSinceEpoch);
    } catch (e) {
      debugPrint('[Wayback] cache write failed: $e');
    }
  }
}
