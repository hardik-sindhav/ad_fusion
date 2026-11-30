import 'dart:async';

import 'package:ad_fusion/ad_fusion.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// A fake native side: decides per network whether a load succeeds.
class FakeNative {
  FakeNative(this.channel) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, _handle);
  }

  final MethodChannel channel;
  final List<MethodCall> calls = [];

  /// network id -> load succeeds?
  final Map<String, bool> fills = {};

  /// network ids whose load never answers (to test timeouts).
  final Set<String> hang = {};

  /// format -> network that has a cached ad.
  final Map<String, String> ready = {};

  List<String> get loadOrder => [
    for (final c in calls)
      if (c.method == 'load') (c.arguments as Map)['network'] as String,
  ];

  Future<Object?> _handle(MethodCall call) async {
    calls.add(call);
    final args = (call.arguments as Map?) ?? const {};
    switch (call.method) {
      case 'initialize':
        final networks = (args['networks'] as Map).keys;
        return {
          for (final n in networks) n: {'initialized': true, 'message': null},
        };
      case 'isReady':
        final format = args['format'] as String;
        final networks = (args['networks'] as List).cast<String>();
        final r = ready[format];
        return (r != null && networks.contains(r)) ? r : null;
      case 'load':
        final network = args['network'] as String;
        if (hang.contains(network)) return Completer<Object?>().future;
        if (fills[network] ?? false) {
          if (args['format'] != 'banner') {
            ready[args['format'] as String] = network;
          }
          return {'success': true, 'width': 320, 'height': 50};
        }
        return {'success': false, 'message': 'no fill', 'code': 3};
      case 'show':
        final format = args['format'] as String;
        final networks = (args['networks'] as List).cast<String>();
        final r = ready.remove(format);
        if (r == null || !networks.contains(r)) {
          return {'success': false, 'message': 'no $format ready'};
        }
        // Simulate the ad being shown and closed.
        scheduleMicrotask(() async {
          if (format == 'rewarded') {
            await sendEvent({
              'type': 'rewarded',
              'format': format,
              'network': r,
            });
          }
          await sendEvent({
            'type': 'dismissed',
            'format': format,
            'network': r,
          });
        });
        return {'success': true, 'network': r};
      case 'disposeBanner':
        return null;
    }
    return null;
  }

  Future<void> sendEvent(Map<String, Object?> args) async {
    final data = const StandardMethodCodec().encodeMethodCall(
      MethodCall('onAdEvent', args),
    );
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(channel.name, data, (_) {});
  }
}

AdFusionConfig allNetworks({
  List<AdNetwork> waterfall = kDefaultWaterfall,
  bool metaEnabled = true,
  Duration timeout = const Duration(seconds: 15),
}) => AdFusionConfig(
  waterfall: waterfall,
  loadTimeout: timeout,
  autoReload: false,
  admob: const AdMobConfig(
    bannerId: 'a-b',
    interstitialId: 'a-i',
    rewardedId: 'a-r',
  ),
  liftoff: const LiftoffConfig(
    appId: 'l',
    bannerId: 'l-b',
    interstitialId: 'l-i',
    rewardedId: 'l-r',
  ),
  meta: MetaConfig(
    enabled: metaEnabled,
    bannerId: 'm-b',
    interstitialId: 'm-i',
    rewardedId: 'm-r',
  ),
  unity: const UnityConfig(
    gameId: 'u',
    bannerId: 'u-b',
    interstitialId: 'u-i',
    rewardedId: 'u-r',
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeNative native;
  late AdFusion ads;

  setUp(() {
    const channel = MethodChannel('ad_fusion');
    native = FakeNative(channel);
    ads = AdFusion.resetForTesting(channel);
  });

  test('default order is AdMob → Liftoff → Meta → Unity', () async {
    await ads.initialize(allNetworks());
    expect(ads.waterfallFor(AdFormat.interstitial), [
      AdNetwork.admob,
      AdNetwork.liftoff,
      AdNetwork.meta,
      AdNetwork.unity,
    ]);
  });

  test('AdMob fails → Liftoff is tried next and fills', () async {
    await ads.initialize(allNetworks());
    native.fills.addAll({'admob': false, 'liftoff': true});

    final r = await ads.loadInterstitial();

    expect(r.isSuccess, isTrue);
    expect(r.network, AdNetwork.liftoff);
    expect(r.errors.single.network, AdNetwork.admob);
    expect(native.loadOrder, ['admob', 'liftoff']);
  });

  test('Meta fails → Unity is tried next', () async {
    await ads.initialize(allNetworks());
    native.fills.addAll({'unity': true});

    final r = await ads.loadRewarded();

    expect(r.network, AdNetwork.unity);
    expect(native.loadOrder, ['admob', 'liftoff', 'meta', 'unity']);
  });

  test('disabled network is skipped, order kept', () async {
    await ads.initialize(allNetworks(metaEnabled: false));
    native.fills.addAll({'unity': true});

    await ads.loadInterstitial();

    expect(native.loadOrder, ['admob', 'liftoff', 'unity']);
    final init = native.calls.firstWhere((c) => c.method == 'initialize');
    expect(
      ((init.arguments as Map)['networks'] as Map).containsKey('meta'),
      isFalse,
    );
  });

  test(
    'network without an ad unit for a format is skipped for that format',
    () async {
      await ads.initialize(
        const AdFusionConfig(
          autoReload: false,
          admob: AdMobConfig(interstitialId: 'a-i'), // no rewarded id
          unity: UnityConfig(gameId: 'u', rewardedId: 'u-r'),
        ),
      );
      native.fills['unity'] = true;

      final r = await ads.loadRewarded();

      expect(r.network, AdNetwork.unity);
      expect(native.loadOrder, ['unity']);
    },
  );

  test('all networks fail → failure with every error, in order', () async {
    await ads.initialize(allNetworks());
    final events = <AdEvent>[];
    final sub = ads.events.listen(events.add);

    final r = await ads.loadInterstitial();
    await Future<void>.delayed(Duration.zero);
    await sub.cancel();

    expect(r.isSuccess, isFalse);
    expect(r.errors.map((e) => e.network).toList(), [
      AdNetwork.admob,
      AdNetwork.liftoff,
      AdNetwork.meta,
      AdNetwork.unity,
    ]);
    expect(events.last.type, AdEventType.waterfallFailed);
  });

  test('custom waterfall order is respected', () async {
    await ads.initialize(
      allNetworks(
        waterfall: const [AdNetwork.unity, AdNetwork.meta, AdNetwork.admob],
      ),
    );
    native.fills['admob'] = true;

    await ads.loadInterstitial();

    expect(native.loadOrder, ['unity', 'meta', 'admob']);
  });

  test('a network that hangs times out and the next one is tried', () async {
    await ads.initialize(
      allNetworks(timeout: const Duration(milliseconds: 50)),
    );
    native.hang.add('admob');
    native.fills['liftoff'] = true;

    final r = await ads.loadInterstitial();

    expect(r.network, AdNetwork.liftoff);
    expect(r.errors.single.message, contains('timed out'));
  });

  test('already cached ad is reused without loading', () async {
    await ads.initialize(allNetworks());
    native.ready['interstitial'] = 'meta';

    final r = await ads.loadInterstitial();

    expect(r.network, AdNetwork.meta);
    expect(native.loadOrder, isEmpty);
  });

  test('concurrent loads share one waterfall', () async {
    await ads.initialize(allNetworks());
    native.fills['admob'] = true;

    final results = await Future.wait([
      ads.loadInterstitial(),
      ads.loadInterstitial(),
    ]);

    expect(results.every((r) => r.network == AdNetwork.admob), isTrue);
    expect(native.loadOrder, ['admob']);
  });

  test('showInterstitial loads if needed and completes on dismiss', () async {
    await ads.initialize(allNetworks());
    native.fills['meta'] = true;

    final r = await ads.showInterstitial();

    expect(r.shown, isTrue);
    expect(r.network, AdNetwork.meta);
  });

  test('showRewarded reports the reward', () async {
    await ads.initialize(allNetworks());
    native.fills['unity'] = true;
    AdNetwork? rewardedBy;

    final r = await ads.showRewarded(onRewarded: (n, _, _) => rewardedBy = n);

    expect(r.shown, isTrue);
    expect(r.rewarded, isTrue);
    expect(rewardedBy, AdNetwork.unity);
  });

  test(
    'show with nothing available returns a failure instead of throwing',
    () async {
      await ads.initialize(allNetworks());

      final r = await ads.showInterstitial();

      expect(r.shown, isFalse);
      expect(r.error, contains('no ad available'));
    },
  );

  test('banner falls through to the next network', () async {
    await ads.initialize(allNetworks());
    native.fills['meta'] = true;

    final b = await ads.loadBanner(availableWidth: 360);

    expect(b, isNotNull);
    expect(b!.network, AdNetwork.meta);
    expect(native.loadOrder, ['admob', 'liftoff', 'meta']);
  });

  test('loading before initialize throws a clear error', () {
    expect(() => ads.loadInterstitial(), throwsStateError);
  });
}
