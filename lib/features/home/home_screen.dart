import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/asset_precache.dart';
import '../../core/design.dart';
import '../../core/internal_page.dart';
import '../../core/native_glass.dart';
import '../../core/route_surface.dart';
import '../../data/auth_state.dart';
import '../../data/processing.dart';
import '../../data/providers.dart';
import '../../models/dream.dart';
import '../dream_map/map_screen.dart';
import '../insights/insights_screen.dart';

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

  Future<void> _refresh() async {
    if (ref.read(settingsProvider)['haptics'] != 'false') {
      HapticFeedback.lightImpact();
    }
    final auth = ref.read(authProvider);
    if (auth.isAuthenticated && auth.isServerConfigured) {
      await ref.read(syncEngineProvider).syncNow();
      await ref.read(processingServiceProvider).restoreActiveJobs();
      final repo = ref.read(repositoryProvider);
      final latest = await repo.all();
      final cache = ref.read(coverCacheProvider);
      for (final d in latest.take(5)) {
        if (d.hasServerCover) {
          unawaited(cache.resolve(d.artwork, thumb: true));
        }
      }
    } else {
      await Future<void>.delayed(const Duration(milliseconds: 350));
    }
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
                    SliverToBoxAdapter(
                      child: SizedBox(height: MediaQuery.paddingOf(context).top),
                    ),
                    CupertinoSliverRefreshControl(
                      onRefresh: _refresh,
                    ),
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                        Rhythm.gutter,
                        20,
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
                                Text(
                                  tr(en, 'Сегодня', 'Today'),
                                  style: display(
                                    width < 370 ? 28 : 34,
                                  ).copyWith(
                                    letterSpacing: -1.1,
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.onSurface,
                                  ),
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
                                    color: InternalStyle.muted(context),
                                  ),
                                ),
                                SizedBox(height: width * .08),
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
                                                  color: InternalStyle.accent(context)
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
                            if (width >= 360 && scale <= 1.25)
                              Row(
                                children: [
                                  Expanded(child: _RecordButton(en: en)),
                                  const SizedBox(width: 10),
                                  Expanded(child: _DictateButton(en: en)),
                                ],
                              )
                            else ...[
                              _RecordButton(en: en),
                              const SizedBox(height: 10),
                              _DictateButton(en: en),
                            ],
                            const SizedBox(height: Rhythm.s),
                            Text(
                              tr(
                                en,
                                'Каждый сон имеет значение',
                                'Every dream matters',
                              ),
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 12,
                                color: InternalStyle.muted(context),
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
                                  onTap: () => Navigator.of(
                                    context,
                                    rootNavigator: true,
                                  ).push(
                                    dreamPageRoute(
                                      context,
                                      const InsightsScreen(),
                                    ),
                                  ),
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
                                            horizontal: 4,
                                          ),
                                          child: Column(
                                            children: [
                                              MoodOrb(
                                                mood,
                                                en: en,
                                                size: width > 600 ? 64 : 48,
                                                itemWidth:
                                                    (width > 600 ? 104.0 : 94.0) *
                                                    scale.clamp(1.0, 1.5),
                                                onTap: () => context.go(
                                                  '/journal?mood=${mood.name}',
                                                ),
                                              ),
                                              Text(
                                                '${dreams.where((d) => d.mood == mood).length}',
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w500,
                                                  color: InternalStyle.muted(
                                                    context,
                                                  ),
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
                                          color: InternalStyle.accent(context),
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
                                            color: Theme.of(
                                              context,
                                            ).colorScheme.onSurface,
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
    this.radius = DreamRadius.card,
  });
  final Widget child;
  final EdgeInsets padding;
  final double radius;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final light = Theme.of(context).brightness == Brightness.light;
    final border = BorderRadius.circular(radius);
    return DefaultTextStyle.merge(
      style: TextStyle(
        color: Theme.of(context).colorScheme.onSurface,
        fontFamily: uiFont,
      ),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: border,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: light
                ? const [Color(0xf7ffffff), Color(0xf2f4f0fc)]
                : const [Color(0xeb191e3e), Color(0xf010142c)],
          ),
          border: Border.all(
            color: light
                ? InternalStyle.accent(context).withValues(alpha: .12)
                : Colors.white.withValues(alpha: .11),
            width: .65,
          ),
          boxShadow: light
              ? [
                  BoxShadow(
                    color: const Color(0xff231b4a).withValues(alpha: .05),
                    blurRadius: 18,
                    offset: const Offset(0, 6),
                  ),
                ]
              : null,
        ),
        padding: padding,
        child: child,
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
    final linkColor = InternalStyle.accent(context);
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: display(19, weight: FontWeight.w600).copyWith(
              color: Theme.of(context).colorScheme.onSurface,
            ),
          ),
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

class _HeroDream extends ConsumerWidget {
  const _HeroDream(this.dream, {required this.en});
  final Dream dream;
  final bool en;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final proc = ref.watch(dreamProcessingStateProvider(dream.id));
    final isProcessing = dream.pendingProcessing || (proc?.isActive ?? false);
    final isFailed =
        (proc?.isFailed ?? false) || dream.status == ProcessingStatus.failed;
    final titleReady = hasGeneratedTitle(dream);
    final artworkLoading = isDreamArtworkLoading(dream, proc);
    final displayTitle = titleReady
        ? dream.title
        : isProcessing
        ? tr(en, 'Обрабатывается…', 'Processing…')
        : dreamTitle(dream, en);
    final stageHint = isProcessing || isFailed
        ? (proc?.statusSummary(en) ??
              (dream.source == DreamSource.dictated &&
                      dream.description.trim().isEmpty
                  ? tr(en, 'Расшифровываем запись…', 'Transcribing recording…')
                  : tr(en, 'Анализируем сон…', 'Analyzing dream…')))
        : null;
    final openProcessing =
        (isProcessing && dream.description.trim().isEmpty) || isFailed;

    return _Pressable(
      onPressed: () => context.push(
        openProcessing ? '/processing/${dream.id}' : '/dream/${dream.id}',
      ),
      label: displayTitle,
      child: _Glass(
        padding: EdgeInsets.zero,
        radius: 24,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(
              child: DreamArtwork(
                dream.artwork,
                radius: 24,
                loading: artworkLoading,
              ),
            ),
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
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Flexible(
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 260),
                          child: Text(
                            displayTitle,
                            key: ValueKey(displayTitle),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: display(
                              21,
                            ).copyWith(color: HomeStyle.text, height: 1.1),
                          ),
                        ),
                      ),
                      if (isProcessing) ...[
                        const SizedBox(width: 8),
                        const CupertinoActivityIndicator(
                          radius: 7.5,
                          color: Palette.lavender,
                        ),
                      ] else if (isFailed) ...[
                        const SizedBox(width: 8),
                        const Icon(
                          CupertinoIcons.exclamationmark_circle_fill,
                          size: 16,
                          color: Color(0xffff8a98),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 6),
                  if (stageHint != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text(
                        stageHint,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                          color: isFailed
                              ? const Color(0xffff9aa6)
                              : Palette.lavender,
                        ),
                      ),
                    ),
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
                              _Pill(
                                dream.mood!.label(en),
                                moodColor(dream.mood),
                              ),
                            if (!isProcessing || dream.mood != null)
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
                    onPressed: _openEditor,
                  ),
                )
              : _Pressable(
                  label: tr(en, 'Записать сон', 'Record Dream'),
                  onPressed: _openEditor,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(28),
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 50),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(28),
                        gradient: const LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            Palette.accentDeep,
                            Palette.accentDeepEnd,
                          ],
                        ),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: .32),
                          width: .8,
                        ),
                      ),
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          Positioned.fill(
                            child: IgnorePointer(
                              child: Opacity(
                                opacity: .20,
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
                              horizontal: 10,
                              vertical: 14,
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(
                                  CupertinoIcons.plus_circle_fill,
                                  size: 18,
                                  color: Colors.white,
                                ),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    tr(en, 'Записать сон', 'Record Dream'),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontFamily: uiFont,
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w600,
                                      color: Colors.white,
                                    ),
                                  ),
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
    // Secondary to Record: equal height 50pt pill distinguished by style, not size.
    final light = Theme.of(context).brightness == Brightness.light;
    final opaque =
        ref.watch(settingsProvider)['opaque'] == 'true' ||
        MediaQuery.highContrastOf(context);
    final useRealGlass = usesNativeGlass && !opaque;
    final surface = Container(
      constraints: const BoxConstraints(minHeight: 50),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: light
              ? const [Color(0xe8ffffff), Color(0xdcece7fa)]
              : const [Color(0xcc2c3156), Color(0xc41b203d)],
        ),
        border: Border.all(
          color: light
              ? InternalStyle.accent(context).withValues(alpha: .18)
              : Colors.white.withValues(alpha: .22),
          width: .7,
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 13),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            CupertinoIcons.waveform,
            size: 18,
            color: InternalStyle.accent(context),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              tr(en, 'Продиктовать', 'Dictate'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: uiFont,
                fontSize: 14.5,
                fontWeight: FontWeight.w500,
                color: Theme.of(context).colorScheme.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
    return _Pressable(
      label: tr(en, 'Продиктовать', 'Dictate'),
      onPressed: openDictation,
      child: useRealGlass
          ? NativeGlassBackdrop(radius: 28, child: surface)
          : ClipRRect(
              borderRadius: BorderRadius.circular(28),
              child: opaque
                  ? surface
                  : BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                      child: surface,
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
          child: DreamArtwork(dream.artwork, radius: 12),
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
                style: TextStyle(
                  fontSize: 13.5,
                  height: 1.35,
                  color: InternalStyle.muted(context),
                ),
              ),
              const SizedBox(height: 5),
              Text(
                formatDate(dream.date, en),
                style: TextStyle(
                  fontSize: 12,
                  color: InternalStyle.muted(context),
                ),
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
