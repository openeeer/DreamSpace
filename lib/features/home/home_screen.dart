import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/asset_precache.dart';
import '../../core/design.dart';
import '../../core/native_glass.dart';
import '../../data/providers.dart';
import '../../models/dream.dart';
import '../dream_map/map_screen.dart';

abstract final class HomeStyle {
  static const ink = Color(0xff080e29);
  static const glass = Color(0x70121838);
  static const border = Color(0x55b6a5ff);
  static const text = Color(0xfff5f1ff);
  static const muted = Color(0xffbebbd4);
}

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});
  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  final scroll = ScrollController();
  final pages = PageController();
  int page = 0;
  @override
  void dispose() {
    scroll.dispose();
    pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => DreamsBuilder(
    builder: (dreams, en) {
      final reduced =
          MediaQuery.disableAnimationsOf(context) ||
          ref.watch(settingsProvider)['animations'] == 'reduced';
      final light = Theme.of(context).brightness == Brightness.light;
      final recent = [...dreams]..sort((a, b) => b.date.compareTo(a.date));
      final featured = recent.take(5).toList();
      return Scaffold(
        body: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
            final cardHeight =
                math.max(192.0, (width - Rhythm.gutter * 2) / 2.25) *
                math.max(1, scale);
            return Stack(
              children: [
                Positioned.fill(
                  child: IgnorePointer(
                    child: AnimatedBuilder(
                      animation: scroll,
                      builder: (context, _) => Stack(
                        children: [
                          Positioned(
                            top:
                                MediaQuery.paddingOf(context).top -
                                28 -
                                (reduced || !scroll.hasClients
                                    ? 0
                                    : scroll.offset * .2),
                            right: -width * .03,
                            width: width * .94,
                            height: width * .78,
                            child: Opacity(
                              opacity: light ? .28 : .95,
                              child: const _FadedLibrary(),
                            ),
                          ),
                          Positioned.fill(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                    Colors.transparent,
                                    Colors.transparent,
                                    (light ? Colors.white : HomeStyle.ink)
                                        .withValues(alpha: .35),
                                  ],
                                  stops: const [0, .5, 1],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                CustomScrollView(
                  key: const PageStorageKey('home-scroll'),
                  controller: scroll,
                  physics: const BouncingScrollPhysics(
                    parent: AlwaysScrollableScrollPhysics(),
                  ),
                  slivers: [
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                        Rhythm.gutter,
                        MediaQuery.paddingOf(context).top + 20,
                        Rhythm.gutter,
                        MediaQuery.viewPaddingOf(context).bottom + 122,
                      ),
                      sliver: SliverList.list(
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(left: 2),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        'DreamSpace',
                                        style: display(
                                          width < 370 ? 28 : 32,
                                        ).copyWith(letterSpacing: -1.5),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    _Glass(
                                      padding: EdgeInsets.zero,
                                      radius: 30,
                                      child: CupertinoButton(
                                        padding: const EdgeInsets.all(12),
                                        onPressed: () {
                                          if (ref.read(
                                                settingsProvider,
                                              )['haptics'] !=
                                              'false') {
                                            HapticFeedback.selectionClick();
                                          }
                                          context.go('/profile');
                                        },
                                        child: Icon(
                                          CupertinoIcons.moon_fill,
                                          size: 21,
                                          color: light
                                              ? Theme.of(
                                                  context,
                                                ).colorScheme.primary
                                              : Palette.lavender,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: Rhythm.s),
                                Text(
                                  tr(
                                    en,
                                    'Твой дневник сновидений',
                                    'Your dream journal',
                                  ),
                                  style: TextStyle(
                                    fontSize: 15,
                                    color: light
                                        ? Theme.of(
                                            context,
                                          ).colorScheme.onSurface
                                        : HomeStyle.muted,
                                  ),
                                ),
                                SizedBox(height: width * .1),
                              ],
                            ),
                          ),
                          if (featured.isEmpty)
                            EmptyDreams(en: en)
                          else ...[
                            SizedBox(
                              height: cardHeight,
                              child: PageView.builder(
                                key: const PageStorageKey<String>(
                                  'home-carousel',
                                ),
                                controller: pages,
                                itemCount: featured.length,
                                onPageChanged: (value) =>
                                    setState(() => page = value),
                                itemBuilder: (context, i) => Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 1,
                                  ),
                                  child: _HeroDream(featured[i], en: en),
                                ),
                              ),
                            ),
                            if (featured.length > 1)
                              SizedBox(
                                height: 44,
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    for (var i = 0; i < featured.length; i++)
                                      Semantics(
                                        label: tr(
                                          en,
                                          'Сон ${i + 1}',
                                          'Dream ${i + 1}',
                                        ),
                                        selected: page == i,
                                        button: true,
                                        child: GestureDetector(
                                          behavior: HitTestBehavior.opaque,
                                          onTap: () => reduced
                                              ? pages.jumpToPage(i)
                                              : pages.animateToPage(
                                                  i,
                                                  duration: const Duration(
                                                    milliseconds: 280,
                                                  ),
                                                  curve: Curves.easeOutCubic,
                                                ),
                                          child: SizedBox(
                                            width: 44,
                                            height: 44,
                                            child: Center(
                                              child: AnimatedContainer(
                                                duration: reduced
                                                    ? Duration.zero
                                                    : const Duration(
                                                        milliseconds: 180,
                                                      ),
                                                width: page == i ? 10 : 5,
                                                height: 5,
                                                decoration: BoxDecoration(
                                                  borderRadius:
                                                      BorderRadius.circular(4),
                                                  color: Palette.lavender
                                                      .withValues(
                                                        alpha: page == i
                                                            ? 1
                                                            : .28,
                                                      ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            _RecordButton(en: en),
                            const SizedBox(height: 10),
                            _DictateButton(en: en),
                            const SizedBox(height: Rhythm.s),
                            Text(
                              tr(
                                en,
                                'Каждый сон имеет значение',
                                'Every dream matters',
                              ),
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 12,
                                color: Palette.secondary,
                              ),
                            ),
                          ],
                          const SizedBox(height: Rhythm.section),
                          _Glass(
                            child: Column(
                              children: [
                                _Heading(
                                  tr(en, 'Настроение снов', 'Dream moods'),
                                  en: en,
                                  onTap: () => context.push('/insights'),
                                ),
                                const SizedBox(height: Rhythm.m),
                                SingleChildScrollView(
                                  key: const PageStorageKey<String>(
                                    'home-moods',
                                  ),
                                  scrollDirection: Axis.horizontal,
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      for (final mood in [
                                        Mood.calm,
                                        Mood.strange,
                                        Mood.happy,
                                        Mood.peaceful,
                                        Mood.anxious,
                                      ])
                                        Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 3,
                                          ),
                                          child: Column(
                                            children: [
                                              MoodOrb(
                                                mood,
                                                en: en,
                                                size: width > 600 ? 64 : 48,
                                                itemWidth:
                                                    (width > 600 ? 94.0 : 78.0) *
                                                    scale.clamp(1.0, 1.5),
                                                onTap: () => context.go(
                                                  '/journal?mood=${mood.name}',
                                                ),
                                              ),
                                              Text(
                                                '${dreams.where((d) => d.mood == mood).length}',
                                                style: const TextStyle(
                                                  fontSize: 11,
                                                  color: Palette.secondary,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: Rhythm.l),
                          _Glass(
                            padding: EdgeInsets.zero,
                            child: Stack(
                              children: [
                                const Positioned(
                                  right: 0,
                                  top: 0,
                                  bottom: 0,
                                  width: 130,
                                  child: IgnorePointer(
                                    child: Opacity(
                                      opacity: .55,
                                      child: _QuoteMoon(),
                                    ),
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.all(18),
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '“',
                                        style: TextStyle(
                                          fontFamily: uiFont,
                                          fontWeight: FontWeight.w600,
                                          fontSize: 28,
                                          color: Palette.lavender,
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Text(
                                          tr(
                                            en,
                                            'Сны — это письма,\nкоторые мы пишем себе из будущего.',
                                            'Dreams are letters\nwe write to ourselves from the future.',
                                          ),
                                          style: display(15).copyWith(
                                            fontStyle: FontStyle.italic,
                                            height: 1.6,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 24),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: Rhythm.section),
                          _Heading(
                            tr(en, 'Последние записи', 'Recent dreams'),
                            en: en,
                            onTap: () => context.go('/journal'),
                          ),
                          const SizedBox(height: Rhythm.m),
                          if (recent.isNotEmpty)
                            _Glass(
                              padding: const EdgeInsets.all(6),
                              child: Column(
                                children: [
                                  for (
                                    var i = 0;
                                    i < math.min(3, recent.length);
                                    i++
                                  ) ...[
                                    if (i > 0)
                                      Divider(
                                        height: .5,
                                        thickness: .5,
                                        indent: 86,
                                        color: light
                                            ? Colors.black.withValues(alpha: .08)
                                            : Colors.white.withValues(alpha: .10),
                                      ),
                                    _RecentDream(recent[i], en: en),
                                  ],
                                ],
                              ),
                            ),
                          const SizedBox(height: Rhythm.section),
                          _Glass(
                            child: Column(
                              children: [
                                _Heading(
                                  tr(en, 'Карта снов', 'Dream map'),
                                  en: en,
                                  onTap: () => context.go('/map'),
                                ),
                                GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () => context.go('/map'),
                                  child: MapPreview(dreams),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (!light)
                  Positioned(
                    left: -width * .1,
                    right: -width * .1,
                    bottom: -24,
                    child: const BottomNebulaGlow(opacity: .52, height: 150),
                  ),
              ],
            );
          },
        ),
      );
    },
  );
}

class _FadedLibrary extends StatelessWidget {
  const _FadedLibrary();
  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (rect) => const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Colors.transparent,
          Colors.white,
          Colors.white,
          Colors.transparent,
        ],
        stops: [0, .12, .65, 1],
      ).createShader(rect),
      child: ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (rect) => const LinearGradient(
          colors: [Colors.transparent, Colors.white, Colors.white],
          stops: [0, .3, 1],
        ).createShader(rect),
        child: Image.asset(
          'assets/dreams/moon_library.webp',
          fit: BoxFit.cover,
          alignment: const Alignment(.65, 0),
          cacheWidth: DreamImageCache.dreamArtworkWidth,
          gaplessPlayback: true,
        ),
      ),
    ),
  );
}

class _QuoteMoon extends StatelessWidget {
  const _QuoteMoon();
  @override
  Widget build(BuildContext context) => Stack(
    alignment: Alignment.center,
    children: [
      const Icon(CupertinoIcons.moon, size: 28, color: Palette.gold),
      Positioned.fill(
        child: Image.asset(
          'assets/backgrounds/nebula_foreground.webp',
          fit: BoxFit.cover,
          cacheWidth: DreamImageCache.nebulaWidth,
          gaplessPlayback: true,
        ),
      ),
    ],
  );
}

class _Glass extends ConsumerWidget {
  const _Glass({
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.radius = 24,
  });
  final Widget child;
  final EdgeInsets padding;
  final double radius;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (usesNativeGlass && child is CupertinoButton) {
      final button = child as CupertinoButton;
      return NativeGlassButton(
        label: tr(ref.watch(englishProvider), 'Мой мир', 'My world'),
        icon: CupertinoIcons.moon_fill,
        onPressed: button.onPressed,
      );
    }
    final opaque =
        ref.watch(settingsProvider)['opaque'] == 'true' ||
        MediaQuery.highContrastOf(context);
    final light = Theme.of(context).brightness == Brightness.light;
    final useRealGlass = usesNativeGlass && !opaque;
    final border = BorderRadius.circular(radius);
    final surface = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: border,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: light
              ? [
                  Colors.white.withValues(
                    alpha: opaque
                        ? .98
                        : useRealGlass
                        ? .32
                        : .78,
                  ),
                  const Color(0xffe9e4f7).withValues(
                    alpha: opaque
                        ? .96
                        : useRealGlass
                        ? .22
                        : .68,
                  ),
                ]
              : [
                  Colors.white.withValues(
                    alpha: opaque
                        ? .10
                        : useRealGlass
                        ? .06
                        : .09,
                  ),
                  (opaque ? Palette.surface : const Color(0xff101634))
                      .withValues(
                        alpha: opaque
                            ? .98
                            : useRealGlass
                            ? .22
                            : .66,
                      ),
                ],
        ),
        border: Border.all(
          color: light
              ? const Color(0xff6652b8).withValues(alpha: opaque ? .4 : .14)
              : Colors.white.withValues(alpha: opaque ? .22 : .16),
          width: .65,
        ),
      ),
      child: Padding(padding: padding, child: child),
    );
    if (useRealGlass) {
      return NativeGlassBackdrop(radius: radius, child: surface);
    }
    return ClipRRect(
      borderRadius: border,
      child: opaque
          ? surface
          : BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
              child: surface,
            ),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.title, {required this.en, required this.onTap});
  final String title;
  final bool en;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final light = Theme.of(context).brightness == Brightness.light;
    final linkColor = light ? const Color(0xff5c48b8) : Palette.lavender;
    return Row(
      children: [
        Expanded(
          child: Text(title, style: display(19, weight: FontWeight.w600)),
        ),
        CupertinoButton(
          padding: const EdgeInsets.only(left: 10),
          minimumSize: const Size(44, 44),
          onPressed: onTap,
          child: Row(
            children: [
              Text(
                tr(en, 'Все', 'All'),
                style: TextStyle(
                  fontFamily: uiFont,
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: linkColor,
                ),
              ),
              const SizedBox(width: 4),
              Icon(
                CupertinoIcons.chevron_forward,
                size: 13,
                color: linkColor,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _HeroDream extends StatelessWidget {
  const _HeroDream(this.dream, {required this.en});
  final Dream dream;
  final bool en;
  @override
  Widget build(BuildContext context) => _Pressable(
    onPressed: () => context.push('/dream/${dream.id}'),
    label: dreamTitle(dream, en),
    child: _Glass(
      padding: EdgeInsets.zero,
      radius: 24,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(child: DreamArtwork(dream.artwork, radius: 24)),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  Color(0xf0080e29),
                  Color(0xd0080e29),
                  Color(0x10080e29),
                ],
                stops: [0, .42, 1],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  formatDate(dream.date, en),
                  style: const TextStyle(fontSize: 12, color: HomeStyle.muted),
                ),
                const SizedBox(height: 6),
                Text(
                  dreamTitle(dream, en),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: display(
                    21,
                  ).copyWith(color: HomeStyle.text, height: 1.1),
                ),
                const SizedBox(height: 6),
                Expanded(
                  child: FractionallySizedBox(
                    widthFactor: .67,
                    alignment: Alignment.topLeft,
                    child: LayoutBuilder(
                      builder: (context, c) => Text(
                        dream.description,
                        maxLines:
                            (c.maxHeight /
                                    MediaQuery.textScalerOf(
                                      context,
                                    ).scale(18.2))
                                .floor()
                                .clamp(1, 3),
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          height: 1.4,
                          color: HomeStyle.muted,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 5,
                        children: [
                          if (dream.mood != null)
                            _Pill(dream.mood!.label(en), moodColor(dream.mood)),
                          _Pill(dream.type.label(en), Palette.lavender),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Palette.lavender.withValues(alpha: .16),
                        border: Border.all(color: HomeStyle.border),
                      ),
                      child: const Icon(
                        CupertinoIcons.chevron_right,
                        color: HomeStyle.text,
                        size: 17,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: HomeStyle.border),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _Pill extends StatelessWidget {
  const _Pill(this.label, this.color);
  final String label;
  final Color color;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
    decoration: BoxDecoration(
      color: color.withValues(alpha: .12),
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: color.withValues(alpha: .4), width: .7),
    ),
    child: Text(label, style: TextStyle(fontSize: 11, color: color)),
  );
}

class _RecordButton extends ConsumerStatefulWidget {
  const _RecordButton({required this.en});
  final bool en;
  @override
  ConsumerState<_RecordButton> createState() => _RecordButtonState();
}

class _RecordButtonState extends ConsumerState<_RecordButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _glow = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );
  bool _played = false;

  @override
  void dispose() {
    _glow.dispose();
    super.dispose();
  }

  void _openEditor() {
    if (ref.read(settingsProvider)['haptics'] != 'false') {
      HapticFeedback.mediumImpact();
    }
    context.push('/record');
  }

  @override
  Widget build(BuildContext context) {
    final en = widget.en;
    final reduced =
        MediaQuery.disableAnimationsOf(context) ||
        ref.watch(settingsProvider)['animations'] == 'reduced';
    final active = !reduced && TickerMode.valuesOf(context).enabled;
    if (active && !_played) {
      _played = true;
      _glow.forward();
    } else if (reduced && _glow.isAnimating) {
      _glow.stop();
    }

    return AnimatedBuilder(
      animation: _glow,
      builder: (context, _) {
        final pulse = reduced ? 0.5 : 0.4 + 0.6 * math.sin(_glow.value * math.pi);
        final halo = DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(32),
            boxShadow: [
              BoxShadow(
                color: const Color(
                  0xff8c6ff7,
                ).withValues(alpha: .22 + .11 * pulse),
                blurRadius: 22 + 8 * pulse,
                spreadRadius: 1,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: usesNativeGlass
              ? SizedBox(
                  width: double.infinity,
                  child: NativeGlassButton(
                    label: tr(en, 'Записать сон', 'Record Dream'),
                    icon: CupertinoIcons.plus_circle_fill,
                    showIconLabel: true,
                    prominent: true,
                    large: true,
                    onPressed: _openEditor,
                  ),
                )
              : _Pressable(
                  label: tr(en, 'Записать сон', 'Record Dream'),
                  onPressed: _openEditor,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(30),
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 58),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(30),
                        gradient: const LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            Color(0xee9568ea),
                            Color(0xe85a50cf),
                            Color(0xee5479d8),
                          ],
                        ),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: .36),
                          width: .8,
                        ),
                      ),
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          Positioned.fill(
                            child: IgnorePointer(
                              child: Opacity(
                                opacity: .24,
                                child: Image.asset(
                                  'assets/backgrounds/nebula_foreground.webp',
                                  fit: BoxFit.cover,
                                  cacheWidth: DreamImageCache.nebulaWidth,
                                  gaplessPlayback: true,
                                ),
                              ),
                            ),
                          ),
                          if (!reduced)
                            Positioned.fill(
                              child: IgnorePointer(
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment(-1.4 + 2.8 * _glow.value, -0.4),
                                      end: Alignment(-0.4 + 2.8 * _glow.value, 0.4),
                                      colors: [
                                        Colors.transparent,
                                        Colors.white.withValues(alpha: .14),
                                        Colors.transparent,
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 22,
                              vertical: 16,
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(
                                  CupertinoIcons.plus_circle_fill,
                                  size: 21,
                                  color: HomeStyle.text,
                                ),
                                const SizedBox(width: 10),
                                Flexible(
                                  child: Text(
                                    tr(en, 'Записать сон', 'Record Dream'),
                                    style: TextStyle(
                                      fontFamily: uiFont,
                                      fontSize: 16,
                                      fontWeight: FontWeight.w600,
                                      color: HomeStyle.text,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Icon(
                                  CupertinoIcons.sparkles,
                                  size: 19,
                                  color: HomeStyle.text.withValues(alpha: .88),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
        );
        return halo;
      },
    );
  }
}

class _DictateButton extends ConsumerWidget {
  const _DictateButton({required this.en});
  final bool en;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    void openDictation() {
      if (ref.read(settingsProvider)['haptics'] != 'false') {
        HapticFeedback.lightImpact();
      }
      context.push('/record/dictate');
    }

    if (usesNativeGlass) {
      return SizedBox(
        width: double.infinity,
        child: NativeGlassButton(
          label: tr(en, 'Продиктовать', 'Dictate'),
          icon: CupertinoIcons.waveform,
          showIconLabel: true,
          onPressed: openDictation,
        ),
      );
    }
    // Secondary to Record: quiet glass pill, mic symbol, same 44pt target.
    final light = Theme.of(context).brightness == Brightness.light;
    return _Pressable(
      label: tr(en, 'Продиктовать', 'Dictate'),
      onPressed: openDictation,
      child: _Glass(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        radius: 24,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              CupertinoIcons.waveform,
              size: 18,
              color: light
                  ? Theme.of(context).colorScheme.primary
                  : Palette.lavender,
            ),
            const SizedBox(width: Rhythm.s),
            Flexible(
              child: Text(
                tr(en, 'Продиктовать', 'Dictate'),
                style: TextStyle(
                  fontFamily: uiFont,
                  fontSize: 14.5,
                  fontWeight: FontWeight.w500,
                  color: light
                      ? Theme.of(context).colorScheme.onSurface
                      : HomeStyle.text,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Pressable extends ConsumerStatefulWidget {
  const _Pressable({
    required this.child,
    required this.onPressed,
    required this.label,
  });
  final Widget child;
  final VoidCallback onPressed;
  final String label;
  @override
  ConsumerState<_Pressable> createState() => _PressableState();
}

class _PressableState extends ConsumerState<_Pressable> {
  bool pressed = false;
  @override
  Widget build(BuildContext context) {
    final reduced =
        MediaQuery.disableAnimationsOf(context) ||
        ref.watch(settingsProvider)['animations'] == 'reduced';
    return Semantics(
      button: true,
      label: widget.label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => pressed = true),
        onTapCancel: () => setState(() => pressed = false),
        onTapUp: (_) => setState(() => pressed = false),
        onTap: widget.onPressed,
        child: AnimatedScale(
          scale: pressed && !reduced ? .985 : 1,
          duration: const Duration(milliseconds: 120),
          child: widget.child,
        ),
      ),
    );
  }
}

class _RecentDream extends StatelessWidget {
  const _RecentDream(this.dream, {required this.en});
  final Dream dream;
  final bool en;
  @override
  Widget build(BuildContext context) => CupertinoButton(
    padding: const EdgeInsets.all(6),
    onPressed: () => context.push('/dream/${dream.id}'),
    child: Row(
      children: [
        SizedBox(
          width: 66,
          height: 72,
          child: DreamArtwork(dream.artwork, radius: 14),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                dreamTitle(dream, en),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: display(
                  17,
                ).copyWith(color: Theme.of(context).colorScheme.onSurface),
              ),
              const SizedBox(height: 5),
              Text(
                dream.description,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  height: 1.35,
                  color: Palette.secondary,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                formatDate(dream.date, en),
                style: const TextStyle(fontSize: 10, color: Palette.secondary),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Icon(
          CupertinoIcons.chevron_forward,
          size: 14,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ],
    ),
  );
}
