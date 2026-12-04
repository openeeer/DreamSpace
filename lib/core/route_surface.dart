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

/// Wraps a route in an isolated, opaque cosmic surface that dims cleanly when
/// covered and shows a crisp leading edge while sliding over the route below.
Widget dreamSurface(Widget child) => ClipRect(
  child: RepaintBoundary(
    child: _DreamRouteSurface(child: CosmicBackground(child: child)),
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
  ModalRoute<dynamic>? route;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    route = ModalRoute.of(context);
  }

  @override
  Widget build(BuildContext context) {
    final activeRoute = route;
    if (activeRoute == null) return widget.child;
    final listenable = Listenable.merge([
      if (activeRoute.animation != null) activeRoute.animation!,
      if (activeRoute.secondaryAnimation != null)
        activeRoute.secondaryAnimation!,
    ]);
    final light = Theme.of(context).brightness == Brightness.light;
    final veilColor = light ? const Color(0xfff3f1fa) : Palette.night;
    final edgeColor = light
        ? const Color(0xff6652b8).withValues(alpha: .18)
        : Palette.lavender.withValues(alpha: .26);
    return AnimatedBuilder(
      animation: listenable,
      child: widget.child,
      builder: (context, child) {
        final primary = (activeRoute.animation?.value ?? 1.0).clamp(0.0, 1.0);
        final secondary = (activeRoute.secondaryAnimation?.value ?? 0.0).clamp(
          0.0,
          1.0,
        );
        final dim = Curves.fastEaseInToSlowEaseOut.transform(secondary);
        final entering = primary > 0.0 && primary < 1.0;
        // Keep child at slot 0 of a stable Stack so toggling transition overlays
        // never unmounts or remounts the route subtree or its UiKitViews.
        return Stack(
          fit: StackFit.expand,
          children: [
            child!,
            if (dim > 0.0)
              Positioned.fill(
                child: IgnorePointer(
                  child: ColoredBox(
                    color: veilColor.withValues(
                      alpha: (0.88 * dim).clamp(0.0, 1.0),
                    ),
                  ),
                ),
              ),
            if (entering)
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
            if (entering)
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                width: 1,
                child: IgnorePointer(child: ColoredBox(color: edgeColor)),
              ),
          ],
        );
      },
    );
  }
}
