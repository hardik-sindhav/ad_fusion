package com.adfusion.ad_fusion

import android.app.Activity
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import com.adfusion.ad_fusion.networks.AdHost
import com.adfusion.ad_fusion.networks.AdMobAdapter
import com.adfusion.ad_fusion.networks.BannerSizeName
import com.adfusion.ad_fusion.networks.Formats
import com.adfusion.ad_fusion.networks.LiftoffAdapter
import com.adfusion.ad_fusion.networks.MetaAdapter
import com.adfusion.ad_fusion.networks.NetworkAdapter
import com.adfusion.ad_fusion.networks.Privacy
import com.adfusion.ad_fusion.networks.UnityAdapter
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * AdFusion: AdMob, Meta Audience Network, Unity Ads and Liftoff (Vungle)
 * behind one method channel. The fallback waterfall runs on the Dart side;
 * this class loads and shows single ads on the network Dart asks for.
 */
class AdFusionPlugin : FlutterPlugin, MethodChannel.MethodCallHandler, ActivityAware, AdHost {

    private lateinit var channel: MethodChannel
    private lateinit var context: Context
    private val mainHandler = Handler(Looper.getMainLooper())
    private val banners = BannerRegistry()
    private val adapters = LinkedHashMap<String, NetworkAdapter>()

    override var activity: Activity? = null
        private set
    override val appContext: Context get() = context
    override var debugLogs: Boolean = false
        private set

    // ------------------------------------------------------------ lifecycle

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, CHANNEL)
        channel.setMethodCallHandler(this)
        binding.platformViewRegistry.registerViewFactory(BANNER_VIEW_TYPE, BannerViewFactory(banners))
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        banners.disposeAll()
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding.activity
    }

    override fun onDetachedFromActivityForConfigChanges() {
        activity = null
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        activity = binding.activity
    }

    override fun onDetachedFromActivity() {
        activity = null
    }

    // ---------------------------------------------------------------- host

    override fun emit(network: String, format: String, type: String, extras: Map<String, Any?>) {
        val args = HashMap<String, Any?>(extras)
        args["network"] = network
        args["format"] = format
        args["type"] = type
        runOnMain {
            try {
                channel.invokeMethod("onAdEvent", args)
            } catch (t: Throwable) {
                Log.w(TAG, "could not deliver event $type", t)
            }
        }
    }

    private fun runOnMain(block: () -> Unit) {
        if (Looper.myLooper() == Looper.getMainLooper()) block() else mainHandler.post(block)
    }

    // ------------------------------------------------------------- channel

    override fun onMethodCall(call: MethodCall, rawResult: MethodChannel.Result) {
        val result = OnceResult(rawResult, mainHandler)
        try {
            when (call.method) {
                "initialize" -> initialize(call, result)
                "load" -> load(call, result)
                "isReady" -> isReady(call, result)
                "show" -> show(call, result)
                "disposeBanner" -> {
                    (call.argument<Number>("bannerId"))?.toInt()?.let { banners.dispose(it) }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (t: Throwable) {
            Log.e(TAG, "${call.method} failed", t)
            result.error("ad_fusion_error", t.message ?: t.javaClass.simpleName, null)
        }
    }

    private fun initialize(call: MethodCall, result: OnceResult) {
        debugLogs = call.argument<Boolean>("debugLogs") ?: false
        val networks = call.argument<Map<String, Any?>>("networks") ?: emptyMap()
        val privacy = Privacy.from(call.argument<Map<String, Any?>>("privacy"))

        val statuses = LinkedHashMap<String, Any?>()
        val toStart = ArrayList<NetworkAdapter>()
        for ((id, rawConfig) in networks) {
            val cfg = rawConfig as? Map<*, *> ?: continue
            if (cfg["enabled"] == false) continue
            val adapter = adapterFor(id)
            if (adapter == null) {
                statuses[id] = status(false, sdkMissingMessage(id))
                continue
            }
            adapter.config = cfg
            try {
                adapter.applyPrivacy(privacy)
            } catch (t: Throwable) {
                Log.w(TAG, "[$id] privacy flags not applied", t)
            }
            toStart.add(adapter)
        }

        if (toStart.isEmpty()) {
            result.success(statuses)
            return
        }
        var remaining = toStart.size
        for (adapter in toStart) {
            adapter.ensureInitialized { ok, message ->
                statuses[adapter.id] = status(ok, message)
                remaining -= 1
                if (remaining == 0) result.success(statuses)
            }
        }
    }

    private fun status(ok: Boolean, message: String?) =
        mapOf("initialized" to ok, "message" to message)

    private fun load(call: MethodCall, result: OnceResult) {
        val format = call.argument<String>("format")
        val networkId = call.argument<String>("network")
        val unitId = call.argument<String>("unitId")
        if (format == null || networkId == null || unitId.isNullOrBlank()) {
            result.success(failure("missing format, network or unitId", null))
            return
        }
        val adapter = adapters[networkId]
        if (adapter == null) {
            val reason = if (adapterFor(networkId) == null) sdkMissingMessage(networkId)
            else "$networkId was not enabled in AdFusion.initialize()"
            result.success(failure(reason, null))
            return
        }
        when (format) {
            Formats.BANNER -> {
                val bannerId = call.argument<Number>("bannerId")?.toInt()
                if (bannerId == null) {
                    result.success(failure("missing bannerId", null))
                    return
                }
                adapter.loadBannerAd(
                    bannerId,
                    unitId,
                    BannerSizeName.from(call.argument<String>("size")),
                    call.argument<Number>("width")?.toInt() ?: -1,
                ) { handle, failure ->
                    if (handle != null) {
                        banners.put(bannerId, handle)
                        result.success(mapOf("success" to true, "width" to handle.widthDp, "height" to handle.heightDp))
                    } else {
                        result.success(failure(failure?.message ?: "no fill", failure?.code))
                    }
                }
            }
            Formats.INTERSTITIAL, Formats.REWARDED -> adapter.loadFullscreen(format, unitId) { failure ->
                if (failure == null) result.success(mapOf("success" to true))
                else result.success(failure(failure.message, failure.code))
            }
            else -> result.success(failure("unsupported format $format", null))
        }
    }

    private fun failure(message: String, code: Int?) =
        mapOf("success" to false, "message" to message, "code" to code)

    private fun readyAdapter(format: String, networks: List<String>): NetworkAdapter? =
        networks.firstNotNullOfOrNull { id ->
            adapters[id]?.takeIf {
                try {
                    it.isSdkReady && it.isReady(format)
                } catch (t: Throwable) {
                    false
                }
            }
        }

    private fun isReady(call: MethodCall, result: OnceResult) {
        val format = call.argument<String>("format") ?: return result.success(null)
        val networks = call.argument<List<String>>("networks") ?: emptyList()
        result.success(readyAdapter(format, networks)?.id)
    }

    private fun show(call: MethodCall, result: OnceResult) {
        val format = call.argument<String>("format")
        val networks = call.argument<List<String>>("networks") ?: emptyList()
        val activity = this.activity
        if (format == null) return result.success(failure("missing format", null))
        if (activity == null || activity.isFinishing) {
            return result.success(failure("no foreground activity to show the ad in", null))
        }
        // Try every network that has an ad ready, in order.
        val errors = ArrayList<String>()
        for (id in networks) {
            val adapter = adapters[id] ?: continue
            val ready = try {
                adapter.isSdkReady && adapter.isReady(format)
            } catch (t: Throwable) {
                false
            }
            if (!ready) continue
            val error = try {
                adapter.show(format, activity)
            } catch (t: Throwable) {
                t.message ?: t.javaClass.simpleName
            }
            if (error == null) {
                result.success(mapOf("success" to true, "network" to id))
                return
            }
            errors.add("$id: $error")
        }
        result.success(failure(if (errors.isEmpty()) "no $format ready" else errors.joinToString("; "), null))
    }

    // ------------------------------------------------------------ adapters

    /** Returns the adapter for [id], or null if its SDK is not on the classpath. */
    private fun adapterFor(id: String): NetworkAdapter? {
        adapters[id]?.let { return it }
        val probe = when (id) {
            "admob" -> "com.google.android.gms.ads.MobileAds"
            "meta" -> "com.facebook.ads.AudienceNetworkAds"
            "unity" -> "com.unity3d.ads.InterstitialAd"
            "liftoff" -> "com.vungle.ads.VungleAds"
            else -> return null
        }
        if (!classExists(probe)) {
            Log.w(TAG, sdkMissingMessage(id))
            return null
        }
        val adapter = when (id) {
            "admob" -> AdMobAdapter(this)
            "meta" -> MetaAdapter(this)
            "unity" -> UnityAdapter(this)
            "liftoff" -> LiftoffAdapter(this)
            else -> return null
        }
        adapters[id] = adapter
        return adapter
    }

    private fun classExists(name: String): Boolean = try {
        Class.forName(name, false, javaClass.classLoader)
        true
    } catch (_: Throwable) {
        false
    }

    private fun sdkMissingMessage(id: String) =
        "the $id SDK is excluded from this build (adFusion.exclude.$id=true in gradle.properties)"

    companion object {
        private const val TAG = "AdFusion"
        const val CHANNEL = "ad_fusion"
        const val BANNER_VIEW_TYPE = "ad_fusion/banner"
    }
}

/** A [MethodChannel.Result] that replies at most once, on the main thread. */
class OnceResult(private val delegate: MethodChannel.Result, private val handler: Handler) {
    private var done = false

    private fun reply(block: () -> Unit) {
        val run = {
            if (!done) {
                done = true
                block()
            }
        }
        if (Looper.myLooper() == Looper.getMainLooper()) run() else handler.post(run)
    }

    fun success(value: Any?) = reply { delegate.success(value) }
    fun error(code: String, message: String?, details: Any?) = reply { delegate.error(code, message, details) }
    fun notImplemented() = reply { delegate.notImplemented() }
}
