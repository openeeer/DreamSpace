import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/cupertino.dart';
import '../../core/native_presentations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/asset_precache.dart';
import '../../core/design.dart';
import '../../core/native_glass.dart';
import '../../data/providers.dart';
import '../../models/dream.dart';

class JournalGlass extends ConsumerWidget {
  const JournalGlass({
    super.key,
    required this.child,
    this.radius = 24,
    this.accent = false,
    this.floating = false,
  });
  final Widget child;
  final double radius;
  final bool accent;
  final bool floating;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (usesNativeGlass) {
      if (child case final JournalIconButton button) {
        return NativeGlassButton(
          label: button.label,
          icon: button.icon,
          prominent: accent,
          onPressed: button.onPressed,
        );
      }
    }
    final light = Theme.of(context).brightness == Brightness.light;
    final opaque =
        ref.watch(settingsProvider)['opaque'] == 'true' ||
        MediaQuery.highContrastOf(context);
    final useRealGlass = usesNativeGlass && !opaque;
    final border = BorderRadius.circular(radius);
    final surface = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: border,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: accent
              ? [const Color(0xc8a47ff8), const Color(0xb0684fc0)]
              : light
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
                  Color(
                    opaque
                        ? 0xf5111633
                        : useRealGlass
                        ? 0x3b0e142f
                        : 0xab0e142f,
                  ),
                ],
        ),
        border: Border.all(
          color: accent
              ? Palette.lavender.withValues(alpha: .72)
              : light
              ? const Color(0xff6652b8).withValues(alpha: opaque ? .4 : .14)
              : Colors.white.withValues(alpha: opaque ? .22 : .16),
          width: .65,
        ),
      ),
      child: child,
    );
    if (useRealGlass) {
      return NativeGlassBackdrop(
        radius: radius,
        clear: floating,
        child: surface,
      );
    }
    if (!opaque) {
      return ClipRRect(
        borderRadius: border,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
          child: surface,
        ),
      );
    }
    return ClipRRect(borderRadius: border, child: surface);
  }
}

class JournalIconButton extends StatelessWidget {
  const JournalIconButton({
    super.key,
    required this.label,
    required this.icon,
    required this.onPressed,
    this.glass = true,
  });
  final String label;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool glass;
  @override
  Widget build(BuildContext context) {
    if (usesNativeGlass && nativeSymbol(icon) != null) {
      return NativeGlassButton(
        label: label,
        icon: icon,
        onPressed: onPressed,
        glass: glass,
      );
    }
    return Tooltip(
      message: label,
      child: CupertinoButton(
        padding: EdgeInsets.zero,
        minimumSize: const Size(44, 44),
        onPressed: onPressed,
        child: Icon(
          icon,
          size: 19,
          semanticLabel: label,
          color: Theme.of(context).colorScheme.onSurface,
        ),
      ),
    );
  }
}

class JournalFilter extends ConsumerWidget {
  const JournalFilter({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.expand = false,
  });
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool expand;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (usesNativeGlass) {
      final button = NativeGlassButton(
        label: label,
        selected: selected,
        prominent: selected,
        compact: true,
        showCheckmark: false,
        onPressed: () {
          if (ref.read(settingsProvider)['haptics'] != 'false') {
            HapticFeedback.selectionClick();
          }
          onTap();
        },
      );
      return expand ? SizedBox(width: double.infinity, child: button) : button;
    }
    final reduced =
        MediaQuery.disableAnimationsOf(context) ||
        ref.watch(settingsProvider)['animations'] == 'reduced';
    final light = Theme.of(context).brightness == Brightness.light;
    return Semantics(
      selected: selected,
      child: CupertinoButton(
        padding: EdgeInsets.zero,
        minimumSize: const Size(44, 44),
        onPressed: () {
          if (ref.read(settingsProvider)['haptics'] != 'false') {
            HapticFeedback.selectionClick();
          }
          onTap();
        },
        child: AnimatedContainer(
          duration: reduced ? Duration.zero : const Duration(milliseconds: 200),
          width: expand ? double.infinity : null,
          alignment: expand ? Alignment.center : null,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            color: selected
                ? Palette.lavender.withValues(alpha: light ? .22 : .26)
                : light
                ? Colors.white.withValues(alpha: .72)
                : Colors.white.withValues(alpha: .07),
            border: Border.all(
              color: selected
                  ? Palette.lavender.withValues(alpha: .82)
                  : light
                  ? const Color(0xff6652b8).withValues(alpha: .16)
                  : Colors.white.withValues(alpha: .15),
              width: .7,
            ),
            boxShadow: selected
                ? [
                    BoxShadow(
                      color: Palette.lavender.withValues(alpha: .22),
                      blurRadius: 12,
                    ),
                  ]
                : [],
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: uiFont,
              fontSize: 12.5,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: Theme.of(context).colorScheme.onSurface,
            ),
          ),
        ),
      ),
    );
  }
}

class DreamJournalCard extends ConsumerStatefulWidget {
  const DreamJournalCard({super.key, required this.dream, required this.en});
  final Dream dream;
  final bool en;
  @override
  ConsumerState<DreamJournalCard> createState() => _DreamJournalCardState();
}

class _DreamJournalCardState extends ConsumerState<DreamJournalCard> {
  bool pressed = false, saving = false;
  Future<void> favorite() async {
    if (saving) return;
    setState(() => saving = true);
    if (ref.read(settingsProvider)['haptics'] != 'false') {
      HapticFeedback.lightImpact();
    }
    try {
      await ref
          .read(repositoryProvider)
          .save(widget.dream.copyWith(favorite: !widget.dream.favorite));
    } catch (_) {
      if (mounted) await failure();
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> failure() => dreamAlert(
    context,
    title: tr(
      widget.en,
      'Не удалось выполнить действие',
      'Could not complete action',
    ),
    message: tr(widget.en, 'Попробуй ещё раз.', 'Please try again.'),
    closeLabel: tr(widget.en, 'Закрыть', 'Close'),
  );

  Future<void> menu() async {
    final en = widget.en, dream = widget.dream;
    final action = await dreamActionSheet(
      context,
      title: dreamTitle(dream, en),
      actions: [
        ('edit', tr(en, 'Редактировать', 'Edit')),
        (
          'favorite',
          dream.favorite
              ? tr(en, 'Убрать из избранного', 'Remove from favorites')
              : tr(en, 'В избранное', 'Add to favorites'),
        ),
        ('share', tr(en, 'Поделиться', 'Share')),
        ('delete', tr(en, 'Удалить', 'Delete')),
      ],
      cancelLabel: tr(en, 'Отмена', 'Cancel'),
      destructive: const {'delete'},
    );
    if (!mounted || action == null) return;
    try {
      switch (action) {
        case 'edit':
          context.push('/record?id=${dream.id}');
        case 'favorite':
          await favorite();
        case 'share':
          final box = context.findRenderObject() as RenderBox;
          await SharePlus.instance.share(
            ShareParams(
              title: dreamTitle(dream, en),
              text:
                  '${dreamTitle(dream, en)}\n${formatDate(dream.date, en)}\n\n${dream.description}',
              sharePositionOrigin: box.localToGlobal(Offset.zero) & box.size,
            ),
          );
        case 'delete':
          if (await confirm(
                context,
                en,
                tr(en, 'Удалить этот сон?', 'Delete this dream?'),
                tr(
                  en,
                  'Запись и её связи будут удалены.',
                  'This entry and its connections will be removed.',
                ),
              ) &&
              mounted) {
            await ref.read(repositoryProvider).delete(dream.id);
          }
      }
    } catch (_) {
      if (mounted) await failure();
    }
  }

  @override
  Widget build(BuildContext context) {
    final dream = widget.dream, en = widget.en;
    final reduced =
        MediaQuery.disableAnimationsOf(context) ||
        ref.watch(settingsProvider)['animations'] == 'reduced';
    final scale = MediaQuery.textScalerOf(context).scale(13) / 13;
    return LayoutBuilder(
      builder: (context, c) => Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: AnimatedScale(
          scale: pressed && !reduced ? .985 : 1,
          duration: const Duration(milliseconds: 110),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (_) => setState(() => pressed = true),
            onTapUp: (_) => setState(() => pressed = false),
            onTapCancel: () => setState(() => pressed = false),
            onTap: () => context.push('/dream/${dream.id}'),
            onLongPress: menu,
            child: Semantics(
              button: true,
              label: dreamTitle(dream, en),
              child: Container(
                height: math.max(178.0, c.maxWidth / 2.15) * math.max(1, scale),
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(23),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: .16),
                    width: .7,
                  ),
                  boxShadow: const [
                    BoxShadow(color: Color(0x33080c29), blurRadius: 22),
                  ],
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Image.asset(
                      'assets/dreams/${dream.artwork}.webp',
                      fit: BoxFit.cover,
                      alignment: Alignment.centerRight,
                      cacheWidth: DreamImageCache.dreamArtworkWidth,
                      gaplessPlayback: true,
                      errorBuilder: (_, error, stack) =>
                          DreamArtwork(dream.artwork),
                    ),
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            Color(0xf5080d25),
                            Color(0xc0080d25),
                            Color(0x05080d25),
                          ],
                          stops: [0, .44, 1],
                        ),
                      ),
                    ),
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Colors.transparent, Color(0x66080d25)],
                          stops: [.65, 1],
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(15, 13, 10, 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            formatDate(dream.date, en),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              color: Palette.secondary,
                            ),
                          ),
                          const SizedBox(height: 7),
                          FractionallySizedBox(
                            widthFactor: .88,
                            child: Text(
                              dreamTitle(dream, en),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: display(
                                20,
                              ).copyWith(color: Palette.text, height: 1.15),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Expanded(
                            child: FractionallySizedBox(
                              widthFactor: .62,
                              alignment: Alignment.topLeft,
                              child: LayoutBuilder(
                                builder: (context, area) => Text(
                                  dream.description,
                                  maxLines:
                                      (area.maxHeight /
                                              MediaQuery.textScalerOf(
                                                context,
                                              ).scale(17.55))
                                          .floor()
                                          .clamp(1, 5),
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    height: 1.35,
                                    color: Palette.secondary,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            if (dream.pendingProcessing)
                              JournalStatusChip(en: en, dream: dream),                            if (dream.mood != null)
                              JournalTag(
                                dream.mood!.label(en),
                                color: moodColor(dream.mood),
                              ),
                            JournalTag(dream.type.label(en)),
                          ],
                        ),
                      ),
                              const SizedBox(width: 4),
                              Container(
                                decoration: BoxDecoration(
                                  color: usesNativeGlass
                                      ? Colors.transparent
                                      : const Color(0xbb171b38),
                                  borderRadius: BorderRadius.circular(24),
                                  border: usesNativeGlass
                                      ? null
                                      : Border.all(
                                          color: Palette.lavender.withValues(
                                            alpha: .18,
                                          ),
                                          width: .6,
                                        ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (usesNativeGlass)
                                      JournalIconButton(
                                        label: dream.favorite
                                            ? tr(
                                                en,
                                                'Убрать из избранного',
                                                'Remove from favorites',
                                              )
                                            : tr(
                                                en,
                                                'В избранное',
                                                'Add to favorites',
                                              ),
                                        icon: dream.favorite
                                            ? CupertinoIcons.heart_fill
                                            : CupertinoIcons.heart,
                                        onPressed: favorite,
                                      )
                                    else
                                      TweenAnimationBuilder<double>(
                                        key: ValueKey(dream.favorite),
                                        tween: Tween(
                                          begin: dream.favorite && !reduced
                                              ? 1.18
                                              : 1,
                                          end: 1,
                                        ),
                                        duration: const Duration(
                                          milliseconds: 220,
                                        ),
                                        builder: (context, value, child) =>
                                            Transform.scale(
                                              scale: value,
                                              child: child,
                                            ),
                                        child: JournalIconButton(
                                          label: dream.favorite
                                              ? tr(
                                                  en,
                                                  'Убрать из избранного',
                                                  'Remove from favorites',
                                                )
                                              : tr(
                                                  en,
                                                  'В избранное',
                                                  'Add to favorites',
                                                ),
                                          icon: dream.favorite
                                              ? CupertinoIcons.heart_fill
                                              : CupertinoIcons.heart,
                                          onPressed: saving ? null : favorite,
                                        ),
                                      ),
                                    if (usesNativeGlass)
                                      const SizedBox(width: 8),
                                    JournalIconButton(
                                      label: tr(
                                        en,
                                        'Действия со сном',
                                        'Dream actions',
                                      ),
                                      icon: CupertinoIcons.ellipsis,
                                      onPressed: menu,
                                    ),
                                  ],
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
                          borderRadius: BorderRadius.circular(23),
                          border: Border.all(
                            color: Palette.lavender.withValues(alpha: .23),
                            width: .7,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class JournalTag extends StatelessWidget {
  const JournalTag(this.label, {super.key, this.color = Palette.lavender});
  final String label;
  final Color color;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
    decoration: BoxDecoration(
      color: color.withValues(alpha: .16),
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: color.withValues(alpha: .3), width: .6),
    ),
    child: Text(label, style: TextStyle(fontSize: 10, color: color)),
  );
}

/// Quiet badge for server-pending or offline-queued dreams. Tapping it opens
/// the live processing view instead of the dream detail — the dreamer sees
/// what stage the assistant is on. Never blocks the rest of the card.
class JournalStatusChip extends StatelessWidget {
  const JournalStatusChip({super.key, required this.en, required this.dream});
  final bool en;
  final Dream dream;
  @override
  Widget build(BuildContext context) {
    final color = dream.status == ProcessingStatus.failed
        ? Palette.gold
        : Palette.blue;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => context.push('/processing/${dream.id}'),
      child: Semantics(
        label: dream.status == ProcessingStatus.failed
            ? tr(en, 'Обработка не удалась. Открыть статус', 'Processing failed. Open status')
            : tr(en, 'Ещё обрабатывается. Открыть статус', 'Still processing. Open status'),
        button: true,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          decoration: BoxDecoration(
            color: color.withValues(alpha: .14),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: color.withValues(alpha: .3), width: .6),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                dream.status == ProcessingStatus.failed
                    ? CupertinoIcons.wifi_exclamationmark
                    : CupertinoIcons.hourglass,
                size: 9,
                color: color,
              ),
              const SizedBox(width: 4),
              Text(
                dream.status == ProcessingStatus.failed
                    ? tr(en, 'ждёт сети', 'awaiting network')
                    : tr(en, 'обрабатывается', 'processing'),
                style: TextStyle(fontSize: 10, color: color),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
