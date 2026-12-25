import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/cupertino.dart';
import 'native_presentations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import '../data/auth_state.dart';
import '../data/cover_cache.dart';
import '../data/providers.dart';
import '../models/dream.dart';
import 'asset_precache.dart';
import 'native_glass.dart';

abstract final class Palette {
  static const night = Color(0xff070b1e),
      surface = Color(0xff12152f),
      raised = Color(0xff1c2147),
      text = Color(0xfff4f1ff),
      secondary = Color(0xffbfc3e6),
      lavender = Color(0xffc0acff),
      accentDeep = Color(0xff6b44d6),
      accentDeepEnd = Color(0xff5232b5),
      blue = Color(0xff8fbeff),
      gold = Color(0xffe6bf88),
      mint = Color(0xff9ad8cc),
      destructiveDark = Color(0xffff6b78),
      destructiveLight = Color(0xffc71f37);
}

/// Shared concentric corner radius scale across all two-layer surfaces.
abstract final class DreamRadius {
  static const double card = 24.0;
  static const double control = 22.0;
  static const double sheet = 30.0;
  static double inner(double outer, double padding) =>
      math.max(8.0, outer - padding);
}

String dreamCount(int count, bool en) {
  if (en) return '$count ${count == 1 ? 'dream' : 'dreams'}';
  final last = count % 10, teen = count % 100;
  return '$count ${teen >= 11 && teen <= 14
      ? 'снов'
      : last == 1
      ? 'сон'
      : last >= 2 && last <= 4
      ? 'сна'
      : 'снов'}';
}

/// Vertical rhythm on a 4/8 base grid. Sections of a screen separate by
/// [section]; sibling elements inside one section by [m]. Larger jumps
/// ([xl]) are reserved for the first screen of a flow. Anything outside
/// this scale is a layout defect, not a style choice.
abstract final class Rhythm {
  static const xs = 4.0, s = 8.0, m = 12.0, l = 16.0, section = 24.0, xl = 32.0;
  /// Shared horizontal content gutter for every top-level screen.
  static const gutter = 20.0;
}

String tr(bool en, String ru, String english) => en ? english : ru;
String formatDate(DateTime date, bool en) =>
    DateFormat('d MMM y', en ? 'en' : 'ru').format(date);
String dreamTitle(Dream dream, bool en) {
  final legacy = RegExp(r'^(Сон|Dream) — \d{1,2} .+ \d{4}$');
  return dream.title.trim().isEmpty || legacy.hasMatch(dream.title)
      ? tr(en, 'Без названия', 'Untitled dream')
      : dream.title;
}

/// Native SF Pro on iOS (null fontFamily uses Cupertino/iOS optical SF Pro);
/// geometric Inter fallback on Android and Windows.
String? get uiFont => usesNativeGlass ? null : 'Inter';

TextStyle display(double size, {FontWeight? weight}) => TextStyle(
  fontFamily: uiFont,
  fontSize: size,
  height: size >= 24 ? 1.12 : 1.2,
  fontWeight: weight ?? (size >= 24 ? FontWeight.w700 : FontWeight.w600),
  letterSpacing: size >= 24 ? -.55 : -.25,
);
Color moodColor(Mood? mood, {bool light = false}) => switch (mood) {
  Mood.happy => light ? const Color(0xff965b0b) : Palette.gold,
  Mood.peaceful => light ? const Color(0xff127362) : Palette.mint,
  Mood.calm => light ? const Color(0xff1d5cb8) : Palette.blue,
  Mood.romantic => light ? const Color(0xffa62f6a) : const Color(0xffe6abc9),
  Mood.scary || Mood.anxious =>
    light ? const Color(0xffb52842) : const Color(0xffed9aaa),
  _ => light ? const Color(0xff5c3ec4) : Palette.lavender,
};
IconData moodIcon(Mood? mood) => switch (mood) {
  Mood.calm => CupertinoIcons.wind,
  Mood.happy => CupertinoIcons.sun_max,
  Mood.sad => CupertinoIcons.cloud_rain,
  Mood.scary => CupertinoIcons.moon_zzz,
  Mood.strange => CupertinoIcons.sparkles,
  Mood.romantic => CupertinoIcons.heart,
  Mood.mysterious => CupertinoIcons.hurricane,
  Mood.anxious => CupertinoIcons.cloud_bolt,
  Mood.peaceful => CupertinoIcons.leaf_arrow_circlepath,
  _ => CupertinoIcons.moon,
};

ThemeData dreamTheme({bool light = false}) {
  final scheme = ColorScheme.fromSeed(
    seedColor: Palette.accentDeep,
    brightness: light ? Brightness.light : Brightness.dark,
    surface: light ? const Color(0xfff3f1fa) : Palette.surface,
  ).copyWith(
    onSurface: light ? const Color(0xff1d1b33) : Palette.text,
    onSurfaceVariant: light ? const Color(0xff524e6b) : Palette.secondary,
    primary: light ? const Color(0xff5c3ec4) : Palette.lavender,
  );
  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: Colors.transparent,
    fontFamily: uiFont,
    splashFactory: NoSplash.splashFactory,
    iconTheme: const IconThemeData(size: 21),
    textTheme: ThemeData(brightness: light ? Brightness.light : Brightness.dark)
        .textTheme
        .apply(
          fontFamily: uiFont,
          bodyColor: light ? const Color(0xff1d1b33) : Palette.text,
          displayColor: light ? const Color(0xff1d1b33) : Palette.text,
        ),
    cupertinoOverrideTheme: CupertinoThemeData(
      brightness: light ? Brightness.light : Brightness.dark,
      primaryColor: light ? const Color(0xff5c3ec4) : Palette.lavender,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: light
          ? Colors.white.withValues(alpha: .7)
          : Palette.night.withValues(alpha: .5),
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      hintStyle: const TextStyle(fontSize: 14),
      prefixIconConstraints: const BoxConstraints(minWidth: 44, minHeight: 44),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: Palette.lavender.withValues(alpha: .18)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(color: Palette.lavender),
      ),
    ),
    dividerColor: Palette.lavender.withValues(alpha: .14),
  );
}

class CosmicBackground extends ConsumerStatefulWidget {
  const CosmicBackground({super.key, required this.child});
  final Widget child;
  @override
  ConsumerState<CosmicBackground> createState() => _CosmicBackgroundState();
}

class _CosmicBackgroundState extends ConsumerState<CosmicBackground>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController motion = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 55),
  );
  bool foreground = true;
  ModalRoute<dynamic>? _route;
  Animation<double>? _primaryAnim;
  Animation<double>? _secondaryAnim;
  bool _routeTransitioning = false;

  bool _isRouteTransitioning(ModalRoute<dynamic>? route) {
    if (route == null) return false;
    if (route.offstage) return true;
    final primary = route.animation;
    final secondary = route.secondaryAnimation;
    return (primary != null && primary.value < 1.0) ||
        (secondary != null && secondary.value > 0.0);
  }

  void _attachRoute(ModalRoute<dynamic>? next) {
    final nextPrimary = next?.animation;
    final nextSecondary = next?.secondaryAnimation;
    if (_primaryAnim != nextPrimary) {
      _primaryAnim?.removeListener(_onRouteTick);
      _primaryAnim = nextPrimary;
      _primaryAnim?.addListener(_onRouteTick);
    }
    if (_secondaryAnim != nextSecondary) {
      _secondaryAnim?.removeListener(_onRouteTick);
      _secondaryAnim = nextSecondary;
      _secondaryAnim?.addListener(_onRouteTick);
    }
    _route = next;
    _routeTransitioning = _isRouteTransitioning(_route);
  }

  void _detachRoute() {
    _primaryAnim?.removeListener(_onRouteTick);
    _secondaryAnim?.removeListener(_onRouteTick);
    _primaryAnim = null;
    _secondaryAnim = null;
    _route = null;
  }

  void _onRouteTick() {
    final next = _isRouteTransitioning(_route);
    if (next == _routeTransitioning || !mounted) return;
    setState(() => _routeTransitioning = next);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _attachRoute(ModalRoute.of(context));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
    if (!foreground) {
      motion.stop();
    } else if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _detachRoute();
    WidgetsBinding.instance.removeObserver(this);
    motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final reduced =
        settings['animations'] == 'reduced' ||
        MediaQuery.disableAnimationsOf(context);
    final light = Theme.of(context).brightness == Brightness.light;
    // Pause background drift during the ~350ms route slide so the surrounding
    // RepaintBoundary stays cached as a single GPU texture at 60/120fps.
    final active =
        foreground && !_routeTransitioning && TickerMode.valuesOf(context).enabled;
    if (!reduced && active && !motion.isAnimating) motion.repeat();
    if ((reduced || !active) && motion.isAnimating) motion.stop();
    return Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(color: light ? const Color(0xfff3f1fa) : Palette.night),
        if (!light)
          Opacity(
            opacity: .6,
            child: Image.asset(
              'assets/backgrounds/cosmic_background.webp',
              fit: BoxFit.cover,
              cacheWidth: DreamImageCache.cosmicBackgroundWidth,
              gaplessPlayback: true,
              errorBuilder: (_, error, stack) => const SizedBox.shrink(),
            ),
          ),
        IgnorePointer(
          child: RepaintBoundary(
            child: CustomPaint(painter: _CosmosPainter(motion, light)),
          ),
        ),
        if (!light)
          Positioned(
            left: -24,
            right: -24,
            bottom: -30,
            child: IgnorePointer(
              child: ExcludeSemantics(
                child: AnimatedBuilder(
                  animation: motion,
                  builder: (context, child) => Transform.translate(
                    offset: Offset(
                      0,
                      reduced ? 0 : math.sin(motion.value * math.pi * 2) * 10,
                    ),
                    child: child,
                  ),
                  child: BottomNebulaGlow(
                    opacity: .23,
                    fit: BoxFit.fitWidth,
                  ),
                ),
              ),
            ),
          ),
        widget.child,
      ],
    );
  }
}

class _CosmosPainter extends CustomPainter {
  _CosmosPainter(this.animation, this.light) : super(repaint: animation);
  final Animation<double> animation;
  final bool light;
  @override
  void paint(Canvas canvas, Size size) {
    final drift = math.sin(animation.value * math.pi * 2) * 18;
    for (final (center, color, radius) in [
      (
        Offset(size.width * .95, size.height * .14 + drift),
        const Color(0xff6050c4),
        size.width * .9,
      ),
      (
        Offset(-size.width * .12, size.height * .78 - drift),
        const Color(0xff4430a0),
        size.width * .85,
      ),
      (
        Offset(size.width * .75, size.height),
        const Color(0xff214e91),
        size.width * .7,
      ),
    ]) {
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..shader = RadialGradient(
            colors: [
              color.withValues(alpha: light ? .08 : .24),
              color.withValues(alpha: 0),
            ],
          ).createShader(Rect.fromCircle(center: center, radius: radius)),
      );
    }
    if (light) return;
    final random = math.Random(81);
    for (var i = 0; i < 95; i++) {
      final p = Offset(
        random.nextDouble() * size.width,
        random.nextDouble() * size.height,
      );
      final r = .35 + random.nextDouble() * .85;
      final alpha = .16 + random.nextDouble() * .45;
      canvas.drawCircle(
        p,
        r,
        Paint()..color = Palette.secondary.withValues(alpha: alpha),
      );
      if (i % 23 == 0) {
        final paint = Paint()
          ..color = Palette.lavender.withValues(alpha: .4)
          ..strokeWidth = .6;
        canvas.drawLine(p - const Offset(0, 4), p + const Offset(0, 4), paint);
        canvas.drawLine(p - const Offset(4, 0), p + const Offset(4, 0), paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _CosmosPainter old) => old.light != light;
}

/// Bottom cloud accent with a smooth vertical alpha feather so the image never
/// terminates in a hard horizontal edge above the tab bar.
class BottomNebulaGlow extends StatelessWidget {
  const BottomNebulaGlow({
    super.key,
    required this.opacity,
    this.height,
    this.fit = BoxFit.cover,
  });
  final double opacity;
  final double? height;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: ExcludeSemantics(
      child: RepaintBoundary(
        child: ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (rect) => const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.transparent,
              Color(0x22ffffff),
              Color(0x88ffffff),
              Color(0xe6ffffff),
              Colors.white,
            ],
            stops: [0.0, 0.24, 0.52, 0.78, 1.0],
          ).createShader(rect),
          child: Opacity(
            opacity: opacity,
            child: Image.asset(
              'assets/backgrounds/nebula_foreground.webp',
              height: height,
              fit: fit,
              cacheWidth: DreamImageCache.nebulaWidth,
              gaplessPlayback: true,
            ),
          ),
        ),
      ),
    ),
  );
}

class DreamSurface extends ConsumerWidget {
  const DreamSurface({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.radius = 22,
    this.glass = false,
    this.onTap,
  });
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final bool glass;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final light = Theme.of(context).brightness == Brightness.light;
    final opaque =
        ref.watch(settingsProvider)['opaque'] == 'true' ||
        MediaQuery.highContrastOf(context);
    final border = BorderRadius.circular(radius);
    Widget content = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: border,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: light
              ? [
                  Colors.white.withValues(alpha: opaque ? .96 : .82),
                  const Color(0xffe9e6f5).withValues(alpha: opaque ? .96 : .72),
                ]
              : [
                  Colors.white.withValues(alpha: opaque ? .08 : .09),
                  Palette.surface.withValues(alpha: opaque ? .96 : .68),
                ],
        ),
        border: Border.all(
          color: light
              ? const Color(0xff6652b8).withValues(alpha: opaque ? .35 : .14)
              : Colors.white.withValues(alpha: opaque ? .22 : .16),
          width: .7,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: light ? .03 : .18),
            blurRadius: 22,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Padding(padding: padding, child: child),
    );
    if (glass && !opaque) {
      content = ClipRRect(
        borderRadius: border,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
          child: content,
        ),
      );
    }
    if (onTap != null) {
      content = Semantics(
        button: true,
        child: GestureDetector(onTap: onTap, child: content),
      );
    }
    return content;
  }
}

class DreamButton extends ConsumerWidget {
  const DreamButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon = CupertinoIcons.add,
    this.busy = false,
  });
  final String label;
  final VoidCallback? onPressed;
  final IconData icon;
  final bool busy;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (usesNativeGlass) {
      return NativeGlassButton(
        label: label,
        icon: icon,
        showIconLabel: true,
        prominent: true,
        busy: busy,
        onPressed: busy || onPressed == null
            ? null
            : () {
                if (ref.read(settingsProvider)['haptics'] != 'false') {
                  HapticFeedback.lightImpact();
                }
                onPressed!();
              },
      );
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(30),
        gradient: const LinearGradient(
          colors: [Palette.accentDeep, Palette.accentDeepEnd],
        ),
        border: Border.all(
          color: Colors.white.withValues(alpha: .28),
          width: .8,
        ),
        boxShadow: [
          BoxShadow(
            color: Palette.accentDeep.withValues(alpha: .28),
            blurRadius: 20,
            spreadRadius: 1,
          ),
        ],
      ),
      child: CupertinoButton(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
        onPressed: busy
            ? null
            : onPressed == null
            ? null
            : () {
                if (ref.read(settingsProvider)['haptics'] != 'false') {
                  HapticFeedback.lightImpact();
                }
                onPressed!();
              },
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (busy)
              const CupertinoActivityIndicator(color: Colors.white)
            else
              Icon(icon, color: Colors.white, size: 20),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                label,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class DreamPage extends StatelessWidget {
  const DreamPage({
    super.key,
    required this.title,
    required this.children,
    this.subtitle,
    this.actions = const [],
    this.back = false,
  });
  final String title;
  final String? subtitle;
  final List<Widget> children, actions;
  final bool back;
  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      bottom: false,
      child: CustomScrollView(
        slivers: [
          if (back)
            SliverAppBar(
              pinned: true,
              primary: false,
              toolbarHeight: 52,
              backgroundColor: Theme.of(context).brightness == Brightness.dark
                  ? Palette.night
                  : const Color(0xfff3f1fa),
              surfaceTintColor: Colors.transparent,
              leading: IconButton(
                onPressed: () => context.pop(),
                icon: const Icon(CupertinoIcons.back),
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
              ),
              title: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                ),
              ),
              actions: actions,
            ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              20,
              back ? 12 : 10,
              20,
              back ? MediaQuery.paddingOf(context).bottom + 24 : 112,
            ),
            sliver: SliverList.list(
              children: [
                if (!back)
                  Row(
                    children: [
                      Expanded(child: Text(title, style: display(27))),
                      ...actions,
                    ],
                  ),
                if (subtitle != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      subtitle!,
                      style: const TextStyle(
                        color: Palette.secondary,
                        height: 1.5,
                      ),
                    ),
                  ),
                if (!back || subtitle != null) const SizedBox(height: 20),
                ...children,
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.title, {super.key, this.action, this.onTap});
  final String title;
  final String? action;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final light = Theme.of(context).brightness == Brightness.light;
    final linkColor = light ? const Color(0xff5c3ec4) : Palette.lavender;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: display(19, weight: FontWeight.w600).copyWith(
                color: Theme.of(context).colorScheme.onSurface,
              ),
            ),
          ),
          if (action != null)
            CupertinoButton(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
              minimumSize: const Size(44, 44),
              onPressed: onTap,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    action!,
                    style: TextStyle(
                      fontFamily: uiFont,
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: linkColor,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(CupertinoIcons.chevron_forward, size: 14, color: linkColor),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class DreamChip extends StatelessWidget {
  const DreamChip(
    this.label, {
    super.key,
    this.selected = false,
    this.onTap,
    this.color,
  });
  final String label;
  final bool selected;
  final VoidCallback? onTap;
  final Color? color;
  @override
  Widget build(BuildContext context) {
    final light = Theme.of(context).brightness == Brightness.light;
    final tint = color ?? (light ? const Color(0xff5c3ec4) : Palette.lavender);
    final interactive = onTap != null;
    return Semantics(
      selected: selected,
      button: interactive,
      child: CupertinoButton(
        padding: EdgeInsets.zero,
        minimumSize: Size(0, interactive ? 44 : 34),
        onPressed: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          padding: EdgeInsets.symmetric(
            horizontal: interactive ? 13 : 11,
            vertical: interactive ? 9 : 7,
          ),
          decoration: BoxDecoration(
            color: selected
                ? tint.withValues(alpha: light ? .16 : .24)
                : light
                ? const Color(0xfff1eefc)
                : Colors.white.withValues(alpha: .07),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: selected
                  ? tint.withValues(alpha: .7)
                  : light
                  ? tint.withValues(alpha: .22)
                  : Colors.white.withValues(alpha: .15),
              width: selected ? 1.0 : .7,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (interactive && selected) ...[
                Icon(
                  CupertinoIcons.checkmark_circle_fill,
                  size: 15,
                  color: tint,
                ),
                const SizedBox(width: 6),
              ],
              Flexible(
                child: Text(
                  label,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: uiFont,
                    fontSize: 13.5,
                    height: 1.15,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class MoodOrb extends StatelessWidget {
  const MoodOrb(
    this.mood, {
    super.key,
    required this.en,
    this.selected = false,
    this.onTap,
    this.size = 48,
    this.itemWidth,
  });
  final Mood mood;
  final bool en, selected;
  final VoidCallback? onTap;
  final double size;
  final double? itemWidth;
  @override
  Widget build(BuildContext context) {
    final light = Theme.of(context).brightness == Brightness.light;
    final color = moodColor(mood, light: light);
    final icon = moodIcon(mood);

    // Content-layer orb: clean tactile elevated circle without Liquid Glass
    // to obey Apple's two-layer rule (no glass-on-glass inside content cards).
    final orb = AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: selected
              ? [color, Color.lerp(color, Colors.black, .22)!]
              : light
              ? [const Color(0xfff9f7ff), color.withValues(alpha: .16)]
              : [
                  color.withValues(alpha: .26),
                  Palette.raised.withValues(alpha: .92),
                ],
        ),
        border: Border.all(
          color: selected
              ? (light ? Colors.white : Colors.white.withValues(alpha: .85))
              : color.withValues(alpha: light ? .38 : .52),
          width: selected ? 1.6 : .9,
        ),
        boxShadow: selected
            ? [
                BoxShadow(
                  color: color.withValues(alpha: light ? .32 : .42),
                  blurRadius: 14,
                ),
              ]
            : null,
      ),
      child: Icon(icon, color: selected ? Colors.white : color, size: size * .44),
    );

    final column = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        orb,
        const SizedBox(height: 8),
        Text(
          mood.label(en),
          textAlign: TextAlign.center,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.fade,
          style: TextStyle(
            fontFamily: uiFont,
            fontSize: 12,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected
                ? Theme.of(context).colorScheme.onSurface
                : Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );

    final body = ConstrainedBox(
      constraints: BoxConstraints(
        minWidth: itemWidth ?? 88,
        minHeight: 44,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: column,
      ),
    );

    return Semantics(
      button: onTap != null,
      selected: selected,
      label: mood.label(en),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: body,
      ),
    );
  }
}

class DreamArtwork extends ConsumerWidget {
  const DreamArtwork(
    this.id, {
    super.key,
    this.child,
    this.radius = 26,
    this.thumb = true,
    this.loading = false,
  });
  final String id;
  final Widget? child;
  final double radius;
  final bool thumb;
  final bool loading;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isRemote = id.startsWith('cover:');
    final fallbackIdx = isRemote
        ? id.hashCode.abs() % artworkIds.length
        : artworkIds.indexOf(id).clamp(0, 7);
    final reduced =
        MediaQuery.disableAnimationsOf(context) ||
        ref.watch(settingsProvider)['animations'] == 'reduced';

    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (loading)
            DreamArtworkShimmer(reduced: reduced)
          else if (isRemote) ...[
            DreamArtworkShimmer(reduced: reduced),
            _RemoteCoverImage(
              artworkKey: id,
              thumb: thumb,
              reduced: reduced,
              cache: ref.watch(coverCacheProvider),
            ),
          ] else ...[
            CustomPaint(painter: _PlaceholderArt(fallbackIdx)),
            Image.asset(
              'assets/dreams/$id.webp',
              fit: BoxFit.cover,
              alignment: const Alignment(.35, 0),
              cacheWidth: DreamImageCache.dreamArtworkWidth,
              gaplessPlayback: true,
              errorBuilder: (_, error, stack) => const SizedBox.shrink(),
            ),
          ],
          if (child != null)
            DecoratedBox(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  colors: [
                    Color(0xef080d25),
                    Color(0x90080d25),
                    Color(0x10080d25),
                  ],
                ),
              ),
              child: child,
            ),
        ],
      ),
    );
  }
}

/// Theme-adaptive Skeleton Loading with a smooth diagonal shimmer sweep used
/// whenever dream artwork is being generated or downloaded.
class DreamArtworkShimmer extends StatefulWidget {
  const DreamArtworkShimmer({super.key, this.reduced = false});
  final bool reduced;

  @override
  State<DreamArtworkShimmer> createState() => _DreamArtworkShimmerState();
}

class _DreamArtworkShimmerState extends State<DreamArtworkShimmer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1650),
  );

  @override
  void initState() {
    super.initState();
    if (!widget.reduced) _controller.repeat();
  }

  @override
  void didUpdateWidget(covariant DreamArtworkShimmer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.reduced && _controller.isAnimating) {
      _controller.stop();
    } else if (!widget.reduced && !_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final light = Theme.of(context).brightness == Brightness.light;
    final base = light ? const Color(0xffe5e2ef) : const Color(0xff151a33);
    final mid = light ? const Color(0xffefecf8) : const Color(0xff22284a);
    final peak = light ? const Color(0xfffaf9ff) : const Color(0xff343c6b);

    if (widget.reduced || MediaQuery.disableAnimationsOf(context)) {
      return DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [base, mid, base],
          ),
        ),
      );
    }

    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final slide = -1.6 + _controller.value * 3.2;
        return DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment(slide - 0.85, -0.35),
              end: Alignment(slide + 0.85, 0.35),
              colors: [base, mid, peak, mid, base],
              stops: const [0.0, 0.32, 0.5, 0.68, 1.0],
            ),
          ),
        );
      },
    );
  }
}

class _RemoteCoverImage extends StatefulWidget {
  const _RemoteCoverImage({
    required this.artworkKey,
    required this.thumb,
    required this.reduced,
    required this.cache,
  });
  final String artworkKey;
  final bool thumb;
  final bool reduced;
  final CoverCache cache;

  @override
  State<_RemoteCoverImage> createState() => _RemoteCoverImageState();
}

class _RemoteCoverImageState extends State<_RemoteCoverImage> {
  File? _file;
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _RemoteCoverImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.artworkKey != widget.artworkKey ||
        oldWidget.thumb != widget.thumb) {
      _visible = false;
      _file = null;
      _load();
    }
  }

  Future<void> _load() async {
    // Show cached thumbnail immediately if full cover is requested, then upgrade smoothly.
    if (!widget.thumb) {
      final quickThumb = await widget.cache.getLocalFile(
        widget.artworkKey,
        thumb: true,
      );
      if (mounted && quickThumb != null && _file == null) {
        setState(() {
          _file = quickThumb;
          _visible = true;
        });
      }
    }
    final resolved = await widget.cache.resolve(
      widget.artworkKey,
      thumb: widget.thumb,
    );
    if (mounted && resolved != null) {
      setState(() {
        _file = resolved;
        _visible = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final file = _file;
    if (file == null) return const SizedBox.shrink();
    return AnimatedOpacity(
      opacity: _visible ? 1.0 : 0.0,
      duration: widget.reduced
          ? Duration.zero
          : const Duration(milliseconds: 420),
      curve: Curves.easeOutCubic,
      child: Image.file(
        file,
        fit: BoxFit.cover,
        alignment: const Alignment(.35, 0),
        cacheWidth: widget.thumb ? 420 : DreamImageCache.dreamArtworkWidth,
        gaplessPlayback: true,
        errorBuilder: (_, error, stack) => const SizedBox.shrink(),
      ),
    );
  }
}

class _PlaceholderArt extends CustomPainter {
  const _PlaceholderArt(this.index);
  final int index;
  @override
  void paint(Canvas canvas, Size size) {
    final colors = [
      Palette.lavender,
      Palette.blue,
      const Color(0xffb779a1),
      Palette.blue,
      Palette.lavender,
      Palette.gold,
      Palette.mint,
      Palette.blue,
    ];
    final c = colors[index];
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.bottomLeft,
          end: Alignment.topRight,
          colors: [
            Palette.night,
            const Color(0xff182451),
            c.withValues(alpha: .6),
          ],
        ).createShader(rect),
    );
    final center = Offset(size.width * .72, size.height * .38),
        radius = math.min(size.width, size.height) * .24;
    canvas.drawCircle(
      center,
      radius * 1.7,
      Paint()
        ..shader = RadialGradient(
          colors: [c.withValues(alpha: .4), c.withValues(alpha: 0)],
        ).createShader(Rect.fromCircle(center: center, radius: radius * 1.7)),
    );
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-.5, -.5),
          colors: [const Color(0xffffe9ce), c, const Color(0xff464d91)],
        ).createShader(Rect.fromCircle(center: center, radius: radius)),
    );
    final random = math.Random(index + 37);
    for (var i = 0; i < 80; i++) {
      canvas.drawCircle(
        Offset(
          random.nextDouble() * size.width,
          random.nextDouble() * size.height,
        ),
        random.nextDouble() + .3,
        Paint()
          ..color = Colors.white.withValues(
            alpha: .15 + random.nextDouble() * .45,
          ),
      );
    }
    for (var i = 0; i < 4; i++) {
      final path = Path()..moveTo(0, size.height * (.7 + i * .08));
      for (var x = 0.0; x <= size.width + 10; x += 10) {
        path.lineTo(
          x,
          size.height * (.7 + i * .08) +
              math.sin(x / size.width * 5 + i + index) * size.height * .09,
        );
      }
      path.lineTo(size.width, size.height);
      path.lineTo(0, size.height);
      path.close();
      canvas.drawPath(
        path,
        Paint()
          ..color = Color.lerp(
            c,
            Palette.night,
            .65 + i * .08,
          )!.withValues(alpha: .7),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _PlaceholderArt old) => old.index != index;
}

class DreamCard extends ConsumerWidget {
  const DreamCard(
    this.dream, {
    super.key,
    required this.en,
    this.large = false,
  });
  final Dream dream;
  final bool en, large;
  @override
  Widget build(BuildContext context, WidgetRef ref) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: Semantics(
      button: true,
      label: dreamTitle(dream, en),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onLongPress: () => _actions(context, ref),
        onTap: () => context.push('/dream/${dream.id}'),
        child: SizedBox(
          height:
              (large ? 224 : 164) *
              math.max(1, MediaQuery.textScalerOf(context).scale(14) / 14),
          child: HeroMode(
            enabled: false,
            child: Material(
              color: Colors.transparent,
              child: DreamArtwork(
                dream.artwork,
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        formatDate(dream.date, en),
                        style: const TextStyle(
                          color: Palette.secondary,
                          fontSize: 12,
                        ),
                      ),
                      const SizedBox(height: 9),
                      Text(
                        dreamTitle(dream, en),
                        style: display(
                          large ? 26 : 22,
                        ).copyWith(color: Palette.text),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const Spacer(),
                      if (large)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 14, right: 60),
                          child: Text(
                            dream.description,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Palette.secondary,
                              height: 1.5,
                              fontSize: 14,
                            ),
                          ),
                        ),
                      Row(
                        children: [
                          if (dream.mood != null)
                            Text(
                              dream.mood!.label(en),
                              style: TextStyle(
                                color: moodColor(dream.mood),
                                fontSize: 13,
                              ),
                            ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              dream.type.label(en),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Palette.secondary,
                                fontSize: 12,
                              ),
                            ),
                          ),
                          if (dream.favorite)
                            const Icon(
                              CupertinoIcons.heart_fill,
                              size: 16,
                              color: Palette.lavender,
                            ),
                          const SizedBox(width: 8),
                          const Icon(
                            CupertinoIcons.arrow_up_right,
                            size: 19,
                            color: Palette.text,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Future<void> _actions(BuildContext context, WidgetRef ref) async {
    if (ref.read(settingsProvider)['haptics'] != 'false') {
      HapticFeedback.selectionClick();
    }
    final action = await dreamActionSheet(
      context,
      title: dreamTitle(dream, en),
      actions: [
        ('open', tr(en, 'Открыть сон', 'Open dream')),
        (
          'favorite',
          dream.favorite
              ? tr(en, 'Убрать из избранного', 'Remove from favorites')
              : tr(en, 'В избранное', 'Add to favorites'),
        ),
        ('edit', tr(en, 'Редактировать', 'Edit')),
        ('map', tr(en, 'Показать на карте', 'Show on map')),
      ],
      cancelLabel: tr(en, 'Отмена', 'Cancel'),
    );
    if (!context.mounted || action == null) return;
    switch (action) {
      case 'open':
        context.push('/dream/${dream.id}');
      case 'edit':
        context.push('/record?id=${dream.id}');
      case 'map':
        context.go('/map?focus=${dream.id}');
      case 'favorite':
        await ref
            .read(repositoryProvider)
            .save(dream.copyWith(favorite: !dream.favorite));
    }
  }
}

class EmptyDreams extends StatelessWidget {
  const EmptyDreams({
    super.key,
    required this.en,
    this.search = false,
    this.notFound = false,
  });
  final bool en, search;

  /// "Not found" contexts (deep link, deleted dream): the honest next step
  /// is going back to the journal, not recording a brand-new dream.
  final bool notFound;
  @override
  Widget build(BuildContext context) {
    final light = Theme.of(context).brightness == Brightness.light;
    final accent = light ? const Color(0xff5c3ec4) : Palette.lavender;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 44),
      child: Column(
        children: [
          Icon(
            CupertinoIcons.moon_stars,
            size: 56,
            color: accent,
          ),
          const SizedBox(height: 22),
          Text(
            notFound
                ? tr(en, 'Этот сон исчез', 'This dream is gone')
                : search
                ? tr(en, 'Ничего не найдено', 'No dreams found')
                : tr(
                    en,
                    'Здесь начинается твоя вселенная',
                    'Your universe starts here',
                  ),
            textAlign: TextAlign.center,
            style: display(26).copyWith(
              color: Theme.of(context).colorScheme.onSurface,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            notFound
                ? tr(
                    en,
                    'Возможно, он был удалён. Остальные — в дневнике.',
                    'It may have been deleted. The rest are in your journal.',
                  )
                : search
                ? tr(
                    en,
                    'Измени запрос или фильтры.',
                    'Try another search or filter.',
                  )
                : tr(
                    en,
                    'Сохрани хотя бы один образ из сна.',
                    'Save even a small fragment of a dream.',
                  ),
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              fontSize: 15,
              height: 1.4,
            ),
          ),
        if (!search)
          Padding(
            padding: const EdgeInsets.only(top: 26),
            child: DreamButton(
              label: notFound
                  ? tr(en, 'Вернуться в дневник', 'Back to journal')
                  : tr(en, 'Записать сон', 'Record Dream'),
              onPressed: () => notFound
                  ? context.go('/journal')
                  : context.push('/record'),
            ),
          ),
      ],
    ),
  );
  }
}

class DreamsBuilder extends ConsumerWidget {
  const DreamsBuilder({super.key, required this.builder});
  final Widget Function(List<Dream>, bool) builder;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final en = ref.watch(englishProvider);
    return ref
        .watch(dreamsProvider)
        .when(
          data: (data) => builder(data, en),
          loading: () => const Center(child: CupertinoActivityIndicator()),
          error: (error, stack) => Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  tr(
                    en,
                    'Не удалось открыть дневник',
                    'Could not load your journal',
                  ),
                ),
                TextButton(
                  onPressed: () => ref.invalidate(dreamsProvider),
                  child: Text(tr(en, 'Повторить', 'Retry')),
                ),
              ],
            ),
          ),
        );
  }
}

Future<bool> confirm(
  BuildContext context,
  bool en,
  String title,
  String message,
) async {
  if (usesNativeGlass) {
    return await nativePresentations.invokeMethod<bool>('confirm', {
          ...presentationStyle(context),
          'title': title,
          'message': message,
          'cancel': tr(en, 'Отмена', 'Cancel'),
          'accept': tr(en, 'Удалить', 'Delete'),
        }) ??
        false;
  }
  return await showCupertinoDialog<bool>(
        context: context,
        builder: (ctx) => CupertinoAlertDialog(
          title: Text(title),
          content: Text(message),
          actions: [
            CupertinoDialogAction(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr(en, 'Отмена', 'Cancel')),
            ),
            CupertinoDialogAction(
              isDestructiveAction: true,
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr(en, 'Удалить', 'Delete')),
            ),
          ],
        ),
      ) ??
      false;
}
