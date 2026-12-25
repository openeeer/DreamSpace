import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/design.dart';
import '../../core/internal_page.dart';
import '../../core/native_presentations.dart';
import '../../core/route_surface.dart';
import '../../data/processing.dart';
import '../../data/providers.dart';
import '../../models/character.dart';
import '../../models/dream.dart';
import '../elements/elements_screen.dart';

class DetailScreen extends ConsumerWidget {
  const DetailScreen({super.key, required this.id});
  final String id;
  @override
  Widget build(BuildContext context, WidgetRef ref) => DreamsBuilder(
    builder: (dreams, en) {
      final dream = dreams.where((d) => d.id == id).firstOrNull;
      if (dream == null) {
        return DreamInternalPage(
          title: tr(en, 'Сон не найден', 'Dream not found'),
          children: [EmptyDreams(en: en, notFound: true)],
        );
      }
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
      final matches =
          ref.watch(characterMatchesProvider(dream.id)).value ??
          const <CharacterMatch>[];
      final unresolvedMatches = matches
          .where((m) => m.resolved == null)
          .toList();
      final topInset = MediaQuery.paddingOf(context).top;
      final heroHeight =
          topInset +
          (MediaQuery.sizeOf(context).shortestSide < 400 ? 255 : 295);

      return DreamInternalPage(
        title: tr(en, 'Сон', 'Dream'),
        compact: true,
        extendHeroBehindHeader: true,
        hero: SizedBox(
          height: heroHeight,
          child: RepaintBoundary(
            child: ShaderMask(
              blendMode: BlendMode.dstIn,
              shaderCallback: (r) => const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.white,
                  Colors.white,
                  Color(0x88ffffff),
                  Colors.transparent,
                ],
                stops: [0.0, 0.56, 0.82, 1.0],
              ).createShader(r),
              child: Semantics(
                label: tr(en, 'Обложка сна', 'Dream artwork'),
                image: true,
                child: DreamArtwork(
                  dream.artwork,
                  radius: 0,
                  thumb: false,
                  loading: artworkLoading,
                ),
              ),
            ),
          ),
        ),
        actions: [
          DreamGlassAction(
            label: tr(en, 'Избранное', 'Favorite'),
            onPressed: () => ref
                .read(repositoryProvider)
                .save(dream.copyWith(favorite: !dream.favorite)),
            icon: dream.favorite
                ? CupertinoIcons.heart_fill
                : CupertinoIcons.heart,
          ),
          DreamGlassAction(
            label: tr(en, 'Редактировать', 'Edit'),
            onPressed: () => context.push('/record?id=$id'),
            icon: CupertinoIcons.pencil,
          ),
          DreamGlassAction(
            label: tr(en, 'Действия со сном', 'Dream actions'),
            icon: CupertinoIcons.ellipsis,
            onPressed: () => actions(context, ref, dream, en),
          ),
        ],
        children: [
          Text(
            formatDate(dream.date, en),
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: Rhythm.l),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 260),
                  child: Align(
                    key: ValueKey(displayTitle),
                    alignment: Alignment.centerLeft,
                    child: Text(
                      displayTitle,
                      style: display(
                        28,
                      ).copyWith(color: Theme.of(context).colorScheme.onSurface),
                    ),
                  ),
                ),
              ),
              if (isProcessing) ...[
                const SizedBox(width: 10),
                const CupertinoActivityIndicator(radius: 10),
              ],
            ],
          ),
          if (isProcessing) ...[
            const SizedBox(height: Rhythm.m),
            GestureDetector(
              onTap: () => context.push('/processing/${dream.id}'),
              child: DreamGlassSurface(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                child: Row(
                  children: [
                    const CupertinoActivityIndicator(radius: 8),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        proc?.statusSummary(en) ??
                            tr(en, 'Анализируем сон…', 'Analyzing dream…'),
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    Icon(
                      CupertinoIcons.chevron_forward,
                      size: 14,
                      color: InternalStyle.muted(context),
                    ),
                  ],
                ),
              ),
            ),
          ] else if (isFailed) ...[
            const SizedBox(height: Rhythm.m),
            DreamGlassSurface(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(
                        CupertinoIcons.exclamationmark_circle_fill,
                        size: 18,
                        color: Color(0xffff8a98),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          proc?.statusSummary(en) ??
                              tr(
                                en,
                                'Один из этапов обработки не завершился.',
                                'One of the processing steps did not finish.',
                              ),
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: Rhythm.m),
                  DreamButton(
                    label: tr(
                      en,
                      'Повторить неудавшийся этап',
                      'Retry failed step',
                    ),
                    icon: CupertinoIcons.arrow_clockwise,
                    onPressed: () {
                      ref.read(processingServiceProvider).retryFailed(dream);
                      context.push('/processing/${dream.id}');
                    },
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: Rhythm.l),
          Wrap(
            spacing: Rhythm.s,
            runSpacing: Rhythm.s,
            children: [
              if (dream.mood != null)
                DreamChip(
                  dream.mood!.label(en),
                  color: moodColor(
                    dream.mood,
                    light: Theme.of(context).brightness == Brightness.light,
                  ),
                ),
              DreamChip(dream.type.label(en)),
              if (dream.recurring)
                DreamChip(tr(en, 'Повторяется', 'Recurring')),
              if (dream.demo) DreamChip(tr(en, 'Пример', 'Sample')),
            ],
          ),
          const SizedBox(height: Rhythm.section),
          DreamGlassSurface(
            child: SelectableText(
              dream.description.trim().isEmpty && dream.pendingProcessing
                  ? tr(
                      en,
                      'Голосовая запись сохранена и ждёт расшифровки…',
                      'Voice recording saved and awaiting transcription…',
                    )
                  : dream.description,
              style: const TextStyle(fontSize: 17, height: 1.55),
            ),
          ),
          if (dream.interpretation != null &&
              dream.interpretation!.hasContent) ...[
            const SizedBox(height: Rhythm.section),
            _InterpretationSection(
              interpretation: dream.interpretation!,
              en: en,
            ),
          ],
          if (unresolvedMatches.isNotEmpty) ...[
            const SizedBox(height: Rhythm.section),
            SectionTitle(tr(en, 'Кто тебе снился?', 'Who appeared?')),
            for (final match in unresolvedMatches)
              Padding(
                padding: const EdgeInsets.only(bottom: Rhythm.m),
                child: _InlineMatchCard(
                  match: match,
                  en: en,
                  onResolve: (accepted) async {
                    final created = await ref
                        .read(repositoryProvider)
                        .resolveMatch(match, accepted);
                    if (created != null && context.mounted) {
                      context.push('/characters/${created.id}');
                    }
                  },
                ),
              ),
          ],
          for (final kind in ElementKind.values)
            if (dream.ofKind(kind).isNotEmpty) ...[
              const SizedBox(height: Rhythm.section),
              SectionTitle(switch (kind) {
                ElementKind.symbol => tr(en, 'Символы', 'Symbols'),
                ElementKind.character => tr(en, 'Персонажи', 'Characters'),
                ElementKind.place => tr(en, 'Места', 'Places'),
              }),
              Wrap(
                spacing: Rhythm.s,
                runSpacing: Rhythm.s,
                children: [
                  for (final e in dream.ofKind(kind))
                    DreamChip(
                      e.name,
                      onTap: () => Navigator.of(context).push(
                        dreamPageRoute(context, ElementDetailScreen(id: e.id)),
                      ),
                    ),
                ],
              ),
            ],
          const SizedBox(height: Rhythm.section),
          DreamGlassSurface(
            child: Column(
              children: [
                _level(tr(en, 'Осознанность', 'Lucidity'), dream.lucidity, en),
                const SizedBox(height: Rhythm.l),
                _level(tr(en, 'Яркость', 'Vividness'), dream.vividness, en),
                if (dream.theme != null)
                  Padding(
                    padding: const EdgeInsets.only(top: Rhythm.l),
                    child: Row(
                      children: [
                        Expanded(child: Text(tr(en, 'Тема', 'Theme'))),
                        Text(dream.theme!.label(en)),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: Rhythm.section),
          DreamButton(
            label: tr(en, 'Найти на карте', 'Show on Map'),
            icon: CupertinoIcons.sparkles,
            onPressed: () => context.go('/map?focus=$id'),
          ),
        ],
      );
    },
  );

  Future<void> actions(
    BuildContext context,
    WidgetRef ref,
    Dream dream,
    bool en,
  ) async {
    final action = await dreamActionSheet(
      context,
      title: dreamTitle(dream, en),
      actions: [
        ('share', tr(en, 'Поделиться', 'Share')),
        ('delete', tr(en, 'Удалить сон', 'Delete Dream')),
      ],
      cancelLabel: tr(en, 'Отмена', 'Cancel'),
      destructive: const {'delete'},
    );
    if (!context.mounted || action == null) return;
    if (action == 'share') {
      final box = context.findRenderObject() as RenderBox;
      final interp = dream.interpretation;
      final extra = (interp != null && interp.summary.isNotEmpty)
          ? '\n\n${tr(en, 'Толкование', 'Interpretation')}: ${interp.summary}'
          : '';
      await SharePlus.instance.share(
        ShareParams(
          text:
              '${dreamTitle(dream, en)}\n${formatDate(dream.date, en)}\n\n${dream.description}$extra',
          sharePositionOrigin: box.localToGlobal(Offset.zero) & box.size,
        ),
      );
    }
    if (context.mounted &&
        action == 'delete' &&
        await confirm(
          context,
          en,
          tr(en, 'Удалить этот сон?', 'Delete this dream?'),
          tr(
            en,
            'Запись и её связи будут удалены.',
            'This entry and its connections will be removed.',
          ),
        )) {
      await ref.read(repositoryProvider).delete(id);
      if (context.mounted) context.pop();
    }
  }

  Widget _level(String label, int? value, bool en) => Column(
    children: [
      Row(
        children: [
          Expanded(child: Text(label)),
          Text(value == null ? tr(en, 'Не указано', 'Not set') : '$value%'),
        ],
      ),
      const SizedBox(height: 10),
      DreamProgressBar(value: (value ?? 0) / 100, height: 5),
    ],
  );
}

class _InterpretationSection extends StatelessWidget {
  const _InterpretationSection({
    required this.interpretation,
    required this.en,
  });
  final DreamInterpretation interpretation;
  final bool en;

  @override
  Widget build(BuildContext context) {
    final muted = InternalStyle.muted(context);
    final accent = InternalStyle.accent(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionTitle(tr(en, 'Толкование сна', 'Dream interpretation')),
        DreamGlassSurface(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (interpretation.summary.isNotEmpty) ...[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Icon(
                        CupertinoIcons.sparkles,
                        size: 18,
                        color: accent,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        interpretation.summary,
                        style: const TextStyle(
                          fontSize: 16,
                          height: 1.45,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: Rhythm.l),
              ],
              if (interpretation.meaning.isNotEmpty) ...[
                SelectableText(
                  interpretation.meaning,
                  style: TextStyle(
                    fontSize: 15.5,
                    height: 1.55,
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                ),
              ],
              if (interpretation.symbolMeanings.isNotEmpty) ...[
                const SizedBox(height: Rhythm.l),
                Text(
                  tr(en, 'Ключевые образы', 'Key symbols'),
                  style: display(17),
                ),
                const SizedBox(height: Rhythm.m),
                for (final sm in interpretation.symbolMeanings)
                  Padding(
                    padding: const EdgeInsets.only(bottom: Rhythm.m),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          sm.symbol,
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600,
                            color: accent,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          sm.meaning,
                          style: TextStyle(
                            fontSize: 14.5,
                            height: 1.45,
                            color: muted,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
              if (interpretation.characterRoles.isNotEmpty) ...[
                const SizedBox(height: Rhythm.s),
                Text(
                  tr(en, 'Роли персонажей', 'Character roles'),
                  style: display(17),
                ),
                const SizedBox(height: Rhythm.m),
                for (final cr in interpretation.characterRoles)
                  Padding(
                    padding: const EdgeInsets.only(bottom: Rhythm.m),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          cr.roleInDream.isEmpty
                              ? cr.name
                              : '${cr.name} · ${cr.roleInDream}',
                          style: const TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (cr.meaning.isNotEmpty) ...[
                          const SizedBox(height: 3),
                          Text(
                            cr.meaning,
                            style: TextStyle(
                              fontSize: 14,
                              height: 1.45,
                              color: muted,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
              ],
              if ((interpretation.emotionalContext ?? '').isNotEmpty) ...[
                const SizedBox(height: Rhythm.s),
                Text(
                  tr(en, 'Эмоциональный фон', 'Emotional tone'),
                  style: display(16),
                ),
                const SizedBox(height: Rhythm.xs),
                Text(
                  interpretation.emotionalContext!,
                  style: TextStyle(fontSize: 14.5, height: 1.45, color: muted),
                ),
              ],
              if ((interpretation.reflectionQuestion ?? '').isNotEmpty) ...[
                const SizedBox(height: Rhythm.l),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    color: accent.withValues(alpha: .10),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(CupertinoIcons.moon_stars, size: 17, color: accent),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          interpretation.reflectionQuestion!,
                          style: const TextStyle(
                            fontSize: 14.5,
                            height: 1.45,
                            fontStyle: FontStyle.italic,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _InlineMatchCard extends StatelessWidget {
  const _InlineMatchCard({
    required this.match,
    required this.en,
    required this.onResolve,
  });
  final CharacterMatch match;
  final bool en;
  final ValueChanged<bool> onResolve;

  @override
  Widget build(BuildContext context) => DreamGlassSurface(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          tr(
            en,
            'Снова ${match.candidateName}?',
            '${match.candidateName} again?',
          ),
          style: display(17),
        ),
        const SizedBox(height: 4),
        Text(
          match.reason?.isNotEmpty == true
              ? match.reason!
              : tr(
                  en,
                  'Ассистент узнал этого персонажа',
                  'The assistant recognized this character',
                ),
          style: TextStyle(fontSize: 13, color: InternalStyle.muted(context)),
        ),
        const SizedBox(height: Rhythm.m),
        Row(
          children: [
            Expanded(
              child: DreamGlassAction(
                label: tr(en, 'Новый персонаж', 'New character'),
                onPressed: () => onResolve(false),
              ),
            ),
            const SizedBox(width: Rhythm.m),
            Expanded(
              child: DreamGlassAction(
                label: tr(en, 'Да, это он', 'Yes, it is them'),
                prominent: true,
                onPressed: () => onResolve(true),
              ),
            ),
          ],
        ),
      ],
    ),
  );
}
