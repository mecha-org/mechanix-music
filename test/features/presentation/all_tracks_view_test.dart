import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mechanix_music/core/utils/enums.dart';
import 'package:mechanix_music/features/music/bloc/player/player_bloc.dart';
import 'package:mechanix_music/features/music/bloc/player/player_event.dart';
import 'package:mechanix_music/features/music/bloc/player/player_state.dart';
import 'package:mechanix_music/features/music/bloc/song_bloc.dart';
import 'package:mechanix_music/features/music/bloc/song_event.dart';
import 'package:mechanix_music/features/music/bloc/song_state.dart';
import 'package:mechanix_music/features/music/data/models/scan_progress.dart';
import 'package:mechanix_music/features/music/data/models/song_model.dart';
import 'package:mechanix_music/features/music/presentation/widgets/all_tracks/all_tracks_view.dart';
import 'package:mechanix_music/l10n/music_localizations.dart';
import 'package:mocktail/mocktail.dart';
import 'package:widgets/widgets.dart';

class MockSongBloc extends MockBloc<SongEvent, SongState> implements SongBloc {}

class MockPlaybackBloc extends MockBloc<PlaybackEvent, PlaybackState>
    implements PlaybackBloc {}

void main() {
  late MockSongBloc bloc;

  setUp(() => bloc = MockSongBloc());

  Future<void> pump(WidgetTester tester, SongState state) async {
    whenListen(bloc, const Stream<SongState>.empty(), initialState: state);
    await tester.pumpWidget(
      MaterialApp(
        theme: MechanixTheme.dark,
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: BlocProvider<SongBloc>.value(
            value: bloc,
            child: const AllTracksView(),
          ),
        ),
      ),
    );
  }

  testWidgets('an empty library says where to put songs', (tester) async {
    await pump(tester, const SongLoaded(songs: [], hasMore: false));

    expect(
      find.text('Copy songs into ~/Music and they’ll appear here'),
      findsOneWidget,
    );
  });

  testWidgets('a first scan shows its progress', (tester) async {
    await pump(
      tester,
      const SongLoaded(
        songs: [],
        hasMore: false,
        scan: ScanProgress(done: 120, total: 850),
      ),
    );

    expect(find.text('Scanning music… 120 of 850'), findsOneWidget);
    final bar = tester.widget<LinearProgressIndicator>(
      find.byType(LinearProgressIndicator),
    );
    expect(bar.value, closeTo(120 / 850, 1e-9));
  });

  testWidgets('a library that cannot be opened offers a retry', (
    tester,
  ) async {
    await pump(tester, const SongError(SongErrorType.openFailed));

    expect(find.text('Could not open the music library'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('all_tracks_retry')));
    verify(() => bloc.add(const SongInitialized())).called(1);
  });

  testWidgets('scan progress does not rebuild the list', (tester) async {
    final songs = [
      for (var i = 0; i < 3; i++)
        SongModel(id: '$i', path: '/m/$i.mp3', title: 'Song $i', artist: 'A'),
    ];
    final states = StreamController<SongState>();
    addTearDown(states.close);
    whenListen(
      bloc,
      states.stream,
      initialState: SongLoaded(
        songs: songs,
        hasMore: false,
        scan: const ScanProgress(done: 50, total: 150),
      ),
    );
    final playback = MockPlaybackBloc();
    whenListen(
      playback,
      const Stream<PlaybackState>.empty(),
      initialState: const PlaybackState(),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: MechanixTheme.dark,
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: MultiBlocProvider(
            providers: [
              BlocProvider<SongBloc>.value(value: bloc),
              BlocProvider<PlaybackBloc>.value(value: playback),
            ],
            child: const AllTracksView(),
          ),
        ),
      ),
    );
    final list = tester.widget<ListView>(find.byType(ListView));

    states.add(
      SongLoaded(
        songs: songs,
        hasMore: false,
        scan: const ScanProgress(done: 100, total: 150),
      ),
    );
    await tester.pump();

    expect(find.text('Scanning music… 100 of 150'), findsOneWidget);
    // The same list widget: not rebuilt.
    expect(tester.widget<ListView>(find.byType(ListView)), same(list));
  });
}
