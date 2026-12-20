import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mechanix_music/core/services/file_scanner_service.dart';
import 'package:mechanix_music/features/music/data/models/song_model.dart';
import 'package:mechanix_music/features/music/data/services/library_scan.dart';
import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' as p;

class MockFileScannerService extends Mock implements FileScannerService {}

void main() {
  late Directory dir;
  late MockFileScannerService scanner;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('library_scan_');
    scanner = MockFileScannerService();
    when(() => scanner.buildSongModel(any())).thenAnswer((i) async {
      final path = i.positionalArguments.first as String;
      if (path.contains('broken')) return null;
      return SongModel(
        id: path,
        path: path,
        title: p.basenameWithoutExtension(path),
        artist: 'A',
      );
    });
  });

  tearDown(() => dir.delete(recursive: true));

  File audio(String name) =>
      File(p.join(dir.path, name))
        ..createSync(recursive: true)
        ..writeAsBytesSync([1, 2, 3]);

  (int, int) stateOf(File file) {
    final stat = file.statSync();
    return (stat.modified.millisecondsSinceEpoch, stat.size);
  }

  test('finds folders and files, and reads only new or changed ones', () async {
    final same = audio('same.mp3');
    final changed = audio('Artist/changed.flac');
    audio('new.mp3');
    File(p.join(dir.path, 'notes.txt')).writeAsStringSync('x');
    audio('.hidden/skip.mp3');

    final messages = await scanLibrary(
      dir.path,
      {
        same.path: stateOf(same),
        changed.path: (1, 1), // stored before it changed
      },
      scanner: scanner,
    ).toList();

    final found = messages.first as ScanFound;
    expect(found.files, {
      same.path,
      changed.path,
      p.join(dir.path, 'new.mp3'),
    });
    expect(found.folders, contains(p.join(dir.path, 'Artist')));
    expect(found.changed.toSet(), {changed.path, p.join(dir.path, 'new.mp3')});

    final songs = [for (final b in messages.skip(1).cast<ScanBatch>()) ...b.songs];
    expect(songs.map((s) => s.path).toSet(), found.changed.toSet());
    verifyNever(() => scanner.buildSongModel(same.path));
    // Each file is checked once: its mtime and size come with its song.
    final read = songs.firstWhere((s) => s.path == changed.path);
    expect((read.mtime, read.size), stateOf(changed));
  });

  test('sends songs in batches, counting unreadable files', () async {
    for (var i = 0; i < 5; i++) {
      audio('song$i.mp3');
    }
    audio('broken.mp3');

    final batches = await scanLibrary(
      dir.path,
      {},
      scanner: scanner,
      batchSize: 4,
    ).skip(1).cast<ScanBatch>().toList();

    expect(batches.map((b) => b.read), [4, 2]);
    expect(batches.expand((b) => b.songs), hasLength(5));
  });

  test('a missing folder finds nothing', () async {
    final messages = await scanLibrary(
      p.join(dir.path, 'missing'),
      {'/old.mp3': (1, 1)},
      scanner: scanner,
    ).toList();

    final found = messages.single as ScanFound;
    expect(found.files, isEmpty);
    expect(found.changed, isEmpty);
  });

  test('runs on an isolate of its own', () async {
    audio('a.mp3');
    audio('b.mp3');

    final messages = await scanLibraryInIsolate(dir.path, {}).toList();

    final found = messages.first as ScanFound;
    expect(found.changed, hasLength(2));
    final songs = [for (final b in messages.skip(1).cast<ScanBatch>()) ...b.songs];
    expect(songs.map((s) => s.title).toSet(), {'a', 'b'});
  });
}
