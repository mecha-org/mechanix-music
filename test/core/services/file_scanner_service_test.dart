import 'dart:io';
import 'dart:typed_data';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:mechanix_music/core/services/artwork_store.dart';
import 'package:mechanix_music/core/services/file_scanner_service.dart';

void main() {
  late Directory dir;
  late Directory artDir;
  late FileScannerService scanner;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('scanner_test_');
    artDir = Directory('${dir.path}/.art');
    scanner = FileScannerService(artwork: ArtworkStore(directory: artDir));
  });

  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  group('buildSongModel', () {
    test('returns null for a missing file', () async {
      expect(await scanner.buildSongModel('${dir.path}/nope.mp3'), isNull);
    });

    test('falls back to the file name when there are no tags', () async {
      // Not a real MP3: reading tags fails, the defaults are used.
      final file = File('${dir.path}/My Song.mp3')
        ..writeAsBytesSync(List.filled(64, 0));

      final song = await scanner.buildSongModel(file.path);

      expect(song, isNotNull);
      expect(song!.path, file.path);
      expect(song.title, 'My Song');
      expect(song.artist, 'Unknown Artist');
      expect(song.album, isNull);
      expect(song.artworkKey, isNull);
      expect(artDir.existsSync(), isFalse);
      expect(song.id, isNotEmpty);
    });

    test('gives every song a new id', () async {
      final file = File('${dir.path}/a.mp3')..writeAsBytesSync([0, 1, 2]);

      final first = await scanner.buildSongModel(file.path);
      final second = await scanner.buildSongModel(file.path);

      expect(first!.id, isNot(second!.id));
    });
  });

  group('scanDirectory', () {
    test('returns nothing for a missing folder', () async {
      expect(await scanner.scanDirectory('${dir.path}/missing'), isEmpty);
    });

    test('scans audio files in the folder and its subfolders', () async {
      File('${dir.path}/a.mp3').writeAsBytesSync([0, 1, 2]);
      File('${dir.path}/b.FLAC').writeAsBytesSync([0, 1, 2]);
      File('${dir.path}/notes.txt').writeAsStringSync('not music');
      Directory('${dir.path}/Artist/Album').createSync(recursive: true);
      File('${dir.path}/Artist/Album/c.mp3').writeAsBytesSync([0, 1, 2]);
      // Hidden files and folders are skipped.
      File('${dir.path}/.d.mp3').writeAsBytesSync([0, 1, 2]);
      Directory('${dir.path}/.trash').createSync();
      File('${dir.path}/.trash/e.mp3').writeAsBytesSync([0, 1, 2]);

      final songs = await scanner.scanDirectory(dir.path);

      expect(songs.values.map((s) => s.title).toSet(), {'a', 'b', 'c'});
      // Keyed by song id.
      for (final MapEntry(:key, :value) in songs.entries) {
        expect(key, value.id);
      }
    });
  });

  group('covers', () {
    late List<(String, bool)> reads;

    /// A scanner whose tag reader reports [album] (null: none) by "Artist"
    /// for every file, with one picture made of [cover] bytes.
    FileScannerService coverScanner({
      String? Function(File file)? album,
      List<int> Function(File file)? cover,
    }) {
      reads = [];
      return FileScannerService(
        artwork: ArtworkStore(directory: artDir),
        readTags: (file, getImage) {
          reads.add((file.path.split('/').last, getImage));
          final meta = AudioMetadata(
            file: file,
            title: file.path.split('/').last,
            artist: 'Artist',
            album: album == null ? 'Album' : album(file),
          );
          if (getImage) {
            final bytes = cover?.call(file) ?? const [0xFF, 0xD8, 0xFF, 1];
            meta.pictures = [
              Picture(
                Uint8List.fromList(bytes),
                'image/jpeg',
                PictureType.coverFront,
              ),
            ];
          }
          return meta;
        },
      );
    }

    List<File> tracks(int count) => [
      for (var i = 1; i <= count; i++)
        File('${dir.path}/$i.flac')..writeAsBytesSync([0]),
    ];

    test("an album's pictures are read once, for its first track", () async {
      final scanner = coverScanner();
      final keys = [
        for (final file in tracks(12))
          (await scanner.buildSongModel(file.path))!.artworkKey,
      ];

      expect(keys.toSet(), hasLength(1));
      expect(keys.first, isNotNull);
      expect(reads.where((r) => r.$2), [('1.flac', true)]);
      // Every track's tags are read without pictures.
      expect(reads.where((r) => !r.$2), hasLength(12));
    });

    test('songs without an album read their own picture', () async {
      final scanner = coverScanner(
        album: (_) => null,
        cover: (file) => [0xFF, 0xD8, 0xFF, file.path.length],
      );
      for (final file in tracks(3)) {
        await scanner.buildSongModel(file.path);
      }

      expect(reads.where((r) => r.$2), hasLength(3));
    });

    test('a deleted cover file is read and saved again', () async {
      final scanner = coverScanner();
      final [first, second] = tracks(2);
      final key = (await scanner.buildSongModel(first.path))!.artworkKey!;
      ArtworkStore(directory: artDir).fileFor(key).deleteSync();

      final again = await scanner.buildSongModel(second.path);

      expect(again!.artworkKey, key);
      expect(ArtworkStore(directory: artDir).fileFor(key).existsSync(), isTrue);
      expect(reads.where((r) => r.$2), hasLength(2));
    });

    test('until an album has a cover, each track is checked for one', () async {
      final scanner = coverScanner(cover: (_) => const []);
      for (final file in tracks(2)) {
        expect((await scanner.buildSongModel(file.path))!.artworkKey, isNull);
      }
      expect(reads.where((r) => r.$2), hasLength(2));
    });
  });
}
