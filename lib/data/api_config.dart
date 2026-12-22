import 'package:flutter/foundation.dart';

/// Server endpoint configuration.
/// Pass `--dart-define=API_BASE_URL=https://api.your-domain.com` during
/// `flutter build ios` / Codemagic builds, or configure it in Settings.
abstract final class ApiConfig {
  static const defaultBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'https://openeeer.space',
  );

  static String normalizeBaseUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    return trimmed.endsWith('/')
        ? trimmed.substring(0, trimmed.length - 1)
        : trimmed;
  }

  static bool get isDebug => kDebugMode;
}
