import 'dart:async';
import 'dart:math';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mechanix_music/core/exceptions/app_exceptions.dart';
import 'package:mechanix_music/core/utils/app_logger.dart';
import 'package:mechanix_music/core/utils/constants.dart';
import 'package:mechanix_music/core/utils/enums.dart';
import 'package:mechanix_music/features/music/bloc/player/player_event.dart';
import 'package:mechanix_music/features/music/bloc/player/player_state.dart';
import 'package:mechanix_music/features/music/bloc/song_bloc.dart';
import 'package:mechanix_music/features/music/bloc/song_state.dart';
import 'package:mechanix_music/features/music/data/models/playback_session.dart';
import 'package:mechanix_music/features/music/data/models/scan_progress.dart';
import 'package:mechanix_music/features/music/data/models/song_change.dart';
import 'package:mechanix_music/features/music/data/repository/playback_repository.dart';
import 'package:mechanix_music/features/music/data/repository/song_repository.dart';
import 'package:mechanix_music/features/music/data/services/session_store.dart';
import 'package:mechanix_music/features/music/data/services/song_lookup.dart';

/// Plays songs from a queue of paths. A library queue holds the paths of
/// the whole library (read with [SongRepository.getSongPaths]); songs are
/// loaded only when played or shown, through [songs].
///
/// With a [SessionStore], the session (song, position, queue, modes) is
/// saved as it changes and restored, paused, when the bloc starts.
class PlaybackBloc extends Bloc<PlaybackEvent, PlaybackState> {
  final PlaybackRepository _repo;
  Timer? _playDebounce; // Handle rapid song clicks efficiently
  final SongBloc _songBloc;
  late final StreamSubscription<SongState> _songSub;
  late final StreamSubscription<List<String>> _removedSub;
  late final StreamSubscription<SongChange> _changedSub;
  late final StreamSubscription<void> _libraryChangedSub;
  late final StreamSubscription<ScanProgress?> _scanSub;
  late final StreamSubscription<void> _completeSub;
  late final StreamSubscription<Duration> _durationSub;

  /// Source of randomness for shuffle (injectable for tests).
  final Random _random;

  /// Songs of the queue by path, for playing and for "Playing next".
  final SongLookup songs;

  Timer? _sleepTimer;
  Timer? _libraryRefresh;

  /// During a library scan the queue is refreshed once, when it ends.
  bool _scanning = false;
  bool _changedWhileScanning = false;

  /// The All tracks sort the library queue was last read in; null until it
  /// is read.
  SongSort? _librarySort;

  final SessionStore? _sessionStore;

  /// Whether the session is saved: only once the saved one was restored,
  /// so starting up doesn't overwrite it.
  bool _savesSession = false;
  Timer? _queueSave;
  Timer? _playerSave;
  SessionQueue? _savedQueue;

  /// A restored song not started yet: play starts it at
  /// [_restoredPosition].
  bool _needsSource = false;
  Duration _restoredPosition = Duration.zero;

  PlaybackBloc(
    this._repo,
    this._songBloc, {
    Random? random,
    SongLookup? songs,
    SessionStore? sessionStore,
  }) : _random = random ?? Random(),
       songs =
           songs ??
           SongLookup(
             _songBloc.songRepository.getSongsByPaths,
             readFiles: _songBloc.songRepository.readSongFiles,
           ),
       _sessionStore = sessionStore,
       super(const PlaybackState()) {
    on<PlaybackPlay>(_onPlay);
    on<PlaybackPlayPath>(_onPlayPath);
    on<PlaybackPlayFromLibrary>(_onPlayFromLibrary);
    on<PlaybackPlayFromList>(_onPlayFromList);
    on<PlaybackPlayFromSongs>(_onPlayFromSongs);
    on<PlaybackPause>(_onPause);
    on<PlaybackResume>(_onResume);
    on<PlaybackSeek>(_onSeek);
    // Sequential, so quick repeats add up.
    on<PlaybackSeekBy>(_onSeekBy, transformer: _sequential());
    on<PlaybackStop>(_onStop);
    on<PlaybackPlayNext>(_onPlayNext);
    on<PlaybackPlayPrevious>(_onPlayPrevious);
    // Sequential, so the last read wins.
    on<PlaybackLibraryChanged>(_onLibraryChanged, transformer: _sequential());
    on<PlaybackSongUpdated>(_onSongUpdated);
    on<PlaybackSongsRemoved>(_onSongsRemoved);
    on<PlaybackDurationUpdated>(_onDurationUpdated);
    on<PlaybackToggleShuffle>(_onToggleShuffle);
    on<PlaybackCycleRepeatMode>(_onCycleRepeatMode);
    on<PlaybackQueueNext>(_onQueueNext);
    on<PlaybackPlayQueued>(_onPlayQueued);
    on<PlaybackQueueAdd>(_onQueueAdd);
    on<PlaybackQueueMoved>(_onQueueMoved);
    on<PlaybackQueueRemoved>(_onQueueRemoved);
    on<PlaybackQueueMovedTo>(_onQueueMovedTo);
    on<PlaybackQueueRemovedAt>(_onQueueRemovedAt);
    on<PlaybackSetSleepTimer>(_onSetSleepTimer);
    on<PlaybackSleepTimerElapsed>(_onSleepTimerElapsed);
    on<PlaybackSessionRestore>(_onSessionRestore);

    _listenToLibrary();
    _listenToSongComplete();
    _listenToDurationChanged();
    // The library may be loaded already.
    if (_songBloc.state is SongLoaded) add(const PlaybackLibraryChanged());
    // Saved on song, status or mode changes and on exit, not periodically.
    if (_sessionStore != null) add(const PlaybackSessionRestore());
  }

  static EventTransformer<E> _sequential<E>() =>
      (events, mapper) => events.asyncExpand(mapper);

  SongRepository get _songRepository => _songBloc.songRepository;

  /// The All tracks sort, which a library queue follows.
  SongSort get _sort => switch (_songBloc.state) {
    SongLoaded(:final sort) => sort,
    _ => _librarySort ?? SongSort.title,
  };

  void _listenToDurationChanged() {
    _durationSub = _repo.onDurationChanged.listen((duration) async {
      if (duration.inMilliseconds > 0) {
        AppLogger.i('[PlaybackBloc] Duration ready: $duration');
        add(PlaybackDurationUpdated(duration));
        return;
      }
    });
  }

  void _onDurationUpdated(
    PlaybackDurationUpdated event,
    Emitter<PlaybackState> emit,
  ) {
    emit(state.copyWith(songDuration: event.duration));
  }

  void _listenToLibrary() {
    // The first library load and sort changes: read the library again.
    _songSub = _songBloc.stream.listen((songState) {
      if (songState is SongLoaded &&
          (_librarySort == null || songState.sort != _librarySort)) {
        add(const PlaybackLibraryChanged());
      }
    });
    _scanSub = _songRepository.onScanProgress.listen((progress) {
      final ended = _scanning && progress == null;
      _scanning = progress != null;
      if (ended && _changedWhileScanning) {
        _changedWhileScanning = false;
        _libraryRefresh?.cancel();
        if (!isClosed) add(const PlaybackLibraryChanged());
      }
    });
    _libraryChangedSub = _songRepository.onLibraryChanged.listen((_) {
      if (_scanning) {
        _changedWhileScanning = true;
        return;
      }
      _libraryRefresh?.cancel();
      _libraryRefresh = Timer(Constants.queueRefreshDelay, () {
        if (!isClosed) add(const PlaybackLibraryChanged());
      });
    });
    _changedSub = _songRepository.onSongChanged.listen((change) {
      switch (change.type) {
        case SongChangeType.upsert:
          songs.put(change.song);
          if (change.song.path == state.song?.path) {
            add(PlaybackSongUpdated(change.song));
          }
        case SongChangeType.delete:
          songs.remove([change.song.path]);
      }
    });
    _removedSub = _songRepository.onSongsRemoved.listen((paths) {
      songs.remove(paths);
      add(PlaybackSongsRemoved(paths));
    });
  }

  void _listenToSongComplete() {
    _completeSub = _repo.onSongComplete.listen((_) {
      AppLogger.i('[PlaybackBloc] Song completed, attempting to play next...');
      final current = state.song;
      if (state.sleepTimer == SleepTimerOption.endOfTrack) {
        // Sleep timer "end of track": stop here.
        add(const PlaybackSetSleepTimer(null));
        add(const PlaybackPause());
      } else if (state.repeatMode == RepeatMode.one && current != null) {
        add(PlaybackPlay(current));
      } else if (state.hasNext) {
        add(const PlaybackPlayNext());
      } else {
        AppLogger.i('[PlaybackBloc] No next song available — pausing playback');
        add(const PlaybackPause());
      }
    });
  }

  /// The library's paths in the All tracks sort, or null when they can't be
  /// read.
  Future<List<String>?> _libraryPaths() async {
    final sort = _sort;
    try {
      final paths = await _songRepository.getSongPaths(sort: sort);
      _librarySort = sort;
      return paths;
    } catch (e) {
      AppLogger.e('[PlaybackBloc] Reading the library order failed: $e');
      return null;
    }
  }

  Future<void> _onLibraryChanged(
    PlaybackLibraryChanged event,
    Emitter<PlaybackState> emit,
  ) async {
    // A playlist or folder queue is not replaced by library changes.
    if (!state.followsLibrary) return;
    final paths = await _libraryPaths();
    // A playlist may have been picked meanwhile.
    if (paths == null || !state.followsLibrary) return;
    // Songs moved into the queue stay out (the current song stays findable).
    final moved = {...state.movedToQueue}..remove(state.song?.path);
    _applyOrder(
      moved.isEmpty
          ? paths
          : [
              for (final path in paths)
                if (!moved.contains(path)) path,
            ],
      followsLibrary: true,
      emit: emit,
    );
  }

  Future<void> _onSessionRestore(
    PlaybackSessionRestore event,
    Emitter<PlaybackState> emit,
  ) async {
    try {
      await _restore(emit);
    } catch (e) {
      AppLogger.e('[PlaybackBloc] Restoring the session failed: $e');
    } finally {
      _savesSession = true;
    }
  }

  /// Restores the saved session, paused: the song at its position, its
  /// queue (songs no longer in the library are left out) and the modes.
  Future<void> _restore(Emitter<PlaybackState> emit) async {
    final session = await _sessionStore?.load();
    // A song picked meanwhile wins.
    if (session == null || state.song != null) return;
    final player = session.player;
    final queue = session.queue;
    final modes = state.copyWith(
      repeatMode: player.repeatMode,
      isShuffled: player.isShuffled,
    );
    final path = player.songPath;
    if (path == null || queue == null) {
      emit(modes);
      return;
    }

    final library = await _libraryPaths();
    final song = await songs.get(path);
    if (state.song != null) return;
    if (library == null || song == null) {
      AppLogger.i('[PlaybackBloc] The last song is gone: not restored');
      emit(modes);
      return;
    }

    final known = library.toSet();
    List<String> kept(Iterable<String> paths) => [
      for (final p in paths)
        if (known.contains(p)) p,
    ];
    final moved = kept(queue.movedToQueue).toSet()..remove(path);
    final order = queue.followsLibrary
        ? [
            for (final p in library)
              if (!moved.contains(p)) p,
          ]
        : kept(queue.order);
    final anchor = known.contains(queue.anchorPath) ? queue.anchorPath : null;
    final current = anchor ?? path;
    var shuffled = const <String>[];
    if (player.isShuffled) {
      shuffled = queue.followsLibrary || queue.shuffledOrder.isEmpty
          ? _shuffle(order, first: current)
          : kept(queue.shuffledOrder);
    }

    emit(
      PlaybackState(
        status: PlaybackStatus.paused,
        song: song,
        order: order,
        currentIndex: order.indexOf(current),
        repeatMode: player.repeatMode,
        isShuffled: player.isShuffled,
        shuffledOrder: shuffled,
        playNext: kept(queue.playNext),
        anchorPath: anchor,
        sleepTimer: state.sleepTimer,
        followsLibrary: queue.followsLibrary,
        movedToQueue: moved,
      ),
    );
    AppLogger.i('[PlaybackBloc] Restored $path at ${player.position}');

    // Loaded now, to start at the saved position (shown until then).
    _needsSource = true;
    _restoredPosition = player.position;
    try {
      await _repo.prepare(path, position: player.position);
    } catch (e) {
      AppLogger.e('[PlaybackBloc] Loading the restored song failed: $e');
    }
  }

  @override
  void onChange(Change<PlaybackState> change) {
    super.onChange(change);
    if (_sessionStore == null || !_savesSession) return;
    final before = change.currentState;
    final after = change.nextState;
    if (!identical(before.order, after.order) ||
        !identical(before.shuffledOrder, after.shuffledOrder) ||
        !identical(before.playNext, after.playNext) ||
        before.anchorPath != after.anchorPath ||
        before.followsLibrary != after.followsLibrary ||
        !identical(before.movedToQueue, after.movedToQueue)) {
      _queueSave?.cancel();
      _queueSave = Timer(Constants.sessionQueueSaveDelay, _saveQueue);
    }
    if (before.song?.path != after.song?.path ||
        before.status != after.status ||
        before.repeatMode != after.repeatMode ||
        before.isShuffled != after.isShuffled) {
      _playerSave?.cancel();
      _playerSave = Timer(Constants.sessionSaveDelay, _savePlayer);
    }
  }

  /// Saves the session now (e.g. when the app closes).
  Future<void> saveSession() async {
    if (_sessionStore == null || !_savesSession) return;
    _queueSave?.cancel();
    _playerSave?.cancel();
    await Future.wait([_saveQueue(), _savePlayer()]);
  }

  Future<void> _saveQueue() async {
    final store = _sessionStore;
    if (store == null) return;
    final s = state;
    // A library queue is read from the library again on restore.
    final queue = SessionQueue(
      followsLibrary: s.followsLibrary,
      order: s.followsLibrary ? const [] : s.order,
      shuffledOrder: s.followsLibrary || !s.isShuffled
          ? const []
          : s.shuffledOrder,
      playNext: s.playNext,
      anchorPath: s.anchorPath,
      movedToQueue: s.movedToQueue,
    );
    if (queue == _savedQueue) return;
    _savedQueue = queue;
    await store.saveQueue(queue);
  }

  Future<void> _savePlayer() async {
    final store = _sessionStore;
    if (store == null) return;
    final song = state.song;
    var position = Duration.zero;
    if (song != null) {
      if (_needsSource) {
        position = _restoredPosition;
      } else {
        try {
          position = await _repo.getCurrentPosition() ?? Duration.zero;
        } catch (e) {
          AppLogger.e('[PlaybackBloc] Reading the position failed: $e');
        }
      }
    }
    await store.savePlayer(
      SessionPlayer(
        songPath: song?.path,
        position: position,
        repeatMode: state.repeatMode,
        isShuffled: state.isShuffled,
      ),
    );
  }

  void _onSongUpdated(PlaybackSongUpdated event, Emitter<PlaybackState> emit) {
    if (state.song?.path == event.song.path) {
      emit(state.copyWith(song: event.song));
    }
  }

  Future<void> _onPlayFromLibrary(
    PlaybackPlayFromLibrary event,
    Emitter<PlaybackState> emit,
  ) async {
    final paths = await _libraryPaths();
    songs.provide(const []);
    // A new list: songs moved into the queue from the old one count again.
    _applyOrder(
      paths ?? [event.song.path],
      followsLibrary: true,
      movedToQueue: const {},
      emit: emit,
    );
    await _onPlay(PlaybackPlay(event.song), emit);
  }

  Future<void> _onPlayFromList(
    PlaybackPlayFromList event,
    Emitter<PlaybackState> emit,
  ) async {
    songs.provide(const []);
    _applyOrder(
      event.paths,
      followsLibrary: false,
      movedToQueue: const {},
      emit: emit,
    );
    await _onPlay(PlaybackPlay(event.song), emit);
  }

  /// As [_onPlayFromList], with songs that need not be in the library: the
  /// lookup keeps them while this list plays, as placeholders whose details
  /// (library copy, else the file's tags) are filled in when needed.
  Future<void> _onPlayFromSongs(
    PlaybackPlayFromSongs event,
    Emitter<PlaybackState> emit,
  ) async {
    songs.provide(event.songs, placeholders: true);
    _applyOrder(
      [for (final song in event.songs) song.path],
      followsLibrary: false,
      movedToQueue: const {},
      emit: emit,
    );
    await _onPlay(PlaybackPlay(event.song), emit);
  }

  /// Fills in the details of a placeholder song that starts playing (e.g. a
  /// file of a browsed folder) and shows them once read.
  void _fillDetails(String path) {
    if (!songs.isPlaceholder(path)) return;
    songs.get(path).then((song) {
      if (isClosed || song == null || state.song?.path != path) return;
      add(PlaybackSongUpdated(song));
    });
  }

  Future<void> _onPlayPath(
    PlaybackPlayPath event,
    Emitter<PlaybackState> emit,
  ) async {
    final song = await songs.get(event.path);
    if (song == null) {
      AppLogger.e('[PlaybackBloc] No song at ${event.path}');
      return;
    }
    await _onPlay(PlaybackPlay(song, fromQueue: event.fromQueue), emit);
  }

  /// Removes the song at [path] and the missing songs among the first
  /// [candidates], then plays the next one left, unless another song was
  /// picked meanwhile.
  Future<void> _skipMissing(String path, List<String> candidates) async {
    final checked = candidates.take(Constants.missingCheckLimit).toList();
    Set<String> missing;
    try {
      missing = await _songRepository.removeMissingSongs([path, ...checked]);
    } catch (e) {
      AppLogger.e('[PlaybackBloc] Removing missing songs failed: $e');
      missing = {path};
    }
    if (isClosed ||
        state.song?.path != path ||
        state.status != PlaybackStatus.failure) {
      return;
    }
    final next = checked.where((path) => !missing.contains(path));
    add(next.isEmpty ? const PlaybackStop() : PlaybackPlayPath(next.first));
  }

  /// Stops playback when the current song is removed, unless it failed.
  void _onSongsRemoved(
    PlaybackSongsRemoved event,
    Emitter<PlaybackState> emit,
  ) {
    final current = state.song;
    if (current == null || !event.paths.contains(current.path)) return;
    if (state.status == PlaybackStatus.failure) return;
    _repo.stop();
    emit(_stopped());
  }

  /// Stopped, keeping the queue (to play again from its start) and the
  /// user's modes.
  PlaybackState _stopped() => PlaybackState(
    status: PlaybackStatus.stopped,
    order: state.order,
    shuffledOrder: state.shuffledOrder,
    followsLibrary: state.followsLibrary,
    repeatMode: state.repeatMode,
    isShuffled: state.isShuffled,
    sleepTimer: state.sleepTimer,
  );

  /// Replaces the play order with [updated]. [movedToQueue] replaces
  /// [PlaybackState.movedToQueue] when given.
  void _applyOrder(
    List<String> updated, {
    required bool followsLibrary,
    Set<String>? movedToQueue,
    required Emitter<PlaybackState> emit,
  }) {
    final current = state.song?.path;
    final shuffledOrder = state.isShuffled
        ? _mergeShuffled(state.shuffledOrder, updated, current)
        : null;

    // No song playing yet — just sync the order.
    if (current == null) {
      emit(
        state.copyWith(
          order: updated,
          shuffledOrder: shuffledOrder,
          followsLibrary: followsLibrary,
          movedToQueue: movedToQueue,
        ),
      );
      return;
    }

    // Not in the order (e.g. a folder song): keeps playing.
    final index = updated.indexOf(current);
    emit(
      state.copyWith(
        order: updated,
        currentIndex: index,
        anchorPath: index == -1 ? null : state.anchorPath,
        shuffledOrder: shuffledOrder,
        followsLibrary: followsLibrary,
        movedToQueue: movedToQueue,
      ),
    );
  }

  Future<void> _onPlay(PlaybackPlay event, Emitter<PlaybackState> emit) async {
    final path = event.song.path;
    songs.put(event.song);
    _fillDetails(path);
    // A queued "play next" song keeps the place in the play order, so the
    // order continues after the song that was playing before it.
    final fromQueue = event.fromQueue;
    final index = fromQueue ? state.currentIndex : state.order.indexOf(path);
    final anchorPath = fromQueue ? state.anchorPath ?? state.song?.path : null;

    // A song played directly is no longer waiting to "play next".
    final playNext = fromQueue
        ? null
        : state.playNext.where((p) => p != path).toList();

    // When shuffled, keep the shuffled order if the song is part of it (e.g.
    // next/previous or a tap on an upcoming song); otherwise start a new
    // shuffled order beginning with this song.
    List<String>? shuffledOrder;
    if (!fromQueue && state.isShuffled && !state.shuffledOrder.contains(path)) {
      shuffledOrder = _shuffle(state.order, first: path);
    }

    // Cancel pending debounce
    _playDebounce?.cancel();
    if (_needsSource) {
      // Another song picked: it plays from its start.
      _needsSource = false;
      await _repo.stop();
    }

    // Stop old song immediately — no more audio, no stale duration
    if (_repo.isPlaying) await _repo.stop();

    // UI updates immediately
    emit(
      state.copyWith(
        status: PlaybackStatus.loading,
        song: event.song,
        currentIndex: index,
        songDuration: Duration.zero, // reset stale duration
        shuffledOrder: shuffledOrder,
        anchorPath: anchorPath,
        playNext: playNext,
      ),
    );

    final completer =
        Completer<void>(); // hold the emit state to update on debounce complete

    _playDebounce = Timer(const Duration(milliseconds: 400), () async {
      try {
        await _repo.play(path);
        completer.complete();
      } on PlaybackFileNotFoundException catch (e) {
        AppLogger.e('Error during playback (file not found): $e');
        emit(
          state.copyWith(
            status: PlaybackStatus.failure,
            errorType: PlaybackErrorType.fileDeleted,
          ),
        );
        final upNext = state.upNext;
        final next = state.nextPath;
        completer.completeError(e);
        unawaited(_skipMissing(path, upNext.isNotEmpty ? upNext : [?next]));
      } catch (e) {
        AppLogger.e('Error during playback: $e');
        emit(
          state.copyWith(
            status: PlaybackStatus.failure,
            errorType: PlaybackErrorType.unknown,
          ),
        );
        completer.completeError(e);
      }
    });

    try {
      await completer.future;
      emit(state.copyWith(status: PlaybackStatus.playing));
    } catch (e) {
      // Debounce timer catch block already emitted the failure state.
      AppLogger.e('Error during playback: $e');
    }
  }

  void _onPlayNext(PlaybackPlayNext event, Emitter<PlaybackState> emit) {
    // Songs the user queued with "play next" come first.
    if (state.playNext.isNotEmpty) {
      final queued = state.playNext.first;
      emit(state.copyWith(playNext: state.playNext.sublist(1)));
      add(PlaybackPlayPath(queued, fromQueue: true));
      return;
    }
    final next = state.nextInOrder;
    if (next != null) add(PlaybackPlayPath(next));
  }

  void _onPlayQueued(PlaybackPlayQueued event, Emitter<PlaybackState> emit) {
    final index = event.index;
    if (index < 0 || index >= state.playNext.length) return;
    final queued = state.playNext[index];
    emit(state.copyWith(playNext: [...state.playNext]..removeAt(index)));
    add(PlaybackPlayPath(queued, fromQueue: true));
  }

  void _onPlayPrevious(
    PlaybackPlayPrevious event,
    Emitter<PlaybackState> emit,
  ) {
    final previous = state.previousPath;
    if (previous != null) add(PlaybackPlayPath(previous));
  }

  void _onToggleShuffle(
    PlaybackToggleShuffle event,
    Emitter<PlaybackState> emit,
  ) {
    if (state.isShuffled) {
      emit(state.copyWith(isShuffled: false, shuffledOrder: const []));
    } else {
      emit(
        state.copyWith(
          isShuffled: true,
          shuffledOrder: _shuffle(state.order, first: state.song?.path),
        ),
      );
    }
  }

  void _onQueueAdd(PlaybackQueueAdd event, Emitter<PlaybackState> emit) {
    if (state.song == null) {
      add(PlaybackPlay(event.song));
      return;
    }
    final path = event.song.path;
    // Already queued: the menu says so; the queue stays as it is.
    if (state.playNext.contains(path)) return;
    songs.put(event.song);
    emit(_withoutUpcoming(path).copyWith(playNext: [...state.playNext, path]));
  }

  /// The state with [path] taken out of the rest of the play order (not out
  /// of the songs already played), as it is being queued: it then plays
  /// once, from the queue.
  PlaybackState _withoutUpcoming(String path) {
    final order = state.playOrder;
    final at = order.indexOf(path, max(0, state.orderIndex + 1));
    if (at == -1) return state;
    final newOrder = [...order]..removeAt(at);
    final moved = {...state.movedToQueue, path};
    if (!state.isShuffled) {
      return state.copyWith(order: newOrder, movedToQueue: moved);
    }
    // Also out of the plain order, so turning shuffle off doesn't bring it
    // back; its index is looked up again.
    final plain = [
      for (final p in state.order)
        if (p != path) p,
    ];
    final current = state.anchorPath ?? state.song?.path;
    return state.copyWith(
      shuffledOrder: newOrder,
      order: plain,
      currentIndex: current == null ? -1 : plain.indexOf(current),
      movedToQueue: moved,
    );
  }

  void _onQueueMoved(PlaybackQueueMoved event, Emitter<PlaybackState> emit) {
    final upNext = state.upNext;
    final from = event.from;
    if (from < 0 || from >= upNext.length) return;
    final to = event.to.clamp(0, upNext.length - 1);
    if (to == from) return;

    // Within the "play next" songs: only their order changes.
    final queued = state.playNext.length;
    if (from < queued && to < queued) {
      final queue = [...state.playNext];
      queue.insert(to, queue.removeAt(from));
      emit(state.copyWith(playNext: queue));
      return;
    }
    final moved = [...upNext];
    moved.insert(to, moved.removeAt(from));
    _setUpNext(moved, emit);
  }

  void _onQueueRemoved(
    PlaybackQueueRemoved event,
    Emitter<PlaybackState> emit,
  ) {
    final upNext = state.upNext;
    final index = event.index;
    if (index < 0 || index >= upNext.length) return;

    if (index < state.playNext.length) {
      emit(state.copyWith(playNext: [...state.playNext]..removeAt(index)));
      return;
    }
    _setUpNext([...upNext]..removeAt(index), emit);
  }

  void _onQueueMovedTo(
    PlaybackQueueMovedTo event,
    Emitter<PlaybackState> emit,
  ) {
    final (:paths, currentIndex: current) = state.queue;
    final from = event.from;
    if (from < 0 || from >= paths.length) return;
    final to = event.to.clamp(0, paths.length - 1);
    if (to == from) return;

    // Only songs to come: as before.
    if (from > current && to > current) {
      _onQueueMoved(
        PlaybackQueueMoved(from - current - 1, to - current - 1),
        emit,
      );
      return;
    }
    final moved = [...paths];
    moved.insert(to, moved.removeAt(from));
    // Where the current song ends up.
    final int newCurrent;
    if (from == current) {
      newCurrent = to;
    } else if (from < current && to >= current) {
      newCurrent = current - 1;
    } else if (from > current && to <= current) {
      newCurrent = current + 1;
    } else {
      newCurrent = current;
    }
    _setQueue(moved, newCurrent, emit);
  }

  void _onQueueRemovedAt(
    PlaybackQueueRemovedAt event,
    Emitter<PlaybackState> emit,
  ) {
    final (:paths, currentIndex: current) = state.queue;
    final position = event.position;
    if (position < 0 || position >= paths.length) return;

    if (position > current) {
      // A song to come: as before.
      _onQueueRemoved(PlaybackQueueRemoved(position - current - 1), emit);
    } else if (position < current) {
      // A played song: Previous skips it.
      _setQueue([...paths]..removeAt(position), current - 1, emit);
    }
    // The playing song stays.
  }

  /// Makes [paths] the queue, the current song at [current] (-1: none).
  /// "Play next" songs join the order; each song is kept once.
  void _setQueue(List<String> paths, int current, Emitter<PlaybackState> emit) {
    final song = current >= 0 ? paths[current] : null;
    final seen = <String>{?song};
    final upcoming = [
      for (final path in paths.skip(current + 1))
        if (seen.add(path)) path,
    ];
    final played = [
      for (final path in paths.take(max(current, 0)))
        if (seen.add(path)) path,
    ];
    final order = [...played, ?song, ...upcoming];
    final plain = _plainOrderFor(order);
    emit(
      state.copyWith(
        order: plain,
        shuffledOrder: state.isShuffled ? order : null,
        playNext: const [],
        currentIndex: song == null ? null : plain.indexOf(song),
        anchorPath: null,
        followsLibrary: false,
      ),
    );
  }

  /// The unshuffled order matching a new play [order].
  List<String> _plainOrderFor(List<String> order) {
    if (!state.isShuffled) return order;
    final inOrder = order.toSet();
    final known = state.order.toSet();
    return [
      for (final path in state.order)
        if (inOrder.contains(path)) path,
      for (final path in order)
        if (!known.contains(path)) path,
    ];
  }

  /// Makes [upNext] what plays after the current song. The "play next"
  /// songs become part of the play order, and the edited order no longer
  /// follows the library (a library change would undo the edit).
  void _setUpNext(List<String> upNext, Emitter<PlaybackState> emit) {
    final song = state.song?.path;
    final order = state.playOrder;
    final index = song == null ? -1 : state.orderIndex;
    final played = index >= 0 && index < order.length
        ? order.sublist(0, index + 1)
        : const <String>[];

    // Each song once: the current song (or the song a "play next" song
    // follows) stays where it is; a song moved up is no longer "played".
    final seen = <String>{?song, ?state.anchorPath};
    final upcoming = [
      for (final path in upNext)
        if (seen.add(path)) path,
    ];
    final upcomingPaths = upcoming.toSet();
    final newOrder = [
      for (final path in played)
        if (!upcomingPaths.contains(path)) path,
      ...upcoming,
    ];

    // Shuffled: the order is the shuffled order; the plain order keeps its
    // order but loses removed songs and gains queued ones.
    final List<String> plain;
    if (state.isShuffled) {
      final inOrder = newOrder.toSet();
      final known = state.order.toSet();
      plain = [
        for (final path in state.order)
          if (inOrder.contains(path)) path,
        for (final path in newOrder)
          if (!known.contains(path)) path,
      ];
    } else {
      plain = newOrder;
    }

    final anchor = state.anchorPath ?? song;
    emit(
      state.copyWith(
        order: plain,
        shuffledOrder: state.isShuffled ? newOrder : null,
        playNext: const [],
        currentIndex: anchor == null ? null : plain.indexOf(anchor),
        followsLibrary: false,
      ),
    );
  }

  void _onQueueNext(PlaybackQueueNext event, Emitter<PlaybackState> emit) {
    if (state.song == null) {
      add(PlaybackPlay(event.song));
      return;
    }
    final path = event.song.path;
    songs.put(event.song);
    emit(
      _withoutUpcoming(
        path,
      ).copyWith(playNext: [path, ...state.playNext.where((p) => p != path)]),
    );
  }

  void _onSetSleepTimer(
    PlaybackSetSleepTimer event,
    Emitter<PlaybackState> emit,
  ) {
    _sleepTimer?.cancel();
    _sleepTimer = null;

    final duration = event.option?.duration;
    if (duration != null) {
      _sleepTimer = Timer(duration, () {
        if (!isClosed) add(const PlaybackSleepTimerElapsed());
      });
    }
    emit(state.copyWith(sleepTimer: event.option));
  }

  void _onSleepTimerElapsed(
    PlaybackSleepTimerElapsed event,
    Emitter<PlaybackState> emit,
  ) {
    _sleepTimer = null;
    emit(state.copyWith(sleepTimer: null));
    add(const PlaybackPause());
  }

  void _onCycleRepeatMode(
    PlaybackCycleRepeatMode event,
    Emitter<PlaybackState> emit,
  ) {
    final next = switch (state.repeatMode) {
      RepeatMode.off => RepeatMode.all,
      RepeatMode.all => RepeatMode.one,
      RepeatMode.one => RepeatMode.off,
    };
    emit(state.copyWith(repeatMode: next));
  }

  /// Returns [paths] in random order. When [first] is in [paths] it is
  /// moved to the front, so the current song stays current.
  List<String> _shuffle(List<String> paths, {String? first}) {
    final rest = [...paths];
    final head = first != null && rest.remove(first) ? first : null;
    rest.shuffle(_random);
    return [?head, ...rest];
  }

  /// Keeps the existing shuffled order for paths still in [updated], drops
  /// removed ones and adds new ones at the end in random order.
  List<String> _mergeShuffled(
    List<String> shuffled,
    List<String> updated,
    String? current,
  ) {
    if (shuffled.isEmpty) return _shuffle(updated, first: current);

    final inUpdated = updated.toSet();
    final kept = <String>{
      for (final path in shuffled)
        if (inUpdated.contains(path)) path,
    };
    final added = [
      for (final path in updated)
        if (!kept.contains(path)) path,
    ]..shuffle(_random);
    return [...kept, ...added];
  }

  Future<void> _onPause(
    PlaybackPause event,
    Emitter<PlaybackState> emit,
  ) async {
    if (state.song == null) return;
    if (state.status != PlaybackStatus.playing && !_repo.isPlaying) {
      return;
    }
    try {
      await _repo.pause();
      emit(
        state.copyWith(
          status: _repo.isPlaying
              ? PlaybackStatus.playing
              : PlaybackStatus.paused,
        ),
      );
    } catch (e) {
      AppLogger.e('Error during pause: $e');

      emit(
        state.copyWith(
          status: PlaybackStatus.failure,
          errorType: PlaybackErrorType.unknown,
        ),
      );
    }
  }

  Future<void> _onResume(
    PlaybackResume event,
    Emitter<PlaybackState> emit,
  ) async {
    if (state.song == null) return;
    if (state.status == PlaybackStatus.playing || _repo.isPlaying) {
      return;
    }

    try {
      if (_needsSource) {
        // Loaded again in case that failed at start. The player moves it to
        // its position once it runs; playing shows now.
        final path = state.song!.path;
        await _repo.prepare(path, position: _restoredPosition);
        await _repo.play(path);
        _needsSource = false;
        emit(state.copyWith(status: PlaybackStatus.playing));
        return;
      }
      await _repo.resume();
      emit(
        state.copyWith(
          status: _repo.isPlaying
              ? PlaybackStatus.playing
              : PlaybackStatus.paused,
        ),
      );
    } catch (e) {
      AppLogger.e('Error during resume: $e');

      emit(
        state.copyWith(
          status: PlaybackStatus.failure,
          errorType: PlaybackErrorType.unknown,
        ),
      );
    }
  }

  Future<void> _onSeek(PlaybackSeek event, Emitter<PlaybackState> emit) async {
    if (state.song == null) return;
    if (_needsSource) {
      // Not started yet: it starts there.
      _restoredPosition = event.position;
      try {
        await _repo.seek(event.position);
      } catch (e) {
        AppLogger.e('[PlaybackBloc] Moving the restored song failed: $e');
      }
      return;
    }
    await _seekTo(event.position, emit);
  }

  Future<void> _onSeekBy(
    PlaybackSeekBy event,
    Emitter<PlaybackState> emit,
  ) async {
    final length = state.songDuration;
    if (state.song == null || length <= Duration.zero) return;

    final Duration current;
    try {
      current = await _repo.getCurrentPosition() ?? Duration.zero;
    } catch (e) {
      AppLogger.e('Error reading the position: $e');
      return;
    }
    var target = current + event.offset;
    if (target < Duration.zero) target = Duration.zero;
    if (target > length) target = length;
    await _seekTo(target, emit);
  }

  Future<void> _seekTo(Duration position, Emitter<PlaybackState> emit) async {
    try {
      await _repo.seek(position);
    } catch (e) {
      AppLogger.e('Error during seek: $e');

      emit(
        state.copyWith(
          status: PlaybackStatus.failure,
          errorType: PlaybackErrorType.unknown,
        ),
      );
    }
  }

  Future<void> _onStop(PlaybackStop event, Emitter<PlaybackState> emit) async {
    try {
      await _repo.stop();
      emit(_stopped());
    } catch (e) {
      AppLogger.e('Error during stop: $e');

      emit(
        state.copyWith(
          status: PlaybackStatus.failure,
          errorType: PlaybackErrorType.unknown,
        ),
      );
    }
  }

  @override
  Future<void> close() async {
    await saveSession();
    _queueSave?.cancel();
    _playerSave?.cancel();
    _playDebounce?.cancel();
    _sleepTimer?.cancel();
    _libraryRefresh?.cancel();
    await _songSub.cancel();
    await _removedSub.cancel();
    await _changedSub.cancel();
    await _libraryChangedSub.cancel();
    await _scanSub.cancel();
    await _completeSub.cancel();
    await _durationSub.cancel();
    await _repo.dispose();
    return super.close();
  }
}
