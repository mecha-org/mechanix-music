import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mechanix_music/core/utils/enums.dart';
import 'package:mechanix_music/core/utils/icons.dart';
import 'package:mechanix_music/features/browse_music/presentation/screens/browse_music_screen.dart';
import 'package:mechanix_music/features/music/presentation/widgets/playlists/playlists_view.dart';
import 'package:mechanix_music/features/music/bloc/player/player_bloc.dart';
import 'package:mechanix_music/features/music/bloc/playlist/playlist_bloc.dart';
import 'package:mechanix_music/features/music/bloc/player/player_state.dart';
import 'package:mechanix_music/features/music/presentation/screens/search_screen.dart';
import 'package:mechanix_music/features/music/presentation/widgets/landing/landing_view.dart';
import 'package:mechanix_music/features/music/presentation/widgets/music/audio_output_sheet.dart';
import 'package:mechanix_music/features/music/presentation/widgets/music/music_bottom_bar.dart';
import 'package:mechanix_music/features/music/presentation/widgets/all_tracks/all_tracks_view.dart';
import 'package:mechanix_music/features/music/presentation/widgets/all_tracks/sort_tracks_sheet.dart';
import 'package:mechanix_music/l10n/music_localizations.dart';
import 'package:widgets/widgets.dart';

class MusicScreen extends StatefulWidget {
  const MusicScreen({super.key});

  @override
  State<MusicScreen> createState() => _MusicScreenState();
}

class _MusicScreenState extends State<MusicScreen> {
  MusicTab _currentTab = MusicTab.player;

  /// Saves the playback session when the app is hidden or asked to close,
  /// where the platform reports it.
  late final AppLifecycleListener _lifecycle;

  /// On SIGTERM or SIGINT: save the session, then exit.
  final _exitSignals = <StreamSubscription<ProcessSignal>>[];
  bool _exiting = false;

  @override
  void initState() {
    super.initState();
    final playback = context.read<PlaybackBloc>();
    _lifecycle = AppLifecycleListener(
      onHide: playback.saveSession,
      onExitRequested: () async {
        await playback.saveSession();
        return AppExitResponse.exit;
      },
    );
    if (Platform.isLinux) {
      for (final signal in [ProcessSignal.sigterm, ProcessSignal.sigint]) {
        _exitSignals.add(signal.watch().listen((_) => _saveAndExit(playback)));
      }
    }
  }

  Future<void> _saveAndExit(PlaybackBloc playback) async {
    if (_exiting) return;
    _exiting = true;
    try {
      await playback.saveSession();
    } finally {
      exit(0);
    }
  }

  @override
  void dispose() {
    for (final subscription in _exitSignals) {
      subscription.cancel();
    }
    _lifecycle.dispose();
    super.dispose();
  }

  static const List<Widget> _tabs = [
    NowPlayingLanding(),
    AllTracksView(),
    PlaylistsView(),
    BrowseMusicScreen(),
  ];

  String _title(AppLocalizations l10n) => switch (_currentTab) {
    MusicTab.player => l10n.appTitle,
    MusicTab.allTracks => l10n.allTracks,
    MusicTab.playlist => l10n.playlists,
    MusicTab.browse => l10n.browseMusicFolders,
  };

  PreferredSizeWidget _buildAppBar(
    BuildContext context,
    AppLocalizations l10n,
  ) {
    final theme = Theme.of(context);

    final searchButton = MechanixIconButton.standard(
      key: const ValueKey('music_search_button'),
      type: IconButtonType.rounded,
      size: IconButtonSize.small,
      icon: ImageIcon(
        const AssetImage(MusicIcons.searchIcon),
        color: theme.colorScheme.onSurface,
      ),
      onPressed: () => Navigator.of(
        context,
      ).push(MaterialPageRoute(builder: (_) => const SearchScreen())),
    );

    // All tracks uses the small app bar, with a sort button.
    if (_currentTab == MusicTab.allTracks) {
      return MechanixAppBar.small(
        primary: false,
        automaticallyImplyLeading: false,
        backgroundColor: Colors.transparent,
        title: Text(l10n.allTracks, key: const ValueKey('music_app_bar_title')),
        titleTextStyle: theme.textTheme.headlineSmall!.copyWith(
          color: theme.colorScheme.onSecondaryContainer,
        ),
        actions: [
          MechanixIconButton.standard(
            key: const ValueKey('music_sort_button'),
            type: IconButtonType.rounded,
            size: IconButtonSize.small,
            icon: ImageIcon(
              const AssetImage(MusicIcons.sort),
              color: theme.colorScheme.onSurface,
            ),
            onPressed: () => showSortTracksSheet(context),
          ),
          searchButton,
        ],
      );
    }

    // Browse: small app bar with the folder browser's title.
    if (_currentTab == MusicTab.browse) {
      return MechanixAppBar.small(
        primary: false,
        automaticallyImplyLeading: false,
        backgroundColor: Colors.transparent,
        title: Text(
          l10n.browseMusicFolders,
          key: const ValueKey('music_app_bar_title'),
        ),
        titleTextStyle: theme.textTheme.headlineSmall!.copyWith(
          color: theme.colorScheme.onSecondaryContainer,
        ),
      );
    }

    // Playlists: large title with only search.
    if (_currentTab == MusicTab.playlist) {
      return MechanixAppBar.largeIcon(
        primary: false,
        automaticallyImplyLeading: false,
        backgroundColor: Colors.transparent,
        title: Text(
          _title(l10n).toUpperCase(),
          key: const ValueKey('music_app_bar_title'),
        ),
        actions: [searchButton],
      );
    }

    return MechanixAppBar.largeIcon(
      primary: false,
      automaticallyImplyLeading: false,
      backgroundColor: Colors.transparent,
      title: Text(
        _title(l10n).toUpperCase(),
        key: const ValueKey('music_app_bar_title'),
      ),
      actions: [
        MechanixIconButton.standard(
          key: const ValueKey('music_cast_button'),
          type: IconButtonType.rounded,
          size: IconButtonSize.small,
          icon: ImageIcon(
            const AssetImage(MusicIcons.audiocastIcon),
            color: theme.colorScheme.onSurface,
          ),
          onPressed: () => showAudioOutputSheet(context),
        ),
        searchButton,
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);

    void notify(String text) => MechanixSnackbar.text(
      position: MechanixSnackbarPosition.top,
      text: text,
    ).show(context);

    return MultiBlocListener(
      listeners: [
        BlocListener<PlaybackBloc, PlaybackState>(
          listenWhen: (previous, current) =>
              previous.status != current.status &&
              current.status == PlaybackStatus.failure,
          listener: (context, state) {
            if (state.errorType != null) {
              notify(switch (state.errorType!) {
                PlaybackErrorType.fileDeleted => l10n.errorPlaybackFileDeleted,
                PlaybackErrorType.unknown => l10n.errorPlaybackUnknown,
              });
            }
          },
        ),
        BlocListener<PlaylistBloc, PlaylistState>(
          listenWhen: (previous, current) =>
              current.error != null && previous.error != current.error,
          listener: (context, state) => notify(switch (state.error!) {
            PlaylistErrorType.loadFailed => l10n.playlistsLoadFailed,
            PlaylistErrorType.saveFailed => l10n.playlistSaveFailed,
            PlaylistErrorType.createFailed => l10n.playlistCreateFailed,
          }),
        ),
      ],
      child: Scaffold(
        backgroundColor: theme.colorScheme.surfaceContainerLowest,
        appBar: _buildAppBar(context, l10n),
        body: IndexedStack(index: _currentTab.index, children: _tabs),
        bottomNavigationBar: MusicBottomBar(
          currentTab: _currentTab,
          onTabSelected: (tab) => setState(() => _currentTab = tab),
        ),
      ),
    );
  }
}
