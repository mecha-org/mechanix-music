import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mechanix_music/core/utils/enums.dart';
import 'package:mechanix_music/core/utils/helper.dart';
import 'package:mechanix_music/features/music/bloc/song_bloc.dart';
import 'package:mechanix_music/features/music/bloc/song_event.dart';
import 'package:mechanix_music/features/music/bloc/song_state.dart';
import 'package:mechanix_music/features/music/data/models/scan_progress.dart';
import 'package:mechanix_music/features/music/data/models/song_model.dart';
import 'package:mechanix_music/features/music/presentation/widgets/all_tracks/all_tracks_tile.dart';
import 'package:mechanix_music/l10n/music_localizations.dart';
import 'package:widgets/widgets.dart';

/// The All tracks tab: the library as a swipeable list. Swiping a row
/// reveals its menu (play next, add to playlist, favourite, sleep timer).
/// Shows scan progress above the list.
class AllTracksView extends StatelessWidget {
  const AllTracksView({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final messageStyle = theme.textTheme.headlineSmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );

    // Layout only: the scan status and the list select their own data.
    return BlocBuilder<SongBloc, SongState>(
      buildWhen: (previous, current) => _layout(previous) != _layout(current),
      builder: (context, state) {
        return switch (state) {
          SongInitial() || SongLoading() => const Center(
            key: ValueKey('all_tracks_loading'),
            child: CircularProgressIndicator(),
          ),
          SongError(:final errorType) => Center(
            key: const ValueKey('all_tracks_error'),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              spacing: 16,
              children: [
                Text(
                  songErrorMessage(l10n, errorType),
                  textAlign: TextAlign.center,
                  style: messageStyle,
                ),
                MechanixButton.outline(
                  key: const ValueKey('all_tracks_retry'),
                  size: ButtonSize.medium,
                  labelText: Text(l10n.retry.toUpperCase()),
                  onPressed: () =>
                      context.read<SongBloc>().add(const SongInitialized()),
                ),
              ],
            ),
          ),
          SongLoaded(:final songs, :final scan) when songs.isEmpty => Center(
            key: const ValueKey('all_tracks_empty'),
            child: scan != null
                ? const _ScanStatus()
                : Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 32),
                    child: Text(
                      l10n.allTracksEmpty,
                      textAlign: TextAlign.center,
                      style: messageStyle,
                    ),
                  ),
          ),
          SongLoaded(:final scan) => Column(
            children: [
              if (scan != null) const _ScanStatus(),
              const Expanded(child: _TrackList()),
            ],
          ),
        };
      },
    );
  }

  /// What the layout depends on.
  static Object? _layout(SongState state) => switch (state) {
    SongInitial() || SongLoading() => SongLoading,
    SongError(:final errorType) => errorType,
    SongLoaded(:final songs, :final scan) => (songs.isEmpty, scan != null),
  };
}

/// What the list shows.
typedef _ListData = ({
  List<SongModel> songs,
  bool hasMore,
  bool isLoadingMore,
  SongSort sort,
});

class _TrackList extends StatelessWidget {
  const _TrackList();

  @override
  Widget build(BuildContext context) {
    return BlocSelector<SongBloc, SongState, _ListData?>(
      selector: (state) => state is SongLoaded
          ? (
              songs: state.songs,
              hasMore: state.hasMore,
              isLoadingMore: state.isLoadingMore,
              sort: state.sort,
            )
          : null,
      builder: (context, data) =>
          data == null ? const SizedBox.shrink() : _list(context, data),
    );
  }

  Widget _list(BuildContext context, _ListData state) {
    final songs = state.songs;
    final showLoader = state.isLoadingMore;

    return ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(
        dragDevices: {PointerDeviceKind.touch, PointerDeviceKind.mouse},
      ),
      child: MechanixSwipableList(
        key: const ValueKey('all_tracks_list'),
        child: ListView.builder(
          // A new order starts at the top.
          key: ValueKey(state.sort),
          itemCount: songs.length + (showLoader ? 1 : 0),
          itemBuilder: (context, index) {
            if (index >= songs.length) {
              return const Padding(
                padding: EdgeInsets.all(16),
                child: Center(child: CircularProgressIndicator()),
              );
            }

            // Fetch the next page when the last row is built. SongBloc
            // ignores the request while a page is loading or none is left.
            if (index == songs.length - 1 && state.hasMore) {
              context.read<SongBloc>().add(const SongLoadMore());
            }

            return Padding(
              padding: const EdgeInsets.only(bottom: 20),
              child: AllTracksTile(
                key: ValueKey(songs[index].path),
                song: songs[index],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Scan text over a progress bar.
class _ScanStatus extends StatelessWidget {
  const _ScanStatus();

  @override
  Widget build(BuildContext context) {
    return BlocSelector<SongBloc, SongState, ScanProgress?>(
      selector: (state) => state is SongLoaded ? state.scan : null,
      builder: (context, scan) =>
          scan == null ? const SizedBox.shrink() : _status(context, scan),
    );
  }

  Widget _status(BuildContext context, ScanProgress scan) {
    final theme = Theme.of(context);
    return Padding(
      key: const ValueKey('all_tracks_scan'),
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            AppLocalizations.of(
              context,
            )!.scanningProgress(scan.done, scan.total),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          LinearProgressIndicator(
            value: scan.fraction,
            minHeight: 2,
            color: theme.colorScheme.primary,
            backgroundColor: theme.colorScheme.surfaceContainerHighest,
          ),
        ],
      ),
    );
  }
}
