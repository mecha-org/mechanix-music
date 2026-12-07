import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mechanix_music/core/utils/app_logger.dart';
import 'package:mechanix_music/core/utils/icons.dart';
import 'package:mechanix_music/features/music/bloc/playlist/playlist_bloc.dart';
import 'package:mechanix_music/features/music/data/models/playlist_model.dart';
import 'package:mechanix_music/features/music/data/models/song_model.dart';
import 'package:mechanix_music/features/music/data/repository/playlist_repository.dart';
import 'package:mechanix_music/l10n/music_localizations.dart';
import 'package:widgets/widgets.dart';

/// Opens the "Add to playlist" sheet for [song]. Playlists that have it
/// are ticked and locked; Save adds it to the ticked ones.
Future<void> showAddToPlaylistSheet(
  BuildContext context,
  SongModel song,
) async {
  // Looked up before the sheet opens: [context] may be a swiped row's ⋮
  // button, which is gone once the row closes.
  final repository = context.read<PlaylistRepository>();
  final playlistBloc = context.read<PlaylistBloc>();

  await MechanixBottomSheet.showModal<bool>(
    context: context,
    showDragHandle: true,
    backgroundColor: Theme.of(context).colorScheme.surfaceContainerLow,
    builder: (_) => AddToPlaylistSheet(song: song, repository: repository),
  );

  // The sheet may have created playlists too, so always refresh.
  if (!playlistBloc.isClosed) {
    playlistBloc.add(const PlaylistsRequested());
  }
}

class AddToPlaylistSheet extends StatefulWidget {
  const AddToPlaylistSheet({
    super.key,
    required this.song,
    required this.repository,
  });

  final SongModel song;
  final PlaylistRepository repository;

  @override
  State<AddToPlaylistSheet> createState() => _AddToPlaylistSheetState();
}

class _AddToPlaylistSheetState extends State<AddToPlaylistSheet> {
  List<PlaylistModel>? _playlists;
  final Set<String> _selected = {};
  bool _creating = false;
  bool _saving = false;

  /// A playlist is being created: blocks a second ✓ tap.
  bool _addingPlaylist = false;

  /// Names in use (trimmed, lower case), Favourites included.
  final _takenNames = <String>{};
  final _nameController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  /// Shown from the sheet: it goes to the root overlay, so it stays after
  /// the sheet closes.
  void _notify(String text) => MechanixSnackbar.text(
    position: MechanixSnackbarPosition.top,
    text: text,
  ).show(context);

  Future<void> _load() async {
    final List<PlaylistModel> stored;
    try {
      stored = await widget.repository.getPlaylists();
    } catch (e) {
      AppLogger.e('[AddToPlaylistSheet] Loading playlists failed: $e');
      if (!mounted) return;
      setState(() => _playlists = const []);
      _notify(AppLocalizations.of(context)!.playlistsLoadFailed);
      return;
    }
    _takenNames.addAll([for (final p in stored) _nameKey(p.name)]);
    // Favourites has its own menu option, so only user playlists are listed.
    final playlists = [
      for (final playlist in stored)
        if (!playlist.isFixed) playlist,
    ];
    if (!mounted) return;
    // Every box starts unticked: ticking a playlist adds the song to it.
    setState(() => _playlists = playlists);
  }

  void _toggle(PlaylistModel playlist) {
    setState(() {
      if (!_selected.remove(playlist.id)) _selected.add(playlist.id);
    });
  }

  /// Closes the new playlist field without creating one.
  void _cancelCreating() {
    setState(() {
      _creating = false;
      _nameController.clear();
    });
  }

  static String _nameKey(String name) => name.trim().toLowerCase();

  Future<void> _createPlaylist() async {
    final name = _nameController.text.trim();
    if (name.isEmpty || _addingPlaylist) return;
    if (_takenNames.contains(_nameKey(name))) {
      // The field stays open to pick another name.
      _notify(AppLocalizations.of(context)!.playlistNameTaken(name));
      return;
    }

    setState(() => _addingPlaylist = true);
    final PlaylistModel playlist;
    try {
      playlist = await widget.repository.createPlaylist(name);
    } catch (e) {
      AppLogger.e('[AddToPlaylistSheet] Creating a playlist failed: $e');
      if (!mounted) return;
      setState(() => _addingPlaylist = false);
      _notify(AppLocalizations.of(context)!.playlistCreateFailed);
      return;
    }
    if (!mounted) return;
    _takenNames.add(_nameKey(playlist.name));
    setState(() {
      _addingPlaylist = false;
      final playlists = _playlists ?? [];
      if (!playlists.any((p) => p.id == playlist.id)) {
        _playlists = [...playlists, playlist];
      }
      // A new playlist is created to add this song to it.
      _selected.add(playlist.id);
      _creating = false;
      _nameController.clear();
    });
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    // Only adds: the song stays where it already is.
    final path = widget.song.path;
    final l10n = AppLocalizations.of(context)!;
    final containing = {
      for (final playlist in _playlists ?? const <PlaylistModel>[])
        if (playlist.songPaths.contains(path)) playlist.id,
    };
    // Nothing new ticked (safety net; locked rows can't be ticked).
    if (containing.containsAll(_selected)) {
      _notify(l10n.alreadyInPlaylist);
      Navigator.of(context).pop(false);
      return;
    }
    try {
      await widget.repository.setSongPlaylists(path, {
        ..._selected,
        ...containing,
      });
    } catch (e) {
      AppLogger.e('[AddToPlaylistSheet] Saving playlists failed: $e');
      if (!mounted) return;
      setState(() => _saving = false);
      _notify(l10n.playlistSaveFailed);
      return;
    }
    if (!mounted) return;
    _notify(l10n.playlistsUpdated);
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final playlists = _playlists;
    // Nothing ticked: nothing to save.
    final canSave = playlists != null && !_saving && _selected.isNotEmpty;

    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Spacing measured from the design.
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 0, 20, 18),
            child: Text(
              l10n.addToPlaylist,
              style: theme.textTheme.headlineSmall?.copyWith(
                color: theme.colorScheme.onSurface,
              ),
            ),
          ),
          Flexible(
            // Lets the list be dragged with the mouse too (a mouse wheel
            // already scrolls it); it scrolls once it is taller than the
            // space the sheet has.
            // The Material clips row highlights to the list.
            child: Material(
              type: MaterialType.transparency,
              clipBehavior: Clip.hardEdge,
              child: ScrollConfiguration(
                behavior: ScrollConfiguration.of(context).copyWith(
                  dragDevices: {
                    PointerDeviceKind.touch,
                    PointerDeviceKind.mouse,
                  },
                ),
                child: playlists == null
                    ? const Padding(
                        padding: EdgeInsets.all(24),
                        child: Center(child: CircularProgressIndicator()),
                      )
                    : ListView(
                        shrinkWrap: true,
                        children: [
                          if (playlists.isEmpty && !_creating)
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 20,
                                vertical: 8,
                              ),
                              child: Text(
                                l10n.noPlaylists,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          for (final playlist in playlists)
                            _PlaylistRow(
                              playlist: playlist,
                              selected: _selected.contains(playlist.id),
                              alreadyAdded: playlist.songPaths.contains(
                                widget.song.path,
                              ),
                              onToggle: () => _toggle(playlist),
                            ),
                          if (_creating)
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 20,
                                vertical: 8,
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: MechanixTextField.outlined(
                                      key: const ValueKey('new_playlist_field'),
                                      controller: _nameController,
                                      autofocus: true,
                                      hintText: l10n.playlistName,
                                      textInputAction: TextInputAction.done,
                                      onSubmitted: (_) => _createPlaylist(),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  // Needs a name; off while creating.
                                  ValueListenableBuilder<TextEditingValue>(
                                    valueListenable: _nameController,
                                    builder: (context, value, _) =>
                                        MechanixIconButton.standard(
                                          key: const ValueKey(
                                            'new_playlist_confirm',
                                          ),
                                          type: IconButtonType.rounded,
                                          icon: const Icon(Icons.check),
                                          onPressed:
                                              value.text.trim().isEmpty ||
                                                  _addingPlaylist
                                              ? null
                                              : _createPlaylist,
                                        ),
                                  ),
                                  // Back to the list without creating one.
                                  MechanixIconButton.standard(
                                    key: const ValueKey('new_playlist_cancel'),
                                    type: IconButtonType.rounded,
                                    icon: const Icon(Icons.close),
                                    onPressed: _cancelCreating,
                                  ),
                                ],
                              ),
                            )
                          else
                            // Not in the design; laid out like the rows.
                            InkWell(
                              key: const ValueKey('new_playlist_tile'),
                              onTap: () => setState(() => _creating = true),
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  21,
                                  21,
                                  26,
                                  21,
                                ),
                                child: Row(
                                  children: [
                                    SizedBox.square(
                                      dimension: 54,
                                      child: Icon(
                                        Icons.add,
                                        color: theme.colorScheme.onSurface,
                                      ),
                                    ),
                                    const SizedBox(width: 14),
                                    Text(
                                      l10n.newPlaylist,
                                      style: theme.textTheme.titleLarge
                                          ?.copyWith(
                                            color: theme.colorScheme.onSurface,
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 18),
            child: Row(
              spacing: 13,
              children: [
                Expanded(
                  child: MechanixButton.outline(
                    size: ButtonSize.large,
                    key: const ValueKey('add_to_playlist_cancel'),
                    labelText: Text(
                      l10n.cancel.toUpperCase(),
                      style: theme.textTheme.headlineSmall?.copyWith(
                        color: theme.colorScheme.onSurface,
                      ),
                    ),
                    icon: Image.asset(
                      MusicIcons.closeIcon,
                      width: 32,
                      height: 32,
                      color: theme.colorScheme.onSurface,
                    ),
                    widthSizing: ButtonLayoutSizing.fill,
                    onPressed: () => Navigator.of(context).pop(false),
                  ),
                ),
                Expanded(
                  child: MechanixButton.filled(
                    size: ButtonSize.large,
                    key: const ValueKey('add_to_playlist_save'),
                    labelText: Text(
                      l10n.save.toUpperCase(),
                      // The text style's colour wins: set it per state.
                      style: theme.textTheme.headlineSmall?.copyWith(
                        color: canSave
                            ? theme.colorScheme.onSurface
                            : theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    icon: Icons.check,
                    widthSizing: ButtonLayoutSizing.fill,
                    backgroundColor: theme.colorScheme.surfaceContainerHighest,
                    foregroundColor: theme.colorScheme.onSurface,
                    disabledForegroundColor: theme.colorScheme.onSurfaceVariant,
                    onPressed: canSave ? _save : null,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A playlist in the sheet, as in the design: 54 px cover, name and
/// track count, and a checkbox on the right. 96 px tall.
class _PlaylistRow extends StatelessWidget {
  const _PlaylistRow({
    required this.playlist,
    required this.selected,
    required this.onToggle,
    this.alreadyAdded = false,
  });

  final PlaylistModel playlist;
  final bool selected;
  final VoidCallback onToggle;

  /// The playlist already has the song: shown ticked, can't be changed.
  final bool alreadyAdded;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return InkWell(
      key: ValueKey('playlist_row_${playlist.id}'),
      onTap: alreadyAdded ? null : onToggle,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(21, 21, 26, 21),
        child: Row(
          children: [
            Image.asset(
              MusicIcons.artworkIcon,
              width: 54,
              height: 54,
              fit: BoxFit.cover,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                spacing: 6,
                children: [
                  Text(
                    playlist.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleLarge?.copyWith(
                      color: colorScheme.onSurface,
                    ),
                  ),
                  Text(
                    l10n.tracksCount(
                      playlist.trackCount.toString().padLeft(2, '0'),
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: colorScheme.onSecondaryContainer,
                    ),
                  ),
                ],
              ),
            ),
            MechanixCheckbox(
              value: selected || alreadyAdded,
              onChanged: alreadyAdded ? null : (_) => onToggle(),
            ),
          ],
        ),
      ),
    );
  }
}
