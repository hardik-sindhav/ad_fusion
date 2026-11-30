@file:OptIn(UnityAdsExperimental::class)

package com.adfusion.ad_fusion.networks

import android.app.Activity
import com.unity3d.ads.AdExpiredListener
import com.unity3d.ads.BannerAd
import com.unity3d.ads.BannerConfiguration
import com.unity3d.ads.BannerShowListener
import com.unity3d.ads.BannerSize
import com.unity3d.ads.InitializationConfiguration
import com.unity3d.ads.InitializationListener
import com.unity3d.ads.InterstitialAd
import com.unity3d.ads.InterstitialShowListener
import com.unity3d.ads.LoadConfiguration
import com.unity3d.ads.LoadListener
import com.unity3d.ads.LogLevel
import com.unity3d.ads.RewardedAd
import com.unity3d.ads.RewardedShowListener
import com.unity3d.ads.ShowConfiguration
import com.unity3d.ads.ShowFinishState
import com.unity3d.ads.UnityAds
import com.unity3d.ads.UnityAdsError
import com.unity3d.ads.UnityAdsExperimental

/** Unity Ads (4.19+ object based API). */
class UnityAdapter(host: AdHost) : NetworkAdapter(host) {

    override val id = "unity"

    private var interstitial: InterstitialAd? = null
    private var rewarded: RewardedAd? = null

    override fun applyPrivacy(privacy: Privacy) {
        privacy.gdprConsent?.let { UnityAds.userConsent = it }
        privacy.ccpaDoNotSell?.let { UnityAds.userOptOut = it }
        privacy.childDirected?.let { UnityAds.nonBehavioral = it }
    }

    override fun startSdk(done: (Boolean, String?) -> Unit) {
        val gameId = string("gameId")
        if (gameId == null) {
            done(false, "Unity gameId is missing")
            return
        }
        if (UnityAds.isInitialized) {
            done(true, null)
            return
        }
        val config = InitializationConfiguration.Builder(gameId)
            .withContext(host.appContext)
            .withTestMode(bool("testMode"))
            .withLogLevel(if (host.debugLogs) LogLevel.DEBUG else LogLevel.ERROR)
            .build()
        UnityAds.initialize(config, object : InitializationListener {
            override fun onInitializationComplete(error: UnityAdsError?) {
                if (error == null) done(true, null) else done(false, "${error.message} (code ${error.code})")
            }
        })
    }

    private fun UnityAdsError?.toFailure() =
        AdFailure(this?.message ?: "unknown error", this?.code)

    // -------------------------------------------------------------- loading

    override fun loadInterstitial(unitId: String, done: (AdFailure?) -> Unit) {
        InterstitialAd.load(LoadConfiguration.Builder(unitId).build(), object : LoadListener<InterstitialAd> {
            override fun onAdLoaded(ad: InterstitialAd?, error: UnityAdsError?) {
                main {
                    if (ad != null && error == null) {
                        interstitial = ad
                        ad.onAdExpired = AdExpiredListener { expired ->
                            main { if (interstitial === expired) interstitial = null }
                        }
                        done(null)
                    } else {
                        done(error.toFailure())
                    }
                }
            }
        })
    }

    override fun loadRewarded(unitId: String, done: (AdFailure?) -> Unit) {
        RewardedAd.load(LoadConfiguration.Builder(unitId).build(), object : LoadListener<RewardedAd> {
            override fun onAdLoaded(ad: RewardedAd?, error: UnityAdsError?) {
                main {
                    if (ad != null && error == null) {
                        rewarded = ad
                        ad.onAdExpired = AdExpiredListener { expired ->
                            main { if (rewarded === expired) rewarded = null }
                        }
                        done(null)
                    } else {
                        done(error.toFailure())
                    }
                }
            }
        })
    }

    override fun loadBanner(
        bannerId: Int,
        unitId: String,
        size: BannerSizeName,
        availableWidthDp: Int,
        done: (BannerHandle?, AdFailure?) -> Unit,
    ) {
        val (w, h) = when (size) {
            BannerSizeName.mediumRectangle -> 300 to 250
            BannerSizeName.leaderboard -> 728 to 90
            else -> 320 to 50
        }
        val showListener = object : BannerShowListener {
            override fun onImpression(bannerAd: BannerAd) = bannerEvent(bannerId, Events.IMPRESSION)
            override fun onClicked(bannerAd: BannerAd) = bannerEvent(bannerId, Events.CLICKED)
            override fun onFailedToShow(bannerAd: BannerAd, error: UnityAdsError) =
                bannerEvent(bannerId, Events.FAILED_TO_SHOW, mapOf("message" to error.message, "code" to error.code))
        }
        val config = BannerConfiguration.Builder(unitId, BannerSize(w, h), showListener).build()
        BannerAd.load(config, object : LoadListener<BannerAd> {
            override fun onAdLoaded(ad: BannerAd?, error: UnityAdsError?) {
                main {
                    val view = ad?.view
                    if (ad != null && view != null && error == null) {
                        done(BannerHandle(view, w, h) {}, null)
                    } else {
                        done(null, error.toFailure())
                    }
                }
            }
        })
    }

    // -------------------------------------------------------------- showing

    override fun isReady(format: String): Boolean = when (format) {
        Formats.INTERSTITIAL -> interstitial != null
        Formats.REWARDED -> rewarded != null
        else -> false
    }

    override fun show(format: String, activity: Activity): String? {
        val options = ShowConfiguration.Builder().build()
        when (format) {
            Formats.INTERSTITIAL -> {
                val ad = interstitial ?: return "no interstitial ready"
                interstitial = null
                ad.show(activity, options, object : InterstitialShowListener {
                    override fun onStarted(unityAd: InterstitialAd) {
                        emit(format, Events.SHOWN)
                        emit(format, Events.IMPRESSION)
                    }

                    override fun onClicked(unityAd: InterstitialAd) = emit(format, Events.CLICKED)
                    override fun onCompleted(unityAd: InterstitialAd, state: ShowFinishState) =
                        emit(format, Events.DISMISSED)

                    override fun onFailed(unityAd: InterstitialAd, error: UnityAdsError) =
                        emit(format, Events.FAILED_TO_SHOW, mapOf("message" to error.message, "code" to error.code))
                })
            }
            Formats.REWARDED -> {
                val ad = rewarded ?: return "no rewarded ready"
                rewarded = null
                ad.show(activity, options, object : RewardedShowListener {
                    override fun onStarted(unityAd: RewardedAd) {
                        emit(format, Events.SHOWN)
                        emit(format, Events.IMPRESSION)
                    }

                    override fun onClicked(unityAd: RewardedAd) = emit(format, Events.CLICKED)
                    override fun onRewarded(unityAd: RewardedAd) = emit(format, Events.REWARDED)
                    override fun onCompleted(unityAd: RewardedAd, state: ShowFinishState) {
                        if (state == ShowFinishState.COMPLETED) emit(format, Events.REWARDED)
                        emit(format, Events.DISMISSED)
                    }

                    override fun onFailed(unityAd: RewardedAd, error: UnityAdsError) =
                        emit(format, Events.FAILED_TO_SHOW, mapOf("message" to error.message, "code" to error.code))
                })
            }
            else -> return "unsupported format $format"
        }
        return null
    }
}
