package com.adfusion.ad_fusion

import android.content.Context
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import com.adfusion.ad_fusion.networks.BannerHandle
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory

/** Loaded banners, keyed by the id the Dart side generated. */
class BannerRegistry {
    private val banners = HashMap<Int, BannerHandle>()
    private val cancelled = HashSet<Int>()

    fun put(id: Int, handle: BannerHandle) {
        if (cancelled.remove(id)) {
            handle.destroy() // Dart gave up on this request (timeout).
            return
        }
        banners[id] = handle
    }

    fun get(id: Int): BannerHandle? = banners[id]

    /** Destroys [id], or remembers to destroy it if it is still loading. */
    fun dispose(id: Int) {
        val handle = banners.remove(id)
        if (handle != null) handle.destroy() else cancelled.add(id)
    }

    fun disposeAll() {
        banners.values.forEach { it.destroy() }
        banners.clear()
        cancelled.clear()
    }
}

class BannerViewFactory(private val registry: BannerRegistry) :
    PlatformViewFactory(StandardMessageCodec.INSTANCE) {

    override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
        val bannerId = ((args as? Map<*, *>)?.get("bannerId") as? Number)?.toInt()
        val handle = bannerId?.let { registry.get(it) }
        return BannerPlatformView(context, handle)
    }
}

private class BannerPlatformView(context: Context, private val handle: BannerHandle?) : PlatformView {

    private val container = FrameLayout(context)

    init {
        val adView = handle?.view
        if (adView != null) {
            (adView.parent as? ViewGroup)?.removeView(adView)
            val width = if (handle.widthDp < 0) ViewGroup.LayoutParams.MATCH_PARENT
            else ViewGroup.LayoutParams.WRAP_CONTENT
            container.addView(adView, FrameLayout.LayoutParams(width, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.CENTER))
        }
    }

    override fun getView(): View = container

    override fun dispose() {
        // The ad itself is destroyed by `disposeBanner` from Dart; a widget
        // rebuild can attach the same ad to a new platform view.
        container.removeAllViews()
    }
}
