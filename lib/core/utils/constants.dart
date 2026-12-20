class Constants {
  /// Tantivy music index holding the song library (relative to `$HOME`).
  static const String tantivyIndexPath =
      '.config/mechanix_apps/music/music_index';

  /// Folder of the user's `.m3u8` playlists (relative to `$HOME`).
  static const String playlistsDirPath =
      '.config/mechanix_apps/music/playlists';

  /// The favourites `.m3u8` playlist (relative to `$HOME`), next to the
  /// user's playlists in [playlistsDirPath]. It is shown as the fixed
  /// Favourites playlist, not as a user playlist.
  static const String favouritesFilePath =
      '.config/mechanix_apps/music/playlists/favourites.m3u8';

  /// Where the favourites were kept before; moved to [favouritesFilePath]
  /// on first use.
  static const String legacyFavouritesFilePath =
      '.config/mechanix_apps/music/favourites.m3u8';
  static const String favouritesPlaylistName = 'Favourites';

  /// Songs opened from search, newest first, as an `.m3u8` playlist
  /// (relative to `$HOME`).
  static const String recentSearchesFilePath =
      '.config/mechanix_apps/music/recent_searches.m3u8';

  /// Files scanned (and saved) per batch, so a big first scan does not hold
  /// every song's tags in memory at once.
  static const int scanBatchSize = 50;

  /// The last session's song, position and modes (relative to `$HOME`);
  /// small, saved often while playing.
  static const String sessionFilePath =
      '.config/mechanix_apps/music/session.json';

  /// The last session's queue (relative to `$HOME`); saved when the queue
  /// changes.
  static const String sessionQueueFilePath =
      '.config/mechanix_apps/music/session_queue.json';

  /// Wait after a change of the song, status or modes before they are
  /// saved, so quick changes cause one write.
  static const Duration sessionSaveDelay = Duration(milliseconds: 500);

  /// Wait after a queue change before the queue is saved, so a burst of
  /// edits (reordering, adding several songs) causes one write.
  static const Duration sessionQueueSaveDelay = Duration(seconds: 5);

  /// Maximum number of songs kept in the recent searches.
  static const int recentSearchesLimit = 10;

  static const String musicDirPath = '/Music';
  static const Duration debounceDuration = Duration(milliseconds: 300);

  /// How long the file watcher collects settled files before reading
  /// them together on one isolate.
  static const Duration readBatchDelay = Duration(milliseconds: 300);

  static const audioExt = [
    '.mp3',
    '.wav',
    '.flac',
    '.m4a',
    '.aac',
    '.ogg',
    '.opus',
  ];
  static const int pageSize = 20;

  /// Songs after a missing one checked for missing files at once (a whole
  /// folder may be gone); the next ones are checked when reached.
  static const int missingCheckLimit = 50;

  /// Wait after a library change before the play queue reads the library
  /// again, so a scan's batches cause one read.
  static const Duration queueRefreshDelay = Duration(milliseconds: 300);
  static const loadMoreSongsThreshold =
      5; // to fetch next songs on list when 5 are remain.

  /// Maximum number of songs returned by a library search.
  static const int searchResultLimit = 50;

  /// Delay after the last keystroke before the library is searched.
  static const Duration searchDebounce = Duration(milliseconds: 250);

  static const double artworkSize = 280.0;
}
