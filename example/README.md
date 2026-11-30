# ad_fusion example

A test bench for every network and the fallback waterfall.

1. AdMob works right away (Google test IDs).
2. For Liftoff, Meta and Unity, paste your IDs into `lib/ad_ids.dart` and keep test mode on.
3. `flutter run`, then:
   * turn networks on and off and tap **Apply & re-initialize**,
   * turn on **Simulate AdMob failure** to watch AdMob → Liftoff → Meta → Unity,
   * pick **"X only"** to test one network,
   * load and show interstitial / rewarded ads and switch banner sizes,
   * read every event in the log at the bottom.
