import 'package:equatable/equatable.dart';
import 'package:mechanix_music/core/utils/enums.dart';
import 'package:mechanix_music/features/music/data/models/song_model.dart';

abstract class PlaybackEvent extends Equatable {
  const PlaybackEvent();

  @override
  List<Object?> get props => [];
}

class PlaybackPlay extends PlaybackEvent {
  final SongModel song;

  /// True when [song] comes from the "play next" queue: the position in the
  /// play order is kept, so playback continues after the song that was
  /// playing before the queued ones.
  final bool fromQueue;

  const PlaybackPlay(this.song, {this.fromQueue = false});

  @override
  List<Object?> get props => [song, fromQueue];
}

/// Plays the song at [path] (loaded from the library first). Nothing
/// happens when no song is at [path].
class PlaybackPlayPath extends PlaybackEvent {
  final String path;

  /// As [PlaybackPlay.fromQueue].
  final bool fromQueue;

  const PlaybackPlayPath(this.path, {this.fromQueue = false});

  @override
  List<Object?> get props => [path, fromQueue];
}

/// Plays [song] with the whole library, in the All tracks sort, as the
/// queue. The queue then follows library changes.
class PlaybackPlayFromLibrary extends PlaybackEvent {
  final SongModel song;
  const PlaybackPlayFromLibrary(this.song);

  @override
  List<Object?> get props => [song];
}

/// Plays [song] with [paths] (a playlist, folder or search result) as the
/// queue. Library changes leave this queue alone.
class PlaybackPlayFromList extends PlaybackEvent {
  final SongModel song;
  final List<String> paths;
  const PlaybackPlayFromList(this.song, this.paths);

  @override
  List<Object?> get props => [song, paths];
}

/// Plays [song] with [songs] as the queue: files that need not be in the
/// library (e.g. the audio files of a browsed folder). Library changes leave
/// this queue alone.
class PlaybackPlayFromSongs extends PlaybackEvent {
  final SongModel song;
  final List<SongModel> songs;
  const PlaybackPlayFromSongs(this.song, this.songs);

  @override
  List<Object?> get props => [song, songs];
}

class PlaybackPause extends PlaybackEvent {
  const PlaybackPause();
}

class PlaybackResume extends PlaybackEvent {
  const PlaybackResume();
}

class PlaybackSeek extends PlaybackEvent {
  final Duration position;
  const PlaybackSeek(this.position);

  @override
  List<Object?> get props => [position];
}

/// Seeks [offset] from the current position, within the song.
class PlaybackSeekBy extends PlaybackEvent {
  final Duration offset;
  const PlaybackSeekBy(this.offset);

  @override
  List<Object?> get props => [offset];
}

class PlaybackStop extends PlaybackEvent {
  const PlaybackStop();
}

class PlaybackPlayNext extends PlaybackEvent {
  const PlaybackPlayNext();
}

class PlaybackPlayPrevious extends PlaybackEvent {
  const PlaybackPlayPrevious();
}

/// Songs whose file is gone.
class PlaybackSongsRemoved extends PlaybackEvent {
  final List<String> paths;
  const PlaybackSongsRemoved(this.paths);

  @override
  List<Object?> get props => [paths];
}

/// The library or its sort changed: a queue that follows the library reads
/// the library's paths again.
class PlaybackLibraryChanged extends PlaybackEvent {
  const PlaybackLibraryChanged();
}

/// A library song changed (its tags or favourite): the current song is
/// shown with the new data.
class PlaybackSongUpdated extends PlaybackEvent {
  final SongModel song;
  const PlaybackSongUpdated(this.song);

  @override
  List<Object?> get props => [song];
}

class PlaybackDurationUpdated extends PlaybackEvent {
  final Duration duration;
  const PlaybackDurationUpdated(this.duration);

  @override
  List<Object?> get props => [duration];
}

/// Turns shuffle on or off. When turned on, the current song stays first and
/// the rest of the queue is played in random order.
class PlaybackToggleShuffle extends PlaybackEvent {
  const PlaybackToggleShuffle();
}

/// Cycles the repeat mode: off → all → one → off.
class PlaybackCycleRepeatMode extends PlaybackEvent {
  const PlaybackCycleRepeatMode();
}

/// Plays [song] right after the current one (before the rest of the queue).
/// Plays it immediately when nothing is playing.
class PlaybackQueueNext extends PlaybackEvent {
  final SongModel song;
  const PlaybackQueueNext(this.song);

  @override
  List<Object?> get props => [song];
}

/// Plays the "play next" song at [index] now, keeping the place in the order.
class PlaybackPlayQueued extends PlaybackEvent {
  final int index;
  const PlaybackPlayQueued(this.index);

  @override
  List<Object?> get props => [index];
}

/// Adds a song to the end of the "play next" queue: after the songs queued
/// before it, before the rest of the play order.
class PlaybackQueueAdd extends PlaybackEvent {
  final SongModel song;
  const PlaybackQueueAdd(this.song);

  @override
  List<Object?> get props => [song];
}

/// Moves a song of [PlaybackState.upNext] from [from] to [to] (its final
/// position, as [ReorderableList.onReorderItem] reports it).
class PlaybackQueueMoved extends PlaybackEvent {
  final int from;
  final int to;
  const PlaybackQueueMoved(this.from, this.to);

  @override
  List<Object?> get props => [from, to];
}

/// Removes the song at [index] of [PlaybackState.upNext].
class PlaybackQueueRemoved extends PlaybackEvent {
  final int index;
  const PlaybackQueueRemoved(this.index);

  @override
  List<Object?> get props => [index];
}

/// Moves a song in the whole queue ([PlaybackState.queue]) from [from] to
/// its final position [to]. The playing song can move too.
class PlaybackQueueMovedTo extends PlaybackEvent {
  final int from;
  final int to;
  const PlaybackQueueMovedTo(this.from, this.to);

  @override
  List<Object?> get props => [from, to];
}

/// Removes the song at [position] of the whole queue, except the playing one.
class PlaybackQueueRemovedAt extends PlaybackEvent {
  final int position;
  const PlaybackQueueRemovedAt(this.position);

  @override
  List<Object?> get props => [position];
}

/// Sets (or with null, cancels) the sleep timer.
class PlaybackSetSleepTimer extends PlaybackEvent {
  final SleepTimerOption? option;
  const PlaybackSetSleepTimer(this.option);

  @override
  List<Object?> get props => [option];
}

/// The timed sleep timer ran out.
class PlaybackSleepTimerElapsed extends PlaybackEvent {
  const PlaybackSleepTimerElapsed();
}

/// Restores the last saved session (paused), unless a song plays already.
class PlaybackSessionRestore extends PlaybackEvent {
  const PlaybackSessionRestore();
}
