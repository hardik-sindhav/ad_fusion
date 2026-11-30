# Consumer R8/ProGuard rules shipped with ad_fusion. They are applied to the
# app automatically; you don't need to copy them.

# OkHttp (pulled in by ad SDKs) optionally uses these TLS providers. They are
# not on Android, which is expected.
-dontwarn org.bouncycastle.jsse.**
-dontwarn org.conscrypt.**
-dontwarn org.openjsse.**

# The plugin probes for each SDK by class name; keep those entry points.
-keep class com.google.android.gms.ads.MobileAds { *; }
-keep class com.facebook.ads.AudienceNetworkAds { *; }
-keep class com.unity3d.ads.InterstitialAd { *; }
-keep class com.vungle.ads.VungleAds { *; }

# An SDK excluded with adFusion.exclude.<network>=true is absent at build
# time; its adapter is never loaded at runtime, so these references are safe.
-dontwarn com.google.android.gms.ads.**
-dontwarn com.facebook.ads.**
-dontwarn com.unity3d.ads.**
-dontwarn com.vungle.ads.**
