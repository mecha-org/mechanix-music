import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mechanix_music/core/exceptions/app_exceptions.dart';
import 'package:mechanix_music/core/services/artwork_store.dart';
import 'package:mechanix_music/core/services/file_scanner_service.dart';
import 'package:mechanix_music/core/services/m3u8_service.dart';
import 'package:mechanix_music/core/utils/enums.dart';
import 'package:mechanix_music/features/music/data/models/album_summary.dart';
import 'package:mechanix_music/features/music/data/models/scan_progress.dart';
import 'package:mechanix_music/features/music/data/models/song_change.dart';
import 'package:mechanix_music/features/music/data/models/song_model.dart';
import 'package:mechanix_music/features/music/data/repository/song_repository_impl.dart';
import 'package:mechanix_music/features/music/data/services/favourites_store.dart';
import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' as p;

import '../../../helpers/in_memory_song_index.dart';

/// An index that fails to open [failures] times, then works.
class _FlakyIndex extends InMemorySongIndex {
  _FlakyIndex(this.failures, {this.error});

  int failures;
  final Object? error;

  @override
  Future<void> open() async {
    if (failures > 0) {
      failures--;
      throw error ?? Exception('index locked');
    }
    return super.open();
  }
}

/// An index whose search always fails.
class _BrokenSearchIndex extends InMemorySongIndex {
  @override
  Future<List<SongModel>> search(String query, {int limit = 50}) =>
      throw Exception('bad query');
}

class MockFileScannerService extends Mock implements FileScannerService {}

void main() {
  late InMemorySongIndex index;
  late MockFileScannerService scanner;
  late Directory tempConfigDir;
  late Directory tempMusicDir;
  late SongRepositoryImpl repository;
  late FavouritesStore favourites;

  setUpAll(() {
    // Allow mocktail to use SongModel in `any()`/argument matchers if needed.
    registerFallbackValue(
      SongModel(id: 'fallback', path: '/fallback', title: 't', artist: 'a'),
    );
  });

  String favouritesPath() => '${tempConfigDir.path}/favourites.m3u8';

  setUp(() async {
    index = InMemorySongIndex();
    tempConfigDir = await Directory.systemTemp.createTemp('repo_test_config_');
    scanner = MockFileScannerService();
    tempMusicDir = await Directory.systemTemp.createTemp('repo_test_music_');

    favourites = FavouritesStore(filePathProvider: favouritesPath);
    repository = SongRepositoryImpl(
      fileScannerService: scanner,
      songIndex: index,
      favouritesStore: favourites,
      musicDirectoryProvider: () => tempMusicDir.path,
    );
  });

  tearDown(() async {
    await repository.close();
    for (final dir in [tempConfigDir, tempMusicDir]) {
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    }
  });

  SongModel makeSong(String id, String path, String title) =>
      SongModel(id: id, path: path, title: title, artist: 'artist-$id');

  /// Lets the mocked scanner build a song for any path: id = file name,
  /// title = file name without the extension.
  void scanAnyFile() {
    when(() => scanner.buildSongModel(any())).thenAnswer((invocation) async {
      final path = invocation.positionalArguments.first as String;
      return makeSong(
        p.basename(path),
        path,
        p.basenameWithoutExtension(path),
      );
    });
  }

  /// Completes when [repository] announces an upsert of [path].
  Future<void> upsertOf(String path) => expectLater(
    repository.onSongChanged,
    emitsThrough(
      isA<SongChange>()
          .having((c) => c.type, 'type', SongChangeType.upsert)
          .having((c) => c.song.path, 'path', path),
    ),
  );

  group('getSongs', () {
    test('returns songs ordered by title', () async {
      index.putAll([
        makeSong('1', '/a.mp3', 'Charlie'),
        makeSong('2', '/b.mp3', 'Alpha'),
        makeSong('3', '/c.mp3', 'Bravo'),
      ]);

      final result = await repository.getSongs(limit: 10);

      expect(result.map((s) => s.title), ['Alpha', 'Bravo', 'Charlie']);
    });

    test('continues after the given song, up to the limit', () async {
      index.putAll([
        makeSong('1', '/a.mp3', 'Alpha'),
        makeSong('2', '/b.mp3', 'Bravo'),
        makeSong('3', '/c.mp3', 'Charlie'),
        makeSong('4', '/d.mp3', 'Delta'),
      ]);

      final result = await repository.getSongs(after: '/a.mp3', limit: 2);

      expect(result.map((s) => s.title), ['Bravo', 'Charlie']);
    });

    test('returns empty list when no songs', () async {
      final result = await repository.getSongs(limit: 10);
      expect(result, isEmpty);
    });
  });

  group('getSongCount', () {
    test('returns the number of stored songs', () async {
      expect(await repository.getSongCount(), 0);

      index.putAll([
        makeSong('1', '/a.mp3', 'Alpha'),
        makeSong('2', '/b.mp3', 'Bravo'),
      ]);

      expect(await repository.getSongCount(), 2);
    });
  });

  group('readSongFiles', () {
    test('reads the tags without adding the files to the library', () async {
      when(
        () => scanner.buildSongModel('/folder/a.mp3'),
      ).thenAnswer((_) async => makeSong('a', '/folder/a.mp3', 'Tagged'));
      when(
        () => scanner.buildSongModel('/folder/broken.mp3'),
      ).thenAnswer((_) async => null);

      final songs = await repository.readSongFiles([
        '/folder/a.mp3',
        '/folder/broken.mp3',
      ]);

      expect(songs.map((s) => s.title), ['Tagged']);
      expect(index.songs, isEmpty);
    });
  });

  group('removeMissingSongs', () {
    test('removes only the songs whose file is gone, announced together', () async {
      final kept = '${tempMusicDir.path}/kept.mp3';
      final goneA = '${tempMusicDir.path}/a.mp3';
      final goneB = '${tempMusicDir.path}/b.mp3';
      await File(kept).create();
      index.putAll([
        makeSong('k', kept, 'Kept'),
        makeSong('a', goneA, 'A'),
        makeSong('b', goneB, 'B'),
      ]);
      final removed = <List<String>>[];
      final sub = repository.onSongsRemoved.listen(removed.add);

      final missing = await repository.removeMissingSongs([kept, goneA, goneB]);
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();

      expect(missing, {goneA, goneB});
      expect(index.songs.keys, [kept]);
      expect(removed, hasLength(1));
      expect(removed.single.toSet(), {goneA, goneB});
    });
  });

  group('deleteSongByPath', () {
    test(
      'removes the song from the library and emits a delete change event',
      () async {
        final songPath = '/to_delete.mp3';
        index.putAll([makeSong('to_delete', songPath, 'To Delete')]);

        expect(await repository.getSongCount(), 1);

        final changes = expectLater(
          repository.onSongChanged,
          emits(
            isA<SongChange>()
                .having((c) => c.type, 'type', SongChangeType.delete)
                .having((c) => c.song.path, 'path', songPath),
          ),
        );

        await repository.deleteSongByPath(songPath);
        await changes;

        expect(await repository.getSongCount(), 0);
      },
    );

    test('does nothing if the song does not exist', () async {
      await repository.deleteSongByPath('/non_existent.mp3');
      expect(await repository.getSongCount(), 0);
    });
  });

  group('syncInitialSongLibrary', () {
    test(
      'syncs new files, removes deleted ones, and returns true when changes detected',
      () async {
        final fileStalePath = '${tempMusicDir.path}/stale.mp3';
        index.putAll([makeSong('stale', fileStalePath, 'Stale')]);

        final fileAPath = '${tempMusicDir.path}/a.mp3';
        final fileBPath = '${tempMusicDir.path}/b.mp3';
        await File(fileAPath).create();
        await File(fileBPath).create();

        when(
          () => scanner.buildSongModel(fileAPath),
        ).thenAnswer((_) async => makeSong('a', fileAPath, 'A'));
        when(
          () => scanner.buildSongModel(fileBPath),
        ).thenAnswer((_) async => makeSong('b', fileBPath, 'B'));

        final progress = <ScanProgress?>[];
        final sub = repository.onScanProgress.listen(progress.add);
        final result = await repository.syncInitialSongLibrary();
        await Future<void>.delayed(Duration.zero); // deliver the last event
        await sub.cancel();

        expect(result, isTrue);
        final paths = index.songs.keys.toSet();
        expect(paths, {fileAPath, fileBPath});
        // Before the first batch, after it, then done.
        expect(progress, const [
          ScanProgress(done: 0, total: 2),
          ScanProgress(done: 2, total: 2),
          null,
        ]);
      },
    );

    test('returns false when no changes are detected', () async {
      final fileAPath = '${tempMusicDir.path}/a.mp3';
      await File(fileAPath).create();

      final stat = await File(fileAPath).stat();
      final songA = makeSong('a', fileAPath, 'A')
        ..mtime = stat.modified.millisecondsSinceEpoch
        ..size = stat.size;
      index.putAll([songA]);

      final result = await repository.syncInitialSongLibrary();

      expect(result, isFalse);
      expect(index.songs.values.single.path, fileAPath);
    });

    test(
      'clears the library and returns true when music directory does not exist',
      () async {
        index.putAll([makeSong('stale', '/old.mp3', 'Stale')]);
        await tempMusicDir.delete(recursive: true);

        final result = await repository.syncInitialSongLibrary();

        expect(result, isTrue);
        expect(index.songs.values, isEmpty);
      },
    );

    test('drops songs outside the music folder, even if the file exists', () async {
      final outsideDir = await Directory.systemTemp.createTemp('repo_test_out_');
      addTearDown(() => outsideDir.delete(recursive: true));
      final outside = '${outsideDir.path}/old_import.mp3';
      await File(outside).create();
      index.putAll([makeSong('old', outside, 'Old import')]);

      expect(await repository.syncInitialSongLibrary(), isTrue);

      expect(index.songs, isEmpty);
    });

    test('announces each successful sync', () async {
      final synced = expectLater(repository.onLibrarySynced, emits(anything));

      // Nothing to change: still announced.
      expect(await repository.syncInitialSongLibrary(), isFalse);
      await synced;
    });
  });

  group('unused covers', () {
    late Directory artDir;
    late SongRepositoryImpl withCovers;

    setUp(() async {
      artDir = await Directory.systemTemp.createTemp('repo_test_art_');
      withCovers = SongRepositoryImpl(
        fileScannerService: scanner,
        songIndex: index,
        favouritesStore: favourites,
        musicDirectoryProvider: () => tempMusicDir.path,
        artworkStore: ArtworkStore(directory: artDir),
      );
    });

    tearDown(() async {
      await withCovers.close();
      await artDir.delete(recursive: true);
    });

    /// A cover file last saved two days ago.
    File oldCover(String name) => File('${artDir.path}/$name')
      ..writeAsBytesSync([1, 2, 3])
      ..setLastModifiedSync(DateTime.now().subtract(const Duration(days: 2)));

    Future<void> untilGone(File file) async {
      for (var i = 0; i < 100 && file.existsSync(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    }

    test('are deleted after a sync; covers in use are kept', () async {
      final path = '${tempMusicDir.path}/a.mp3';
      await File(path).create();
      final stat = await File(path).stat();
      index.putAll([
        makeSong('a', path, 'A')
          ..mtime = stat.modified.millisecondsSinceEpoch
          ..size = stat.size
          ..artworkKey = 'used.jpg',
      ]);
      final used = oldCover('used.jpg');
      final unused = oldCover('unused.jpg');

      await withCovers.syncInitialSongLibrary();
      await untilGone(unused);

      expect(unused.existsSync(), isFalse);
      expect(used.existsSync(), isTrue);
    });

    test('are kept without an artwork store', () async {
      final unused = oldCover('unused.jpg');

      await repository.syncInitialSongLibrary();
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(unused.existsSync(), isTrue);
    });
  });

  group('subfolders', () {
    test('songs in subfolders are scanned, hidden ones are not', () async {
      final top = '${tempMusicDir.path}/a.mp3';
      final nested = '${tempMusicDir.path}/Artist/Album/b.mp3';
      final hiddenFolder = '${tempMusicDir.path}/.trash/c.mp3';
      final hiddenFile = '${tempMusicDir.path}/Artist/.d.mp3';
      for (final path in [top, nested, hiddenFolder, hiddenFile]) {
        await File(path).create(recursive: true);
      }
      scanAnyFile();

      expect(await repository.syncInitialSongLibrary(), isTrue);

      expect(index.songs.keys.toSet(), {top, nested});
    });

    test('songs of a deleted subfolder are removed', () async {
      index.putAll([
        makeSong('gone', '${tempMusicDir.path}/Old Album/a.mp3', 'Gone'),
      ]);

      expect(await repository.syncInitialSongLibrary(), isTrue);

      expect(index.songs, isEmpty);
    });

    test('a symlinked folder is not followed', () async {
      final song = '${tempMusicDir.path}/a.mp3';
      await File(song).create();
      // A loop back to the music folder.
      await Link('${tempMusicDir.path}/loop').create(tempMusicDir.path);
      scanAnyFile();

      expect(await repository.syncInitialSongLibrary(), isTrue);

      expect(index.songs.keys, [song]);
    });
  });

  group('sort', () {
    setUp(() {
      index.putAll([
        makeSong('1', '/music/a.mp3', 'alpha')
          ..duration = '04:00'
          ..addedAt = DateTime.utc(2024, 3),
        makeSong('2', '/music/b.mp3', 'Bravo')
          ..duration = '02:00'
          ..addedAt = DateTime.utc(2024, 1),
        makeSong('3', '/music/c.mp3', 'Charlie')
          ..addedAt = DateTime.utc(2024, 2),
      ]);
    });

    Future<List<String>> titles(SongSort sort, {String? after}) async => [
      for (final song in await repository.getSongs(
        after: after,
        limit: 10,
        sort: sort,
      ))
        song.title,
    ];

    test('lists songs in the chosen order', () async {
      expect(await titles(SongSort.title), ['alpha', 'Bravo', 'Charlie']);
      expect(await titles(SongSort.dateAdded), ['alpha', 'Charlie', 'Bravo']);
      // Unknown duration last.
      expect(await titles(SongSort.duration), ['Bravo', 'alpha', 'Charlie']);
    });

    test('pages continue after a song in the chosen order', () async {
      expect(
        await titles(SongSort.dateAdded, after: '/music/a.mp3'),
        ['Charlie', 'Bravo'],
      );
    });

    test('lists every path in the chosen order', () async {
      expect(await repository.getSongPaths(), [
        '/music/a.mp3',
        '/music/b.mp3',
        '/music/c.mp3',
      ]);
      expect(await repository.getSongPaths(sort: SongSort.dateAdded), [
        '/music/a.mp3',
        '/music/c.mp3',
        '/music/b.mp3',
      ]);
    });
  });

  group('date added', () {
    test('a song of the music folder dates from its file', () async {
      final path = '${tempMusicDir.path}/a.mp3';
      await File(path).create();
      final modified = DateTime.utc(2023, 5, 6);
      await File(path).setLastModified(modified);
      scanAnyFile();

      expect(await repository.syncInitialSongLibrary(), isTrue);

      expect(index.songs[path]!.addedAt, modified);
    });
  });

  group('favourites', () {
    test('setFavourite writes the favourites .m3u8 and emits an upsert', () async {
      final song = makeSong('1', '/music/a.mp3', 'Alpha')..duration = '03:05';
      index.putAll([song]);

      final changes = expectLater(
        repository.onSongChanged,
        emits(
          isA<SongChange>()
              .having((c) => c.type, 'type', SongChangeType.upsert)
              .having((c) => c.song.isFavourite, 'isFavourite', isTrue),
        ),
      );
      await repository.setFavourite('/music/a.mp3', true);
      await changes;

      final playlist = await const M3u8Service().read(File(favouritesPath()));
      expect(playlist!.paths, ['/music/a.mp3']);
      expect(playlist.entries.single.durationSeconds, 185);
      expect(playlist.entries.single.title, 'artist-1 - Alpha');
      expect(
        File(favouritesPath()).readAsStringSync(),
        startsWith('#EXTM3U\n'),
      );

      await repository.setFavourite('/music/a.mp3', false);
      expect(
        (await const M3u8Service().read(File(favouritesPath())))!.paths,
        isEmpty,
      );
    });

    test('songs are loaded with isFavourite from the .m3u8 file', () async {
      index.putAll([
        makeSong('1', '/music/a.mp3', 'Alpha'),
        makeSong('2', '/music/b.mp3', 'Bravo'),
      ]);
      await File(favouritesPath()).writeAsString(
        '#EXTM3U\n#EXTINF:-1,Bravo\n/music/b.mp3\n',
      );

      final songs = await repository.getSongs(limit: 10);

      expect(
        {for (final s in songs) s.path: s.isFavourite},
        {'/music/a.mp3': false, '/music/b.mp3': true},
      );
      expect(
        (await repository.getFavouriteSongs()).map((s) => s.path),
        ['/music/b.mp3'],
      );
    });

    test('a rescan keeps the favourite flag of a modified song', () async {
      final path = '${tempMusicDir.path}/a.mp3';
      index.putAll([
        makeSong('a', path, 'A')
          ..lastScannedAt = DateTime.utc(2000)
          ..addedAt = DateTime.utc(2001)
          ..isFavourite = true,
      ]);
      await File(path).create();
      await File(favouritesPath()).writeAsString('#EXTM3U\n$path\n');
      when(
        () => scanner.buildSongModel(path),
      ).thenAnswer((_) async => makeSong('new-id', path, 'A (remastered)'));

      expect(await repository.syncInitialSongLibrary(), isTrue);

      final song = (await repository.getSongsByPaths([path])).single;
      expect(song.title, 'A (remastered)');
      expect(song.id, 'a', reason: 'the id (artwork name) is kept');
      expect(song.addedAt, DateTime.utc(2001));
      expect(song.isFavourite, isTrue);
    });
  });

  group('searchSongs', () {
    test('returns library songs matching the query', () async {
      index.putAll([
        makeSong('1', '/music/a.mp3', 'Bohemian Rhapsody'),
        makeSong('2', '/music/b.mp3', 'Hotel California'),
      ]);

      final result = await repository.searchSongs('boh');

      expect(result.map((s) => s.path), ['/music/a.mp3']);
    });

    test('returns nothing for a blank query', () async {
      index.putAll([makeSong('1', '/music/a.mp3', 'Alpha')]);
      expect(await repository.searchSongs('   '), isEmpty);
    });
  });

  group('change detection', () {
    test('a file whose size changed is rescanned', () async {
      final path = '${tempMusicDir.path}/a.mp3';
      await File(path).writeAsString('new content');
      final stat = await File(path).stat();
      index.putAll([
        makeSong('a', path, 'Old')
          ..mtime = stat.modified.millisecondsSinceEpoch
          ..size = stat.size - 1,
      ]);
      when(
        () => scanner.buildSongModel(path),
      ).thenAnswer((_) async => makeSong('other', path, 'New'));

      expect(await repository.syncInitialSongLibrary(), isTrue);

      final stored = index.songs[path]!;
      expect(stored.title, 'New');
      expect(stored.size, stat.size);
      expect(stored.mtime, stat.modified.millisecondsSinceEpoch);
    });
  });

  group('albums', () {
    test('lists albums and their songs', () async {
      index.putAll([
        makeSong('1', '/m/a.mp3', 'Love of My Life')..album = 'Opera',
        makeSong('2', '/m/b.mp3', 'Bohemian Rhapsody')..album = 'Opera',
        makeSong('3', '/m/c.mp3', 'No Album'),
      ]);
      // makeSong uses 'artist-<id>' as the artist.
      for (final song in index.songs.values) {
        song.artist = 'Queen';
      }

      expect(await repository.getAlbums(), [
        const AlbumSummary(artist: 'Queen', album: 'Opera', songCount: 2),
      ]);
      expect(
        (await repository.getAlbumSongs('Queen', 'Opera')).map((s) => s.title),
        ['Bohemian Rhapsody', 'Love of My Life'],
      );
    });
  });

  group('opening', () {
    SongRepositoryImpl withIndex(InMemorySongIndex songIndex) =>
        SongRepositoryImpl(
          fileScannerService: scanner,
          songIndex: songIndex,
          favouritesStore: favourites,
          musicDirectoryProvider: () => tempMusicDir.path,
        );

    test('a failed open is retried on the next call', () async {
      final repo = withIndex(
        _FlakyIndex(1)..putAll([makeSong('1', '/a.mp3', 'A')]),
      );

      await expectLater(
        repo.getSongCount(),
        throwsA(isA<LibraryOpenException>()),
      );
      expect(await repo.getSongCount(), 1);
      await repo.close();
    });

    test('sync rethrows when another instance holds the library', () async {
      final repo = withIndex(
        _FlakyIndex(1, error: AppAlreadyRunningException()),
      );

      await expectLater(
        repo.syncInitialSongLibrary(),
        throwsA(isA<AppAlreadyRunningException>()),
      );
      await repo.close();
    });

    test('sync reports false when it fails for another reason', () async {
      final repo = withIndex(_FlakyIndex(1));

      expect(await repo.syncInitialSongLibrary(), isFalse);
      await repo.close();
    });

    test('a failing search returns no songs', () async {
      final repo = withIndex(_BrokenSearchIndex());

      expect(await repo.searchSongs('abc'), isEmpty);
      await repo.close();
    });
  });

  group('library changes', () {
    test('sync announces songs whose file left the music folder', () async {
      final gone = '${tempMusicDir.path}/gone.mp3';
      index.putAll([makeSong('g', gone, 'Gone')]);

      final removed = expectLater(repository.onSongsRemoved, emits([gone]));
      expect(await repository.syncInitialSongLibrary(), isTrue);
      await removed;
      expect(index.songs, isEmpty);
    });

    test('deletes and syncs announce a library change', () async {
      index.putAll([makeSong('1', '/a.mp3', 'A')]);
      final changes = <void>[];
      final sub = repository.onLibraryChanged.listen(changes.add);
      addTearDown(sub.cancel);

      await repository.deleteSongByPath('/a.mp3');
      await pumpEventQueue();
      expect(changes, hasLength(1));

      final gone = '${tempMusicDir.path}/gone.mp3';
      index.putAll([makeSong('g', gone, 'Gone')]);
      await repository.syncInitialSongLibrary();
      await pumpEventQueue();
      expect(changes, hasLength(2));
    });

    test('nothing to change announces no library change', () async {
      final changes = <void>[];
      final sub = repository.onLibraryChanged.listen(changes.add);
      addTearDown(sub.cancel);

      await repository.deleteSongByPath('/missing.mp3');
      await pumpEventQueue();
      expect(changes, isEmpty);
    });

    test('deleting a song announces its path', () async {
      index.putAll([makeSong('1', '/a.mp3', 'A')]);

      final removed = expectLater(
        repository.onSongsRemoved,
        emits(['/a.mp3']),
      );
      await repository.deleteSongByPath('/a.mp3');
      await removed;
    });

    test('favourites edited elsewhere update the songs', () async {
      index.putAll([makeSong('1', '/a.mp3', 'A')]);
      await repository.getSongs(limit: 10); // loads favourites

      final changes = expectLater(
        repository.onSongChanged,
        emits(
          isA<SongChange>()
              .having((c) => c.song.path, 'path', '/a.mp3')
              .having((c) => c.song.isFavourite, 'isFavourite', isTrue),
        ),
      );
      // E.g. the song was added to the Favourites playlist.
      await favourites.setEntries(const [M3u8Entry(path: '/a.mp3')]);
      await changes;
    });
  });

  group('file watcher', () {
    // Real file events from the music folder; the scanner is mocked.
    const timeout = Timeout(Duration(seconds: 20));

    test('picks up added, renamed and deleted files', () async {
      final added = '${tempMusicDir.path}/new.mp3';
      final renamed = '${tempMusicDir.path}/renamed.mp3';
      when(
        () => scanner.buildSongModel(added),
      ).thenAnswer((_) async => makeSong('n', added, 'New'));
      when(
        () => scanner.buildSongModel(renamed),
      ).thenAnswer((_) async => makeSong('r', renamed, 'New'));

      // An empty, up-to-date folder: sync starts the watcher.
      expect(await repository.syncInitialSongLibrary(), isFalse);

      // Added: indexed after the debounce.
      final upsert = expectLater(
        repository.onSongChanged,
        emitsThrough(
          isA<SongChange>()
              .having((c) => c.type, 'type', SongChangeType.upsert)
              .having((c) => c.song.path, 'path', added),
        ),
      );
      await File(added).writeAsBytes([0, 1, 2]);
      await upsert.timeout(const Duration(seconds: 5));
      expect(index.songs.keys, [added]);

      // Renamed: the song moves and keeps its id.
      final moved = expectLater(
        repository.onSongMoved,
        emits((from: added, to: renamed)),
      );
      await File(added).rename(renamed);
      await moved.timeout(const Duration(seconds: 5));
      expect(index.songs.keys, [renamed]);
      expect(index.songs[renamed]!.id, 'n');

      // Deleted: removed from the library.
      final removed = expectLater(
        repository.onSongsRemoved,
        emits([renamed]),
      );
      await File(renamed).delete();
      await removed.timeout(const Duration(seconds: 5));
      expect(index.songs, isEmpty);
    }, timeout: timeout);

    test('a renamed favourite stays a favourite', () async {
      final from = '${tempMusicDir.path}/fav.mp3';
      final to = '${tempMusicDir.path}/fav2.mp3';
      await File(from).writeAsBytes([0]);
      final stat = await File(from).stat();
      index.putAll([
        makeSong('f', from, 'Fav')
          ..mtime = stat.modified.millisecondsSinceEpoch
          ..size = stat.size,
      ]);
      await favourites.setEntries([M3u8Entry(path: from)]);
      when(
        () => scanner.buildSongModel(to),
      ).thenAnswer((_) async => makeSong('x', to, 'Fav'));

      expect(await repository.syncInitialSongLibrary(), isFalse);

      final moved = expectLater(
        repository.onSongMoved,
        emits((from: from, to: to)),
      );
      await File(from).rename(to);
      await moved.timeout(const Duration(seconds: 5));

      expect(await favourites.paths(), [to]);
      final song = (await repository.getSongsByPaths([to])).single;
      expect(song.isFavourite, isTrue);
    }, timeout: timeout);

    test('picks up songs added to a subfolder', () async {
      final folder = Directory('${tempMusicDir.path}/Artist')..createSync();
      scanAnyFile();
      expect(await repository.syncInitialSongLibrary(), isFalse);

      final path = '${folder.path}/a.mp3';
      final upserted = upsertOf(path);
      await File(path).writeAsBytes([0, 1, 2]);
      await upserted.timeout(const Duration(seconds: 5));

      expect(index.songs.keys, [path]);
    }, timeout: timeout);

    test('picks up a folder moved in, and watches its subfolders', () async {
      final outside = await Directory.systemTemp.createTemp('repo_test_out_');
      addTearDown(() => outside.delete(recursive: true));
      Directory('${outside.path}/Album/Disc 1').createSync(recursive: true);
      File('${outside.path}/Album/Disc 1/a.mp3').writeAsBytesSync([0]);
      scanAnyFile();
      expect(await repository.syncInitialSongLibrary(), isFalse);

      final first = '${tempMusicDir.path}/Album/Disc 1/a.mp3';
      final firstUpserted = upsertOf(first);
      await Directory(
        '${outside.path}/Album',
      ).rename('${tempMusicDir.path}/Album');
      await firstUpserted.timeout(const Duration(seconds: 5));

      final second = '${tempMusicDir.path}/Album/Disc 1/b.mp3';
      final secondUpserted = upsertOf(second);
      await File(second).writeAsBytes([0]);
      await secondUpserted.timeout(const Duration(seconds: 5));

      expect(index.songs.keys.toSet(), {first, second});
    }, timeout: timeout);

    test('a song moved to another folder keeps its id and favourite', () async {
      final from = '${tempMusicDir.path}/A/song.mp3';
      final to = '${tempMusicDir.path}/B/song.mp3';
      await File(from).create(recursive: true);
      Directory('${tempMusicDir.path}/B').createSync();
      final stat = await File(from).stat();
      index.putAll([
        makeSong('s', from, 'Song')
          ..mtime = stat.modified.millisecondsSinceEpoch
          ..size = stat.size
          ..addedAt = DateTime.utc(2001),
      ]);
      await favourites.setEntries([M3u8Entry(path: from)]);
      scanAnyFile();
      expect(await repository.syncInitialSongLibrary(), isFalse);

      final moved = expectLater(
        repository.onSongMoved,
        emits((from: from, to: to)),
      );
      await File(from).rename(to);
      await moved.timeout(const Duration(seconds: 5));

      expect(index.songs.keys, [to]);
      expect(index.songs[to]!.id, 's');
      expect(index.songs[to]!.addedAt, DateTime.utc(2001));
      expect(await favourites.paths(), [to]);
    }, timeout: timeout);

    test('a renamed folder keeps its songs', () async {
      final from = '${tempMusicDir.path}/Old/song.mp3';
      final to = '${tempMusicDir.path}/New/song.mp3';
      await File(from).create(recursive: true);
      final stat = await File(from).stat();
      index.putAll([
        makeSong('s', from, 'Song')
          ..mtime = stat.modified.millisecondsSinceEpoch
          ..size = stat.size,
      ]);
      scanAnyFile();
      expect(await repository.syncInitialSongLibrary(), isFalse);

      final moved = expectLater(
        repository.onSongMoved,
        emits((from: from, to: to)),
      );
      await Directory(
        '${tempMusicDir.path}/Old',
      ).rename('${tempMusicDir.path}/New');
      await moved.timeout(const Duration(seconds: 5));

      expect(index.songs.keys, [to]);
      expect(index.songs[to]!.id, 's');
    }, timeout: timeout);

    test('a deleted folder removes its songs', () async {
      final path = '${tempMusicDir.path}/Album/song.mp3';
      await File(path).create(recursive: true);
      final stat = await File(path).stat();
      index.putAll([
        makeSong('s', path, 'Song')
          ..mtime = stat.modified.millisecondsSinceEpoch
          ..size = stat.size,
      ]);
      expect(await repository.syncInitialSongLibrary(), isFalse);

      final removed = expectLater(
        repository.onSongsRemoved,
        emitsThrough([path]),
      );
      await Directory('${tempMusicDir.path}/Album').delete(recursive: true);
      await removed.timeout(const Duration(seconds: 5));

      expect(index.songs, isEmpty);
    }, timeout: timeout);

    test('files copied together are indexed in one batch', () async {
      scanAnyFile();
      expect(await repository.syncInitialSongLibrary(), isFalse);

      final changes = <void>[];
      final sub = repository.onLibraryChanged.listen(changes.add);
      addTearDown(sub.cancel);

      final paths = [
        for (var i = 1; i <= 5; i++) '${tempMusicDir.path}/Album/$i.flac',
      ];
      final lastUpserted = upsertOf(paths.last);
      Directory('${tempMusicDir.path}/Album').createSync();
      // Let the watcher pick up the new folder before the files arrive.
      await Future<void>.delayed(const Duration(milliseconds: 100));
      for (final path in paths) {
        await File(path).writeAsBytes([0, 1, 2]);
      }
      await lastUpserted.timeout(const Duration(seconds: 5));
      await pumpEventQueue();

      expect(index.songs.keys.toSet(), paths.toSet());
      expect(changes, hasLength(1));
    }, timeout: timeout);

    test('a move and a new file in one batch are both handled', () async {
      final from = '${tempMusicDir.path}/old.mp3';
      final to = '${tempMusicDir.path}/moved.mp3';
      final added = '${tempMusicDir.path}/added.mp3';
      await File(from).writeAsBytes([0]);
      final stat = await File(from).stat();
      index.putAll([
        makeSong('o', from, 'Old')
          ..mtime = stat.modified.millisecondsSinceEpoch
          ..size = stat.size,
      ]);
      scanAnyFile();
      expect(await repository.syncInitialSongLibrary(), isFalse);

      final moved = expectLater(
        repository.onSongMoved,
        emits((from: from, to: to)),
      );
      final upserted = upsertOf(added);
      await File(from).rename(to);
      await File(added).writeAsBytes([0, 1]);
      await Future.wait([moved, upserted]).timeout(const Duration(seconds: 5));

      expect(index.songs.keys.toSet(), {to, added});
      expect(index.songs[to]!.id, 'o');
    }, timeout: timeout);

    test('other files are ignored', () async {
      expect(await repository.syncInitialSongLibrary(), isFalse);

      await File('${tempMusicDir.path}/notes.txt').writeAsString('hi');
      await Future<void>.delayed(const Duration(milliseconds: 600));

      verifyNever(() => scanner.buildSongModel(any()));
      expect(index.songs, isEmpty);
    }, timeout: timeout);
  });
}
