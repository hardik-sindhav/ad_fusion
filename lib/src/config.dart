import 'types.dart';

/// Ad unit / placement IDs shared by every network config.
abstract class AdNetworkConfig {
  const AdNetworkConfig({
    required this.enabled,
    this.bannerId,
    this.interstitialId,
    this.rewardedId,
  });

  /// Set to `false` to keep the config but skip this network everywhere.
  final bool enabled;

  /// Banner ad unit / placement ID. `null` or empty = no banners from this network.
  final String? bannerId;

  /// Interstitial ad unit / placement ID.
  final String? interstitialId;

  /// Rewarded ad unit / placement ID.
  final String? rewardedId;

  AdNetwork get network;

  /// The ad unit for [format], or `null` if none is configured.
  String? unitIdFor(AdFormat format) {
    final id = switch (format) {
      AdFormat.banner => bannerId,
      AdFormat.interstitial => interstitialId,
      AdFormat.rewarded => rewardedId,
    };
    return (id == null || id.trim().isEmpty) ? null : id.trim();
  }

  /// Network specific values sent to native code.
  Map<String, Object?> toMap() => {
    'enabled': enabled,
    'bannerId': unitIdFor(AdFormat.banner),
    'interstitialId': unitIdFor(AdFormat.interstitial),
    'rewardedId': unitIdFor(AdFormat.rewarded),
  };
}

/// Google AdMob.
///
/// The AdMob **App ID** is not set here: it must be in your app's
/// `AndroidManifest.xml` (see the README).
class AdMobConfig extends AdNetworkConfig {
  const AdMobConfig({
    super.enabled = true,
    super.bannerId,
    super.interstitialId,
    super.rewardedId,
    this.testDeviceIds = const [],
  });

  /// Official Google test ad units. Safe to use during development.
  const AdMobConfig.test({super.enabled = true, this.testDeviceIds = const []})
    : super(
        bannerId: 'ca-app-pub-3940256099942544/9214589741',
        interstitialId: 'ca-app-pub-3940256099942544/1033173712',
        rewardedId: 'ca-app-pub-3940256099942544/5224354917',
      );

  /// Test device IDs (printed in logcat by the Google Mobile Ads SDK).
  final List<String> testDeviceIds;

  @override
  AdNetwork get network => AdNetwork.admob;

  @override
  Map<String, Object?> toMap() => {
    ...super.toMap(),
    'testDeviceIds': testDeviceIds,
  };
}

/// Meta Audience Network.
class MetaConfig extends AdNetworkConfig {
  const MetaConfig({
    super.enabled = true,
    super.bannerId,
    super.interstitialId,
    super.rewardedId,
    this.testMode = false,
    this.testDeviceHashes = const [],
  });

  /// Shows Meta test ads for your real placement IDs. Turn off for release.
  final bool testMode;

  /// Device hashes printed in logcat by the Audience Network SDK.
  final List<String> testDeviceHashes;

  @override
  AdNetwork get network => AdNetwork.meta;

  @override
  Map<String, Object?> toMap() => {
    ...super.toMap(),
    'testMode': testMode,
    'testDeviceHashes': testDeviceHashes,
  };
}

/// Unity Ads.
class UnityConfig extends AdNetworkConfig {
  const UnityConfig({
    required this.gameId,
    super.enabled = true,
    super.bannerId,
    super.interstitialId,
    super.rewardedId,
    this.testMode = false,
  });

  /// Android Game ID from the Unity dashboard.
  final String gameId;

  /// Shows Unity test ads. Turn off for release.
  final bool testMode;

  @override
  AdNetwork get network => AdNetwork.unity;

  @override
  Map<String, Object?> toMap() => {
    ...super.toMap(),
    'gameId': gameId.trim(),
    'testMode': testMode,
  };
}

/// Liftoff Monetize (formerly Vungle).
///
/// Test mode for Liftoff is switched on in the Liftoff dashboard
/// (per app, or per test device), not in code.
class LiftoffConfig extends AdNetworkConfig {
  const LiftoffConfig({
    required this.appId,
    super.enabled = true,
    super.bannerId,
    super.interstitialId,
    super.rewardedId,
  });

  /// App ID from the Liftoff Monetize dashboard.
  final String appId;

  @override
  AdNetwork get network => AdNetwork.liftoff;

  @override
  Map<String, Object?> toMap() => {...super.toMap(), 'appId': appId.trim()};
}

/// User privacy signals forwarded to every enabled network.
///
/// Leave a value `null` to not send that signal.
class AdFusionPrivacy {
  const AdFusionPrivacy({
    this.gdprConsent,
    this.ccpaDoNotSell,
    this.childDirected,
  });

  /// GDPR: `true` if the user consented to personalized ads.
  final bool? gdprConsent;

  /// CCPA/US privacy: `true` if the user opted out of the sale of their data.
  final bool? ccpaDoNotSell;

  /// COPPA / child-directed treatment.
  final bool? childDirected;

  Map<String, Object?> toMap() => {
    'gdprConsent': gdprConsent,
    'ccpaDoNotSell': ccpaDoNotSell,
    'childDirected': childDirected,
  };
}

/// Everything AdFusion needs. Pass it to [AdFusion.initialize].
///
/// A network takes part only if its config is non-null **and** `enabled`.
/// For a given format, a network is also skipped if it has no ad unit ID
/// for that format.
class AdFusionConfig {
  const AdFusionConfig({
    this.admob,
    this.meta,
    this.unity,
    this.liftoff,
    this.waterfall = kDefaultWaterfall,
    this.bannerWaterfall,
    this.interstitialWaterfall,
    this.rewardedWaterfall,
    this.loadTimeout = const Duration(seconds: 15),
    this.initTimeout = const Duration(seconds: 20),
    this.autoReload = true,
    this.privacy = const AdFusionPrivacy(),
    this.debugLogs = false,
  });

  final AdMobConfig? admob;
  final MetaConfig? meta;
  final UnityConfig? unity;
  final LiftoffConfig? liftoff;

  /// The fallback order used for every format, unless a per-format order is
  /// given. Default: AdMob → Liftoff → Meta → Unity.
  final List<AdNetwork> waterfall;

  /// Optional banner-only order.
  final List<AdNetwork>? bannerWaterfall;

  /// Optional interstitial-only order.
  final List<AdNetwork>? interstitialWaterfall;

  /// Optional rewarded-only order.
  final List<AdNetwork>? rewardedWaterfall;

  /// Maximum time to wait for one network before falling through to the next.
  final Duration loadTimeout;

  /// Maximum time [AdFusion.initialize] waits for the SDKs to start.
  final Duration initTimeout;

  /// Preload the next interstitial / rewarded ad after one is shown.
  final bool autoReload;

  final AdFusionPrivacy privacy;

  /// Print waterfall decisions with `debugPrint` and enable verbose native logs.
  final bool debugLogs;

  /// The config for [network], or `null` if it is absent or disabled.
  AdNetworkConfig? configFor(AdNetwork network) {
    final AdNetworkConfig? c = switch (network) {
      AdNetwork.admob => admob,
      AdNetwork.meta => meta,
      AdNetwork.unity => unity,
      AdNetwork.liftoff => liftoff,
    };
    return (c != null && c.enabled) ? c : null;
  }

  /// Enabled networks.
  List<AdNetwork> get enabledNetworks =>
      AdNetwork.values.where((n) => configFor(n) != null).toList();

  /// The order to try for [format]: the configured order with duplicates
  /// removed and disabled / unconfigured networks skipped.
  List<AdNetwork> orderFor(AdFormat format, {List<AdNetwork>? override}) {
    final base =
        override ??
        switch (format) {
          AdFormat.banner => bannerWaterfall,
          AdFormat.interstitial => interstitialWaterfall,
          AdFormat.rewarded => rewardedWaterfall,
        } ??
        waterfall;
    final seen = <AdNetwork>{};
    return [
      for (final n in base)
        if (seen.add(n) && configFor(n)?.unitIdFor(format) != null) n,
    ];
  }

  Map<String, Object?> toMap() => {
    'networks': {for (final n in enabledNetworks) n.id: configFor(n)!.toMap()},
    'privacy': privacy.toMap(),
    'debugLogs': debugLogs,
  };
}
