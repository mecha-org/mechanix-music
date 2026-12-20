import 'dart:io';
import 'dart:math' as math;

// Prefixed: some plugin functions (e.g. getScanStates) have the same names
// as SongIndex methods and would otherwise call this class recursively.
import 'package:flutter_tantivy/flutter_tantivy.dart' as tantivy;
import 'package:mechanix_music/core/exceptions/app_exceptions.dart';
import 'package:mechanix_music/core/utils/app_logger.dart';
import 'package:mechanix_music/core/utils/constants.dart';
import 'package:mechanix_music/core/utils/enums.dart';
import 'package:mechanix_music/features/music/data/models/song_model.dart';
import 'package:mechanix_music/features/music/data/services/song_index.dart';
import 'package:path/path.dart' as p;

/// [SongIndex] backed by the `flutter_tantivy` index (`initTantivy`,
/// `listDocuments`, …).
class TantivySongIndex implements SongIndex {
  TantivySongIndex({String Function()? indexDirectoryProvider})
    : _indexDirectoryProvider =
          indexDirectoryProvider ?? _defaultIndexDirectory;

  final String Function() _indexDirectoryProvider;

  /// The Rust bridge may only be initialised once per isolate.
  static Future<void>? _rustLibInit;

  bool _opened = false;

  /// Held for the life of the process: our own lock on the index folder, so
  /// a second instance is detected without depending on the wording of the
  /// native library's errors. POSIX locks belong to the process, so a hot
  /// restart (same process) takes it again without a conflict.
  static RandomAccessFile? _instanceLock;

  /// Takes [_instanceLock] in [dir]. Returns false when another process
  /// holds it.
  static Future<bool> _lockInstance(Directory dir) async {
    if (_instanceLock != null) return true;
    final file = await File(
      p.join(dir.path, '.mechanix-music.lock'),
    ).open(mode: FileMode.append);
    try {
      await file.lock(FileLock.exclusive);
      _instanceLock = file;
      return true;
    } on FileSystemException {
      await file.close();
      return false;
    }
  }

  static String _defaultIndexDirectory() {
    final home = Platform.environment['HOME'] ?? '/home';
    return p.join(home, Constants.tantivyIndexPath);
  }

  /// Shared by concurrent [open] calls.
  Future<void>? _opening;

  @override
  Future<void> open() {
    if (_opened) return Future.value();
    return _opening ??= _open().catchError((Object e, StackTrace s) {
      _opening = null; // tried again on the next call
      Error.throwWithStackTrace(e, s);
    });
  }

  Future<void> _open() async {
    _rustLibInit ??= tantivy.RustLib.init();
    try {
      await _rustLibInit;
    } catch (e) {
      _rustLibInit = null;
      rethrow;
    }

    final dir = Directory(_indexDirectoryProvider());
    await dir.create(recursive: true);
    // Tantivy allows a single index writer per folder; check for another
    // instance ourselves first.
    if (!await _lockInstance(dir)) throw AppAlreadyRunningException();
    // Async: creating the writer (or rebuilding) can take a while.
    await tantivy.initTantivy(dirPath: dir.path, tokenizerType: 'default');
    _opened = true;
    AppLogger.i('[TantivySongIndex] Opened at ${dir.path}');
  }

  @override
  Future<int> count() async {
    await open();
    return tantivy.getNumDocs().toInt();
  }

  @override
  Future<List<SongModel>> getPage({
    String? afterPath,
    required int limit,
    SongSort sort = SongSort.title,
  }) async {
    await open();
    final tracks = await tantivy.listDocuments(
      afterPath: afterPath,
      limit: BigInt.from(limit),
      sort: _sortOrder(sort),
      descending: sort.descending,
    );
    return _toSongs(tracks);
  }

  @override
  Future<List<String>> listPaths({SongSort sort = SongSort.title}) async {
    await open();
    return tantivy.listPaths(
      sort: _sortOrder(sort),
      descending: sort.descending,
    );
  }

  static tantivy.SortOrder _sortOrder(SongSort sort) => switch (sort) {
    SongSort.title => tantivy.SortOrder.title,
    SongSort.artist => tantivy.SortOrder.artist,
    SongSort.dateAdded => tantivy.SortOrder.dateAdded,
    SongSort.duration => tantivy.SortOrder.duration,
  };

  @override
  Future<List<SongModel>> getByPaths(List<String> paths) async {
    if (paths.isEmpty) return [];
    await open();
    return _toSongs(await tantivy.getDocumentsByPaths(paths: paths));
  }

  @override
  Future<List<SongScanState>> getScanStates() async {
    await open();
    return [
      for (final state in await tantivy.getScanStates())
        SongScanState(
          path: state.path,
          mtime: state.mtime.toInt(),
          size: state.size.toInt(),
          lastScannedAt: DateTime.fromMillisecondsSinceEpoch(
            state.lastScannedAt.toInt(),
            isUtc: true,
          ),
        ),
    ];
  }

  @override
  Future<void> upsert(List<SongModel> songs) async {
    if (songs.isEmpty) return;
    await open();
    await tantivy.addDocumentsBatch(docs: songs.map(_toTrack).toList());
  }

  @override
  Future<void> delete(List<String> paths) async {
    if (paths.isEmpty) return;
    await open();
    await tantivy.deleteDocumentsBatch(paths: paths);
  }

  @override
  Future<List<SongModel>> search(
    String query, {
    int limit = Constants.searchResultLimit,
  }) async {
    if (query.trim().isEmpty) return [];
    await open();
    final tracks = (await tantivy.searchDocumentsPrefix(
      query: query,
      topK: BigInt.from(limit),
    )).results.map((result) => result.doc).toList();
    AppLogger.d('[TantivySongIndex] Search "$query" -> ${tracks.length}');
    return _toSongs(tracks);
  }

  @override
  Future<List<AlbumSummary>> getAlbums() async {
    await open();
    return [
      for (final album in await tantivy.listAlbums())
        AlbumSummary(
          artist: album.artist,
          album: album.album,
          songCount: album.trackCount.toInt(),
        ),
    ];
  }

  @override
  Future<List<SongModel>> getAlbumSongs(String artist, String album) async {
    await open();
    final tracks = await tantivy.listAlbumDocuments(
      artist: artist,
      album: album,
    );
    return _toSongs(tracks);
  }

  @override
  Future<void> close() async {
    if (!_opened) return;
    _opened = false;
    _opening = null;
    await tantivy.closeTantivy();
  }

  /// Unsigned values for the index (a missing file has size -1).
  static BigInt _u64(int value) => BigInt.from(math.max(0, value));

  static tantivy.Document _toTrack(SongModel song) => tantivy.Document(
    path: song.path,
    uid: song.id,
    title: song.title,
    artist: song.artist,
    album: song.album,
    durationMs: switch (song.durationInSeconds) {
      final seconds? => BigInt.from(seconds * 1000),
      null => null,
    },
    mtime: _u64(song.mtime),
    size: _u64(song.size),
    artworkKey: song.artworkKey,
    lastScannedAt: _u64(song.lastScannedAt.millisecondsSinceEpoch),
    addedAt: _u64(
      (song.addedAt ?? song.lastScannedAt).millisecondsSinceEpoch,
    ),
  );

  static List<SongModel> _toSongs(List<tantivy.Document> tracks) =>
      tracks.map(_toSong).toList();

  static SongModel _toSong(tantivy.Document track) => SongModel(
    id: track.uid,
    path: track.path,
    title: track.title,
    artist: track.artist,
    album: track.album,
    duration: switch (track.durationMs) {
      final ms? => SongModel.formatDuration(ms.toInt() ~/ 1000),
      null => null,
    },
    artworkKey: track.artworkKey,
    lastScannedAt: DateTime.fromMillisecondsSinceEpoch(
      track.lastScannedAt.toInt(),
      isUtc: true,
    ),
    mtime: track.mtime.toInt(),
    size: track.size.toInt(),
    addedAt: DateTime.fromMillisecondsSinceEpoch(
      track.addedAt.toInt(),
      isUtc: true,
    ),
  );
}
