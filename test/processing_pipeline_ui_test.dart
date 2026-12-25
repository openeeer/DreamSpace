import 'package:drift/native.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'package:dreamspace/core/design.dart';
import 'package:dreamspace/data/database.dart';
import 'package:dreamspace/data/processing.dart';
import 'package:dreamspace/data/providers.dart';
import 'package:dreamspace/data/repository.dart';
import 'package:dreamspace/features/dreams/journal_components.dart';
import 'package:dreamspace/features/dreams/processing_screen.dart';
import 'package:dreamspace/models/dream.dart';

void main() {
  setUpAll(() => initializeDateFormatting('ru'));
  test('DreamProcessingState hides transcribe for typed dreams and shows parallel status', () {
    final typedState = DreamProcessingState(
      dreamId: 'd1',
      isVoice: false,
      status: ProcessingStatus.running,
      steps: {
        ProcessingStepId.transcribe: const ProcessingStepState(
          id: ProcessingStepId.transcribe,
          status: StepStatus.skipped,
        ),
        ProcessingStepId.analyze: const ProcessingStepState(
          id: ProcessingStepId.analyze,
          status: StepStatus.running,
        ),
        ProcessingStepId.interpretation: const ProcessingStepState(
          id: ProcessingStepId.interpretation,
          status: StepStatus.pending,
        ),
        ProcessingStepId.artwork: const ProcessingStepState(
          id: ProcessingStepId.artwork,
          status: StepStatus.running,
        ),
        ProcessingStepId.save: const ProcessingStepState(
          id: ProcessingStepId.save,
          status: StepStatus.pending,
        ),
      },
    );

    expect(
      typedState.visibleSteps.map((s) => s.id),
      [
        ProcessingStepId.analyze,
        ProcessingStepId.interpretation,
        ProcessingStepId.artwork,
        ProcessingStepId.save,
      ],
    );
    expect(typedState.isArtworkPending, isTrue);
    expect(typedState.statusSummary(false), 'Анализируем сон и создаём образ…');

    final voiceState = DreamProcessingState(
      dreamId: 'd2',
      isVoice: true,
      status: ProcessingStatus.running,
      steps: DreamProcessingState.initialSteps(isVoice: true),
    );
    expect(voiceState.visibleSteps.first.id, ProcessingStepId.transcribe);
    expect(voiceState.statusSummary(false), 'Расшифровываем запись…');
  });

  testWidgets('Processing dream card shows Processing title, spinner, stage hint, Shimmer, then updates title immediately when ready', (tester) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final repo = DreamRepository(db);
    final now = DateTime.now().toUtc();
    final dream = Dream(
      id: 'proc-card-1',
      title: '',
      description: '',
      date: now,
      createdAt: now,
      updatedAt: now,
      source: DreamSource.dictated,
      status: ProcessingStatus.running,
    );
    await tester.runAsync(() => repo.save(dream, fromSync: true));

    final container = ProviderContainer(
      overrides: [repositoryProvider.overrideWithValue(repo)],
    );
    container.read(settingsProvider.notifier).load({
      'language': 'ru',
      'animations': 'reduced',
    });
    container.read(dreamProcessingMapProvider.notifier).put(
      DreamProcessingState(
        dreamId: dream.id,
        isVoice: true,
        status: ProcessingStatus.running,
        steps: DreamProcessingState.initialSteps(isVoice: true),
      ),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: dreamTheme(),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 390,
                child: DreamJournalCard(dream: dream, en: false),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Обрабатывается…'), findsOneWidget);
    expect(find.text('Расшифровываем запись…'), findsOneWidget);
    expect(find.byType(CupertinoActivityIndicator), findsOneWidget);
    expect(find.byType(DreamArtworkShimmer), findsOneWidget);
    // Old duplicate chip must not appear
    expect(find.text('Обрабатывается'), findsNothing);

    // Simulate text analysis finishing while artwork is still generating
    final withTitle = dream.copyWith(
      title: 'Стеклянный маяк',
      description: 'Я видел маяк посреди ночного моря.',
      status: ProcessingStatus.running,
    );
    container.read(dreamProcessingMapProvider.notifier).put(
      DreamProcessingState(
        dreamId: dream.id,
        isVoice: true,
        status: ProcessingStatus.running,
        steps: {
          ProcessingStepId.transcribe: const ProcessingStepState(
            id: ProcessingStepId.transcribe,
            status: StepStatus.done,
          ),
          ProcessingStepId.analyze: const ProcessingStepState(
            id: ProcessingStepId.analyze,
            status: StepStatus.done,
          ),
          ProcessingStepId.interpretation: const ProcessingStepState(
            id: ProcessingStepId.interpretation,
            status: StepStatus.done,
          ),
          ProcessingStepId.artwork: const ProcessingStepState(
            id: ProcessingStepId.artwork,
            status: StepStatus.running,
          ),
          ProcessingStepId.save: const ProcessingStepState(
            id: ProcessingStepId.save,
            status: StepStatus.pending,
          ),
        },
      ),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: dreamTheme(),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 390,
                child: DreamJournalCard(dream: withTitle, en: false),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    // Title appears immediately while shimmer and artwork stage continue!
    expect(find.text('Стеклянный маяк'), findsOneWidget);
    expect(find.text('Создаём изображение…'), findsOneWidget);
    expect(find.byType(DreamArtworkShimmer), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.runAsync(db.close);
  });

  testWidgets('ProcessingScreen hides voice transcription for manual dreams and shows retry button on step failure', (tester) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final repo = DreamRepository(db);
    final now = DateTime.now().toUtc();
    final dream = Dream(
      id: 'typed-fail-1',
      title: 'Ночной вокзал',
      description: 'Я шёл по пустому вокзалу.',
      date: now,
      createdAt: now,
      updatedAt: now,
      source: DreamSource.typed,
      status: ProcessingStatus.failed,
    );
    await tester.runAsync(() => repo.save(dream, fromSync: true));

    final container = ProviderContainer(
      overrides: [repositoryProvider.overrideWithValue(repo)],
    );
    container.read(settingsProvider.notifier).load({
      'language': 'ru',
      'animations': 'reduced',
    });
    container.read(dreamProcessingMapProvider.notifier).put(
      DreamProcessingState(
        dreamId: dream.id,
        isVoice: false,
        status: ProcessingStatus.failed,
        steps: {
          ProcessingStepId.transcribe: const ProcessingStepState(
            id: ProcessingStepId.transcribe,
            status: StepStatus.skipped,
          ),
          ProcessingStepId.analyze: const ProcessingStepState(
            id: ProcessingStepId.analyze,
            status: StepStatus.done,
          ),
          ProcessingStepId.interpretation: const ProcessingStepState(
            id: ProcessingStepId.interpretation,
            status: StepStatus.done,
          ),
          ProcessingStepId.artwork: const ProcessingStepState(
            id: ProcessingStepId.artwork,
            status: StepStatus.failed,
            error: 'Не удалось создать изображение. Можно повторить только генерацию обложки.',
          ),
          ProcessingStepId.save: const ProcessingStepState(
            id: ProcessingStepId.save,
            status: StepStatus.pending,
          ),
        },
      ),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: dreamTheme(),
          home: ProcessingScreen(dreamId: dream.id),
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 60)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('Расшифровка голосовой записи'), findsNothing);
    expect(find.text('Анализ содержания сна'), findsOneWidget);
    expect(find.text('Формирование названия и интерпретации'), findsOneWidget);
    expect(find.text('Генерация изображения'), findsOneWidget);
    expect(find.text('Сохранение результатов'), findsOneWidget);
    expect(find.text('Повторить неудавшийся этап'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.runAsync(db.close);
  });
}
