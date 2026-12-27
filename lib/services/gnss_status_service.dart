import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Satellite status from Android's GnssStatus (MainActivity registers the
/// callback only while someone listens). iOS has no public API for satellite
/// counts, so this is never started there and the HUD hides the SAT row.
class GnssStatusService {
  GnssStatusService._();

  static final GnssStatusService instance = GnssStatusService._();

  static const EventChannel _channel = EventChannel(
    'dev.markcwatson.atlix/gnss_status',
  );

  /// Overridable for tests.
  @visibleForTesting
  static bool? debugIsAndroid;

  static bool get isSupported =>
      debugIsAndroid ??
      (!kIsWeb && defaultTargetPlatform == TargetPlatform.android);

  final ValueNotifier<GnssSnapshot?> status = ValueNotifier<GnssSnapshot?>(
    null,
  );

  StreamSubscription<dynamic>? _sub;
  int _listeners = 0;

  /// Starts the native callback for one consumer. Pair with [release].
  void acquire() {
    if (!isSupported) return;
    _listeners++;
    if (_sub != null) return;
    try {
      _sub = _channel.receiveBroadcastStream().listen(
        (event) {
          status.value = GnssSnapshot.fromEvent(event);
        },
        onError: (Object e) {
          debugPrint('[GnssStatus] $e');
          status.value = null;
        },
      );
    } catch (e) {
      debugPrint('[GnssStatus] unavailable: $e');
    }
  }

  void release() {
    if (!isSupported || _listeners == 0) return;
    _listeners--;
    if (_listeners > 0) return;
    _sub?.cancel();
    _sub = null;
    status.value = null;
  }
}

@immutable
class GnssSnapshot {
  /// Satellites the receiver can see.
  final int inView;

  /// Satellites used in the current fix.
  final int usedInFix;

  /// Mean carrier-to-noise density (dB-Hz) of satellites used in the fix,
  /// or of all visible ones when none is used yet.
  final double? avgCn0;

  const GnssSnapshot({
    required this.inView,
    required this.usedInFix,
    this.avgCn0,
  });

  static GnssSnapshot? fromEvent(Object? event) {
    if (event is! Map) return null;
    final inView = (event['inView'] as num?)?.toInt();
    final used = (event['used'] as num?)?.toInt();
    if (inView == null || used == null) return null;
    final cn0 = (event['avgCn0'] as num?)?.toDouble();
    return GnssSnapshot(
      inView: inView,
      usedInFix: used,
      avgCn0: cn0 != null && cn0 > 0 ? cn0 : null,
    );
  }
}
