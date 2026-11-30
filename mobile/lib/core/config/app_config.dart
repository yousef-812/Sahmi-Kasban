import 'package:flutter_riverpod/flutter_riverpod.dart';

class AppConfig {
  const AppConfig({
    required this.apiBaseUrl,
    this.apiFallbackUrl = '',
    required this.admobAndroidBannerId,
    required this.admobIosBannerId,
    required this.admobAndroidNativeId,
    required this.admobIosNativeId,
    required this.admobAndroidInterstitialId,
    required this.admobIosInterstitialId,
    required this.admobAndroidAppOpenId,
    required this.admobIosAppOpenId,
    required this.admobAndroidRewardedInterstitialId,
    required this.admobIosRewardedInterstitialId,
    this.appEnvironment = 'development',
    this.releasePlatform = 'android',
  });

  static const String googleTestPublisherId = '3940256099942544';

  final String apiBaseUrl;

  /// Optional secondary API origin used when the primary cannot be reached
  /// (connection failure) or answers 5xx on a read. Empty disables failover.
  final String apiFallbackUrl;
  final String admobAndroidBannerId;
  final String admobIosBannerId;
  final String admobAndroidNativeId;
  final String admobIosNativeId;
  final String admobAndroidInterstitialId;
  final String admobIosInterstitialId;
  final String admobAndroidAppOpenId;
  final String admobIosAppOpenId;
  final String admobAndroidRewardedInterstitialId;
  final String admobIosRewardedInterstitialId;
  final String appEnvironment;
  final String releasePlatform;

  bool get isProduction => appEnvironment.trim().toLowerCase() == 'production';

  /// Trimmed fallback origin, or null when failover is disabled.
  String? get apiFallbackUrlOrNull {
    final trimmed = apiFallbackUrl.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  void validateForRuntime() {
    if (!isProduction) {
      return;
    }
    final uri = Uri.tryParse(apiBaseUrl);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
      throw StateError(
        'Production builds require an absolute HTTPS API_BASE_URL.',
      );
    }
    final fallbackUrl = apiFallbackUrlOrNull;
    if (fallbackUrl != null) {
      final fallbackUri = Uri.tryParse(fallbackUrl);
      if (fallbackUri == null ||
          fallbackUri.scheme != 'https' ||
          fallbackUri.host.isEmpty) {
        throw StateError(
          'Production builds require an absolute HTTPS API_FALLBACK_URL when set.',
        );
      }
    }

    final normalizedPlatform = releasePlatform.trim().toLowerCase();
    final adUnitIds = switch (normalizedPlatform) {
      'android' => <String>[
        admobAndroidBannerId,
        admobAndroidNativeId,
        admobAndroidInterstitialId,
        admobAndroidAppOpenId,
        admobAndroidRewardedInterstitialId,
      ],
      'ios' => <String>[
        admobIosBannerId,
        admobIosNativeId,
        admobIosInterstitialId,
        admobIosAppOpenId,
        admobIosRewardedInterstitialId,
      ],
      _ => throw StateError(
        'Production builds require RELEASE_PLATFORM=android or ios.',
      ),
    };
    if (adUnitIds.any(
      (id) => id.trim().isEmpty || id.contains(googleTestPublisherId),
    )) {
      throw StateError(
        'Production builds require non-test AdMob ad unit IDs for the selected release platform.',
      );
    }
  }

  factory AppConfig.fromEnvironment() {
    const configuredUrl = String.fromEnvironment(
      'API_BASE_URL',
      defaultValue: 'http://10.0.2.2:8000',
    );
    const configuredFallbackUrl = String.fromEnvironment(
      'API_FALLBACK_URL',
      defaultValue: '',
    );
    const environment = String.fromEnvironment(
      'APP_ENV',
      defaultValue: 'development',
    );
    const configuredReleasePlatform = String.fromEnvironment(
      'RELEASE_PLATFORM',
      defaultValue: 'android',
    );
    const androidBannerId = String.fromEnvironment(
      'ADMOB_ANDROID_BANNER_ID',
      defaultValue: 'ca-app-pub-4624889874966809/2715711480',
    );
    const iosBannerId = String.fromEnvironment(
      'ADMOB_IOS_BANNER_ID',
      defaultValue: 'ca-app-pub-3940256099942544/2435281174',
    );
    const androidNativeId = String.fromEnvironment(
      'ADMOB_ANDROID_NATIVE_ID',
      defaultValue: 'ca-app-pub-4624889874966809/3665725872',
    );
    const iosNativeId = String.fromEnvironment(
      'ADMOB_IOS_NATIVE_ID',
      defaultValue: 'ca-app-pub-3940256099942544/3986624511',
    );
    const androidInterstitialId = String.fromEnvironment(
      'ADMOB_ANDROID_INTERSTITIAL_ID',
      defaultValue: 'ca-app-pub-4624889874966809/7776466476',
    );
    const iosInterstitialId = String.fromEnvironment(
      'ADMOB_IOS_INTERSTITIAL_ID',
      defaultValue: 'ca-app-pub-3940256099942544/4411468910',
    );
    const androidAppOpenId = String.fromEnvironment(
      'ADMOB_ANDROID_APP_OPEN_ID',
      defaultValue: 'ca-app-pub-4624889874966809/8718742008',
    );
    const iosAppOpenId = String.fromEnvironment(
      'ADMOB_IOS_APP_OPEN_ID',
      defaultValue: 'ca-app-pub-3940256099942544/5575463023',
    );
    const androidRewardedInterstitialId = String.fromEnvironment(
      'ADMOB_ANDROID_REWARDED_INTERSTITIAL_ID',
      defaultValue: 'ca-app-pub-4624889874966809/7604970887',
    );
    const iosRewardedInterstitialId = String.fromEnvironment(
      'ADMOB_IOS_REWARDED_INTERSTITIAL_ID',
      defaultValue: 'ca-app-pub-3940256099942544/6978759866',
    );
    const config = AppConfig(
      apiBaseUrl: configuredUrl,
      apiFallbackUrl: configuredFallbackUrl,
      admobAndroidBannerId: androidBannerId,
      admobIosBannerId: iosBannerId,
      admobAndroidNativeId: androidNativeId,
      admobIosNativeId: iosNativeId,
      admobAndroidInterstitialId: androidInterstitialId,
      admobIosInterstitialId: iosInterstitialId,
      admobAndroidAppOpenId: androidAppOpenId,
      admobIosAppOpenId: iosAppOpenId,
      admobAndroidRewardedInterstitialId: androidRewardedInterstitialId,
      admobIosRewardedInterstitialId: iosRewardedInterstitialId,
      appEnvironment: environment,
      releasePlatform: configuredReleasePlatform,
    );
    config.validateForRuntime();
    return config;
  }
}

final appConfigProvider = Provider<AppConfig>((ref) {
  return AppConfig.fromEnvironment();
});
