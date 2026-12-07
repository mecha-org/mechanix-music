import 'package:mechanix_music/core/utils/artwork.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mechanix_music/core/utils/icons.dart';
import 'package:mechanix_music/features/music/bloc/player/player_bloc.dart';
import 'package:mechanix_music/features/music/bloc/player/player_event.dart';
import 'package:mechanix_music/features/music/bloc/player/player_state.dart';
import 'package:mechanix_music/features/music/data/models/song_model.dart';
import 'package:mechanix_music/l10n/music_localizations.dart';
import 'package:widgets/widgets.dart';

/// "PLAYING NEXT [n]" header with a horizontal list of the whole queue:
/// played songs, the current song (highlighted), then the songs to come.
/// [n] counts the songs to come.
///
/// Editing: long-press and drag to move any song; × removes any song but
/// the playing one.
///
/// The queue is a list of paths; a tile loads its song when it is built
/// (see `PlaybackBloc.songs`), so a whole library queue stays cheap.
class PlayingNext extends StatefulWidget {
  const PlayingNext({super.key});

  static const double artworkSize = 100;

  /// Space between two tiles.
  static const double _gap = 12;

  @override
  State<PlayingNext> createState() => _PlayingNextState();
}

class _PlayingNextState extends State<PlayingNext> {
  final _scroll = ScrollController();
  int? _scrolledTo;
  bool _editing = false;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Brings the current song to the start of the list when it changes.
  void _scrollToCurrent(int index) {
    if (index < 0 || index == _scrolledTo) return;
    final first = _scrolledTo == null;
    _scrolledTo = index;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final offset = (index * (PlayingNext.artworkSize + PlayingNext._gap))
          .clamp(0.0, _scroll.position.maxScrollExtent);
      if (first) {
        _scroll.jumpTo(offset);
      } else {
        _scroll.animateTo(
          offset,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final headerStyle = theme.textTheme.labelLarge?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );

    // Selects only what the queue is made of. Records compare lists by
    // identity, so this check is O(1) on every state emission (play/pause,
    // duration, sleep timer…); the queue is only rebuilt when it changes.
    return BlocSelector<PlaybackBloc, PlaybackState, Object?>(
      selector: (s) => (
        s.order,
        s.shuffledOrder,
        s.playNext,
        s.isShuffled,
        s.song?.path,
        s.currentIndex,
        s.anchorPath,
      ),
      builder: (context, _) {
        final state = context.read<PlaybackBloc>().state;
        final queue = state.queue; // once
        final paths = queue.paths;
        final current = queue.currentIndex;
        final upcoming = paths.length - current - 1;
        final count = upcoming.toString().padLeft(2, '0');
        _scrollToCurrent(current);
        // Songs that can be removed: all but the playing one.
        final removable = paths.length - (current >= 0 ? 1 : 0);
        // Nothing to remove: editing ends.
        if (removable == 0) _editing = false;
        final editing = _editing;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(l10n.playingNext.toUpperCase(), style: headerStyle),
                  const Spacer(),
                  Text('[$count]', style: headerStyle),
                  if (removable > 0) ...[
                    const SizedBox(width: 8),
                    Semantics(
                      label: editing ? l10n.doneEditing : l10n.editQueue,
                      child: MechanixIconButton.standard(
                        key: const ValueKey('playing_next_edit'),
                        type: IconButtonType.rounded,
                        size: IconButtonSize.small,
                        icon: Image.asset(
                          editing ? MusicIcons.check : MusicIcons.edit,
                          color: theme.colorScheme.primary,
                          width: 20,
                          height: 20,
                        ),
                        onPressed: () => setState(() {
                          _editing = !editing;
                          // The list is rebuilt: keep the current song in
                          // view.
                          _scrolledTo = null;
                        }),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: PlayingNext.artworkSize + 48,
              child: paths.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Text(
                        l10n.noTracksAvailable,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    )
                  : editing
                  ? _EditableQueue(
                      controller: _scroll,
                      paths: paths,
                      current: current,
                    )
                  : ListView.separated(
                      key: const ValueKey('playing_next_list'),
                      controller: _scroll,
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      itemCount: paths.length,
                      separatorBuilder: (_, _) =>
                          const SizedBox(width: PlayingNext._gap),
                      itemBuilder: (context, index) {
                        // Index in playNext, which follows the current song.
                        final queued = index - current - 1;
                        return _UpNextTile(
                          path: paths[index],
                          isCurrent: index == current,
                          queueIndex:
                              queued >= 0 && queued < state.playNext.length
                              ? queued
                              : null,
                        );
                      },
                    ),
            ),
          ],
        );
      },
    );
  }
}

/// The queue while editing: drag (after a long press) to move, × to remove.
class _EditableQueue extends StatelessWidget {
  const _EditableQueue({
    required this.controller,
    required this.paths,
    required this.current,
  });

  final ScrollController controller;
  final List<String> paths;

  /// Index of the current song in [paths]; -1 when nothing plays.
  final int current;

  void _onReorder(BuildContext context, int from, int to) {
    context.read<PlaybackBloc>().add(PlaybackQueueMovedTo(from, to));
  }

  @override
  Widget build(BuildContext context) {
    return ReorderableListView.builder(
      key: const ValueKey('playing_next_editable_list'),
      scrollController: controller,
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      buildDefaultDragHandles: false,
      itemCount: paths.length,
      onReorderItem: (from, to) => _onReorder(context, from, to),
      proxyDecorator: (child, _, _) =>
          Material(type: MaterialType.transparency, child: child),
      itemBuilder: (context, index) {
        final path = paths[index];
        final isCurrent = index == current;
        final tile = _UpNextTile(
          path: path,
          isCurrent: isCurrent,
          editing: true,
          // The playing song can't be removed.
          onRemove: isCurrent
              ? null
              : () => context.read<PlaybackBloc>().add(
                  PlaybackQueueRemovedAt(index),
                ),
        );
        return Padding(
          key: ValueKey('playing_next_edit_${index}_$path'),
          padding: const EdgeInsets.only(right: PlayingNext._gap),
          child: ReorderableDelayedDragStartListener(index: index, child: tile),
        );
      },
    );
  }
}

/// A song of the queue, loaded by [path] when the tile is built (an empty
/// placeholder until then).
class _UpNextTile extends StatefulWidget {
  const _UpNextTile({
    required this.path,
    this.isCurrent = false,
    this.editing = false,
    this.onRemove,
    this.queueIndex,
  });

  final String path;

  /// Index in [PlaybackState.playNext] for a "play next" song.
  final int? queueIndex;

  /// The song playing now: accent border and title.
  final bool isCurrent;

  /// Editing the queue: tapping does not play.
  final bool editing;

  /// Shows a remove (×) button on the artwork when set.
  final VoidCallback? onRemove;

  @override
  State<_UpNextTile> createState() => _UpNextTileState();
}

class _UpNextTileState extends State<_UpNextTile> {
  SongModel? _song;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(_UpNextTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path != widget.path) _load();
  }

  void _load() {
    final path = widget.path;
    final songs = context.read<PlaybackBloc>().songs;
    _song = songs.peek(path);
    // A placeholder (a browsed file) shows its file name until its details
    // are read.
    if (_song != null && !songs.isPlaceholder(path)) return;
    songs.get(path).then((song) {
      if (mounted && widget.path == path) setState(() => _song = song);
    });
  }

  /// A "play next" song plays from the queue; any other song directly.
  PlaybackEvent _playEvent(SongModel? song) {
    if (widget.queueIndex case final index?) return PlaybackPlayQueued(index);
    return song != null ? PlaybackPlay(song) : PlaybackPlayPath(widget.path);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    const size = PlayingNext.artworkSize;
    final song = _song;
    final isCurrent = widget.isCurrent;
    final editing = widget.editing;

    return GestureDetector(
      key: ValueKey('playing_next_${widget.path}'),
      behavior: HitTestBehavior.opaque,
      // Tapping the current song does nothing; any other song plays.
      onTap: isCurrent || editing
          ? null
          : () => context.read<PlaybackBloc>().add(_playEvent(song)),
      child: SizedBox(
        width: size,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              foregroundDecoration: isCurrent
                  ? BoxDecoration(
                      border: Border.all(color: colorScheme.primary, width: 2),
                      borderRadius: BorderRadius.circular(2),
                    )
                  : null,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: SizedBox.square(
                  dimension: size,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      _Artwork(song: song),
                      if (widget.onRemove case final remove?)
                        Positioned(
                          top: -4,
                          right: -4,
                          child: _RemoveButton(
                            key: ValueKey('playing_next_remove_${widget.path}'),
                            onPressed: remove,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              song?.title ?? '',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: isCurrent ? colorScheme.primary : colorScheme.onSurface,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              song?.artist ?? '',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: 12,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Small × on a queued song's artwork (32 px, 48 px tap area). Screen
/// readers announce "Remove from queue".
class _RemoveButton extends StatelessWidget {
  const _RemoveButton({super.key, required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Semantics(
      label: AppLocalizations.of(context)!.removeFromQueue,
      child: MechanixIconButton.filled(
        type: IconButtonType.rounded,
        size: IconButtonSize.xSmall,
        backgroundColor: colorScheme.surfaceContainerHighest.withValues(
          alpha: 0.9,
        ),
        foregroundColor: colorScheme.onSurface,
        icon: Image.asset(
          MusicIcons.closeIcon,
          color: colorScheme.onSurface,
          width: 16,
          height: 16,
        ),
        onPressed: onPressed,
      ),
    );
  }
}

class _Artwork extends StatelessWidget {
  const _Artwork({required this.song});

  /// Null while loading: the placeholder shows.
  final SongModel? song;

  @override
  Widget build(BuildContext context) {
    final bytes = ArtworkCache.decode(song?.artworkBase64);
    final cacheSize =
        (PlayingNext.artworkSize * MediaQuery.devicePixelRatioOf(context))
            .ceil();

    final placeholder = Center(
      child: Image(
        image: ResizeImage(
          const AssetImage(MusicIcons.artworkIcon),
          width: cacheSize,
          height: cacheSize,
          policy: ResizeImagePolicy.fit,
        ),
        fit: BoxFit.cover,
        gaplessPlayback: true,
        filterQuality: FilterQuality.low,
      ),
    );

    if (bytes == null) return placeholder;

    return Image(
      image: ResizeImage(
        MemoryImage(bytes),
        width: cacheSize,
        height: cacheSize,
        policy: ResizeImagePolicy.fit,
      ),
      fit: BoxFit.cover,
      gaplessPlayback: true,
      filterQuality: FilterQuality.low,
      errorBuilder: (_, _, _) => placeholder,
    );
  }
}
