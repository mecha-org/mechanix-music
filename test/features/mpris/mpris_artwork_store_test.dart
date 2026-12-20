import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mechanix_music/core/services/artwork_store.dart';
import 'package:mechanix_music/features/mpris/data/mpris_artwork_store.dart';
import 'package:mechanix_music/features/music/data/models/song_model.dart';

// The 8-byte PNG signature is enough for the store; it doesn't decode.
const _png = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];

SongModel song(String id, {String? artwork}) => SongModel(
  id: id,
  path: '/music/$id.mp3',
  title: id,
  artist: 'a',
  artworkKey: artwork,
);

void main() {
  late Directory directory;
  late ArtworkStore covers;
  late FileMprisArtworkStore store;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('mpris_art_test');
    covers = ArtworkStore(directory: directory);
    store = FileMprisArtworkStore(store: covers);
  });

  tearDown(() {
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  test("gives the song's cover file", () async {
    final key = await covers.save(_png);

    final uri = store.uriFor(song('1', artwork: key))!;

    expect(uri.scheme, 'file');
    expect(uri.path, endsWith('.png'));
    expect(File.fromUri(uri).readAsBytesSync(), _png);
  });

  test('songs without artwork give null', () {
    expect(store.uriFor(song('1')), isNull);
    expect(store.uriFor(song('2', artwork: '')), isNull);
  });

  test('a cover file that is gone gives null', () async {
    final key = await covers.save(_png);
    covers.fileFor(key!).deleteSync();

    expect(store.uriFor(song('1', artwork: key)), isNull);
  });
}
