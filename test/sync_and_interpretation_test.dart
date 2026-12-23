import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dreamspace/data/database.dart';
import 'package:dreamspace/data/repository.dart';
import 'package:dreamspace/models/character.dart';
import 'package:dreamspace/models/dream.dart';

void main() {
  test('Dreamer-first merge preserves manual fields and stores AI interpretation', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final repo = DreamRepository(db);

    final mom = await repo.newCharacter('Мама', relation: 'мама');
    final now = DateTime.now().toUtc();
    final dream = Dream(
      id: 'dream-1',
      title: '',
      description: 'Я шёл по стеклянной лестнице к морю и видел маму на перроне.',
      date: now,
      createdAt: now,
      updatedAt: now,
      mood: Mood.calm,
      lucidity: 50,
      userEditedFields: const ['mood', 'lucidity'],
    );
    await repo.save(dream);

    // Outbox should have queued both character and dream.
    final outbox = await repo.dueOutboxEntries();
    expect(outbox.length, 2);

    // Apply AI result trying to override mood/lucidity while supplying title/theme/interpretation.
    await repo.applyProcessing(
      dream,
      ProcessingResult(
        suggestedTitle: 'Стеклянная лестница к морю',
        mood: Mood.anxious,
        theme: DreamTheme.surreal,
        lucidity: 10,
        vividness: 80,
        artwork: 'cover:abc-123',
        interpretation: const DreamInterpretation(
          summary: 'Путь через хрупкий порог к новому этапу.',
          meaning: 'Лестница символизирует ясность перемен.',
          symbolMeanings: [
            SymbolMeaning(symbol: 'Лестница', meaning: 'Движение вперёд.'),
          ],
          characterRoles: [
            CharacterRole(
              name: 'Мама',
              roleInDream: 'Провожающая',
              meaning: 'Внутренняя опора.',
            ),
          ],
          reflectionQuestion: 'Какой новый шаг сейчас рядом?',
        ),
        elements: const [
          DreamElement(id: 'el-1', name: 'Лестница', kind: ElementKind.symbol),
          DreamElement(id: 'el-2', name: 'Море', kind: ElementKind.place),
        ],
        matches: [
          CharacterMatch(
            dreamId: 'dream-1',
            candidateId: mom.id,
            candidateName: mom.name,
            reason: 'Прямое совпадение по имени',
            confidence: 0.95,
          ),
        ],
      ),
    );

    final loaded = await repo.byId('dream-1');
    expect(loaded, isNotNull);
    expect(loaded!.title, 'Стеклянная лестница к морю');
    expect(loaded.mood, Mood.calm); // dreamer-first preserved!
    expect(loaded.lucidity, 50); // dreamer-first preserved!
    expect(loaded.theme, DreamTheme.surreal);
    expect(loaded.vividness, 80);
    expect(loaded.artwork, 'cover:abc-123');
    expect(loaded.hasServerCover, isTrue);
    expect(loaded.interpretation?.summary, 'Путь через хрупкий порог к новому этапу.');
    expect(loaded.interpretation?.symbolMeanings.length, 1);

    final pending = await repo.pendingMatches();
    expect(pending.length, 1);
    expect(pending.first.reason, 'Прямое совпадение по имени');

    await db.close();
  });

  test('Remote pull applies server dreams without re-queuing outbox', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final repo = DreamRepository(db);

    final now = DateTime.now().toUtc().toIso8601String();
    await repo.applyRemotePull({
      'dreams': [
        {
          'id': 'remote-dream-1',
          'title': 'Ночной поезд',
          'description': 'Поезд уходил в лавандовый туман.',
          'date': '2026-12-23',
          'createdAt': now,
          'updatedAt': now,
          'type': 'normal',
          'artwork': 'cover:train-99',
          'elements': [
            {'id': 'e1', 'name': 'Поезд', 'kind': 'symbol'},
          ],
          'interpretation': {
            'summary': 'Сон о переменах.',
            'meaning': 'Движение вперёд.',
            'symbolMeanings': [],
            'characterRoles': [],
          },
        },
      ],
      'preferences': [
        {'key': 'serverProcessing', 'value': 'true'},
      ],
    });

    final dreams = await repo.all();
    expect(dreams.length, 1);
    expect(dreams.first.title, 'Ночной поезд');
    expect(dreams.first.interpretation?.summary, 'Сон о переменах.');
    expect(await repo.dueOutboxEntries(), isEmpty);

    await db.close();
  });

  test('Remote pull handles server element colliding with local demo element (UNIQUE normalized, kind)', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final repo = DreamRepository(db);
    await repo.initialize(); // Seeds demo dreams including 'Часы' (demo-symbol-часы)

    final now = DateTime.now().toUtc().toIso8601String();
    await repo.applyRemotePull({
      'elements': [
        {
          'id': 'server-uuid-clock',
          'name': 'Часы',
          'kind': 'symbol',
          'updatedAt': now,
        },
        {
          'id': 'server-uuid-rabbits',
          'name': 'Зайцы',
          'kind': 'character',
          'updatedAt': now,
        },
      ],
      'dreams': [
        {
          'id': 'voice-dream-1',
          'title': 'Игра с большими зайцами',
          'description': 'Я бегал по полю с большими зайцами и смотрел на часы.',
          'date': '2026-12-23',
          'createdAt': now,
          'updatedAt': now,
          'type': 'normal',
          'status': 'done',
          'artwork': 'cover:cfcc0589-9f9a-48d5-b7de-b9fda431f40c',
          'elements': [
            {'id': 'server-uuid-clock', 'name': 'Часы', 'kind': 'symbol'},
            {'id': 'server-uuid-rabbits', 'name': 'Зайцы', 'kind': 'character'},
          ],
          'interpretation': {
            'summary': 'Лёгкий и живой сон о свободе и игре.',
            'meaning': 'Большие зайцы символизируют энергию и спонтанность.',
            'symbolMeanings': [
              {'symbol': 'Часы', 'meaning': 'Ощущение течения времени.'},
            ],
            'characterRoles': [],
          },
        },
      ],
    });

    final loaded = await repo.byId('voice-dream-1');
    expect(loaded, isNotNull);
    expect(loaded!.title, 'Игра с большими зайцами');
    expect(loaded.artwork, 'cover:cfcc0589-9f9a-48d5-b7de-b9fda431f40c');
    expect(loaded.interpretation?.summary, 'Лёгкий и живой сон о свободе и игре.');
    expect(loaded.elements.map((e) => e.name), containsAll(['Часы', 'Зайцы']));

    await db.close();
  });
}
