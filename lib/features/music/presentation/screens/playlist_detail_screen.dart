import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mechanix_music/core/utils/app_logger.dart';
import 'package:mechanix_music/core/utils/icons.dart';
import 'package:mechanix_music/features/music/bloc/player/player_bloc.dart';
import 'package:mechanix_music/features/music/bloc/player/player_state.dart';
import 'package:mechanix_music/features/music/bloc/playlist/playlist_bloc.dart';
import 'package:mechanix_music/features/music/bloc/song_bloc.dart';
import 'package:mechanix_music/features/music/bloc/song_event.dart';
import 'package:mechanix_music/features/music/bloc/song_state.dart';
import 'package:mechanix_music/features/music/data/models/playlist.dart';
import 'package:mechanix_music/features/music/data/models/song_model.dart';
import 'package:mechanix_music/features/music/data/repository/song_repository.dart';
import 'package:mechanix_music/features/music/presentation/widgets/all_tracks/track_artwork.dart';
import 'package:mechanix_music/features/music/presentation/widgets/music/music_mini_player.dart';
import 'package:mechanix_music/features/music/presentation/widgets/playlists/delete_playlist_confirmation_sheet.dart';
import 'package:mechanix_music/features/music/presentation/widgets/playlists/playlist_collage.dart';
import 'package:mechanix_music/features/music/presentation/widgets/playlists/playlist_track_tile.dart';
import 'package:mechanix_music/features/music/presentation/widgets/playlists/rename_playlist_sheet.dart';
import 'package:mechanix_music/l10n/music_localizations.dart';
import 'package:widgets/widgets.dart';

/// Maps a drag in the shown rows to `from`/`to` in [paths] for
/// [PlaylistSongMoved]. `to` is the index of the song it now precedes, or
/// `paths.length` for the end.
@visibleForTesting
({int from, int to})? playlistSongMove(
  List<String> paths,
  List<String> shown,
  int oldIndex,
  int newIndex,
) {
  if (oldIndex < 0 || oldIndex >= shown.length) return null;
  final reordered = [...shown];
  final moving = reordered.removeAt(oldIndex);
  reordered.insert(newIndex.clamp(0, reordered.length), moving);
  final at = reordered.indexOf(moving);
  final from = paths.indexOf(moving);
  if (from == -1 || at == oldIndex) return null;
  // The song it now comes before, if any.
  final before = at + 1 < reordered.length ? reordered[at + 1] : null;
  final to = before == null ? paths.length : paths.indexOf(before);
  if (to == -1) return null;
  return (from: from, to: to);
}

/// A playlist: its songs (reorderable, swipe for the menu) followed by the
/// library songs that can be added to it. [isNew] shows the "Create
/// playlist" title for a playlist that was just created.
class PlaylistDetailScreen extends StatelessWidget {
  const PlaylistDetailScreen({
    super.key,
    required this.playlistId,
    this.isNew = false,
  });

  final String playlistId;
  final bool isNew;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);

    return Scaffold(
      backgroundColor: theme.colorScheme.surfaceContainerLowest,
      appBar: MechanixAppBar.small(
        primary: false,
        backgroundColor: Colors.transparent,
        leading: MechanixIconButton.standard(
          key: const ValueKey('playlist_back_button'),
          type: IconButtonType.rounded,
          icon: Image.asset(
            MusicIcons.backIcon,
            color: theme.colorScheme.onSurface,
            width: 24,
            height: 24,
          ),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: isNew ? Text(l10n.createPlaylist) : null,
      ),
      body: BlocSelector<PlaylistBloc, PlaylistState, Playlist?>(
        selector: (state) => state.byId(playlistId),
        builder: (context, playlist) {
          if (playlist == null) {
            return const Center(child: CircularProgressIndicator());
          }
          return _PlaylistBody(playlist: playlist);
        },
      ),
      bottomNavigationBar: BlocSelector<PlaybackBloc, PlaybackState, bool>(
        selector: (state) => state.song != null,
        builder: (context, hasSong) =>
            hasSong ? const MusicMiniPlayer() : const SizedBox.shrink(),
      ),
    );
  }
}

class _PlaylistBody extends StatefulWidget {
  const _PlaylistBody({required this.playlist});

  final Playlist playlist;

  @override
  State<_PlaylistBody> createState() => _PlaylistBodyState();
}

class _PlaylistBodyState extends State<_PlaylistBody> {
  /// Library songs of the playlist, by path. Filled lazily so reordering
  /// or adding a song doesn't reload (and flicker) the whole list.
  final Map<String, SongModel> _songsByPath = {};

  @override
  void initState() {
    super.initState();
    _fetchMissing();
  }

  @override
  void didUpdateWidget(_PlaylistBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    _fetchMissing();
  }

  Future<void> _fetchMissing() async {
    final missing = widget.playlist.songPaths
        .where((p) => !_songsByPath.containsKey(p))
        .toList();
    if (missing.isEmpty) return;
    final List<SongModel> songs;
    try {
      songs = await context.read<SongRepository>().getSongsByPaths(missing);
    } catch (e) {
      // The library could not be opened; the rows stay empty.
      AppLogger.e('[PlaylistDetail] Loading songs failed: $e');
      return;
    }
    if (!mounted) return;
    setState(() {
      for (final song in songs) {
        _songsByPath[song.path] = song;
      }
    });
  }

  /// Playlist songs in order (paths whose file left the library are hidden).
  List<SongModel> get _songs => [
    for (final path in widget.playlist.songPaths) ?_songsByPath[path],
  ];

  void _onReorder(List<SongModel> shown, int oldIndex, int newIndex) {
    final move = playlistSongMove(
      widget.playlist.songPaths,
      [for (final song in shown) song.path],
      oldIndex,
      newIndex,
    );
    if (move == null) return;
    context.read<PlaylistBloc>().add(
      PlaylistSongMoved(widget.playlist.id, move.from, move.to),
    );
  }

  @override
  Widget build(BuildContext context) {
    final playlist = widget.playlist;
    final songs = _songs;

    return ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(
        dragDevices: {PointerDeviceKind.touch, PointerDeviceKind.mouse},
      ),
      child: MechanixSwipableList(
        child: CustomScrollView(
          key: const ValueKey('playlist_detail_scroll'),
          slivers: [
            SliverToBoxAdapter(child: _Header(playlist: playlist)),
            SliverReorderableList(
              itemCount: songs.length,
              onReorderItem: (oldIndex, newIndex) =>
                  _onReorder(songs, oldIndex, newIndex),
              itemBuilder: (context, index) => Padding(
                key: ValueKey('playlist_track_${songs[index].path}'),
                padding: const EdgeInsets.only(bottom: 20),
                child: PlaylistTrackTile(
                  index: index,
                  song: songs[index],
                  playlistId: playlist.id,
                  playlistSongs: songs,
                ),
              ),
            ),
            SliverToBoxAdapter(child: _AddTracksHeader(playlist: playlist)),
            _AddTracksList(playlist: playlist),
            const SliverToBoxAdapter(child: SizedBox(height: 20)),
          ],
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.playlist});

  final Playlist playlist;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 12, 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PlaylistCollage(songPaths: playlist.songPaths, size: 128),
          const SizedBox(width: 16),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    playlist.name,
                    key: const ValueKey('playlist_detail_name'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    l10n.tracksCount(
                      playlist.trackCount.toString().padLeft(2, '0'),
                    ),
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: theme.colorScheme.onSecondaryFixed,
                    ),
                  ),
                ],
              ),
            ),
          ),
          // Favourites is a fixed playlist: it cannot be renamed or deleted.
          if (!playlist.isFixed) ...[
            MechanixIconButton.standard(
              key: const ValueKey('rename_playlist_button'),
              type: IconButtonType.rounded,
              icon: Image.asset(
                MusicIcons.edit,
                color: theme.colorScheme.primary,
                width: 20,
                height: 20,
              ),
              onPressed: () => showRenamePlaylistSheet(context, playlist),
            ),
            const SizedBox(width: 12),
            MechanixIconButton.standard(
              key: const ValueKey('delete_playlist_button'),
              type: IconButtonType.rounded,
              icon: Image.asset(
                MusicIcons.delete,
                color: theme.colorScheme.error,
                width: 20,
                height: 20,
              ),
              onPressed: () => _confirmDelete(context),
            ),
          ],
        ],
      ),
    );
  }

  /// Asks for confirmation and deletes the playlist: leaves the screen when
  /// it is deleted, or stays and shows an error when deleting failed.
  Future<void> _confirmDelete(BuildContext context) async {
    final bloc = context.read<PlaylistBloc>();
    final navigator = Navigator.of(context);
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showDeletePlaylistConfirmationSheet(
      context,
      playlist.name,
    );
    if (confirmed != true) return;

    final done = Completer<void>();
    bloc.add(PlaylistDeleted(playlist.id, done: done));
    try {
      await done.future;
    } catch (_) {
      if (!context.mounted) return;
      MechanixSnackbar.text(
        position: MechanixSnackbarPosition.top,
        text: l10n.deletePlaylistFailed(playlist.name),
      ).show(context);
      return;
    }
    if (navigator.mounted) navigator.pop();
  }
}

class _AddTracksHeader extends StatelessWidget {
  const _AddTracksHeader({required this.playlist});

  final Playlist playlist;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context)!;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 8),
        const MechanixDivider(),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 28),
          child: Text(
            l10n.addTracksTo(playlist.name),
            style: theme.textTheme.headlineSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}

/// Library songs that are not in the playlist yet, each with a "+" button.
class _AddTracksList extends StatelessWidget {
  const _AddTracksList({required this.playlist});

  final Playlist playlist;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return BlocBuilder<SongBloc, SongState>(
      builder: (context, state) {
        if (state is! SongLoaded) {
          return const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator()),
            ),
          );
        }

        final inPlaylist = playlist.songPaths.toSet();
        final candidates = state.songs
            .where((s) => !inPlaylist.contains(s.path))
            .toList();

        return SliverList.builder(
          itemCount: candidates.length,
          itemBuilder: (context, index) {
            // Load the next library page when the end is reached.
            if (index == candidates.length - 1 && state.hasMore) {
              context.read<SongBloc>().add(const SongLoadMore());
            }
            final song = candidates[index];
            return Padding(
              padding: const EdgeInsets.only(bottom: 20),
              child: MechanixListTile(
                theme: ListTileThemeDataConfig(
                  supportingTextStyle: theme.textTheme.titleMedium?.copyWith(
                    color: theme.colorScheme.onSecondaryFixedVariant,
                  ),
                  trailingTextStyle: theme.textTheme.titleSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                key: ValueKey('add_track_${song.path}'),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 16,
                ),
                leadingWidgets: [
                  TrackArtwork(artworkBase64: song.artworkBase64),
                ],
                label: Text(
                  song.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleLarge?.copyWith(
                    color: theme.colorScheme.onSurface,
                  ),
                ),
                supportingText: song.artist,
                trailingText: song.duration,
                trailingWidgets: [
                  MechanixIconButton.filled(
                    key: ValueKey('add_track_button_${song.path}'),
                    type: IconButtonType.rounded,
                    size: IconButtonSize.small,
                    backgroundColor: theme.colorScheme.secondary,
                    icon: Image.asset(
                      MusicIcons.add,
                      color: theme.colorScheme.onSurface,
                      width: 24,
                      height: 24,
                    ),
                    onPressed: () => context.read<PlaylistBloc>().add(
                      PlaylistSongAdded(playlist.id, song.path),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}
