import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'api_client.dart';
import 'api_config.dart';
import 'cover_cache.dart';
import 'processing.dart';
import 'providers.dart';
import 'sync_engine.dart';

enum AuthMode { guest, authenticated }

class AuthState {
  const AuthState({
    this.mode = AuthMode.guest,
    this.user,
    this.serverUrl = '',
    this.busy = false,
  });
  final AuthMode mode;
  final AuthUser? user;
  final String serverUrl;
  final bool busy;

  bool get isAuthenticated => mode == AuthMode.authenticated && user != null;
  bool get isServerConfigured => serverUrl.trim().isNotEmpty;

  AuthState copyWith({
    AuthMode? mode,
    AuthUser? user,
    bool clearUser = false,
    String? serverUrl,
    bool? busy,
  }) => AuthState(
    mode: mode ?? this.mode,
    user: clearUser ? null : (user ?? this.user),
    serverUrl: serverUrl ?? this.serverUrl,
    busy: busy ?? this.busy,
  );
}

final tokenStoreProvider = Provider<TokenStore>((ref) => SecureTokenStore());

final apiClientProvider = Provider<DreamApiClient>((ref) {
  final settings = ref.read(settingsProvider);
  final savedUrl = settings['apiBaseUrl'] ?? '';
  final url = savedUrl.trim().isNotEmpty ? savedUrl : ApiConfig.defaultBaseUrl;
  return DreamApiClient(
    baseUrl: url,
    tokenStore: ref.watch(tokenStoreProvider),
    onSessionExpired: () {
      ref.read(authProvider.notifier).handleSessionExpired();
    },
  );
});

final coverCacheProvider = Provider<CoverCache>(
  (ref) => CoverCache(ref.watch(apiClientProvider)),
);

final syncEngineProvider = Provider<SyncEngine>((ref) {
  final engine = SyncEngine(
    repo: ref.watch(repositoryProvider),
    api: ref.watch(apiClientProvider),
    isAuthenticated: () => ref.read(authProvider).isAuthenticated,
    onJobStarted: (dreamId, jobId) {
      ref.read(processingServiceProvider).attachJob(dreamId, jobId, isVoice: true);
    },
    onRemoteSettingsChanged: () async {
      final repo = ref.read(repositoryProvider);
      final rows = await repo.db.select(repo.db.preferences).get();
      ref.read(settingsProvider.notifier).load({
        for (final r in rows) r.key: r.value,
      });
    },
  );
  engine.start();
  ref.onDispose(engine.dispose);
  return engine;
});

final syncStatusProvider = StreamProvider<SyncStatus>((ref) async* {
  final engine = ref.watch(syncEngineProvider);
  yield engine.status;
  yield* engine.stream;
});

final authProvider = NotifierProvider<AuthController, AuthState>(
  AuthController.new,
);

class AuthController extends Notifier<AuthState> {
  @override
  AuthState build() {
    final settings = ref.read(settingsProvider);
    final url = _resolveUrl(settings['apiBaseUrl']);
    final cachedUser = _parseCachedUser(settings['authUserJson']);
    return AuthState(
      mode: cachedUser != null ? AuthMode.authenticated : AuthMode.guest,
      user: cachedUser,
      serverUrl: url,
    );
  }

  String _resolveUrl(String? saved) {
    if (saved != null && saved.trim().isNotEmpty) {
      return ApiConfig.normalizeBaseUrl(saved);
    }
    return ApiConfig.normalizeBaseUrl(ApiConfig.defaultBaseUrl);
  }

  AuthUser? _parseCachedUser(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      return AuthUser.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  /// Called once after app launch (non-blocking): verifies stored Keychain tokens
  /// and triggers background sync when online.
  Future<void> bootstrap() async {
    final api = ref.read(apiClientProvider);
    final url = state.serverUrl;
    if (url.isNotEmpty && api.baseUrl != url) {
      api.setBaseUrl(url);
    }
    final refresh = await ref.read(tokenStoreProvider).readRefreshToken();
    if (refresh == null || refresh.isEmpty) {
      if (state.isAuthenticated) {
        state = state.copyWith(mode: AuthMode.guest, clearUser: true);
      }
      return;
    }
    if (api.isConfigured) {
      unawaited(_refreshProfileAndSync());
    }
  }

  Future<void> _refreshProfileAndSync() async {
    try {
      final me = await ref.read(apiClientProvider).getMe();
      await _persistUser(me);
    } catch (_) {
      // Offline or weak signal: keep cached user & proceed.
    }
    await ref.read(syncEngineProvider).syncNow();
    unawaited(ref.read(processingServiceProvider).restoreActiveJobs());
  }

  Future<void> setServerUrl(String url) async {
    final clean = ApiConfig.normalizeBaseUrl(url);
    ref.read(apiClientProvider).setBaseUrl(clean);
    await ref.read(settingsProvider.notifier).set('apiBaseUrl', clean);
    state = state.copyWith(serverUrl: clean);
  }

  Future<void> register({
    required String email,
    required String password,
    required String displayName,
    String? serverUrlOverride,
  }) async {
    if (serverUrlOverride != null && serverUrlOverride.trim().isNotEmpty) {
      await setServerUrl(serverUrlOverride);
    }
    state = state.copyWith(busy: true);
    try {
      final locale = ref.read(englishProvider) ? 'en' : 'ru';
      final result = await ref
          .read(apiClientProvider)
          .register(
            email: email,
            password: password,
            displayName: displayName,
            locale: locale,
          );
      await _completeSignIn(result.user);
    } finally {
      state = state.copyWith(busy: false);
    }
  }

  Future<void> login({
    required String email,
    required String password,
    String? serverUrlOverride,
  }) async {
    if (serverUrlOverride != null && serverUrlOverride.trim().isNotEmpty) {
      await setServerUrl(serverUrlOverride);
    }
    state = state.copyWith(busy: true);
    try {
      final result = await ref
          .read(apiClientProvider)
          .login(email: email, password: password);
      await _completeSignIn(result.user);
    } finally {
      state = state.copyWith(busy: false);
    }
  }

  Future<void> skipForNow() async {
    await ref.read(settingsProvider.notifier).set('authSkipped', 'true');
  }

  Future<void> updateDisplayName(String displayName) async {
    final clean = displayName.trim();
    if (clean.isEmpty) return;
    await ref.read(settingsProvider.notifier).set('userName', clean);
    final current = state.user;
    if (current != null) {
      final optimistic = AuthUser(
        id: current.id,
        email: current.email,
        displayName: clean,
        locale: current.locale,
        createdAt: current.createdAt,
        updatedAt: DateTime.now().toUtc(),
      );
      await _persistUser(optimistic);
      if (ref.read(apiClientProvider).isConfigured) {
        try {
          final remote = await ref
              .read(apiClientProvider)
              .updateProfile(displayName: clean);
          await _persistUser(remote);
        } catch (_) {}
      }
    }
  }

  Future<void> logout() async {
    state = state.copyWith(busy: true);
    try {
      await ref.read(apiClientProvider).logout();
      final repo = ref.read(repositoryProvider);
      await repo.removeSetting('authUserJson');
      await repo.removeSetting('syncCursor');
      final rows = await repo.db.select(repo.db.preferences).get();
      ref.read(settingsProvider.notifier).load({
        for (final r in rows) r.key: r.value,
      });
      state = state.copyWith(mode: AuthMode.guest, clearUser: true);
    } finally {
      state = state.copyWith(busy: false);
    }
  }

  Future<void> deleteAccount() async {
    state = state.copyWith(busy: true);
    try {
      await ref.read(apiClientProvider).deleteAccount();
      await ref.read(repositoryProvider).wipeUserData();
      await ref.read(coverCacheProvider).clearAll();
      final repo = ref.read(repositoryProvider);
      final rows = await repo.db.select(repo.db.preferences).get();
      ref.read(settingsProvider.notifier).load({
        for (final r in rows) r.key: r.value,
      });
      state = state.copyWith(mode: AuthMode.guest, clearUser: true);
    } finally {
      state = state.copyWith(busy: false);
    }
  }

  void handleSessionExpired() {
    state = state.copyWith(mode: AuthMode.guest, clearUser: true);
  }

  Future<void> _completeSignIn(AuthUser user) async {
    await _persistUser(user);
    final repo = ref.read(repositoryProvider);
    await repo.setSetting('authSkipped', 'false', fromSync: true);
    // Queue any local non-demo dreams/characters created before signing in.
    await repo.enqueueAllLocalForInitialSync();
    await ref.read(syncEngineProvider).syncNow();
  }

  Future<void> _persistUser(AuthUser user) async {
    final repo = ref.read(repositoryProvider);
    await repo.setSetting(
      'authUserJson',
      jsonEncode(user.toJson()),
      fromSync: true,
    );
    await repo.setSetting(
      'joined',
      user.createdAt.toIso8601String(),
      fromSync: true,
    );
    if (user.displayName.isNotEmpty) {
      await repo.setSetting('userName', user.displayName, fromSync: true);
    }
    await repo.setSetting('userEmail', user.email, fromSync: true);
    final rows = await repo.db.select(repo.db.preferences).get();
    ref.read(settingsProvider.notifier).load({
      for (final r in rows) r.key: r.value,
    });
    state = state.copyWith(mode: AuthMode.authenticated, user: user);
  }
}
