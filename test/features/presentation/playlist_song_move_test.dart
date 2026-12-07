import 'package:flutter_test/flutter_test.dart';
import 'package:mechanix_music/features/music/presentation/screens/playlist_detail_screen.dart';

/// Applies a move as `PlaylistBloc` does (the `onReorder` convention).
List<String> apply(List<String> paths, ({int from, int to}) move) {
  final result = [...paths];
  var to = move.to;
  if (to > move.from) to -= 1;
  result.insert(to, result.removeAt(move.from));
  return result;
}

void main() {
  const paths = ['1', '2', '3', '4'];

  List<String> drag(int oldIndex, int newIndex, {List<String> shown = paths}) {
    final move = playlistSongMove(paths, shown, oldIndex, newIndex);
    return move == null ? paths : apply(paths, move);
  }

  // newIndex is the final position, as onReorderItem reports it.
  test('song 1 dropped between songs 2 and 3', () {
    expect(drag(0, 1), ['2', '1', '3', '4']);
  });

  test('song 1 dropped between songs 3 and 4', () {
    expect(drag(0, 2), ['2', '3', '1', '4']);
  });

  test('song 1 dropped at the end', () {
    expect(drag(0, 3), ['2', '3', '4', '1']);
  });

  test('song 4 dropped at the top', () {
    expect(drag(3, 0), ['4', '1', '2', '3']);
  });

  test('song 3 dropped between songs 1 and 2', () {
    expect(drag(2, 1), ['1', '3', '2', '4']);
  });

  test('dropped where it was: no move', () {
    expect(playlistSongMove(paths, paths, 1, 1), isNull);
  });

  test('rows that leave out a missing song', () {
    // Song 2 is not in the library, so it is not shown.
    expect(drag(0, 1, shown: ['1', '3', '4']), ['2', '3', '1', '4']);
  });
}
