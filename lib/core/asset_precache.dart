import 'dart:async';
import 'package:flutter/widgets.dart';

/// Shared decode targets so every [Image.asset] hits the exact [ImageCache]
/// entry warmed by [precacheDreamAssets] instead of decoding the same large PNG
/// or WebP multiple times during route transitions.
abstract final class DreamImageCache {
  static const int cosmicBackgroundWidth = 1200;
  static const int nebulaWidth = 1000;
  static const int profileLandscapeWidth = 1000;
  static const int dreamSphereWidth = 600;
  static const int settingsHandwrittenHeight = 200;
  static const int profileHandwrittenWidth = 320;
  static const int dreamArtworkWidth = 900;

  static const List<String> dreamArtworks = [
    'moon_library',
    'ocean_without_end',
    'glass_staircase',
    'empty_city',
    'last_train',
    'sky_islands',
    'door_under_water',
    'red_forest',
  ];

  static final List<(String path, int? width, int? height)> _priorityAssets = [
    ('assets/backgrounds/cosmic_background.webp', cosmicBackgroundWidth, null),
    ('assets/backgrounds/nebula_foreground.webp', nebulaWidth, null),
    ('assets/profile/profile_landscape.png', profileLandscapeWidth, null),
    ('assets/profile/dream_sphere.png', dreamSphereWidth, null),
    (
      'assets/profile/settings_handwritten_ru.png',
      null,
      settingsHandwrittenHeight,
    ),
    ('assets/profile/more_than_dreams_ru.png', profileHandwrittenWidth, null),
    for (final id in dreamArtworks)
      ('assets/dreams/$id.webp', dreamArtworkWidth, null),
  ];

  static bool _warming = false;
  static bool _warmed = false;

  /// Decodes shared background, profile, settings, and dream cover assets into
  /// Flutter's [ImageCache] one by one without blocking the active frame.
  static Future<void> warmUp(BuildContext context) async {
    if (_warming || (_warmed && PaintingBinding.instance.imageCache.currentSize > 0)) {
      return;
    }
    _warming = true;
    try {
      for (final (path, width, height) in _priorityAssets) {
        if (!context.mounted) return;
        final provider = ResizeImage.resizeIfNeeded(
          width,
          height,
          AssetImage(path),
        );
        await precacheImage(provider, context, onError: (_, _) {});
      }
      _warmed = true;
    } finally {
      _warming = false;
    }
  }
}
