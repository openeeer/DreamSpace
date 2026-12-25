import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/cupertino.dart';
import '../../core/native_presentations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/design.dart';
import '../../core/native_glass.dart';
import '../../data/processing.dart';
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
    this.prominent = false,
  });
  final String label;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool glass;
  final bool prominent;
  @override
  Widget build(BuildContext context) {
    if (usesNativeGlass && nativeSymbol(icon) != null) {
      return NativeGlassButton(
        label: label,
        icon: icon,
        prominent: prominent,
        onPressed: onPressed,
        glass: glass,
      );
    }
    final light = Theme.of(context).brightness == Brightness.light;
    final button = CupertinoButton(
      padding: EdgeInsets.zero,
      minimumSize: const Size(44, 44),
      onPressed: onPressed,
      child: Icon(
        icon,
        size: 19,
        semanticLabel: label,
        color: prominent ? Colors.white : Theme.of(context).colorScheme.onSurface,
      ),
    );
    return Tooltip(
      message: label,
      child: !glass
          ? button
          : Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: prominent
                    ? const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [Palette.accentDeep, Palette.accentDeepEnd],
                      )
                    : LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: light
                            ? const [Color(0xebffffff), Color(0xdcece7fa)]
                            : const [Color(0xcc2c3156), Color(0xc41b203d)],
                      ),
                border: Border.all(
                  color: prominent
                      ? Colors.white.withValues(alpha: .32)
                      : light
                      ? const Color(0xff5c3ec4).withValues(alpha: .16)
                      : Colors.white.withValues(alpha: .18),
                  width: .7,
                ),
              ),
              child: button,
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
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            color: selected
                ? (light ? const Color(0xff5c3ec4).withValues(alpha: .16) : Palette.accentDeep.withValues(alpha: .42))
                : light
                ? Colors.white.withValues(alpha: .82)
                : Colors.white.withValues(alpha: .07),
            border: Border.all(
              color: selected
                  ? (light ? const Color(0xff5c3ec4) : Palette.lavender.withValues(alpha: .85))
                  : light
                  ? const Color(0xff5c3ec4).withValues(alpha: .18)
                  : Colors.white.withValues(alpha: .15),
              width: selected ? 1.0 : .7,
            ),
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: uiFont,
              fontSize: 13,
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
    final reduced =
        MediaQuery.disableAnimationsOf(context) ||
        ref.watch(settingsProvider)['animations'] == 'reduced';
    final scale = MediaQuery.textScalerOf(context).scale(13) / 13;
    return LayoutBuilder(
      builder: (context, c) => Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Dismissible(
          key: ValueKey('swipe-${dream.id}'),
          confirmDismiss: (direction) async {
            if (direction == DismissDirection.startToEnd) {
              await favorite();
              return false;
            }
            final ok = await confirm(
              context,
              en,
              tr(en, 'Удалить этот сон?', 'Delete this dream?'),
              tr(
                en,
                'Запись и её связи будут удалены.',
                'This entry and its connections will be removed.',
              ),
            );
            if (ok && mounted) {
              await ref.read(repositoryProvider).delete(dream.id);
            }
            return false;
          },
          background: Container(
            alignment: Alignment.centerLeft,
            padding: const EdgeInsets.symmetric(horizontal: 24),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(DreamRadius.card),
              color: Palette.accentDeep.withValues(alpha: .28),
            ),
            child: Icon(
              dream.favorite
                  ? CupertinoIcons.heart_slash
                  : CupertinoIcons.heart_fill,
              color: Palette.lavender,
            ),
          ),
          secondaryBackground: Container(
            alignment: Alignment.centerRight,
            padding: const EdgeInsets.symmetric(horizontal: 24),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(DreamRadius.card),
              color: Palette.destructiveDark.withValues(alpha: .26),
            ),
            child: const Icon(
              CupertinoIcons.trash_fill,
              color: Palette.destructiveDark,
            ),
          ),
          child: AnimatedScale(
            scale: pressed && !reduced ? .985 : 1,
            duration: const Duration(milliseconds: 110),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (_) => setState(() => pressed = true),
              onTapUp: (_) => setState(() => pressed = false),
              onTapCancel: () => setState(() => pressed = false),
              onTap: () => context.push(
                openProcessing
                    ? '/processing/${dream.id}'
                    : '/dream/${dream.id}',
              ),
              onLongPress: menu,
              child: Semantics(
                button: true,
                label: displayTitle,
                child: Container(
                  height:
                      math.max(178.0, c.maxWidth / 2.15) * math.max(1, scale),
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(DreamRadius.card),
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
                      DreamArtwork(
                        dream.artwork,
                        radius: DreamRadius.card,
                        loading: artworkLoading,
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
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  Flexible(
                                    child: AnimatedSwitcher(
                                      duration: const Duration(
                                        milliseconds: 260,
                                      ),
                                      child: Text(
                                        displayTitle,
                                        key: ValueKey(displayTitle),
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: display(20).copyWith(
                                          color: Palette.text,
                                          height: 1.15,
                                        ),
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
                                widthFactor: .62,
                                alignment: Alignment.topLeft,
                                child: LayoutBuilder(
                                  builder: (context, area) => Text(
                                    dream.description,
                                    maxLines:
                                        (area.maxHeight /
                                                MediaQuery.textScalerOf(
                                                  context,
                                                ).scale(19))
                                            .floor()
                                            .clamp(1, 5),
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 14,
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
                                      if (dream.mood != null)
                                        JournalTag(
                                          dream.mood!.label(en),
                                          color: moodColor(dream.mood),
                                        ),
                                      if (!isProcessing || dream.mood != null)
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
                          borderRadius: BorderRadius.circular(DreamRadius.card),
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
    child: Text(label, style: TextStyle(fontSize: 11.5, color: color)),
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
                size: 11,
                color: color,
              ),
              const SizedBox(width: 4),
              Text(
                dream.status == ProcessingStatus.failed
                    ? tr(en, 'ждёт сети', 'awaiting network')
                    : tr(en, 'обрабатывается', 'processing'),
                style: TextStyle(fontSize: 11.5, color: color),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
