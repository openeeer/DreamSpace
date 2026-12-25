import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/design.dart';
import '../../core/internal_page.dart';
import '../../data/processing.dart';
import '../../data/providers.dart';
import '../../models/character.dart';
import '../../models/dream.dart';

/// Real-time view of one dream moving through the parallel AI pipeline.
/// Reads from the shared `dreamProcessingStateProvider` so leaving and
/// returning never interrupts, restarts, or duplicates work.
class ProcessingScreen extends ConsumerStatefulWidget {
  const ProcessingScreen({super.key, required this.dreamId});
  final String dreamId;

  @override
  ConsumerState<ProcessingScreen> createState() => _ProcessingScreenState();
}

class _ProcessingScreenState extends ConsumerState<ProcessingScreen> {
  int? userLucidity;
  bool navigated = false;
  bool retrying = false;

  @override
  void initState() {
    super.initState();
    Future<void>.microtask(_ensureTracking);
  }

  Future<void> _ensureTracking() async {
    if (!mounted) return;
    final repo = ref.read(repositoryProvider);
    final dream = await repo.byId(widget.dreamId);
    if (!mounted || dream == null) return;

    final service = ref.read(processingServiceProvider);
    final existing = ref.read(dreamProcessingStateProvider(dream.id));
    if (existing != null && existing.isActive) return;

    if (dream.pendingProcessing) {
      if (dream.pendingJobId != null && dream.pendingJobId!.isNotEmpty) {
        unawaited(
          service.attachJob(
            dream.id,
            dream.pendingJobId!,
            isVoice: dream.source == DreamSource.dictated,
          ),
        );
      } else {
        unawaited(service.process(dream));
      }
    } else if (dream.status == ProcessingStatus.failed && existing == null) {
      unawaited(service.restoreActiveJobs());
    }
  }

  void _maybeAutoAdvance(Dream dream) {
    if (navigated || dream.pendingProcessing) return;
    navigated = true;
    Future<void>.delayed(const Duration(milliseconds: 1100), () {
      if (mounted && context.mounted) {
        context.go('/dream/${dream.id}');
      }
    });
  }

  Future<void> _setLucidity(int value) async {
    final dream = ref
        .read(dreamsProvider)
        .value
        ?.where((d) => d.id == widget.dreamId)
        .firstOrNull;
    if (dream == null) return;
    if (ref.read(settingsProvider)['haptics'] != 'false') {
      HapticFeedback.selectionClick();
    }
    setState(() => userLucidity = value);
    final edited = {...dream.userEditedFields, 'lucidity'}.toList();
    await ref
        .read(repositoryProvider)
        .save(
          dream.copyWith(
            lucidity: value,
            aiSuggested: false,
            userEditedFields: edited,
          ),
        );
  }

  Future<void> _retryFailedStep(Dream dream) async {
    if (retrying) return;
    setState(() => retrying = true);
    if (ref.read(settingsProvider)['haptics'] != 'false') {
      HapticFeedback.mediumImpact();
    }
    try {
      await ref.read(processingServiceProvider).retryFailed(dream);
    } finally {
      if (mounted) setState(() => retrying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final en = ref.watch(englishProvider);
    final dreams = ref.watch(dreamsProvider).value ?? const <Dream>[];
    final dream = dreams.where((d) => d.id == widget.dreamId).firstOrNull;
    if (dream == null) {
      return DreamInternalPage(
        title: tr(en, 'Сон не найден', 'Dream not found'),
        children: [EmptyDreams(en: en, notFound: true)],
      );
    }

    final proc = ref.watch(dreamProcessingStateProvider(dream.id));
    final isVoice = proc?.isVoice ?? (dream.source == DreamSource.dictated);
    final isFailed =
        (proc?.isFailed ?? false) || dream.status == ProcessingStatus.failed;
    final isOffline = proc?.offline ?? false;
    final finished =
        !dream.pendingProcessing &&
        !isFailed &&
        (proc == null || proc.isDone);
    final artworkLoading = isDreamArtworkLoading(dream, proc);

    final matches = ref.watch(characterMatchesProvider(dream.id)).value ?? [];
    final unresolved = matches.where((m) => m.resolved == null).length;

    if (finished && unresolved == 0 && !isOffline) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _maybeAutoAdvance(dream);
      });
    }

    final visibleSteps = _resolveSteps(
      proc: proc,
      isVoice: isVoice,
      finished: finished,
      failed: isFailed,
    );

    return DreamInternalPage(
      title: finished
          ? tr(en, 'Сон готов', 'Dream is ready')
          : isFailed
          ? tr(en, 'Ошибка обработки', 'Processing issue')
          : tr(en, 'Обработка сна', 'Processing dream'),
      compact: true,
      modal: true,
      children: [
        _PreviewCard(
          dream: dream,
          proc: proc,
          artworkLoading: artworkLoading,
          finished: finished,
          en: en,
        ),
        const SizedBox(height: Rhythm.section),
        _StepsCard(
          steps: visibleSteps,
          offline: isOffline,
          en: en,
        ),
        if (isFailed) ...[
          const SizedBox(height: Rhythm.m),
          DreamButton(
            label: tr(
              en,
              'Повторить неудавшийся этап',
              'Retry failed step',
            ),
            icon: CupertinoIcons.arrow_clockwise,
            busy: retrying,
            onPressed: retrying ? null : () => _retryFailedStep(dream),
          ),
        ],
        const SizedBox(height: Rhythm.section),
        if (!finished && !isFailed) ...[
          _LucidityNow(
            value: userLucidity ?? dream.lucidity,
            onChanged: _setLucidity,
            en: en,
          ),
          const SizedBox(height: Rhythm.section),
        ],
        DreamGlassSurface(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr(en, 'Что уже готово', 'Ready so far'),
                style: display(20),
              ),
              const SizedBox(height: Rhythm.m),
              _FieldRow(
                label: tr(en, 'Название', 'Title'),
                value: hasGeneratedTitle(dream) ? dream.title : null,
              ),
              _FieldRow(
                label: tr(en, 'Настроение', 'Mood'),
                value: dream.mood?.label(en),
              ),
              _FieldRow(
                label: tr(en, 'Тема', 'Theme'),
                value: dream.theme?.label(en),
              ),
              _FieldRow(
                label: tr(en, 'Осознанность', 'Lucidity'),
                value: (userLucidity ?? dream.lucidity)?.toString(),
                userSet: userLucidity != null,
              ),
              _FieldRow(
                label: tr(en, 'Яркость', 'Vividness'),
                value: dream.vividness?.toString(),
              ),
            ],
          ),
        ),
        if (matches.where((m) => m.resolved == null).isNotEmpty) ...[
          const SizedBox(height: Rhythm.section),
          Text(tr(en, 'Кто тебе снился?', 'Who appeared?'), style: display(20)),
          const SizedBox(height: Rhythm.m),
          for (final match in matches.where((m) => m.resolved == null))
            _MatchCard(
              match: match,
              onResolve: (accepted) async {
                if (ref.read(settingsProvider)['haptics'] != 'false') {
                  HapticFeedback.selectionClick();
                }
                final created = await ref
                    .read(repositoryProvider)
                    .resolveMatch(match, accepted);
                if (!context.mounted) return;
                if (created != null) {
                  context.push('/characters/${created.id}');
                }
              },
            ),
        ],
        const SizedBox(height: Rhythm.section),
        DreamButton(
          label: finished
              ? tr(en, 'Открыть сон', 'Open dream')
              : tr(
                  en,
                  'Пока идёт обработка — к дневнику',
                  'To journal while it works',
                ),
          onPressed: finished
              ? () => context.go('/dream/${dream.id}')
              : () => context.go('/journal'),
        ),
      ],
    );
  }

  List<ProcessingStepState> _resolveSteps({
    required DreamProcessingState? proc,
    required bool isVoice,
    required bool finished,
    required bool failed,
  }) {
    if (proc != null) return proc.visibleSteps;
    final ids = [
      if (isVoice) ProcessingStepId.transcribe,
      ProcessingStepId.analyze,
      ProcessingStepId.interpretation,
      ProcessingStepId.artwork,
      ProcessingStepId.save,
    ];
    return [
      for (final id in ids)
        ProcessingStepState(
          id: id,
          status: finished
              ? StepStatus.done
              : failed
              ? StepStatus.failed
              : StepStatus.pending,
        ),
    ];
  }
}

class _PreviewCard extends StatelessWidget {
  const _PreviewCard({
    required this.dream,
    required this.proc,
    required this.artworkLoading,
    required this.finished,
    required this.en,
  });

  final Dream dream;
  final DreamProcessingState? proc;
  final bool artworkLoading, finished, en;

  @override
  Widget build(BuildContext context) {
    final titleReady = hasGeneratedTitle(dream);
    final muted = InternalStyle.muted(context);

    return DreamGlassSurface(
      padding: const EdgeInsets.all(14),
      child: Row(
        children: [
          SizedBox(
            width: 84,
            height: 64,
            child: DreamArtwork(
              dream.artwork,
              radius: 16,
              loading: artworkLoading,
            ),
          ),
          const SizedBox(width: Rhythm.m),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 260),
                  child: Row(
                    key: ValueKey('${titleReady ? dream.title : 'proc'}-$finished'),
                    children: [
                      Flexible(
                        child: Text(
                          titleReady
                              ? dream.title
                              : tr(en, 'Обрабатывается…', 'Processing…'),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: display(17),
                        ),
                      ),
                      if (!finished && !(proc?.isFailed ?? false)) ...[
                        const SizedBox(width: 8),
                        const CupertinoActivityIndicator(radius: 7.5),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  finished
                      ? tr(en, 'Все этапы завершены', 'All steps complete')
                      : proc?.statusSummary(en) ??
                          tr(en, 'Подготавливаем разбор…', 'Preparing analysis…'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, height: 1.3, color: muted),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _StepsCard extends StatelessWidget {
  const _StepsCard({
    required this.steps,
    required this.offline,
    required this.en,
  });

  final List<ProcessingStepState> steps;
  final bool offline, en;

  @override
  Widget build(BuildContext context) {
    final muted = InternalStyle.muted(context);
    final onSurface = Theme.of(context).colorScheme.onSurface;
    final light = Theme.of(context).brightness == Brightness.light;
    final runningCount =
        steps.where((s) => s.status == StepStatus.running).length;

    return DreamGlassSurface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (runningCount > 1 && !offline)
            Padding(
              padding: const EdgeInsets.only(bottom: Rhythm.m),
              child: Row(
                children: [
                  Icon(
                    CupertinoIcons.bolt_fill,
                    size: 14,
                    color: InternalStyle.accent(context),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    tr(
                      en,
                      'Текст и обложка обрабатываются параллельно',
                      'Analysis and artwork running in parallel',
                    ),
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      color: InternalStyle.accent(context),
                    ),
                  ),
                ],
              ),
            ),
          for (var i = 0; i < steps.length; i++) ...[
            _StepRow(
              step: steps[i],
              offline: offline,
              en: en,
              onSurface: onSurface,
              muted: muted,
              light: light,
            ),
            if (i != steps.length - 1) const SizedBox(height: 14),
          ],
          if (offline)
            Padding(
              padding: const EdgeInsets.only(top: Rhythm.m),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    CupertinoIcons.wifi_exclamationmark,
                    size: 16,
                    color: Palette.gold,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      tr(
                        en,
                        'Сон сохранён. Обработка продолжится автоматически, как только появится сеть.',
                        'Dream saved. Processing resumes automatically once you are back online.',
                      ),
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.4,
                        color: muted,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _StepRow extends StatelessWidget {
  const _StepRow({
    required this.step,
    required this.offline,
    required this.en,
    required this.onSurface,
    required this.muted,
    required this.light,
  });

  final ProcessingStepState step;
  final bool offline, en, light;
  final Color onSurface, muted;

  @override
  Widget build(BuildContext context) {
    final active = step.status == StepStatus.running && !offline;
    final done = step.status == StepStatus.done;
    final failed = step.status == StepStatus.failed;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 24,
          height: 24,
          child: Center(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 280),
              transitionBuilder: (child, anim) => ScaleTransition(
                scale: CurvedAnimation(parent: anim, curve: Curves.easeOutBack),
                child: FadeTransition(opacity: anim, child: child),
              ),
              child: done
                  ? Icon(
                      CupertinoIcons.checkmark_circle_fill,
                      key: const ValueKey('done'),
                      size: 22,
                      color: Palette.mint,
                      semanticLabel: tr(en, 'Готово', 'Done'),
                    )
                  : failed
                  ? Icon(
                      CupertinoIcons.exclamationmark_circle_fill,
                      key: const ValueKey('failed'),
                      size: 22,
                      color: light
                          ? const Color(0xffd9364e)
                          : const Color(0xffff7a8b),
                      semanticLabel: tr(en, 'Ошибка', 'Failed'),
                    )
                  : active
                  ? const CupertinoActivityIndicator(
                      key: ValueKey('running'),
                      radius: 9.5,
                    )
                  : Icon(
                      CupertinoIcons.circle,
                      key: const ValueKey('pending'),
                      size: 19,
                      color: muted.withValues(alpha: .42),
                      semanticLabel: tr(en, 'Ожидает', 'Pending'),
                    ),
            ),
          ),
        ),
        const SizedBox(width: Rhythm.m),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 1.5),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  step.id.label(en),
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                    color: (done || active || failed) ? onSurface : muted,
                  ),
                ),
                if (failed && (step.error ?? '').isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    step.error!,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.35,
                      color: light
                          ? const Color(0xffc92a42)
                          : const Color(0xffff9aa6),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _LucidityNow extends StatelessWidget {
  const _LucidityNow({
    required this.value,
    required this.onChanged,
    required this.en,
  });
  final int? value;
  final ValueChanged<int> onChanged;
  final bool en;
  @override
  Widget build(BuildContext context) => DreamGlassSurface(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(tr(en, 'Осознанность', 'Lucidity'), style: display(20)),
        const SizedBox(height: Rhythm.s),
        Text(
          tr(
            en,
            'Твой выбор главнее — установи, пока идёт обработка',
            'Your pick wins — set it while processing runs',
          ),
          style: TextStyle(fontSize: 13, color: InternalStyle.muted(context)),
        ),
        const SizedBox(height: Rhythm.m),
        Row(
          children: [
            for (var i = 0; i <= 4; i++)
              Expanded(
                child: CupertinoButton(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  onPressed: () => onChanged(i * 25),
                  child: _LucidityTick(
                    active: (value ?? -1) >= i * 25,
                    label: '${i * 25}',
                  ),
                ),
              ),
          ],
        ),
      ],
    ),
  );
}

class _LucidityTick extends StatelessWidget {
  const _LucidityTick({required this.active, required this.label});
  final bool active;
  final String label;
  @override
  Widget build(BuildContext context) => Column(
    children: [
      Container(
        height: 6,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(3),
          color: active ? Palette.lavender : Palette.raised,
        ),
      ),
      const SizedBox(height: 6),
      Text(label, style: const TextStyle(fontSize: 11)),
    ],
  );
}

class _FieldRow extends StatelessWidget {
  const _FieldRow({
    required this.label,
    required this.value,
    this.userSet = false,
  });
  final String label;
  final String? value;
  final bool userSet;
  @override
  Widget build(BuildContext context) {
    final en = Localizations.localeOf(context).languageCode == 'en';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Rhythm.xs),
      child: Row(
        children: [
          Expanded(child: Text(label, style: const TextStyle(fontSize: 15))),
          if (value == null)
            Container(
              width: 72,
              height: 14,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(7),
                color: Theme.of(context).brightness == Brightness.light
                    ? Colors.black.withValues(alpha: .08)
                    : Colors.white.withValues(alpha: .10),
              ),
            )
          else ...[
            Flexible(
              child: Text(
                value!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: display(15.5),
              ),
            ),
            const SizedBox(width: Rhythm.s),
            Icon(
              userSet ? CupertinoIcons.person_fill : CupertinoIcons.sparkles,
              size: 13,
              color: userSet ? Palette.gold : Palette.lavender,
              semanticLabel: userSet
                  ? tr(en, 'Выбрано тобой', 'Set by you')
                  : tr(en, 'Предложено ассистентом', 'Suggested by assistant'),
            ),
          ],
        ],
      ),
    );
  }
}

class _MatchCard extends StatelessWidget {
  const _MatchCard({required this.match, required this.onResolve});
  final CharacterMatch match;
  final ValueChanged<bool> onResolve;
  @override
  Widget build(BuildContext context) {
    final en = Localizations.localeOf(context).languageCode == 'en';
    return Padding(
      padding: const EdgeInsets.only(bottom: Rhythm.m),
      child: DreamGlassSurface(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const DreamIconBubble(CupertinoIcons.person_crop_circle),
                const SizedBox(width: Rhythm.m),
                Expanded(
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
                      Text(
                        match.reason?.isNotEmpty == true
                            ? match.reason!
                            : match.roleInDream?.isNotEmpty == true
                            ? match.roleInDream!
                            : tr(
                                en,
                                'Ассистент узнал этого персонажа',
                                'The assistant recognized this character',
                              ),
                        style: TextStyle(
                          fontSize: 12,
                          color: InternalStyle.muted(context),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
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
      ),
    );
  }
}
