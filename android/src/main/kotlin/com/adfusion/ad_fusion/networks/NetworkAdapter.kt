package com.adfusion.ad_fusion.networks

import android.app.Activity
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.View

/** Ad formats, matching the Dart `AdFormat` names. */
object Formats {
    const val BANNER = "banner"
    const val INTERSTITIAL = "interstitial"
    const val REWARDED = "rewarded"
}

/** Event names, matching the Dart `AdEventType` names. */
object Events {
    const val SHOWN = "shown"
    const val IMPRESSION = "impression"
    const val CLICKED = "clicked"
    const val DISMISSED = "dismissed"
    const val FAILED_TO_SHOW = "failedToShow"
    const val REWARDED = "rewarded"
}

/** What the adapters need from the plugin. */
interface AdHost {
    val appContext: Context
    val activity: Activity?
    val debugLogs: Boolean

    /** Sends an `onAdEvent` call to Dart. Safe to call from any thread. */
    fun emit(network: String, format: String, type: String, extras: Map<String, Any?> = emptyMap())
}

/** Error passed back to Dart for a failed load. */
data class AdFailure(val message: String, val code: Int? = null)

/** Privacy signals sent from Dart. A null value means "not set". */
data class Privacy(
    val gdprConsent: Boolean?,
    val ccpaDoNotSell: Boolean?,
    val childDirected: Boolean?,
) {
    companion object {
        fun from(map: Map<*, *>?): Privacy = Privacy(
            gdprConsent = map?.get("gdprConsent") as? Boolean,
            ccpaDoNotSell = map?.get("ccpaDoNotSell") as? Boolean,
            childDirected = map?.get("childDirected") as? Boolean,
        )
    }
}

/** Sizes, matching the Dart `AdFusionBannerSize` names. */
enum class BannerSizeName { banner, largeBanner, mediumRectangle, leaderboard, adaptive;

    companion object {
        fun from(value: Any?): BannerSizeName =
            entries.firstOrNull { it.name == value } ?: adaptive
    }
}

/** A loaded banner view. [widthDp] of -1 means "fill the available width". */
class BannerHandle(
    val view: View,
    val widthDp: Int,
    val heightDp: Int,
    private val onDestroy: () -> Unit,
) {
    private var destroyed = false

    fun destroy() {
        if (destroyed) return
        destroyed = true
        (view.parent as? android.view.ViewGroup)?.removeView(view)
        try {
            onDestroy()
        } catch (t: Throwable) {
            Log.w("AdFusion", "banner destroy failed", t)
        }
    }
}

/**
 * Base class for one ad network. Handles SDK initialization state, coalesces
 * concurrent loads of the same format, and keeps every callback on the main
 * thread.
 */
abstract class NetworkAdapter(protected val host: AdHost) {

    /** Network id, matching the Dart `AdNetwork` names. */
    abstract val id: String

    /** Network specific config from Dart (`AdNetworkConfig.toMap()`). */
    var config: Map<*, *> = emptyMap<String, Any?>()

    private enum class InitState { NOT_STARTED, STARTING, READY, FAILED }

    private var initState = InitState.NOT_STARTED
    private var initMessage: String? = null
    private val initWaiters = mutableListOf<(Boolean, String?) -> Unit>()
    private val pendingLoads = HashMap<String, MutableList<(AdFailure?) -> Unit>>()

    protected val mainHandler = Handler(Looper.getMainLooper())

    /** Runs [block] on the main thread (immediately if already there). */
    protected fun main(block: () -> Unit) {
        if (Looper.myLooper() == Looper.getMainLooper()) block() else mainHandler.post(block)
    }

    protected fun log(message: String) {
        if (host.debugLogs) Log.d("AdFusion", "[$id] $message")
    }

    protected fun emit(format: String, type: String, extras: Map<String, Any?> = emptyMap()) =
        host.emit(id, format, type, extras)

    protected fun string(key: String): String? =
        (config[key] as? String)?.takeIf { it.isNotBlank() }

    protected fun bool(key: String): Boolean = config[key] as? Boolean ?: false

    @Suppress("UNCHECKED_CAST")
    protected fun stringList(key: String): List<String> =
        (config[key] as? List<*>)?.filterIsInstance<String>() ?: emptyList()

    /** Context for creating ad objects: the activity when there is one. */
    protected val adContext: Context get() = host.activity ?: host.appContext

    // ------------------------------------------------------------------ init

    /** Applies privacy flags. Called before initialization and on re-init. */
    open fun applyPrivacy(privacy: Privacy) {}

    /** Starts the SDK and calls [done] exactly once on the main thread. */
    protected abstract fun startSdk(done: (Boolean, String?) -> Unit)

    val isSdkReady: Boolean get() = initState == InitState.READY
    val lastInitMessage: String? get() = initMessage

    /** Initializes once; retries if a previous attempt failed. */
    fun ensureInitialized(callback: (Boolean, String?) -> Unit) {
        when (initState) {
            InitState.READY -> callback(true, initMessage)
            InitState.STARTING -> initWaiters.add(callback)
            InitState.NOT_STARTED, InitState.FAILED -> {
                initState = InitState.STARTING
                initWaiters.add(callback)
                var finished = false
                try {
                    startSdk { ok, message ->
                        main {
                            if (finished) return@main
                            finished = true
                            initState = if (ok) InitState.READY else InitState.FAILED
                            initMessage = message
                            log(if (ok) "initialized" else "initialization failed: $message")
                            val waiters = initWaiters.toList()
                            initWaiters.clear()
                            waiters.forEach { it(ok, message) }
                        }
                    }
                } catch (t: Throwable) {
                    finished = true
                    initState = InitState.FAILED
                    initMessage = t.message ?: t.javaClass.simpleName
                    val waiters = initWaiters.toList()
                    initWaiters.clear()
                    waiters.forEach { it(false, initMessage) }
                }
            }
        }
    }

    // --------------------------------------------------------------- loading

    /**
     * Loads an interstitial or rewarded ad. If one is already cached the
     * callback fires immediately; concurrent calls share one request.
     */
    fun loadFullscreen(format: String, unitId: String, callback: (AdFailure?) -> Unit) {
        ensureInitialized { ok, message ->
            if (!ok) {
                callback(AdFailure("SDK not initialized: ${message ?: "unknown error"}"))
                return@ensureInitialized
            }
            if (isReady(format)) {
                callback(null)
                return@ensureInitialized
            }
            val waiting = pendingLoads[format]
            if (waiting != null) {
                waiting.add(callback)
                return@ensureInitialized
            }
            val list = mutableListOf(callback)
            pendingLoads[format] = list
            var finished = false
            val finish: (AdFailure?) -> Unit = { failure ->
                main {
                    if (!finished) {
                        finished = true
                        pendingLoads.remove(format)
                        list.forEach { it(failure) }
                    }
                }
            }
            try {
                when (format) {
                    Formats.INTERSTITIAL -> loadInterstitial(unitId, finish)
                    Formats.REWARDED -> loadRewarded(unitId, finish)
                    else -> finish(AdFailure("unsupported format $format"))
                }
            } catch (t: Throwable) {
                finish(AdFailure(t.message ?: t.javaClass.simpleName))
            }
        }
    }

    /** Loads a banner and calls [callback] once on the main thread. */
    fun loadBannerAd(
        bannerId: Int,
        unitId: String,
        size: BannerSizeName,
        availableWidthDp: Int,
        callback: (BannerHandle?, AdFailure?) -> Unit,
    ) {
        ensureInitialized { ok, message ->
            if (!ok) {
                callback(null, AdFailure("SDK not initialized: ${message ?: "unknown error"}"))
                return@ensureInitialized
            }
            var finished = false
            val finish: (BannerHandle?, AdFailure?) -> Unit = { handle, failure ->
                main {
                    if (!finished) {
                        finished = true
                        callback(handle, failure)
                    }
                }
            }
            try {
                loadBanner(bannerId, unitId, size, availableWidthDp, finish)
            } catch (t: Throwable) {
                finish(null, AdFailure(t.message ?: t.javaClass.simpleName))
            }
        }
    }

    protected abstract fun loadInterstitial(unitId: String, done: (AdFailure?) -> Unit)
    protected abstract fun loadRewarded(unitId: String, done: (AdFailure?) -> Unit)
    protected abstract fun loadBanner(
        bannerId: Int,
        unitId: String,
        size: BannerSizeName,
        availableWidthDp: Int,
        done: (BannerHandle?, AdFailure?) -> Unit,
    )

    /** True when a valid (not expired) ad of [format] is cached. */
    abstract fun isReady(format: String): Boolean

    /**
     * Shows the cached ad of [format]. Returns null if showing started (the
     * outcome arrives as events), or an error message.
     */
    abstract fun show(format: String, activity: Activity): String?

    protected fun bannerEvent(bannerId: Int, type: String, extras: Map<String, Any?> = emptyMap()) =
        emit(Formats.BANNER, type, extras + mapOf("bannerId" to bannerId))

    /** Screen width in dp, used when the Dart side cannot provide one. */
    protected fun screenWidthDp(): Int {
        val dm = host.appContext.resources.displayMetrics
        return (dm.widthPixels / dm.density).toInt()
    }

    protected fun dpToPx(dp: Int): Int =
        (dp * host.appContext.resources.displayMetrics.density + 0.5f).toInt()

    companion object {
        /** Full-screen ads older than this are treated as expired. */
        const val FULLSCREEN_TTL_MS = 55L * 60L * 1000L
    }
}
