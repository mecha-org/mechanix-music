import 'package:mechanix_music/core/utils/constants.dart';
import 'package:mechanix_music/core/utils/enums.dart';
import 'package:mechanix_music/features/music/data/models/album_summary.dart';
import 'package:mechanix_music/features/music/data/models/scan_progress.dart';
import 'package:mechanix_music/features/music/data/models/song_change.dart';
import 'package:mechanix_music/features/music/data/models/song_model.dart';

abstract class SongRepository {
  Future<bool> syncInitialSongLibrary();

  /// Up to [limit] songs in [sort] order after the song at [after].
  Future<List<SongModel>> getSongs({
    String? after,
    required int limit,
    SongSort sort = SongSort.title,
  });

  Future<int> getSongCount();

  /// The path of every song in [sort] order (no song data is read).
  Future<List<String>> getSongPaths({SongSort sort = SongSort.title});

  /// The library's songs changed (added, updated, removed or moved).
  Stream<void> get onLibraryChanged;

  Stream<SongChange> get onSongChanged;

  /// Paths of songs that left the library because their file is gone
  /// (deleted from the music folder, or found missing on start or play).
  Stream<List<String>> get onSongsRemoved;

  /// A song's file was renamed or moved within the music folder.
  Stream<({String from, String to})> get onSongMoved;

  /// Scan progress per batch; null when done.
  Stream<ScanProgress?> get onScanProgress;

  /// Fires after each successful library sync.
  Stream<void> get onLibrarySynced;
  Future<void> deleteSongByPath(String path);

  /// Removes songs in [paths] whose file is gone; returns their paths.
  Future<Set<String>> removeMissingSongs(List<String> paths);

  /// Marks the song at [path] as a favourite (or not) and announces the
  /// change on [onSongChanged].
  Future<void> setFavourite(String path, bool isFavourite);

  /// Library songs for [paths], in the same order. Paths that are not in the
  /// library are skipped.
  Future<List<SongModel>> getSongsByPaths(List<String> paths);

  /// Songs read from the tags of the files at [paths], without adding them
  /// to the library (e.g. files of a browsed folder). Unreadable files are
  /// skipped.
  Future<List<SongModel>> readSongFiles(List<String> paths);

  /// The favourite songs, oldest favourite first.
  Future<List<SongModel>> getFavouriteSongs();

  /// Full-text search over title, artist and album, best match
  /// first. Words match by prefix, so partial input finds songs too.
  Future<List<SongModel>> searchSongs(
    String query, {
    int limit = Constants.searchResultLimit,
  });

  /// Every album (artist + album), ordered by artist then album.
  Future<List<AlbumSummary>> getAlbums();

  /// Songs of an album, ordered by title.
  Future<List<SongModel>> getAlbumSongs(String artist, String album);
}
