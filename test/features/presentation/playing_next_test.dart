import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mechanix_music/core/utils/enums.dart';
import 'package:mechanix_music/features/music/bloc/player/player_bloc.dart';
import 'package:mechanix_music/features/music/bloc/player/player_event.dart';
import 'package:mechanix_music/features/music/bloc/player/player_state.dart';
import 'package:mechanix_music/features/music/data/models/song_model.dart';
import 'package:mechanix_music/features/music/data/services/song_lookup.dart';
import 'package:mechanix_music/features/music/presentation/widgets/landing/playing_next.dart';
import 'package:mechanix_music/l10n/music_localizations.dart';
import 'package:mocktail/mocktail.dart';
import 'package:widgets/widgets.dart';

class MockPlaybackBloc extends MockBloc<PlaybackEvent, PlaybackState>
    implements PlaybackBloc {}

final songs = List.generate(
  5,
  (i) => SongModel(id: '$i', path: '/$i.mp3', title: 'Song $i', artist: 'A'),
);

/// Playing [current] of songs 0..4.
PlaybackState playing(int current) => PlaybackState(
  status: PlaybackStatus.playing,
  song: songs[current],
  order: [for (final s in songs) s.path],
  currentIndex: current,
);

void main() {
  late MockPlaybackBloc bloc;
  late StreamController<PlaybackState> states;

  setUpAll(() => registerFallbackValue(const PlaybackPause()));

  setUp(() {
    bloc = MockPlaybackBloc();
    states = StreamController<PlaybackState>.broadcast();
    // Playing 1: song 0 played, songs 2, 3 and 4 to come.
    whenListen(bloc, states.stream, initialState: playing(1));
    // Tiles load their songs by path.
    when(() => bloc.songs).thenReturn(
      SongLookup(
        (paths) async => [
          for (final s in songs)
            if (paths.contains(s.path)) s,
        ],
      ),
    );
  });

  tearDown(() => states.close());

  Future<void> pumpPlayingNext(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: MechanixTheme.dark,
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: BlocProvider<PlaybackBloc>.value(
            value: bloc,
            child: const PlayingNext(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> startEditing(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('playing_next_edit')));
    await tester.pumpAndSettle();
  }

  Finder removeButton(int song) =>
      find.byKey(ValueKey('playing_next_remove_${songs[song].path}'));

  testWidgets('every song but the playing one can be removed', (
    tester,
  ) async {
    await pumpPlayingNext(tester);
    expect(removeButton(2), findsNothing);

    await startEditing(tester);

    expect(removeButton(0), findsOneWidget); // played
    expect(removeButton(1), findsNothing); // playing
    expect(removeButton(2), findsOneWidget); // to come
  });

  testWidgets('× removes the song at its position in the queue', (
    tester,
  ) async {
    await pumpPlayingNext(tester);
    await startEditing(tester);

    await tester.tap(removeButton(3));
    await tester.pump();
    await tester.tap(removeButton(0)); // a played song
    await tester.pump();

    verify(() => bloc.add(const PlaybackQueueRemovedAt(3))).called(1);
    verify(() => bloc.add(const PlaybackQueueRemovedAt(0))).called(1);
  });

  testWidgets('played songs are not dimmed', (tester) async {
    await pumpPlayingNext(tester);

    expect(
      find.ancestor(
        of: find.byKey(ValueKey('playing_next_${songs[0].path}')),
        matching: find.byWidgetPredicate((w) => w is Opacity && w.opacity < 1),
      ),
      findsNothing,
    );
  });

  testWidgets('× can be reached and pressed with the keyboard', (
    tester,
  ) async {
    await pumpPlayingNext(tester);
    await startEditing(tester);

    // Whether focus is on a × (its key starts with playing_next_remove_).
    bool removeFocused() {
      var found = false;
      FocusManager.instance.primaryFocus?.context?.visitAncestorElements((e) {
        final key = e.widget.key;
        found =
            key is ValueKey<String> &&
            key.value.startsWith('playing_next_remove_');
        return !found;
      });
      return found;
    }
    for (var i = 0; i < 10 && !removeFocused(); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    expect(removeFocused(), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();

    // The first × is song 0's, the played song.
    verify(() => bloc.add(const PlaybackQueueRemovedAt(0))).called(1);
  });

  testWidgets('drops map to positions in the whole queue', (tester) async {
    await pumpPlayingNext(tester);
    await startEditing(tester);
    final list = tester.widget<ReorderableListView>(
      find.byType(ReorderableListView),
    );

    // Positions in the whole list: 0 played, 1 playing, 2..4 to come.
    list.onReorderItem!(4, 2); // a song to come
    list.onReorderItem!(0, 3); // a played song
    list.onReorderItem!(1, 4); // the playing song

    final added = verify(() => bloc.add(captureAny())).captured;
    expect(added.whereType<PlaybackQueueMovedTo>(), const [
      PlaybackQueueMovedTo(4, 2),
      PlaybackQueueMovedTo(0, 3),
      PlaybackQueueMovedTo(1, 4),
    ]);
  });

  testWidgets('editing ends when only the playing song is left', (
    tester,
  ) async {
    await pumpPlayingNext(tester);
    await startEditing(tester);
    expect(removeButton(2), findsOneWidget);

    // Only the playing song is left: nothing to remove.
    states.add(
      PlaybackState(
        status: PlaybackStatus.playing,
        song: songs[4],
        order: [songs[4].path],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('playing_next_edit')), findsNothing);
    expect(removeButton(4), findsNothing);

    // Songs to come again: not editing until asked.
    states.add(playing(1));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('playing_next_edit')), findsOneWidget);
    expect(removeButton(2), findsNothing);
  });

  testWidgets('tiles show their songs, loaded by path', (tester) async {
    await pumpPlayingNext(tester);

    expect(find.text('Song 1'), findsOneWidget);
    expect(find.text('Song 2'), findsOneWidget);
  });

  testWidgets('browsed files show their file name, then their tags', (
    tester,
  ) async {
    // A browsed folder: nothing in the library, tags read from the files.
    final lookup = SongLookup(
      (paths) async => const [],
      readFiles: (paths) async => [
        for (final path in paths)
          SongModel(id: path, path: path, title: 'Tagged $path', artist: 'A'),
      ],
    );
    lookup.provide([
      for (final s in songs)
        SongModel(id: s.path, path: s.path, title: 'file ${s.id}', artist: ''),
    ], placeholders: true);
    when(() => bloc.songs).thenReturn(lookup);

    await pumpPlayingNext(tester);

    expect(find.text('Tagged /2.mp3'), findsOneWidget);
    expect(find.text('file 2'), findsNothing);
  });

  testWidgets('the count is the songs to come', (tester) async {
    await pumpPlayingNext(tester);

    // Songs 2, 3 and 4.
    expect(find.text('[03]'), findsOneWidget);
  });

  testWidgets('tapping a song to come plays it', (tester) async {
    await pumpPlayingNext(tester);

    await tester.tap(find.byKey(ValueKey('playing_next_${songs[2].path}')));
    await tester.pump();

    verify(() => bloc.add(PlaybackPlay(songs[2]))).called(1);
  });

  testWidgets('tapping a "play next" song plays it from the queue', (
    tester,
  ) async {
    // Playing 1, song 4 queued to play next: it comes right after song 1.
    whenListen(
      bloc,
      states.stream,
      initialState: playing(1).copyWith(playNext: [songs[4].path]),
    );
    await pumpPlayingNext(tester);

    await tester.tap(
      find.byKey(ValueKey('playing_next_${songs[4].path}')).first,
    );
    await tester.pump();

    verify(() => bloc.add(const PlaybackPlayQueued(0))).called(1);
  });
}
