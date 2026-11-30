# ad_fusion

**AdMob, Meta Audience Network, Unity Ads and Liftoff (Vungle) in one Flutter plugin for Android.**

Banner, interstitial and rewarded ads run through an automatic **fallback waterfall**. If one network has no ad, the next one is tried. A network you didn't enable is skipped, so your ad slot stays filled as long as any enabled network has an ad.

```
 load interstitial
        │
        ▼
   ┌─────────┐  no fill / error / timeout   ┌─────────┐        ┌──────┐        ┌───────┐
   │  AdMob  │ ───────────────────────────▶ │ Liftoff │ ─────▶ │ Meta │ ─────▶ │ Unity │ ─▶ failure result
   └─────────┘                              └─────────┘        └──────┘        └───────┘
        │ filled                                 │ filled          │ filled         │ filled
        ▼                                        ▼                 ▼                ▼
                              ad is ready, show it
```

| | |
|---|---|
| Platforms | Android only (minSdk 24) |
| Formats | Banner (standard, large, MREC, leaderboard, adaptive), Interstitial, Rewarded |
| Networks | Google AdMob `25.5.0`, Meta Audience Network `6.22.1`, Unity Ads `4.22.0`, Liftoff Monetize (Vungle) `7.8.1` |
| Communication | `MethodChannel` + Android `PlatformView` for banners |

Made by **[procutout.com](https://procutout.com)**.

## Apps using ad_fusion

These live apps on Google Play use this package for their ads:

| App | Google Play |
|---|---|
| **ProCutout** | [play.google.com/store/apps/details?id=com.hxstudio.procutout](https://play.google.com/store/apps/details?id=com.hxstudio.procutout) |
| **Dino Dash** | [play.google.com/store/apps/details?id=com.hxstudio.dinodash](https://play.google.com/store/apps/details?id=com.hxstudio.dinodash) |

Using ad_fusion in your app? Open a pull request to add it here.

---

## Contents

1. [How it works](#how-it-works)
2. [Installation](#installation)
3. [Android setup](#android-setup)
4. [Initialize](#initialize)
5. [Banner ads](#banner-ads)
6. [Interstitial ads](#interstitial-ads)
7. [Rewarded ads](#rewarded-ads)
8. [Events](#events)
9. [Privacy (GDPR / CCPA / COPPA)](#privacy)
10. [Testing every network](#testing-every-network)
11. [Removing SDKs you don't use](#removing-sdks-you-dont-use)
12. [Release checklist](#release-checklist)
13. [Troubleshooting](#troubleshooting)
14. [API reference](#api-reference)

---

## How it works

* **Default order: AdMob → Liftoff → Meta → Unity.** You can change it globally (`waterfall`) or per format (`bannerWaterfall`, `interstitialWaterfall`, `rewardedWaterfall`).
* **A network is skipped** when its config is `null`, when it has `enabled: false`, or when it has no ad unit ID for the format being loaded. The order of the others stays the same.
* **Moving to the next network** happens on no fill, on any load error, on SDK initialization failure, and when a network doesn't answer within `loadTimeout` (default 15 s).
* **Nothing is lost on a timeout.** If a slow network fills after AdFusion moved on, the ad stays cached and is used next time. A late banner is destroyed.
* **Initialization failures heal themselves.** If an SDK failed to start (for example, offline at launch), it is started again on its next load.
* **Show picks any ready ad.** `showInterstitial()` / `showRewarded()` use the ad that won the waterfall, or any other cached ad, in waterfall order. If nothing is ready they run the waterfall first (`loadIfNeeded: true`).
* **Auto reload.** After a full-screen ad is shown, the next one is preloaded (`autoReload: true`).
* **Banners retry.** If every network fails, `AdFusionBanner` collapses and tries again after `retryInterval` (default 30 s).
* **No exceptions in normal use.** Failures come back as result objects (`AdLoadResult`, `AdShowResult`), not exceptions. The only exception is calling ad methods before `initialize()`, which throws a `StateError`.

The waterfall itself is written in Dart (`lib/src/ad_fusion_core.dart`) and covered by unit tests. The Kotlin side only loads and shows single ads on the network Dart asks for, using each SDK's current API.

---

## Installation

```yaml
dependencies:
  ad_fusion: ^1.0.0
```

All four SDKs come in through Gradle automatically. You don't add any Android dependency yourself.

---

## Android setup

### 1. minSdk 24

AdMob 25.x requires Android API 24+. In `android/app/build.gradle.kts`:

```kotlin
android {
    defaultConfig {
        minSdk = 24
    }
}
```

### 2. AdMob App ID (required while the AdMob SDK is included)

In `android/app/src/main/AndroidManifest.xml`, inside `<application>`:

```xml
<meta-data
    android:name="com.google.android.gms.ads.APPLICATION_ID"
    android:value="ca-app-pub-3940256099942544~3347511713"/> <!-- Google TEST App ID: replace for release -->
```

> ⚠️ The Google Mobile Ads SDK **crashes on app start** if this is missing. If you don't use AdMob at all, [exclude its SDK](#removing-sdks-you-dont-use) instead.

### 3. Meta video caching (recommended for Meta)

Meta Audience Network plays cached video through `127.0.0.1`. Create `android/app/src/main/res/xml/network_security_config.xml`:

```xml
<?xml version="1.0" encoding="utf-8"?>
<network-security-config>
    <domain-config cleartextTrafficPermitted="true">
        <domain includeSubdomains="true">127.0.0.1</domain>
    </domain-config>
</network-security-config>
```

and reference it on `<application>`:

```xml
<application
    android:networkSecurityConfig="@xml/network_security_config"
    ... >
```

If your app already has a network security config, add the `127.0.0.1` domain block to it.

### 4. ProGuard / R8

Nothing to do. The plugin ships its own consumer rules (`android/proguard-rules.pro`).

---

## Initialize

Call once at startup, for example in `main()` or your first screen. Pass a config only for the networks you want.

```dart
import 'package:ad_fusion/ad_fusion.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final status = await AdFusion.instance.initialize(
    const AdFusionConfig(
      // Order to try. This is the default and can be omitted.
      waterfall: [AdNetwork.admob, AdNetwork.liftoff, AdNetwork.meta, AdNetwork.unity],

      admob: AdMobConfig(
        bannerId: 'ca-app-pub-xxx/xxx',
        interstitialId: 'ca-app-pub-xxx/xxx',
        rewardedId: 'ca-app-pub-xxx/xxx',
      ),
      liftoff: LiftoffConfig(
        appId: 'YOUR_LIFTOFF_APP_ID',
        bannerId: 'BANNER_PLACEMENT',
        interstitialId: 'INTERSTITIAL_PLACEMENT',
        rewardedId: 'REWARDED_PLACEMENT',
      ),
      meta: MetaConfig(
        bannerId: 'PLACEMENT_ID',
        interstitialId: 'PLACEMENT_ID',
        rewardedId: 'PLACEMENT_ID',
      ),
      unity: UnityConfig(
        gameId: 'YOUR_ANDROID_GAME_ID',
        bannerId: 'Banner_Android',
        interstitialId: 'Interstitial_Android',
        rewardedId: 'Rewarded_Android',
      ),
    ),
  );
  debugPrint('$status'); // {admob: ready, meta: ready, ...}

  runApp(const MyApp());
}
```

**Only some networks?** Leave the others out (or set `enabled: false`):

```dart
const AdFusionConfig(
  admob: AdMobConfig(interstitialId: '...'),
  unity: UnityConfig(gameId: '...', interstitialId: 'Interstitial_Android'),
  // Liftoff and Meta not configured, so they are skipped: AdMob → Unity
);
```

**Different order per format:**

```dart
const AdFusionConfig(
  waterfall: [AdNetwork.admob, AdNetwork.liftoff, AdNetwork.meta, AdNetwork.unity],
  rewardedWaterfall: [AdNetwork.unity, AdNetwork.admob], // rewarded only
  ...
);
```

All `AdFusionConfig` options:

| Option | Default | Meaning |
|---|---|---|
| `admob`, `meta`, `unity`, `liftoff` | `null` | Network configs. `null` = not used. |
| `waterfall` | AdMob, Liftoff, Meta, Unity | Fallback order for every format |
| `bannerWaterfall` / `interstitialWaterfall` / `rewardedWaterfall` | `null` | Per-format order |
| `loadTimeout` | 15 s | Max wait per network before trying the next |
| `initTimeout` | 20 s | Max wait in `initialize()` (SDKs keep starting in the background) |
| `autoReload` | `true` | Preload the next full-screen ad after one is shown |
| `privacy` | none | GDPR / CCPA / COPPA signals, see [Privacy](#privacy) |
| `debugLogs` | `false` | Prints each waterfall step as `[AdFusion] ...` and turns on verbose SDK logs |

`initialize()` can be called again later, for example after the user changes consent. SDKs that are already running are not restarted; the order, IDs and privacy flags are updated.

---

## Banner ads

```dart
Scaffold(
  body: ...,
  bottomNavigationBar: const SafeArea(
    child: AdFusionBanner(size: AdFusionBannerSize.adaptive),
  ),
);
```

| `AdFusionBannerSize` | AdMob | Liftoff | Meta | Unity |
|---|---|---|---|---|
| `banner` | 320×50 | 320×50 | full width × 50 | 320×50 |
| `largeBanner` | 320×100 | 320×50 | full width × 50 | 320×50 |
| `mediumRectangle` | 300×250 | 300×250 (MREC) | full width × 250 | 300×250 |
| `leaderboard` | 728×90 | 728×90 | full width × 90 | 728×90 |
| `adaptive` | large anchored adaptive, full width | 320×50 | full width × 50 | 320×50 |

Options:

```dart
AdFusionBanner(
  size: AdFusionBannerSize.mediumRectangle,
  waterfall: [AdNetwork.meta, AdNetwork.admob],      // optional per-banner order
  placeholder: const SizedBox(height: 50),            // shown while loading / on failure
  retryInterval: const Duration(seconds: 30),         // Duration.zero = never retry
  onLoaded: (network) => debugPrint('banner from $network'),
  onFailed: (result) => debugPrint('$result'),
)
```

The widget takes the size of the loaded ad and collapses to `placeholder` (or nothing) when no network fills. The native ad is destroyed when the widget is disposed.

---

## Interstitial ads

```dart
// Preload, for example when a level starts.
final load = await AdFusion.instance.loadInterstitial();
if (load.isSuccess) print('ready from ${load.network}');

// Show, for example when the level ends. Completes when the ad is closed.
final result = await AdFusion.instance.showInterstitial();
if (!result.shown) print('not shown: ${result.error}');
```

* `showInterstitial()` loads first if nothing is ready. Pass `loadIfNeeded: false` to show only an already loaded ad.
* `await AdFusion.instance.isInterstitialReady()` tells you if an ad is ready.

---

## Rewarded ads

```dart
final result = await AdFusion.instance.showRewarded(
  onRewarded: (network, type, amount) {
    // Called the moment the network reports the reward.
  },
);
if (result.rewarded) {
  giveCoins(10);
}
```

`rewardType` / `rewardAmount` are filled in by AdMob (from your ad unit's reward settings). Other networks report `null`, so decide the reward amount in your app.

---

## Events

Every load step and ad callback goes to one stream:

```dart
AdFusion.instance.events.listen((AdEvent e) {
  // e.type: loadStarted, loaded, failedToLoad, waterfallFailed, shown,
  //         impression, clicked, dismissed, failedToShow, rewarded
  // e.format: banner / interstitial / rewarded
  // e.network: which network
  print(e); // e.g. "interstitial.failedToLoad [admob] No fill. (code 3)"
});
```

---

## Privacy

```dart
AdFusionConfig(
  privacy: const AdFusionPrivacy(
    gdprConsent: true,     // user consented to personalized ads (GDPR)
    ccpaDoNotSell: false,  // user did NOT opt out of data sale (CCPA)
    childDirected: false,  // COPPA
  ),
  ...
)
```

`null` (the default) means "don't send this signal". Mapping:

| Signal | AdMob | Liftoff | Meta | Unity |
|---|---|---|---|---|
| `gdprConsent` | via Google UMP / your CMP (*) | `setGDPRStatus` | (*) | `UnityAds.userConsent` |
| `ccpaDoNotSell` | via Google UMP / your CMP (*) | `setCCPAStatus` | Limited Data Use | `UnityAds.userOptOut` |
| `childDirected` | `tagForChildDirectedTreatment` | `setCOPPAStatus` | `setMixedAudience` | `UnityAds.nonBehavioral` |

(*) For the EEA/UK, Google requires a certified CMP. Use Google's User Messaging Platform (for example the `google_mobile_ads` UMP API or any IAB TCF CMP) to collect consent before `initialize()`. AdMob and Meta read the TCF string that the CMP stores.

---

## Testing every network

The example app (`example/`) lets you:

* switch each network on and off,
* **simulate an AdMob failure** to watch the waterfall fall through to Liftoff → Meta → Unity,
* test **one network only** (Full waterfall / AdMob only / Liftoff only / ...),
* load and show interstitial and rewarded ads, switch banner sizes,
* watch every event in an on-screen log.

```bash
cd example
flutter run
```

Put your IDs in `example/lib/ad_ids.dart`. Leaving a network's IDs empty skips it.

| Network | How to get test ads |
|---|---|
| **AdMob** | Works out of the box: the example uses Google's public test App ID and ad units (`AdMobConfig.test()` gives the same units). |
| **Liftoff** | Create an app and placements in the Liftoff Monetize dashboard and turn on **test mode** for the app (or add your device as a test device). There are no public test IDs. |
| **Meta** | Use your real placement IDs with `MetaConfig(testMode: true)`. Add your device hash (printed in logcat by the SDK) to `testDeviceHashes` if test ads don't appear. |
| **Unity** | Use your Android Game ID with `UnityConfig(testMode: true)`. New Unity projects come with the placements `Banner_Android`, `Interstitial_Android` and `Rewarded_Android`. |

Using `waterfall: [AdNetwork.unity]` (or the example's "only" dropdown) is the quickest way to confirm a single network is set up right.

---

## Removing SDKs you don't use

Each SDK is included by default. To leave one out of your APK, add to **your app's** `android/gradle.properties`:

```properties
adFusion.exclude.meta=true
adFusion.exclude.liftoff=true
# adFusion.exclude.admob=true    # then the AdMob App ID is no longer needed
# adFusion.exclude.unity=true
```

The plugin detects the missing SDK at runtime and skips that network. Its status in `initialize()` explains why.

You can also pin a different SDK version:

```properties
adFusion.version.admob=25.5.0
adFusion.version.meta=6.22.1
adFusion.version.unity=4.22.0
adFusion.version.liftoff=7.8.1
```

---

## Release checklist

- [ ] Replace the AdMob **test App ID** in `AndroidManifest.xml` with yours.
- [ ] Replace all ad unit / placement IDs with your production IDs.
- [ ] Set `MetaConfig.testMode` and `UnityConfig.testMode` to `false`.
- [ ] Turn off test mode for the app in the Liftoff dashboard.
- [ ] Set `debugLogs: false`.
- [ ] Add an `app-ads.txt` for every network to your developer website.
- [ ] Collect GDPR consent with a certified CMP for EEA/UK users.
- [ ] Declare ads and the advertising ID in the Google Play Console **Data safety** form.

---

## Troubleshooting

| Symptom | Fix |
|---|---|
| App crashes on start with a Google Mobile Ads "missing application ID" error | Add the AdMob App ID meta-data, or set `adFusion.exclude.admob=true`. |
| `minSdkVersion 21 cannot be smaller than version 24` | Set `minSdk = 24` in `android/app/build.gradle.kts`. |
| A network is always skipped | It has no ad unit ID for that format, it has `enabled: false`, or its config is `null`. Check `AdFusion.instance.waterfallFor(AdFormat.interstitial)`. |
| AdMob error code 3 (no fill) with real IDs | New ad units can take hours to serve. Test with the test IDs first. |
| Meta never fills | Enable `testMode`, add the device hash from logcat to `testDeviceHashes`, and check the placement is active in Meta Monetization Manager. |
| Liftoff: placement not found | Placement IDs are case-sensitive and must belong to the `appId`. |
| Unity: `not initialized` | Check the Game ID is the **Android** one for that project. |
| You want to see what happens | `debugLogs: true`, then `adb logcat -s flutter AdFusion`. |

---

## API reference

### `AdFusion.instance`

| Member | Description |
|---|---|
| `initialize(AdFusionConfig)` → `Future<Map<AdNetwork, AdNetworkStatus>>` | Starts the enabled SDKs |
| `loadInterstitial({waterfall})` → `Future<AdLoadResult>` | Runs the waterfall for an interstitial |
| `showInterstitial({loadIfNeeded})` → `Future<AdShowResult>` | Shows it; completes on close |
| `isInterstitialReady()` → `Future<bool>` | |
| `loadRewarded({waterfall})` → `Future<AdLoadResult>` | |
| `showRewarded({loadIfNeeded, onRewarded})` → `Future<AdShowResult>` | `result.rewarded` tells if the reward was earned |
| `isRewardedReady()` → `Future<bool>` | |
| `events` → `Stream<AdEvent>` | Every load/show/click/reward event |
| `networkStatus` | SDK status per network |
| `waterfallFor(AdFormat)` → `List<AdNetwork>` | The effective order after skipping |
| `config`, `isInitialized` | |

### Results

* `AdLoadResult`: `isSuccess`, `network` (who filled), `errors` (`List<AdNetworkError>` of the networks that failed before).
* `AdShowResult`: `shown`, `network`, `rewarded`, `rewardType`, `rewardAmount`, `error`.

---

## License

MIT. See [LICENSE](LICENSE).

Website: [procutout.com](https://procutout.com)

AdMob, Meta Audience Network, Unity Ads and Liftoff Monetize are trademarks of their owners. This plugin is not affiliated with or endorsed by them; it uses their public SDKs, and your use of each SDK is subject to that network's terms.
