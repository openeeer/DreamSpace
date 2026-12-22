import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'api_client.dart';

/// Disk cache for server-generated DreamSpace covers (`cover:<id>`).
/// Stores lightweight thumbnails for lists/maps and full 4:3 covers for details,
/// keeping everything available completely offline once downloaded.
class CoverCache {
  CoverCache(this._api);
  final DreamApiClient _api;
  final _inFlight = <String, Future<File?>>{};
  Directory? _dir;

  static String? extractCoverId(String artworkKey) {
    if (!artworkKey.startsWith('cover:')) return null;
    final id = artworkKey.substring(6).trim();
    return id.isEmpty ? null : id;
  }

  Future<Directory> _cacheDir() async {
    if (_dir != null) return _dir!;
    final base = await getApplicationSupportDirectory();
    final dir = Directory(p.join(base.path, 'covers'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    _dir = dir;
    return dir;
  }

  Future<File?> getLocalFile(String artworkKey, {bool thumb = false}) async {
    final id = extractCoverId(artworkKey);
    if (id == null) return null;
    try {
      final dir = await _cacheDir();
      final file = File(p.join(dir.path, thumb ? '${id}_thumb.jpg' : '$id.jpg'));
      if (await file.exists() && await file.length() > 0) {
        return file;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Resolves a server cover: returns cached file immediately if on disk,
  /// otherwise downloads it once (deduplicated) and caches atomically.
  Future<File?> resolve(String artworkKey, {bool thumb = false}) async {
    final id = extractCoverId(artworkKey);
    if (id == null) return null;

    final cached = await getLocalFile(artworkKey, thumb: thumb);
    if (cached != null) return cached;

    if (!_api.isConfigured) return null;

    final flightKey = '$id:${thumb ? 't' : 'f'}';
    final existing = _inFlight[flightKey];
    if (existing != null) return existing;

    final future = _downloadAndStore(id, thumb: thumb);
    _inFlight[flightKey] = future;
    try {
      return await future;
    } finally {
      _inFlight.remove(flightKey);
    }
  }

  Future<File?> _downloadAndStore(String id, {required bool thumb}) async {
    try {
      final res = await _api.downloadCover(id, thumb: thumb);
      if (res == null || res.bytes.isEmpty) return null;
      final dir = await _cacheDir();
      final target = File(
        p.join(dir.path, thumb ? '${id}_thumb.jpg' : '$id.jpg'),
      );
      final tmp = File('${target.path}.tmp');
      await tmp.writeAsBytes(res.bytes, flush: true);
      return await tmp.rename(target.path);
    } catch (_) {
      return null;
    }
  }

  Future<void> clearAll() async {
    try {
      final dir = await _cacheDir();
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
      _dir = null;
    } catch (_) {}
  }
}
