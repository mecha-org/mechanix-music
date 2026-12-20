import 'package:flutter_test/flutter_test.dart';
import 'package:mechanix_music/features/music/data/models/song_model.dart';
import 'package:mechanix_music/features/music/data/services/song_lookup.dart';

SongModel song(String path, String title) =>
    SongModel(id: path, path: path, title: title, artist: 'a');

void main() {
  final library = {'/m/a.mp3': song('/m/a.mp3', 'In library')};
  final files = {
    '/m/a.mp3': song('/m/a.mp3', 'From file'),
    '/folder/b.mp3': song('/folder/b.mp3', 'From file'),
  };
  late List<List<String>> fileReads;

  SongLookup lookup() {
    fileReads = [];
    return SongLookup(
      (paths) async => [for (final p in paths) ?library[p]],
      readFiles: (paths) async {
        fileReads.add(paths);
        return [for (final p in paths) ?files[p]];
      },
    );
  }

  test('a library song comes from the library', () async {
    final songs = lookup();

    expect((await songs.get('/m/a.mp3'))!.title, 'In library');
    expect(fileReads, isEmpty);
  });

  test('a path not in the library gives null, its file is not read', () async {
    final songs = lookup();

    expect(await songs.get('/folder/b.mp3'), isNull);
    expect(fileReads, isEmpty);
  });

  test('a provided folder song is filled in from its file', () async {
    final songs = lookup()
      ..provide([song('/folder/b.mp3', 'b')], placeholders: true);

    expect((await songs.get('/folder/b.mp3'))!.title, 'From file');
    expect(fileReads, [
      ['/folder/b.mp3'],
    ]);
  });
}
