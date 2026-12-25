import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Abstract secure token store (Keychain on iOS, in-memory fallback for tests).
abstract class TokenStore {
  Future<String?> readAccessToken();
  Future<String?> readRefreshToken();
  Future<void> writeTokens({
    required String accessToken,
    required String refreshToken,
  });
  Future<void> clear();
}

class SecureTokenStore implements TokenStore {
  SecureTokenStore([FlutterSecureStorage? storage])
    : _storage =
          storage ??
          const FlutterSecureStorage(
            iOptions: IOSOptions(
              accessibility: KeychainAccessibility.first_unlock_this_device,
            ),
          );

  final FlutterSecureStorage _storage;
  static const _kAccess = 'dreamspace_access_token';
  static const _kRefresh = 'dreamspace_refresh_token';

  @override
  Future<String?> readAccessToken() async {
    try {
      return await _storage.read(key: _kAccess);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<String?> readRefreshToken() async {
    try {
      return await _storage.read(key: _kRefresh);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> writeTokens({
    required String accessToken,
    required String refreshToken,
  }) async {
    await _storage.write(key: _kAccess, value: accessToken);
    await _storage.write(key: _kRefresh, value: refreshToken);
  }

  @override
  Future<void> clear() async {
    try {
      await _storage.delete(key: _kAccess);
      await _storage.delete(key: _kRefresh);
    } catch (_) {}
  }
}

class MemoryTokenStore implements TokenStore {
  String? _access;
  String? _refresh;

  @override
  Future<String?> readAccessToken() async => _access;
  @override
  Future<String?> readRefreshToken() async => _refresh;
  @override
  Future<void> writeTokens({
    required String accessToken,
    required String refreshToken,
  }) async {
    _access = accessToken;
    _refresh = refreshToken;
  }

  @override
  Future<void> clear() async {
    _access = null;
    _refresh = null;
  }
}

class ApiException implements Exception {
  const ApiException({
    required this.message,
    this.code,
    this.statusCode,
    this.isNetworkError = false,
  });
  final String message;
  final String? code;
  final int? statusCode;
  final bool isNetworkError;

  bool get isAuthFatal =>
      statusCode == 401 &&
      (code == 'invalid_refresh_token' || code == 'invalid_credentials');

  bool get isRetryable =>
      isNetworkError ||
      statusCode == 408 ||
      statusCode == 429 ||
      (statusCode != null && statusCode! >= 500);

  @override
  String toString() => 'ApiException($statusCode, $code): $message';
}

class AuthUser {
  const AuthUser({
    required this.id,
    required this.email,
    required this.displayName,
    required this.locale,
    required this.createdAt,
    required this.updatedAt,
  });
  final String id, email, displayName, locale;
  final DateTime createdAt, updatedAt;

  Map<String, dynamic> toJson() => {
    'id': id,
    'email': email,
    'displayName': displayName,
    'locale': locale,
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
  };

  factory AuthUser.fromJson(Map<String, dynamic> j) => AuthUser(
    id: j['id'] as String? ?? '',
    email: j['email'] as String? ?? '',
    displayName: j['displayName'] as String? ?? '',
    locale: j['locale'] as String? ?? 'ru',
    createdAt:
        DateTime.tryParse(j['createdAt'] as String? ?? '') ?? DateTime.now().toUtc(),
    updatedAt:
        DateTime.tryParse(j['updatedAt'] as String? ?? '') ?? DateTime.now().toUtc(),
  );
}

class AuthTokenResult {
  const AuthTokenResult({
    required this.accessToken,
    required this.refreshToken,
    required this.user,
  });
  final String accessToken, refreshToken;
  final AuthUser user;
}

class ServerJobSnapshot {
  const ServerJobSnapshot({
    required this.id,
    required this.dreamId,
    required this.kind,
    required this.stage,
    required this.progress,
    required this.status,
    this.steps = const {},
    this.error,
    this.dreamJson,
  });
  final String id, dreamId, kind, stage, status;
  final double progress;
  final Map<String, Map<String, dynamic>> steps;
  final String? error;
  final Map<String, dynamic>? dreamJson;

  factory ServerJobSnapshot.fromJson(Map<String, dynamic> j) {
    final rawSteps = j['steps'];
    final parsedSteps = <String, Map<String, dynamic>>{};
    if (rawSteps is Map) {
      for (final entry in rawSteps.entries) {
        if (entry.value is Map) {
          parsedSteps[entry.key.toString()] = Map<String, dynamic>.from(
            entry.value as Map,
          );
        }
      }
    }
    return ServerJobSnapshot(
      id: (j['id'] ?? j['jobId']) as String? ?? '',
      dreamId: j['dreamId'] as String? ?? '',
      kind: j['kind'] as String? ?? 'text_full',
      stage: j['stage'] as String? ?? 'analyze',
      progress: (j['progress'] as num?)?.toDouble() ?? 0,
      status: j['status'] as String? ?? 'queued',
      steps: parsedSteps,
      error: j['error'] as String?,
      dreamJson: j['dream'] is Map<String, dynamic>
          ? j['dream'] as Map<String, dynamic>
          : null,
    );
  }
}

class CoverDownload {
  const CoverDownload({required this.bytes, this.etag});
  final Uint8List bytes;
  final String? etag;
}

/// Resilient HTTP client for the Go DreamSpace backend.
/// Built for weak mobile connections: tight connect timeouts, gzip compression,
/// single-flight JWT refresh, multipart voice uploads, and SSE streaming.
class DreamApiClient {
  DreamApiClient({
    required String baseUrl,
    required this.tokenStore,
    this.onSessionExpired,
    Dio? dio,
  }) : _baseUrl = _clean(baseUrl) {
    _dio =
        dio ??
        Dio(
          BaseOptions(
            baseUrl: _baseUrl,
            connectTimeout: const Duration(seconds: 10),
            receiveTimeout: const Duration(seconds: 25),
            sendTimeout: const Duration(seconds: 60),
            headers: const {
              'Accept': 'application/json',
              'Accept-Encoding': 'gzip',
            },
          ),
        );
    _dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          if (options.extra['skipAuth'] != true) {
            final token = await tokenStore.readAccessToken();
            if (token != null && token.isNotEmpty) {
              options.headers['Authorization'] = 'Bearer $token';
            }
          }
          handler.next(options);
        },
        onError: (err, handler) async {
          final status = err.response?.statusCode;
          final alreadyRetried = err.requestOptions.extra['retried'] == true;
          final skipAuth = err.requestOptions.extra['skipAuth'] == true;
          if (status == 401 && !alreadyRetried && !skipAuth) {
            final refreshed = await _refreshSingleFlight();
            if (refreshed) {
              final token = await tokenStore.readAccessToken();
              final retryOpts = err.requestOptions;
              retryOpts.extra['retried'] = true;
              if (token != null) {
                retryOpts.headers['Authorization'] = 'Bearer $token';
              }
              try {
                final response = await _dio.fetch<dynamic>(retryOpts);
                handler.resolve(response);
                return;
              } on DioException catch (retryErr) {
                handler.next(retryErr);
                return;
              }
            }
          }
          handler.next(err);
        },
      ),
    );
  }

  String _baseUrl;
  final TokenStore tokenStore;
  final VoidCallback? onSessionExpired;
  late final Dio _dio;
  Completer<bool>? _refreshing;

  String get baseUrl => _baseUrl;
  bool get isConfigured => _baseUrl.isNotEmpty;

  void setBaseUrl(String url) {
    _baseUrl = _clean(url);
    _dio.options.baseUrl = _baseUrl;
  }

  static String _clean(String url) {
    final t = url.trim();
    return t.endsWith('/') ? t.substring(0, t.length - 1) : t;
  }

  void _requireConfigured() {
    if (!isConfigured) {
      throw const ApiException(
        message: 'Server URL is not configured',
        code: 'server_not_configured',
        isNetworkError: true,
      );
    }
  }

  Future<bool> _refreshSingleFlight() async {
    if (_refreshing != null) return _refreshing!.future;
    final completer = Completer<bool>();
    _refreshing = completer;
    try {
      final refresh = await tokenStore.readRefreshToken();
      if (refresh == null || refresh.isEmpty || !isConfigured) {
        completer.complete(false);
        return false;
      }
      final resp = await _dio.post<Map<String, dynamic>>(
        '/v1/auth/refresh',
        data: {'refreshToken': refresh, 'deviceName': _deviceLabel()},
        options: Options(extra: const {'skipAuth': true}),
      );
      final data = resp.data;
      if (data == null ||
          data['accessToken'] == null ||
          data['refreshToken'] == null) {
        completer.complete(false);
        return false;
      }
      await tokenStore.writeTokens(
        accessToken: data['accessToken'] as String,
        refreshToken: data['refreshToken'] as String,
      );
      completer.complete(true);
      return true;
    } on DioException catch (e) {
      // Only wipe session on explicit 401 from server; weak network keeps local session!
      if (e.response?.statusCode == 401) {
        await tokenStore.clear();
        onSessionExpired?.call();
      }
      completer.complete(false);
      return false;
    } catch (_) {
      completer.complete(false);
      return false;
    } finally {
      _refreshing = null;
    }
  }

  Future<AuthTokenResult> register({
    required String email,
    required String password,
    required String displayName,
    required String locale,
  }) => _guard(() async {
    _requireConfigured();
    final resp = await _dio.post<Map<String, dynamic>>(
      '/v1/auth/register',
      data: {
        'email': email.trim(),
        'password': password,
        'displayName': displayName.trim(),
        'locale': locale,
        'deviceName': _deviceLabel(),
      },
      options: Options(extra: const {'skipAuth': true}),
    );
    return _parseTokenResponse(resp.data!);
  });

  Future<AuthTokenResult> login({
    required String email,
    required String password,
  }) => _guard(() async {
    _requireConfigured();
    final resp = await _dio.post<Map<String, dynamic>>(
      '/v1/auth/login',
      data: {
        'email': email.trim(),
        'password': password,
        'deviceName': _deviceLabel(),
      },
      options: Options(extra: const {'skipAuth': true}),
    );
    return _parseTokenResponse(resp.data!);
  });

  Future<void> logout() async {
    try {
      final refresh = await tokenStore.readRefreshToken();
      if (refresh != null && refresh.isNotEmpty && isConfigured) {
        await _dio.post<dynamic>(
          '/v1/auth/logout',
          data: {'refreshToken': refresh},
          options: Options(
            extra: const {'skipAuth': true},
            sendTimeout: const Duration(seconds: 6),
            receiveTimeout: const Duration(seconds: 6),
          ),
        );
      }
    } catch (_) {
      // Always complete local logout even offline.
    } finally {
      await tokenStore.clear();
    }
  }

  Future<AuthUser> getMe() => _guard(() async {
    _requireConfigured();
    final resp = await _dio.get<Map<String, dynamic>>('/v1/me');
    return AuthUser.fromJson(resp.data!);
  });

  Future<AuthUser> updateProfile({String? displayName, String? locale}) =>
      _guard(() async {
        _requireConfigured();
        final resp = await _dio.patch<Map<String, dynamic>>(
          '/v1/me',
          data: {
            if (displayName != null) 'displayName': displayName.trim(),
            'locale': ?locale,
          },
        );
        return AuthUser.fromJson(resp.data!);
      });

  Future<void> deleteAccount() => _guard(() async {
    _requireConfigured();
    await _dio.delete<dynamic>('/v1/account');
    await tokenStore.clear();
  });

  Future<Map<String, dynamic>> syncPush(
    Map<String, dynamic> payload, {
    required String idempotencyKey,
  }) => _guard(() async {
    _requireConfigured();
    final resp = await _dio.post<Map<String, dynamic>>(
      '/v1/sync/push',
      data: payload,
      options: Options(headers: {'Idempotency-Key': idempotencyKey}),
    );
    return resp.data ?? const {};
  });

  Future<Map<String, dynamic>> syncPull({
    required int since,
    int limit = 200,
  }) => _guard(() async {
    _requireConfigured();
    final resp = await _dio.get<Map<String, dynamic>>(
      '/v1/sync/pull',
      queryParameters: {'since': since, 'limit': limit},
    );
    return resp.data ?? const {};
  });

  Future<ServerJobSnapshot> uploadDreamAudio({
    required String dreamId,
    required String filePath,
    required String dreamDate,
    required String locale,
    ProgressCallback? onSendProgress,
  }) => _guard(() async {
    _requireConfigured();
    final form = FormData.fromMap({
      'audio': await MultipartFile.fromFile(
        filePath,
        filename: 'dream_$dreamId.m4a',
      ),
      'date': dreamDate,
      'locale': locale,
    });
    final resp = await _dio.post<Map<String, dynamic>>(
      '/v1/dreams/$dreamId/audio',
      data: form,
      onSendProgress: onSendProgress,
      options: Options(
        sendTimeout: const Duration(seconds: 90),
        receiveTimeout: const Duration(seconds: 30),
      ),
    );
    return ServerJobSnapshot.fromJson(resp.data!);
  });

  Future<ServerJobSnapshot> processDream({
    required String dreamId,
    required String locale,
  }) => _guard(() async {
    _requireConfigured();
    final resp = await _dio.post<Map<String, dynamic>>(
      '/v1/dreams/$dreamId/process',
      data: {'locale': locale},
    );
    return ServerJobSnapshot.fromJson(resp.data!);
  });

  Future<ServerJobSnapshot> getJob(String jobId) => _guard(() async {
    _requireConfigured();
    final resp = await _dio.get<Map<String, dynamic>>('/v1/jobs/$jobId');
    return ServerJobSnapshot.fromJson(resp.data!);
  });

  Future<ServerJobSnapshot?> getLatestDreamJob(String dreamId) async {
    try {
      return await _guard(() async {
        _requireConfigured();
        final resp = await _dio.get<Map<String, dynamic>>(
          '/v1/dreams/$dreamId/job',
        );
        return ServerJobSnapshot.fromJson(resp.data!);
      });
    } on ApiException catch (e) {
      if (e.statusCode == 404) return null;
      rethrow;
    }
  }

  Future<ServerJobSnapshot> retryJob(String jobId) => _guard(() async {
    _requireConfigured();
    final resp = await _dio.post<Map<String, dynamic>>('/v1/jobs/$jobId/retry');
    return ServerJobSnapshot.fromJson(resp.data!);
  });

  Future<ServerJobSnapshot> retryDreamFailed(String dreamId) => _guard(() async {
    _requireConfigured();
    final resp = await _dio.post<Map<String, dynamic>>(
      '/v1/dreams/$dreamId/retry-failed',
    );
    return ServerJobSnapshot.fromJson(resp.data!);
  });

  /// Streams Server-Sent Events from `/v1/jobs/{jobId}/events`.
  Stream<ServerJobSnapshot> streamJobEvents(String jobId) async* {
    _requireConfigured();
    final resp = await _dio.get<ResponseBody>(
      '/v1/jobs/$jobId/events',
      options: Options(
        responseType: ResponseType.stream,
        receiveTimeout: const Duration(minutes: 5),
        headers: const {'Accept': 'text/event-stream'},
      ),
    );
    final stream = resp.data?.stream;
    if (stream == null) return;

    var buffer = '';
    await for (final chunk in stream) {
      buffer += utf8.decode(chunk, allowMalformed: true);
      while (buffer.contains('\n\n')) {
        final idx = buffer.indexOf('\n\n');
        final frame = buffer.substring(0, idx);
        buffer = buffer.substring(idx + 2);
        for (final line in frame.split('\n')) {
          if (line.startsWith('data:')) {
            final raw = line.substring(5).trim();
            if (raw.isEmpty) continue;
            try {
              final decoded = jsonDecode(raw) as Map<String, dynamic>;
              yield ServerJobSnapshot.fromJson(decoded);
            } catch (_) {}
          }
        }
      }
    }
  }

  Future<CoverDownload?> downloadCover(
    String coverId, {
    bool thumb = false,
    String? ifNoneMatch,
  }) => _guard(() async {
    _requireConfigured();
    final resp = await _dio.get<List<int>>(
      '/v1/covers/$coverId',
      queryParameters: thumb ? const {'size': 'thumb'} : null,
      options: Options(
        responseType: ResponseType.bytes,
        headers: {
          'If-None-Match': ?ifNoneMatch,
        },
        validateStatus: (code) => code == 200 || code == 304,
      ),
    );
    if (resp.statusCode == 304 || resp.data == null) return null;
    return CoverDownload(
      bytes: Uint8List.fromList(resp.data!),
      etag: resp.headers.value('etag'),
    );
  });

  Future<AuthTokenResult> _parseTokenResponse(Map<String, dynamic> data) async {
    final access = data['accessToken'] as String;
    final refresh = data['refreshToken'] as String;
    final user = AuthUser.fromJson(data['user'] as Map<String, dynamic>);
    await tokenStore.writeTokens(accessToken: access, refreshToken: refresh);
    return AuthTokenResult(
      accessToken: access,
      refreshToken: refresh,
      user: user,
    );
  }

  Future<T> _guard<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } on ApiException {
      rethrow;
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      String? code;
      String message = e.message ?? 'Network error';
      final data = e.response?.data;
      if (data is Map<String, dynamic>) {
        code = data['code'] as String?;
        message = (data['error'] as String?) ?? message;
      }
      final isNet =
          e.type == DioExceptionType.connectionTimeout ||
          e.type == DioExceptionType.receiveTimeout ||
          e.type == DioExceptionType.sendTimeout ||
          e.type == DioExceptionType.connectionError ||
          e.error is SocketException;
      throw ApiException(
        message: message,
        code: code,
        statusCode: status,
        isNetworkError: isNet,
      );
    }
  }

  String _deviceLabel() {
    if (kIsWeb) return 'Web';
    if (Platform.isIOS) return 'iPhone';
    if (Platform.isAndroid) return 'Android';
    return Platform.operatingSystem;
  }
}
