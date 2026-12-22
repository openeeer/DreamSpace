import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/design.dart';
import '../../core/internal_page.dart';
import '../../data/auth_state.dart';
import '../../data/providers.dart';
import '../../data/sync_engine.dart';
import '../dreams/journal_components.dart';
import '../insights/analytics.dart';
import 'profile_hero.dart';

abstract final class ProfileStyle {
  static const maxWidth = 460.0;
  static const gutter = Rhythm.gutter;
  static const panelRadius = 27.0;
  static const divider = Color(0x26baa6ef);
}

class ProfileScreen extends ConsumerWidget {
  const ProfileScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) => DreamsBuilder(
    builder: (dreams, en) {
      final stats = DreamStats(dreams), settings = ref.watch(settingsProvider);
      final auth = ref.watch(authProvider);
      final sync = ref.watch(syncStatusProvider).value ?? const SyncStatus();
      final joined = auth.user?.createdAt ?? DateTime.tryParse(settings['joined'] ?? '');
      final rawName = (auth.user?.displayName.trim().isNotEmpty == true
              ? auth.user!.displayName.trim()
              : (settings['userName'] ?? '').trim());
      final displayName = rawName.isNotEmpty
          ? rawName
          : tr(en, 'Исследователь снов', 'Dream Explorer');
      final light = Theme.of(context).brightness == Brightness.light;
      return Scaffold(
        body: Stack(
          children: [
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.transparent,
                        Colors.transparent,
                        (light ? Colors.white : Palette.night).withValues(
                          alpha: .2,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: 300,
              child: ProfileLandscape(),
            ),
            CustomScrollView(
              key: const PageStorageKey('profile-scroll'),
              physics: const BouncingScrollPhysics(
                parent: AlwaysScrollableScrollPhysics(),
              ),
              slivers: [
                SliverToBoxAdapter(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        maxWidth: ProfileStyle.maxWidth,
                      ),
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          ProfileStyle.gutter,
                          MediaQuery.paddingOf(context).top + 20,
                          ProfileStyle.gutter,
                          MediaQuery.viewPaddingOf(context).bottom + 122,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    tr(en, 'Мой мир', 'My Universe'),
                                    style: display(
                                      MediaQuery.sizeOf(context).width < 360
                                          ? 28
                                          : 32,
                                    ).copyWith(height: 1.05),
                                  ),
                                ),
                                DreamGlassIconButton(en: en),
                              ],
                            ),
                            const SizedBox(height: Rhythm.s),
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: Text(
                                    tr(
                                      en,
                                      'Здесь живут твои сны\nи самые смелые идеи',
                                      'Your dreams and boldest\nideas live here',
                                    ),
                                    style: TextStyle(
                                      fontSize: 14,
                                      height: 1.35,
                                      color: Theme.of(
                                        context,
                                      ).colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                                ProfileHandwritten(en: en),
                              ],
                            ),
                            const SizedBox(height: Rhythm.s),
                            const DreamProfileHero(),
                            GestureDetector(
                              onTap: () => _editDisplayName(context, ref, rawName, en),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Flexible(
                                    child: Text(
                                      displayName,
                                      textAlign: TextAlign.center,
                                      style: display(22).copyWith(
                                        height: 1.2,
                                        color: Theme.of(context).colorScheme.onSurface,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Icon(
                                    CupertinoIcons.pencil,
                                    size: 14,
                                    color: InternalStyle.muted(context),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: Rhythm.xs),
                            Text(
                              joined == null
                                  ? dreamCount(dreams.length, en)
                                  : '${tr(en, 'В дневнике с', 'Journaling since')} ${formatDate(joined, en)}',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 13,
                                height: 1.35,
                                color: InternalStyle.muted(context),
                              ),
                            ),
                            const SizedBox(height: Rhythm.s),
                            Center(
                              child: auth.isAuthenticated
                                  ? DreamChip(
                                      sync.syncing
                                          ? tr(en, 'Синхронизация…', 'Syncing…')
                                          : !sync.online
                                          ? tr(
                                              en,
                                              'Оффлайн · в очереди ${sync.pendingCount}',
                                              'Offline · ${sync.pendingCount} queued',
                                            )
                                          : sync.pendingCount > 0
                                          ? tr(
                                              en,
                                              'Ожидают отправки: ${sync.pendingCount}',
                                              'Pending sync: ${sync.pendingCount}',
                                            )
                                          : tr(en, 'Облако синхронизировано', 'Cloud synced'),
                                      color: sync.online
                                          ? Palette.mint
                                          : Palette.gold,
                                      onTap: () => ref.read(syncEngineProvider).syncNow(),
                                    )
                                  : DreamChip(
                                      tr(en, 'Войти для облака и ИИ', 'Sign in for cloud & AI'),
                                      color: InternalStyle.accent(context),
                                      onTap: () => context.push('/auth?from=settings'),
                                    ),
                            ),
                            const SizedBox(height: Rhythm.l),
                            DreamStatsPanel(
                              total: dreams.length,
                              streak: stats.streak,
                              lucid: stats.lucid,
                              en: en,
                            ),
                            const SizedBox(height: Rhythm.m),
                            DreamProfileMenu(en: en),
                            const SizedBox(height: Rhythm.l),
                            DreamPrivacyQuote(en: en),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            if (!light)
              const Positioned(
                left: -30,
                right: -30,
                bottom: -20,
                height: 145,
                child: BottomNebulaGlow(opacity: .43),
              ),
          ],
        ),
      );
    },
  );
}

Future<void> _editDisplayName(
  BuildContext context,
  WidgetRef ref,
  String current,
  bool en,
) async {
  final ctrl = TextEditingController(text: current);
  final saved = await showCupertinoDialog<String>(
    context: context,
    builder: (ctx) => CupertinoAlertDialog(
      title: Text(tr(en, 'Как тебя называть?', 'Display name')),
      content: Padding(
        padding: const EdgeInsets.only(top: 12),
        child: CupertinoTextField(
          controller: ctrl,
          autofocus: true,
          placeholder: tr(en, 'Исследователь снов', 'Dream Explorer'),
        ),
      ),
      actions: [
        CupertinoDialogAction(
          onPressed: () => Navigator.of(ctx).pop(),
          child: Text(tr(en, 'Отмена', 'Cancel')),
        ),
        CupertinoDialogAction(
          isDefaultAction: true,
          onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
          child: Text(tr(en, 'Сохранить', 'Save')),
        ),
      ],
    ),
  );
  ctrl.dispose();
  if (saved != null && saved.isNotEmpty) {
    await ref.read(authProvider.notifier).updateDisplayName(saved);
  }
}

class DreamGlassIconButton extends ConsumerWidget {
  const DreamGlassIconButton({super.key, required this.en});
  final bool en;
  @override
  Widget build(BuildContext context, WidgetRef ref) => JournalIconButton(
    label: tr(en, 'Настройки', 'Settings'),
    icon: CupertinoIcons.gear,
    onPressed: () {
      if (ref.read(settingsProvider)['haptics'] != 'false') {
        HapticFeedback.selectionClick();
      }
      context.push('/settings');
    },
  );
}

class DreamStatsPanel extends StatelessWidget {
  const DreamStatsPanel({
    super.key,
    required this.total,
    required this.streak,
    required this.lucid,
    required this.en,
  });
  final int total, streak, lucid;
  final bool en;
  @override
  Widget build(BuildContext context) => DreamGlassSurface(
    radius: DreamRadius.card,
    padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 6),
    child: IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < 3; i++) ...[
            if (i > 0)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: VerticalDivider(
                  width: 1,
                  thickness: .7,
                  color: Theme.of(context).brightness == Brightness.light
                      ? Colors.black.withValues(alpha: .08)
                      : ProfileStyle.divider,
                ),
              ),
            Expanded(
              child: Semantics(
                label: [
                  tr(en, '$total записанных снов', '$total recorded dreams'),
                  tr(en, '$streak дней подряд', '$streak day streak'),
                  tr(en, '$lucid осознанных сна', '$lucid lucid dreams'),
                ][i],
                excludeSemantics: true,
                child: Column(
                  children: [
                    Icon(
                      [
                        CupertinoIcons.sparkles,
                        CupertinoIcons.leaf_arrow_circlepath,
                        CupertinoIcons.cloud,
                      ][i],
                      size: 18,
                      color: InternalStyle.accent(context),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      '${[total, streak, lucid][i]}',
                      style: display(24).copyWith(
                        color: Theme.of(context).colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      [
                        tr(en, 'снов', 'dreams'),
                        tr(en, 'дней подряд', 'day streak'),
                        tr(en, 'осознанных', 'lucid'),
                      ][i],
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.3,
                        color: InternalStyle.muted(context),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    ),
  );
}

class DreamProfileMenu extends StatelessWidget {
  const DreamProfileMenu({super.key, required this.en});
  final bool en;
  @override
  Widget build(BuildContext context) {
    final items = [
      (
        CupertinoIcons.person_2,
        tr(en, 'Персонажи снов', 'Dream characters'),
        tr(
          en,
          'Кто приходит в твои сны',
          'The people who visit your dreams',
        ),
        '/characters',
        Palette.lavender,
      ),
      (
        CupertinoIcons.photo,
        tr(en, 'Коллекция образов', 'Dream Elements'),
        tr(
          en,
          'Сохранённые места, люди и символы',
          'Saved places, people and symbols',
        ),
        '/elements',
        Palette.blue,
      ),
      (
        CupertinoIcons.chart_bar_fill,
        tr(en, 'Наблюдения', 'Insights'),
        tr(en, 'Аналитика твоих снов', 'Patterns in your dreams'),
        '/insights',
        Palette.mint,
      ),
      (
        CupertinoIcons.calendar,
        tr(en, 'Календарь снов', 'Dream Calendar'),
        tr(en, 'История по дням', 'Your history, day by day'),
        '/profile/calendar',
        Palette.gold,
      ),
      (
        CupertinoIcons.gear,
        tr(en, 'Настройки', 'Settings'),
        tr(en, 'Персонализация и параметры', 'Personalization and preferences'),
        '/settings',
        const Color(0xff9c8bf5),
      ),
    ];
    return DreamGlassSurface(
      radius: DreamRadius.card,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
      child: Column(
        children: [
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0)
              Divider(
                height: .5,
                thickness: .5,
                indent: 44,
                color: Theme.of(context).brightness == Brightness.light
                    ? Colors.black.withValues(alpha: .08)
                    : Colors.white.withValues(alpha: .10),
              ),
            DreamProfileMenuItem(
              icon: items[i].$1,
              title: items[i].$2,
              subtitle: items[i].$3,
              path: items[i].$4,
              iconColor: items[i].$5,
            ),
          ],
        ],
      ),
    );
  }
}

class DreamProfileMenuItem extends ConsumerWidget {
  const DreamProfileMenuItem({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.path,
    this.iconColor,
  });
  final IconData icon;
  final String title, subtitle, path;
  final Color? iconColor;
  @override
  Widget build(BuildContext context, WidgetRef ref) => CupertinoButton(
    padding: const EdgeInsets.symmetric(vertical: 12),
    onPressed: () {
      if (ref.read(settingsProvider)['haptics'] != 'false') {
        HapticFeedback.selectionClick();
      }
      context.push(path);
    },
    child: Row(
      children: [
        DreamIconBubble(icon, color: iconColor),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontFamily: uiFont,
                  fontSize: 16,
                  fontWeight: FontWeight.w500,
                  color: Theme.of(context).colorScheme.onSurface,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                subtitle,
                style: TextStyle(
                  fontFamily: uiFont,
                  fontSize: 12,
                  height: 1.35,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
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

class DreamPrivacyQuote extends StatelessWidget {
  const DreamPrivacyQuote({super.key, required this.en});
  final bool en;
  @override
  Widget build(BuildContext context) => Center(
    child: FractionallySizedBox(
      widthFactor: .86,
      child: Column(
        children: [
          Text(
            tr(
              en,
              '«Твои сны хранятся на этом устройстве.\nТолько ты решаешь, с кем ими поделиться».',
              '“Your dreams live on this device.\nYou decide who to share them with.”',
            ),
            textAlign: TextAlign.center,
            style: display(13).copyWith(
              fontStyle: FontStyle.italic,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              height: 1.65,
            ),
          ),
          const SizedBox(height: 16),
          Container(
            width: 36,
            height: .7,
            color: Palette.lavender.withValues(alpha: .55),
          ),
        ],
      ),
    ),
  );
}
