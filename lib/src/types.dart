/// Ad networks supported by AdFusion.
enum AdNetwork {
  /// Google AdMob (Google Mobile Ads SDK).
  admob,

  /// Liftoff Monetize (formerly Vungle).
  liftoff,

  /// Meta Audience Network (Facebook).
  meta,

  /// Unity Ads.
  unity;

  /// The identifier used on the method channel.
  String get id => name;

  /// Human-readable name.
  String get displayName => switch (this) {
    AdNetwork.admob => 'AdMob',
    AdNetwork.liftoff => 'Liftoff (Vungle)',
    AdNetwork.meta => 'Meta Audience Network',
    AdNetwork.unity => 'Unity Ads',
  };

  /// Parses a channel identifier. Returns `null` if unknown.
  static AdNetwork? fromId(Object? id) {
    for (final n in AdNetwork.values) {
      if (n.name == id) return n;
    }
    return null;
  }
}

/// Ad formats supported by AdFusion.
enum AdFormat {
  banner,
  interstitial,
  rewarded;

  String get id => name;

  static AdFormat? fromId(Object? id) {
    for (final f in AdFormat.values) {
      if (f.name == id) return f;
    }
    return null;
  }
}

/// The default waterfall order: AdMob → Liftoff → Meta → Unity.
const List<AdNetwork> kDefaultWaterfall = [
  AdNetwork.admob,
  AdNetwork.liftoff,
  AdNetwork.meta,
  AdNetwork.unity,
];

/// Banner sizes. Each network maps the size to its closest native size.
enum AdFusionBannerSize {
  /// 320x50 standard banner (all networks).
  banner(320, 50),

  /// 320x100 large banner (AdMob). Other networks fall back to 320x50.
  largeBanner(320, 100),

  /// 300x250 medium rectangle / MREC (all networks).
  mediumRectangle(300, 250),

  /// 728x90 leaderboard, for tablets (all networks).
  leaderboard(728, 90),

  /// Anchored adaptive banner that fills the available width. AdMob picks
  /// the optimal height; other networks use a 50dp tall banner.
  adaptive(-1, -1);

  const AdFusionBannerSize(this.width, this.height);

  /// Width in dp (-1 = full available width).
  final int width;

  /// Height in dp (-1 = decided by the network).
  final int height;
}

/// One failed attempt inside a waterfall.
class AdNetworkError {
  const AdNetworkError({
    required this.network,
    required this.message,
    this.code,
  });

  final AdNetwork network;

  /// Native error code, when the network provides one.
  final int? code;
  final String message;

  @override
  String toString() =>
      '${network.name}: $message${code != null ? ' (code $code)' : ''}';
}

/// The result of running a load waterfall.
class AdLoadResult {
  const AdLoadResult._({
    required this.format,
    this.network,
    this.errors = const [],
  });

  const AdLoadResult.success(
    AdFormat format,
    AdNetwork network, {
    List<AdNetworkError> errors = const [],
  }) : this._(format: format, network: network, errors: errors);

  const AdLoadResult.failure(AdFormat format, List<AdNetworkError> errors)
    : this._(format: format, errors: errors);

  final AdFormat format;

  /// The network that filled the request, or `null` if every network failed.
  final AdNetwork? network;

  /// Errors from networks that were tried and failed (in waterfall order).
  final List<AdNetworkError> errors;

  bool get isSuccess => network != null;

  @override
  String toString() => isSuccess
      ? 'AdLoadResult(${format.name} loaded from ${network!.name}, '
            'failed before: $errors)'
      : 'AdLoadResult(${format.name} failed on all networks: $errors)';
}

/// The result of showing a full-screen ad.
class AdShowResult {
  const AdShowResult({
    required this.format,
    required this.shown,
    this.network,
    this.rewarded = false,
    this.rewardType,
    this.rewardAmount,
    this.error,
  });

  final AdFormat format;

  /// The network whose ad was shown.
  final AdNetwork? network;

  /// `true` if the ad was displayed and then closed by the user.
  final bool shown;

  /// For rewarded ads: `true` if the user earned the reward.
  final bool rewarded;

  /// Reward type (AdMob provides it; other networks report `null`).
  final String? rewardType;

  /// Reward amount (AdMob provides it; other networks report `null`).
  final int? rewardAmount;

  /// Why showing failed, when [shown] is `false`.
  final String? error;

  @override
  String toString() =>
      'AdShowResult(${format.name}, network: ${network?.name}, '
      'shown: $shown, rewarded: $rewarded'
      '${error != null ? ', error: $error' : ''})';
}

/// Native SDK initialization status for one network.
class AdNetworkStatus {
  const AdNetworkStatus({
    required this.network,
    required this.initialized,
    this.message,
  });

  final AdNetwork network;
  final bool initialized;
  final String? message;

  @override
  String toString() =>
      '${network.name}: ${initialized ? 'ready' : 'failed'}${message != null ? ' ($message)' : ''}';
}

/// Types of events emitted on [AdFusion.events].
enum AdEventType {
  loadStarted,
  loaded,
  failedToLoad,
  waterfallFailed,
  shown,
  impression,
  clicked,
  dismissed,
  failedToShow,
  rewarded;

  static AdEventType? fromId(Object? id) {
    for (final t in AdEventType.values) {
      if (t.name == id) return t;
    }
    return null;
  }
}

/// An ad lifecycle event.
class AdEvent {
  const AdEvent({
    required this.type,
    required this.format,
    this.network,
    this.message,
    this.code,
    this.bannerId,
    this.rewardType,
    this.rewardAmount,
  });

  final AdEventType type;
  final AdFormat format;
  final AdNetwork? network;
  final String? message;
  final int? code;

  /// Set for banner events.
  final int? bannerId;
  final String? rewardType;
  final int? rewardAmount;

  @override
  String toString() {
    final b = StringBuffer('${format.name}.${type.name}');
    if (network != null) b.write(' [${network!.name}]');
    if (message != null) b.write(' $message');
    if (code != null) b.write(' (code $code)');
    return b.toString();
  }
}
