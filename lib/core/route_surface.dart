import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../data/providers.dart';
import 'design.dart';

bool _isReducedMotion(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context) ||
    ProviderScope.containerOf(context).read(settingsProvider)['animations'] ==
        'reduced';

/// Wraps a route in an isolated, opaque cosmic surface whose content is cached
/// in a dedicated [RepaintBoundary] while GPU-only transition layers handle
/// dimming and the leading edge highlight without triggering page repaints.
Widget dreamSurface(Widget child) => ClipRect(
  child: _DreamRouteSurface(
    child: RepaintBoundary(child: CosmicBackground(child: child)),
  ),
);

/// CupertinoPage reads current Page settings on every router update.
/// Closing a route builder over an old Page freezes shell branch updates.
Page<void> dreamRoute(BuildContext context, GoRouterState state, Widget child) {
  final surface = dreamSurface(child);
  return _isReducedMotion(context)
      ? NoTransitionPage<void>(key: state.pageKey, child: surface)
      : CupertinoPage<void>(
          key: state.pageKey,
          allowSnapshotting: false,
          child: surface,
        );
}

/// Modal sheet / full-screen task presentation for creation, editing,
/// voice dictation, and mid-flight processing flows (HIG Modality).
Page<void> dreamModalRoute(
  BuildContext context,
  GoRouterState state,
  Widget child,
) {
  final surface = dreamSurface(child);
  return _isReducedMotion(context)
      ? NoTransitionPage<void>(key: state.pageKey, child: surface)
      : CupertinoPage<void>(
          key: state.pageKey,
          fullscreenDialog: true,
          allowSnapshotting: false,
          child: surface,
        );
}

/// Imperative equivalent of [dreamRoute] for routes pushed via [Navigator].
Route<void> dreamPageRoute(BuildContext context, Widget child) {
  final surface = dreamSurface(child);
  if (_isReducedMotion(context)) {
    return PageRouteBuilder<void>(
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
      pageBuilder: (_, _, _) => surface,
    );
  }
  return CupertinoPageRoute<void>(
    allowSnapshotting: false,
    builder: (_) => surface,
  );
}

class _DreamRouteSurface extends StatefulWidget {
  const _DreamRouteSurface({required this.child});
  final Widget child;
  @override
  State<_DreamRouteSurface> createState() => _DreamRouteSurfaceState();
}

class _DreamRouteSurfaceState extends State<_DreamRouteSurface> {
  // Subtle iOS-native scrim (~28%) so the underlying page and bottom tab bar
  // remain clearly visible as soon as the user swipes or pops back.
  static final Animatable<double> _dimTween = Tween<double>(
    begin: 0.0,
    end: 0.28,
  ).chain(CurveTween(curve: Curves.easeOut));

  ModalRoute<dynamic>? _route;
  Animation<double>? _primaryAnim;
  Animation<double>? _secondaryAnim;
  Animation<double>? _dimAnimation;
  bool _entering = false;

  void _attach(ModalRoute<dynamic>? next) {
    final nextPrimary = next?.animation;
    final nextSecondary = next?.secondaryAnimation;
    if (_primaryAnim != nextPrimary) {
      _primaryAnim?.removeListener(_onPrimaryTick);
      _primaryAnim = nextPrimary;
      _primaryAnim?.addListener(_onPrimaryTick);
    }
    if (_secondaryAnim != nextSecondary) {
      _secondaryAnim = nextSecondary;
      _dimAnimation = _secondaryAnim?.drive(_dimTween);
    }
    _route = next;
    _entering = _isEntering(_primaryAnim);
  }

  void _detach() {
    _primaryAnim?.removeListener(_onPrimaryTick);
    _primaryAnim = null;
    _secondaryAnim = null;
    _route = null;
    _dimAnimation = null;
  }

  bool _isEntering(Animation<double>? primary) {
    if (primary == null || (_route?.offstage ?? false)) return false;
    final v = primary.value;
    return v > 0.0 && v < 1.0;
  }

  void _onPrimaryTick() {
    final next = _isEntering(_primaryAnim);
    if (next == _entering || !mounted) return;
    setState(() => _entering = next);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _attach(ModalRoute.of(context));
  }

  @override
  void dispose() {
    _detach();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final light = Theme.of(context).brightness == Brightness.light;
    final veilColor = light ? const Color(0xfff3f1fa) : Palette.night;
    final edgeColor = light
        ? const Color(0xff6652b8).withValues(alpha: .18)
        : Palette.lavender.withValues(alpha: .26);

    // Keep widget.child at slot 0 of a stable Stack so toggling transition
    // overlays never unmounts or remounts the route subtree.
    // Dimming uses FadeTransition (pure GPU layer opacity: 0 rebuilds/repaints).
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (_dimAnimation != null)
          Positioned.fill(
            child: IgnorePointer(
              child: FadeTransition(
                opacity: _dimAnimation!,
                child: ColoredBox(color: veilColor),
              ),
            ),
          ),
        if (_entering)
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: 14,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.centerLeft,
                    end: Alignment.centerRight,
                    colors: [
                      Colors.black.withValues(alpha: light ? .06 : .28),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
            ),
          ),
        if (_entering)
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: 1,
            child: IgnorePointer(child: ColoredBox(color: edgeColor)),
          ),
      ],
    );
  }
}
