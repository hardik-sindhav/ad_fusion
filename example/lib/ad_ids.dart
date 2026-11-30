/// Ad unit IDs used by the demo.
///
/// AdMob works out of the box with Google's public test units.
///
/// Meta, Unity and Liftoff have no public test IDs: paste your own IDs below
/// and keep their test mode on (Meta and Unity: `testMode: true` in code;
/// Liftoff: turn on test mode for the app in the Liftoff dashboard).
/// A network whose IDs are left empty is simply skipped by the waterfall.
class AdIds {
  // ---------------------------------------------------------------- AdMob
  // App ID lives in android/app/src/main/AndroidManifest.xml.
  static const admobBanner = 'ca-app-pub-3940256099942544/9214589741';
  static const admobInterstitial = 'ca-app-pub-3940256099942544/1033173712';
  static const admobRewarded = 'ca-app-pub-3940256099942544/5224354917';

  /// A unit that never fills, used by "Simulate AdMob failure".
  static const admobBroken = 'ca-app-pub-3940256099942544/0000000000';

  // -------------------------------------------------------------- Liftoff
  static const liftoffAppId = '';
  static const liftoffBanner = '';
  static const liftoffInterstitial = '';
  static const liftoffRewarded = '';

  // ----------------------------------------------------------------- Meta
  static const metaBanner = '';
  static const metaInterstitial = '';
  static const metaRewarded = '';

  // ---------------------------------------------------------------- Unity
  // Default placement names of a new Unity project are shown below.
  static const unityGameId = '';
  static const unityBanner = 'Banner_Android';
  static const unityInterstitial = 'Interstitial_Android';
  static const unityRewarded = 'Rewarded_Android';
}
