enum Mood {
  calm('Спокойствие', 'Calm'),
  happy('Радость', 'Joyful'),
  sad('Грусть', 'Sad'),
  scary('Страх', 'Scary'),
  strange('Странность', 'Strange'),
  romantic('Нежность', 'Romantic'),
  mysterious('Тайна', 'Mystery'),
  anxious('Тревога', 'Anxious'),
  peaceful('Гармония', 'Peaceful');

  const Mood(this.ru, this.en);
  final String ru, en;
  String label(bool english) => english ? en : ru;
}

enum DreamType {
  normal('Обычный', 'Normal'),
  nightmare('Кошмар', 'Nightmare'),
  lucid('Осознанный', 'Lucid'),
  falseAwakening('Ложное пробуждение', 'False awakening');

  const DreamType(this.ru, this.en);
  final String ru, en;
  String label(bool english) => english ? en : ru;
}

enum DreamTheme {
  fantasy('Фэнтези', 'Fantasy'),
  nature('Природа', 'Nature'),
  adventure('Приключения', 'Adventure'),
  everyday('Повседневность', 'Everyday'),
  relationships('Отношения', 'Relationships'),
  surreal('Сюрреализм', 'Surreal');

  const DreamTheme(this.ru, this.en);
  final String ru, en;
  String label(bool english) => english ? en : ru;
}

enum ElementKind { symbol, character, place }

/// Context tags the dreamer can set right before sleeping. Stored as raw
/// enum names; sent to the AI analyst for emotional/context correlation.
enum BedtimeTag {
  lateCaffeine('Кофе поздно', 'Late caffeine'),
  alcohol('Алкоголь', 'Alcohol'),
  screens('Экраны перед сном', 'Screens before bed'),
  stress('Стресс', 'Stress'),
  lateMeal('Поздняя еда', 'Late meal'),
  lateWorkout('Поздняя тренировка', 'Late workout');

  const BedtimeTag(this.ru, this.en);
  final String ru, en;
  String label(bool english) => english ? en : ru;
}

class DreamElement {
  const DreamElement({
    required this.id,
    required this.name,
    required this.kind,
  });
  final String id, name;
  final ElementKind kind;
  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'kind': kind.name};
}

class SymbolMeaning {
  const SymbolMeaning({required this.symbol, required this.meaning});
  final String symbol, meaning;

  Map<String, dynamic> toJson() => {'symbol': symbol, 'meaning': meaning};
  factory SymbolMeaning.fromJson(Map<String, dynamic> j) => SymbolMeaning(
    symbol: j['symbol'] as String? ?? '',
    meaning: j['meaning'] as String? ?? '',
  );
}

class CharacterRole {
  const CharacterRole({
    required this.name,
    required this.roleInDream,
    required this.meaning,
  });
  final String name, roleInDream, meaning;

  Map<String, dynamic> toJson() => {
    'name': name,
    'roleInDream': roleInDream,
    'meaning': meaning,
  };
  factory CharacterRole.fromJson(Map<String, dynamic> j) => CharacterRole(
    name: j['name'] as String? ?? '',
    roleInDream: j['roleInDream'] as String? ?? '',
    meaning: j['meaning'] as String? ?? '',
  );
}

class DreamInterpretation {
  const DreamInterpretation({
    required this.summary,
    required this.meaning,
    this.symbolMeanings = const [],
    this.characterRoles = const [],
    this.emotionalContext,
    this.reflectionQuestion,
    this.model,
    this.generatedAt,
  });
  final String summary;
  final String meaning;
  final List<SymbolMeaning> symbolMeanings;
  final List<CharacterRole> characterRoles;
  final String? emotionalContext;
  final String? reflectionQuestion;
  final String? model;
  final String? generatedAt;

  bool get hasContent =>
      summary.trim().isNotEmpty ||
      meaning.trim().isNotEmpty ||
      symbolMeanings.isNotEmpty;

  Map<String, dynamic> toJson() => {
    'summary': summary,
    'meaning': meaning,
    'symbolMeanings': symbolMeanings.map((s) => s.toJson()).toList(),
    'characterRoles': characterRoles.map((c) => c.toJson()).toList(),
    if (emotionalContext != null) 'emotionalContext': emotionalContext,
    if (reflectionQuestion != null) 'reflectionQuestion': reflectionQuestion,
    if (model != null) 'model': model,
    if (generatedAt != null) 'generatedAt': generatedAt,
  };

  factory DreamInterpretation.fromJson(Map<String, dynamic> j) =>
      DreamInterpretation(
        summary: j['summary'] as String? ?? '',
        meaning: j['meaning'] as String? ?? '',
        symbolMeanings: (j['symbolMeanings'] as List? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(SymbolMeaning.fromJson)
            .toList(),
        characterRoles: (j['characterRoles'] as List? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(CharacterRole.fromJson)
            .toList(),
        emotionalContext: j['emotionalContext'] as String?,
        reflectionQuestion: j['reflectionQuestion'] as String?,
        model: j['model'] as String?,
        generatedAt: j['generatedAt'] as String?,
      );
}

/// How the dream entered the app.
enum DreamSource { typed, dictated }

/// Server processing lifecycle. `queued` also covers offline: the job waits
/// for connectivity, the dream itself is already saved.
enum ProcessingStatus { queued, running, done, failed }

class Dream {
  const Dream({
    required this.id,
    required this.title,
    required this.description,
    required this.date,
    required this.createdAt,
    required this.updatedAt,
    this.mood,
    this.type = DreamType.normal,
    this.recurring = false,
    this.lucidity,
    this.vividness,
    this.theme,
    this.elements = const [],
    this.favorite = false,
    this.artwork = 'moon_library',
    this.demo = false,
    this.source = DreamSource.typed,
    this.status,
    this.bedtimeTags = const [],
    this.aiSuggested = false,
    this.userEditedFields = const [],
    this.interpretation,
    this.localAudioPath,
    this.pendingJobId,
  });
  final String id, title, description, artwork;
  final DateTime date, createdAt, updatedAt;
  final Mood? mood;
  final DreamType type;
  final bool recurring, favorite, demo;
  final int? lucidity, vividness;
  final DreamTheme? theme;
  final List<DreamElement> elements;
  final DreamSource source;

  /// Null means the dream never went through (or opted out of) processing.
  final ProcessingStatus? status;
  final List<BedtimeTag> bedtimeTags;

  /// True when the mood/type/theme/lucidity on this dream came from the
  /// assistant rather than the dreamer, and the dreamer has not overruled it.
  final bool aiSuggested;

  /// Field names explicitly edited by the dreamer; AI will never overwrite them.
  final List<String> userEditedFields;

  /// Structured AI interpretation (meaning, symbols, character roles, reflection).
  final DreamInterpretation? interpretation;

  /// Path to a local `.m4a` voice recording waiting for upload on weak network.
  final String? localAudioPath;

  /// Active server AI job ID for reconnecting SSE/polling across restarts.
  final String? pendingJobId;

  List<DreamElement> ofKind(ElementKind kind) =>
      elements.where((e) => e.kind == kind).toList();
  bool get pendingProcessing =>
      status == ProcessingStatus.queued || status == ProcessingStatus.running;
  bool get hasServerCover => artwork.startsWith('cover:');

  Dream copyWith({
    String? title,
    String? description,
    bool? favorite,
    List<DreamElement>? elements,
    Mood? mood,
    bool? clearMood,
    DreamType? type,
    DreamTheme? theme,
    bool? clearTheme,
    bool? recurring,
    int? lucidity,
    int? vividness,
    String? artwork,
    ProcessingStatus? status,
    bool? clearStatus,
    bool? aiSuggested,
    List<String>? userEditedFields,
    DreamInterpretation? interpretation,
    String? localAudioPath,
    bool? clearLocalAudio,
    String? pendingJobId,
    bool? clearPendingJobId,
    DateTime? updatedAt,
  }) => Dream(
    id: id,
    title: title ?? this.title,
    description: description ?? this.description,
    date: date,
    createdAt: createdAt,
    updatedAt: updatedAt ?? DateTime.now().toUtc(),
    mood: clearMood == true ? null : (mood ?? this.mood),
    type: type ?? this.type,
    recurring: recurring ?? this.recurring,
    lucidity: lucidity ?? this.lucidity,
    vividness: vividness ?? this.vividness,
    theme: clearTheme == true ? null : (theme ?? this.theme),
    elements: elements ?? this.elements,
    favorite: favorite ?? this.favorite,
    artwork: artwork ?? this.artwork,
    demo: demo,
    source: source,
    status: clearStatus == true ? null : (status ?? this.status),
    bedtimeTags: bedtimeTags,
    aiSuggested: aiSuggested ?? this.aiSuggested,
    userEditedFields: userEditedFields ?? this.userEditedFields,
    interpretation: interpretation ?? this.interpretation,
    localAudioPath:
        clearLocalAudio == true ? null : (localAudioPath ?? this.localAudioPath),
    pendingJobId: clearPendingJobId == true
        ? null
        : (pendingJobId ?? this.pendingJobId),
  );

  Map<String, dynamic> toJson({bool forServer = false}) => {
    'id': id,
    'title': title,
    'description': description,
    'date': dateKey(date),
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
    'mood': mood?.name,
    'type': type.name,
    'recurring': recurring,
    'lucidity': lucidity,
    'vividness': vividness,
    'theme': theme?.name,
    'elements': elements.map((e) => e.toJson()).toList(),
    'favorite': favorite,
    'artwork': artwork,
    'demo': demo,
    'source': source.name,
    'status': status?.name,
    'bedtimeTags': bedtimeTags.map((t) => t.name).toList(),
    'aiSuggested': aiSuggested,
    'userEditedFields': userEditedFields,
    if (interpretation != null) 'interpretation': interpretation!.toJson(),
    if (!forServer && localAudioPath != null) 'localAudioPath': localAudioPath,
    if (!forServer && pendingJobId != null) 'pendingJobId': pendingJobId,
  };

  factory Dream.fromJson(Map<String, dynamic> j) => Dream(
    id: j['id'] as String,
    title: j['title'] as String? ?? '',
    description: j['description'] as String? ?? '',
    date: DateTime.parse(j['date'] as String),
    createdAt: DateTime.parse(j['createdAt'] as String),
    updatedAt: DateTime.parse(j['updatedAt'] as String),
    mood: _tryEnum(Mood.values, j['mood'] as String?),
    type: _tryEnum(DreamType.values, j['type'] as String?) ?? DreamType.normal,
    recurring: j['recurring'] as bool? ?? false,
    lucidity: (j['lucidity'] as num?)?.toInt(),
    vividness: (j['vividness'] as num?)?.toInt(),
    theme: _tryEnum(DreamTheme.values, j['theme'] as String?),
    favorite: j['favorite'] as bool? ?? false,
    artwork: j['artwork'] as String? ?? 'moon_library',
    demo: j['demo'] as bool? ?? false,
    source: _tryEnum(DreamSource.values, j['source'] as String?) ??
        DreamSource.typed,
    status: _tryEnum(ProcessingStatus.values, j['status'] as String?),
    bedtimeTags: (j['bedtimeTags'] as List? ?? const [])
        .map((t) => _tryEnum(BedtimeTag.values, t as String?))
        .whereType<BedtimeTag>()
        .toList(),
    aiSuggested: j['aiSuggested'] as bool? ?? false,
    userEditedFields: (j['userEditedFields'] as List? ?? const [])
        .whereType<String>()
        .toList(),
    interpretation: j['interpretation'] is Map<String, dynamic>
        ? DreamInterpretation.fromJson(
            j['interpretation'] as Map<String, dynamic>,
          )
        : null,
    localAudioPath: j['localAudioPath'] as String?,
    pendingJobId: j['pendingJobId'] as String?,
    elements: (j['elements'] as List? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(
          (e) => DreamElement(
            id: e['id'] as String,
            name: e['name'] as String,
            kind: _tryEnum(ElementKind.values, e['kind'] as String?) ??
                ElementKind.symbol,
          ),
        )
        .toList(),
  );
}

T? _tryEnum<T extends Enum>(List<T> values, String? name) {
  if (name == null) return null;
  for (final v in values) {
    if (v.name == name) return v;
  }
  return null;
}

String dateKey(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
String normalize(String text) =>
    text.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
const artworkIds = [
  'moon_library',
  'ocean_without_end',
  'red_forest',
  'empty_city',
  'glass_staircase',
  'last_train',
  'sky_islands',
  'door_under_water',
];
