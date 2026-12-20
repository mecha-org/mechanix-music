import 'package:flutter/painting.dart';
import 'package:mechanix_music/core/services/artwork_store.dart';

/// A song's cover image from its `artworkKey`. Wrap it in a [ResizeImage]
/// to decode it at the size shown.
class Artwork {
  Artwork._();

  /// Where covers are read from.
  static ArtworkStore store = ArtworkStore.instance;

  /// Image of [key], or null for none. A missing file fails to load, so
  /// show a placeholder in `errorBuilder`.
  static ImageProvider? image(String? key) =>
      key == null || key.isEmpty ? null : FileImage(store.fileFor(key));
}
