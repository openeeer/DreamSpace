import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

part 'database.g.dart';

class DreamRows extends Table {
  TextColumn get id => text()();
  TextColumn get payload => text()();
  TextColumn get date => text()();
  DateTimeColumn get created => dateTime()();
  @override
  Set<Column> get primaryKey => {id};
}

class ElementRows extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get normalized => text()();
  TextColumn get kind => text()();
  @override
  Set<Column> get primaryKey => {id};
  @override
  List<Set<Column>> get uniqueKeys => [
    {normalized, kind},
  ];
}

class DreamLinks extends Table {
  TextColumn get dreamId =>
      text().references(DreamRows, #id, onDelete: KeyAction.cascade)();
  TextColumn get elementId =>
      text().references(ElementRows, #id, onDelete: KeyAction.cascade)();
  @override
  Set<Column> get primaryKey => {dreamId, elementId};
}

class Preferences extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();
  @override
  Set<Column> get primaryKey => {key};
}

class CharacterRows extends Table {
  TextColumn get id => text()();
  TextColumn get payload => text()();
  DateTimeColumn get created => dateTime()();
  @override
  Set<Column> get primaryKey => {id};
}

class MatchRows extends Table {
  TextColumn get dreamId => text()();
  TextColumn get candidateId => text()();
  TextColumn get payload => text()();
  @override
  Set<Column> get primaryKey => {dreamId, candidateId};
}

/// Persistent offline-first mutation queue drained to `/v1/sync/push`.
class SyncOutboxRows extends Table {
  TextColumn get id => text()();
  TextColumn get entityType => text()();
  TextColumn get entityId => text()();
  TextColumn get operation => text()();
  TextColumn get payload => text()();
  TextColumn get idempotencyKey => text()();
  IntColumn get attempts => integer().withDefault(const Constant(0))();
  DateTimeColumn get nextRetryAt => dateTime().nullable()();
  TextColumn get lastError => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  @override
  Set<Column> get primaryKey => {id};
}

/// Pending voice dictation `.m4a` recordings waiting for upload on weak network.
class PendingUploadRows extends Table {
  TextColumn get dreamId => text()();
  TextColumn get filePath => text()();
  TextColumn get dreamDate => text()();
  TextColumn get locale => text()();
  IntColumn get attempts => integer().withDefault(const Constant(0))();
  DateTimeColumn get nextRetryAt => dateTime().nullable()();
  TextColumn get lastError => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  @override
  Set<Column> get primaryKey => {dreamId};
}

@DriftDatabase(
  tables: [
    DreamRows,
    ElementRows,
    DreamLinks,
    Preferences,
    CharacterRows,
    MatchRows,
    SyncOutboxRows,
    PendingUploadRows,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase() : super(driftDatabase(name: 'dreamspace'));
  AppDatabase.forTesting(super.executor);
  @override
  int get schemaVersion => 3;
  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) => m.createAll(),
    onUpgrade: (m, from, to) async {
      if (from < 2) {
        await m.createTable(characterRows);
        await m.createTable(matchRows);
      }
      if (from < 3) {
        await m.createTable(syncOutboxRows);
        await m.createTable(pendingUploadRows);
      }
    },
    beforeOpen: (_) async {
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );
}
