import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/dream.dart';
import 'api_client.dart';
import 'auth_state.dart';
import 'providers.dart';

/// Ordered stages of the real server AI pipeline.
/// `analyze` + `interpretation` run in parallel with `artwork` after text is ready.
enum ProcessingStepId {
  transcribe('Расшифровка голосовой записи', 'Transcribing voice recording'),
  analyze('Анализ содержания сна', 'Analyzing dream content'),
  interpretation(
    'Формирование названия и интерпретации',
    'Creating title & interpretation',
  ),
  artwork('Генерация изображения', 'Generating dream artwork'),
  save('Сохранение результатов', 'Saving results');

  const ProcessingStepId(this.ru, this.en);
  final String ru, en;
  String label(bool english) => english ? en : ru;

  static ProcessingStepId? tryParse(String raw) {
    for (final id in values) {
      if (id.name == raw) return id;
    }
    return null;
  }
}

enum StepStatus {
  pending,
  running,
  done,
  failed,
  skipped;

  static StepStatus parse(String? raw) {
    for (final s in values) {
      if (s.name == raw) return s;
    }
    return StepStatus.pending;
  }
}

class ProcessingStepState {
  const ProcessingStepState({
    required this.id,
    required this.status,
    this.error,
  });
  final ProcessingStepId id;
  final StepStatus status;
  final String? error;

  ProcessingStepState copyWith({StepStatus? status, String? error}) =>
      ProcessingStepState(
        id: id,
        status: status ?? this.status,
        error: error,
      );
}

/// Unified real-time processing state shared across ProcessingScreen,
/// HomeScreen, JournalScreen, and DetailScreen.
class DreamProcessingState {
  const DreamProcessingState({
    required this.dreamId,
    required this.isVoice,
    required this.steps,
    required this.status,
    this.jobId,
    this.offline = false,
    this.error,
  });

  final String dreamId;
  final String? jobId;
  final bool isVoice;
  final Map<ProcessingStepId, ProcessingStepState> steps;
  final ProcessingStatus status;
  final bool offline;
  final String? error;

  bool get isActive =>
      status == ProcessingStatus.queued || status == ProcessingStatus.running;
  bool get isDone => status == ProcessingStatus.done;
  bool get isFailed => status == ProcessingStatus.failed;
  bool get hasFailedStep =>
      steps.values.any((s) => s.status == StepStatus.failed);

  /// Steps visible to the user (transcribe is shown ONLY for voice dreams).
  List<ProcessingStepState> get visibleSteps => [
    for (final id in ProcessingStepId.values)
      if (id != ProcessingStepId.transcribe || isVoice)
        if ((steps[id]?.status ?? StepStatus.pending) != StepStatus.skipped)
          steps[id] ?? ProcessingStepState(id: id, status: StepStatus.pending),
  ];

  /// True while the dream's AI cover image has not finished generating yet.
  bool get isArtworkPending {
    final art = steps[ProcessingStepId.artwork]?.status;
    if (art == StepStatus.done || art == StepStatus.failed) return false;
    return isActive;
  }

  /// True while text analysis/interpretation is still running.
  bool get isTextPending {
    final interp = steps[ProcessingStepId.interpretation]?.status;
    if (interp == StepStatus.done || interp == StepStatus.failed) return false;
    return isActive;
  }

  /// Short human-friendly current status for dream cards on Home & Journal.
  String statusSummary(bool en) {
    if (offline) {
      return en ? 'Waiting for connection…' : 'Ждём подключения к сети…';
    }
    if (isFailed) {
      final failedStep = visibleSteps
          .where((s) => s.status == StepStatus.failed)
          .firstOrNull;
      if (failedStep?.error != null && failedStep!.error!.isNotEmpty) {
        return failedStep.error!;
      }
      return en ? 'Could not finish processing' : 'Не удалось завершить этап';
    }
    final transcribe = steps[ProcessingStepId.transcribe]?.status;
    final analyze = steps[ProcessingStepId.analyze]?.status;
    final interp = steps[ProcessingStepId.interpretation]?.status;
    final art = steps[ProcessingStepId.artwork]?.status;
    final save = steps[ProcessingStepId.save]?.status;

    if (isVoice && transcribe == StepStatus.running) {
      return en ? 'Transcribing recording…' : 'Расшифровываем запись…';
    }
    final textActive =
        analyze == StepStatus.running || interp == StepStatus.running;
    final artActive = art == StepStatus.running;
    if (textActive && artActive) {
      return en
          ? 'Analyzing dream & creating artwork…'
          : 'Анализируем сон и создаём образ…';
    }
    if (interp == StepStatus.running) {
      return en
          ? 'Crafting title & interpretation…'
          : 'Формируем название и смысл…';
    }
    if (analyze == StepStatus.running) {
      return en ? 'Analyzing dream…' : 'Анализируем сон…';
    }
    if (artActive) {
      return en ? 'Creating artwork…' : 'Создаём изображение…';
    }
    if (save == StepStatus.running) {
      return en ? 'Saving results…' : 'Сохраняем результаты…';
    }
    if (isVoice && transcribe == StepStatus.pending) {
      return en ? 'Preparing voice recording…' : 'Отправляем запись…';
    }
    return en ? 'Preparing analysis…' : 'Подготавливаем разбор…';
  }

  DreamProcessingState copyWith({
    String? jobId,
    bool? isVoice,
    Map<ProcessingStepId, ProcessingStepState>? steps,
    ProcessingStatus? status,
    bool? offline,
    String? error,
    bool clearError = false,
  }) => DreamProcessingState(
    dreamId: dreamId,
    jobId: jobId ?? this.jobId,
    isVoice: isVoice ?? this.isVoice,
    steps: steps ?? this.steps,
    status: status ?? this.status,
    offline: offline ?? this.offline,
    error: clearError ? null : (error ?? this.error),
  );

  static Map<ProcessingStepId, ProcessingStepState> initialSteps({
    required bool isVoice,
  }) => {
    ProcessingStepId.transcribe: ProcessingStepState(
      id: ProcessingStepId.transcribe,
      status: isVoice ? StepStatus.running : StepStatus.skipped,
    ),
    ProcessingStepId.analyze: ProcessingStepState(
      id: ProcessingStepId.analyze,
      status: isVoice ? StepStatus.pending : StepStatus.running,
    ),
    ProcessingStepId.interpretation: const ProcessingStepState(
      id: ProcessingStepId.interpretation,
      status: StepStatus.pending,
    ),
    ProcessingStepId.artwork: ProcessingStepState(
      id: ProcessingStepId.artwork,
      status: isVoice ? StepStatus.pending : StepStatus.running,
    ),
    ProcessingStepId.save: const ProcessingStepState(
      id: ProcessingStepId.save,
      status: StepStatus.pending,
    ),
  };

  factory DreamProcessingState.fromServerSnapshot(
    ServerJobSnapshot snap, {
    required bool fallbackVoice,
  }) {
    final voice = snap.kind == 'audio_full' || fallbackVoice;
    final map = <ProcessingStepId, ProcessingStepState>{};
    if (snap.steps.isNotEmpty) {
      for (final id in ProcessingStepId.values) {
        final raw = snap.steps[id.name];
        if (raw != null) {
          map[id] = ProcessingStepState(
            id: id,
            status: StepStatus.parse(raw['status'] as String?),
            error: raw['error'] as String?,
          );
        } else {
          map[id] = ProcessingStepState(
            id: id,
            status: id == ProcessingStepId.transcribe && !voice
                ? StepStatus.skipped
                : StepStatus.pending,
          );
        }
      }
    } else {
      map.addAll(initialSteps(isVoice: voice));
    }
    final status = switch (snap.status) {
      'done' => ProcessingStatus.done,
      'failed' => ProcessingStatus.failed,
      'running' => ProcessingStatus.running,
      _ => ProcessingStatus.queued,
    };
    return DreamProcessingState(
      dreamId: snap.dreamId,
      jobId: snap.id.isEmpty ? null : snap.id,
      isVoice: voice,
      steps: map,
      status: status,
      offline: false,
      error: snap.error,
    );
  }
}

/// Shared Riverpod store holding live processing state for every active/recent dream.
class DreamProcessingNotifier
    extends Notifier<Map<String, DreamProcessingState>> {
  @override
  Map<String, DreamProcessingState> build() => const {};

  void put(DreamProcessingState next) {
    state = {...state, next.dreamId: next};
  }

  void remove(String dreamId) {
    if (!state.containsKey(dreamId)) return;
    final copy = Map<String, DreamProcessingState>.from(state);
    copy.remove(dreamId);
    state = copy;
  }
}

final dreamProcessingMapProvider =
    NotifierProvider<DreamProcessingNotifier, Map<String, DreamProcessingState>>(
      DreamProcessingNotifier.new,
    );

final dreamProcessingStateProvider =
    Provider.family<DreamProcessingState?, String>(
      (ref, dreamId) => ref.watch(dreamProcessingMapProvider)[dreamId],
    );

/// Helper: true when the dream has not received an AI-generated title yet.
bool hasGeneratedTitle(Dream dream) {
  final t = dream.title.trim();
  if (t.isEmpty) return false;
  if (t == 'Без названия' || t == 'Untitled dream') return false;
  final legacy = RegExp(r'^(Сон|Dream) — \d{1,2} .+ \d{4}$');
  return !legacy.hasMatch(t);
}

/// Helper: true when a dream's artwork should show Skeleton Shimmer instead of
/// any bundled placeholder image.
bool isDreamArtworkLoading(Dream dream, DreamProcessingState? state) {
  if (dream.userEditedFields.contains('artwork')) return false;
  if (dream.hasServerCover) return false;
  if (state != null) {
    return state.isArtworkPending;
  }
  return dream.pendingProcessing;
}

/// Coordinates real server AI processing (voice transcription -> parallel
/// text analysis & DreamSpace artwork generation -> save) with SSE streaming,
/// automatic HTTP polling fallback, crash/restart recovery, and selective step retry.
class DreamProcessingService {
  DreamProcessingService(this._ref);
  final Ref _ref;
  final _activeTrackers = <String, Future<void>>{};

  bool get enabled =>
      _ref.read(settingsProvider)['serverProcessing'] != 'false';

  bool get canReachServer {
    final auth = _ref.read(authProvider);
    final api = _ref.read(apiClientProvider);
    return enabled && auth.isAuthenticated && api.isConfigured;
  }

  DreamProcessingNotifier get _store =>
      _ref.read(dreamProcessingMapProvider.notifier);

  /// Starts or resumes processing for a text dream without duplicating active work.
  Future<void> process(Dream dream) {
    final existing = _activeTrackers[dream.id];
    if (existing != null) return existing;
    final future = _runText(dream);
    _activeTrackers[dream.id] = future;
    future.whenComplete(() => _activeTrackers.remove(dream.id));
    return future;
  }

  /// Uploads a recorded `.m4a` voice file and tracks transcription + parallel pipeline.
  Future<void> processAudio(Dream dream, String audioFilePath) {
    final existing = _activeTrackers[dream.id];
    if (existing != null) return existing;
    final future = _runAudio(dream, audioFilePath);
    _activeTrackers[dream.id] = future;
    future.whenComplete(() => _activeTrackers.remove(dream.id));
    return future;
  }

  /// Attaches to an already-created server job without restarting anything.
  Future<void> attachJob(
    String dreamId,
    String jobId, {
    bool isVoice = false,
  }) {
    final existing = _activeTrackers[dreamId];
    if (existing != null) return existing;
    final future = _trackServerJob(dreamId, jobId, isVoice: isVoice);
    _activeTrackers[dreamId] = future;
    future.whenComplete(() => _activeTrackers.remove(dreamId));
    return future;
  }

  /// Retries ONLY the failed stage(s) on the server without re-running completed work.
  Future<void> retryFailed(Dream dream) {
    final existing = _activeTrackers[dream.id];
    if (existing != null) return existing;
    final future = _runRetryFailed(dream);
    _activeTrackers[dream.id] = future;
    future.whenComplete(() => _activeTrackers.remove(dream.id));
    return future;
  }

  /// Restores processing state for dreams that were queued/running/failed when
  /// the app was closed and reopened.
  Future<void> restoreActiveJobs() async {
    if (!canReachServer) return;
    final repo = _ref.read(repositoryProvider);
    final api = _ref.read(apiClientProvider);
    final dreams = await repo.all();
    for (final dream in dreams) {
      if (dream.demo) continue;
      if (_activeTrackers.containsKey(dream.id)) continue;
      final shouldInspect =
          dream.pendingProcessing ||
          dream.status == ProcessingStatus.failed ||
          (dream.pendingJobId != null && dream.pendingJobId!.isNotEmpty);
      if (!shouldInspect) continue;

      try {
        ServerJobSnapshot? snap;
        if (dream.pendingJobId != null && dream.pendingJobId!.isNotEmpty) {
          try {
            snap = await api.getJob(dream.pendingJobId!);
          } catch (_) {
            snap = await api.getLatestDreamJob(dream.id);
          }
        } else {
          snap = await api.getLatestDreamJob(dream.id);
        }

        if (snap == null) {
          // Never reached server yet (e.g. saved while offline) -> process now!
          if (dream.pendingProcessing) {
            unawaited(process(dream));
          }
          continue;
        }

        final state = DreamProcessingState.fromServerSnapshot(
          snap,
          fallbackVoice: dream.source == DreamSource.dictated,
        );
        _store.put(state);
        await _applyPartialDream(dream.id, snap);

        if (snap.status == 'done') {
          await _finalizeDone(dream.id, snap);
        } else if (snap.status == 'queued' || snap.status == 'running') {
          await repo.setDreamStatus(
            dream.id,
            ProcessingStatus.running,
            pendingJobId: snap.id,
            fromSync: true,
          );
          unawaited(
            attachJob(
              dream.id,
              snap.id,
              isVoice: dream.source == DreamSource.dictated,
            ),
          );
        } else if (snap.status == 'failed') {
          await repo.setDreamStatus(
            dream.id,
            ProcessingStatus.failed,
            pendingJobId: snap.id,
            fromSync: true,
          );
        }
      } catch (_) {
        // Offline or transient blip: keep local queued state until next sync.
      }
    }
  }

  Future<void> _runRetryFailed(Dream dream) async {
    final repo = _ref.read(repositoryProvider);
    final api = _ref.read(apiClientProvider);
    final isVoice = dream.source == DreamSource.dictated;

    // If audio file is still locally queued and wasn't transcribed yet, upload it.
    if (dream.localAudioPath != null &&
        await File(dream.localAudioPath!).exists()) {
      await _runAudio(dream, dream.localAudioPath!);
      return;
    }

    if (!canReachServer) {
      _setOffline(dream.id, isVoice: isVoice);
      return;
    }

    final current = _ref.read(dreamProcessingMapProvider)[dream.id];
    final jobId = current?.jobId ?? dream.pendingJobId;

    try {
      ServerJobSnapshot snap;
      if (jobId != null && jobId.isNotEmpty) {
        snap = await api.retryJob(jobId);
      } else {
        snap = await api.retryDreamFailed(dream.id);
      }
      _store.put(
        DreamProcessingState.fromServerSnapshot(snap, fallbackVoice: isVoice),
      );
      await repo.setDreamStatus(
        dream.id,
        ProcessingStatus.running,
        pendingJobId: snap.id,
        fromSync: true,
      );
      await _trackServerJob(dream.id, snap.id, isVoice: isVoice);
    } on ApiException catch (e) {
      if (e.statusCode == 404) {
        // No job on server yet -> kick off fresh processing.
        await _runText(dream);
        return;
      }
      if (e.isRetryable) {
        _setOffline(dream.id, isVoice: isVoice);
      } else {
        _store.put(
          (current ??
                  DreamProcessingState(
                    dreamId: dream.id,
                    isVoice: isVoice,
                    steps: DreamProcessingState.initialSteps(isVoice: isVoice),
                    status: ProcessingStatus.failed,
                  ))
              .copyWith(status: ProcessingStatus.failed, error: e.message),
        );
      }
    } catch (_) {
      _setOffline(dream.id, isVoice: isVoice);
    }
  }

  Future<void> _runAudio(Dream dream, String audioFilePath) async {
    final repo = _ref.read(repositoryProvider);
    final api = _ref.read(apiClientProvider);
    final locale = _ref.read(englishProvider) ? 'en' : 'ru';

    _store.put(
      DreamProcessingState(
        dreamId: dream.id,
        isVoice: true,
        steps: DreamProcessingState.initialSteps(isVoice: true),
        status: ProcessingStatus.running,
      ),
    );

    try {
      if (!canReachServer) {
        await repo.enqueueAudioUpload(
          dreamId: dream.id,
          filePath: audioFilePath,
          dreamDate: dateKey(dream.date),
          locale: locale,
        );
        await repo.setDreamStatus(dream.id, ProcessingStatus.queued);
        _setOffline(dream.id, isVoice: true);
        return;
      }

      final job = await api.uploadDreamAudio(
        dreamId: dream.id,
        filePath: audioFilePath,
        dreamDate: dateKey(dream.date),
        locale: locale,
      );

      await repo.removeAudioUpload(dream.id);
      try {
        final f = File(audioFilePath);
        if (await f.exists()) await f.delete();
      } catch (_) {}

      _store.put(
        DreamProcessingState.fromServerSnapshot(job, fallbackVoice: true),
      );
      await repo.setDreamStatus(
        dream.id,
        ProcessingStatus.running,
        pendingJobId: job.id,
        fromSync: true,
      );
      await _trackServerJob(dream.id, job.id, isVoice: true);
    } on ApiException catch (e) {
      if (e.isRetryable) {
        await repo.enqueueAudioUpload(
          dreamId: dream.id,
          filePath: audioFilePath,
          dreamDate: dateKey(dream.date),
          locale: locale,
        );
        await repo.setDreamStatus(dream.id, ProcessingStatus.queued);
        _setOffline(dream.id, isVoice: true);
      } else {
        await repo.setDreamStatus(dream.id, ProcessingStatus.failed);
        _setStepFailure(dream.id, true, ProcessingStepId.transcribe, e.message);
      }
    } catch (e) {
      await repo.setDreamStatus(dream.id, ProcessingStatus.failed);
      _setStepFailure(dream.id, true, ProcessingStepId.transcribe, '$e');
    }
  }

  Future<void> _runText(Dream dream) async {
    final repo = _ref.read(repositoryProvider);
    final api = _ref.read(apiClientProvider);
    final locale = _ref.read(englishProvider) ? 'en' : 'ru';

    final fresh = await repo.byId(dream.id) ?? dream;
    final isVoice = fresh.source == DreamSource.dictated;

    if (fresh.localAudioPath != null &&
        await File(fresh.localAudioPath!).exists()) {
      await _runAudio(fresh, fresh.localAudioPath!);
      return;
    }

    _store.put(
      DreamProcessingState(
        dreamId: dream.id,
        jobId: fresh.pendingJobId,
        isVoice: isVoice,
        steps: DreamProcessingState.initialSteps(isVoice: isVoice),
        status: ProcessingStatus.running,
      ),
    );

    try {
      if (!canReachServer) {
        await repo.setDreamStatus(dream.id, ProcessingStatus.queued);
        _setOffline(dream.id, isVoice: isVoice);
        return;
      }

      if (fresh.pendingJobId != null && fresh.pendingJobId!.isNotEmpty) {
        await _trackServerJob(
          dream.id,
          fresh.pendingJobId!,
          isVoice: isVoice,
        );
        return;
      }

      // Push the dream first so the server has the exact text & bedtime tags.
      final synced = await _ref.read(syncEngineProvider).syncNow();
      if (!synced) {
        await repo.setDreamStatus(dream.id, ProcessingStatus.queued);
        _setOffline(dream.id, isVoice: isVoice);
        return;
      }

      final job = await api.processDream(dreamId: dream.id, locale: locale);
      _store.put(
        DreamProcessingState.fromServerSnapshot(job, fallbackVoice: isVoice),
      );
      await repo.setDreamStatus(
        dream.id,
        ProcessingStatus.running,
        pendingJobId: job.id,
        fromSync: true,
      );
      await _trackServerJob(dream.id, job.id, isVoice: isVoice);
    } on ApiException catch (e) {
      if (e.isRetryable) {
        await repo.setDreamStatus(dream.id, ProcessingStatus.queued);
        _setOffline(dream.id, isVoice: isVoice);
      } else {
        await repo.setDreamStatus(dream.id, ProcessingStatus.failed);
        _setStepFailure(dream.id, isVoice, ProcessingStepId.analyze, e.message);
      }
    } catch (e) {
      await repo.setDreamStatus(dream.id, ProcessingStatus.failed);
      _setStepFailure(dream.id, isVoice, ProcessingStepId.analyze, '$e');
    }
  }

  Future<void> _trackServerJob(
    String dreamId,
    String jobId, {
    required bool isVoice,
  }) async {
    final api = _ref.read(apiClientProvider);
    var terminal = false;

    // Primary channel: real-time SSE stream.
    try {
      await for (final ev in api.streamJobEvents(jobId)) {
        terminal = await _handleSnapshot(dreamId, ev, isVoice: isVoice);
        if (terminal) return;
      }
    } catch (_) {
      // Weak connection dropped SSE -> seamlessly fall back to HTTP polling.
    }

    // Fallback channel: resilient HTTP polling every 2s up to ~3 minutes.
    for (var attempt = 0; attempt < 90 && !terminal; attempt++) {
      try {
        final snap = await api.getJob(jobId);
        terminal = await _handleSnapshot(dreamId, snap, isVoice: isVoice);
        if (terminal) return;
      } on ApiException catch (e) {
        if (!e.isRetryable) {
          await _ref
              .read(repositoryProvider)
              .setDreamStatus(
                dreamId,
                ProcessingStatus.failed,
                pendingJobId: jobId,
                fromSync: true,
              );
          _setStepFailure(
            dreamId,
            isVoice,
            ProcessingStepId.analyze,
            e.message,
          );
          return;
        }
        final cur = _ref.read(dreamProcessingMapProvider)[dreamId];
        if (cur != null) {
          _store.put(cur.copyWith(offline: true));
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 2000));
    }
  }

  Future<bool> _handleSnapshot(
    String dreamId,
    ServerJobSnapshot snap, {
    required bool isVoice,
  }) async {
    final nextState = DreamProcessingState.fromServerSnapshot(
      snap,
      fallbackVoice: isVoice,
    );
    _store.put(nextState);

    // Apply partial dream data IMMEDIATELY as soon as title/interpretation or
    // artwork arrives — even while the other parallel branch is still running!
    await _applyPartialDream(dreamId, snap);

    if (snap.status == 'done') {
      await _finalizeDone(dreamId, snap);
      return true;
    }

    if (snap.status == 'failed') {
      await _ref
          .read(repositoryProvider)
          .setDreamStatus(
            dreamId,
            ProcessingStatus.failed,
            pendingJobId: snap.id.isEmpty ? null : snap.id,
            fromSync: true,
          );
      return true;
    }

    return false;
  }

  Future<void> _applyPartialDream(
    String dreamId,
    ServerJobSnapshot snap,
  ) async {
    if (snap.dreamJson == null) return;
    final repo = _ref.read(repositoryProvider);
    try {
      final parsed = Dream.fromJson(snap.dreamJson!);
      final isFinished = snap.status == 'done';
      final merged = parsed.copyWith(
        status: isFinished
            ? ProcessingStatus.done
            : snap.status == 'failed'
            ? ProcessingStatus.failed
            : ProcessingStatus.running,
        pendingJobId: isFinished ? null : (snap.id.isEmpty ? null : snap.id),
        clearPendingJobId: isFinished,
        clearLocalAudio: parsed.description.trim().isNotEmpty,
      );
      await repo.save(merged, fromSync: true);
      if (merged.hasServerCover) {
        unawaited(
          _ref.read(coverCacheProvider).resolve(merged.artwork, thumb: true),
        );
        unawaited(
          _ref.read(coverCacheProvider).resolve(merged.artwork, thumb: false),
        );
      }
    } catch (_) {}
  }

  Future<void> _finalizeDone(String dreamId, ServerJobSnapshot snap) async {
    final repo = _ref.read(repositoryProvider);
    try {
      await _ref.read(syncEngineProvider).syncNow();
    } catch (_) {}
    final updated = await repo.byId(dreamId);
    if (updated != null && updated.hasServerCover) {
      unawaited(
        _ref.read(coverCacheProvider).resolve(updated.artwork, thumb: true),
      );
      unawaited(
        _ref.read(coverCacheProvider).resolve(updated.artwork, thumb: false),
      );
    }
    await repo.setDreamStatus(
      dreamId,
      ProcessingStatus.done,
      clearPendingJobId: true,
      fromSync: true,
    );
  }

  void _setOffline(String dreamId, {required bool isVoice}) {
    final cur = _ref.read(dreamProcessingMapProvider)[dreamId];
    _store.put(
      (cur ??
              DreamProcessingState(
                dreamId: dreamId,
                isVoice: isVoice,
                steps: DreamProcessingState.initialSteps(isVoice: isVoice),
                status: ProcessingStatus.queued,
              ))
          .copyWith(status: ProcessingStatus.queued, offline: true),
    );
  }

  void _setStepFailure(
    String dreamId,
    bool isVoice,
    ProcessingStepId stepId,
    String message,
  ) {
    final cur = _ref.read(dreamProcessingMapProvider)[dreamId];
    final steps = Map<ProcessingStepId, ProcessingStepState>.from(
      cur?.steps ?? DreamProcessingState.initialSteps(isVoice: isVoice),
    );
    steps[stepId] = ProcessingStepState(
      id: stepId,
      status: StepStatus.failed,
      error: message,
    );
    _store.put(
      DreamProcessingState(
        dreamId: dreamId,
        jobId: cur?.jobId,
        isVoice: isVoice,
        steps: steps,
        status: ProcessingStatus.failed,
        offline: false,
        error: message,
      ),
    );
  }

  void dispose() {
    _activeTrackers.clear();
  }
}

final processingServiceProvider = Provider<DreamProcessingService>((ref) {
  final service = DreamProcessingService(ref);
  ref.onDispose(service.dispose);
  return service;
});

/// Character co-appearance: which characters share dreams, how often.
/// Computed from links — no extra storage, grows with the journal.
Map<(String, String), int> characterCoAppearance(List<Dream> dreams) {
  final counts = <(String, String), int>{};
  for (final dream in dreams) {
    final names = [
      for (final e in dream.ofKind(ElementKind.character)) e.id,
    ]..sort();
    for (var i = 0; i < names.length; i++) {
      for (var j = i + 1; j < names.length; j++) {
        final key = (names[i], names[j]);
        counts[key] = (counts[key] ?? 0) + 1;
      }
    }
  }
  return counts;
}
