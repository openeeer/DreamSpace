import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/dream.dart';
import 'api_client.dart';
import 'auth_state.dart';
import 'providers.dart';

/// Stages reported by the server AI pipeline.
enum ProcessingStage {
  transcribe('Расшифровка', 'Transcribing'),
  analyze('Разбор смысла', 'Analyzing'),
  characters('Персонажи', 'Characters'),
  artwork('Обложка', 'Cover');

  const ProcessingStage(this.ru, this.en);
  final String ru, en;
  String label(bool english) => english ? en : ru;

  static ProcessingStage fromServer(String raw) {
    for (final s in values) {
      if (s.name == raw) return s;
    }
    return ProcessingStage.analyze;
  }
}

/// Live stage update consumed by `ProcessingScreen`.
class ProcessingJob {
  const ProcessingJob({
    required this.dreamId,
    required this.stage,
    required this.progress,
    this.failure,
  });
  final String dreamId;
  final ProcessingStage stage;

  /// 0..1 within the current stage.
  final double progress;
  final String? failure;
}

/// Coordinates real server AI processing (voice transcription -> deterministic
/// analysis & interpretation -> character distribution -> DreamSpace cover)
/// with SSE live streaming and automatic HTTP polling fallback for weak networks.
class DreamProcessingService {
  DreamProcessingService(this._ref);
  final Ref _ref;
  final _jobs = <String, StreamController<ProcessingJob>>{};

  bool get enabled =>
      _ref.read(settingsProvider)['serverProcessing'] != 'false';

  bool get canReachServer {
    final auth = _ref.read(authProvider);
    final api = _ref.read(apiClientProvider);
    return enabled && auth.isAuthenticated && api.isConfigured;
  }

  /// Starts or attaches to processing for a text dream.
  Stream<ProcessingJob> process(Dream dream) {
    final existing = _jobs[dream.id];
    if (existing != null) return existing.stream;
    final controller = StreamController<ProcessingJob>.broadcast();
    _jobs[dream.id] = controller;
    unawaited(_runText(dream, controller));
    return controller.stream;
  }

  /// Uploads a recorded `.m4a` voice file and tracks transcription + full AI pipeline.
  /// If offline or on weak signal, queues the audio safely in `PendingUploadRows`
  /// so nothing is ever lost.
  Stream<ProcessingJob> processAudio(Dream dream, String audioFilePath) {
    final existing = _jobs[dream.id];
    if (existing != null) return existing.stream;
    final controller = StreamController<ProcessingJob>.broadcast();
    _jobs[dream.id] = controller;
    unawaited(_runAudio(dream, audioFilePath, controller));
    return controller.stream;
  }

  /// Attaches to an already-created server job (e.g., started by SyncEngine).
  Stream<ProcessingJob> attachJob(String dreamId, String jobId) {
    final existing = _jobs[dreamId];
    if (existing != null) return existing.stream;
    final controller = StreamController<ProcessingJob>.broadcast();
    _jobs[dreamId] = controller;
    unawaited(_trackServerJob(dreamId, jobId, controller));
    return controller.stream;
  }

  Future<void> _runAudio(
    Dream dream,
    String audioFilePath,
    StreamController<ProcessingJob> controller,
  ) async {
    final repo = _ref.read(repositoryProvider);
    final api = _ref.read(apiClientProvider);
    final locale = _ref.read(englishProvider) ? 'en' : 'ru';

    try {
      if (!canReachServer) {
        await repo.enqueueAudioUpload(
          dreamId: dream.id,
          filePath: audioFilePath,
          dreamDate: dateKey(dream.date),
          locale: locale,
        );
        await repo.setDreamStatus(dream.id, ProcessingStatus.queued);
        controller.add(
          ProcessingJob(
            dreamId: dream.id,
            stage: ProcessingStage.transcribe,
            progress: 0,
            failure: 'offline',
          ),
        );
        return;
      }

      controller.add(
        ProcessingJob(
          dreamId: dream.id,
          stage: ProcessingStage.transcribe,
          progress: 0.08,
        ),
      );

      final job = await api.uploadDreamAudio(
        dreamId: dream.id,
        filePath: audioFilePath,
        dreamDate: dateKey(dream.date),
        locale: locale,
        onSendProgress: (sent, total) {
          if (total > 0 && !controller.isClosed) {
            controller.add(
              ProcessingJob(
                dreamId: dream.id,
                stage: ProcessingStage.transcribe,
                progress: (sent / total * 0.45).clamp(0.05, 0.45),
              ),
            );
          }
        },
      );

      // Upload succeeded -> remove local copy and track server job.
      await repo.removeAudioUpload(dream.id);
      try {
        final f = File(audioFilePath);
        if (await f.exists()) await f.delete();
      } catch (_) {}

      await repo.setDreamStatus(
        dream.id,
        ProcessingStatus.running,
        pendingJobId: job.id,
        fromSync: true,
      );
      await _trackServerJob(dream.id, job.id, controller, closeOnDone: false);
    } on ApiException catch (e) {
      if (e.isRetryable) {
        await repo.enqueueAudioUpload(
          dreamId: dream.id,
          filePath: audioFilePath,
          dreamDate: dateKey(dream.date),
          locale: locale,
        );
        await repo.setDreamStatus(dream.id, ProcessingStatus.queued);
        controller.add(
          ProcessingJob(
            dreamId: dream.id,
            stage: ProcessingStage.transcribe,
            progress: 0,
            failure: 'offline',
          ),
        );
      } else {
        await repo.setDreamStatus(dream.id, ProcessingStatus.failed);
        controller.add(
          ProcessingJob(
            dreamId: dream.id,
            stage: ProcessingStage.transcribe,
            progress: 0,
            failure: e.message,
          ),
        );
      }
    } catch (e) {
      await repo.setDreamStatus(dream.id, ProcessingStatus.failed);
      controller.add(
        ProcessingJob(
          dreamId: dream.id,
          stage: ProcessingStage.transcribe,
          progress: 0,
          failure: '$e',
        ),
      );
    } finally {
      await controller.close();
      _jobs.remove(dream.id);
    }
  }

  Future<void> _runText(
    Dream dream,
    StreamController<ProcessingJob> controller,
  ) async {
    final repo = _ref.read(repositoryProvider);
    final api = _ref.read(apiClientProvider);
    final locale = _ref.read(englishProvider) ? 'en' : 'ru';

    try {
      // If there's a pending local audio file for this dream, upload it instead.
      final fresh = await repo.byId(dream.id) ?? dream;
      if (fresh.localAudioPath != null &&
          await File(fresh.localAudioPath!).exists()) {
        await _runAudio(fresh, fresh.localAudioPath!, controller);
        return;
      }

      if (!canReachServer) {
        await repo.setDreamStatus(dream.id, ProcessingStatus.queued);
        controller.add(
          ProcessingJob(
            dreamId: dream.id,
            stage: ProcessingStage.analyze,
            progress: 0,
            failure: 'offline',
          ),
        );
        return;
      }

      // Reconnect if we already have an active server jobId.
      if (fresh.pendingJobId != null && fresh.pendingJobId!.isNotEmpty) {
        await _trackServerJob(
          dream.id,
          fresh.pendingJobId!,
          controller,
          closeOnDone: false,
        );
        return;
      }

      controller.add(
        ProcessingJob(
          dreamId: dream.id,
          stage: ProcessingStage.analyze,
          progress: 0.1,
        ),
      );

      // Push the latest local dream first so the server has its exact text & tags.
      final synced = await _ref.read(syncEngineProvider).syncNow();
      if (!synced) {
        await repo.setDreamStatus(dream.id, ProcessingStatus.queued);
        controller.add(
          ProcessingJob(
            dreamId: dream.id,
            stage: ProcessingStage.analyze,
            progress: 0,
            failure: 'offline',
          ),
        );
        return;
      }

      final job = await api.processDream(dreamId: dream.id, locale: locale);
      await repo.setDreamStatus(
        dream.id,
        ProcessingStatus.running,
        pendingJobId: job.id,
        fromSync: true,
      );
      await _trackServerJob(dream.id, job.id, controller, closeOnDone: false);
    } on ApiException catch (e) {
      if (e.isRetryable) {
        await repo.setDreamStatus(dream.id, ProcessingStatus.queued);
        controller.add(
          ProcessingJob(
            dreamId: dream.id,
            stage: ProcessingStage.analyze,
            progress: 0,
            failure: 'offline',
          ),
        );
      } else {
        await repo.setDreamStatus(dream.id, ProcessingStatus.failed);
        controller.add(
          ProcessingJob(
            dreamId: dream.id,
            stage: ProcessingStage.analyze,
            progress: 0,
            failure: e.message,
          ),
        );
      }
    } catch (e) {
      await repo.setDreamStatus(dream.id, ProcessingStatus.failed);
      controller.add(
        ProcessingJob(
          dreamId: dream.id,
          stage: ProcessingStage.analyze,
          progress: 0,
          failure: '$e',
        ),
      );
    } finally {
      if (!controller.isClosed) await controller.close();
      _jobs.remove(dream.id);
    }
  }

  Future<void> _trackServerJob(
    String dreamId,
    String jobId,
    StreamController<ProcessingJob> controller, {
    bool closeOnDone = true,
  }) async {
    final api = _ref.read(apiClientProvider);
    var terminal = false;

    try {
      // Primary channel: real-time SSE stream.
      try {
        await for (final ev in api.streamJobEvents(jobId)) {
          if (controller.isClosed) return;
          terminal = await _handleSnapshot(dreamId, ev, controller);
          if (terminal) return;
        }
      } catch (_) {
        // Weak connection dropped SSE -> fall through seamlessly to HTTP polling!
      }

      // Fallback channel: resilient HTTP polling every 2.5s up to ~3 minutes.
      for (var attempt = 0; attempt < 72 && !terminal; attempt++) {
        if (controller.isClosed) return;
        try {
          final snap = await api.getJob(jobId);
          terminal = await _handleSnapshot(dreamId, snap, controller);
          if (terminal) return;
        } on ApiException catch (e) {
          if (!e.isRetryable) {
            await _ref
                .read(repositoryProvider)
                .setDreamStatus(
                  dreamId,
                  ProcessingStatus.failed,
                  clearPendingJobId: true,
                );
            controller.add(
              ProcessingJob(
                dreamId: dreamId,
                stage: ProcessingStage.analyze,
                progress: 0,
                failure: e.message,
              ),
            );
            return;
          }
          // Network blip: surface calm offline state, keep retrying.
          controller.add(
            ProcessingJob(
              dreamId: dreamId,
              stage: ProcessingStage.analyze,
              progress: 0.5,
              failure: 'offline',
            ),
          );
        }
        await Future<void>.delayed(const Duration(milliseconds: 2500));
      }
    } finally {
      if (closeOnDone) {
        if (!controller.isClosed) await controller.close();
        _jobs.remove(dreamId);
      }
    }
  }

  Future<bool> _handleSnapshot(
    String dreamId,
    ServerJobSnapshot snap,
    StreamController<ProcessingJob> controller,
  ) async {
    final stage = ProcessingStage.fromServer(snap.stage);
    if (snap.status == 'done') {
      final repo = _ref.read(repositoryProvider);
      // Apply the finished dream payload from the job response immediately so
      // the user always sees the transcript, interpretation, and cover right away.
      if (snap.dreamJson != null) {
        try {
          final remoteDream = Dream.fromJson(snap.dreamJson!).copyWith(
            status: ProcessingStatus.done,
            clearLocalAudio: true,
            clearPendingJobId: true,
          );
          await repo.save(remoteDream, fromSync: true);
        } catch (_) {}
      }
      // Pull full delta (character matches, elements, updated sync cursor).
      try {
        await _ref.read(syncEngineProvider).syncNow();
      } catch (_) {}
      final updated = await repo.byId(dreamId);
      if (updated != null && updated.hasServerCover) {
        // Warm cover cache in background for instant rendering on DetailScreen.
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
      controller.add(
        ProcessingJob(
          dreamId: dreamId,
          stage: ProcessingStage.artwork,
          progress: 1.0,
        ),
      );
      return true;
    }

    if (snap.status == 'failed') {
      await _ref
          .read(repositoryProvider)
          .setDreamStatus(
            dreamId,
            ProcessingStatus.failed,
            clearPendingJobId: true,
            fromSync: true,
          );
      controller.add(
        ProcessingJob(
          dreamId: dreamId,
          stage: stage,
          progress: 0,
          failure: snap.error ?? 'failed',
        ),
      );
      return true;
    }

    controller.add(
      ProcessingJob(
        dreamId: dreamId,
        stage: stage,
        progress: snap.progress.clamp(0.0, 1.0),
      ),
    );
    return false;
  }

  void dispose() {
    for (final c in _jobs.values) {
      if (!c.isClosed) unawaited(c.close());
    }
    _jobs.clear();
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
