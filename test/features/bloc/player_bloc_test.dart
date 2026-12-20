import 'dart:async';
import 'dart:math';

import 'package:mechanix_music/core/exceptions/app_exceptions.dart';
import 'package:mechanix_music/core/utils/constants.dart';
import 'package:mechanix_music/core/utils/enums.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mechanix_music/features/music/bloc/player/player_bloc.dart';
import 'package:mechanix_music/features/music/bloc/player/player_event.dart';
import 'package:mechanix_music/features/music/bloc/player/player_state.dart';
import 'package:mechanix_music/features/music/bloc/song_bloc.dart';
import 'package:mechanix_music/features/music/bloc/song_event.dart';
import 'package:mechanix_music/features/music/bloc/song_state.dart';
import 'package:mechanix_music/features/music/data/models/playback_session.dart';
import 'package:mechanix_music/features/music/data/models/scan_progress.dart';
import 'package:mechanix_music/features/music/data/models/song_change.dart';
import 'package:mechanix_music/features/music/data/models/song_model.dart';
import 'package:mechanix_music/features/music/data/repository/playback_repository.dart';
import 'package:mechanix_music/features/music/data/repository/song_repository.dart';
import 'package:mechanix_music/features/music/data/services/session_store.dart';
import 'package:mocktail/mocktail.dart';

class MockPlaybackRepository extends Mock implements PlaybackRepository {}

class MockSongBloc extends MockBloc<SongEvent, SongState> implements SongBloc {}

class MockSongRepository extends Mock implements SongRepository {}

/// A [SessionStore] in memory: [load] answers [loaded] (or waits for
/// [loading]), saves are recorded.
class MemorySessionStore extends SessionStore {
  MemorySessionStore({this.loaded, this.loading});

  PlaybackSession? loaded;
  Completer<PlaybackSession?>? loading;
  final players = <SessionPlayer>[];
  final queues = <SessionQueue>[];

  @override
  Future<PlaybackSession?> load() async =>
      loading != null ? loading!.future : loaded;

  @override
  Future<void> savePlayer(SessionPlayer player) async => players.add(player);

  @override
  Future<void> saveQueue(SessionQueue queue) async => queues.add(queue);
}

SongModel song(String id) => SongModel(
  id: id,
  path: '/$id.mp3',
  title: 'Title $id',
  artist: 'artist-$id',
);

List<String> paths(Iterable<SongModel> songs) => [
  for (final s in songs) s.path,
];

// Shared instances: PlaybackState compares SongModel by identity (it is not
// Equatable), and the bloc loads songs by path from [byPath].
final list10 = List.generate(10, (i) => song('$i'));
final list5 = list10.sublist(0, 5);
final outsider = song('outsider');
final byPath = {
  for (final s in [...list10, outsider]) s.path: s,
};
final p5 = paths(list5);
final p10 = paths(list10);

void main() {
  late MockPlaybackRepository repo;
  late MockSongBloc songBloc;
  late MockSongRepository songRepo;
  late StreamController<SongState> songStateController;
  late StreamController<Duration> durationController;
  late StreamController<void> completeController;
  late StreamController<List<String>> removedController;
  late StreamController<SongChange> changedController;
  late StreamController<void> libraryController;
  late StreamController<ScanProgress?> scanController;
  late StreamController<Duration> positionController;

  setUpAll(() {
    registerFallbackValue(Duration.zero);
    registerFallbackValue(<String>[]);
    registerFallbackValue(SongSort.title);
  });

  void configureSongBloc(SongState initial) {
    whenListen(songBloc, songStateController.stream, initialState: initial);
  }

  /// The library order [getSongPaths] returns.
  void libraryIs(List<String> order) => when(
    () => songRepo.getSongPaths(sort: any(named: 'sort')),
  ).thenAnswer((_) async => order);

  setUp(() {
    repo = MockPlaybackRepository();
    songBloc = MockSongBloc();
    songRepo = MockSongRepository();
    songStateController = StreamController<SongState>.broadcast();
    durationController = StreamController<Duration>.broadcast();
    completeController = StreamController<void>.broadcast();
    removedController = StreamController<List<String>>.broadcast();
    changedController = StreamController<SongChange>.broadcast();
    libraryController = StreamController<void>.broadcast();
    scanController = StreamController<ScanProgress?>.broadcast();
    positionController = StreamController<Duration>.broadcast();

    var isPlaying = false;
    when(() => repo.isPlaying).thenAnswer((_) => isPlaying);

    when(
      () => repo.onDurationChanged,
    ).thenAnswer((_) => durationController.stream);
    when(
      () => repo.onPositionChanged,
    ).thenAnswer((_) => positionController.stream);
    when(
      () => repo.onSongComplete,
    ).thenAnswer((_) => completeController.stream);
    when(() => repo.play(any())).thenAnswer((_) async {
      isPlaying = true;
    });
    when(() => repo.pause()).thenAnswer((_) async {
      isPlaying = false;
    });
    when(() => repo.resume()).thenAnswer((_) async {
      isPlaying = true;
    });
    when(() => repo.seek(any())).thenAnswer((_) async {});
    when(() => repo.stop()).thenAnswer((_) async {
      isPlaying = false;
    });
    when(() => repo.dispose()).thenAnswer((_) async {});
    when(() => repo.getDuration()).thenAnswer((_) async => null);
    when(() => repo.prepare(any(), position: any(named: 'position'))).thenAnswer((_) async {});
    when(
      () => repo.getCurrentPosition(),
    ).thenAnswer((_) async => Duration.zero);

    when(() => songBloc.songRepository).thenReturn(songRepo);
    when(
      () => songRepo.onSongsRemoved,
    ).thenAnswer((_) => removedController.stream);
    when(
      () => songRepo.onSongChanged,
    ).thenAnswer((_) => changedController.stream);
    when(
      () => songRepo.onLibraryChanged,
    ).thenAnswer((_) => libraryController.stream);
    when(
      () => songRepo.onScanProgress,
    ).thenAnswer((_) => scanController.stream);
    when(() => songRepo.deleteSongByPath(any())).thenAnswer((_) async {});
    when(() => songRepo.readSongFiles(any())).thenAnswer((_) async => []);
    when(() => songRepo.getSongsByPaths(any())).thenAnswer(
      (invocation) async => [
        for (final path in invocation.positionalArguments.first as List<String>)
          ?byPath[path],
      ],
    );
    libraryIs(p5);

    configureSongBloc(const SongInitial());
  });

  tearDown(() async {
    await songStateController.close();
    await durationController.close();
    await completeController.close();
    await removedController.close();
    await changedController.close();
    await libraryController.close();
    await scanController.close();
    await positionController.close();
  });

  PlaybackBloc buildBloc() => PlaybackBloc(repo, songBloc);

  group('construction', () {
    test('starts with an empty queue when SongBloc is not loaded', () {
      final bloc = buildBloc();
      addTearDown(bloc.close);

      expect(bloc.state.status, PlaybackStatus.initial);
      expect(bloc.state.order, isEmpty);
      expect(bloc.state.song, isNull);
      verifyNever(() => songRepo.getSongPaths(sort: any(named: 'sort')));
    });

    test('reads the library order when SongBloc is loaded', () async {
      configureSongBloc(SongLoaded(songs: list5, hasMore: true));

      final bloc = buildBloc();
      addTearDown(bloc.close);
      await pumpEventQueue();

      expect(bloc.state.order, p5);
      expect(bloc.state.followsLibrary, isTrue);
    });
  });

  group('PlaybackPlay', () {
    late Completer<Set<String>> removal;
    setUp(() => removal = Completer<Set<String>>());

    blocTest<PlaybackBloc, PlaybackState>(
      'emits [loading, playing] and plays the selected song',
      build: buildBloc,
      seed: () => PlaybackState(order: p5),
      act: (bloc) => bloc.add(PlaybackPlay(list5[2])),
      wait: const Duration(milliseconds: 450),
      expect: () => [
        PlaybackState(
          status: PlaybackStatus.loading,
          song: list5[2],
          order: p5,
          currentIndex: 2,
        ),
        PlaybackState(
          status: PlaybackStatus.playing,
          song: list5[2],
          order: p5,
          currentIndex: 2,
        ),
      ],
      verify: (_) => verify(() => repo.play(list5[2].path)).called(1),
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'uses index -1 when the song is not in the queue',
      build: buildBloc,
      seed: () => PlaybackState(order: p5),
      act: (bloc) => bloc.add(PlaybackPlay(outsider)),
      wait: const Duration(milliseconds: 450),
      expect: () => [
        PlaybackState(
          status: PlaybackStatus.loading,
          song: outsider,
          order: p5,
          currentIndex: -1,
        ),
        PlaybackState(
          status: PlaybackStatus.playing,
          song: outsider,
          order: p5,
          currentIndex: -1,
        ),
      ],
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'plays a song by path',
      build: buildBloc,
      seed: () => PlaybackState(order: p5),
      act: (bloc) => bloc.add(PlaybackPlayPath(list5[3].path)),
      wait: const Duration(milliseconds: 450),
      verify: (bloc) {
        verify(() => repo.play(list5[3].path)).called(1);
        expect(bloc.state.song, same(list5[3]));
        expect(bloc.state.currentIndex, 3);
      },
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'plays nothing for a path that is not in the library',
      build: buildBloc,
      seed: () => PlaybackState(order: p5),
      act: (bloc) => bloc.add(const PlaybackPlayPath('/gone.mp3')),
      wait: const Duration(milliseconds: 450),
      expect: () => const <PlaybackState>[],
      verify: (_) => verifyNever(() => repo.play(any())),
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'emits [loading, failure] when the repository throws',
      setUp: () => when(() => repo.play(any())).thenThrow(Exception('boom')),
      build: buildBloc,
      seed: () => PlaybackState(order: p5),
      act: (bloc) => bloc.add(PlaybackPlay(list5[2])),
      wait: const Duration(milliseconds: 450),
      expect: () => [
        PlaybackState(
          status: PlaybackStatus.loading,
          song: list5[2],
          order: p5,
          currentIndex: 2,
        ),
        isA<PlaybackState>()
            .having((s) => s.status, 'status', PlaybackStatus.failure)
            .having((s) => s.errorType, 'errorType', PlaybackErrorType.unknown),
      ],
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'emits [loading, failure] and removes the missing song when file not found occurs',
      setUp: () {
        // The repository throws this when the file is gone; a generic
        // exception is reported as an unknown error instead.
        when(
          () => repo.play(list5[2].path),
        ).thenThrow(PlaybackFileNotFoundException('File not found'));
        when(
          () => songRepo.removeMissingSongs(any()),
        ).thenAnswer((_) async => {list5[2].path});
      },
      build: buildBloc,
      seed: () => PlaybackState(order: p5),
      act: (bloc) => bloc.add(PlaybackPlay(list5[2])),
      wait: const Duration(milliseconds: 450),
      expect: () => [
        PlaybackState(
          status: PlaybackStatus.loading,
          song: list5[2],
          order: p5,
          currentIndex: 2,
        ),
        isA<PlaybackState>()
            .having((s) => s.status, 'status', PlaybackStatus.failure)
            .having(
              (s) => s.errorType,
              'errorType',
              PlaybackErrorType.fileDeleted,
            ),
        // It moves on to the next song.
        isA<PlaybackState>()
            .having((s) => s.status, 'status', PlaybackStatus.loading)
            .having((s) => s.song, 'song', list5[3]),
      ],
      verify: (_) {
        verify(
          () => songRepo.removeMissingSongs([
            list5[2].path,
            list5[3].path,
            list5[4].path,
          ]),
        ).called(1);
      },
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'checks a limited number of songs for missing files at once',
      setUp: () {
        when(
          () => repo.play(any()),
        ).thenThrow(PlaybackFileNotFoundException('File not found'));
        when(
          () => songRepo.removeMissingSongs(any()),
        ).thenAnswer((_) => removal.future);
      },
      build: buildBloc,
      seed: () =>
          PlaybackState(order: [for (var i = 0; i < 200; i++) '/many/$i.mp3']),
      act: (bloc) => bloc.add(PlaybackPlay(song('first'))),
      wait: const Duration(milliseconds: 450),
      verify: (_) {
        final checked =
            verify(
                  () => songRepo.removeMissingSongs(captureAny()),
                ).captured.single
                as List<String>;
        // The song itself and the next 50.
        expect(checked, hasLength(51));
        expect(checked.first, '/first.mp3');
      },
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'skips every missing song at once, with one failure',
      setUp: () {
        when(
          () => repo.play(any(that: isNot(list5[4].path))),
        ).thenThrow(PlaybackFileNotFoundException('File not found'));
        when(
          () => songRepo.removeMissingSongs(any()),
        ).thenAnswer((_) async => {list5[2].path, list5[3].path});
      },
      build: buildBloc,
      seed: () => PlaybackState(order: p5),
      act: (bloc) => bloc.add(PlaybackPlay(list5[2])),
      wait: const Duration(milliseconds: 950),
      verify: (bloc) {
        expect(bloc.state.song, list5[4]);
        expect(bloc.state.status, PlaybackStatus.playing);
        verifyNever(() => repo.play(list5[3].path));
      },
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'keeps a song picked while the missing files are checked',
      setUp: () {
        when(
          () => repo.play(list5[2].path),
        ).thenThrow(PlaybackFileNotFoundException('File not found'));
        when(
          () => songRepo.removeMissingSongs(any()),
        ).thenAnswer((_) => removal.future);
      },
      build: buildBloc,
      seed: () => PlaybackState(order: p5),
      act: (bloc) async {
        bloc.add(PlaybackPlay(list5[2]));
        await Future<void>.delayed(const Duration(milliseconds: 450));
        bloc.add(PlaybackPlay(list5[0]));
        await Future<void>.delayed(const Duration(milliseconds: 450));
        removal.complete({list5[2].path});
      },
      wait: const Duration(milliseconds: 450),
      verify: (bloc) {
        expect(bloc.state.song, list5[0]);
        verifyNever(() => repo.play(list5[3].path));
      },
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'stops when no song after the missing one is left',
      setUp: () {
        when(
          () => repo.play(any()),
        ).thenThrow(PlaybackFileNotFoundException('File not found'));
        when(
          () => songRepo.removeMissingSongs(any()),
        ).thenAnswer((_) async => {list5[3].path, list5[4].path});
      },
      build: buildBloc,
      seed: () => PlaybackState(order: p5),
      act: (bloc) => bloc.add(PlaybackPlay(list5[3])),
      wait: const Duration(milliseconds: 450),
      verify: (bloc) => expect(bloc.state.status, PlaybackStatus.stopped),
    );
  });

  group('PlaybackPause', () {
    blocTest<PlaybackBloc, PlaybackState>(
      'emits paused on success',
      build: buildBloc,
      seed: () => PlaybackState(
        status: PlaybackStatus.playing,
        song: list5[1],
        order: p5,
        currentIndex: 1,
      ),
      act: (bloc) => bloc.add(const PlaybackPause()),
      expect: () => [
        PlaybackState(
          status: PlaybackStatus.paused,
          song: list5[1],
          order: p5,
          currentIndex: 1,
        ),
      ],
      verify: (_) => verify(() => repo.pause()).called(1),
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'emits failure when the repository throws',
      setUp: () => when(() => repo.pause()).thenThrow(Exception('pause err')),
      build: buildBloc,
      seed: () => PlaybackState(status: PlaybackStatus.playing, song: list5[0]),
      act: (bloc) => bloc.add(const PlaybackPause()),
      expect: () => [
        isA<PlaybackState>().having(
          (s) => s.status,
          'status',
          PlaybackStatus.failure,
        ),
      ],
    );
  });

  group('PlaybackResume', () {
    blocTest<PlaybackBloc, PlaybackState>(
      'emits playing on success',
      build: buildBloc,
      seed: () => PlaybackState(status: PlaybackStatus.paused, song: list5[0]),
      act: (bloc) => bloc.add(const PlaybackResume()),
      expect: () => [
        PlaybackState(status: PlaybackStatus.playing, song: list5[0]),
      ],
      verify: (_) => verify(() => repo.resume()).called(1),
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'emits failure when the repository throws',
      setUp: () => when(() => repo.resume()).thenThrow(Exception('resume err')),
      build: buildBloc,
      seed: () => PlaybackState(status: PlaybackStatus.paused, song: list5[0]),
      act: (bloc) => bloc.add(const PlaybackResume()),
      expect: () => [
        isA<PlaybackState>().having(
          (s) => s.status,
          'status',
          PlaybackStatus.failure,
        ),
      ],
    );
  });

  group('PlaybackSeek', () {
    blocTest<PlaybackBloc, PlaybackState>(
      'seeks without emitting a new state on success',
      build: buildBloc,
      seed: () => PlaybackState(status: PlaybackStatus.playing, song: list5[0]),
      act: (bloc) => bloc.add(const PlaybackSeek(Duration(seconds: 30))),
      expect: () => const <PlaybackState>[],
      verify: (_) =>
          verify(() => repo.seek(const Duration(seconds: 30))).called(1),
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'emits failure when seeking throws',
      setUp: () =>
          when(() => repo.seek(any())).thenThrow(Exception('seek err')),
      build: buildBloc,
      seed: () => PlaybackState(status: PlaybackStatus.playing, song: list5[0]),
      act: (bloc) => bloc.add(const PlaybackSeek(Duration(seconds: 30))),
      expect: () => [
        isA<PlaybackState>().having(
          (s) => s.status,
          'status',
          PlaybackStatus.failure,
        ),
      ],
    );
  });

  group('PlaybackSeekBy', () {
    const length = Duration(minutes: 3);
    PlaybackState playing() => PlaybackState(
      status: PlaybackStatus.playing,
      song: list5[0],
      songDuration: length,
    );

    void positionAt(Duration position) =>
        when(() => repo.getCurrentPosition()).thenAnswer((_) async => position);

    blocTest<PlaybackBloc, PlaybackState>(
      'seeks from the current position',
      setUp: () => positionAt(const Duration(seconds: 30)),
      build: buildBloc,
      seed: playing,
      act: (bloc) => bloc.add(const PlaybackSeekBy(Duration(seconds: 10))),
      verify: (_) =>
          verify(() => repo.seek(const Duration(seconds: 40))).called(1),
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'stops at the start of the song',
      setUp: () => positionAt(const Duration(seconds: 4)),
      build: buildBloc,
      seed: playing,
      act: (bloc) => bloc.add(const PlaybackSeekBy(Duration(seconds: -10))),
      verify: (_) => verify(() => repo.seek(Duration.zero)).called(1),
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'stops at the end of the song',
      setUp: () => positionAt(const Duration(minutes: 2, seconds: 55)),
      build: buildBloc,
      seed: playing,
      act: (bloc) => bloc.add(const PlaybackSeekBy(Duration(seconds: 10))),
      verify: (_) => verify(() => repo.seek(length)).called(1),
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'quick repeats add up',
      setUp: () {
        var position = const Duration(seconds: 30);
        when(() => repo.getCurrentPosition()).thenAnswer((_) async => position);
        when(() => repo.seek(any())).thenAnswer((invocation) async {
          position = invocation.positionalArguments.first as Duration;
        });
      },
      build: buildBloc,
      seed: playing,
      act: (bloc) => bloc
        ..add(const PlaybackSeekBy(Duration(seconds: 10)))
        ..add(const PlaybackSeekBy(Duration(seconds: 10))),
      verify: (_) =>
          verify(() => repo.seek(const Duration(seconds: 50))).called(1),
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'does nothing while the length is not known yet',
      build: buildBloc,
      seed: () => PlaybackState(status: PlaybackStatus.loading, song: list5[0]),
      act: (bloc) => bloc.add(const PlaybackSeekBy(Duration(seconds: 10))),
      verify: (_) => verifyNever(() => repo.seek(any())),
    );
  });

  group('PlaybackStop', () {
    blocTest<PlaybackBloc, PlaybackState>(
      'stops and keeps the queue, to play again from its start',
      build: buildBloc,
      seed: () => PlaybackState(
        status: PlaybackStatus.playing,
        song: list5[2],
        order: p5,
        currentIndex: 2,
        playNext: [outsider.path],
      ),
      act: (bloc) => bloc.add(const PlaybackStop()),
      expect: () => [PlaybackState(status: PlaybackStatus.stopped, order: p5)],
      verify: (bloc) {
        verify(() => repo.stop()).called(1);
        expect(bloc.state.upNext, p5);
      },
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'emits failure when stopping throws',
      setUp: () => when(() => repo.stop()).thenThrow(Exception('stop err')),
      build: buildBloc,
      seed: () => const PlaybackState(status: PlaybackStatus.playing),
      act: (bloc) => bloc.add(const PlaybackStop()),
      expect: () => [
        isA<PlaybackState>().having(
          (s) => s.status,
          'status',
          PlaybackStatus.failure,
        ),
      ],
    );
  });

  group('PlaybackPlayNext', () {
    blocTest<PlaybackBloc, PlaybackState>(
      'plays the next song',
      build: buildBloc,
      seed: () => PlaybackState(
        status: PlaybackStatus.playing,
        song: list10[0],
        order: p10,
        currentIndex: 0,
      ),
      act: (bloc) => bloc.add(const PlaybackPlayNext()),
      wait: const Duration(milliseconds: 450),
      expect: () => [
        PlaybackState(
          status: PlaybackStatus.loading,
          song: list10[1],
          order: p10,
          currentIndex: 1,
        ),
        PlaybackState(
          status: PlaybackStatus.playing,
          song: list10[1],
          order: p10,
          currentIndex: 1,
        ),
      ],
      verify: (_) => verify(() => repo.play(list10[1].path)).called(1),
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'does nothing when there is no next song',
      build: buildBloc,
      seed: () => PlaybackState(
        status: PlaybackStatus.playing,
        song: list5[4],
        order: p5,
        currentIndex: 4,
      ),
      act: (bloc) => bloc.add(const PlaybackPlayNext()),
      expect: () => const <PlaybackState>[],
      verify: (_) => verifyNever(() => repo.play(any())),
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'emits failure when playing the next song throws',
      setUp: () =>
          when(() => repo.play(any())).thenThrow(Exception('next err')),
      build: buildBloc,
      seed: () => PlaybackState(
        status: PlaybackStatus.playing,
        song: list10[0],
        order: p10,
        currentIndex: 0,
      ),
      act: (bloc) => bloc.add(const PlaybackPlayNext()),
      wait: const Duration(milliseconds: 450),
      expect: () => [
        PlaybackState(
          status: PlaybackStatus.loading,
          song: list10[1],
          order: p10,
          currentIndex: 1,
        ),
        isA<PlaybackState>().having(
          (s) => s.status,
          'status',
          PlaybackStatus.failure,
        ),
      ],
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'loads the next song by path once',
      build: buildBloc,
      seed: () => PlaybackState(
        status: PlaybackStatus.playing,
        song: list10[0],
        order: p10,
        currentIndex: 0,
      ),
      act: (bloc) => bloc.add(const PlaybackPlayNext()),
      wait: const Duration(milliseconds: 450),
      verify: (_) =>
          verify(() => songRepo.getSongsByPaths([list10[1].path])).called(1),
    );
  });

  group('PlaybackPlayPrevious', () {
    blocTest<PlaybackBloc, PlaybackState>(
      'plays the previous song',
      build: buildBloc,
      seed: () => PlaybackState(
        status: PlaybackStatus.playing,
        song: list5[2],
        order: p5,
        currentIndex: 2,
      ),
      act: (bloc) => bloc.add(const PlaybackPlayPrevious()),
      wait: const Duration(milliseconds: 450),
      expect: () => [
        PlaybackState(
          status: PlaybackStatus.loading,
          song: list5[1],
          order: p5,
          currentIndex: 1,
        ),
        PlaybackState(
          status: PlaybackStatus.playing,
          song: list5[1],
          order: p5,
          currentIndex: 1,
        ),
      ],
      verify: (_) => verify(() => repo.play(list5[1].path)).called(1),
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'does nothing when there is no previous song',
      build: buildBloc,
      seed: () => PlaybackState(
        status: PlaybackStatus.playing,
        song: list5[0],
        order: p5,
        currentIndex: 0,
      ),
      act: (bloc) => bloc.add(const PlaybackPlayPrevious()),
      expect: () => const <PlaybackState>[],
      verify: (_) => verifyNever(() => repo.play(any())),
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'emits failure when playing the previous song throws',
      setUp: () =>
          when(() => repo.play(any())).thenThrow(Exception('prev err')),
      build: buildBloc,
      seed: () => PlaybackState(
        status: PlaybackStatus.playing,
        song: list5[2],
        order: p5,
        currentIndex: 2,
      ),
      act: (bloc) => bloc.add(const PlaybackPlayPrevious()),
      wait: const Duration(milliseconds: 450),
      expect: () => [
        PlaybackState(
          status: PlaybackStatus.loading,
          song: list5[1],
          order: p5,
          currentIndex: 1,
        ),
        isA<PlaybackState>().having(
          (s) => s.status,
          'status',
          PlaybackStatus.failure,
        ),
      ],
    );
  });

  group('queue sources', () {
    blocTest<PlaybackBloc, PlaybackState>(
      'playing from All tracks queues the whole library',
      build: buildBloc,
      act: (bloc) => bloc.add(PlaybackPlayFromLibrary(list5[2])),
      wait: const Duration(milliseconds: 450),
      expect: () => [
        PlaybackState(order: p5),
        PlaybackState(
          status: PlaybackStatus.loading,
          song: list5[2],
          order: p5,
          currentIndex: 2,
        ),
        PlaybackState(
          status: PlaybackStatus.playing,
          song: list5[2],
          order: p5,
          currentIndex: 2,
        ),
      ],
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'reads the library in the All tracks sort',
      setUp: () => configureSongBloc(
        const SongLoaded(songs: [], hasMore: false, sort: SongSort.artist),
      ),
      build: buildBloc,
      act: (bloc) => bloc.add(PlaybackPlayFromLibrary(list5[0])),
      wait: const Duration(milliseconds: 450),
      verify: (_) => verify(
        () => songRepo.getSongPaths(sort: SongSort.artist),
      ).called(greaterThan(0)),
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'playing from a playlist queues the playlist',
      build: buildBloc,
      seed: () => PlaybackState(order: p5),
      act: (bloc) =>
          bloc.add(PlaybackPlayFromList(list5[3], [p5[0], p5[3], p5[1]])),
      wait: const Duration(milliseconds: 450),
      expect: () => [
        PlaybackState(order: [p5[0], p5[3], p5[1]], followsLibrary: false),
        PlaybackState(
          status: PlaybackStatus.loading,
          song: list5[3],
          order: [p5[0], p5[3], p5[1]],
          currentIndex: 1,
          followsLibrary: false,
        ),
        PlaybackState(
          status: PlaybackStatus.playing,
          song: list5[3],
          order: [p5[0], p5[3], p5[1]],
          currentIndex: 1,
          followsLibrary: false,
        ),
      ],
    );

    group('songs outside the library (a browsed folder)', () {
      SongModel file(String name) => SongModel(
        id: '/folder/$name',
        path: '/folder/$name',
        title: name,
        artist: 'Local File',
        album: 'folder',
      );
      final a = file('a.mp3');
      final b = file('b.mp3');

      blocTest<PlaybackBloc, PlaybackState>(
        'queues the given songs',
        build: buildBloc,
        act: (bloc) => bloc.add(PlaybackPlayFromSongs(a, [a, b])),
        wait: const Duration(milliseconds: 450),
        expect: () => [
          PlaybackState(order: [a.path, b.path], followsLibrary: false),
          PlaybackState(
            status: PlaybackStatus.loading,
            song: a,
            order: [a.path, b.path],
            followsLibrary: false,
          ),
          PlaybackState(
            status: PlaybackStatus.playing,
            song: a,
            order: [a.path, b.path],
            followsLibrary: false,
          ),
        ],
      );

      blocTest<PlaybackBloc, PlaybackState>(
        'plays the next one although it is not in the library',
        build: buildBloc,
        act: (bloc) async {
          bloc.add(PlaybackPlayFromSongs(a, [a, b]));
          await Future<void>.delayed(const Duration(milliseconds: 450));
          bloc.add(const PlaybackPlayNext());
        },
        wait: const Duration(milliseconds: 450),
        verify: (bloc) {
          expect(bloc.state.song, b);
          verify(() => repo.play(b.path)).called(1);
        },
      );

      blocTest<PlaybackBloc, PlaybackState>(
        'the playing song gets its details from the file',
        setUp: () => when(() => songRepo.readSongFiles([a.path])).thenAnswer(
          (_) async => [
            SongModel(
              id: 'tagged',
              path: a.path,
              title: 'Tagged title',
              artist: 'Tagged artist',
              duration: '03:10',
            ),
          ],
        ),
        build: buildBloc,
        act: (bloc) => bloc.add(PlaybackPlayFromSongs(a, [a, b])),
        wait: const Duration(milliseconds: 450),
        verify: (bloc) {
          expect(bloc.state.song?.title, 'Tagged title');
          expect(bloc.state.song?.artist, 'Tagged artist');
          expect(bloc.state.status, PlaybackStatus.playing);
        },
      );

      blocTest<PlaybackBloc, PlaybackState>(
        'a file in the library gets the library details, without reading it',
        build: buildBloc,
        act: (bloc) {
          final placeholder = SongModel(
            id: p5[0],
            path: p5[0],
            title: 'file name',
            artist: 'Local File',
          );
          bloc.add(PlaybackPlayFromSongs(placeholder, [placeholder, a]));
        },
        wait: const Duration(milliseconds: 450),
        verify: (bloc) {
          expect(bloc.state.song, list5[0]);
          verifyNever(() => songRepo.readSongFiles([p5[0]]));
        },
      );

      blocTest<PlaybackBloc, PlaybackState>(
        'upcoming songs are read in one batch when asked for',
        build: buildBloc,
        act: (bloc) async {
          bloc.add(PlaybackPlayFromSongs(a, [a, b]));
          await Future<void>.delayed(const Duration(milliseconds: 450));
          await bloc.songs.get(b.path);
        },
        verify: (_) => verify(() => songRepo.readSongFiles([b.path])).called(1),
      );

      blocTest<PlaybackBloc, PlaybackState>(
        'are forgotten when another list plays',
        build: buildBloc,
        act: (bloc) async {
          bloc.add(PlaybackPlayFromSongs(a, [a, b]));
          await Future<void>.delayed(const Duration(milliseconds: 450));
          bloc.add(PlaybackPlayFromList(list5[0], [p5[0]]));
          await Future<void>.delayed(const Duration(milliseconds: 450));
        },
        verify: (bloc) async => expect(await bloc.songs.get(b.path), isNull),
      );
    });

    blocTest<PlaybackBloc, PlaybackState>(
      'a library change updates a library queue and the current index',
      setUp: () => libraryIs([p5[1], p5[2], p5[4]]),
      build: buildBloc,
      seed: () => PlaybackState(
        status: PlaybackStatus.playing,
        song: list5[2],
        order: p5,
        currentIndex: 2,
      ),
      act: (bloc) => bloc.add(const PlaybackLibraryChanged()),
      expect: () => [
        PlaybackState(
          status: PlaybackStatus.playing,
          song: list5[2],
          order: [p5[1], p5[2], p5[4]],
          currentIndex: 1,
        ),
      ],
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'keeps playing a song that left the library order',
      setUp: () => libraryIs([p5[0], p5[1], p5[3]]),
      build: buildBloc,
      seed: () => PlaybackState(
        status: PlaybackStatus.playing,
        song: list5[2],
        order: p5,
        currentIndex: 2,
      ),
      act: (bloc) => bloc.add(const PlaybackLibraryChanged()),
      expect: () => [
        PlaybackState(
          status: PlaybackStatus.playing,
          song: list5[2],
          order: [p5[0], p5[1], p5[3]],
          currentIndex: -1,
        ),
      ],
      verify: (_) => verifyNever(() => repo.stop()),
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'a burst of library changes reads the library once',
      build: buildBloc,
      seed: () => PlaybackState(order: [p5[0]]),
      act: (bloc) {
        libraryController
          ..add(null)
          ..add(null)
          ..add(null);
      },
      wait: const Duration(milliseconds: 450),
      expect: () => [PlaybackState(order: p5)],
      verify: (_) => verify(
        () => songRepo.getSongPaths(sort: any(named: 'sort')),
      ).called(1),
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'a scan refreshes a library queue once, when it ends',
      build: buildBloc,
      seed: () => PlaybackState(order: [p5[0]]),
      act: (bloc) async {
        // Batches slower than the refresh delay, as on a first scan.
        for (var done = 50; done <= 150; done += 50) {
          scanController.add(ScanProgress(done: done, total: 150));
          libraryController.add(null);
          await Future<void>.delayed(const Duration(milliseconds: 400));
        }
        verifyNever(() => songRepo.getSongPaths(sort: any(named: 'sort')));
        scanController.add(null);
      },
      wait: const Duration(milliseconds: 100),
      expect: () => [PlaybackState(order: p5)],
      verify: (_) => verify(
        () => songRepo.getSongPaths(sort: any(named: 'sort')),
      ).called(1),
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'library changes do not replace a playlist queue',
      build: buildBloc,
      seed: () => PlaybackState(
        status: PlaybackStatus.playing,
        song: list5[0],
        order: [p5[0], p5[3]],
        followsLibrary: false,
      ),
      act: (bloc) => libraryController.add(null),
      wait: const Duration(milliseconds: 450),
      expect: () => const <PlaybackState>[],
      verify: (_) =>
          verifyNever(() => songRepo.getSongPaths(sort: any(named: 'sort'))),
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'a new All tracks sort reorders a library queue',
      setUp: () {
        when(
          () => songRepo.getSongPaths(sort: SongSort.artist),
        ).thenAnswer((_) async => p5.reversed.toList());
      },
      build: buildBloc,
      act: (bloc) async {
        songStateController.add(const SongLoaded(songs: [], hasMore: false));
        await Future<void>.delayed(const Duration(milliseconds: 50));
        songStateController.add(
          const SongLoaded(songs: [], hasMore: false, sort: SongSort.artist),
        );
      },
      wait: const Duration(milliseconds: 50),
      verify: (bloc) => expect(bloc.state.order, p5.reversed.toList()),
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'more pages of All tracks do not read the library again',
      build: buildBloc,
      act: (bloc) async {
        songStateController.add(SongLoaded(songs: list5, hasMore: true));
        await Future<void>.delayed(const Duration(milliseconds: 50));
        songStateController.add(SongLoaded(songs: list10, hasMore: false));
      },
      wait: const Duration(milliseconds: 50),
      verify: (_) => verify(
        () => songRepo.getSongPaths(sort: any(named: 'sort')),
      ).called(1),
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'ignores SongBloc states other than loaded',
      build: buildBloc,
      act: (bloc) => songStateController.add(const SongLoading()),
      wait: const Duration(milliseconds: 50),
      expect: () => const <PlaybackState>[],
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'stops playback when the current song leaves the library',
      build: buildBloc,
      seed: () => PlaybackState(
        status: PlaybackStatus.playing,
        song: list5[2],
        order: p5,
        currentIndex: 2,
      ),
      act: (_) => removedController.add([list5[2].path]),
      expect: () => [PlaybackState(status: PlaybackStatus.stopped, order: p5)],
      verify: (_) => verify(() => repo.stop()).called(1),
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'other songs leaving the library do not stop playback',
      build: buildBloc,
      seed: () => PlaybackState(
        status: PlaybackStatus.playing,
        song: list5[2],
        order: p5,
        currentIndex: 2,
      ),
      act: (bloc) => bloc.add(PlaybackSongsRemoved([list5[0].path])),
      expect: () => const <PlaybackState>[],
      verify: (_) => verifyNever(() => repo.stop()),
    );

    final renamed = SongModel(
      id: '2',
      path: list5[2].path,
      title: 'Renamed',
      artist: 'artist-2',
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'shows new tags of the current song',
      build: buildBloc,
      seed: () => PlaybackState(
        status: PlaybackStatus.playing,
        song: list5[2],
        order: p5,
        currentIndex: 2,
      ),
      act: (_) => changedController.add(
        SongChange(type: SongChangeType.upsert, song: renamed),
      ),
      wait: const Duration(milliseconds: 50),
      expect: () => [
        PlaybackState(
          status: PlaybackStatus.playing,
          song: renamed,
          order: p5,
          currentIndex: 2,
        ),
      ],
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'updated songs are shown with their new tags',
      build: buildBloc,
      act: (bloc) => changedController.add(
        SongChange(type: SongChangeType.upsert, song: renamed),
      ),
      wait: const Duration(milliseconds: 50),
      verify: (bloc) => expect(bloc.songs.peek(renamed.path), same(renamed)),
    );
  });

  group('PlaybackDurationUpdated', () {
    blocTest<PlaybackBloc, PlaybackState>(
      'updates the song duration',
      build: buildBloc,
      seed: () => PlaybackState(status: PlaybackStatus.playing, song: list5[0]),
      act: (bloc) =>
          bloc.add(const PlaybackDurationUpdated(Duration(minutes: 3))),
      expect: () => [
        PlaybackState(
          status: PlaybackStatus.playing,
          song: list5[0],
          songDuration: const Duration(minutes: 3),
        ),
      ],
    );
  });

  group('onSongComplete stream subscription', () {
    blocTest<PlaybackBloc, PlaybackState>(
      'plays the next song when one is available',
      build: buildBloc,
      seed: () => PlaybackState(
        status: PlaybackStatus.playing,
        song: list5[2],
        order: p5,
        currentIndex: 2,
      ),
      act: (bloc) => completeController.add(null),
      wait: const Duration(milliseconds: 450),
      expect: () => [
        PlaybackState(
          status: PlaybackStatus.loading,
          song: list5[3],
          order: p5,
          currentIndex: 3,
        ),
        PlaybackState(
          status: PlaybackStatus.playing,
          song: list5[3],
          order: p5,
          currentIndex: 3,
        ),
      ],
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'pauses when there is no next song',
      build: buildBloc,
      seed: () => PlaybackState(
        status: PlaybackStatus.playing,
        song: list5[4],
        order: p5,
        currentIndex: 4,
      ),
      act: (bloc) => completeController.add(null),
      wait: const Duration(milliseconds: 50),
      expect: () => [
        PlaybackState(
          status: PlaybackStatus.paused,
          song: list5[4],
          order: p5,
          currentIndex: 4,
        ),
      ],
      verify: (_) => verify(() => repo.pause()).called(1),
    );
  });

  group('onDurationChanged stream subscription', () {
    blocTest<PlaybackBloc, PlaybackState>(
      'updates duration immediately when a valid value arrives',
      build: buildBloc,
      act: (bloc) => durationController.add(const Duration(seconds: 200)),
      wait: const Duration(milliseconds: 50),
      expect: () => [const PlaybackState(songDuration: Duration(seconds: 200))],
    );
  });

  group('close', () {
    test(
      'cancels the SongBloc subscription and disposes the repository',
      () async {
        final bloc = buildBloc();

        await bloc.close();

        verify(() => repo.dispose()).called(1);
        expect(bloc.isClosed, isTrue);
      },
    );
  });

  group('repeat mode', () {
    blocTest<PlaybackBloc, PlaybackState>(
      'cycles off → all → one → off',
      build: buildBloc,
      act: (bloc) => bloc
        ..add(const PlaybackCycleRepeatMode())
        ..add(const PlaybackCycleRepeatMode())
        ..add(const PlaybackCycleRepeatMode()),
      expect: () => const [
        PlaybackState(repeatMode: RepeatMode.all),
        PlaybackState(repeatMode: RepeatMode.one),
        PlaybackState(),
      ],
    );

    test('repeat all wraps next to the first song at the end', () {
      final state = PlaybackState(
        song: list5[4],
        order: p5,
        currentIndex: 4,
        repeatMode: RepeatMode.all,
      );
      expect(state.hasNext, isTrue);
      expect(state.nextPath, list5[0].path);

      final noRepeat = state.copyWith(repeatMode: RepeatMode.off);
      expect(noRepeat.hasNext, isFalse);
      expect(noRepeat.nextPath, isNull);
    });

    blocTest<PlaybackBloc, PlaybackState>(
      'PlaybackPlayNext with repeat all plays the first song after the last',
      build: buildBloc,
      seed: () => PlaybackState(
        status: PlaybackStatus.playing,
        song: list5[4],
        order: p5,
        currentIndex: 4,
        repeatMode: RepeatMode.all,
      ),
      act: (bloc) => bloc.add(const PlaybackPlayNext()),
      wait: const Duration(milliseconds: 450),
      verify: (_) => verify(() => repo.play(list5[0].path)).called(1),
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'repeat one replays the current song when it completes',
      build: buildBloc,
      seed: () => PlaybackState(
        status: PlaybackStatus.playing,
        song: list5[2],
        order: p5,
        currentIndex: 2,
        repeatMode: RepeatMode.one,
      ),
      act: (_) => completeController.add(null),
      wait: const Duration(milliseconds: 450),
      verify: (_) {
        verify(() => repo.play(list5[2].path)).called(1);
        verifyNever(() => repo.play(list5[3].path));
      },
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'stopping keeps the repeat and shuffle modes',
      build: buildBloc,
      seed: () => PlaybackState(
        status: PlaybackStatus.playing,
        song: list5[2],
        order: p5,
        currentIndex: 2,
        repeatMode: RepeatMode.all,
        isShuffled: true,
        shuffledOrder: p5,
      ),
      act: (bloc) => bloc.add(const PlaybackStop()),
      expect: () => [
        PlaybackState(
          status: PlaybackStatus.stopped,
          order: p5,
          shuffledOrder: p5,
          repeatMode: RepeatMode.all,
          isShuffled: true,
        ),
      ],
    );
  });

  group('shuffle', () {
    PlaybackBloc buildSeeded() =>
        PlaybackBloc(repo, songBloc, random: Random(42));

    blocTest<PlaybackBloc, PlaybackState>(
      'turning shuffle on keeps the current song first and shuffles the rest',
      build: buildSeeded,
      seed: () => PlaybackState(
        status: PlaybackStatus.playing,
        song: list10[3],
        order: p10,
        currentIndex: 3,
      ),
      act: (bloc) => bloc.add(const PlaybackToggleShuffle()),
      verify: (bloc) {
        final state = bloc.state;
        expect(state.isShuffled, isTrue);
        expect(state.shuffledOrder.first, list10[3].path);
        expect(state.shuffledOrder.toSet(), p10.toSet());
        expect(state.shuffledOrder.length, list10.length);
        expect(state.playOrder, state.shuffledOrder);
        expect(state.upNext, state.shuffledOrder.sublist(1));
      },
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'turning shuffle off goes back to library order',
      build: buildSeeded,
      seed: () => PlaybackState(
        status: PlaybackStatus.playing,
        song: list5[1],
        order: p5,
        currentIndex: 1,
        isShuffled: true,
        shuffledOrder: [p5[1], p5[4], p5[0], p5[3], p5[2]],
      ),
      act: (bloc) => bloc.add(const PlaybackToggleShuffle()),
      expect: () => [
        PlaybackState(
          status: PlaybackStatus.playing,
          song: list5[1],
          order: p5,
          currentIndex: 1,
        ),
      ],
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'next and previous follow the shuffled order',
      build: buildSeeded,
      seed: () => PlaybackState(
        status: PlaybackStatus.playing,
        song: list5[4],
        order: p5,
        currentIndex: 4,
        isShuffled: true,
        shuffledOrder: [p5[1], p5[4], p5[0], p5[3], p5[2]],
      ),
      act: (bloc) => bloc.add(const PlaybackPlayNext()),
      wait: const Duration(milliseconds: 450),
      verify: (bloc) {
        verify(() => repo.play(list5[0].path)).called(1);
        expect(bloc.state.song, list5[0]);
        // Library index is still tracked for when shuffle is turned off.
        expect(bloc.state.currentIndex, 0);
        expect(bloc.state.previousPath, list5[4].path);
        expect(bloc.state.nextPath, list5[3].path);
      },
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'library changes keep the shuffled order and append new songs',
      setUp: () => libraryIs(p10),
      build: buildSeeded,
      seed: () => PlaybackState(
        status: PlaybackStatus.playing,
        song: list5[1],
        order: p5,
        currentIndex: 1,
        isShuffled: true,
        shuffledOrder: [p5[1], p5[4], p5[0], p5[3], p5[2]],
      ),
      act: (bloc) => bloc.add(const PlaybackLibraryChanged()),
      verify: (bloc) {
        final order = bloc.state.shuffledOrder;
        expect(order.sublist(0, 5), [p10[1], p10[4], p10[0], p10[3], p10[2]]);
        expect(order.sublist(5).toSet(), p10.sublist(5).toSet());
      },
    );
  });

  group('queue editing', () {
    // Playing 1 of 0..4; 3 and outsider queued to play next.
    PlaybackState playing({bool shuffled = false}) => PlaybackState(
      status: PlaybackStatus.playing,
      song: list5[1],
      order: p5,
      currentIndex: 1,
      isShuffled: shuffled,
      shuffledOrder: shuffled ? [p5[4], p5[1], p5[0], p5[3], p5[2]] : const [],
      playNext: [p5[3], outsider.path],
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'Add to queue puts the song after the queued songs, once',
      build: buildBloc,
      seed: playing,
      act: (bloc) => bloc
        ..add(PlaybackQueueAdd(list5[0]))
        ..add(PlaybackQueueAdd(list5[3])),
      verify: (bloc) {
        // 3 was already queued: the queue stays as it is.
        expect(bloc.state.playNext, [p5[3], outsider.path, p5[0]]);
        expect(bloc.state.upNext.take(4), [p5[3], outsider.path, p5[0], p5[2]]);
      },
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'Add to queue with nothing playing plays the song',
      build: buildBloc,
      act: (bloc) => bloc.add(PlaybackQueueAdd(list5[2])),
      wait: const Duration(milliseconds: 450),
      verify: (_) => verify(() => repo.play(list5[2].path)).called(1),
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'moving within the queued songs only reorders them',
      build: buildBloc,
      seed: playing,
      act: (bloc) => bloc.add(const PlaybackQueueMoved(1, 0)),
      verify: (bloc) {
        expect(bloc.state.playNext, [outsider.path, p5[3]]);
        expect(bloc.state.followsLibrary, isTrue);
      },
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'moving into the play order rewrites what comes next',
      build: buildBloc,
      seed: playing,
      // upNext: 3, outsider, 2, 3, 4 -> move 4 to the front.
      act: (bloc) => bloc.add(const PlaybackQueueMoved(4, 0)),
      verify: (bloc) {
        final state = bloc.state;
        // 3 was queued and also in the order: it plays once.
        expect(state.upNext, [p5[4], p5[3], outsider.path, p5[2]]);
        expect(state.playNext, isEmpty);
        expect(state.song, same(list5[1]));
        expect(state.currentIndex, 1);
        expect(state.nextPath, p5[4]);
        expect(state.followsLibrary, isFalse);
      },
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'removing a queued song leaves the order alone',
      build: buildBloc,
      seed: playing,
      act: (bloc) => bloc.add(const PlaybackQueueRemoved(0)),
      verify: (bloc) {
        expect(bloc.state.playNext, [outsider.path]);
        expect(bloc.state.order, p5);
      },
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'removing a song of the order drops it from what comes next',
      build: buildBloc,
      seed: playing,
      // upNext: 3, outsider, 2, 3, 4 -> remove 2.
      act: (bloc) => bloc.add(const PlaybackQueueRemoved(2)),
      verify: (bloc) {
        final state = bloc.state;
        expect(state.upNext, [p5[3], outsider.path, p5[4]]);
        // Already played songs stay.
        expect(state.queue.paths.first, p5[0]);
        expect(state.followsLibrary, isFalse);
      },
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'when shuffled, edits the shuffled order and keeps the plain order',
      build: buildBloc,
      seed: () => playing(shuffled: true),
      // upNext: 3, outsider, 0, 3, 2 -> remove 0.
      act: (bloc) => bloc.add(const PlaybackQueueRemoved(2)),
      verify: (bloc) {
        final state = bloc.state;
        expect(state.shuffledOrder, [
          p5[4],
          p5[1],
          p5[3],
          outsider.path,
          p5[2],
        ]);
        expect(state.order, [p5[1], p5[2], p5[3], p5[4], outsider.path]);
        expect(state.upNext, [p5[3], outsider.path, p5[2]]);
      },
    );

    group('a song already coming up', () {
      // Playing 1 of 0..4, nothing queued.
      PlaybackState plain({bool shuffled = false}) => PlaybackState(
        status: PlaybackStatus.playing,
        song: list5[1],
        order: p5,
        currentIndex: 1,
        isShuffled: shuffled,
        shuffledOrder: shuffled
            ? [p5[4], p5[1], p5[0], p5[3], p5[2]]
            : const [],
      );

      blocTest<PlaybackBloc, PlaybackState>(
        'moves into the queue instead of playing twice',
        build: buildBloc,
        seed: plain,
        act: (bloc) => bloc
          ..add(PlaybackQueueAdd(list5[3]))
          ..add(PlaybackQueueNext(list5[4])),
        verify: (bloc) {
          final state = bloc.state;
          expect(state.upNext, [p5[4], p5[3], p5[2]]);
          expect(state.order, [p5[0], p5[1], p5[2]]);
          expect(state.currentIndex, 1);
          expect(state.movedToQueue, {p5[3], p5[4]});
        },
      );

      blocTest<PlaybackBloc, PlaybackState>(
        'a song already played is queued again (a replay)',
        build: buildBloc,
        seed: plain,
        act: (bloc) => bloc.add(PlaybackQueueAdd(list5[0])),
        verify: (bloc) {
          expect(bloc.state.order, p5);
          expect(bloc.state.playNext, [p5[0]]);
        },
      );

      blocTest<PlaybackBloc, PlaybackState>(
        'stays out of the order when the library changes',
        build: buildBloc,
        seed: plain,
        act: (bloc) => bloc
          ..add(PlaybackQueueAdd(list5[3]))
          ..add(const PlaybackLibraryChanged()),
        verify: (bloc) {
          expect(bloc.state.upNext, [p5[3], p5[2], p5[4]]);
          expect(bloc.state.currentIndex, 1);
        },
      );

      blocTest<PlaybackBloc, PlaybackState>(
        'counts again once a new queue is played',
        build: buildBloc,
        seed: plain,
        act: (bloc) => bloc
          ..add(PlaybackQueueAdd(list5[3]))
          ..add(PlaybackPlayFromLibrary(list5[1])),
        wait: const Duration(milliseconds: 450),
        verify: (bloc) {
          expect(bloc.state.movedToQueue, isEmpty);
          expect(bloc.state.order, p5);
        },
      );

      blocTest<PlaybackBloc, PlaybackState>(
        'when shuffled, leaves both orders',
        build: buildBloc,
        seed: () => plain(shuffled: true),
        // Shuffled: 4, 1, 0, 3, 2 -> 3 is coming up.
        act: (bloc) => bloc.add(PlaybackQueueAdd(list5[3])),
        verify: (bloc) {
          final state = bloc.state;
          expect(state.shuffledOrder, [p5[4], p5[1], p5[0], p5[2]]);
          expect(state.order, [p5[0], p5[1], p5[2], p5[4]]);
          expect(state.currentIndex, 1);
          expect(state.upNext, [p5[3], p5[0], p5[2]]);
        },
      );
    });

    blocTest<PlaybackBloc, PlaybackState>(
      'ignores indexes outside what comes next',
      build: buildBloc,
      seed: playing,
      act: (bloc) => bloc
        ..add(const PlaybackQueueRemoved(9))
        ..add(const PlaybackQueueMoved(-1, 2)),
      expect: () => const <PlaybackState>[],
    );
  });

  group('editing the whole queue', () {
    PlaybackState playingAt(int index) => PlaybackState(
      status: PlaybackStatus.playing,
      song: list5[index],
      order: p5,
      currentIndex: index,
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'removing a played song keeps the current song; Previous skips it',
      build: buildBloc,
      seed: () => playingAt(2),
      act: (bloc) => bloc.add(const PlaybackQueueRemovedAt(1)),
      verify: (bloc) {
        expect(bloc.state.song, list5[2]);
        expect(bloc.state.queue.paths, [p5[0], p5[2], p5[3], p5[4]]);
        expect(bloc.state.queue.currentIndex, 1);
        expect(bloc.state.previousPath, p5[0]);
        expect(bloc.state.followsLibrary, isFalse);
        verifyNever(() => repo.play(any()));
      },
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'the playing song is not removed',
      build: buildBloc,
      seed: () => playingAt(1),
      act: (bloc) => bloc.add(const PlaybackQueueRemovedAt(1)),
      expect: () => const <PlaybackState>[],
      verify: (_) {
        verifyNever(() => repo.play(any()));
        verifyNever(() => repo.stop());
      },
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'a played song moved after the playing one comes up again',
      build: buildBloc,
      seed: () => playingAt(2),
      act: (bloc) => bloc.add(const PlaybackQueueMovedTo(0, 4)),
      verify: (bloc) {
        expect(bloc.state.queue.paths, [p5[1], p5[2], p5[3], p5[4], p5[0]]);
        expect(bloc.state.queue.currentIndex, 1);
        expect(bloc.state.upNext, [p5[3], p5[4], p5[0]]);
        verifyNever(() => repo.play(any()));
      },
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'the playing song can be moved and keeps playing',
      build: buildBloc,
      seed: () => playingAt(2),
      act: (bloc) => bloc.add(const PlaybackQueueMovedTo(2, 0)),
      verify: (bloc) {
        expect(bloc.state.song, list5[2]);
        expect(bloc.state.queue.paths, [p5[2], p5[0], p5[1], p5[3], p5[4]]);
        expect(bloc.state.queue.currentIndex, 0);
        expect(bloc.state.nextPath, p5[0]);
        verifyNever(() => repo.play(any()));
      },
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'songs to come are edited as before',
      build: buildBloc,
      seed: () => playingAt(1),
      act: (bloc) => bloc
        ..add(const PlaybackQueueRemovedAt(3))
        ..add(const PlaybackQueueMovedTo(3, 2)),
      verify: (bloc) {
        expect(bloc.state.queue.paths, [p5[0], p5[1], p5[4], p5[2]]);
        expect(bloc.state.upNext, [p5[4], p5[2]]);
      },
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'a playing "play next" song joins the list when the queue is edited',
      build: buildBloc,
      // Song 3 plays from the queue, after song 0.
      seed: () => PlaybackState(
        status: PlaybackStatus.playing,
        song: list5[3],
        order: [p5[0], p5[1], p5[2], p5[4]],
        currentIndex: 0,
        anchorPath: p5[0],
      ),
      act: (bloc) => bloc.add(const PlaybackQueueRemovedAt(0)),
      verify: (bloc) {
        expect(bloc.state.anchorPath, isNull);
        expect(bloc.state.order, [p5[3], p5[1], p5[2], p5[4]]);
        expect(bloc.state.queue.paths, [p5[3], p5[1], p5[2], p5[4]]);
        expect(bloc.state.queue.currentIndex, 0);
      },
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'shuffled: the shuffled order is edited, the plain order follows',
      build: buildBloc,
      seed: () => PlaybackState(
        status: PlaybackStatus.playing,
        song: list5[4],
        order: p5,
        currentIndex: 4,
        isShuffled: true,
        shuffledOrder: [p5[3], p5[0], p5[4], p5[1], p5[2]],
      ),
      act: (bloc) => bloc.add(const PlaybackQueueRemovedAt(0)),
      verify: (bloc) {
        expect(bloc.state.shuffledOrder, [p5[0], p5[4], p5[1], p5[2]]);
        expect(bloc.state.order, [p5[0], p5[1], p5[2], p5[4]]);
        expect(bloc.state.queue.paths, [p5[0], p5[4], p5[1], p5[2]]);
        expect(bloc.state.queue.currentIndex, 1);
      },
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'ignores positions outside the queue',
      build: buildBloc,
      seed: () => playingAt(1),
      act: (bloc) => bloc
        ..add(const PlaybackQueueRemovedAt(9))
        ..add(const PlaybackQueueMovedTo(-1, 2)),
      expect: () => const <PlaybackState>[],
    );
  });

  group('play next queue', () {
    blocTest<PlaybackBloc, PlaybackState>(
      'queues a song to play right after the current one',
      build: buildBloc,
      seed: () => PlaybackState(
        status: PlaybackStatus.playing,
        song: list5[0],
        order: p5,
        currentIndex: 0,
      ),
      act: (bloc) => bloc
        ..add(PlaybackQueueNext(list5[3]))
        ..add(PlaybackQueueNext(outsider)),
      verify: (bloc) {
        // The most recent "play next" plays first.
        expect(bloc.state.playNext, [outsider.path, p5[3]]);
        expect(bloc.state.nextPath, outsider.path);
        expect(bloc.state.upNext.take(3), [outsider.path, p5[3], p5[1]]);
      },
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'plays queued songs first, then continues after the original song',
      build: buildBloc,
      seed: () => PlaybackState(
        status: PlaybackStatus.playing,
        song: list5[0],
        order: p5,
        currentIndex: 0,
        playNext: [p5[3]],
      ),
      act: (bloc) async {
        bloc.add(const PlaybackPlayNext());
        await Future<void>.delayed(const Duration(milliseconds: 450));
        bloc.add(const PlaybackPlayNext());
      },
      wait: const Duration(milliseconds: 450),
      verify: (bloc) {
        verify(() => repo.play(list5[3].path)).called(1);
        verify(() => repo.play(list5[1].path)).called(1);
        expect(bloc.state.song, list5[1]);
        expect(bloc.state.playNext, isEmpty);
        expect(bloc.state.anchorPath, isNull);
      },
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'a queued song tapped in Playing next keeps the place in the order',
      build: buildBloc,
      seed: () => PlaybackState(
        status: PlaybackStatus.playing,
        song: list5[0],
        order: p5,
        currentIndex: 0,
      ),
      act: (bloc) async {
        bloc.add(PlaybackQueueNext(list5[3]));
        bloc.add(const PlaybackPlayQueued(0));
        await Future<void>.delayed(const Duration(milliseconds: 450));
        expect(bloc.state.song, list5[3]);
        expect(bloc.state.playNext, isEmpty);
        // Played: it stays in Playing next until another song plays.
        expect(bloc.state.queue.paths.take(2), [p5[0], p5[3]]);
        bloc.add(const PlaybackPlayNext());
      },
      wait: const Duration(milliseconds: 450),
      verify: (bloc) {
        // Continues after the song that was playing, not from the start.
        verify(() => repo.play(list5[3].path)).called(1);
        verify(() => repo.play(list5[1].path)).called(1);
        expect(bloc.state.song, list5[1]);
      },
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'a queued song tapped plays before the songs queued ahead of it',
      build: buildBloc,
      seed: () => PlaybackState(
        status: PlaybackStatus.playing,
        song: list5[0],
        order: [p5[0], p5[1], p5[4]],
        currentIndex: 0,
        playNext: [p5[2], p5[3]],
      ),
      act: (bloc) => bloc.add(const PlaybackPlayQueued(1)),
      wait: const Duration(milliseconds: 450),
      verify: (bloc) {
        expect(bloc.state.song, list5[3]);
        expect(bloc.state.playNext, [p5[2]]);
      },
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'ignores a queue position that no longer exists',
      build: buildBloc,
      seed: () => PlaybackState(
        status: PlaybackStatus.playing,
        song: list5[0],
        order: p5,
        currentIndex: 0,
      ),
      act: (bloc) => bloc.add(const PlaybackPlayQueued(0)),
      expect: () => const <PlaybackState>[],
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'starts the song right away when nothing is playing',
      build: buildBloc,
      seed: () => PlaybackState(order: p5),
      act: (bloc) => bloc.add(PlaybackQueueNext(list5[2])),
      wait: const Duration(milliseconds: 450),
      verify: (bloc) {
        verify(() => repo.play(list5[2].path)).called(1);
        expect(bloc.state.playNext, isEmpty);
      },
    );
  });

  group('sleep timer', () {
    blocTest<PlaybackBloc, PlaybackState>(
      'sets and cancels the sleep timer',
      build: buildBloc,
      act: (bloc) => bloc
        ..add(const PlaybackSetSleepTimer(SleepTimerOption.minutes15))
        ..add(const PlaybackSetSleepTimer(null)),
      expect: () => const [
        PlaybackState(sleepTimer: SleepTimerOption.minutes15),
        PlaybackState(),
      ],
    );

    blocTest<PlaybackBloc, PlaybackState>(
      'pauses playback when the timer elapses',
      build: buildBloc,
      seed: () => PlaybackState(
        status: PlaybackStatus.playing,
        song: list5[0],
        order: p5,
        sleepTimer: SleepTimerOption.minutes5,
      ),
      act: (bloc) => bloc.add(const PlaybackSleepTimerElapsed()),
      verify: (bloc) {
        verify(() => repo.pause()).called(1);
        expect(bloc.state.sleepTimer, isNull);
        expect(bloc.state.status, PlaybackStatus.paused);
      },
    );

    blocTest<PlaybackBloc, PlaybackState>(
      '"end of track" pauses when the song completes instead of playing next',
      build: buildBloc,
      seed: () => PlaybackState(
        status: PlaybackStatus.playing,
        song: list5[0],
        order: p5,
        sleepTimer: SleepTimerOption.endOfTrack,
      ),
      act: (_) => completeController.add(null),
      wait: const Duration(milliseconds: 450),
      verify: (bloc) {
        verifyNever(() => repo.play(any()));
        verify(() => repo.pause()).called(1);
        expect(bloc.state.sleepTimer, isNull);
      },
    );
  });

  group('session', () {
    const at = Duration(seconds: 83);

    /// Long enough for a queue change to be saved.
    final queueSaved =
        Constants.sessionQueueSaveDelay + const Duration(milliseconds: 300);
    PlaybackBloc buildWith(MemorySessionStore store) =>
        PlaybackBloc(repo, songBloc, sessionStore: store, random: Random(1));

    PlaybackSession saved({
      String? song,
      SessionQueue queue = const SessionQueue(),
      bool shuffled = false,
    }) => PlaybackSession(
      player: SessionPlayer(
        songPath: song ?? p5[2],
        position: at,
        repeatMode: RepeatMode.all,
        isShuffled: shuffled,
      ),
      queue: queue,
    );

    test('restores a library queue, paused at the saved song', () async {
      final bloc = buildWith(MemorySessionStore(loaded: saved()));
      addTearDown(bloc.close);
      await pumpEventQueue();

      expect(
        bloc.state,
        PlaybackState(
          status: PlaybackStatus.paused,
          song: list5[2],
          order: p5,
          currentIndex: 2,
          repeatMode: RepeatMode.all,
        ),
      );
      // Loaded to start at the saved position when played.
      verify(() => repo.prepare(p5[2], position: at)).called(1);
      verifyNever(() => repo.seek(any()));
      verifyNever(() => repo.play(any()));
    });

    test('restores a playlist queue without the songs that are gone', () async {
      final bloc = buildWith(
        MemorySessionStore(
          loaded: saved(
            song: p5[3],
            queue: SessionQueue(
              followsLibrary: false,
              order: [p5[0], '/gone.mp3', p5[3]],
              playNext: ['/gone.mp3', p5[4]],
            ),
          ),
        ),
      );
      addTearDown(bloc.close);
      await pumpEventQueue();

      final state = bloc.state;
      expect(state.song, same(list5[3]));
      expect(state.order, [p5[0], p5[3]]);
      expect(state.currentIndex, 1);
      expect(state.playNext, [p5[4]]);
      expect(state.followsLibrary, isFalse);
    });

    test('restores shuffle with the current song first', () async {
      final bloc = buildWith(MemorySessionStore(loaded: saved(shuffled: true)));
      addTearDown(bloc.close);
      await pumpEventQueue();

      final state = bloc.state;
      expect(state.isShuffled, isTrue);
      expect(state.shuffledOrder.first, p5[2]);
      expect(state.shuffledOrder.toSet(), p5.toSet());
    });

    test('a song that is gone is not restored, the modes are', () async {
      final bloc = buildWith(
        MemorySessionStore(loaded: saved(song: '/gone.mp3')),
      );
      addTearDown(bloc.close);
      await pumpEventQueue();

      expect(bloc.state.song, isNull);
      expect(bloc.state.repeatMode, RepeatMode.all);
      verifyNever(() => repo.prepare(any(), position: any(named: 'position')));
    });

    test('a song picked meanwhile is kept', () async {
      final store = MemorySessionStore(loading: Completer());
      final bloc = buildWith(store);
      addTearDown(bloc.close);

      bloc.add(PlaybackPlay(list5[0]));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      store.loading!.complete(saved());
      await Future<void>.delayed(const Duration(milliseconds: 450));

      expect(bloc.state.song, same(list5[0]));
      verifyNever(() => repo.prepare(any(), position: any(named: 'position')));
    });

    test('a song played while the restored one loads is not moved', () async {
      final loading = Completer<void>();
      when(
        () => repo.prepare(any(), position: any(named: 'position')),
      ).thenAnswer((_) => loading.future);
      final bloc = buildWith(MemorySessionStore(loaded: saved()));
      addTearDown(bloc.close);
      await pumpEventQueue();

      bloc.add(PlaybackPlay(list5[0]));
      await pumpEventQueue();
      loading.complete();
      await Future<void>.delayed(const Duration(milliseconds: 450));

      verifyNever(() => repo.seek(any()));
      expect(bloc.state.song, same(list5[0]));
    });

    test('play starts a restored song the player could not load', () async {
      var loads = 0;
      when(() => repo.prepare(any(), position: any(named: 'position'))).thenAnswer((_) async {
        if (loads++ == 0) throw Exception('not ready');
      });
      final bloc = buildWith(MemorySessionStore(loaded: saved()));
      addTearDown(bloc.close);
      await pumpEventQueue();

      bloc.add(const PlaybackResume());
      await pumpEventQueue();

      // Loaded again, to start at the saved position.
      verify(() => repo.prepare(p5[2], position: at)).called(2);
      verify(() => repo.play(p5[2])).called(1);
      expect(bloc.state.status, PlaybackStatus.playing);
    });

    test('playing a restored song shows at once; the player moves it', () async {
      final bloc = buildWith(MemorySessionStore(loaded: saved()));
      addTearDown(bloc.close);
      await pumpEventQueue();

      bloc.add(const PlaybackResume());
      await pumpEventQueue();

      expect(bloc.state.status, PlaybackStatus.playing);
      verify(() => repo.play(p5[2])).called(1);
      // The move to the saved position is the player's (prepare).
      verifyNever(() => repo.seek(any()));
    });

    test('a seek before playing a restored song moves where it starts', () async {
      final bloc = buildWith(MemorySessionStore(loaded: saved()));
      addTearDown(bloc.close);
      await pumpEventQueue();

      bloc.add(const PlaybackSeek(Duration(seconds: 7)));
      await pumpEventQueue();
      verify(() => repo.seek(const Duration(seconds: 7))).called(1);

      bloc.add(const PlaybackResume());
      await pumpEventQueue();
      verify(
        () => repo.prepare(p5[2], position: const Duration(seconds: 7)),
      ).called(1);
    });

    test('saves the queue and the song as they change', () async {
      final store = MemorySessionStore();
      final bloc = buildWith(store);
      addTearDown(bloc.close);
      await pumpEventQueue();

      bloc.add(PlaybackPlayFromList(list5[1], [p5[1], p5[3]]));
      await Future<void>.delayed(queueSaved);

      expect(
        store.queues.last,
        SessionQueue(followsLibrary: false, order: [p5[1], p5[3]]),
      );
      expect(store.players.last.songPath, p5[1]);
      expect(store.players.last.repeatMode, RepeatMode.off);
    });

    test('a library queue is saved without its order', () async {
      final store = MemorySessionStore();
      final bloc = buildWith(store);
      addTearDown(bloc.close);
      await pumpEventQueue();

      bloc.add(PlaybackPlayFromLibrary(list5[1]));
      await Future<void>.delayed(queueSaved);

      expect(store.queues.last, const SessionQueue());
    });

    test('pausing saves the position', () async {
      final store = MemorySessionStore();
      final bloc = buildWith(store);
      addTearDown(bloc.close);
      await pumpEventQueue();
      bloc.add(PlaybackPlay(list5[1]));
      await Future<void>.delayed(const Duration(milliseconds: 450));

      when(
        () => repo.getCurrentPosition(),
      ).thenAnswer((_) async => const Duration(seconds: 42));
      bloc.add(const PlaybackPause());
      await Future<void>.delayed(const Duration(milliseconds: 600));

      expect(store.players.last.position, const Duration(seconds: 42));
      expect(store.players.last.songPath, p5[1]);
    });

    test('nothing is saved before the last session is restored', () async {
      final store = MemorySessionStore(loading: Completer());
      final bloc = buildWith(store);
      addTearDown(bloc.close);

      bloc.add(PlaybackPlayFromList(list5[1], [p5[1]]));
      await Future<void>.delayed(queueSaved);

      expect(store.queues, isEmpty);
      expect(store.players, isEmpty);
      store.loading!.complete(null);
    });

    test('closing saves the session', () async {
      final store = MemorySessionStore();
      final bloc = buildWith(store);
      await pumpEventQueue();
      bloc.add(PlaybackPlayFromList(list5[1], [p5[1]]));
      await Future<void>.delayed(const Duration(milliseconds: 100));

      await bloc.close();

      expect(store.players.last.songPath, p5[1]);
      expect(store.queues.last.order, [p5[1]]);
    });
  });
}
