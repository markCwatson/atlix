import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

/// True when the map banner should be the fixed 320x50 [AdSize.banner].
///
/// In landscape the anchored adaptive banner grows tall (about 110 pt on an
/// iPhone 16e, roughly a third of the 390 pt height), so landscape uses the
/// slim standard banner instead. Portrait keeps the adaptive banner.
bool useFixedLandscapeBanner(Orientation orientation) =>
    orientation == Orientation.landscape;

/// Looks up the anchored adaptive banner size for a portrait width.
typedef AdaptiveBannerSizeLookup = Future<AdSize?> Function(int portraitWidth);

/// Starts loading [ad]. Defaults to [BannerAd.load].
typedef BannerAdLoad = Future<void> Function(BannerAd ad);

/// Disposes [ad]. Defaults to [BannerAd.dispose].
typedef BannerAdDispose = Future<void> Function(BannerAd ad);

Future<void> _defaultLoad(BannerAd ad) => ad.load();
Future<void> _defaultDispose(BannerAd ad) => ad.dispose();

Future<AdSize?> _defaultAdaptiveBannerSize(int width) =>
    AdSize.getAnchoredAdaptiveBannerAdSize(Orientation.portrait, width);

/// Owns the map screen's banner ad and keeps its size in step with the
/// screen orientation.
///
/// - Portrait loads the anchored adaptive banner for the screen width.
/// - Landscape loads the fixed 320x50 [AdSize.banner].
/// - When the orientation changes, the current ad is removed and disposed
///   and a new one is loaded at the size for the new orientation.
///
/// Loads are tracked with a sequence number, so a load that is still waiting
/// on the adaptive size lookup when the orientation changes again (or when
/// ads are turned off) is dropped instead of replacing the newer ad. Asking
/// for the same orientation twice does nothing, so repeated metrics changes
/// never start a second load.
class MapBannerAdController {
  MapBannerAdController({
    required this.adUnitId,
    required this.onChanged,
    AdaptiveBannerSizeLookup? adaptiveSizeLookup,
    BannerAdLoad? loadAd,
    BannerAdDispose? disposeAd,
  }) : _adaptiveSizeLookup = adaptiveSizeLookup ?? _defaultAdaptiveBannerSize,
       _loadAd = loadAd ?? _defaultLoad,
       _disposeAd = disposeAd ?? _defaultDispose;

  /// Read only when an ad is created, so platforms without ads (e.g. the
  /// Linux test host, where [AdService.bannerAdUnitId] throws) can still
  /// build the map screen.
  final String Function() adUnitId;

  /// Called whenever [ad] changes and the owner should rebuild.
  final VoidCallback onChanged;

  final AdaptiveBannerSizeLookup _adaptiveSizeLookup;
  final BannerAdLoad _loadAd;
  final BannerAdDispose _disposeAd;

  BannerAd? _ad;

  /// The current banner ad object (loading or loaded), or null.
  BannerAd? get ad => _ad;

  bool _adLoaded = false;

  /// The banner to show: the current ad once it has loaded, otherwise null.
  /// As before, the banner slot only appears after the ad has loaded.
  BannerAd? get visibleAd => _adLoaded ? _ad : null;

  bool _enabled = false;
  bool _disposed = false;

  /// Orientation the current (or in-flight) ad was requested for.
  Orientation? _requestedFor;
  Orientation? get requestedFor => _requestedFor;

  int _seq = 0;

  /// Ads removed from the tree but not yet disposed (disposed after the
  /// frame that unmounts their [AdWidget]).
  final List<BannerAd> _pendingDisposal = [];

  /// Allows ads (free-tier users). Does not load anything by itself.
  void enable() {
    if (_disposed) return;
    _enabled = true;
  }

  bool get enabled => _enabled;

  /// Loads the banner for [orientation] if ads are enabled and no ad has
  /// been requested for that orientation yet.
  ///
  /// [portraitWidth] is the screen width used for the portrait adaptive size.
  Future<void> sync({
    required Orientation orientation,
    required int portraitWidth,
  }) async {
    if (_disposed || !_enabled) return;
    if (_requestedFor == orientation) return;
    final landscape = useFixedLandscapeBanner(orientation);
    if (!landscape && portraitWidth <= 0) return;

    _requestedFor = orientation;
    final seq = ++_seq;

    // Take the old ad out of the tree before disposing it.
    _retireCurrentAd();

    final AdSize? size = landscape
        ? AdSize.banner
        : await _adaptiveSizeLookup(portraitWidth);

    // Superseded by a newer orientation, turned off, or disposed meanwhile.
    if (_disposed || !_enabled || seq != _seq) return;
    if (size == null) return;

    final String unitId;
    try {
      unitId = adUnitId();
    } on UnsupportedError {
      // No banner ad units on this platform (e.g. desktop); show no ad.
      return;
    }

    late final BannerAd ad;
    ad = BannerAd(
      adUnitId: unitId,
      size: size,
      request: const AdRequest(nonPersonalizedAds: true),
      listener: BannerAdListener(
        onAdLoaded: (loaded) {
          if (_disposed || !identical(_ad, loaded)) return;
          _adLoaded = true;
          onChanged();
        },
        onAdFailedToLoad: (failed, error) {
          final banner = failed as BannerAd;
          // A retired ad is disposed by its post-frame callback; don't
          // dispose it twice.
          if (_pendingDisposal.contains(banner)) return;
          if (_disposedAds.contains(banner)) return;
          _disposeOnce(banner);
          if (identical(_ad, banner)) {
            _ad = null;
            _adLoaded = false;
            if (!_disposed) onChanged();
          }
        },
      ),
    );
    _ad = ad;
    // load() must be called before the AdWidget is built.
    _loadAd(ad);
  }

  /// Turns ads off and disposes the banner (e.g. after a Pro purchase).
  /// A load still in flight is dropped when it completes.
  void disableAndDisposeAd() {
    _enabled = false;
    _seq++;
    _requestedFor = null;
    _retireCurrentAd();
  }

  void _retireCurrentAd() {
    final previous = _ad;
    if (previous == null) return;
    _ad = null;
    final wasVisible = _adLoaded;
    _adLoaded = false;
    if (wasVisible) onChanged();
    _pendingDisposal.add(previous);
    // Dispose after the next frame so the AdWidget showing it has been
    // unmounted first. If no frame is scheduled, make sure one happens.
    final binding = SchedulerBinding.instance;
    binding.addPostFrameCallback((_) {
      if (_pendingDisposal.remove(previous)) _disposeOnce(previous);
    });
    binding.ensureVisualUpdate();
  }

  final Set<BannerAd> _disposedAds = Set<BannerAd>.identity();

  void _disposeOnce(BannerAd ad) {
    if (_disposedAds.add(ad)) _disposeAd(ad);
  }

  void dispose() {
    _disposed = true;
    _enabled = false;
    _seq++;
    if (_ad != null) _disposeOnce(_ad!);
    _ad = null;
    _adLoaded = false;
    for (final ad in _pendingDisposal) {
      _disposeOnce(ad);
    }
    _pendingDisposal.clear();
  }
}
