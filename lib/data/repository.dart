import 'dart:convert';
import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';
import '../models/character.dart';
import '../models/dream.dart';
import 'database.dart';
import 'demo.dart';

const _syncablePrefs = {
  'language',
  'reminder',
  'hour',
  'minute',
  'haptics',
  'animations',
  'serverProcessing',
  'theme',
};

class DreamRepository {
  DreamRepository(this.db);
  final AppDatabase db;
  static const _uuid = Uuid();

  /// Optional callback fired whenever an outbox entry or pending upload is queued,
  /// allowing the SyncEngine to wake up immediately when online.
  void Function()? onMutationQueued;

  Future<void> initialize() async {
    if (await setting('initialized') != null) return;
    await db.transaction(() async {
      for (final dream in demoDreams(DateTime.now())) {
        await save(dream, fromSync: true);
      }
      await setSetting('initialized', 'true', fromSync: true);
      await setSetting(
        'joined',
        DateTime.now().toIso8601String(),
        fromSync: true,
      );
      await setSetting('serverProcessing', 'true', fromSync: true);
    });
  }

  Stream<List<Dream>> watchDreams() => db
      .customSelect(
        'SELECT id FROM dream_rows',
        readsFrom: {db.dreamRows, db.elementRows, db.dreamLinks},
      )
      .watch()
      .asyncMap((_) => all());

  Future<List<Dream>> all() async {
    final rows = await (db.select(
      db.dreamRows,
    )..orderBy([(t) => OrderingTerm.desc(t.created)])).get();
    final elements = {
      for (final e in await db.select(db.elementRows).get())
        e.id: DreamElement(
          id: e.id,
          name: e.name,
          kind: ElementKind.values.byName(e.kind),
        ),
    };
    final links = await db.select(db.dreamLinks).get();
    return rows.map((r) {
      final json = jsonDecode(r.payload) as Map<String, dynamic>;
      json['elements'] = links
          .where((l) => l.dreamId == r.id && elements.containsKey(l.elementId))
          .map((l) => elements[l.elementId]!.toJson())
          .toList();
      return Dream.fromJson(json);
    }).toList();
  }

  Future<Dream?> byId(String id) async {
    final row = await (db.select(
      db.dreamRows,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
    if (row == null) return null;
    final links = await (db.select(
      db.dreamLinks,
    )..where((t) => t.dreamId.equals(id))).get();
    final elementIds = {for (final l in links) l.elementId};
    final els = elementIds.isEmpty
        ? const <DreamElement>[]
        : (await (db.select(
            db.elementRows,
          )..where((t) => t.id.isIn(elementIds))).get())
            .map(
              (e) => DreamElement(
                id: e.id,
                name: e.name,
                kind: ElementKind.values.byName(e.kind),
              ),
            )
            .toList();
    final json = jsonDecode(row.payload) as Map<String, dynamic>;
    json['elements'] = els.map((e) => e.toJson()).toList();
    return Dream.fromJson(json);
  }

  Future<void> save(Dream dream, {bool fromSync = false}) async {
    final resolvedElements = <DreamElement>[];
    await db.transaction(() async {
      await db
          .into(db.dreamRows)
          .insertOnConflictUpdate(
            DreamRowsCompanion.insert(
              id: dream.id,
              payload: jsonEncode({...dream.toJson(), 'elements': []}),
              date: dateKey(dream.date),
              created: dream.createdAt,
            ),
          );
      await (db.delete(
        db.dreamLinks,
      )..where((t) => t.dreamId.equals(dream.id))).go();
      for (final element in dream.elements) {
        final normalized = normalize(element.name);
        if (normalized.isEmpty) continue;
        final existing =
            await (db.select(db.elementRows)..where(
                  (t) =>
                      t.normalized.equals(normalized) &
                      t.kind.equals(element.kind.name),
                ))
                .getSingleOrNull();
        final id = existing?.id ?? element.id;
        if (existing == null) {
          await db
              .into(db.elementRows)
              .insert(
                ElementRowsCompanion.insert(
                  id: id,
                  name: element.name.trim(),
                  normalized: normalized,
                  kind: element.kind.name,
                ),
              );
        }
        await db
            .into(db.dreamLinks)
            .insert(
              DreamLinksCompanion.insert(dreamId: dream.id, elementId: id),
              mode: InsertMode.insertOrIgnore,
            );
        resolvedElements.add(
          DreamElement(id: id, name: element.name.trim(), kind: element.kind),
        );
      }
      if (!fromSync && !dream.demo) {
        await _enqueueOutboxTx(
          entityType: 'dream',
          entityId: dream.id,
          operation: 'upsert',
          payload: {
            ...dream.toJson(forServer: true),
            'elements': resolvedElements.map((e) => e.toJson()).toList(),
          },
        );
      }
    });
    if (!fromSync && !dream.demo) onMutationQueued?.call();
  }

  Future<void> delete(String id, {bool fromSync = false}) async {
    Dream? existing;
    if (!fromSync) existing = await byId(id);
    await db.transaction(() async {
      await (db.delete(db.dreamRows)..where((t) => t.id.equals(id))).go();
      await (db.delete(
        db.pendingUploadRows,
      )..where((t) => t.dreamId.equals(id))).go();
      if (!fromSync && existing != null && !existing.demo) {
        await _enqueueOutboxTx(
          entityType: 'dream',
          entityId: id,
          operation: 'delete',
          payload: {
            ...existing.toJson(forServer: true),
            'deletedAt': DateTime.now().toUtc().toIso8601String(),
            'updatedAt': DateTime.now().toUtc().toIso8601String(),
          },
        );
      }
    });
    if (!fromSync && existing != null && !existing.demo) {
      onMutationQueued?.call();
    }
  }

  Future<void> clear({bool demoOnly = false}) => db.transaction(() async {
    for (final dream in await all()) {
      if (!demoOnly || dream.demo) {
        await delete(dream.id, fromSync: demoOnly);
      }
    }
    await db.customStatement(
      'DELETE FROM element_rows WHERE id NOT IN (SELECT element_id FROM dream_links)',
    );
    await clearDraft();
  });

  Future<List<DreamElement>> elements() async =>
      (await db.select(db.elementRows).get())
          .map(
            (e) => DreamElement(
              id: e.id,
              name: e.name,
              kind: ElementKind.values.byName(e.kind),
            ),
          )
          .toList();

  Future<void> renameElement(
    DreamElement element,
    String name, {
    bool fromSync = false,
  }) async {
    final clean = name.trim();
    if (clean.isEmpty) throw ArgumentError('Empty name');
    await db.transaction(() async {
      await (db.update(
        db.elementRows,
      )..where((t) => t.id.equals(element.id))).write(
        ElementRowsCompanion(
          name: Value(clean),
          normalized: Value(normalize(clean)),
        ),
      );
      if (!fromSync) {
        await _enqueueOutboxTx(
          entityType: 'element',
          entityId: element.id,
          operation: 'upsert',
          payload: {
            'id': element.id,
            'name': clean,
            'kind': element.kind.name,
            'updatedAt': DateTime.now().toUtc().toIso8601String(),
          },
        );
      }
    });
    if (!fromSync) onMutationQueued?.call();
  }

  Future<String?> setting(String key) async => (await (db.select(
    db.preferences,
  )..where((t) => t.key.equals(key))).getSingleOrNull())?.value;

  Future<void> setSetting(
    String key,
    String value, {
    bool fromSync = false,
  }) async {
    await db.transaction(() async {
      await db
          .into(db.preferences)
          .insertOnConflictUpdate(
            PreferencesCompanion.insert(key: key, value: value),
          );
      if (!fromSync && _syncablePrefs.contains(key)) {
        await _enqueueOutboxTx(
          entityType: 'preference',
          entityId: key,
          operation: 'upsert',
          payload: {
            'key': key,
            'value': value,
            'updatedAt': DateTime.now().toUtc().toIso8601String(),
          },
        );
      }
    });
    if (!fromSync && _syncablePrefs.contains(key)) onMutationQueued?.call();
  }

  Future<void> removeSetting(String key) async =>
      (db.delete(db.preferences)..where((t) => t.key.equals(key))).go();

  Future<void> clearDraft() async =>
      (db.delete(db.preferences)..where((t) => t.key.equals('draft'))).go();
  Future<void> saveDraft(Dream dream) =>
      setSetting('draft', jsonEncode(dream.toJson()), fromSync: true);
  Future<Dream?> draft() async {
    final value = await setting('draft');
    return value == null
        ? null
        : Dream.fromJson(jsonDecode(value) as Map<String, dynamic>);
  }

  DreamElement newElement(String name, ElementKind kind) =>
      DreamElement(id: _uuid.v4(), name: name.trim(), kind: kind);

  // --- Characters -----------------------------------------------------------

  Stream<List<DreamCharacter>> watchCharacters() => db
      .customSelect(
        'SELECT id FROM character_rows',
        readsFrom: {db.characterRows},
      )
      .watch()
      .asyncMap((_) => characters());

  Future<List<DreamCharacter>> characters() async =>
      (await (db.select(db.characterRows)..orderBy([
            (t) => OrderingTerm.asc(t.created),
          ])).get())
          .map(
            (r) => DreamCharacter.fromJson(
              jsonDecode(r.payload) as Map<String, dynamic>,
            ),
          )
          .toList();

  Future<DreamCharacter?> character(String id) async {
    final row = await (db.select(
      db.characterRows,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
    return row == null
        ? null
        : DreamCharacter.fromJson(
            jsonDecode(row.payload) as Map<String, dynamic>,
          );
  }

  Future<DreamCharacter> saveCharacter(
    DreamCharacter character, {
    bool fromSync = false,
  }) async {
    await db.transaction(() async {
      await db
          .into(db.characterRows)
          .insertOnConflictUpdate(
            CharacterRowsCompanion.insert(
              id: character.id,
              payload: jsonEncode(character.toJson()),
              created: character.createdAt,
            ),
          );
      if (!fromSync) {
        await _enqueueOutboxTx(
          entityType: 'character',
          entityId: character.id,
          operation: 'upsert',
          payload: character.toJson(),
        );
      }
    });
    if (!fromSync) onMutationQueued?.call();
    return character;
  }

  Future<DreamCharacter> newCharacter(String name, {String? relation}) =>
      saveCharacter(
        DreamCharacter(
          id: _uuid.v4(),
          name: name.trim(),
          relation: relation?.trim(),
          createdAt: DateTime.now().toUtc(),
        ),
      );

  Future<void> deleteCharacter(String id, {bool fromSync = false}) async {
    DreamCharacter? existing;
    if (!fromSync) existing = await character(id);
    await db.transaction(() async {
      await (db.delete(db.characterRows)..where((t) => t.id.equals(id))).go();
      if (!fromSync && existing != null) {
        await _enqueueOutboxTx(
          entityType: 'character',
          entityId: id,
          operation: 'delete',
          payload: {
            ...existing.toJson(),
            'deletedAt': DateTime.now().toUtc().toIso8601String(),
            'updatedAt': DateTime.now().toUtc().toIso8601String(),
          },
        );
      }
    });
    if (!fromSync && existing != null) onMutationQueued?.call();
  }

  // --- Character matches ----------------------------------------------------

  Stream<List<CharacterMatch>> watchMatches() => db
      .customSelect(
        'SELECT dream_id, candidate_id FROM match_rows',
        readsFrom: {db.matchRows},
      )
      .watch()
      .asyncMap((_) => matches());

  Future<List<CharacterMatch>> matches() async =>
      (await db.select(db.matchRows).get())
          .map(
            (r) => CharacterMatch.fromJson(
              jsonDecode(r.payload) as Map<String, dynamic>,
            ),
          )
          .toList();

  Future<List<CharacterMatch>> pendingMatches() async =>
      (await matches()).where((m) => m.resolved == null).toList();

  Future<void> saveMatch(CharacterMatch match, {bool fromSync = false}) async {
    await db.transaction(() async {
      await db
          .into(db.matchRows)
          .insertOnConflictUpdate(
            MatchRowsCompanion.insert(
              dreamId: match.dreamId,
              candidateId: match.candidateId,
              payload: jsonEncode(match.toJson()),
            ),
          );
      if (!fromSync) {
        await _enqueueOutboxTx(
          entityType: 'match',
          entityId: '${match.dreamId}:${match.candidateId}',
          operation: 'upsert',
          payload: {
            ...match.toJson(),
            'updatedAt': DateTime.now().toUtc().toIso8601String(),
          },
        );
      }
    });
    if (!fromSync) onMutationQueued?.call();
  }

  /// A retry of the same dream must not resurrect matches the dreamer already
  /// resolved: the saved verdict wins over a fresh unresolved suggestion.
  Future<void> saveMatchPreservingVerdict(
    CharacterMatch match, {
    bool fromSync = false,
  }) async {
    final row = await (db.select(
      db.matchRows,
    )..where(
        (t) =>
            t.dreamId.equals(match.dreamId) &
            t.candidateId.equals(match.candidateId),
      )).getSingleOrNull();
    if (row == null) {
      await saveMatch(match, fromSync: fromSync);
      return;
    }
    final saved = CharacterMatch.fromJson(
      jsonDecode(row.payload) as Map<String, dynamic>,
    );
    await saveMatch(
      match.copyWith(resolved: saved.resolved ?? match.resolved),
      fromSync: fromSync,
    );
  }

  /// Resolving a match is the only way an assistant suggestion becomes a
  /// real link. Accept: the character joins the dream's elements (if not
  /// already there). Reject: a new profile is born instead, ready for the
  /// dreamer to fill in their own time.
  Future<DreamCharacter?> resolveMatch(
    CharacterMatch match,
    bool accepted,
  ) async {
    await saveMatch(match.copyWith(resolved: accepted));
    if (accepted) {
      final dream = await byId(match.dreamId);
      if (dream != null) {
        final profile = await character(match.candidateId);
        final alreadyThere = dream.ofKind(ElementKind.character).any(
          (e) =>
              e.id == match.candidateId ||
              normalize(e.name) == normalize(match.candidateName),
        );
        if (!alreadyThere && profile != null) {
          await save(
            dream.copyWith(
              elements: [
                ...dream.elements,
                DreamElement(
                  id: profile.id,
                  name: profile.name,
                  kind: ElementKind.character,
                ),
              ],
            ),
          );
        }
      }
      return null;
    }
    return newCharacter(match.candidateName);
  }

  /// Server processing results land here: fields the dreamer already set are
  /// NEVER overwritten (dreamer-first merge), and matches stay unresolved for
  /// one-tap review.
  Future<void> applyProcessing(
    Dream base,
    ProcessingResult result, {
    bool fromSync = false,
  }) async {
    final latest = await byId(base.id) ?? base;
    final edited = latest.userEditedFields.toSet();
    final emptyTitle =
        latest.title.trim().isEmpty ||
        latest.title == 'Без названия' ||
        latest.title == 'Untitled dream';

    final mergedTitle =
        (!edited.contains('title') &&
            emptyTitle &&
            result.suggestedTitle != null &&
            result.suggestedTitle!.trim().isNotEmpty)
        ? result.suggestedTitle!.trim()
        : latest.title;

    final mergedMood = edited.contains('mood')
        ? latest.mood
        : (latest.mood ?? result.mood);
    final mergedTheme = edited.contains('theme')
        ? latest.theme
        : (latest.theme ?? result.theme);
    final mergedType =
        (edited.contains('type') || latest.type != DreamType.normal)
        ? latest.type
        : (result.type ?? latest.type);
    final mergedLucidity = edited.contains('lucidity')
        ? latest.lucidity
        : (latest.lucidity ?? result.lucidity);
    final mergedVividness = edited.contains('vividness')
        ? latest.vividness
        : (latest.vividness ?? result.vividness);
    final mergedArtwork =
        (!edited.contains('artwork') &&
            result.artwork != null &&
            result.artwork!.trim().isNotEmpty)
        ? result.artwork!.trim()
        : latest.artwork;

    final existingNorm = {
      for (final e in latest.elements) '${e.kind.name}:${normalize(e.name)}',
    };
    final combinedElements = [
      ...latest.elements,
      for (final el in result.elements)
        if (!existingNorm.contains('${el.kind.name}:${normalize(el.name)}')) el,
    ];

    final merged = latest.copyWith(
      title: mergedTitle,
      description:
          (result.transcript != null &&
              result.transcript!.trim().isNotEmpty &&
              latest.description.trim().isEmpty)
          ? result.transcript!.trim()
          : latest.description,
      mood: mergedMood,
      type: mergedType,
      theme: mergedTheme,
      lucidity: mergedLucidity,
      vividness: mergedVividness,
      artwork: mergedArtwork,
      elements: combinedElements,
      interpretation: result.interpretation ?? latest.interpretation,
      aiSuggested: latest.aiSuggested || mergedMood != null || mergedTheme != null,
      clearLocalAudio: true,
      clearPendingJobId: true,
    );
    await save(merged, fromSync: fromSync);
    for (final match in result.matches) {
      await saveMatchPreservingVerdict(match, fromSync: fromSync);
    }
  }

  Future<void> setDreamStatus(
    String dreamId,
    ProcessingStatus status, {
    String? pendingJobId,
    bool clearPendingJobId = false,
    bool fromSync = false,
  }) async {
    final dream = await byId(dreamId);
    if (dream == null) return;
    await save(
      dream.copyWith(
        status: status,
        pendingJobId: pendingJobId,
        clearPendingJobId: clearPendingJobId,
      ),
      fromSync: fromSync,
    );
  }

  // --- Offline-first Sync Outbox & Pending Audio Uploads --------------------

  Future<void> _enqueueOutboxTx({
    required String entityType,
    required String entityId,
    required String operation,
    required Map<String, dynamic> payload,
  }) async {
    // Collapse multiple rapid edits to the same entity into one latest outbox row.
    await (db.delete(db.syncOutboxRows)..where(
          (t) => t.entityType.equals(entityType) & t.entityId.equals(entityId),
        ))
        .go();
    await db
        .into(db.syncOutboxRows)
        .insert(
          SyncOutboxRowsCompanion.insert(
            id: _uuid.v4(),
            entityType: entityType,
            entityId: entityId,
            operation: operation,
            payload: jsonEncode(payload),
            idempotencyKey: _uuid.v4(),
            createdAt: DateTime.now().toUtc(),
          ),
        );
  }

  Future<List<SyncOutboxRow>> dueOutboxEntries() async {
    final now = DateTime.now().toUtc();
    final rows = await (db.select(
      db.syncOutboxRows,
    )..orderBy([(t) => OrderingTerm.asc(t.createdAt)])).get();
    return rows
        .where((r) => r.nextRetryAt == null || !r.nextRetryAt!.isAfter(now))
        .toList();
  }

  Future<void> deleteOutboxEntries(List<String> ids) async {
    if (ids.isEmpty) return;
    await (db.delete(db.syncOutboxRows)..where((t) => t.id.isIn(ids))).go();
  }

  Future<void> markOutboxRetry(
    String id,
    int attempts,
    DateTime nextRetryAt,
    String error,
  ) => (db.update(db.syncOutboxRows)..where((t) => t.id.equals(id))).write(
    SyncOutboxRowsCompanion(
      attempts: Value(attempts),
      nextRetryAt: Value(nextRetryAt),
      lastError: Value(error),
    ),
  );

  Future<void> enqueueAudioUpload({
    required String dreamId,
    required String filePath,
    required String dreamDate,
    required String locale,
  }) async {
    await db
        .into(db.pendingUploadRows)
        .insertOnConflictUpdate(
          PendingUploadRowsCompanion.insert(
            dreamId: dreamId,
            filePath: filePath,
            dreamDate: dreamDate,
            locale: locale,
            createdAt: DateTime.now().toUtc(),
          ),
        );
    onMutationQueued?.call();
  }

  Future<List<PendingUploadRow>> dueAudioUploads() async {
    final now = DateTime.now().toUtc();
    final rows = await (db.select(
      db.pendingUploadRows,
    )..orderBy([(t) => OrderingTerm.asc(t.createdAt)])).get();
    return rows
        .where((r) => r.nextRetryAt == null || !r.nextRetryAt!.isAfter(now))
        .toList();
  }

  Future<void> removeAudioUpload(String dreamId) async {
    await (db.delete(
      db.pendingUploadRows,
    )..where((t) => t.dreamId.equals(dreamId))).go();
  }

  Future<void> markAudioUploadRetry(
    String dreamId,
    int attempts,
    DateTime nextRetryAt,
    String error,
  ) => (db.update(db.pendingUploadRows)
        ..where((t) => t.dreamId.equals(dreamId)))
      .write(
        PendingUploadRowsCompanion(
          attempts: Value(attempts),
          nextRetryAt: Value(nextRetryAt),
          lastError: Value(error),
        ),
      );

  Stream<int> watchPendingSyncCount() => db
      .customSelect(
        'SELECT (SELECT COUNT(*) FROM sync_outbox_rows) + (SELECT COUNT(*) FROM pending_upload_rows) AS total',
        readsFrom: {db.syncOutboxRows, db.pendingUploadRows},
      )
      .watchSingle()
      .map((row) => row.read<int>('total'));

  /// Queues all existing local (non-demo) entities when a guest first signs in.
  Future<void> enqueueAllLocalForInitialSync() async {
    final localDreams = (await all()).where((d) => !d.demo).toList();
    final localChars = await characters();
    final localMatches = await matches();
    final prefs = await db.select(db.preferences).get();

    await db.transaction(() async {
      for (final ch in localChars) {
        await _enqueueOutboxTx(
          entityType: 'character',
          entityId: ch.id,
          operation: 'upsert',
          payload: ch.toJson(),
        );
      }
      for (final d in localDreams) {
        await _enqueueOutboxTx(
          entityType: 'dream',
          entityId: d.id,
          operation: 'upsert',
          payload: d.toJson(forServer: true),
        );
      }
      for (final m in localMatches) {
        await _enqueueOutboxTx(
          entityType: 'match',
          entityId: '${m.dreamId}:${m.candidateId}',
          operation: 'upsert',
          payload: {
            ...m.toJson(),
            'updatedAt': DateTime.now().toUtc().toIso8601String(),
          },
        );
      }
      for (final p in prefs) {
        if (_syncablePrefs.contains(p.key)) {
          await _enqueueOutboxTx(
            entityType: 'preference',
            entityId: p.key,
            operation: 'upsert',
            payload: {
              'key': p.key,
              'value': p.value,
              'updatedAt': DateTime.now().toUtc().toIso8601String(),
            },
          );
        }
      }
    });
    onMutationQueued?.call();
  }

  /// Applies a `/v1/sync/pull` batch locally without re-enqueuing outbox mutations.
  Future<void> applyRemotePull(Map<String, dynamic> data) async {
    final rawElements =
        (data['elements'] as List? ?? const []).whereType<Map<String, dynamic>>();
    final rawChars = (data['characters'] as List? ?? const [])
        .whereType<Map<String, dynamic>>();
    final rawDreams =
        (data['dreams'] as List? ?? const []).whereType<Map<String, dynamic>>();
    final rawMatches =
        (data['matches'] as List? ?? const []).whereType<Map<String, dynamic>>();
    final rawPrefs = (data['preferences'] as List? ?? const [])
        .whereType<Map<String, dynamic>>();

    for (final e in rawElements) {
      final id = e['id'] as String?;
      if (id == null) continue;
      if (e['deletedAt'] != null) {
        await (db.delete(db.elementRows)..where((t) => t.id.equals(id))).go();
        continue;
      }
      final name = (e['name'] as String? ?? '').trim();
      final kind = e['kind'] as String? ?? 'symbol';
      if (name.isEmpty) continue;
      final norm = normalize(name);
      final conflict = await (db.select(
        db.elementRows,
      )..where((t) => t.normalized.equals(norm) & t.kind.equals(kind)))
          .getSingleOrNull();
      if (conflict != null && conflict.id != id) {
        // Local element (e.g. from demo seed) already owns this (normalized, kind).
        // Update its display name in place instead of tripping the UNIQUE constraint.
        await (db.update(
          db.elementRows,
        )..where((t) => t.id.equals(conflict.id))).write(
          ElementRowsCompanion(name: Value(name)),
        );
        continue;
      }
      await db
          .into(db.elementRows)
          .insertOnConflictUpdate(
            ElementRowsCompanion.insert(
              id: id,
              name: name,
              normalized: norm,
              kind: kind,
            ),
          );
    }

    for (final c in rawChars) {
      final id = c['id'] as String?;
      if (id == null) continue;
      if (c['deletedAt'] != null) {
        await deleteCharacter(id, fromSync: true);
        continue;
      }
      await saveCharacter(DreamCharacter.fromJson(c), fromSync: true);
    }

    for (final d in rawDreams) {
      final id = d['id'] as String?;
      if (id == null) continue;
      if (d['deletedAt'] != null) {
        await delete(id, fromSync: true);
        continue;
      }
      final remote = Dream.fromJson(d);
      final local = await byId(id);
      // Preserve local-only runtime pointers if still relevant
      final merged = local == null
          ? remote
          : remote.copyWith(
              localAudioPath:
                  remote.description.trim().isNotEmpty ? null : local.localAudioPath,
              clearLocalAudio: remote.description.trim().isNotEmpty,
              pendingJobId: remote.status == ProcessingStatus.done
                  ? null
                  : local.pendingJobId,
              clearPendingJobId: remote.status == ProcessingStatus.done,
              updatedAt: remote.updatedAt,
            );
      await save(merged, fromSync: true);
    }

    for (final m in rawMatches) {
      await saveMatchPreservingVerdict(
        CharacterMatch.fromJson(m),
        fromSync: true,
      );
    }

    for (final p in rawPrefs) {
      final k = p['key'] as String?;
      final v = p['value'] as String?;
      if (k != null && v != null && _syncablePrefs.contains(k)) {
        await setSetting(k, v, fromSync: true);
      }
    }
  }

  /// Clears all user data on account deletion.
  Future<void> wipeUserData() => db.transaction(() async {
    await db.delete(db.dreamLinks).go();
    await db.delete(db.dreamRows).go();
    await db.delete(db.elementRows).go();
    await db.delete(db.characterRows).go();
    await db.delete(db.matchRows).go();
    await db.delete(db.syncOutboxRows).go();
    await db.delete(db.pendingUploadRows).go();
    await removeSetting('draft');
    await removeSetting('syncCursor');
    await removeSetting('authUserJson');
    await removeSetting('userName');
    await removeSetting('userEmail');
  });
}

/// Result of AI processing (from server or local fallback).
class ProcessingResult {
  const ProcessingResult({
    required this.elements,
    this.transcript,
    this.suggestedTitle,
    this.mood,
    this.type,
    this.theme,
    this.lucidity,
    this.vividness,
    this.artwork,
    this.interpretation,
    this.matches = const [],
  });
  final String? transcript;
  final String? suggestedTitle;
  final Mood? mood;
  final DreamType? type;
  final DreamTheme? theme;
  final int? lucidity, vividness;
  final String? artwork;
  final DreamInterpretation? interpretation;
  final List<DreamElement> elements;
  final List<CharacterMatch> matches;
}
