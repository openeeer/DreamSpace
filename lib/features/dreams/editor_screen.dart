import 'dart:async';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:uuid/uuid.dart';
import '../../core/design.dart';
import '../../core/internal_page.dart';
import '../../core/native_glass.dart';
import '../../data/processing.dart';
import '../../data/providers.dart';
import '../../models/dream.dart';

class EditorScreen extends ConsumerStatefulWidget {
  const EditorScreen({super.key, this.id, this.date});
  final String? id, date;
  @override
  ConsumerState<EditorScreen> createState() => _EditorScreenState();
}

class _EditorScreenState extends ConsumerState<EditorScreen>
    with WidgetsBindingObserver {
  final title = TextEditingController(), body = TextEditingController();
  final entityControllers = {
    for (final k in ElementKind.values) k: TextEditingController(),
  };
  Dream? original;
  late String id;
  DateTime date = DateTime.now();
  Mood? mood;
  DreamType type = DreamType.normal;
  DreamTheme? theme;
  bool recurring = false,
      busy = false,
      loading = true,
      details = false,
      saved = false,
      restored = false;
  bool closing = false;
  bool favorite = false;
  int? lucidity, vividness;
  String artwork = artworkIds.first;
  List<DreamElement> elements = [], suggestions = [];
  List<BedtimeTag> bedtimeTags = [];
  String? error;
  Timer? debounce;
  Future<void> pending = Future.value();
  @override
  void initState() {
    super.initState();
    id = const Uuid().v4();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  Future<void> _load() async {
    try {
      final repo = ref.read(repositoryProvider);
      final all = await repo.all();
      final draft = await repo.draft();
      if (widget.id != null) {
        original = all.where((d) => d.id == widget.id).firstOrNull;
      }
      final value = widget.id == null
          ? draft
          : (draft?.id == widget.id ? draft : original);
      suggestions = await repo.elements();
      if (!mounted) return;
      if (value != null) {
        id = value.id;
        title.text = value.title;
        body.text = value.description;
        date = value.date;
        mood = value.mood;
        type = value.type;
        theme = value.theme;
        recurring = value.recurring;
        favorite = value.favorite;
        lucidity = value.lucidity;
        vividness = value.vividness;
        artwork = value.artwork;
        elements = [...value.elements];
        bedtimeTags = [...value.bedtimeTags];
        restored = value == draft;
      } else if (widget.date != null) {
        date = DateTime.parse(widget.date!);
      }
      title.addListener(_changed);
      body.addListener(_changed);
      setState(() => loading = false);
    } catch (e) {
      if (mounted) {
        setState(() {
          loading = false;
          error = 'load';
        });
      }
    }
  }

  Dream _value({bool finalSave = false, ProcessingStatus? overrideStatus}) {
    final en = ref.read(englishProvider), now = DateTime.now().toUtc();
    final edited = <String>{
      ...?original?.userEditedFields,
      if (title.text.trim().isNotEmpty &&
          title.text.trim() != 'Без названия' &&
          title.text.trim() != 'Untitled dream')
        'title',
      if (mood != null) 'mood',
      if (type != DreamType.normal) 'type',
      if (theme != null) 'theme',
      if (lucidity != null) 'lucidity',
      if (vividness != null) 'vividness',
      if (recurring) 'recurring',
      if (artwork != (original?.artwork ?? artworkIds.first)) 'artwork',
    };
    return Dream(
      id: id,
      title: title.text.trim().isEmpty && finalSave
          ? tr(en, 'Без названия', 'Untitled dream')
          : title.text.trim(),
      description: body.text.trim(),
      date: date,
      createdAt: original?.createdAt ?? now,
      updatedAt: now,
      mood: mood,
      type: type,
      theme: theme,
      recurring: recurring,
      lucidity: lucidity,
      vividness: vividness,
      elements: [...elements],
      artwork: artwork,
      favorite: favorite,
      demo: original?.demo ?? false,
      source: original?.source ?? DreamSource.typed,
      status: overrideStatus ?? original?.status,
      bedtimeTags: [...bedtimeTags],
      aiSuggested: original?.aiSuggested ?? false,
      userEditedFields: edited.toList(),
      interpretation: original?.interpretation,
      localAudioPath: original?.localAudioPath,
      pendingJobId: original?.pendingJobId,
    );
  }

  void _changed() {
    if (loading || saved || closing) return;
    setState(() {});
    debounce?.cancel();
    debounce = Timer(const Duration(milliseconds: 450), _persistDraft);
  }

  Future<void> _persistDraft() {
    if (saved ||
        loading ||
        (body.text.trim().isEmpty && title.text.trim().isEmpty)) {
      return pending;
    }
    final value = _value(), repo = ref.read(repositoryProvider);
    pending = pending.then((_) => repo.saveDraft(value)).catchError((Object e) {
      if (mounted) setState(() => error = 'draft');
    });
    return pending;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _persistDraft();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    debounce?.cancel();
    title.dispose();
    body.dispose();
    for (final c in entityControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  void change(VoidCallback callback) {
    setState(callback);
    _changed();
  }

  Future<void> _save() async {
    if (body.text.trim().isEmpty) {
      setState(() => error = 'empty');
      return;
    }
    FocusScope.of(context).unfocus();
    debounce?.cancel();
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await pending;
      final processing = ref.read(processingServiceProvider);
      final shouldAutoProcess =
          processing.canReachServer &&
          (original == null ||
              (original!.interpretation == null &&
                  !original!.pendingProcessing));
      final savedDream = _value(
        finalSave: true,
        overrideStatus: shouldAutoProcess ? ProcessingStatus.queued : null,
      );
      await ref.read(repositoryProvider).save(savedDream);
      if (mounted) setState(() => saved = true);
      await ref.read(repositoryProvider).clearDraft();
      if (!mounted) return;
      if (ref.read(settingsProvider)['haptics'] != 'false') {
        HapticFeedback.lightImpact();
      }
      final en = ref.read(englishProvider);
      final completion = Completer<void>();
      final overlay = OverlayEntry(
        builder: (context) => _SavedMoment(
          en: en,
          artwork: artwork,
          reduced:
              ref.read(settingsProvider)['animations'] == 'reduced' ||
              MediaQuery.disableAnimationsOf(context),
          onComplete: () {
            if (!completion.isCompleted) completion.complete();
          },
        ),
      );
      Overlay.of(context, rootOverlay: true).insert(overlay);
      await completion.future;
      overlay.remove();
      overlay.dispose();
      if (mounted) {
        if (shouldAutoProcess) {
          processing.process(savedDream);
          context.go('/processing/${savedDream.id}');
        } else if (context.canPop()) {
          context.pop();
        } else {
          context.go('/home');
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          error = 'save';
        });
      }
    }
  }

  Future<void> close() async {
    if (busy || closing) return;
    closing = true;
    FocusScope.of(context).unfocus();
    debounce?.cancel();
    await _persistDraft();
    if (mounted) {
      setState(() => saved = true);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          if (context.canPop()) {
            context.pop();
          } else {
            context.go('/home');
          }
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final en = ref.watch(englishProvider);
    if (loading) {
      return DreamInternalPage(
        title: tr(en, 'Новый сон', 'New Dream'),
        onBack: close,
        children: const [Center(child: CupertinoActivityIndicator())],
      );
    }
    return PopScope(
      canPop: !busy,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop && !saved) {
          debounce?.cancel();
          _persistDraft();
        }
      },
      child: DreamInternalPage(
        title: widget.id == null
            ? tr(en, 'Новый сон', 'New Dream')
            : tr(en, 'Редактирование', 'Edit Dream'),
        compact: true,
        modal: true,
        titleSize: 17,
        onBack: close,
        backLabel: tr(en, 'Закрыть, сохранив черновик', 'Close and keep draft'),
        actions: [
          DreamGlassAction(
            label: tr(en, 'Готово', 'Done'),
            prominent: true,
            onPressed: busy || body.text.trim().isEmpty ? null : _save,
          ),
        ],
        children: [
          if (restored)
            Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      tr(en, 'Черновик восстановлен', 'Draft restored'),
                      style: TextStyle(
                        color: Theme.of(context).brightness == Brightness.light
                            ? const Color(0xff127362)
                            : Palette.mint,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  Tooltip(
                    message: tr(en, 'Удалить черновик', 'Discard draft'),
                    child: CupertinoButton(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      minimumSize: const Size(44, 44),
                      onPressed: busy
                          ? null
                          : () async {
                              if (!await confirm(
                                context,
                                en,
                                tr(en, 'Удалить черновик?', 'Discard draft?'),
                                tr(
                                  en,
                                  'Несохранённый текст будет удалён.',
                                  'Unsaved text will be removed.',
                                ),
                              )) {
                                return;
                              }
                              debounce?.cancel();
                              await pending;
                              await ref.read(repositoryProvider).clearDraft();
                              if (!mounted) return;
                              setState(() => saved = true);
                              WidgetsBinding.instance.addPostFrameCallback((_) {
                                if (!mounted) return;
                                if (context.canPop()) {
                                  context.pop();
                                } else {
                                  context.go('/home');
                                }
                              });
                            },
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            CupertinoIcons.trash,
                            size: 16,
                            color: InternalStyle.destructive(context),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            tr(en, 'Очистить', 'Discard'),
                            style: TextStyle(
                              fontSize: 13.5,
                              color: InternalStyle.destructive(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          Text(
            tr(en, 'Что тебе приснилось?', 'What did you dream about?'),
            style: display(25).copyWith(
              color: Theme.of(context).colorScheme.onSurface,
            ),
          ),
          const SizedBox(height: Rhythm.m),
          Text(
            tr(
              en,
              'Начни с любого образа. Остальное вспомнится.',
              'Start with a single image. The rest will follow.',
            ),
            style: TextStyle(color: InternalStyle.muted(context), height: 1.5),
          ),
          const SizedBox(height: Rhythm.section),
          DreamGlassSurface(
            child: TextField(
              controller: body,
              onTapOutside: (_) => FocusScope.of(context).unfocus(),
              minLines: 5,
              maxLines: null,
              autofocus: false,
              keyboardAppearance: Theme.of(context).brightness,
              textCapitalization: TextCapitalization.sentences,
              style: const TextStyle(fontSize: 17, height: 1.5),
              decoration: InputDecoration(
                hintText: tr(en, 'Я помню…', 'I remember…'),
                alignLabelWithHint: true,
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
              ),
            ),
          ),
          const SizedBox(height: Rhythm.l),
          Center(
            child: DreamGlassSurface(
              radius: 20,
              preset: DreamGlass.control,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              onTap: () async {
                final selected = await dreamDatePicker(
                  context,
                  initial: date,
                  en: en,
                  maximumDate: DateTime.now(),
                );
                if (selected != null) change(() => date = selected);
              },
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    CupertinoIcons.calendar,
                    size: 16,
                    color: InternalStyle.accent(context),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      formatDate(date, en),
                      style: TextStyle(
                        fontFamily: uiFont,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(
                    CupertinoIcons.chevron_down,
                    size: 13,
                    color: InternalStyle.muted(context),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: Rhythm.l),
          SectionTitle(tr(en, 'Как ты себя чувствовал?', 'How did it feel?')),
          Builder(
            builder: (context) {
              final textScale =
                  MediaQuery.textScalerOf(context).scale(12).clamp(12.0, 22.0) /
                  12.0;
              final slotWidth = 94.0 * textScale;
              return SizedBox(
                height: 76 + MediaQuery.textScalerOf(context).scale(26),
                child: ListView(
                  clipBehavior: Clip.none,
                  scrollDirection: Axis.horizontal,
                  physics: const BouncingScrollPhysics(),
                  children: [
                    for (final m in Mood.values)
                      MoodOrb(
                        m,
                        en: en,
                        size: 52,
                        itemWidth: slotWidth,
                        selected: mood == m,
                        onTap: () {
                          if (ref.read(settingsProvider)['haptics'] !=
                              'false') {
                            HapticFeedback.selectionClick();
                          }
                          change(() => mood = mood == m ? null : m);
                        },
                      ),
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: Rhythm.l),
          DreamGlassSurface(
            padding: EdgeInsets.zero,
            child: DreamSettingsRow(
              icon: CupertinoIcons.sparkles,
              title: tr(en, 'Детали сновидения', 'Dream details'),
              subtitle: tr(
                en,
                'Символы, места, яркость и обложка',
                'Symbols, places, vividness and cover',
              ),
              trailing: Icon(
                details
                    ? CupertinoIcons.chevron_up
                    : CupertinoIcons.chevron_down,
              ),
              onTap: () => setState(() => details = !details),
            ),
          ),
          if (details) ...[
            const SizedBox(height: Rhythm.section),
            TextField(
              controller: title,
              decoration: InputDecoration(
                labelText: tr(
                  en,
                  'Название (необязательно)',
                  'Title (optional)',
                ),
              ),
            ),
            const SizedBox(height: Rhythm.section),
            SectionTitle(tr(en, 'Тип сна', 'Dream type')),
            DreamSegmentedControl(
              value: type,
              options: {for (final t in DreamType.values) t: t.label(en)},
              onChanged: (v) => change(() => type = v),
            ),
            const SizedBox(height: Rhythm.section),
            DreamSettingsSection(
              children: [
                DreamSettingsRow(
                  icon: CupertinoIcons.repeat,
                  iconColor: Palette.blue,
                  title: tr(en, 'Повторяющийся сон', 'Recurring dream'),
                  trailing: DreamGlassSwitch(
                    label: tr(en, 'Повторяющийся сон', 'Recurring dream'),
                    value: recurring,
                    onChanged: (v) => change(() => recurring = v),
                  ),
                ),
                DreamSettingsRow(
                  icon: CupertinoIcons.heart,
                  iconColor: const Color(0xffed9aaa),
                  title: tr(en, 'В избранное', 'Favorite'),
                  trailing: DreamGlassSwitch(
                    label: tr(en, 'В избранное', 'Favorite'),
                    value: favorite,
                    onChanged: (v) => change(() => favorite = v),
                  ),
                ),
              ],
            ),
            const SizedBox(height: Rhythm.section),
            _intensity(
              tr(en, 'Осознанность', 'Lucidity'),
              lucidity,
              (v) => change(() => lucidity = v),
              en,
            ),
            _intensity(
              tr(en, 'Яркость', 'Vividness'),
              vividness,
              (v) => change(() => vividness = v),
              en,
            ),
            const SizedBox(height: Rhythm.section),
            SectionTitle(tr(en, 'Перед сном', 'Before sleep')),
            const SizedBox(height: Rhythm.xs),
            Text(
              tr(
                en,
                'Необязательно — поможет заметить закономерности',
                'Optional — helps spot patterns over time',
              ),
              style: TextStyle(fontSize: 13, color: InternalStyle.muted(context)),
            ),
            const SizedBox(height: Rhythm.s),
            Wrap(
              spacing: Rhythm.s,
              runSpacing: Rhythm.s,
              children: [
                for (final tag in BedtimeTag.values)
                  DreamChip(
                    tag.label(en),
                    selected: bedtimeTags.contains(tag),
                    onTap: () => change(
                      () => bedtimeTags.contains(tag)
                          ? bedtimeTags.remove(tag)
                          : bedtimeTags.add(tag),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: Rhythm.section),
            SectionTitle(tr(en, 'Тема', 'Theme')),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final t in DreamTheme.values)
                  DreamChip(
                    t.label(en),
                    selected: theme == t,
                    onTap: () => change(() => theme = theme == t ? null : t),
                  ),
              ],
            ),
            for (final kind in ElementKind.values) ...[
              const SizedBox(height: Rhythm.section),
              SectionTitle(switch (kind) {
                ElementKind.symbol => tr(en, 'Символы', 'Symbols'),
                ElementKind.character => tr(en, 'Персонажи', 'Characters'),
                ElementKind.place => tr(en, 'Места', 'Places'),
              }),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final e in elements.where((e) => e.kind == kind))
                    DreamChip(
                      '${e.name} ×',
                      selected: true,
                      onTap: () => change(() => elements.remove(e)),
                    ),
                ],
              ),
              const SizedBox(height: Rhythm.s),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: entityControllers[kind],
                      onSubmitted: (value) => addElement(value, kind),
                      decoration: InputDecoration(
                        hintText: tr(
                          en,
                          'Добавить свой вариант',
                          'Add your own',
                        ),
                        isDense: true,
                      ),
                    ),
                  ),
                  Tooltip(
                    message: tr(en, 'Добавить', 'Add'),
                    child: CupertinoButton(
                      padding: EdgeInsets.zero,
                      minimumSize: const Size(44, 44),
                      onPressed: () =>
                          addElement(entityControllers[kind]!.text, kind),
                      child: Icon(
                        CupertinoIcons.add_circled_solid,
                        size: 26,
                        color: InternalStyle.accent(context),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: Rhythm.s),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final e
                      in suggestions
                          .where(
                            (e) =>
                                e.kind == kind &&
                                !elements.any((a) => a.id == e.id),
                          )
                          .take(8))
                    DreamChip(
                      e.name,
                      onTap: () => change(() => elements.add(e)),
                    ),
                ],
              ),
            ],
            const SizedBox(height: Rhythm.section),
            SectionTitle(tr(en, 'Обложка сна', 'Dream cover')),
            SizedBox(
              height: 100,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (final a in artworkIds)
                    Padding(
                      padding: const EdgeInsets.only(right: 10),
                      child: Semantics(
                        button: true,
                        selected: artwork == a,
                        label: a.replaceAll('_', ' '),
                        child: GestureDetector(
                          onTap: () => change(() => artwork = a),
                          child: Container(
                            width: 100,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: artwork == a
                                    ? Palette.lavender
                                    : Colors.transparent,
                                width: 2,
                              ),
                            ),
                            child: DreamArtwork(a, radius: 18),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(top: 18),
              child: Text(
                error == 'empty'
                    ? tr(
                        en,
                        'Добавь хотя бы несколько слов о сне.',
                        'Write a few words about your dream.',
                      )
                    : tr(
                        en,
                        'Не удалось сохранить. Текст остался здесь — попробуй ещё раз.',
                        'Could not save. Your text is still here — please retry.',
                      ),
                style: TextStyle(color: InternalStyle.destructive(context)),
              ),
            ),
        ],
      ),
    );
  }

  void addElement(String text, ElementKind kind) {
    if (normalize(text).isEmpty) return;
    if (!elements.any(
      (e) => e.kind == kind && normalize(e.name) == normalize(text),
    )) {
      final existing = suggestions
          .where((e) => e.kind == kind && normalize(e.name) == normalize(text))
          .firstOrNull;
      change(
        () => elements.add(
          existing ?? ref.read(repositoryProvider).newElement(text, kind),
        ),
      );
      if (kind == ElementKind.character) {
        // A character added by hand gets a profile immediately, so the
        // dreamer can fill it in later (or the assistant can match it).
        // Profile creation must never block or fail the dream save.
        unawaited(
          ref
              .read(repositoryProvider)
              .newCharacter(text)
              .then((_) => null, onError: (Object _) {}),
        );
      }
    }
    entityControllers[kind]!.clear();
  }

  Widget _intensity(
    String label,
    int? value,
    ValueChanged<int?> onChanged,
    bool en,
  ) => Column(
    children: [
      Row(
        children: [
          Expanded(child: Text(label)),
          Text(value == null ? tr(en, 'Не указано', 'Not set') : '$value%'),
          if (value != null)
            Tooltip(
              message: tr(en, 'Сбросить', 'Reset'),
              child: CupertinoButton(
                padding: EdgeInsets.zero,
                minimumSize: const Size(44, 44),
                onPressed: () => onChanged(null),
                child: Icon(
                  CupertinoIcons.xmark_circle_fill,
                  size: 17,
                  color: InternalStyle.muted(context),
                ),
              ),
            ),
        ],
      ),
      if (usesNativeGlass)
        NativeGlassControl(
          kind: 'slider',
          properties: {'label': label, 'value': value ?? 0},
          sizingChild: const SizedBox(height: 48, width: double.infinity),
          onChanged: (next) {
            if (next is int) onChanged(next);
          },
        )
      else
        CupertinoSlider(
          value: (value ?? 0).toDouble(),
          max: 100,
          divisions: 20,
          activeColor: Palette.lavender,
          onChanged: (v) => onChanged(v.round()),
        ),
    ],
  );
}

class _SavedMoment extends StatefulWidget {
  const _SavedMoment({
    required this.en,
    required this.artwork,
    required this.reduced,
    required this.onComplete,
  });
  final VoidCallback onComplete;
  final bool en;
  final bool reduced;
  final String artwork;
  @override
  State<_SavedMoment> createState() => _SavedMomentState();
}

class _SavedMomentState extends State<_SavedMoment> {
  Timer? timer;
  @override
  void initState() {
    super.initState();
    timer = Timer(const Duration(milliseconds: 450), () {
      if (mounted) widget.onComplete();
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Material(
    color: Palette.night.withValues(alpha: .92),
    child: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TweenAnimationBuilder<double>(
            tween: Tween(begin: widget.reduced ? 1 : .9, end: 1),
            duration: Duration(milliseconds: widget.reduced ? 0 : 400),
            builder: (context, value, child) =>
                Transform.scale(scale: value, child: child),
            child: Container(
              width: 110,
              height: 110,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: Palette.lavender.withValues(alpha: .5),
                    blurRadius: 60,
                  ),
                ],
              ),
              child: ClipOval(child: DreamArtwork(widget.artwork)),
            ),
          ),
          const SizedBox(height: Rhythm.section),
          Text(
            tr(
              widget.en,
              'Ещё одна звезда в твоей вселенной',
              'A new star in your universe',
            ),
            textAlign: TextAlign.center,
            style: display(26).copyWith(color: Palette.text),
          ),
        ],
      ),
    ),
  );
}
