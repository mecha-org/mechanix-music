import 'dart:async';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:mechanix_music/core/exceptions/app_exceptions.dart';
import 'package:mechanix_music/core/utils/app_logger.dart';
import 'package:mechanix_music/features/music/data/repository/playback_repository.dart';

class PlaybackRepositoryImpl extends PlaybackRepository {
  PlaybackRepositoryImpl({AudioPlayer? audioPlayer})
    : _audioPlayer = audioPlayer ?? AudioPlayer() {
    // The elinux player never reports a failed seek: don't wait 30 s.
    AudioPlayer.seekingTimeout = seekTimeout;
    // Replaces default FramePositionUpdater (60 calls/sec) with timer-based (2 calls/sec)
    _audioPlayer.positionUpdater = TimerPositionUpdater(
      getPosition: () async =>
          (await _audioPlayer.getCurrentPosition()) ?? Duration.zero,
      interval: const Duration(milliseconds: 500),
    );
  }

  /// How long a seek may take before it counts as failed.
  static const seekTimeout = Duration(seconds: 5);

  final AudioPlayer _audioPlayer;

  /// A prepared song not played yet (see [prepare]).
  String? _preparedUrl;

  /// Where the prepared song starts; reported until it gets there.
  Duration? _start;
  final _starts = StreamController<Duration>.broadcast();

  void _showStart(Duration position) {
    _start = position;
    if (!_starts.isClosed) _starts.add(position);
  }

  @override
  bool get isPlaying => _audioPlayer.state == PlayerState.playing;

  @override
  Future<void> play(String url) async {
    try {
      if (!await File(url).exists()) {
        throw PlaybackFileNotFoundException('Playback file not found: $url');
      }
      final start = url == _preparedUrl ? _start : null;
      _preparedUrl = null;
      _start = start != null && start > Duration.zero ? start : null;
      await _audioPlayer.play(DeviceFileSource(url));
      if (_start != null) unawaited(_moveToStart());
    } catch (e) {
      AppLogger.e('[PlaybackRepositoryImpl] Error playing audio: $e');
      rethrow;
    }
  }

  @override
  Future<void> prepare(
    String url, {
    Duration position = Duration.zero,
  }) async {
    try {
      if (!await File(url).exists()) {
        throw PlaybackFileNotFoundException('Playback file not found: $url');
      }
      _preparedUrl = url;
      _showStart(position);
      await _audioPlayer.setSource(DeviceFileSource(url));
    } catch (e) {
      AppLogger.e('[PlaybackRepositoryImpl] Error preparing audio: $e');
      rethrow;
    }
  }

  /// Seeks to [_start] once the song runs: GStreamer can't seek a song that
  /// is still loading.
  Future<void> _moveToStart() async {
    try {
      await _audioPlayer.onPositionChanged.first.timeout(seekTimeout);
    } catch (_) {
      // Paused meanwhile, or no update: try anyway.
    }
    final start = _start;
    if (start == null) return; // another song or a seek took over
    try {
      await _audioPlayer.seek(start);
    } catch (e) {
      AppLogger.e('[PlaybackRepositoryImpl] Error moving to $start: $e');
    }
    if (_start == start) _start = null;
  }

  @override
  Future<void> pause() async {
    try {
      await _audioPlayer.pause();
    } catch (e) {
      AppLogger.e('[PlaybackRepositoryImpl] Error pausing audio: $e');
      rethrow;
    }
  }

  @override
  Future<void> resume() async {
    try {
      await _audioPlayer.resume();
    } catch (e) {
      AppLogger.e('[PlaybackRepositoryImpl] Error resuming audio: $e');
      rethrow;
    }
  }

  @override
  Future<void> seek(Duration position) async {
    if (_preparedUrl != null) {
      // Not played yet: it starts there.
      _showStart(position);
      return;
    }
    _start = null; // a move to the start is no longer wanted
    try {
      await _audioPlayer.seek(position);
    } catch (e) {
      AppLogger.e('[PlaybackRepositoryImpl] Error seeking audio: $e');
      rethrow;
    }
  }

  @override
  Future<void> stop() async {
    _preparedUrl = null;
    _start = null;
    try {
      await _audioPlayer.stop();
    } catch (e) {
      AppLogger.e('[PlaybackRepositoryImpl] Error stopping audio: $e');
      rethrow;
    }
  }

  @override
  Stream<Duration> get onPositionChanged {
    // The player's positions, or [_start] until it gets there.
    StreamSubscription<Duration>? positions;
    StreamSubscription<Duration>? starts;
    late final StreamController<Duration> controller;
    controller = StreamController<Duration>(
      onListen: () {
        positions = _audioPlayer.onPositionChanged.listen(
          (position) {
            if (_start == null) controller.add(position);
          },
          onError: controller.addError,
        );
        starts = _starts.stream.listen(controller.add);
      },
      onCancel: () async {
        await positions?.cancel();
        await starts?.cancel();
      },
    );
    return controller.stream;
  }

  @override
  Stream<Duration> get onDurationChanged => _audioPlayer.onDurationChanged;

  @override
  Stream<void> get onSongComplete => _audioPlayer.onPlayerComplete;

  @override
  Stream<void> get onSeekComplete => _audioPlayer.onSeekComplete;

  @override
  Future<Duration?> getDuration() => _audioPlayer.getDuration();

  @override
  Future<Duration?> getCurrentPosition() async =>
      _start ?? await _audioPlayer.getCurrentPosition();

  @override
  Future<void> dispose() async {
    await _starts.close();
    await _audioPlayer.dispose();
  }
}
