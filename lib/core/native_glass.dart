import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../data/providers.dart';

bool get usesNativeGlass =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

/// UIKit draws and handles the control, including its interactive glass.
/// [sizingChild] only measures the Flutter layout; it never paints or handles taps.
class NativeGlassControl extends ConsumerStatefulWidget {
  const NativeGlassControl({
    super.key,
    required this.kind,
    required this.properties,
    required this.sizingChild,
    this.onChanged,
    this.interactive = true,
    this.bleed,
  });

  final String kind;
  final Map<String, Object> properties;
  final Widget sizingChild;
  final ValueChanged<Object?>? onChanged;
  final bool interactive;

  /// Extra transparent canvas around the control so iOS 26 Liquid Glass
  /// press-and-drag stretching expands naturally without hitting a clip box.
  final double? bleed;

  @override
  ConsumerState<NativeGlassControl> createState() => _NativeGlassControlState();
}

class _NativeGlassControlState extends ConsumerState<NativeGlassControl> {
  MethodChannel? channel;
  Map<String, Object>? _lastSentConfig;
  ModalRoute<dynamic>? _route;
  Animation<double>? _primaryAnim;
  Animation<double>? _secondaryAnim;
  bool _transitioning = false;
  bool _hasMountedPlatform = false;

  double get _effectiveBleed {
    if (widget.bleed != null) return widget.bleed!;
    if (!widget.interactive) return 0.0;
    if (widget.kind == 'button' && widget.properties['glass'] == false) {
      return 0.0;
    }
    if (widget.kind == 'switch') return 4.0;
    if (widget.kind == 'button' && widget.properties['large'] == true) {
      return 10.0;
    }
    return 8.0;
  }

  bool _isRouteTransitioning(ModalRoute<dynamic>? route) {
    if (route == null) return false;
    // During the initial offstage Hero-layout frame, ModalRoute temporarily
    // exposes a completed animation; keep platform views deferred until the
    // route is onstage and its slide animation has finished.
    if (route.offstage) return true;
    final primary = route.animation;
    final secondary = route.secondaryAnimation;
    final primaryBusy = primary != null && primary.value < 1.0;
    final secondaryBusy = secondary != null && secondary.value > 0.0;
    return primaryBusy || secondaryBusy;
  }

  void _attachRoute(ModalRoute<dynamic>? next) {
    final nextPrimary = next?.animation;
    final nextSecondary = next?.secondaryAnimation;
    if (_primaryAnim != nextPrimary) {
      _primaryAnim?.removeListener(_onRouteAnimationTick);
      _primaryAnim = nextPrimary;
      _primaryAnim?.addListener(_onRouteAnimationTick);
    }
    if (_secondaryAnim != nextSecondary) {
      _secondaryAnim?.removeListener(_onRouteAnimationTick);
      _secondaryAnim = nextSecondary;
      _secondaryAnim?.addListener(_onRouteAnimationTick);
    }
    _route = next;
    _transitioning = _isRouteTransitioning(_route);
    if (!_transitioning) _hasMountedPlatform = true;
  }

  void _detachRoute() {
    _primaryAnim?.removeListener(_onRouteAnimationTick);
    _secondaryAnim?.removeListener(_onRouteAnimationTick);
    _primaryAnim = null;
    _secondaryAnim = null;
    _route = null;
  }

  void _onRouteAnimationTick() {
    final next = _isRouteTransitioning(_route);
    if (next == _transitioning) return;
    if (!mounted) return;
    setState(() {
      _transitioning = next;
      if (!next) _hasMountedPlatform = true;
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _attachRoute(ModalRoute.of(context));
  }

  bool _configEquals(Map<String, Object>? a, Map<String, Object> b) {
    if (a == null || a.length != b.length) return false;
    for (final entry in b.entries) {
      final other = a[entry.key];
      final value = entry.value;
      if (value is List && other is List) {
        if (!listEquals(value, other)) return false;
      } else if (other != value) {
        return false;
      }
    }
    return true;
  }

  Map<String, Object> configuration(BuildContext context) => {
    ...widget.properties,
    'kind': widget.kind,
    'bleed': _effectiveBleed,
    'dark': Theme.of(context).brightness == Brightness.dark,
    'opaque':
        ref.read(settingsProvider)['opaque'] == 'true' ||
        MediaQuery.highContrastOf(context),
    'reducedMotion':
        MediaQuery.disableAnimationsOf(context) ||
        ref.read(settingsProvider)['animations'] == 'reduced',
    'textScale': MediaQuery.textScalerOf(context).scale(14) / 14,
  };

  @override
  void dispose() {
    _detachRoute();
    channel?.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(settingsProvider);
    final config = configuration(context);
    final bleed = _effectiveBleed;
    final showProxy = _transitioning;
    final mountPlatform = _hasMountedPlatform || !showProxy;
    if (mountPlatform) _hasMountedPlatform = true;

    // Only send updates when configuration actually changes so UIKit does not
    // recreate UIButton.Configuration mid-tap during unrelated rebuilds.
    final currentChannel = channel;
    if (currentChannel != null &&
        mountPlatform &&
        !_configEquals(_lastSentConfig, config)) {
      _lastSentConfig = config;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && channel == currentChannel) {
          currentChannel.invokeMethod<void>('update', config);
        }
      });
    }

    Widget? platform;
    if (mountPlatform) {
      Widget view = UiKitView(
        viewType: 'dreamspace/native-glass',
        creationParams: config,
        creationParamsCodec: const StandardMessageCodec(),
        gestureRecognizers: widget.interactive
            ? {
                Factory<OneSequenceGestureRecognizer>(
                  EagerGestureRecognizer.new,
                ),
              }
            : const {},
        onPlatformViewCreated: (id) {
          if (!mounted) return;
          channel = MethodChannel('dreamspace/native-glass/$id');
          channel!.setMethodCallHandler((call) async {
            if (mounted && call.method == 'change') {
              widget.onChanged?.call(call.arguments);
            }
          });
          // Creation may finish after a rebuild; update only if config drifted.
          final latest = configuration(context);
          _lastSentConfig = latest;
          if (!_configEquals(config, latest)) {
            channel!.invokeMethod<void>('update', latest);
          }
        },
      );
      if (!widget.interactive) {
        view = ExcludeSemantics(child: view);
      }
      // Keep IgnorePointer + Offstage permanently in the tree around UiKitView
      // so toggling transition visibility never unmounts/recreates the native view.
      platform = IgnorePointer(
        ignoring: !widget.interactive || showProxy,
        child: Offstage(offstage: showProxy, child: view),
      );
    }

    return Stack(
      fit: StackFit.passthrough,
      clipBehavior: Clip.none,
      children: [
        ExcludeSemantics(
          child: IgnorePointer(
            child: Opacity(opacity: 0, child: widget.sizingChild),
          ),
        ),
        if (platform != null)
          Positioned(
            key: const ValueKey('native-glass-platform'),
            left: -bleed,
            right: -bleed,
            top: -bleed,
            bottom: -bleed,
            child: platform,
          ),
        if (showProxy && widget.kind != 'surface')
          Positioned.fill(
            key: const ValueKey('native-glass-proxy'),
            child: IgnorePointer(
              child: ExcludeSemantics(
                child: _GlassTransitionProxy(
                  kind: widget.kind,
                  properties: widget.properties,
                  sizingChild: widget.sizingChild,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Lightweight GPU-only stand-in rendered during the ~350ms iOS slide
/// transition so zero native UiKitViews / UIGlassEffect layers need hybrid
/// composition while the route is moving.
class _GlassTransitionProxy extends StatelessWidget {
  const _GlassTransitionProxy({
    required this.kind,
    required this.properties,
    required this.sizingChild,
  });

  final String kind;
  final Map<String, Object> properties;
  final Widget sizingChild;

  @override
  Widget build(BuildContext context) {
    final light = Theme.of(context).brightness == Brightness.light;
    final enabled = properties['enabled'] as bool? ?? true;
    final accent = light ? const Color(0xff6652b8) : const Color(0xff7057cc);
    final foreground = light
        ? const Color(0xff1d1833)
        : const Color(0xfff5f1ff);

    switch (kind) {
      case 'button':
        final prominent = properties['prominent'] as bool? ?? false;
        final large = properties['large'] as bool? ?? false;
        final glass = properties['glass'] as bool? ?? true;
        final fg = prominent ? Colors.white : foreground;
        final bg = !glass
            ? Colors.transparent
            : prominent
            ? (large ? const Color(0xff7f5ee6) : accent)
            : light
            ? Colors.white.withValues(alpha: .72)
            : Colors.white.withValues(alpha: .11);
        final border = !glass
            ? null
            : Border.all(
                color: prominent
                    ? Colors.white.withValues(alpha: .28)
                    : light
                    ? accent.withValues(alpha: .16)
                    : Colors.white.withValues(alpha: .18),
                width: .65,
              );
        return Opacity(
          opacity: enabled ? 1 : .45,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(large ? 28 : 22),
              border: border,
            ),
            child: IconTheme(
              data: IconThemeData(color: fg, size: large ? 20 : 18),
              child: DefaultTextStyle.merge(
                style: TextStyle(color: fg),
                child: Center(child: sizingChild),
              ),
            ),
          ),
        );
      case 'switch':
        final value = properties['value'] as bool? ?? false;
        return Center(
          child: Opacity(
            opacity: enabled ? 1 : .45,
            child: Container(
              width: 51,
              height: 31,
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                color: value
                    ? accent
                    : (light
                          ? Colors.black.withValues(alpha: .12)
                          : Colors.white.withValues(alpha: .18)),
              ),
              child: Align(
                alignment: value ? Alignment.centerRight : Alignment.centerLeft,
                child: Container(
                  width: 27,
                  height: 27,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ),
        );
      case 'segments':
        final labels =
            (properties['labels'] as List?)?.cast<String>() ?? const [];
        final index = properties['index'] as int? ?? 0;
        return Opacity(
          opacity: enabled ? 1 : .45,
          child: Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              color: light
                  ? Colors.black.withValues(alpha: .07)
                  : Colors.white.withValues(alpha: .10),
            ),
            child: Row(
              children: [
                for (var i = 0; i < labels.length; i++)
                  Expanded(
                    child: Container(
                      alignment: Alignment.center,
                      decoration: i == index
                          ? BoxDecoration(
                              borderRadius: BorderRadius.circular(8),
                              color: light
                                  ? Colors.white
                                  : Colors.white.withValues(alpha: .20),
                            )
                          : null,
                      child: Text(
                        labels[i],
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: i == index
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: foreground,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      case 'slider':
        final fraction =
            (((properties['value'] as num?)?.toDouble() ?? 0) / 100).clamp(
              0.0,
              1.0,
            );
        return Center(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              final thumbX = (width - 28).clamp(0.0, width) * fraction;
              return SizedBox(
                height: 28,
                child: Stack(
                  alignment: Alignment.centerLeft,
                  children: [
                    Container(
                      height: 4,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(2),
                        color: light
                            ? Colors.black.withValues(alpha: .12)
                            : Colors.white.withValues(alpha: .18),
                      ),
                    ),
                    FractionallySizedBox(
                      widthFactor: fraction,
                      child: Container(
                        height: 4,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(2),
                          color: accent,
                        ),
                      ),
                    ),
                    Positioned(
                      left: thumbX,
                      child: Container(
                        width: 28,
                        height: 28,
                        decoration: const BoxDecoration(
                          shape: BoxShape.circle,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        );
      default:
        return const SizedBox.shrink();
    }
  }
}

String? nativeSymbol(IconData? icon) => {
  CupertinoIcons.back: 'chevron.left',
  CupertinoIcons.chevron_left: 'chevron.left',
  CupertinoIcons.chevron_right: 'chevron.right',
  CupertinoIcons.chevron_forward: 'chevron.right',
  CupertinoIcons.heart: 'heart',
  CupertinoIcons.heart_fill: 'heart.fill',
  CupertinoIcons.pencil: 'pencil',
  CupertinoIcons.trash: 'trash',
  CupertinoIcons.ellipsis: 'ellipsis',
  CupertinoIcons.calendar: 'calendar',
  CupertinoIcons.add: 'plus',
  CupertinoIcons.plus_circle_fill: 'plus.circle.fill',
  CupertinoIcons.gear: 'gearshape',
  CupertinoIcons.line_horizontal_3: 'line.3.horizontal',
  CupertinoIcons.arrow_up_left_arrow_down_right:
      'arrow.up.left.and.arrow.down.right',
  CupertinoIcons.xmark: 'xmark',
  CupertinoIcons.xmark_circle_fill: 'xmark.circle.fill',
  CupertinoIcons.slider_horizontal_3: 'slider.horizontal.3',
  CupertinoIcons.sparkles: 'sparkles',
  CupertinoIcons.moon_fill: 'moon.fill',
  CupertinoIcons.waveform: 'waveform',
  CupertinoIcons.checkmark_circle_fill: 'checkmark.circle.fill',
  CupertinoIcons.checkmark: 'checkmark',
}[icon];

class NativeGlassButton extends StatelessWidget {
  const NativeGlassButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.prominent = false,
    this.selected = false,
    this.busy = false,
    this.showIconLabel = false,
    this.glass = true,
    this.large = false,
    this.compact = false,
    this.showCheckmark = true,
  });
  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool prominent,
      selected,
      busy,
      showIconLabel,
      glass,
      large,
      compact,
      showCheckmark;

  @override
  Widget build(BuildContext context) => NativeGlassControl(
    kind: 'button',
    properties: {
      'label': label,
      'symbol': ?nativeSymbol(icon),
      'enabled': onPressed != null,
      'prominent': prominent,
      'selected': selected,
      'busy': busy,
      'showIconLabel': showIconLabel,
      'glass': glass,
      'large': large,
      'compact': compact,
      'showCheckmark': showCheckmark,
    },
    onChanged: (_) => onPressed?.call(),
    sizingChild: ConstrainedBox(
      constraints: BoxConstraints(
        minWidth: 44,
        minHeight: large ? 56 : 44,
      ),
      child: nativeSymbol(icon) == null || showIconLabel
          ? Padding(
              padding: large
                  ? const EdgeInsets.symmetric(horizontal: 22, vertical: 15)
                  : compact
                  ? const EdgeInsets.symmetric(horizontal: 8, vertical: 9)
                  : const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (showIconLabel && icon != null) ...[
                    Icon(icon, size: large ? 20 : 18),
                    SizedBox(width: large ? 10 : 8),
                  ] else if (selected && showCheckmark) ...[
                    const Icon(CupertinoIcons.check_mark, size: 18),
                    const SizedBox(width: 8),
                  ],
                  Flexible(
                    child: Text(
                      label,
                      maxLines: compact ? 1 : null,
                      overflow: compact ? TextOverflow.ellipsis : null,
                      style: TextStyle(
                        fontSize: large
                            ? 16
                            : compact
                            ? 13
                            : 14.5,
                        fontWeight: compact && !selected
                            ? FontWeight.w500
                            : FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            )
          : SizedBox(
              width: 44,
              height: 44,
              child: Center(
                child: Icon(icon, size: large ? 20 : 18),
              ),
            ),
    ),
  );
}

/// A native material behind Flutter content, reserved for floating panels.
class NativeGlassBackdrop extends StatelessWidget {
  const NativeGlassBackdrop({
    super.key,
    required this.child,
    this.radius = 24,
    this.clear = false,
  });
  final Widget child;
  final double radius;
  final bool clear;

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      Positioned.fill(
        child: NativeGlassControl(
          kind: 'surface',
          bleed: 0,
          properties: {'radius': radius, 'clear': clear},
          interactive: false,
          sizingChild: const SizedBox.expand(),
        ),
      ),
      child,
    ],
  );
}
