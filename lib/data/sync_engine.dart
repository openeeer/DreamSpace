import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:uuid/uuid.dart';

import '../models/dream.dart';
import 'api_client.dart';
import 'repository.dart';

class SyncStatus {
  const SyncStatus({
    this.syncing = false,
    this.online = true,
    this.pendingCount = 0,
    this.lastSyncedAt,
    this.lastError,
  });
  final bool syncing;
  final bool online;
  final int pendingCount;
  final DateTime? lastSyncedAt;
  final String? lastError;

  SyncStatus copyWith({
    bool? syncing,
    bool? online,
    int? pendingCount,
    DateTime? lastSyncedAt,
    String? lastError,
    bool clearError = false,
  }) => SyncStatus(
    syncing: syncing ?? this.syncing,
    online: online ?? this.online,
    pendingCount: pendingCount ?? this.pendingCount,
    lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
    lastError: clearError ? null : (lastError ?? this.lastError),
  );
}

/// Offline-first bidirectional sync engine built for weak connections.
/// - Drains `SyncOutboxRows` in batches with Idempotency-Key & exponential backoff.
/// - Uploads queued voice dictation `.m4a` files once connectivity returns.
/// - Pulls remote deltas (`since=<cursor>`) including AI interpretations, character
///   matches, and generated cover IDs.
class SyncEngine with WidgetsBindingObserver {
  SyncEngine({
    required this.repo,
    required this.api,
    required this.isAuthenticated,
    this.onJobStarted,
    this.onRemoteSettingsChanged,
  });

  final DreamRepository repo;
  final DreamApiClient api;
  final bool Function() isAuthenticated;
  final void Function(String dreamId, String jobId)? onJobStarted;
  final Future<void> Function()? onRemoteSettingsChanged;

  final _statusController = StreamController<SyncStatus>.broadcast();
  SyncStatus _status = const SyncStatus();
  StreamSubscription<List<ConnectivityResult>>? _connSub;
  StreamSubscription<int>? _countSub;
  Timer? _debounce;
  Timer? _periodic;
  bool _running = false;
  bool _started = false;
  static const _uuid = Uuid();

  SyncStatus get status => _status;
  Stream<SyncStatus> get stream => _statusController.stream;

  void start() {
    if (_started) return;
    _started = true;
    repo.onMutationQueued = scheduleSync;

    try {
      WidgetsBinding.instance.addObserver(this);
    } catch (_) {}

    _countSub = repo.watchPendingSyncCount().listen((count) {
      _emit(_status.copyWith(pendingCount: count));
    });

    final inFlutterTest =
        !kIsWeb && Platform.environment.containsKey('FLUTTER_TEST');
    if (!inFlutterTest) {
      try {
        _connSub = Connectivity().onConnectivityChanged.listen((results) {
          final online = results.any((r) => r != ConnectivityResult.none);
          final wasOffline = !_status.online;
          _emit(_status.copyWith(online: online));
          if (online && (wasOffline || _status.pendingCount > 0)) {
            scheduleSync(immediate: true);
          }
        }, onError: (_) {});
      } catch (_) {}

      _periodic = Timer.periodic(const Duration(seconds: 90), (_) {
        if (isAuthenticated() && api.isConfigured && _status.online) {
          syncNow();
        }
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        isAuthenticated() &&
        api.isConfigured) {
      scheduleSync(immediate: true);
    }
  }

  void scheduleSync({bool immediate = false}) {
    if (!isAuthenticated() || !api.isConfigured) return;
    _debounce?.cancel();
    if (immediate) {
      unawaited(syncNow());
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 900), () {
      unawaited(syncNow());
    });
  }

  Future<bool> syncNow() async {
    if (_running || !isAuthenticated() || !api.isConfigured) return false;
    _running = true;
    _emit(_status.copyWith(syncing: true, clearError: true));
    try {
      await _drainOutbox();
      await _drainAudioUploads();
      await _pullDeltas();
      _emit(
        _status.copyWith(
          syncing: false,
          online: true,
          lastSyncedAt: DateTime.now(),
          clearError: true,
        ),
      );
      return true;
    } on ApiException catch (e) {
      _emit(
        _status.copyWith(
          syncing: false,
          online: !e.isNetworkError,
          lastError: e.message,
        ),
      );
      return false;
    } catch (e) {
      _emit(_status.copyWith(syncing: false, lastError: '$e'));
      return false;
    } finally {
      _running = false;
    }
  }

  Future<void> _drainOutbox() async {
    final entries = await repo.dueOutboxEntries();
    if (entries.isEmpty) return;

    final dreamsPayload = <Map<String, dynamic>>[];
    final elementsPayload = <Map<String, dynamic>>[];
    final charsPayload = <Map<String, dynamic>>[];
    final matchesPayload = <Map<String, dynamic>>[];
    final prefsPayload = <Map<String, dynamic>>[];

    for (final row in entries) {
      final map = jsonDecode(row.payload) as Map<String, dynamic>;
      switch (row.entityType) {
        case 'dream':
          dreamsPayload.add(map);
        case 'element':
          elementsPayload.add(map);
        case 'character':
          charsPayload.add(map);
        case 'match':
          matchesPayload.add(map);
        case 'preference':
          prefsPayload.add(map);
      }
    }

    final batchKey = entries.length == 1
        ? entries.first.idempotencyKey
        : _uuid.v5(
            Namespace.url.value,
            entries.map((e) => e.idempotencyKey).join('|'),
          );

    try {
      await api.syncPush(
        {
          if (dreamsPayload.isNotEmpty) 'dreams': dreamsPayload,
          if (elementsPayload.isNotEmpty) 'elements': elementsPayload,
          if (charsPayload.isNotEmpty) 'characters': charsPayload,
          if (matchesPayload.isNotEmpty) 'matches': matchesPayload,
          if (prefsPayload.isNotEmpty) 'preferences': prefsPayload,
        },
        idempotencyKey: batchKey,
      );
      await repo.deleteOutboxEntries([for (final e in entries) e.id]);
    } on ApiException catch (e) {
      if (e.isRetryable) {
        final now = DateTime.now().toUtc();
        for (final row in entries) {
          final nextAttempt = row.attempts + 1;
          await repo.markOutboxRetry(
            row.id,
            nextAttempt,
            now.add(_backoffDuration(nextAttempt)),
            e.message,
          );
        }
      }
      rethrow;
    }
  }

  Future<void> _drainAudioUploads() async {
    final uploads = await repo.dueAudioUploads();
    for (final item in uploads) {
      final file = File(item.filePath);
      if (!await file.exists()) {
        await repo.removeAudioUpload(item.dreamId);
        continue;
      }
      try {
        final job = await api.uploadDreamAudio(
          dreamId: item.dreamId,
          filePath: item.filePath,
          dreamDate: item.dreamDate,
          locale: item.locale,
        );
        await repo.removeAudioUpload(item.dreamId);
        try {
          await file.delete();
        } catch (_) {}
        await repo.setDreamStatus(
          item.dreamId,
          ProcessingStatus.running,
          pendingJobId: job.id,
          fromSync: true,
        );
        onJobStarted?.call(item.dreamId, job.id);
      } on ApiException catch (e) {
        if (e.isRetryable) {
          final nextAttempt = item.attempts + 1;
          await repo.markAudioUploadRetry(
            item.dreamId,
            nextAttempt,
            DateTime.now().toUtc().add(_backoffDuration(nextAttempt)),
            e.message,
          );
          rethrow;
        }
        await repo.setDreamStatus(
          item.dreamId,
          ProcessingStatus.failed,
          fromSync: true,
        );
        await repo.removeAudioUpload(item.dreamId);
      }
    }
  }

  Future<void> _pullDeltas() async {
    var cursor = int.tryParse(await repo.setting('syncCursor') ?? '0') ?? 0;
    var hasMore = true;
    var safety = 0;
    var changedPrefs = false;

    while (hasMore && safety < 20) {
      safety++;
      final data = await api.syncPull(since: cursor, limit: 200);
      final prefs = data['preferences'] as List? ?? const [];
      if (prefs.isNotEmpty) changedPrefs = true;

      await repo.applyRemotePull(data);
      final serverVer = (data['serverSyncVersion'] as num?)?.toInt() ?? cursor;
      if (serverVer > cursor) {
        cursor = serverVer;
        await repo.setSetting('syncCursor', '$cursor', fromSync: true);
      }
      hasMore = data['hasMore'] as bool? ?? false;
    }

    if (changedPrefs) {
      await onRemoteSettingsChanged?.call();
    }
  }

  Duration _backoffDuration(int attempt) {
    final seconds = math.min(120, math.pow(2, attempt).toInt() + 1);
    return Duration(seconds: seconds);
  }

  void _emit(SyncStatus next) {
    _status = next;
    if (!_statusController.isClosed) {
      _statusController.add(next);
    }
  }

  void dispose() {
    _debounce?.cancel();
    _periodic?.cancel();
    _connSub?.cancel();
    _countSub?.cancel();
    try {
      WidgetsBinding.instance.removeObserver(this);
    } catch (_) {}
    _statusController.close();
  }
}
