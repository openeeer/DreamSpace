import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'asset_precache.dart';

const launchBackground = 'assets/launch/background.png';
const launchNight = Color(0xff070b1e);

class LaunchDestination {
  const LaunchDestination({
    required this.app,
    this.haptics = true,
    this.reducedMotion = false,
  });
  final Widget app;
  final bool haptics, reducedMotion;
}

abstract interface class LaunchHaptics {
  Future<bool> prepare();
  Future<void> play({required Duration duration, required bool reducedMotion});
  Future<void> stop();
}

class IPhoneLaunchHaptics implements LaunchHaptics {
  static const channel = MethodChannel('dreamspace/launch-haptics');
  final List<Timer> _fallbackTimers = [];
  bool get _isIOS => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  @override
  Future<bool> prepare() async {
    if (_isAndroid) return true;
    if (!_isIOS) return false;
    try {
      return await channel.invokeMethod<bool>('prepare') ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> play({
    required Duration duration,
    required bool reducedMotion,
  }) async {
    if (_isAndroid) {
      await stop();
      final ms = duration.inMilliseconds;
      // 0 = light, 1 = medium, 2 = heavy
      final cues = reducedMotion
          ? const [(.08, 0), (.48, 1), (.82, 2), (.95, 0)]
          : const [
              (.03, 0),
              (.11, 1),
              (.24, 0),
              (.38, 1),
              (.50, 1),
              (.68, 1),
              (.82, 2),
              (.89, 1),
              (.96, 0),
            ];
      for (final (fraction, level) in cues) {
        _fallbackTimers.add(
          Timer(Duration(milliseconds: (ms * fraction).round()), () {
            switch (level) {
              case 2:
                HapticFeedback.heavyImpact();
              case 1:
                HapticFeedback.mediumImpact();
              default:
                HapticFeedback.lightImpact();
            }
          }),
        );
      }
      return;
    }
    if (!_isIOS) return;
    try {
      await channel.invokeMethod<void>('play', {
        'duration': duration.inMilliseconds / 1000,
        'reducedMotion': reducedMotion,
      });
    } catch (_) {
      /* An unavailable Taptic Engine never blocks launch. */
    }
  }

  @override
  Future<void> stop() async {
    for (final timer in _fallbackTimers) {
      timer.cancel();
    }
    _fallbackTimers.clear();
    if (!_isIOS) return;
    try {
      await channel.invokeMethod<void>('stop');
    } catch (_) {
      /* Best effort. */
    }
  }
}

/// Owns only a cold launch. Navigation and app state live below this widget;
/// returning from the background never creates a second launch sequence.
class DreamLaunch extends StatefulWidget {
  const DreamLaunch({
    super.key,
    required this.initialize,
    this.haptics,
    this.onBackgroundReady,
  });
  final Future<LaunchDestination> Function() initialize;
  final LaunchHaptics? haptics;
  final VoidCallback? onBackgroundReady;
  @override
  State<DreamLaunch> createState() => _DreamLaunchState();
}

class _DreamLaunchState extends State<DreamLaunch>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController fill = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1750),
  );
  late final AnimationController reveal = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
  );
  late final LaunchHaptics haptics = widget.haptics ?? IPhoneLaunchHaptics();
  LaunchDestination? destination;
  bool assetsReady = false,
      assetsRequested = false,
      started = false,
      preparing = false,
      finished = false,
      failed = false,
      reduced = false;
  bool get foreground =>
      WidgetsBinding.instance.lifecycleState == null ||
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    fill.addStatusListener((status) {
      if (status == AnimationStatus.completed) {
        unawaited(haptics.stop());
        _revealWhenReady();
      }
    });
    reveal.addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted) {
        setState(() => finished = true);
      }
    });
    _load();
  }

  Future<void> _load() async {
    try {
      final next = await widget.initialize();
      if (!mounted) return;
      setState(() {
        destination = next;
        failed = false;
      });
      _startWhenReady();
    } catch (error) {
      debugPrint('DreamSpace bootstrap: $error');
      if (mounted) setState(() => failed = true);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!assetsRequested) {
      assetsRequested = true;
      // Keep the matching native storyboard until this exact image is decoded.
      unawaited(
        precacheImage(
          const AssetImage(launchBackground),
          context,
          onError: (error, stack) => debugPrint('Launch background: $error'),
        ).whenComplete(() {
          widget.onBackgroundReady?.call();
          if (!mounted) return;
          assetsReady = true;
          _startWhenReady();
        }),
      );
    }
  }

  Future<void> _startWhenReady() async {
    if (!mounted ||
        !assetsReady ||
        destination == null ||
        started ||
        preparing ||
        !foreground) {
      return;
    }
    preparing = true;
    reduced =
        destination!.reducedMotion || MediaQuery.disableAnimationsOf(context);
    final enabled = destination!.haptics;
    final tactile = enabled && await haptics.prepare();
    preparing = false;
    if (!mounted || !foreground) return;
    started = true;
    fill.duration = Duration(milliseconds: reduced ? 1200 : 1750);
    reveal.duration = Duration(milliseconds: reduced ? 180 : 260);
    setState(() {});
    // A single native pattern follows the same clock as the visual fill.
    // No timers or per-frame platform messages are used for haptics.
    fill.forward();
    if (tactile) {
      unawaited(haptics.play(duration: fill.duration!, reducedMotion: reduced));
    }
    // Warm up heavy PNG/WebP assets while the launch animation plays so opening
    // Settings, Profile, Journal, or Dream details never decodes mid-transition.
    unawaited(DreamImageCache.warmUp(context));
  }

  void _revealWhenReady() {
    if (mounted &&
        foreground &&
        destination != null &&
        fill.isCompleted &&
        !reveal.isAnimating) {
      reveal.forward();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (!started) {
        _startWhenReady();
      } else if (!finished) {
        if (!fill.isCompleted) {
          fill.forward();
        } else {
          _revealWhenReady();
        }
      }
    } else {
      fill.stop(canceled: false);
      reveal.stop(canceled: false);
      unawaited(haptics.stop());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(haptics.stop());
    fill.dispose();
    reveal.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (destination != null)
            ExcludeSemantics(
              excluding: !finished,
              child: IgnorePointer(
                ignoring: !finished,
                child: TickerMode(enabled: finished, child: destination!.app),
              ),
            ),
          if (!finished)
            AnimatedBuilder(
              animation: reveal,
              builder: (context, child) => Opacity(
                opacity: 1 - Curves.easeOut.transform(reveal.value),
                child: child,
              ),
              child: BlockSemantics(
                child: AbsorbPointer(
                  child: AnnotatedRegion<SystemUiOverlayStyle>(
                    value: SystemUiOverlayStyle.light,
                    child: LaunchArtwork(
                      progress: fill,
                      reveal: reveal,
                      reducedMotion: reduced,
                    ),
                  ),
                ),
              ),
            ),
          if (failed)
            MaterialApp(
              theme: ThemeData.dark(),
              home: Scaffold(
                backgroundColor: launchNight,
                body: SafeArea(
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(28),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text(
                            'Не удалось открыть DreamSpace',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: Color(0xfff4f1ff),
                              fontSize: 18,
                            ),
                          ),
                          const SizedBox(height: 12),
                          TextButton(
                            onPressed: () {
                              setState(() => failed = false);
                              _load();
                            },
                            child: const Text(
                              'Попробовать снова',
                              style: TextStyle(color: Color(0xffc0acff)),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class LaunchArtwork extends StatelessWidget {
  const LaunchArtwork({
    super.key,
    required this.progress,
    this.reveal,
    this.reducedMotion = false,
  });
  final Animation<double> progress;
  final Animation<double>? reveal;
  final bool reducedMotion;
  @override
  Widget build(BuildContext context) {
    final background = Image.asset(
      launchBackground,
      fit: BoxFit.cover,
      alignment: Alignment.center,
      excludeFromSemantics: true,
      gaplessPlayback: true,
      errorBuilder: (_, error, stack) => const SizedBox.expand(),
    );
    return ColoredBox(
      color: launchNight,
      child: Stack(
        alignment: Alignment.center,
        fit: StackFit.expand,
        children: [
          if (!reducedMotion && reveal != null)
            AnimatedBuilder(
              animation: reveal!,
              child: background,
              builder: (context, child) {
                final zoom = 1 + Curves.easeOutCubic.transform(reveal!.value) * .06;
                return Transform.scale(scale: zoom, child: child);
              },
            )
          else
            background,
          if (!reducedMotion)
            Positioned.fill(
              child: IgnorePointer(
                child: ExcludeSemantics(
                  child: RepaintBoundary(
                    child: CustomPaint(
                      painter: _LaunchSkyEffectsPainter(progress),
                    ),
                  ),
                ),
              ),
            ),
          Center(
            child: Transform.translate(
              offset: const Offset(0, 40),
              child: LaunchEmblem(
                progress: progress,
                reveal: reveal,
                reducedMotion: reducedMotion,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Full-viewport atmospheric effects (aurora drifts, shooting stars, floating
/// stardust, and climax starburst rays). Draws nothing at t == 0 so cold launch
/// transitions seamlessly from the static iOS storyboard.
class _LaunchSkyEffectsPainter extends CustomPainter {
  _LaunchSkyEffectsPainter(this.progress) : super(repaint: progress);
  final Animation<double> progress;

  static const _lavender = Color(0xffc0acff);
  static const _cream = Color(0xfffff6e5);
  static const _gold = Color(0xfff3cf98);

  @override
  void paint(Canvas canvas, Size size) {
    final t = progress.value;
    if (t <= 0) return;
    final bloom = Curves.easeOutCubic.transform(t);
    // LaunchEmblem is shifted +40pt vertically while the crescent sits 40pt
    // above emblem center (90 - 130 = -40), placing the crescent at exact
    // viewport center.
    final moonCenter = Offset(size.width / 2, size.height / 2);

    // 1. Drifting aurora / nebula light veils across the night sky.
    final drift = math.sin(t * math.pi * 1.4) * 28;
    final auroraA = Offset(size.width * .18 + drift, size.height * .24 - drift * .4);
    final radiusA = size.shortestSide * .72;
    canvas.drawCircle(
      auroraA,
      radiusA,
      Paint()
        ..shader = ui.Gradient.radial(
          auroraA,
          radiusA,
          [
            const Color(0xff7e63e8).withValues(alpha: .16 * bloom),
            const Color(0xff4a34a6).withValues(alpha: .07 * bloom),
            Colors.transparent,
          ],
          const [0, .48, 1],
        ),
    );
    final auroraB = Offset(size.width * .84 - drift * .8, size.height * .72 + drift * .5);
    final radiusB = size.shortestSide * .68;
    canvas.drawCircle(
      auroraB,
      radiusB,
      Paint()
        ..shader = ui.Gradient.radial(
          auroraB,
          radiusB,
          [
            const Color(0xff5c8ae6).withValues(alpha: .14 * bloom),
            const Color(0xff5a42b8).withValues(alpha: .06 * bloom),
            Colors.transparent,
          ],
          const [0, .5, 1],
        ),
    );

    // 2. Floating luminous stardust / soft bokeh motes drifting gently upward.
    const motes = [
      (.10, .28, 1.3, .0, true),
      (.22, .16, 1.8, .35, false),
      (.36, .22, 1.0, .72, false),
      (.64, .18, 1.6, .18, true),
      (.82, .25, 1.2, .55, false),
      (.90, .38, 1.9, .92, true),
      (.14, .56, 1.5, .44, false),
      (.08, .72, 2.1, .81, true),
      (.26, .82, 1.2, .12, false),
      (.44, .88, 1.4, .63, false),
      (.72, .80, 1.7, .29, true),
      (.88, .68, 1.3, .76, false),
      (.78, .44, 1.1, .50, false),
      (.18, .40, 1.0, .95, false),
      (.52, .14, 1.5, .60, true),
      (.60, .86, 1.1, .08, false),
      (.32, .70, 1.6, .38, true),
      (.84, .12, 1.2, .86, false),
    ];
    for (final m in motes) {
      final tw = .5 + .5 * math.sin(t * math.pi * 3.4 + m.$4 * math.pi * 2);
      final pos = Offset(
        size.width * m.$1 + math.sin(t * 5 + m.$4 * 9) * 5,
        size.height * m.$2 - t * 22 * (.6 + m.$3 * .3),
      );
      final alpha = (.22 + .42 * tw) * bloom;
      if (m.$5) {
        canvas.drawCircle(
          pos,
          m.$3 * (2.6 + tw),
          Paint()
            ..color = _lavender.withValues(alpha: alpha * .35)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
        );
      }
      canvas.drawCircle(
        pos,
        m.$3 * (.8 + .3 * tw),
        Paint()..color = (m.$5 ? _cream : _lavender).withValues(alpha: alpha),
      );
    }

    // 3. Two staggered diagonal shooting stars across the upper sky.
    _drawMeteor(
      canvas,
      t: t,
      startT: .14,
      endT: .48,
      from: Offset(size.width * .12, size.height * .13),
      to: Offset(size.width * .72, size.height * .31),
      color: _cream,
      tailFraction: .30,
    );
    _drawMeteor(
      canvas,
      t: t,
      startT: .44,
      endT: .78,
      from: Offset(size.width * .88, size.height * .19),
      to: Offset(size.width * .32, size.height * .38),
      color: _gold,
      tailFraction: .26,
    );

    // 4. Climax celestial starburst / rotating light rays behind the crescent.
    if (t > .72) {
      final rayT = ((t - .72) / .28).clamp(0.0, 1.0);
      final intensity = math.sin(rayT * math.pi * .85).clamp(0.0, 1.0);
      final maxLen = size.shortestSide * (.28 + .16 * Curves.easeOutCubic.transform(rayT));
      canvas.save();
      canvas.translate(moonCenter.dx, moonCenter.dy);
      canvas.rotate(rayT * .28);
      const count = 12;
      for (var i = 0; i < count; i++) {
        final angle = (i * math.pi * 2) / count;
        final len = maxLen * (i.isEven ? 1.0 : .68);
        final end = Offset(math.cos(angle) * len, math.sin(angle) * len);
        final rayColor = i.isEven ? _cream : _lavender;
        canvas.drawLine(
          Offset.zero,
          end,
          Paint()
            ..strokeWidth = i.isEven ? 4.2 : 2.2
            ..strokeCap = StrokeCap.round
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5)
            ..shader = ui.Gradient.linear(
              Offset.zero,
              end,
              [
                rayColor.withValues(alpha: .32 * intensity),
                Colors.transparent,
              ],
            ),
        );
        canvas.drawLine(
          Offset.zero,
          end * .78,
          Paint()
            ..strokeWidth = i.isEven ? 1.2 : .75
            ..strokeCap = StrokeCap.round
            ..shader = ui.Gradient.linear(
              Offset.zero,
              end * .78,
              [
                rayColor.withValues(alpha: .28 * intensity),
                Colors.transparent,
              ],
            ),
        );
      }
      canvas.restore();
    }
  }

  void _drawMeteor(
    Canvas canvas, {
    required double t,
    required double startT,
    required double endT,
    required Offset from,
    required Offset to,
    required Color color,
    required double tailFraction,
  }) {
    if (t <= startT || t >= endT) return;
    final p = Curves.easeOutQuad.transform((t - startT) / (endT - startT));
    final fade = math.sin(p * math.pi).clamp(0.0, 1.0);
    final head = Offset.lerp(from, to, p)!;
    final tail = Offset.lerp(from, to, (p - tailFraction).clamp(0.0, 1.0))!;
    canvas.drawLine(
      tail,
      head,
      Paint()
        ..strokeWidth = 2.6
        ..strokeCap = StrokeCap.round
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3)
        ..shader = ui.Gradient.linear(
          tail,
          head,
          [color.withValues(alpha: 0), _lavender.withValues(alpha: .42 * fade)],
        ),
    );
    canvas.drawLine(
      tail,
      head,
      Paint()
        ..strokeWidth = 1.15
        ..strokeCap = StrokeCap.round
        ..shader = ui.Gradient.linear(
          tail,
          head,
          [color.withValues(alpha: 0), color.withValues(alpha: .92 * fade)],
        ),
    );
    canvas.drawCircle(
      head,
      3.5,
      Paint()
        ..color = color.withValues(alpha: .45 * fade)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
    );
    canvas.drawCircle(
      head,
      1.4,
      Paint()..color = color.withValues(alpha: .95 * fade),
    );
  }

  @override
  bool shouldRepaint(covariant _LaunchSkyEffectsPainter old) =>
      old.progress != progress;
}

/// Fixed brand artwork, shared with the native launch image. Its text is part of
/// the mark; app content continues to respect the user's preferred text size.
class LaunchEmblem extends StatelessWidget {
  const LaunchEmblem({
    super.key,
    required this.progress,
    this.reveal,
    this.reducedMotion = false,
  });
  final Animation<double> progress;
  final Animation<double>? reveal;
  final bool reducedMotion;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Dream Space',
    textDirection: TextDirection.ltr,
    child: ExcludeSemantics(
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: Listenable.merge([
            progress,
            ?reveal,
          ]),
          builder: (context, child) {
            final revealValue = reveal == null
                ? 0.0
                : Curves.easeOutCubic.transform(reveal!.value);
            // Gentle zoom-dissolve into the app: the emblem grows and lifts
            // slightly as the night background fades out.
            final scale =
                1 + revealValue * (reducedMotion ? 0 : .06);
            final lift = revealValue * (reducedMotion ? 0 : 12);
            return Transform.translate(
              offset: Offset(0, -lift),
              child: Transform.scale(
                scale: scale,
                child: child,
              ),
            );
          },
          child: SizedBox(
            width: 280,
            height: 260,
            child: Stack(
              alignment: Alignment.topLeft,
              children: [
                Positioned.fill(
                  child: CustomPaint(
                    painter: _LaunchOrbitPainter(progress, reducedMotion),
                  ),
                ),
                Positioned(
                  left: 102,
                  top: 52,
                  width: 76,
                  height: 76,
                  child: CustomPaint(
                    painter: CrescentFillPainter(
                      progress,
                      reducedMotion: reducedMotion,
                    ),
                  ),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  top: 150,
                  child: AnimatedBuilder(
                    animation: progress,
                    builder: (context, _) {
                      final t = progress.value;
                      final glow = reducedMotion
                          ? 0.0
                          : Curves.easeOut.transform(
                              ((t - .15) / .7).clamp(0.0, 1.0),
                            );
                      final shimmer = ((t - .42) / .48).clamp(0.0, 1.0);
                      final text = Text(
                        'Dream Space',
                        textDirection: TextDirection.ltr,
                        textAlign: TextAlign.center,
                        textScaler: TextScaler.noScaling,
                        style: TextStyle(
                          fontFamily: 'Lora',
                          fontSize: 28,
                          fontWeight: FontWeight.w400,
                          letterSpacing: 1,
                          height: 1.25,
                          color: const Color(0xffeee8fc),
                          decoration: TextDecoration.none,
                          shadows: glow > 0
                              ? [
                                  Shadow(
                                    color: const Color(
                                      0xffc0acff,
                                    ).withValues(alpha: .36 * glow),
                                    blurRadius: 14 * glow,
                                  ),
                                ]
                              : null,
                        ),
                      );
                      if (reducedMotion || shimmer <= 0 || shimmer >= 1) {
                        return text;
                      }
                      final sweep = -0.35 + shimmer * 1.7;
                      return ShaderMask(
                        blendMode: BlendMode.srcATop,
                        shaderCallback: (bounds) => LinearGradient(
                          begin: Alignment(sweep - 0.28, -0.2),
                          end: Alignment(sweep + 0.28, 0.2),
                          colors: [
                            Colors.transparent,
                            const Color(0xfffff8eb).withValues(alpha: .65),
                            Colors.transparent,
                          ],
                          stops: const [0, .5, 1],
                        ).createShader(bounds),
                        child: text,
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class _LaunchOrbitPainter extends CustomPainter {
  _LaunchOrbitPainter(this.progress, this.reducedMotion)
    : super(repaint: progress);
  final Animation<double> progress;
  final bool reducedMotion;

  @override
  void paint(Canvas canvas, Size size) {
    const center = Offset(140, 90);
    const lavender = Color(0xffc0acff);
    const cream = Color(0xfffff6e5);
    final t = progress.value;
    final phase = Curves.easeInOutCubic.transform(t);
    final bloom = Curves.easeOutCubic.transform(t);

    // Atmospheric lunar aura behind the crescent, fading in from 0 so frame 0
    // remains identical to the static storyboard.
    if (!reducedMotion && t > 0) {
      final auraPulse = 1 + .08 * math.sin(t * math.pi * 2.6);
      final auraRadius = (56 + 22 * bloom) * auraPulse;
      canvas.drawCircle(
        center,
        auraRadius,
        Paint()
          ..shader = ui.Gradient.radial(
            center,
            auraRadius,
            [
              cream.withValues(alpha: .13 * bloom),
              lavender.withValues(alpha: .16 * bloom),
              const Color(0xff5b47a8).withValues(alpha: .07 * bloom),
              Colors.transparent,
            ],
            const [0, .35, .68, 1],
          ),
      );
    }

    // Secondary counter-tilted ethereal orbit + counter-orbiting golden comet.
    if (!reducedMotion && t > 0) {
      const gold = Color(0xfff3cf98);
      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.rotate(.26);
      final outerOrbit = Rect.fromCenter(
        center: Offset.zero,
        width: 214,
        height: 124,
      );
      canvas.drawOval(
        outerOrbit,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = .55
          ..color = lavender.withValues(alpha: .11 * bloom),
      );
      if (phase > 0) {
        final angle2 = 2.45 - phase * 1.9;
        canvas.drawArc(
          outerOrbit,
          angle2,
          .52,
          false,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.05
            ..strokeCap = StrokeCap.round
            ..shader = ui.Gradient.sweep(
              Offset.zero,
              [gold.withValues(alpha: .82 * bloom), gold.withValues(alpha: 0)],
              null,
              TileMode.clamp,
              angle2,
              angle2 + .52,
            ),
        );
        final p2 = Offset(107 * math.cos(angle2), 62 * math.sin(angle2));
        canvas.drawCircle(
          p2,
          4.8,
          Paint()
            ..color = gold.withValues(alpha: .34 * bloom)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
        );
        canvas.drawCircle(
          p2,
          1.55,
          Paint()..color = cream.withValues(alpha: .92 * bloom),
        );
      }
      canvas.restore();
    }

    // Main orbit ring (matches storyboard at t == 0).
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(-.38);
    final orbit = Rect.fromCenter(center: Offset.zero, width: 182, height: 108);
    canvas.drawOval(
      orbit,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = .65
        ..color = lavender.withValues(alpha: .14 + .12 * bloom),
    );
    if (!reducedMotion && phase > 0) {
      final angle = -.9 + phase * 1.85;
      // Soft luminous tail glow + crisp inner arc.
      canvas.drawArc(
        orbit,
        angle - .78,
        .78,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.2
          ..strokeCap = StrokeCap.round
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3.5)
          ..shader = ui.Gradient.sweep(
            Offset.zero,
            [lavender.withValues(alpha: 0), lavender.withValues(alpha: .42)],
            null,
            TileMode.clamp,
            angle - .78,
            angle,
          ),
      );
      canvas.drawArc(
        orbit,
        angle - .68,
        .68,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.25
          ..strokeCap = StrokeCap.round
          ..shader = ui.Gradient.sweep(
            Offset.zero,
            [
              lavender.withValues(alpha: 0),
              lavender.withValues(alpha: .55),
              cream.withValues(alpha: .9),
            ],
            const [0, .65, 1],
            TileMode.clamp,
            angle - .68,
            angle,
          ),
      );

      // Trailing stardust sparkles along the comet wake.
      for (var i = 1; i <= 4; i++) {
        final back = angle - i * .14;
        final drift = math.sin(t * 14 + i * 2.1) * (1.5 + i * .45);
        final dust = Offset(
          (91 + drift) * math.cos(back),
          (54 - drift * .6) * math.sin(back),
        );
        final alpha = (.58 - i * .12) * math.sin(phase * math.pi).clamp(.25, 1);
        canvas.drawCircle(
          dust,
          1.35 - i * .22,
          Paint()..color = cream.withValues(alpha: alpha.clamp(0.0, 1.0)),
        );
      }

      final point = Offset(91 * math.cos(angle), 54 * math.sin(angle));
      final breathe = .5 + .5 * math.sin(t * math.pi * 3.4);
      canvas.drawCircle(
        point,
        6.5 + breathe * 2.8,
        Paint()
          ..color = lavender.withValues(alpha: .36 + .2 * breathe)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5.5),
      );
      canvas.drawCircle(point, 2.0, Paint()..color = cream);
      // Tiny 4-point star flare on the comet head.
      final flare = 4.2 + breathe * 2.0;
      final flarePaint = Paint()
        ..color = cream.withValues(alpha: .72 + .22 * breathe)
        ..strokeWidth = .75
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(
        point.translate(-flare, 0),
        point.translate(flare, 0),
        flarePaint,
      );
      canvas.drawLine(
        point.translate(0, -flare),
        point.translate(0, flare),
        flarePaint,
      );
    }
    canvas.restore();

    // Double concentric climax shockwave rings + 12 radial stardust sparks
    // synchronized with crescent completion and peak haptic impact.
    if (!reducedMotion && t > .74) {
      const gold = Color(0xfff3cf98);
      final rippleT = Curves.easeOutCubic.transform(
        ((t - .74) / .26).clamp(0.0, 1.0),
      );
      final rippleRadius = 26 + rippleT * 64;
      final rippleAlpha = (1 - rippleT) * .48;
      canvas.drawCircle(
        center,
        rippleRadius,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.7 * (1 - rippleT * .5)
          ..color = cream.withValues(alpha: rippleAlpha)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.2),
      );
      if (t > .79) {
        final ring2T = Curves.easeOutCubic.transform(
          ((t - .79) / .21).clamp(0.0, 1.0),
        );
        canvas.drawCircle(
          center,
          24 + ring2T * 82,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.15 * (1 - ring2T * .5)
            ..color = lavender.withValues(alpha: (1 - ring2T) * .36)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5),
        );
      }
      if (t > .76) {
        final burstT = Curves.easeOutCubic.transform(
          ((t - .76) / .24).clamp(0.0, 1.0),
        );
        final sparkFade = (1 - burstT).clamp(0.0, 1.0);
        for (var i = 0; i < 12; i++) {
          final a = (i * math.pi * 2) / 12 + .18;
          final reach = (i.isEven ? 54.0 : 38.0) * burstT;
          final sp = center + Offset(math.cos(a) * (24 + reach), math.sin(a) * (24 + reach));
          canvas.drawCircle(
            sp,
            (i.isEven ? 1.65 : 1.15) * (.5 + .5 * sparkFade),
            Paint()
              ..color = (i % 3 == 0 ? gold : cream).withValues(
                alpha: .88 * sparkFade,
              ),
          );
        }
      }
    }

    // Anchor stars (identical at t == 0, glowing & twinkling as t advances).
    const stars = [
      (Offset(213, 44), 3.4, .0),
      (Offset(65, 119), 2.5, .55),
      (Offset(89, 30), 1.7, 1.1),
    ];

    // Delicate constellation threads tracing between anchor stars.
    if (!reducedMotion && t > .22) {
      final lineT = Curves.easeInOutCubic.transform(
        ((t - .22) / .52).clamp(0.0, 1.0),
      );
      final lineAlpha = .20 * lineT * (1 - ((t - .86) / .14).clamp(0.0, 1.0) * .5);
      final threadPaint = Paint()
        ..strokeWidth = .55
        ..color = lavender.withValues(alpha: lineAlpha);
      final pA = stars[2].$1;
      final pB = stars[0].$1;
      final pC = stars[1].$1;
      canvas.drawLine(pA, Offset.lerp(pA, pB, lineT)!, threadPaint);
      if (lineT > .3) {
        final subT = ((lineT - .3) / .7).clamp(0.0, 1.0);
        canvas.drawLine(pA, Offset.lerp(pA, pC, subT)!, threadPaint);
      }
    }
    for (final star in stars) {
      final twinkle = reducedMotion
          ? 0.0
          : .5 + .5 * math.sin(t * math.pi * 3.0 + star.$3 * math.pi);
      final alpha =
          (.45 + .25 * phase) * (reducedMotion ? 1 : .72 + .28 * twinkle);
      if (!reducedMotion && t > 0) {
        canvas.drawCircle(
          star.$1,
          star.$2 * (1.2 + .5 * twinkle),
          Paint()
            ..color = lavender.withValues(alpha: .28 * twinkle * bloom)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
        );
      }
      final paint = Paint()
        ..color = Color.lerp(lavender, cream, twinkle * .45)!
            .withValues(alpha: alpha.clamp(0.0, 1.0))
        ..strokeWidth = .85
        ..strokeCap = StrokeCap.round;
      final arm = star.$2 * (reducedMotion ? 1 : .95 + .22 * twinkle);
      canvas.drawLine(star.$1.translate(-arm, 0), star.$1.translate(arm, 0), paint);
      canvas.drawLine(star.$1.translate(0, -arm), star.$1.translate(0, arm), paint);
    }

    // Secondary micro-stars that softly awaken as the night sky illuminates.
    if (!reducedMotion && t > 0) {
      const microStars = [
        (Offset(238, 108), 1.4, .2),
        (Offset(44, 62), 1.2, .7),
        (Offset(196, 130), 1.5, 1.25),
        (Offset(118, 22), 1.1, 1.7),
        (Offset(54, 154), 1.3, 2.2),
      ];
      for (final ms in microStars) {
        final tw = .5 + .5 * math.sin(t * math.pi * 3.6 + ms.$3 * math.pi);
        canvas.drawCircle(
          ms.$1,
          ms.$2 * (.7 + .4 * tw),
          Paint()..color = cream.withValues(alpha: .42 * bloom * tw),
        );
      }
    }

    final ink = Paint()
      ..strokeWidth = .65
      ..color = lavender.withValues(alpha: .28 + .22 * phase);
    canvas.drawLine(const Offset(106, 210), const Offset(128, 210), ink);
    canvas.drawLine(const Offset(152, 210), const Offset(174, 210), ink);
    if (!reducedMotion && t > .55) {
      final glint = ((t - .55) / .40).clamp(0.0, 1.0);
      final fade = math.sin(glint * math.pi);
      final leftX = 128 - 22 * glint;
      final rightX = 152 + 22 * glint;
      final glintPaint = Paint()
        ..color = cream.withValues(alpha: .75 * fade)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2);
      canvas.drawCircle(Offset(leftX, 210), 1.6, glintPaint);
      canvas.drawCircle(Offset(rightX, 210), 1.6, glintPaint);
    }
    if (!reducedMotion && phase > 0) {
      final peak = t > .76
          ? 1 + .45 * math.sin(((t - .76) / .24).clamp(0.0, 1.0) * math.pi)
          : 1.0;
      canvas.drawCircle(
        const Offset(140, 210),
        7.5 * phase * peak,
        Paint()
          ..color = lavender.withValues(alpha: .32 * phase)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4.5),
      );
    }
    canvas.drawPath(
      Path()
        ..moveTo(140, 207)
        ..lineTo(143, 210)
        ..lineTo(140, 213)
        ..lineTo(137, 210)
        ..close(),
      Paint()
        ..color = Color.lerp(lavender, cream, phase * .5)!
            .withValues(alpha: .4 + .45 * phase),
    );
  }

  @override
  bool shouldRepaint(covariant _LaunchOrbitPainter old) =>
      old.progress != progress || old.reducedMotion != reducedMotion;
}

/// Small, stable silhouette shared with the static iOS launch image.
class CrescentFillPainter extends CustomPainter {
  CrescentFillPainter(this.progress, {this.reducedMotion = false})
    : super(repaint: progress);
  final Animation<double> progress;
  final bool reducedMotion;
  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.shortestSide / 76;
    canvas.save();
    canvas.translate(
      (size.width - 76 * scale) / 2,
      (size.height - 76 * scale) / 2,
    );
    canvas.scale(scale);
    final crescent = Path.combine(
      PathOperation.difference,
      Path()
        ..addOval(Rect.fromCircle(center: const Offset(38, 38), radius: 25)),
      Path()
        ..addOval(Rect.fromCircle(center: const Offset(49, 29), radius: 24)),
    );
    final t = progress.value;
    final phase = ((t - .09) / .73).clamp(0.0, 1.0);
    final amount = Curves.easeInOutCubic.transform(phase);
    canvas.drawPath(
      crescent,
      Paint()..color = const Color(0xffc0acff).withValues(alpha: .055),
    );
    canvas.drawPath(
      crescent,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = .8
        ..color = const Color(0xffd1c5f5).withValues(alpha: .28 + .25 * amount),
    );
    if (amount > 0) {
      if (!reducedMotion) {
        // Warm inner-to-outer lunar halo around the filling crescent.
        canvas.drawPath(
          crescent,
          Paint()
            ..color = const Color(0xffad98e5).withValues(alpha: .32 * amount)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 9),
        );
        canvas.drawPath(
          crescent,
          Paint()
            ..color = const Color(0xfff6edda).withValues(alpha: .24 * amount)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3.5),
        );
      }
      canvas.save();
      canvas.clipPath(crescent);
      final level = 66 - 56 * amount;
      final amplitude = reducedMotion ? 0.0 : math.sin(amount * math.pi) * 1.45;

      // Soft translucent back wave for liquid depth.
      if (!reducedMotion && amount < .98) {
        final backWave = Path()
          ..moveTo(0, 76)
          ..lineTo(0, level - 1.2);
        for (var x = 0.0; x <= 76; x += 2) {
          backWave.lineTo(
            x,
            level - 1.0 + math.sin(x / 11 - t * 6.5 + 1.4) * (amplitude * .85),
          );
        }
        backWave.lineTo(76, 76);
        backWave.close();
        canvas.drawPath(
          backWave,
          Paint()..color = const Color(0xffd9cbff).withValues(alpha: .38),
        );
      }

      // Main molten-moonlight liquid wave.
      final water = Path()
        ..moveTo(0, 76)
        ..lineTo(0, level);
      final crest = Path();
      for (var x = 0.0; x <= 76; x += 2) {
        final y = level + math.sin(x / 12 + t * 8.2) * amplitude;
        water.lineTo(x, y);
        if (x == 0) {
          crest.moveTo(x, y);
        } else {
          crest.lineTo(x, y);
        }
      }
      water.lineTo(76, 76);
      water.close();
      canvas.drawPath(
        water,
        Paint()
          ..shader = ui.Gradient.linear(
            const Offset(18, 12),
            const Offset(55, 66),
            const [
              Color(0xfffff7e6),
              Color(0xffece4ff),
              Color(0xffb59ef0),
            ],
            const [0, .52, 1],
          ),
      );

      // Luminous meniscus highlight along the top of the rising wave.
      if (!reducedMotion && amount < .99) {
        canvas.drawPath(
          crest,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.4
            ..color = const Color(0xfffffdf7).withValues(alpha: .85)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.2),
        );
        // Subtle rising luminous motes inside the filled liquid.
        const motes = [
          (20.0, .06, 1.0),
          (25.0, .28, 1.35),
          (29.0, .52, .9),
          (34.0, .18, 1.2),
          (39.0, .42, 1.0),
          (43.0, .68, .85),
          (47.0, .82, 1.1),
          (23.0, .74, .95),
        ];
        for (final mote in motes) {
          final rise = ((t * 1.4 + mote.$2) % 1.0);
          final y = 66 - rise * (66 - level - 2).clamp(0.0, 56.0);
          if (y > level + 2) {
            final fade = math.sin(rise * math.pi);
            canvas.drawCircle(
              Offset(mote.$1 + math.sin(t * 7 + mote.$2 * 8) * 1.5, y),
              mote.$3,
              Paint()..color = const Color(0xfffffdf7).withValues(alpha: .6 * fade),
            );
          }
        }
      }
      canvas.restore();

      // Crisp double star gleam at the crescent horn when fill completes.
      if (!reducedMotion && t > .68) {
        final gleam = math.sin(((t - .68) / .32).clamp(0.0, 1.0) * math.pi);
        const horn = Offset(61, 19);
        canvas.drawCircle(
          horn,
          5.5 * gleam,
          Paint()
            ..color = const Color(0xfffff6e5).withValues(alpha: gleam * .45)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
        );
        final paint = Paint()
          ..color = const Color(0xfffffdf7).withValues(alpha: gleam * .92)
          ..strokeWidth = .95
          ..strokeCap = StrokeCap.round;
        final major = 4.2 * gleam;
        final minor = 2.4 * gleam;
        canvas.drawLine(horn.translate(0, -major), horn.translate(0, major), paint);
        canvas.drawLine(horn.translate(-major, 0), horn.translate(major, 0), paint);
        canvas.drawLine(
          horn.translate(-minor, -minor),
          horn.translate(minor, minor),
          paint..strokeWidth = .6,
        );
        canvas.drawLine(
          horn.translate(minor, -minor),
          horn.translate(-minor, minor),
          paint,
        );
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CrescentFillPainter old) =>
      old.progress != progress || old.reducedMotion != reducedMotion;
}
