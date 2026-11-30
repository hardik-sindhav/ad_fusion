## 1.0.0

* First release.
* Networks: Google AdMob (25.5.0), Meta Audience Network (6.22.1), Unity Ads (4.22.0, object API), Liftoff Monetize / Vungle (7.8.1).
* Formats: banner (standard, large, medium rectangle, leaderboard, adaptive), interstitial, rewarded.
* Fallback waterfall, default order AdMob → Liftoff → Meta → Unity, configurable globally and per format. Disabled or unconfigured networks are skipped.
* Per-network load timeout, retry of failed SDK initialization, reuse of late fills, banner retry, auto-reload of full-screen ads.
* Unified `AdEvent` stream, plus `AdLoadResult` / `AdShowResult` results.
* GDPR / CCPA / COPPA signals forwarded to every network.
* `adFusion.exclude.<network>` Gradle flags to leave unused SDKs out of the APK.
* Consumer R8 rules included.
