import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:mechanix_music/core/utils/enums.dart';
import 'package:mechanix_music/features/music/data/models/scan_progress.dart';
import 'package:mechanix_music/features/music/data/models/song_model.dart';

sealed class SongEvent extends Equatable {
  const SongEvent();

  @override
  List<Object?> get props => [];
}

final class SongInitialized extends SongEvent {
  const SongInitialized();
}

final class SongLoadMore extends SongEvent {
  const SongLoadMore();
}

final class SongUpsert extends SongEvent {
  final SongModel song;
  const SongUpsert(this.song);

  @override
  List<Object?> get props => [song];
}

final class SongDelete extends SongEvent {
  final SongModel song;
  const SongDelete(this.song);

  @override
  List<Object?> get props => [song];
}

final class SongSyncCompleted extends SongEvent {
  const SongSyncCompleted();
}

/// Toggles [song] in Favourites; [done] fails if saving fails.
final class SongToggleFavourite extends SongEvent {
  final SongModel song;
  final Completer<void>? done;
  const SongToggleFavourite(this.song, {this.done});

  @override
  List<Object?> get props => [song];
}

/// Lists the songs in [sort] order.
final class SongSortChanged extends SongEvent {
  final SongSort sort;
  const SongSortChanged(this.sort);

  @override
  List<Object?> get props => [sort];
}

/// Scan progress; null when done.
final class SongScanProgressed extends SongEvent {
  final ScanProgress? progress;
  const SongScanProgressed(this.progress);

  @override
  List<Object?> get props => [progress];
}
