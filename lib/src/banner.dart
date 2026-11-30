import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'ad_fusion_core.dart';
import 'types.dart';

/// A banner ad that runs the AdFusion waterfall
/// (default AdMob → Liftoff → Meta → Unity) and shows the first fill.
///
/// If every network fails, the widget collapses to [placeholder] (or nothing)
/// and retries after [retryInterval].
///
/// ```dart
/// const AdFusionBanner(size: AdFusionBannerSize.adaptive)
/// ```
class AdFusionBanner extends StatefulWidget {
  const AdFusionBanner({
    super.key,
    this.size = AdFusionBannerSize.adaptive,
    this.waterfall,
    this.placeholder,
    this.retryInterval = const Duration(seconds: 30),
    this.onLoaded,
    this.onFailed,
    this.useHybridComposition = true,
  });

  final AdFusionBannerSize size;

  /// Overrides the configured banner order for this banner.
  final List<AdNetwork>? waterfall;

  /// Shown while loading and when no network filled. Defaults to nothing.
  final Widget? placeholder;

  /// How long to wait before re-running the waterfall after a full failure.
  /// Set to [Duration.zero] to never retry.
  final Duration retryInterval;

  /// Called with the network that filled the banner.
  final void Function(AdNetwork network)? onLoaded;

  /// Called when every network failed.
  final void Function(AdLoadResult result)? onFailed;

  /// Hybrid composition gives the most accurate impression and click
  /// tracking. Set to `false` to use texture layer composition instead.
  final bool useHybridComposition;

  @override
  State<AdFusionBanner> createState() => _AdFusionBannerState();
}

class _AdFusionBannerState extends State<AdFusionBanner> {
  static const String _viewType = 'ad_fusion/banner';

  LoadedBanner? _banner;
  bool _loading = false;
  bool _disposed = false;
  Timer? _retry;
  double? _width;

  @override
  void didUpdateWidget(covariant AdFusionBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.size != widget.size ||
        !listEquals(oldWidget.waterfall, widget.waterfall)) {
      _reload();
    }
  }

  void _reload() {
    final old = _banner;
    _banner = null;
    if (old != null) AdFusion.instance.disposeBanner(old.bannerId);
    _retry?.cancel();
    _loading = false;
    if (_width != null) _load(_width!);
    if (mounted) setState(() {});
  }

  Future<void> _load(double width) async {
    if (_loading || _disposed) return;
    if (!AdFusion.instance.isInitialized) {
      _scheduleRetry(const Duration(seconds: 2));
      return;
    }
    _loading = true;
    AdLoadResult? failure;
    final banner = await AdFusion.instance.loadBanner(
      size: widget.size,
      availableWidth: width,
      waterfall: widget.waterfall,
      onResult: (r) {
        if (!r.isSuccess) failure = r;
      },
    );
    _loading = false;
    if (_disposed) {
      if (banner != null) AdFusion.instance.disposeBanner(banner.bannerId);
      return;
    }
    if (banner != null) {
      setState(() => _banner = banner);
      widget.onLoaded?.call(banner.network);
    } else {
      if (failure != null) widget.onFailed?.call(failure!);
      _scheduleRetry(widget.retryInterval);
    }
  }

  void _scheduleRetry(Duration delay) {
    _retry?.cancel();
    if (delay == Duration.zero || _disposed) return;
    _retry = Timer(delay, () {
      if (!_disposed && _width != null) _load(_width!);
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _retry?.cancel();
    final b = _banner;
    if (b != null) AdFusion.instance.disposeBanner(b.bannerId);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width;
        if (_width == null) {
          _width = width;
          // Start loading after this frame so the width is final.
          WidgetsBinding.instance.addPostFrameCallback((_) => _load(width));
        }
        final banner = _banner;
        if (banner == null) {
          return widget.placeholder ?? const SizedBox.shrink();
        }
        final w = banner.width > 0 ? banner.width : width;
        return SizedBox(
          width: w,
          height: banner.height,
          child: _platformView(banner.bannerId),
        );
      },
    );
  }

  Widget _platformView(int bannerId) {
    final params = <String, Object?>{'bannerId': bannerId};
    return PlatformViewLink(
      key: ValueKey(bannerId),
      viewType: _viewType,
      surfaceFactory: (context, controller) => AndroidViewSurface(
        controller: controller as AndroidViewController,
        gestureRecognizers: const <Factory<OneSequenceGestureRecognizer>>{},
        hitTestBehavior: PlatformViewHitTestBehavior.opaque,
      ),
      onCreatePlatformView: (params0) {
        final controller = widget.useHybridComposition
            ? PlatformViewsService.initExpensiveAndroidView(
                id: params0.id,
                viewType: _viewType,
                layoutDirection:
                    Directionality.maybeOf(context) ?? TextDirection.ltr,
                creationParams: params,
                creationParamsCodec: const StandardMessageCodec(),
                onFocus: () => params0.onFocusChanged(true),
              )
            : PlatformViewsService.initSurfaceAndroidView(
                id: params0.id,
                viewType: _viewType,
                layoutDirection:
                    Directionality.maybeOf(context) ?? TextDirection.ltr,
                creationParams: params,
                creationParamsCodec: const StandardMessageCodec(),
                onFocus: () => params0.onFocusChanged(true),
              );
        controller
          ..addOnPlatformViewCreatedListener(params0.onPlatformViewCreated)
          ..create();
        return controller;
      },
    );
  }
}
