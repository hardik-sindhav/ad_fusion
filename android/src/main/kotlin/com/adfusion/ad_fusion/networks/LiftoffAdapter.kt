package com.adfusion.ad_fusion.networks

import android.app.Activity
import com.vungle.ads.AdConfig
import com.vungle.ads.BannerAdListener
import com.vungle.ads.BaseAd
import com.vungle.ads.InitializationListener
import com.vungle.ads.InterstitialAd
import com.vungle.ads.InterstitialAdListener
import com.vungle.ads.RewardedAd
import com.vungle.ads.RewardedAdListener
import com.vungle.ads.VungleAdSize
import com.vungle.ads.VungleAds
import com.vungle.ads.VungleBannerView
import com.vungle.ads.VungleError
import com.vungle.ads.VunglePrivacySettings

/** Liftoff Monetize (formerly Vungle), SDK 7.x. */
class LiftoffAdapter(host: AdHost) : NetworkAdapter(host) {

    override val id = "liftoff"

    private var interstitial: InterstitialAd? = null
    private var rewarded: RewardedAd? = null
    private var showingInterstitial = false
    private var showingRewarded = false

    override fun applyPrivacy(privacy: Privacy) {
        privacy.gdprConsent?.let { VunglePrivacySettings.setGDPRStatus(it, "1.0.0") }
        // Liftoff's flag means "the user allows the sale of their data".
        privacy.ccpaDoNotSell?.let { VunglePrivacySettings.setCCPAStatus(!it) }
        privacy.childDirected?.let { VunglePrivacySettings.setCOPPAStatus(it) }
    }

    override fun startSdk(done: (Boolean, String?) -> Unit) {
        val appId = string("appId")
        if (appId == null) {
            done(false, "Liftoff appId is missing")
            return
        }
        if (VungleAds.isInitialized()) {
            done(true, null)
            return
        }
        VungleAds.init(host.appContext, appId, object : InitializationListener {
            override fun onSuccess() = done(true, null)
            override fun onError(vungleError: VungleError) =
                done(false, "${vungleError.errorMessage} (code ${vungleError.code})")
        })
    }

    private fun VungleError?.toFailure() =
        AdFailure(this?.errorMessage ?: "unknown error", this?.code)

    // -------------------------------------------------------------- loading

    override fun loadInterstitial(unitId: String, done: (AdFailure?) -> Unit) {
        val ad = InterstitialAd(adContext, unitId, AdConfig())
        var loaded = false
        ad.adListener = object : InterstitialAdListener {
            override fun onAdLoaded(baseAd: BaseAd) {
                main {
                    loaded = true
                    interstitial = ad
                    done(null)
                }
            }

            override fun onAdFailedToLoad(baseAd: BaseAd, adError: VungleError) {
                if (!loaded) done(adError.toFailure())
            }

            override fun onAdStart(baseAd: BaseAd) = emit(Formats.INTERSTITIAL, Events.SHOWN)
            override fun onAdImpression(baseAd: BaseAd) = emit(Formats.INTERSTITIAL, Events.IMPRESSION)
            override fun onAdClicked(baseAd: BaseAd) = emit(Formats.INTERSTITIAL, Events.CLICKED)
            override fun onAdLeftApplication(baseAd: BaseAd) {}
            override fun onAdEnd(baseAd: BaseAd) {
                main { showingInterstitial = false }
                emit(Formats.INTERSTITIAL, Events.DISMISSED)
            }

            override fun onAdFailedToPlay(baseAd: BaseAd, adError: VungleError) {
                main { showingInterstitial = false }
                emit(Formats.INTERSTITIAL, Events.FAILED_TO_SHOW,
                    mapOf("message" to adError.errorMessage, "code" to adError.code))
            }
        }
        ad.load()
    }

    override fun loadRewarded(unitId: String, done: (AdFailure?) -> Unit) {
        val ad = RewardedAd(adContext, unitId, AdConfig())
        var loaded = false
        ad.adListener = object : RewardedAdListener {
            override fun onAdLoaded(baseAd: BaseAd) {
                main {
                    loaded = true
                    rewarded = ad
                    done(null)
                }
            }

            override fun onAdFailedToLoad(baseAd: BaseAd, adError: VungleError) {
                if (!loaded) done(adError.toFailure())
            }

            override fun onAdStart(baseAd: BaseAd) = emit(Formats.REWARDED, Events.SHOWN)
            override fun onAdImpression(baseAd: BaseAd) = emit(Formats.REWARDED, Events.IMPRESSION)
            override fun onAdClicked(baseAd: BaseAd) = emit(Formats.REWARDED, Events.CLICKED)
            override fun onAdLeftApplication(baseAd: BaseAd) {}
            override fun onAdRewarded(baseAd: BaseAd) = emit(Formats.REWARDED, Events.REWARDED)
            override fun onAdEnd(baseAd: BaseAd) {
                main { showingRewarded = false }
                emit(Formats.REWARDED, Events.DISMISSED)
            }

            override fun onAdFailedToPlay(baseAd: BaseAd, adError: VungleError) {
                main { showingRewarded = false }
                emit(Formats.REWARDED, Events.FAILED_TO_SHOW,
                    mapOf("message" to adError.errorMessage, "code" to adError.code))
            }
        }
        ad.load()
    }

    override fun loadBanner(
        bannerId: Int,
        unitId: String,
        size: BannerSizeName,
        availableWidthDp: Int,
        done: (BannerHandle?, AdFailure?) -> Unit,
    ) {
        val (adSize, w, h) = when (size) {
            BannerSizeName.mediumRectangle -> Triple(VungleAdSize.MREC, 300, 250)
            BannerSizeName.leaderboard -> Triple(VungleAdSize.BANNER_LEADERBOARD, 728, 90)
            else -> Triple(VungleAdSize.BANNER, 320, 50)
        }
        val view = VungleBannerView(adContext, unitId, adSize)
        var loaded = false
        view.adListener = object : BannerAdListener {
            override fun onAdLoaded(baseAd: BaseAd) {
                main {
                    if (!loaded) {
                        loaded = true
                        done(BannerHandle(view, w, h) { view.finishAd() }, null)
                    }
                }
            }

            override fun onAdFailedToLoad(baseAd: BaseAd, adError: VungleError) {
                main {
                    if (!loaded) {
                        view.finishAd()
                        done(null, adError.toFailure())
                    }
                }
            }

            override fun onAdStart(baseAd: BaseAd) {}
            override fun onAdImpression(baseAd: BaseAd) = bannerEvent(bannerId, Events.IMPRESSION)
            override fun onAdClicked(baseAd: BaseAd) = bannerEvent(bannerId, Events.CLICKED)
            override fun onAdEnd(baseAd: BaseAd) {}
            override fun onAdLeftApplication(baseAd: BaseAd) {}
            override fun onAdFailedToPlay(baseAd: BaseAd, adError: VungleError) =
                bannerEvent(bannerId, Events.FAILED_TO_SHOW,
                    mapOf("message" to adError.errorMessage, "code" to adError.code))
        }
        view.load()
    }

    // -------------------------------------------------------------- showing

    override fun isReady(format: String): Boolean = when (format) {
        Formats.INTERSTITIAL -> interstitial?.canPlayAd() == true
        Formats.REWARDED -> rewarded?.canPlayAd() == true
        else -> false
    }

    override fun show(format: String, activity: Activity): String? {
        if (!isReady(format)) {
            if (format == Formats.INTERSTITIAL) interstitial = null
            if (format == Formats.REWARDED) rewarded = null
            return "no $format ready (or the ad expired)"
        }
        when (format) {
            Formats.INTERSTITIAL -> {
                val ad = interstitial!!
                interstitial = null
                showingInterstitial = true
                ad.play(activity)
            }
            Formats.REWARDED -> {
                val ad = rewarded!!
                rewarded = null
                showingRewarded = true
                ad.play(activity)
            }
            else -> return "unsupported format $format"
        }
        return null
    }
}
