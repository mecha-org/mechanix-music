import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mechanix_music/core/services/artwork_store.dart';
import 'package:mechanix_music/core/widgets/music_shortcuts.dart';
import 'package:mechanix_music/l10n/music_localizations.dart';
import 'package:mechanix_music/features/mpris/presentation/mpris_scope.dart';
import 'package:mechanix_music/features/music/bloc/player/player_bloc.dart';
import 'package:mechanix_music/features/music/bloc/song_bloc.dart';
import 'package:mechanix_music/features/music/bloc/playlist/playlist_bloc.dart';
import 'package:mechanix_music/features/music/bloc/song_event.dart';
import 'package:mechanix_music/features/music/data/repository/song_repository.dart';
import 'package:mechanix_music/features/music/data/repository/song_repository_impl.dart';
import 'package:mechanix_music/features/music/data/repository/playlist_repository.dart';
import 'package:mechanix_music/features/music/data/repository/playlist_repository_impl.dart';
import 'package:mechanix_music/features/music/data/repository/playback_repository.dart';
import 'package:mechanix_music/features/music/data/repository/playback_repository_impl.dart';
import 'package:mechanix_music/features/music/data/services/audio_output_service.dart';
import 'package:mechanix_music/features/music/data/services/favourites_store.dart';
import 'package:mechanix_music/features/music/data/services/session_store.dart';
import 'package:mechanix_music/features/music/data/repository/recent_search_repository.dart';
import 'package:mechanix_music/features/music/data/repository/recent_search_repository_impl.dart';
import 'package:mechanix_music/features/music/presentation/screens/music_screen.dart';
import 'package:widgets/widgets.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  // The library lives in a Tantivy index; playlists and favourites are
  // .m3u8 files. Playlists read song info from the library for #EXTINF and
  // follow its changes (deleted and moved songs).
  // One favourites store: the song repository (favourite flag) and the
  // playlist repository share it.
  final favouritesStore = FavouritesStore();
  final songRepository = SongRepositoryImpl(
    favouritesStore: favouritesStore,
    artworkStore: ArtworkStore.instance,
  );
  final playlistRepository = PlaylistRepositoryImpl(
    songRepository: songRepository,
    favouritesStore: favouritesStore,
  );

  runApp(
    MultiRepositoryProvider(
      providers: [
        RepositoryProvider<SongRepository>.value(value: songRepository),
        RepositoryProvider<PlaylistRepository>.value(value: playlistRepository),
        RepositoryProvider<PlaybackRepository>(
          create: (_) => PlaybackRepositoryImpl(),
        ),
        RepositoryProvider<RecentSearchRepository>(
          create: (_) => RecentSearchRepositoryImpl(),
        ),
        RepositoryProvider<AudioOutputService>(
          create: (_) => AudioOutputService(),
        ),
      ],
      child: MultiBlocProvider(
        providers: [
          BlocProvider(
            lazy: false,
            create: (context) =>
                SongBloc(songRepository: context.read<SongRepository>())
                  ..add(const SongInitialized()),
          ),
          BlocProvider(
            create: (context) =>
                PlaylistBloc(repository: context.read<PlaylistRepository>())
                  ..add(const PlaylistsRequested()),
          ),
          BlocProvider(
            // Restores the last session and keeps it saved.
            create: (context) => PlaybackBloc(
              context.read<PlaybackRepository>(),
              context.read<SongBloc>(),
              sessionStore: SessionStore(),
            ),
          ),
        ],
        // Publishes the player on D-Bus (MPRIS) so the shell and tools
        // like playerctl can show and control playback.
        child: MprisScope(enabled: Platform.isLinux, child: const MusicApp()),
      ),
    ),
  );
}

class MusicApp extends StatelessWidget {
  const MusicApp({super.key});

  static final _navigatorKey = GlobalKey<NavigatorState>();

  /// Applies a zoom page transition to all platforms, using the theme's
  /// surface container color as the transition background.
  static ThemeData _withPageTransitions(ThemeData base) {
    final transition = ZoomPageTransitionsBuilder(
      backgroundColor: base.colorScheme.surfaceContainerLowest,
    );
    return base.copyWith(
      pageTransitionsTheme: PageTransitionsTheme(
        builders: {
          for (final platform in TargetPlatform.values) platform: transition,
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Space, ←/→, Ctrl+←/→ and Esc on every screen.
    return MusicShortcuts(
      navigatorKey: _navigatorKey,
      child: MechanixTheme(
        builder: (context, theme, child) {
          final darkTheme = _withPageTransitions(theme.dark);

          return MaterialApp(
            navigatorKey: _navigatorKey,
            shortcuts: MusicShortcuts.appShortcuts,
            debugShowCheckedModeBanner: false,
            theme: darkTheme,
            darkTheme: darkTheme,
            themeMode: theme.mode,
            locale: const Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const MusicScreen(),
          );
        },
      ),
    );
  }
}
