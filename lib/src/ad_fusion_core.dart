import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'config.dart';
import 'types.dart';

/// A banner that finished loading natively and is ready to be displayed.
class LoadedBanner {
  const LoadedBanner({
    required this.bannerId,
    required this.network,
    required this.width,
    required this.height,
  });

  final int bannerId;
  final AdNetwork network;

  /// Width in dp, or -1 when the banner fills the available width.
  final double width;

  /// Height in dp.
  final double height;
}

/// Entry point of the plugin.
///
/// ```dart
/// await AdFusion.instance.initialize(const AdFusionConfig(
///   admob: AdMobConfig.test(),
///   unity: UnityConfig(gameId: '1234567', interstitialId: 'Interstitial_Android'),
/// ));
/// await AdFusion.instance.loadInterstitial();
/// await AdFusion.instance.showInterstitial();
/// ```
class AdFusion {
  AdFusion._(this._channel) {
    _channel.setMethodCallHandler(_onNativeCall);
  }

  static const String channelName = 'ad_fusion';

  static AdFusion? _instance;

  /// The shared instance.
  static AdFusion get instance =>
      _instance ??= AdFusion._(const MethodChannel(channelName));

  /// Replaces [instance] with one using [channel]. For tests only.
  @visibleForTesting
  static AdFusion resetForTesting([
    MethodChannel channel = const MethodChannel(channelName),
  ]) {
    _instance?._dispose();
    return _instance = AdFusion._(channel);
  }

  final MethodChannel _channel;
  final StreamController<AdEvent> _events = StreamController.broadcast();

  AdFusionConfig? _config;
  Future<Map<AdNetwork, AdNetworkStatus>>? _initFuture;
  final Map<AdNetwork, AdNetworkStatus> _status = {};

  final Map<AdFormat, Future<AdLoadResult>> _loading = {};
  final Map<AdFormat, AdNetwork> _readyNetwork = {};
  final Map<AdFormat, _PendingShow> _showing = {};
  int _nextBannerId = 1;

  /// Stream of every ad lifecycle event (load, show, click, reward ...).
  Stream<AdEvent> get events => _events.stream;

  /// The active config, or `null` before [initialize].
  AdFusionConfig? get config => _config;

  /// Whether [initialize] has been called.
  bool get isInitialized => _config != null;

  /// Native SDK status per enabled network (filled by [initialize]).
  Map<AdNetwork, AdNetworkStatus> get networkStatus =>
      Map.unmodifiable(_status);

  /// Starts every enabled network SDK.
  ///
  /// Safe to call again with a new config (for example after the user changes
  /// consent): already-started SDKs are not restarted, but the waterfall,
  /// ad unit IDs and privacy flags are updated. A network that fails to start
  /// is retried automatically on its next load, and is skipped in the
  /// meantime by falling through to the next network.
  Future<Map<AdNetwork, AdNetworkStatus>> initialize(AdFusionConfig config) {
    _config = config;
    _readyNetwork.clear();
    final future = _doInitialize(config);
    _initFuture = future;
    return future;
  }

  Future<Map<AdNetwork, AdNetworkStatus>> _doInitialize(
    AdFusionConfig config,
  ) async {
    _log('initializing ${config.enabledNetworks.map((n) => n.name).toList()}');
    Map<Object?, Object?>? raw;
    try {
      raw = await _channel
          .invokeMapMethod<Object?, Object?>('initialize', config.toMap())
          .timeout(config.initTimeout);
    } on TimeoutException {
      _log(
        'initialization timed out after ${config.initTimeout}; '
        'networks will keep starting in the background',
      );
    } on PlatformException catch (e) {
      _log('initialization error: ${e.message}');
    } on MissingPluginException {
      _log('native plugin not available on this platform');
    }
    _status.clear();
    for (final n in config.enabledNetworks) {
      final entry = raw?[n.id];
      if (entry is Map) {
        _status[n] = AdNetworkStatus(
          network: n,
          initialized: entry['initialized'] == true,
          message: entry['message'] as String?,
        );
      } else {
        _status[n] = AdNetworkStatus(
          network: n,
          initialized: false,
          message: 'not initialized yet',
        );
      }
    }
    _log('status: ${_status.values.toList()}');
    return Map.unmodifiable(_status);
  }

  /// The networks that will be tried for [format], in order.
  List<AdNetwork> waterfallFor(AdFormat format, {List<AdNetwork>? override}) =>
      _requireConfig().orderFor(format, override: override);

  // ---------------------------------------------------------------------------
  // Interstitial & rewarded
  // ---------------------------------------------------------------------------

  /// Loads an interstitial, trying each network in waterfall order until one
  /// fills. Pass [waterfall] to override the order (e.g. `[AdNetwork.meta]`
  /// to test one network).
  Future<AdLoadResult> loadInterstitial({List<AdNetwork>? waterfall}) =>
      _loadFullscreen(AdFormat.interstitial, waterfall);

  /// Loads a rewarded ad using the waterfall. See [loadInterstitial].
  Future<AdLoadResult> loadRewarded({List<AdNetwork>? waterfall}) =>
      _loadFullscreen(AdFormat.rewarded, waterfall);

  /// Whether an interstitial is loaded and ready to show.
  Future<bool> isInterstitialReady() => _isReady(AdFormat.interstitial);

  /// Whether a rewarded ad is loaded and ready to show.
  Future<bool> isRewardedReady() => _isReady(AdFormat.rewarded);

  /// Shows an interstitial. The future completes when the ad is closed (or
  /// failed to show).
  ///
  /// If nothing is loaded and [loadIfNeeded] is true, the waterfall runs first.
  Future<AdShowResult> showInterstitial({bool loadIfNeeded = true}) {
    _requireConfig();
    return _showFullscreen(AdFormat.interstitial, loadIfNeeded, null);
  }

  /// Shows a rewarded ad. The future completes when the ad is closed;
  /// check [AdShowResult.rewarded] to know if the reward was earned.
  /// [onRewarded] fires as soon as the network reports the reward.
  Future<AdShowResult> showRewarded({
    bool loadIfNeeded = true,
    void Function(AdNetwork network, String? type, int? amount)? onRewarded,
  }) {
    _requireConfig();
    return _showFullscreen(AdFormat.rewarded, loadIfNeeded, onRewarded);
  }

  Future<AdLoadResult> _loadFullscreen(
    AdFormat format,
    List<AdNetwork>? override,
  ) {
    _requireConfig(); // throw synchronously when used before initialize()
    // Reuse an in-flight waterfall for the same format.
    final running = _loading[format];
    if (running != null && override == null) return running;
    final future = _runFullscreenWaterfall(format, override);
    if (override == null) {
      _loading[format] = future;
      future.whenComplete(() {
        if (identical(_loading[format], future)) _loading.remove(format);
      }).ignore();
    }
    return future;
  }

  Future<AdLoadResult> _runFullscreenWaterfall(
    AdFormat format,
    List<AdNetwork>? override,
  ) async {
    final config = _requireConfig();
    await _waitForInit();
    final order = config.orderFor(format, override: override);
    if (order.isEmpty) {
      return _waterfallFailed(
        format,
        const [],
        'no network has a ${format.name} ad unit configured',
      );
    }

    // Something already cached natively (e.g. a late fill)? Use it.
    final cached = await _readyIn(format, order);
    if (cached != null) {
      _readyNetwork[format] = cached;
      return AdLoadResult.success(format, cached);
    }

    final errors = <AdNetworkError>[];
    for (final network in order) {
      final unitId = config.configFor(network)!.unitIdFor(format)!;
      _emit(
        AdEvent(
          type: AdEventType.loadStarted,
          format: format,
          network: network,
        ),
      );
      _log('${format.name}: trying ${network.name}');
      final error = await _attemptLoad(config, {
        'format': format.id,
        'network': network.id,
        'unitId': unitId,
      }, network);
      if (error == null) {
        _readyNetwork[format] = network;
        _log('${format.name}: filled by ${network.name}');
        _emit(
          AdEvent(type: AdEventType.loaded, format: format, network: network),
        );
        return AdLoadResult.success(format, network, errors: errors);
      }
      errors.add(error);
      _log('${format.name}: ${network.name} failed (${error.message}), next');
      _emit(
        AdEvent(
          type: AdEventType.failedToLoad,
          format: format,
          network: network,
          message: error.message,
          code: error.code,
        ),
      );
    }
    return _waterfallFailed(format, errors, 'all networks failed');
  }

  AdLoadResult _waterfallFailed(
    AdFormat format,
    List<AdNetworkError> errors,
    String message,
  ) {
    _log('${format.name}: $message $errors');
    _emit(
      AdEvent(
        type: AdEventType.waterfallFailed,
        format: format,
        message: message,
      ),
    );
    return AdLoadResult.failure(format, errors);
  }

  /// Runs one native load. Returns `null` on success, or the error.
  Future<AdNetworkError?> _attemptLoad(
    AdFusionConfig config,
    Map<String, Object?> args,
    AdNetwork network, {
    void Function(Map<Object?, Object?> result)? onSuccess,
    VoidCallback? onTimeout,
  }) async {
    try {
      final result = await _channel
          .invokeMapMethod<Object?, Object?>('load', args)
          .timeout(config.loadTimeout);
      if (result != null && result['success'] == true) {
        onSuccess?.call(result);
        return null;
      }
      return AdNetworkError(
        network: network,
        code: (result?['code'] as num?)?.toInt(),
        message: (result?['message'] as String?) ?? 'no fill',
      );
    } on TimeoutException {
      onTimeout?.call();
      return AdNetworkError(
        network: network,
        message: 'timed out after ${config.loadTimeout.inSeconds}s',
      );
    } on PlatformException catch (e) {
      return AdNetworkError(
        network: network,
        code: int.tryParse(e.code),
        message: e.message ?? e.code,
      );
    } on MissingPluginException {
      return AdNetworkError(network: network, message: 'plugin not available');
    }
  }

  Future<AdNetwork?> _readyIn(AdFormat format, List<AdNetwork> order) async {
    if (order.isEmpty) return null;
    try {
      final id = await _channel.invokeMethod<String>('isReady', {
        'format': format.id,
        'networks': [for (final n in order) n.id],
      });
      return AdNetwork.fromId(id);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  Future<bool> _isReady(AdFormat format) async {
    if (_config == null) return false;
    return await _readyIn(format, _config!.orderFor(format)) != null;
  }

  Future<AdShowResult> _showFullscreen(
    AdFormat format,
    bool loadIfNeeded,
    void Function(AdNetwork, String?, int?)? onRewarded,
  ) async {
    final config = _requireConfig();
    if (_showing.containsKey(format)) {
      return AdShowResult(
        format: format,
        shown: false,
        error: 'a ${format.name} is already showing',
      );
    }

    var result = await _showOnce(config, format, onRewarded);
    // Nothing ready (or the cached ad expired): load and retry once.
    if (!result.shown && result.network == null && loadIfNeeded) {
      final load = await _loadFullscreen(format, null);
      if (load.isSuccess) {
        result = await _showOnce(config, format, onRewarded);
      } else {
        result = AdShowResult(
          format: format,
          shown: false,
          error: 'no ad available: ${load.errors.join('; ')}',
        );
      }
    }

    if (config.autoReload && _config != null) {
      // Preload the next one in the background.
      unawaited(_loadFullscreen(format, null));
    }
    return result;
  }

  Future<AdShowResult> _showOnce(
    AdFusionConfig config,
    AdFormat format,
    void Function(AdNetwork, String?, int?)? onRewarded,
  ) async {
    final order = config.orderFor(format);
    // Prefer the network that won the last waterfall, then the others.
    final preferred = _readyNetwork[format];
    final networks = [
      if (preferred != null && order.contains(preferred)) preferred,
      for (final n in order)
        if (n != preferred) n,
    ];
    if (networks.isEmpty) {
      return AdShowResult(
        format: format,
        shown: false,
        error: 'no network configured',
      );
    }

    final pending = _PendingShow(onRewarded);
    _showing[format] = pending;
    try {
      final res = await _channel.invokeMapMethod<Object?, Object?>('show', {
        'format': format.id,
        'networks': [for (final n in networks) n.id],
      });
      if (res == null || res['success'] != true) {
        _showing.remove(format);
        _readyNetwork.remove(format);
        return AdShowResult(
          format: format,
          shown: false,
          error: (res?['message'] as String?) ?? 'no ad ready',
        );
      }
      pending.network = AdNetwork.fromId(res['network']);
      _readyNetwork.remove(format);
    } on PlatformException catch (e) {
      _showing.remove(format);
      return AdShowResult(format: format, shown: false, error: e.message);
    } on MissingPluginException {
      _showing.remove(format);
      return AdShowResult(
        format: format,
        shown: false,
        error: 'plugin not available',
      );
    }
    final result = await pending.completer.future;
    _showing.remove(format);
    return result;
  }

  // ---------------------------------------------------------------------------
  // Banners (used by AdFusionBanner)
  // ---------------------------------------------------------------------------

  /// Loads a banner using the waterfall. Most apps should use the
  /// `AdFusionBanner` widget instead of calling this directly.
  ///
  /// [availableWidth] is the width in dp the banner may use (needed for
  /// adaptive banners). Returns `null` if every network failed.
  Future<LoadedBanner?> loadBanner({
    AdFusionBannerSize size = AdFusionBannerSize.adaptive,
    required double availableWidth,
    List<AdNetwork>? waterfall,
    void Function(AdLoadResult result)? onResult,
  }) async {
    final config = _requireConfig();
    await _waitForInit();
    final order = config.orderFor(AdFormat.banner, override: waterfall);
    final errors = <AdNetworkError>[];
    for (final network in order) {
      final bannerId = _nextBannerId++;
      LoadedBanner? loaded;
      _emit(
        AdEvent(
          type: AdEventType.loadStarted,
          format: AdFormat.banner,
          network: network,
          bannerId: bannerId,
        ),
      );
      _log('banner #$bannerId: trying ${network.name}');
      final error = await _attemptLoad(
        config,
        {
          'format': AdFormat.banner.id,
          'network': network.id,
          'unitId': config.configFor(network)!.unitIdFor(AdFormat.banner)!,
          'bannerId': bannerId,
          'size': size.name,
          'width': availableWidth.isFinite ? availableWidth.floor() : -1,
        },
        network,
        onSuccess: (r) => loaded = LoadedBanner(
          bannerId: bannerId,
          network: network,
          width: (r['width'] as num?)?.toDouble() ?? -1,
          height: (r['height'] as num?)?.toDouble() ?? 50,
        ),
        // A late fill for a request we gave up on must be destroyed natively.
        onTimeout: () => disposeBanner(bannerId),
      );
      if (error == null && loaded != null) {
        _log('banner #$bannerId: filled by ${network.name}');
        _emit(
          AdEvent(
            type: AdEventType.loaded,
            format: AdFormat.banner,
            network: network,
            bannerId: bannerId,
          ),
        );
        onResult?.call(
          AdLoadResult.success(AdFormat.banner, network, errors: errors),
        );
        return loaded;
      }
      final e =
          error ?? AdNetworkError(network: network, message: 'unknown error');
      errors.add(e);
      _log('banner #$bannerId: ${network.name} failed (${e.message}), next');
      _emit(
        AdEvent(
          type: AdEventType.failedToLoad,
          format: AdFormat.banner,
          network: network,
          bannerId: bannerId,
          message: e.message,
          code: e.code,
        ),
      );
    }
    final failure = _waterfallFailed(
      AdFormat.banner,
      errors,
      order.isEmpty
          ? 'no network has a banner ad unit configured'
          : 'all networks failed',
    );
    onResult?.call(failure);
    return null;
  }

  /// Destroys a native banner created by [loadBanner].
  Future<void> disposeBanner(int bannerId) async {
    try {
      await _channel.invokeMethod<void>('disposeBanner', {
        'bannerId': bannerId,
      });
    } on PlatformException catch (e) {
      _log('disposeBanner failed: ${e.message}');
    } on MissingPluginException {
      // Nothing to dispose.
    }
  }

  // ---------------------------------------------------------------------------
  // Native → Dart
  // ---------------------------------------------------------------------------

  Future<Object?> _onNativeCall(MethodCall call) async {
    if (call.method != 'onAdEvent') return null;
    final args = call.arguments;
    if (args is! Map) return null;
    final type = AdEventType.fromId(args['type']);
    final format = AdFormat.fromId(args['format']);
    if (type == null || format == null) return null;
    final event = AdEvent(
      type: type,
      format: format,
      network: AdNetwork.fromId(args['network']),
      message: args['message'] as String?,
      code: (args['code'] as num?)?.toInt(),
      bannerId: (args['bannerId'] as num?)?.toInt(),
      rewardType: args['rewardType'] as String?,
      rewardAmount: (args['rewardAmount'] as num?)?.toInt(),
    );
    _emit(event);
    _handleShowEvent(event);
    return null;
  }

  void _handleShowEvent(AdEvent e) {
    if (e.format == AdFormat.banner) return;
    final pending = _showing[e.format];
    if (pending == null || pending.completer.isCompleted) return;
    final network = pending.network ?? e.network;
    switch (e.type) {
      case AdEventType.rewarded:
        if (!pending.rewarded) {
          pending.rewarded = true;
          pending.rewardType = e.rewardType;
          pending.rewardAmount = e.rewardAmount;
          if (network != null) {
            pending.onRewarded?.call(network, e.rewardType, e.rewardAmount);
          }
        }
      case AdEventType.dismissed:
        pending.completer.complete(
          AdShowResult(
            format: e.format,
            network: network,
            shown: true,
            rewarded: pending.rewarded,
            rewardType: pending.rewardType,
            rewardAmount: pending.rewardAmount,
          ),
        );
      case AdEventType.failedToShow:
        pending.completer.complete(
          AdShowResult(
            format: e.format,
            network: network,
            shown: false,
            rewarded: pending.rewarded,
            error: e.message ?? 'failed to show',
          ),
        );
      default:
        break;
    }
  }

  // ---------------------------------------------------------------------------

  AdFusionConfig _requireConfig() {
    final c = _config;
    if (c == null) {
      throw StateError(
        'Call AdFusion.instance.initialize(...) before loading ads.',
      );
    }
    return c;
  }

  Future<void> _waitForInit() async {
    final f = _initFuture;
    if (f != null) await f;
  }

  void _emit(AdEvent e) {
    if (!_events.isClosed) _events.add(e);
  }

  void _log(String message) {
    if (_config?.debugLogs ?? false) debugPrint('[AdFusion] $message');
  }

  void _dispose() {
    _channel.setMethodCallHandler(null);
    for (final p in _showing.values) {
      if (!p.completer.isCompleted) {
        p.completer.complete(
          AdShowResult(
            format: AdFormat.interstitial,
            shown: false,
            error: 'disposed',
          ),
        );
      }
    }
    _events.close();
  }
}

class _PendingShow {
  _PendingShow(this.onRewarded);

  final void Function(AdNetwork, String?, int?)? onRewarded;
  final Completer<AdShowResult> completer = Completer();
  AdNetwork? network;
  bool rewarded = false;
  String? rewardType;
  int? rewardAmount;
}
