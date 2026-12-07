import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mechanix_music/features/music/data/models/playlist_model.dart';
import 'package:mechanix_music/features/music/data/models/song_model.dart';
import 'package:mechanix_music/features/music/data/repository/playlist_repository.dart';
import 'package:mechanix_music/features/music/presentation/widgets/all_tracks/add_to_playlist_sheet.dart';
import 'package:mechanix_music/l10n/music_localizations.dart';
import 'package:mocktail/mocktail.dart';
import 'package:widgets/widgets.dart';

class MockPlaylistRepository extends Mock implements PlaylistRepository {}

final song = SongModel(id: 's', path: '/song.mp3', title: 'Song', artist: 'A');

void main() {
  late MockPlaylistRepository repository;

  setUpAll(() => registerFallbackValue(<String>{}));

  setUp(() {
    repository = MockPlaylistRepository();
    when(() => repository.getPlaylists()).thenAnswer(
      (_) async => [
        PlaylistModel(id: 'p1', name: 'Playlist 1'),
        PlaylistModel(id: 'p2', name: 'Playlist 2'),
      ],
    );
    when(
      () => repository.setSongPlaylists(any(), any()),
    ).thenAnswer((_) async {});
  });

  Future<void> pumpSheet(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: MechanixTheme.dark,
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        // On a route of its own: Save closes it.
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => Scaffold(
                  body: AddToPlaylistSheet(song: song, repository: repository),
                ),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  final save = find.byKey(const ValueKey('add_to_playlist_save'));

  testWidgets('Save does nothing until a playlist is ticked', (tester) async {
    await pumpSheet(tester);

    await tester.tap(save);
    await tester.pumpAndSettle();

    verifyNever(() => repository.setSongPlaylists(any(), any()));
    expect(find.text('Playlists updated'), findsNothing);
  });

  testWidgets('Save adds the song to the ticked playlist', (tester) async {
    await pumpSheet(tester);

    await tester.tap(find.byKey(const ValueKey('playlist_row_p2')));
    await tester.pump();
    await tester.tap(save);
    await tester.pump();

    verify(() => repository.setSongPlaylists('/song.mp3', {'p2'})).called(1);
    // Let the "Playlists updated" snackbar time out.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  testWidgets('a playlist that has the song is ticked and locked', (
    tester,
  ) async {
    when(() => repository.getPlaylists()).thenAnswer(
      (_) async => [
        PlaylistModel(id: 'p1', name: 'Playlist 1', songPaths: ['/song.mp3']),
        PlaylistModel(id: 'p2', name: 'Playlist 2'),
      ],
    );
    await pumpSheet(tester);

    final box = tester.widget<MechanixCheckbox>(
      find.descendant(
        of: find.byKey(const ValueKey('playlist_row_p1')),
        matching: find.byType(MechanixCheckbox),
      ),
    );
    expect(box.value, isTrue);
    expect(box.onChanged, isNull);

    // Tapping it changes nothing: still nothing to save.
    await tester.tap(find.byKey(const ValueKey('playlist_row_p1')));
    await tester.pump();
    await tester.tap(save);
    await tester.pumpAndSettle();
    verifyNever(() => repository.setSongPlaylists(any(), any()));

    // Another playlist: the song is added there, and kept in Playlist 1.
    await tester.tap(find.byKey(const ValueKey('playlist_row_p2')));
    await tester.pump();
    await tester.tap(save);
    await tester.pump();
    verify(
      () => repository.setSongPlaylists('/song.mp3', {'p1', 'p2'}),
    ).called(1);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  group('new playlist', () {
    final field = find.descendant(
      of: find.byKey(const ValueKey('new_playlist_field')),
      matching: find.byType(EditableText),
    );
    final confirm = find.byKey(const ValueKey('new_playlist_confirm'));

    Future<void> startCreating(WidgetTester tester) async {
      await pumpSheet(tester);
      await tester.tap(find.byKey(const ValueKey('new_playlist_tile')));
      await tester.pumpAndSettle();
    }

    testWidgets('✓ does nothing until a name is typed', (tester) async {
      await startCreating(tester);

      await tester.tap(confirm);
      await tester.enterText(field, '   ');
      await tester.tap(confirm);
      await tester.pump();

      verifyNever(() => repository.createPlaylist(any()));
    });

    testWidgets('a quick second tap on ✓ creates it once', (tester) async {
      final created = Completer<PlaylistModel>();
      when(
        () => repository.createPlaylist(any()),
      ).thenAnswer((_) => created.future);
      await startCreating(tester);
      await tester.enterText(field, 'Mix');
      await tester.pump();

      await tester.tap(confirm);
      await tester.pump();
      await tester.tap(confirm);
      await tester.pump();
      created.complete(PlaylistModel(id: 'p3', name: 'Mix'));
      await tester.pumpAndSettle();

      verify(() => repository.createPlaylist('Mix')).called(1);
      expect(find.text('Mix'), findsOneWidget);
    });

    testWidgets('✕ closes the field without creating a playlist', (
      tester,
    ) async {
      await startCreating(tester);
      await tester.enterText(field, 'Mix');

      await tester.tap(find.byKey(const ValueKey('new_playlist_cancel')));
      await tester.pumpAndSettle();

      verifyNever(() => repository.createPlaylist(any()));
      expect(find.byKey(const ValueKey('new_playlist_field')), findsNothing);
      expect(find.byKey(const ValueKey('new_playlist_tile')), findsOneWidget);
    });

    testWidgets('a name already in use is refused with a message', (
      tester,
    ) async {
      await startCreating(tester);
      // Taken names ignore case and spaces, as when renaming.
      await tester.enterText(field, ' playlist 1 ');
      await tester.pump();

      await tester.tap(confirm);
      await tester.pump();

      verifyNever(() => repository.createPlaylist(any()));
      expect(
        find.text('A playlist named playlist 1 already exists'),
        findsOneWidget,
      );
      // Still open, to pick another name.
      expect(field, findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    });
  });
}
