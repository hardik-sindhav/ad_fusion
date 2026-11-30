package com.adfusion.ad_fusion.networks

import android.app.Activity
import com.facebook.ads.Ad
import com.facebook.ads.AdError
import com.facebook.ads.AdListener
import com.facebook.ads.AdSettings
import com.facebook.ads.AdSize
import com.facebook.ads.AdView
import com.facebook.ads.AudienceNetworkAds
import com.facebook.ads.InterstitialAd
import com.facebook.ads.InterstitialAdListener
import com.facebook.ads.RewardedVideoAd
import com.facebook.ads.RewardedVideoAdListener

/** Meta Audience Network. */
class MetaAdapter(host: AdHost) : NetworkAdapter(host) {

    override val id = "meta"

    private var interstitial: InterstitialAd? = null
    private var rewarded: RewardedVideoAd? = null

    /** Set while a full-screen ad is on screen, so errors are reported as show failures. */
    private var showingInterstitial = false
    private var showingRewarded = false

    override fun applyPrivacy(privacy: Privacy) {
        privacy.childDirected?.let { AdSettings.setMixedAudience(it) }
        when (privacy.ccpaDoNotSell) {
            // Limited Data Use, with geolocation detected by Meta.
            true -> AdSettings.setDataProcessingOptions(arrayOf("LDU"), 0, 0)
            false -> AdSettings.setDataProcessingOptions(arrayOf())
            null -> Unit
        }
    }

    override fun startSdk(done: (Boolean, String?) -> Unit) {
        AdSettings.setTestMode(bool("testMode"))
        val hashes = stringList("testDeviceHashes")
        if (hashes.isNotEmpty()) AdSettings.addTestDevices(hashes)
        if (host.debugLogs) AdSettings.setDebugBuild(true)
        if (AudienceNetworkAds.isInitialized(host.appContext)) {
            done(true, null)
            return
        }
        AudienceNetworkAds.buildInitSettings(host.appContext)
            .withInitListener { result -> done(result.isSuccess, result.message) }
            .initialize()
    }

    private fun AdError?.toFailure() =
        AdFailure(this?.errorMessage ?: "unknown error", this?.errorCode)

    // -------------------------------------------------------------- loading

    override fun loadInterstitial(unitId: String, done: (AdFailure?) -> Unit) {
        interstitial?.destroy()
        val ad = InterstitialAd(adContext, unitId)
        interstitial = ad
        var loaded = false
        val listener = object : InterstitialAdListener {
            override fun onAdLoaded(a: Ad?) {
                loaded = true
                done(null)
            }

            override fun onError(a: Ad?, error: AdError?) {
                main {
                    when {
                        !loaded -> {
                            if (interstitial === ad) interstitial = null
                            ad.destroy()
                            done(error.toFailure())
                        }
                        showingInterstitial -> {
                            showingInterstitial = false
                            emit(Formats.INTERSTITIAL, Events.FAILED_TO_SHOW,
                                mapOf("message" to error?.errorMessage, "code" to error?.errorCode))
                            ad.destroy()
                        }
                    }
                }
            }

            override fun onInterstitialDisplayed(a: Ad?) = emit(Formats.INTERSTITIAL, Events.SHOWN)
            override fun onLoggingImpression(a: Ad?) = emit(Formats.INTERSTITIAL, Events.IMPRESSION)
            override fun onAdClicked(a: Ad?) = emit(Formats.INTERSTITIAL, Events.CLICKED)
            override fun onInterstitialDismissed(a: Ad?) {
                main {
                    showingInterstitial = false
                    emit(Formats.INTERSTITIAL, Events.DISMISSED)
                    ad.destroy()
                }
            }
        }
        ad.loadAd(ad.buildLoadAdConfig().withAdListener(listener).build())
    }

    override fun loadRewarded(unitId: String, done: (AdFailure?) -> Unit) {
        rewarded?.destroy()
        val ad = RewardedVideoAd(adContext, unitId)
        rewarded = ad
        var loaded = false
        val listener = object : RewardedVideoAdListener {
            override fun onAdLoaded(a: Ad?) {
                loaded = true
                done(null)
            }

            override fun onError(a: Ad?, error: AdError?) {
                main {
                    when {
                        !loaded -> {
                            if (rewarded === ad) rewarded = null
                            ad.destroy()
                            done(error.toFailure())
                        }
                        showingRewarded -> {
                            showingRewarded = false
                            emit(Formats.REWARDED, Events.FAILED_TO_SHOW,
                                mapOf("message" to error?.errorMessage, "code" to error?.errorCode))
                            ad.destroy()
                        }
                    }
                }
            }

            override fun onLoggingImpression(a: Ad?) {
                emit(Formats.REWARDED, Events.SHOWN)
                emit(Formats.REWARDED, Events.IMPRESSION)
            }

            override fun onAdClicked(a: Ad?) = emit(Formats.REWARDED, Events.CLICKED)
            override fun onRewardedVideoCompleted() = emit(Formats.REWARDED, Events.REWARDED)
            override fun onRewardedVideoClosed() {
                main {
                    showingRewarded = false
                    emit(Formats.REWARDED, Events.DISMISSED)
                    ad.destroy()
                }
            }
        }
        ad.loadAd(ad.buildLoadAdConfig().withAdListener(listener).build())
    }

    override fun loadBanner(
        bannerId: Int,
        unitId: String,
        size: BannerSizeName,
        availableWidthDp: Int,
        done: (BannerHandle?, AdFailure?) -> Unit,
    ) {
        // Meta banners stretch to the container width (-1).
        val (adSize, heightDp) = when (size) {
            BannerSizeName.mediumRectangle -> AdSize.RECTANGLE_HEIGHT_250 to 250
            BannerSizeName.leaderboard -> AdSize.BANNER_HEIGHT_90 to 90
            else -> AdSize.BANNER_HEIGHT_50 to 50
        }
        val view = AdView(adContext, unitId, adSize)
        var loaded = false
        val listener = object : AdListener {
            override fun onAdLoaded(a: Ad?) {
                if (loaded) return
                loaded = true
                done(BannerHandle(view, -1, heightDp) { view.destroy() }, null)
            }

            override fun onError(a: Ad?, error: AdError?) {
                if (!loaded) {
                    main { view.destroy() }
                    done(null, error.toFailure())
                }
            }

            override fun onAdClicked(a: Ad?) = bannerEvent(bannerId, Events.CLICKED)
            override fun onLoggingImpression(a: Ad?) = bannerEvent(bannerId, Events.IMPRESSION)
        }
        view.loadAd(view.buildLoadAdConfig().withAdListener(listener).build())
    }

    // -------------------------------------------------------------- showing

    override fun isReady(format: String): Boolean = when (format) {
        Formats.INTERSTITIAL -> interstitial?.let { it.isAdLoaded && !it.isAdInvalidated } ?: false
        Formats.REWARDED -> rewarded?.let { it.isAdLoaded && !it.isAdInvalidated } ?: false
        else -> false
    }

    override fun show(format: String, activity: Activity): String? {
        if (!isReady(format)) return "no $format ready (or the ad expired)"
        return when (format) {
            Formats.INTERSTITIAL -> {
                val ad = interstitial!!
                interstitial = null
                showingInterstitial = true
                if (ad.show()) null else {
                    showingInterstitial = false
                    ad.destroy()
                    "Meta interstitial could not be shown"
                }
            }
            Formats.REWARDED -> {
                val ad = rewarded!!
                rewarded = null
                showingRewarded = true
                if (ad.show()) null else {
                    showingRewarded = false
                    ad.destroy()
                    "Meta rewarded ad could not be shown"
                }
            }
            else -> "unsupported format $format"
        }
    }
}
