import 'package:flutter/foundation.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

/// AdMob reklamları (yalnızca ücretsiz kullanıcılara).
///
/// Yayından önce banner kimliği (`--dart-define=ADMOB_BANNER_ID=...`) ve
/// AndroidManifest'teki APPLICATION_ID gerçek AdMob kimlikleriyle
/// değiştirilmeli. Varsayılanlar Google'ın test kimlikleridir.
class AdsService {
  static const _testBannerId = 'ca-app-pub-3940256099942544/6300978111';
  static const bannerUnitId = String.fromEnvironment(
    'ADMOB_BANNER_ID',
    defaultValue: _testBannerId,
  );

  Future<bool>? _init;

  /// Bir kez başlatır; başarılıysa true.
  Future<bool> init() => _init ??= _doInit();

  Future<bool> _doInit() async {
    try {
      await MobileAds.instance.initialize();
      return true;
    } catch (e) {
      debugPrint('AdMob başlatılamadı: $e');
      return false;
    }
  }

  BannerAd createBanner({void Function()? onLoaded}) => BannerAd(
    size: AdSize.banner,
    adUnitId: bannerUnitId,
    request: const AdRequest(),
    listener: BannerAdListener(
      onAdLoaded: (_) => onLoaded?.call(),
      onAdFailedToLoad: (ad, _) => ad.dispose(),
    ),
  );
}
