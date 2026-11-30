import 'dart:async';

import 'package:ad_fusion/ad_fusion.dart';
import 'package:flutter/material.dart';

import 'ad_ids.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const DemoApp());
}

class DemoApp extends StatelessWidget {
  const DemoApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'AdFusion Demo',
      theme: ThemeData(colorSchemeSeed: Colors.indigo, useMaterial3: true),
      home: const DemoPage(),
    );
  }
}

class DemoPage extends StatefulWidget {
  const DemoPage({super.key});

  @override
  State<DemoPage> createState() => _DemoPageState();
}

class _DemoPageState extends State<DemoPage> {
  final _ads = AdFusion.instance;
  final _log = <String>[];
  StreamSubscription<AdEvent>? _sub;

  // Demo switches.
  final Map<AdNetwork, bool> _enabled = {
    for (final n in AdNetwork.values) n: true,
  };
  bool _simulateAdmobFailure = false;
  AdNetwork? _onlyNetwork; // null = full waterfall
  AdFusionBannerSize _bannerSize = AdFusionBannerSize.adaptive;
  int _bannerKey = 0;

  bool _initializing = false;
  int _coins = 0;

  @override
  void initState() {
    super.initState();
    _sub = _ads.events.listen((e) => _addLog(e.toString()));
    _initialize();
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  void _addLog(String line) {
    if (!mounted) return;
    final t = TimeOfDay.now().format(context);
    setState(() {
      _log.insert(0, '$t  $line');
      if (_log.length > 200) _log.removeLast();
    });
  }

  AdFusionConfig _buildConfig() {
    bool on(AdNetwork n) => _enabled[n]!;
    return AdFusionConfig(
      // Default order: AdMob → Liftoff → Meta → Unity.
      waterfall: kDefaultWaterfall,
      debugLogs: true,
      loadTimeout: const Duration(seconds: 12),
      admob: AdMobConfig(
        enabled: on(AdNetwork.admob),
        bannerId: _simulateAdmobFailure ? AdIds.admobBroken : AdIds.admobBanner,
        interstitialId: _simulateAdmobFailure
            ? AdIds.admobBroken
            : AdIds.admobInterstitial,
        rewardedId: _simulateAdmobFailure
            ? AdIds.admobBroken
            : AdIds.admobRewarded,
      ),
      liftoff: AdIds.liftoffAppId.isEmpty
          ? null
          : LiftoffConfig(
              enabled: on(AdNetwork.liftoff),
              appId: AdIds.liftoffAppId,
              bannerId: AdIds.liftoffBanner,
              interstitialId: AdIds.liftoffInterstitial,
              rewardedId: AdIds.liftoffRewarded,
            ),
      meta: MetaConfig(
        enabled: on(AdNetwork.meta),
        testMode: true,
        bannerId: AdIds.metaBanner,
        interstitialId: AdIds.metaInterstitial,
        rewardedId: AdIds.metaRewarded,
      ),
      unity: AdIds.unityGameId.isEmpty
          ? null
          : UnityConfig(
              enabled: on(AdNetwork.unity),
              gameId: AdIds.unityGameId,
              testMode: true,
              bannerId: AdIds.unityBanner,
              interstitialId: AdIds.unityInterstitial,
              rewardedId: AdIds.unityRewarded,
            ),
    );
  }

  Future<void> _initialize() async {
    final reinit = _ads.isInitialized;
    setState(() => _initializing = true);
    final status = await _ads.initialize(_buildConfig());
    if (!mounted) return;
    setState(() {
      _initializing = false;
      if (reinit) _bannerKey++; // reload the banner with the new config
    });
    _addLog('initialized: ${status.values.join(', ')}');
  }

  List<AdNetwork>? get _override =>
      _onlyNetwork == null ? null : [_onlyNetwork!];

  Future<void> _loadInterstitial() async {
    final r = await _ads.loadInterstitial(waterfall: _override);
    _addLog('RESULT $r');
  }

  Future<void> _showInterstitial() async {
    final r = await _ads.showInterstitial();
    _addLog('RESULT $r');
  }

  Future<void> _loadRewarded() async {
    final r = await _ads.loadRewarded(waterfall: _override);
    _addLog('RESULT $r');
  }

  Future<void> _showRewarded() async {
    final r = await _ads.showRewarded(
      onRewarded: (network, type, amount) =>
          _addLog('REWARD from ${network.name}: $amount $type'),
    );
    if (r.rewarded) setState(() => _coins += 10);
    _addLog('RESULT $r');
  }

  @override
  Widget build(BuildContext context) {
    final config = _ads.config;
    return Scaffold(
      appBar: AppBar(
        title: const Text('AdFusion Demo'),
        actions: [
          Center(
            child: Padding(
              padding: const EdgeInsets.only(right: 16),
              child: Text('🪙 $_coins'),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(12),
              children: [
                _section('Networks', [
                  for (final n in AdNetwork.values) _networkTile(n),
                  SwitchListTile(
                    dense: true,
                    title: const Text('Simulate AdMob failure'),
                    subtitle: const Text(
                      'Uses a broken AdMob unit so the waterfall falls through',
                    ),
                    value: _simulateAdmobFailure,
                    onChanged: (v) => setState(() => _simulateAdmobFailure = v),
                  ),
                  FilledButton.icon(
                    onPressed: _initializing ? null : _initialize,
                    icon: _initializing
                        ? const SizedBox.square(
                            dimension: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.refresh),
                    label: const Text('Apply & re-initialize'),
                  ),
                ]),
                if (config != null)
                  _section('Waterfall order', [
                    for (final f in AdFormat.values)
                      ListTile(
                        dense: true,
                        title: Text(f.name),
                        subtitle: Text(_orderText(f)),
                      ),
                  ]),
                _section('Test one network only', [
                  DropdownButton<AdNetwork?>(
                    isExpanded: true,
                    value: _onlyNetwork,
                    items: [
                      const DropdownMenuItem(
                        value: null,
                        child: Text('Full waterfall'),
                      ),
                      for (final n in AdNetwork.values)
                        DropdownMenuItem(
                          value: n,
                          child: Text('${n.displayName} only'),
                        ),
                    ],
                    onChanged: (v) => setState(() {
                      _onlyNetwork = v;
                      _bannerKey++;
                    }),
                  ),
                ]),
                _section('Interstitial', [
                  Wrap(
                    spacing: 8,
                    children: [
                      OutlinedButton(
                        onPressed: _loadInterstitial,
                        child: const Text('Load'),
                      ),
                      FilledButton(
                        onPressed: _showInterstitial,
                        child: const Text('Show'),
                      ),
                    ],
                  ),
                ]),
                _section('Rewarded', [
                  Wrap(
                    spacing: 8,
                    children: [
                      OutlinedButton(
                        onPressed: _loadRewarded,
                        child: const Text('Load'),
                      ),
                      FilledButton(
                        onPressed: _showRewarded,
                        child: const Text('Show (+10 coins)'),
                      ),
                    ],
                  ),
                ]),
                _section('Banner', [
                  DropdownButton<AdFusionBannerSize>(
                    isExpanded: true,
                    value: _bannerSize,
                    items: [
                      for (final s in AdFusionBannerSize.values)
                        DropdownMenuItem(value: s, child: Text(s.name)),
                    ],
                    onChanged: (v) => setState(() {
                      _bannerSize = v!;
                      _bannerKey++;
                    }),
                  ),
                ]),
                _section('Event log', [
                  for (final line in _log)
                    Text(
                      line,
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11,
                      ),
                    ),
                ]),
              ],
            ),
          ),
          // Anchored banner at the bottom of the screen.
          if (config != null)
            SafeArea(
              top: false,
              child: AdFusionBanner(
                key: ValueKey(_bannerKey),
                size: _bannerSize,
                waterfall: _override,
                onLoaded: (n) => _addLog('BANNER shown from ${n.name}'),
                onFailed: (r) => _addLog('BANNER $r'),
              ),
            ),
        ],
      ),
    );
  }

  String _orderText(AdFormat f) {
    final order = _ads.waterfallFor(f, override: _override);
    return order.isEmpty
        ? '(no network configured)'
        : order.map((n) => n.displayName).join('  →  ');
  }

  Widget _networkTile(AdNetwork n) {
    final status = _ads.networkStatus[n];
    final configured = _ads.config?.configFor(n) != null || !_enabled[n]!;
    return SwitchListTile(
      dense: true,
      title: Text(n.displayName),
      subtitle: Text(
        status == null
            ? (configured ? 'not started' : 'no IDs set in lib/ad_ids.dart')
            : status.initialized
            ? 'ready'
            : 'failed: ${status.message ?? ''}',
      ),
      secondary: Icon(
        status?.initialized == true
            ? Icons.check_circle
            : Icons.circle_outlined,
        color: status?.initialized == true ? Colors.green : null,
      ),
      value: _enabled[n]!,
      onChanged: (v) => setState(() => _enabled[n] = v),
    );
  }

  Widget _section(String title, List<Widget> children) => Card(
    margin: const EdgeInsets.only(bottom: 12),
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          ...children,
        ],
      ),
    ),
  );
}
