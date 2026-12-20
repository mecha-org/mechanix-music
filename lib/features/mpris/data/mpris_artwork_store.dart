import 'package:mechanix_music/core/services/artwork_store.dart';
import 'package:mechanix_music/features/music/data/models/song_model.dart';

/// Gives MPRIS clients a `file://` URI for a song's artwork.
abstract interface class MprisArtworkStore {
  /// URI of [song]'s artwork, or null when it has none.
  Uri? uriFor(SongModel song);
}

/// [MprisArtworkStore] that uses the song's cover file in [ArtworkStore].
class FileMprisArtworkStore implements MprisArtworkStore {
  FileMprisArtworkStore({ArtworkStore? store})
    : _store = store ?? ArtworkStore.instance;

  final ArtworkStore _store;

  @override
  Uri? uriFor(SongModel song) {
    final key = song.artworkKey;
    if (key == null || key.isEmpty) return null;
    final file = _store.fileFor(key);
    // The cache may have been cleared.
    return file.existsSync() ? file.uri : null;
  }
}
