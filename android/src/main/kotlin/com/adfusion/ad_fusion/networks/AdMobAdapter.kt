package com.adfusion.ad_fusion.networks

import android.app.Activity
import android.os.SystemClock
import com.google.android.gms.ads.AdError
import com.google.android.gms.ads.AdListener
import com.google.android.gms.ads.AdRequest
import com.google.android.gms.ads.AdSize
import com.google.android.gms.ads.AdView
import com.google.android.gms.ads.FullScreenContentCallback
import com.google.android.gms.ads.LoadAdError
import com.google.android.gms.ads.MobileAds
import com.google.android.gms.ads.RequestConfiguration
import com.google.android.gms.ads.interstitial.InterstitialAd
import com.google.android.gms.ads.interstitial.InterstitialAdLoadCallback
import com.google.android.gms.ads.rewarded.RewardedAd
import com.google.android.gms.ads.rewarded.RewardedAdLoadCallback

/** Google AdMob (Google Mobile Ads SDK). */
class AdMobAdapter(host: AdHost) : NetworkAdapter(host) {

    override val id = "admob"

    private var interstitial: InterstitialAd? = null
    private var interstitialLoadedAt = 0L
    private var rewarded: RewardedAd? = null
    private var rewardedLoadedAt = 0L
    private var childDirected: Boolean? = null

    override fun applyPrivacy(privacy: Privacy) {
        childDirected = privacy.childDirected
        applyRequestConfiguration()
    }

    private fun applyRequestConfiguration() {
        val builder = MobileAds.getRequestConfiguration().toBuilder()
        val testIds = stringList("testDeviceIds")
        if (testIds.isNotEmpty()) builder.setTestDeviceIds(testIds)
        when (childDirected) {
            true -> builder.setTagForChildDirectedTreatment(
                RequestConfiguration.TAG_FOR_CHILD_DIRECTED_TREATMENT_TRUE)
            false -> builder.setTagForChildDirectedTreatment(
                RequestConfiguration.TAG_FOR_CHILD_DIRECTED_TREATMENT_FALSE)
            null -> Unit
        }
        MobileAds.setRequestConfiguration(builder.build())
    }

    override fun startSdk(done: (Boolean, String?) -> Unit) {
        applyRequestConfiguration()
        // Google recommends initializing on a background thread.
        Thread {
            try {
                MobileAds.initialize(host.appContext) { status ->
                    val states = status.adapterStatusMap.entries.joinToString { (k, v) ->
                        "${k.substringAfterLast('.')}=${v.initializationState}"
                    }
                    done(true, states.ifEmpty { null })
                }
            } catch (t: Throwable) {
                done(false, t.message ?: t.javaClass.simpleName)
            }
        }.start()
    }

    private fun request(): AdRequest = AdRequest.Builder().build()

    private fun LoadAdError.toFailure() = AdFailure(message, code)

    // -------------------------------------------------------------- loading

    override fun loadInterstitial(unitId: String, done: (AdFailure?) -> Unit) {
        InterstitialAd.load(host.appContext, unitId, request(), object : InterstitialAdLoadCallback() {
            override fun onAdLoaded(ad: InterstitialAd) {
                interstitial = ad
                interstitialLoadedAt = SystemClock.elapsedRealtime()
                done(null)
            }

            override fun onAdFailedToLoad(error: LoadAdError) = done(error.toFailure())
        })
    }

    override fun loadRewarded(unitId: String, done: (AdFailure?) -> Unit) {
        RewardedAd.load(host.appContext, unitId, request(), object : RewardedAdLoadCallback() {
            override fun onAdLoaded(ad: RewardedAd) {
                rewarded = ad
                rewardedLoadedAt = SystemClock.elapsedRealtime()
                done(null)
            }

            override fun onAdFailedToLoad(error: LoadAdError) = done(error.toFailure())
        })
    }

    override fun loadBanner(
        bannerId: Int,
        unitId: String,
        size: BannerSizeName,
        availableWidthDp: Int,
        done: (BannerHandle?, AdFailure?) -> Unit,
    ) {
        val width = if (availableWidthDp > 0) availableWidthDp else screenWidthDp()
        val adSize = when (size) {
            BannerSizeName.banner -> AdSize.BANNER
            BannerSizeName.largeBanner -> AdSize.LARGE_BANNER
            BannerSizeName.mediumRectangle -> AdSize.MEDIUM_RECTANGLE
            BannerSizeName.leaderboard -> AdSize.LEADERBOARD
            BannerSizeName.adaptive -> AdSize.getLargeAnchoredAdaptiveBannerAdSize(adContext, width)
        }
        val view = AdView(adContext)
        view.setAdUnitId(unitId)
        view.setAdSize(adSize)
        var loaded = false
        view.adListener = object : AdListener() {
            override fun onAdLoaded() {
                if (loaded) return // refreshes
                loaded = true
                val s = view.adSize ?: adSize
                done(BannerHandle(view, s.width, s.height) { view.destroy() }, null)
            }

            override fun onAdFailedToLoad(error: LoadAdError) {
                if (!loaded) {
                    view.destroy()
                    done(null, error.toFailure())
                }
            }

            override fun onAdImpression() = bannerEvent(bannerId, Events.IMPRESSION)
            override fun onAdClicked() = bannerEvent(bannerId, Events.CLICKED)
        }
        view.loadAd(request())
    }

    // -------------------------------------------------------------- showing

    override fun isReady(format: String): Boolean {
        val now = SystemClock.elapsedRealtime()
        return when (format) {
            Formats.INTERSTITIAL -> interstitial != null && now - interstitialLoadedAt < FULLSCREEN_TTL_MS
            Formats.REWARDED -> rewarded != null && now - rewardedLoadedAt < FULLSCREEN_TTL_MS
            else -> false
        }
    }

    private fun callback(format: String, onDone: () -> Unit) = object : FullScreenContentCallback() {
        override fun onAdShowedFullScreenContent() = emit(format, Events.SHOWN)
        override fun onAdImpression() = emit(format, Events.IMPRESSION)
        override fun onAdClicked() = emit(format, Events.CLICKED)
        override fun onAdDismissedFullScreenContent() {
            onDone()
            emit(format, Events.DISMISSED)
        }

        override fun onAdFailedToShowFullScreenContent(error: AdError) {
            onDone()
            emit(format, Events.FAILED_TO_SHOW, mapOf("message" to error.message, "code" to error.code))
        }
    }

    override fun show(format: String, activity: Activity): String? {
        if (!isReady(format)) {
            clear(format)
            return "no $format ready"
        }
        when (format) {
            Formats.INTERSTITIAL -> {
                val ad = interstitial ?: return "no interstitial ready"
                interstitial = null
                ad.fullScreenContentCallback = callback(format) {}
                ad.show(activity)
            }
            Formats.REWARDED -> {
                val ad = rewarded ?: return "no rewarded ready"
                rewarded = null
                ad.fullScreenContentCallback = callback(format) {}
                ad.show(activity) { item ->
                    emit(format, Events.REWARDED, mapOf("rewardType" to item.type, "rewardAmount" to item.amount))
                }
            }
            else -> return "unsupported format $format"
        }
        return null
    }

    private fun clear(format: String) {
        when (format) {
            Formats.INTERSTITIAL -> interstitial = null
            Formats.REWARDED -> rewarded = null
        }
    }
}
