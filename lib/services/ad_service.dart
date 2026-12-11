import 'dart:io';

import 'package:flutter/foundation.dart';

/// Centralises AdMob ad-unit IDs.
///
/// Debug / simulator builds automatically use Google's test ad unit IDs.
/// Release builds use the real Atlix Outdoors ad unit IDs.
class AdService {
  // ── Banner ────────────────────────────────────────────────────────────
  static String get bannerAdUnitId {
    if (Platform.isIOS) {
      return kReleaseMode
          ? 'ca-app-pub-8357274860394786/3355400651' // real
          : 'ca-app-pub-3940256099942544/2435281174'; // test
    }
    if (Platform.isAndroid) {
      return kReleaseMode
          ? 'ca-app-pub-8357274860394786/6548996709' // real
          : 'ca-app-pub-3940256099942544/6300978111'; // test
    }
    throw UnsupportedError('Unsupported platform');
  }
}
