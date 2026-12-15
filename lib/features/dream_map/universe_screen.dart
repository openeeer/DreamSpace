import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/cupertino.dart';
import '../../core/native_glass.dart';
import '../../core/native_presentations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/design.dart';
import '../../core/internal_page.dart';
import '../../data/providers.dart';
import '../../models/dream.dart';
import '../dreams/journal_components.dart';
import '../insights/analytics.dart';
import 'map_screen.dart' show layoutGraph;

bool matchesUniverse(Dream dream, String query, bool en) => normalize(
  '${dreamTitle(dream, en)} ${dream.description} ${dream.elements.map((e) => e.name).join(' ')}',
).contains(normalize(query));

class MapScreen extends ConsumerStatefulWidget {
  const MapScreen({super.key, this.focus});
  final String? focus;
  @override
  ConsumerState<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends ConsumerState<MapScreen>
    with SingleTickerProviderStateMixin {
  final camera = TransformationController();
  final search = TextEditingController();
  late final AnimationController flight;
  Animation<Matrix4>? path;
  Timer? searchTimer, saveTimer;
  Map<String, Offset> positions = {};
  Matrix4? restoredCamera;
  Size viewport = Size.zero, savedViewport = Size.zero;
  Matrix4 home = Matrix4.identity();
  String query = '';
  String? selected;
  bool fitted = false, strong = false, showReset = false;
  bool restorePending = true;
  bool emotions = true;
  Set<ElementKind> kinds = ElementKind.values.toSet();
  double normalScale = 1, textScale = 1;
  bool get reduced =>
      MediaQuery.disableAnimationsOf(context) ||
      ref.read(settingsProvider)['animations'] == 'reduced';

  @override
  void initState() {
    super.initState();
    selected = widget.focus;
    flight =
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 480),
        )..addListener(() {
          if (path != null) camera.value = path!.value;
        });
    camera.addListener(cameraChanged);
    final raw = ref.read(settingsProvider)['universe.v1'];
    if (raw != null) {
      try {
        final data = jsonDecode(raw) as Map<String, dynamic>;
        positions = (data['positions'] as Map<String, dynamic>).map(
          (id, p) => MapEntry(
            id,
            Offset((p[0] as num).toDouble(), (p[1] as num).toDouble()),
          ),
        );
        positions.removeWhere((_, p) => !p.dx.isFinite || !p.dy.isFinite);
        final values = (data['camera'] as List)
            .map((v) => (v as num).toDouble())
            .toList();
        if (values.length == 16 && values.every((v) => v.isFinite)) {
          restoredCamera = Matrix4.fromList(values);
        }
        savedViewport = Size(
          (data['width'] as num).toDouble(),
          (data['height'] as num).toDouble(),
        );
      } catch (_) {
        positions = {};
        restoredCamera = null;
      }
    }
  }

  @override
  void didUpdateWidget(covariant MapScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focus != widget.focus) {
      selected = widget.focus;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && selected != null) focusNode(selected!);
      });
    }
  }

  @override
  void dispose() {
    searchTimer?.cancel();
    saveTimer?.cancel();
    flight.dispose();
    camera.dispose();
    search.dispose();
    super.dispose();
  }

  void haptic() {
    if (ref.read(settingsProvider)['haptics'] != 'false') {
      HapticFeedback.selectionClick();
    }
  }

  void cameraChanged() {
    final changed =
        (camera.value.getMaxScaleOnAxis() / normalScale - 1).abs() > .025;
    if (mounted && changed != showReset) setState(() => showReset = changed);
    saveTimer?.cancel();
    saveTimer = Timer(const Duration(milliseconds: 400), () {
      if (!mounted || viewport.isEmpty) return;
      final value = jsonEncode({
        'positions': positions.map((id, p) => MapEntry(id, [p.dx, p.dy])),
        'camera': camera.value.storage.toList(),
        'width': viewport.width,
        'height': viewport.height,
      });
      unawaited(
        ref
            .read(settingsProvider.notifier)
            .set('universe.v1', value)
            .catchError((Object error) {
              debugPrint('Map state persistence: $error');
            }),
      );
    });
  }

  Matrix4 transform(Offset point, double scale, {double y = .48}) =>
      Matrix4.identity()
        ..translateByDouble(
          viewport.width / 2 - point.dx * scale,
          viewport.height * y - point.dy * scale,
          0,
          1,
        )
        ..scaleByDouble(scale, scale, scale, 1);

  void fly(Matrix4 target, {bool immediate = false}) {
    flight.stop();
    if (immediate || reduced) {
      camera.value = target;
      return;
    }
    path = Matrix4Tween(
      begin: camera.value.clone(),
      end: target,
    ).animate(CurvedAnimation(parent: flight, curve: Curves.easeOutCubic));
    flight.forward(from: 0);
  }

  void fit({bool initial = false}) {
    if (positions.isEmpty || viewport.isEmpty) return;
    final xs = positions.values.map((p) => p.dx),
        ys = positions.values.map((p) => p.dy);
    final bounds = Rect.fromLTRB(
      xs.reduce(math.min) - 80,
      ys.reduce(math.min) - 60,
      xs.reduce(math.max) + 80,
      ys.reduce(math.max) + 110 * textScale,
    );
    normalScale = math
        .min(viewport.width / bounds.width, viewport.height / bounds.height)
        .clamp(.08, 1.1);
    home = transform(bounds.center, normalScale, y: .5);
    Matrix4 target = home;
    if (initial &&
        restoredCamera != null &&
        (savedViewport.width - viewport.width).abs() < 2 &&
        (savedViewport.height - viewport.height).abs() < 2 &&
        restoredCamera!.getMaxScaleOnAxis() >= normalScale * .75 &&
        restoredCamera!.getMaxScaleOnAxis() <= 2.8) {
      target = restoredCamera!;
    }
    restoredCamera = null;
    fly(target, immediate: initial);
    if (mounted) setState(() {});
    if (initial && selected != null && restorePending) focusNode(selected!);
    restorePending = false;
  }

  void focusNode(String id) {
    final p = positions[id];
    if (p == null || viewport.isEmpty) return;
    fly(transform(p, math.max(normalScale, .8).clamp(.1, 1.3), y: .35));
  }

  void select(String id) {
    haptic();
    FocusScope.of(context).unfocus();
    setState(() => selected = id);
    focusNode(id);
  }

  Future<void> menu(bool en) async {
    final action = await dreamActionSheet(
      context,
      title: tr(en, 'Вселенная снов', 'Dream universe'),
      actions: [
        ('all', tr(en, 'Показать все связи', 'Show all connections')),
        ('strong', tr(en, 'Только сильные связи', 'Strong connections only')),
        ('position', tr(en, 'Сбросить положение карты', 'Reset map position')),
        ('zoom', tr(en, 'Сбросить масштаб', 'Reset zoom')),
        ('help', tr(en, 'Объяснение карты', 'About the map')),
      ],
      cancelLabel: tr(en, 'Отмена', 'Cancel'),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'all':
        setState(() {
          strong = false;
          emotions = true;
          kinds = ElementKind.values.toSet();
        });
      case 'strong':
        setState(() => strong = true);
      case 'position':
        haptic();
        fly(home.clone());
      case 'zoom':
        haptic();
        fly(
          transform(
            camera.toScene(Offset(viewport.width / 2, viewport.height / 2)),
            normalScale,
            y: .5,
          ),
        );
      case 'help':
        await dreamAlert(
          context,
          title: tr(en, 'Твоё созвездие', 'Your constellation'),
          message: tr(
            en,
            'Каждый круг — один сон. Линии соединяют общие символы, людей, места и эмоции. Сильная связь — минимум два совпадения. Ищи по названию или образам, двигай карту одним пальцем и меняй масштаб двумя. Двойное нажатие на фон возвращает всю карту.',
            'Each circle is a dream. Lines connect shared symbols, people, places and moods. Strong connections share at least two matches. Search titles or elements, drag to pan and pinch to zoom. Double-tap the background to fit the map.',
          ),
          closeLabel: tr(en, 'Понятно', 'Got it'),
        );
    }
  }

  Future<void> nodeMenu(Dream dream, bool en) async {
    haptic();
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
        ('connections', tr(en, 'Показать связи', 'Show connections')),
      ],
      cancelLabel: tr(en, 'Отмена', 'Cancel'),
    );
    if (!mounted) return;
    switch (action) {
      case 'open':
        context.push('/dream/${dream.id}');
      case 'connections':
        select(dream.id);
      case 'favorite':
        await ref
            .read(repositoryProvider)
            .save(dream.copyWith(favorite: !dream.favorite));
    }
  }

  @override
  Widget build(BuildContext context) => DreamsBuilder(
    builder: (all, en) {
      final unique = {for (final d in all) d.id: d};
      final dreams = unique.values.take(100).toList();
      final focus = unique[widget.focus];
      if (focus != null && !dreams.any((d) => d.id == focus.id)) {
        if (dreams.length == 100) dreams.removeLast();
        dreams.add(focus);
      }
      final allEdges = connections(dreams);
      final edges = connections(
        dreams,
        kinds: kinds,
        mood: emotions,
      ).where((e) => !strong || e.reasons.length >= 2).toList();
      final newTextScale = MediaQuery.textScalerOf(context).scale(12) / 12;
      if (positions.length != dreams.length ||
          dreams.any((d) => !positions.containsKey(d.id)) ||
          newTextScale != textScale) {
        positions = layoutGraph(
          dreams,
          allEdges,
          previous: newTextScale == textScale ? positions : {},
          nodeSpacing: 145 + math.max(0, newTextScale - 1) * 75,
        );
        textScale = newTextScale;
        fitted = false;
      }
      final matches = dreams
          .where((d) => matchesUniverse(d, query, en))
          .toList();
      final matched = matches.map((d) => d.id).toSet();
      final related = edges
          .where((e) => e.a == selected || e.b == selected)
          .toList();
      final highlighted = {
        selected,
        ...related.expand((e) => [e.a, e.b]),
      };
      final current = unique[selected];
      final degree = {for (final d in dreams) d.id: 0.0};
      for (final e in allEdges) {
        degree[e.a] = degree[e.a]! + e.weight;
        degree[e.b] = degree[e.b]! + e.weight;
      }
      final central = dreams.isEmpty
          ? null
          : (dreams.toList()
                  ..sort((a, b) => degree[b.id]!.compareTo(degree[a.id]!)))
                .first
                .id;
      final bottom = MediaQuery.viewPaddingOf(context).bottom + 114;
      return Scaffold(
        body: Stack(
          children: [
            Column(
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    22,
                    MediaQuery.paddingOf(context).top + 18,
                    14,
                    8,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          tr(en, 'Вселенная снов', 'Dream Universe'),
                          style: display(28).copyWith(
                            color: Theme.of(context).colorScheme.onSurface,
                          ),
                        ),
                      ),
                      JournalIconButton(
                        label: tr(en, 'Меню карты', 'Map menu'),
                        icon: CupertinoIcons.ellipsis,
                        onPressed: () => menu(en),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: JournalGlass(
                    floating: true,
                    child: Row(
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          child: Icon(
                            CupertinoIcons.search,
                            size: 20,
                            color: Theme.of(
                              context,
                            ).colorScheme.onSurfaceVariant,
                          ),
                        ),
                        Expanded(
                          child: TextField(
                            controller: search,
                            style: const TextStyle(fontSize: 15),
                            keyboardAppearance: Theme.of(context).brightness,
                            textInputAction: TextInputAction.search,
                            onTapOutside: (_) =>
                                FocusScope.of(context).unfocus(),
                            onSubmitted: (_) {
                              FocusScope.of(context).unfocus();
                              if (matches.isNotEmpty) select(matches.first.id);
                            },
                            onChanged: (value) {
                              setState(() {
                                query = value;
                                selected = null;
                              });
                              searchTimer?.cancel();
                              searchTimer = Timer(
                                const Duration(milliseconds: 280),
                                () {
                                  if (!mounted) return;
                                  final found = dreams.where(
                                    (d) => matchesUniverse(d, value, en),
                                  );
                                  if (value.trim().isEmpty) {
                                    fit();
                                  } else if (found.isNotEmpty) {
                                    focusNode(found.first.id);
                                  }
                                },
                              );
                            },
                            decoration: InputDecoration(
                              hintText: tr(
                                en,
                                'Найти сон во вселенной',
                                'Find a dream',
                              ),
                              hintStyle: TextStyle(
                                fontSize: 15,
                                color: Theme.of(
                                  context,
                                ).colorScheme.onSurfaceVariant,
                              ),
                              filled: false,
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              contentPadding: const EdgeInsets.symmetric(
                                vertical: 14,
                              ),
                            ),
                          ),
                        ),
                        if (query.isNotEmpty)
                          JournalIconButton(
                            label: tr(en, 'Очистить поиск', 'Clear search'),
                            icon: CupertinoIcons.xmark_circle_fill,
                            glass: false,
                            onPressed: () {
                              searchTimer?.cancel();
                              search.clear();
                              setState(() {
                                query = '';
                                selected = null;
                              });
                              fit();
                            },
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final chips = [
                        for (final kind in ElementKind.values)
                          (
                            switch (kind) {
                              ElementKind.symbol => tr(
                                en,
                                'Символы',
                                'Symbols',
                              ),
                              ElementKind.character => tr(
                                en,
                                'Люди',
                                'People',
                              ),
                              ElementKind.place => tr(en, 'Места', 'Places'),
                            },
                            kinds.contains(kind),
                            () => setState(
                              () => kinds.contains(kind)
                                  ? kinds.remove(kind)
                                  : kinds.add(kind),
                            ),
                          ),
                        (
                          tr(en, 'Эмоции', 'Mood'),
                          emotions,
                          () => setState(() => emotions = !emotions),
                        ),
                      ];
                      Widget row(List<(String, bool, VoidCallback)> items) =>
                          Row(
                            children: [
                              for (var i = 0; i < items.length; i++) ...[
                                if (i > 0) const SizedBox(width: 8),
                                Expanded(
                                  flex: items[i].$1.length + 7,
                                  child: _MapFilterPill(
                                    label: items[i].$1,
                                    selected: items[i].$2,
                                    onTap: items[i].$3,
                                  ),
                                ),
                              ],
                            ],
                          );
                      final largeText =
                          MediaQuery.textScalerOf(context).scale(13) > 18 ||
                          constraints.maxWidth < 310;
                      if (largeText) {
                        return Column(
                          children: [
                            row(chips.sublist(0, 2)),
                            const SizedBox(height: 8),
                            row(chips.sublist(2)),
                          ],
                        );
                      }
                      return row(chips);
                    },
                  ),
                ),
                if (query.isNotEmpty)
                  SizedBox(
                    height: 40,
                    child: matches.isEmpty
                        ? Center(
                            child: Text(
                              tr(en, 'Совпадений нет', 'No matches'),
                              style: const TextStyle(fontSize: 12),
                            ),
                          )
                        : ListView(
                            scrollDirection: Axis.horizontal,
                            padding: const EdgeInsets.symmetric(horizontal: 20),
                            children: [
                              for (final d in matches.take(3))
                                CupertinoButton(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                  ),
                                  onPressed: () => select(d.id),
                                  child: Text(
                                    dreamTitle(d, en),
                                    style: TextStyle(
                                      fontFamily: uiFont,
                                      fontSize: 12,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                  ),
                if (all.length > 100)
                  Text(
                    tr(en, 'Последние 100 снов', 'Latest 100 dreams'),
                    style: const TextStyle(fontSize: 11),
                  ),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, c) {
                      final reserve = math.min(bottom + 24, c.maxHeight * .3);
                      final next = Size(
                        c.maxWidth,
                        math.max(1, c.maxHeight - reserve),
                      );
                      if (next != viewport) {
                        viewport = next;
                        fitted = false;
                      }
                      if (!fitted && dreams.isNotEmpty) {
                        fitted = true;
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (mounted) fit(initial: true);
                        });
                      }
                      return Stack(
                        children: [
                          if (dreams.isEmpty)
                            SingleChildScrollView(child: EmptyDreams(en: en))
                          else
                            Positioned.fill(
                              bottom: reserve,
                              child: InteractiveViewer(
                                transformationController: camera,
                                constrained: false,
                                minScale: math.max(.04, normalScale * .75),
                                maxScale: 2.8,
                                boundaryMargin: const EdgeInsets.all(4000),
                                onInteractionStart: (_) => flight.stop(),
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () => setState(() => selected = null),
                                  onDoubleTap: () {
                                    haptic();
                                    setState(() => selected = null);
                                    fit();
                                  },
                                  child: RepaintBoundary(
                                    child: SizedBox(
                                      width: math.max(
                                        1400,
                                        positions.values
                                                .map((p) => p.dx)
                                                .reduce(math.max) +
                                            160,
                                      ),
                                      height: math.max(
                                        1500,
                                        positions.values
                                                .map((p) => p.dy)
                                                .reduce(math.max) +
                                            180,
                                      ),
                                      child: Stack(
                                        children: [
                                          Positioned.fill(
                                            child: CustomPaint(
                                              painter: UniverseConnections(
                                                positions,
                                                edges,
                                                selected: selected,
                                                matched: query.isEmpty
                                                    ? null
                                                    : matched,
                                                central: central,
                                                textScale: textScale,
                                              ),
                                            ),
                                          ),
                                          for (final d in dreams)
                                            Positioned(
                                              left: positions[d.id]!.dx - 76,
                                              top: positions[d.id]!.dy - 36,
                                              child: Semantics(
                                                button: true,
                                                selected: selected == d.id,
                                                label:
                                                    '${dreamTitle(d, en)}, ${formatDate(d.date, en)}',
                                                child: GestureDetector(
                                                  onTap: () => select(d.id),
                                                  onLongPress: () =>
                                                      nodeMenu(d, en),
                                                  child: AnimatedOpacity(
                                                    duration: reduced
                                                        ? Duration.zero
                                                        : const Duration(
                                                            milliseconds: 180,
                                                          ),
                                                    opacity: query.isNotEmpty
                                                        ? (matched.contains(
                                                                d.id,
                                                              )
                                                              ? 1
                                                              : .23)
                                                        : selected == null ||
                                                              highlighted
                                                                  .contains(
                                                                    d.id,
                                                                  )
                                                        ? 1
                                                        : .3,
                                                    child: AnimatedScale(
                                                      scale: selected == d.id
                                                          ? 1.08
                                                          : 1,
                                                      duration: reduced
                                                          ? Duration.zero
                                                          : const Duration(
                                                              milliseconds: 180,
                                                            ),
                                                      child: SizedBox(
                                                        width: 152,
                                                        child: Column(
                                                          children: [
                                                            Container(
                                                              width:
                                                                  d.id ==
                                                                      central
                                                                  ? 78
                                                                  : 72,
                                                              height:
                                                                  d.id ==
                                                                      central
                                                                  ? 78
                                                                  : 72,
                                                              decoration: BoxDecoration(
                                                                shape: BoxShape
                                                                    .circle,
                                                                border: Border.all(
                                                                  width:
                                                                      selected ==
                                                                          d.id
                                                                      ? 2.2
                                                                      : 1.2,
                                                                  color:
                                                                      (d.mood !=
                                                                              null
                                                                          ? moodColor(
                                                                              d.mood,
                                                                            )
                                                                          : Palette
                                                                                .lavender)
                                                                          .withValues(
                                                                            alpha:
                                                                                selected ==
                                                                                    d.id
                                                                                ? 1
                                                                                : .72,
                                                                          ),
                                                                ),
                                                                boxShadow: [
                                                                  BoxShadow(
                                                                    color:
                                                                        (d.mood !=
                                                                                null
                                                                            ? moodColor(
                                                                                d.mood,
                                                                              )
                                                                            : Palette
                                                                                  .lavender)
                                                                            .withValues(
                                                                              alpha:
                                                                                  selected ==
                                                                                      d.id
                                                                                  ? .42
                                                                                  : .18,
                                                                            ),
                                                                    blurRadius:
                                                                        selected ==
                                                                            d.id
                                                                        ? 20
                                                                        : 12,
                                                                    spreadRadius:
                                                                        selected ==
                                                                            d.id
                                                                        ? 2
                                                                        : 0,
                                                                  ),
                                                                ],
                                                              ),
                                                              child: ClipOval(
                                                                child:
                                                                    DreamArtwork(
                                                                      d.artwork,
                                                                      radius: 0,
                                                                    ),
                                                              ),
                                                            ),
                                                            const SizedBox(
                                                              height: 7,
                                                            ),
                                                            Container(
                                                              padding:
                                                                  const EdgeInsets.symmetric(
                                                                    horizontal:
                                                                        8,
                                                                    vertical: 3,
                                                                  ),
                                                              decoration: BoxDecoration(
                                                                color:
                                                                    Theme.of(
                                                                          context,
                                                                        ).brightness ==
                                                                        Brightness
                                                                            .light
                                                                    ? Colors
                                                                          .white
                                                                          .withValues(
                                                                            alpha:
                                                                                .8,
                                                                          )
                                                                    : const Color(
                                                                        0xcc0a0f26,
                                                                      ),
                                                                borderRadius:
                                                                    BorderRadius.circular(
                                                                      10,
                                                                    ),
                                                                border: Border.all(
                                                                  color:
                                                                      selected ==
                                                                          d.id
                                                                      ? Palette
                                                                            .lavender
                                                                            .withValues(
                                                                              alpha:
                                                                                  .6,
                                                                            )
                                                                      : Colors
                                                                            .white
                                                                            .withValues(
                                                                              alpha:
                                                                                  .12,
                                                                            ),
                                                                  width: .6,
                                                                ),
                                                              ),
                                                              child: Text(
                                                                dreamTitle(
                                                                  d,
                                                                  en,
                                                                ),
                                                                maxLines: 2,
                                                                overflow:
                                                                    TextOverflow
                                                                        .ellipsis,
                                                                textAlign:
                                                                    TextAlign
                                                                        .center,
                                                                style: TextStyle(
                                                                  fontFamily:
                                                                      uiFont,
                                                                  fontSize:
                                                                      15,
                                                                  fontWeight:
                                                                      selected ==
                                                                          d.id
                                                                      ? FontWeight
                                                                            .w600
                                                                      : FontWeight
                                                                            .w500,
                                                                  height: 1.15,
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
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          Positioned(
                            right: 20,
                            top: 8,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (dreams.isNotEmpty)
                                  IgnorePointer(
                                    child: JournalGlass(
                                      radius: 20,
                                      floating: true,
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 8,
                                        ),
                                        child: Text(
                                          en
                                              ? '${dreams.length} · ${edges.length} links'
                                              : '${dreams.length} · ${edges.length} связей',
                                          style: TextStyle(
                                            fontFamily: uiFont,
                                            fontSize: 12,
                                            fontWeight: FontWeight.w500,
                                            color: Theme.of(
                                              context,
                                            ).colorScheme.onSurfaceVariant,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                if (showReset) ...[
                                  const SizedBox(width: 8),
                                  JournalGlass(
                                    radius: 24,
                                    floating: true,
                                    child: JournalIconButton(
                                      key: const ValueKey('map-reset'),
                                      label: tr(en, 'Вся карта', 'Fit all'),
                                      icon: CupertinoIcons
                                          .arrow_up_left_arrow_down_right,
                                      onPressed: () {
                                        haptic();
                                        fit();
                                      },
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
            if (Theme.of(context).brightness != Brightness.light)
              const Positioned(
                left: -30,
                right: -30,
                bottom: -26,
                height: 150,
                child: BottomNebulaGlow(opacity: .4),
              ),
            if (MediaQuery.viewInsetsOf(context).bottom == 0)
              Positioned(
                left: 22,
                right: 22,
                bottom: bottom,
                child: current == null
                    ? IgnorePointer(
                        child: Text(
                          tr(
                            en,
                            'Каждый сон — часть чего-то большего',
                            'Every dream is part of something bigger',
                          ),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12,
                            color: Theme.of(
                              context,
                            ).colorScheme.onSurfaceVariant,
                          ),
                        ),
                      )
                    : JournalGlass(
                        radius: 26,
                        floating: true,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(12, 12, 10, 12),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Row(
                                children: [
                                  SizedBox(
                                    width: 46,
                                    height: 46,
                                    child: DreamArtwork(
                                      current.artwork,
                                      radius: 14,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          dreamTitle(current, en),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: display(18),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          '${formatDate(current.date, en)} · ${current.mood?.label(en) ?? current.type.label(en)}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontFamily: uiFont,
                                            fontSize: 12,
                                            color: Theme.of(
                                              context,
                                            ).colorScheme.onSurfaceVariant,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  JournalIconButton(
                                    label: tr(en, 'Закрыть', 'Close'),
                                    icon: CupertinoIcons.xmark,
                                    glass: false,
                                    onPressed: () =>
                                        setState(() => selected = null),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      tr(
                                        en,
                                        'Связей: ${related.length}',
                                        'Connections: ${related.length}',
                                      ),
                                      style: TextStyle(
                                        fontFamily: uiFont,
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w500,
                                        color: Theme.of(
                                          context,
                                        ).colorScheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                                  if (usesNativeGlass)
                                    NativeGlassButton(
                                      label: tr(en, 'Открыть сон', 'Open dream'),
                                      prominent: true,
                                      onPressed: () =>
                                          context.push('/dream/${current.id}'),
                                    )
                                  else
                                    CupertinoButton(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 14,
                                        vertical: 8,
                                      ),
                                      minimumSize: const Size(44, 36),
                                      color: Palette.lavender.withValues(
                                        alpha: .22,
                                      ),
                                      borderRadius: BorderRadius.circular(18),
                                      onPressed: () =>
                                          context.push('/dream/${current.id}'),
                                      child: Text(
                                        tr(en, 'Открыть сон', 'Open dream'),
                                        style: TextStyle(
                                          fontFamily: uiFont,
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                          color: Theme.of(
                                            context,
                                          ).colorScheme.onSurface,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
              ),
          ],
        ),
      );
    },
  );
}

class UniverseConnections extends CustomPainter {
  UniverseConnections(
    this.positions,
    this.edges, {
    this.selected,
    this.matched,
    this.central,
    this.textScale = 1,
  });
  final Map<String, Offset> positions;
  final List<Connection> edges;
  final String? selected, central;
  final Set<String>? matched;
  final double textScale;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    var visible = Path()..addRect(Offset.zero & size);
    // Keep every curve away from artwork and the full caption footprint.
    for (final entry in positions.entries) {
      final exclusions = Path()
        ..addOval(
          Rect.fromCircle(
            center: entry.value,
            radius: entry.key == central ? 43 : 39,
          ),
        )
        ..addRect(
          Rect.fromLTWH(
            entry.value.dx - 65,
            entry.value.dy + 38,
            130,
            12 + 32 * textScale,
          ),
        );
      visible = Path.combine(PathOperation.difference, visible, exclusions);
    }
    canvas.clipPath(visible);
    var stars = 0;
    for (final e in edges.take(150)) {
      final a = positions[e.a], b = positions[e.b];
      if (a == null || b == null || a == b) continue;
      final delta = b - a, unit = delta / delta.distance;
      final start = a + unit * (e.a == central ? 42 : 38);
      final end = b - unit * (e.b == central ? 42 : 38);
      final mid = (start + end) / 2 + Offset(-unit.dy, unit.dx) * 10;
      final active = selected != null
          ? e.a == selected || e.b == selected
          : matched != null
          ? matched!.contains(e.a) || matched!.contains(e.b)
          : true;
      final alpha = !active
          ? .06
          : selected != null || matched != null
          ? .58
          : (.17 + e.reasons.length * .065).clamp(.2, .42);
      final curve = Path()
        ..moveTo(start.dx, start.dy)
        ..quadraticBezierTo(mid.dx, mid.dy, end.dx, end.dy);
      if (active) {
        canvas.drawPath(
          curve,
          Paint()
            ..color = Palette.lavender.withValues(alpha: alpha * .32)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3.5
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
        );
      }
      canvas.drawPath(
        curve,
        Paint()
          ..color = Palette.lavender.withValues(alpha: alpha)
          ..style = PaintingStyle.stroke
          ..strokeWidth = active ? 1.25 : .9,
      );
      if (active && stars++ < 8) {
        final p = (start + mid * 2 + end) / 4;
        canvas.drawCircle(
          p,
          3.6,
          Paint()
            ..color = Palette.lavender.withValues(alpha: .32)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5),
        );
        canvas.drawCircle(
          p,
          2,
          Paint()..color = const Color(0xfff5eddf).withValues(alpha: .85),
        );
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant UniverseConnections old) =>
      old.positions != positions ||
      old.edges != edges ||
      old.selected != selected ||
      old.matched != matched ||
      old.textScale != textScale;
}

class _MapFilterPill extends ConsumerWidget {
  const _MapFilterPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (usesNativeGlass) {
      return SizedBox(
        width: double.infinity,
        child: NativeGlassButton(
          label: label,
          selected: selected,
          prominent: false,
          compact: true,
          showCheckmark: true,
          onPressed: () {
            if (ref.read(settingsProvider)['haptics'] != 'false') {
              HapticFeedback.selectionClick();
            }
            onTap();
          },
        ),
      );
    }
    final light = Theme.of(context).brightness == Brightness.light;
    final accent = InternalStyle.accent(context);
    return Semantics(
      selected: selected,
      button: true,
      child: CupertinoButton(
        padding: EdgeInsets.zero,
        minimumSize: const Size(44, 44),
        onPressed: () {
          if (ref.read(settingsProvider)['haptics'] != 'false') {
            HapticFeedback.selectionClick();
          }
          onTap();
        },
        child: Container(
          width: double.infinity,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            color: light
                ? Colors.white.withValues(alpha: selected ? .92 : .55)
                : Colors.white.withValues(alpha: selected ? .13 : .05),
            border: Border.all(
              color: selected
                  ? accent.withValues(alpha: .72)
                  : light
                  ? accent.withValues(alpha: .16)
                  : Colors.white.withValues(alpha: .14),
              width: selected ? 1.0 : .7,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (selected) ...[
                Icon(CupertinoIcons.checkmark, size: 11, color: accent),
                const SizedBox(width: 3),
              ],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: uiFont,
                    fontSize: 12,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: selected
                        ? Theme.of(context).colorScheme.onSurface
                        : InternalStyle.muted(context),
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
