import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'astronomy_engine.dart';
import 'sgp4.dart';

/// One visible ISS pass over an observer's location.
class IssPass {
  final DateTime riseUtc;
  final double riseAzDeg;
  final DateTime maxUtc;
  final double maxElevationDeg;
  final double maxAzDeg;
  final DateTime setUtc;
  final double setAzDeg;

  const IssPass({
    required this.riseUtc,
    required this.riseAzDeg,
    required this.maxUtc,
    required this.maxElevationDeg,
    required this.maxAzDeg,
    required this.setUtc,
    required this.setAzDeg,
  });

  Duration get duration => setUtc.difference(riseUtc);
}

/// Fetches, caches, and predicts visible passes for the ISS (NORAD 25544).
///
/// Primary source: https://atlixoutdoors.com/api/sky/iss.tle (VPS daily cache).
/// Fallback source: https://celestrak.org/NORAD/elements/gp.php?CATNR=25544&FORMAT=TLE
class IssTleService {
  static const String primaryUrl = 'https://atlixoutdoors.com/api/sky/iss.tle';
  static const String fallbackUrl =
      'https://celestrak.org/NORAD/elements/gp.php?CATNR=25544&FORMAT=TLE';
  static const Duration cacheMaxAge = Duration(hours: 12);
  static const Duration timeout = Duration(seconds: 6);

  static final IssTleService instance = IssTleService();

  final http.Client? _client;
  final Future<Directory?> Function()? _cacheDirProvider;
  Tle? _memoryTle;
  DateTime? _memoryFetchedAt;

  IssTleService({
    http.Client? client,
    Future<Directory?> Function()? cacheDirProvider,
  }) : _client = client,
       _cacheDirProvider = cacheDirProvider;

  /// Returns a fresh or cached ISS TLE, trying primary VPS then CelesTrak,
  /// then falling back to the last persisted TLE if offline.
  Future<Tle?> getTle({bool forceRefresh = false}) async {
    final now = DateTime.now().toUtc();
    if (!forceRefresh &&
        _memoryTle != null &&
        _memoryFetchedAt != null &&
        now.difference(_memoryFetchedAt!) < cacheMaxAge) {
      return _memoryTle;
    }

    // Try local disk cache first if not expired
    final disk = await _readDiskCache();
    if (!forceRefresh &&
        disk != null &&
        now.difference(disk.fetchedAt) < cacheMaxAge) {
      _memoryTle = disk.tle;
      _memoryFetchedAt = disk.fetchedAt;
      return disk.tle;
    }

    // Try primary VPS, then CelesTrak fallback
    final fetched = await _fetchFromUrl(primaryUrl) ??
        await _fetchFromUrl(fallbackUrl);
    if (fetched != null) {
      _memoryTle = fetched;
      _memoryFetchedAt = now;
      await _writeDiskCache(fetched, now);
      return fetched;
    }

    // Offline fallback: return stale cached TLE if we have one (SGP4 still usable for a few days)
    return _memoryTle ?? disk?.tle;
  }

  Future<Tle?> _fetchFromUrl(String url) async {
    try {
      final uri = Uri.parse(url);
      final resp = await (_client != null ? _client.get(uri) : http.get(uri))
          .timeout(timeout);
      if (resp.statusCode != 200) return null;
      return Tle.parse(resp.body);
    } catch (e) {
      debugPrint('[IssTleService] fetch $url failed: $e');
      return null;
    }
  }

  Future<File?> _cacheFile() async {
    try {
      final dir = _cacheDirProvider != null
          ? await _cacheDirProvider()
          : await getApplicationSupportDirectory();
      if (dir == null) return null;
      return File('${dir.path}/iss_tle_cache.json');
    } catch (_) {
      return null;
    }
  }

  Future<({Tle tle, DateTime fetchedAt})?> _readDiskCache() async {
    try {
      final f = await _cacheFile();
      if (f == null || !await f.exists()) return null;
      final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      final tle = Tle.parse(j['raw'] as String);
      final fetchedAt = DateTime.tryParse(j['fetchedAt'] as String);
      if (tle == null || fetchedAt == null) return null;
      return (tle: tle, fetchedAt: fetchedAt.toUtc());
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeDiskCache(Tle tle, DateTime fetchedAt) async {
    try {
      final f = await _cacheFile();
      if (f == null) return;
      final raw = '${tle.name}\n${tle.line1}\n${tle.line2}';
      await f.writeAsString(jsonEncode({
        'raw': raw,
        'epochUtc': tle.epochUtc.toIso8601String(),
        'fetchedAt': fetchedAt.toUtc().toIso8601String(),
      }));
    } catch (_) {}
  }

  /// Predicts visible ISS passes over [days] nights starting from [startUtc].
  ///
  /// A pass counts as visible only when:
  /// 1. ISS is sunlit (!inEarthShadow),
  /// 2. Observer's sun altitude is below -6° (civil twilight or darker),
  /// 3. Pass reaches at least 10° elevation above the horizon.
  static List<IssPass> predictVisiblePasses({
    required Tle tle,
    required double latDeg,
    required double lonDeg,
    required DateTime startUtc,
    int days = 3,
    double minMaxElevationDeg = 10.0,
    int maxPasses = 5,
  }) {
    final prop = Sgp4Propagator(tle);
    final endUtc = startUtc.toUtc().add(Duration(days: days));
    final passes = <IssPass>[];

    // Coarse scan every 60s; when ISS is above horizon during dark sky & sunlit, refine at 10s
    var t = startUtc.toUtc();
    const coarseStep = Duration(seconds: 60);
    const fineStep = Duration(seconds: 10);

    bool isVisibleSample(DateTime utc, SatelliteLookAngles? la) {
      if (la == null || la.elevationDeg <= 0.0 || !la.sunlit) return false;
      final sunAlt = AstronomyEngine.bodyPosition(
        body: CelestialBody.sun,
        utc: utc,
        latDeg: latDeg,
        lonDeg: lonDeg,
        applyRefraction: false,
      ).horizontal.trueAltitudeDeg;
      return sunAlt < -6.0;
    }

    while (t.isBefore(endUtc) && passes.length < maxPasses) {
      final la = prop.lookAngles(utc: t, latDeg: latDeg, lonDeg: lonDeg);
      if (isVisibleSample(t, la)) {
        // Walk backwards to find exact visible start
        var passStart = t;
        var startAz = la!.azimuthDeg;
        while (passStart.isAfter(startUtc)) {
          final prev = passStart.subtract(fineStep);
          final prevLa = prop.lookAngles(utc: prev, latDeg: latDeg, lonDeg: lonDeg);
          if (!isVisibleSample(prev, prevLa)) break;
          passStart = prev;
          startAz = prevLa!.azimuthDeg;
        }

        // Walk forwards to track max elevation and visible end
        var cur = passStart;
        var maxEl = -90.0;
        var maxUtc = passStart;
        var maxAz = startAz;
        var endTime = passStart;
        var endAz = startAz;

        while (cur.isBefore(endUtc)) {
          final curLa = prop.lookAngles(utc: cur, latDeg: latDeg, lonDeg: lonDeg);
          if (!isVisibleSample(cur, curLa)) break;
          if (curLa!.elevationDeg > maxEl) {
            maxEl = curLa.elevationDeg;
            maxUtc = cur;
            maxAz = curLa.azimuthDeg;
          }
          endTime = cur;
          endAz = curLa.azimuthDeg;
          cur = cur.add(fineStep);
        }

        if (maxEl >= minMaxElevationDeg &&
            endTime.difference(passStart).inSeconds >= 30) {
          passes.add(IssPass(
            riseUtc: passStart,
            riseAzDeg: startAz,
            maxUtc: maxUtc,
            maxElevationDeg: maxEl,
            maxAzDeg: maxAz,
            setUtc: endTime,
            setAzDeg: endAz,
          ));
        }
        // Jump ahead past this orbit pass (~20 min)
        t = endTime.add(const Duration(minutes: 20));
      } else {
        t = t.add(coarseStep);
      }
    }

    return passes;
  }
}
