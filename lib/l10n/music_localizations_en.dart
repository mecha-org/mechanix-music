// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'music_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get nowPlaying => 'Now Playing';

  @override
  String get search => 'Search';

  @override
  String get tracks => 'Tracks';

  @override
  String get browseMusicFolders => 'Browse music folders';

  @override
  String get play => 'Play';

  @override
  String get more => 'More';

  @override
  String get quickHome => 'Home';

  @override
  String get quickRecents => 'Recents';

  @override
  String get quickDownloads => 'Downloads';

  @override
  String get quickDocuments => 'Documents';

  @override
  String get hardDrive => 'Hard Drive';

  @override
  String get root => 'Root';

  @override
  String get browseMusicBreadcrumb => 'Browse music';

  @override
  String get localFile => 'Local File';

  @override
  String get unknown => 'Unknown';

  @override
  String get noTracksAvailable => 'No music tracks available';

  @override
  String get noFilesFound => 'No audio files or folders found';

  @override
  String get folderLoadFailed => 'Couldn\'t open this folder';

  @override
  String get rootDrive => 'Root (/)';

  @override
  String get retry => 'Retry';

  @override
  String get errorSyncFailed => 'Failed to sync the music library.';

  @override
  String get errorLoadFailed => 'Failed to load tracks.';

  @override
  String get errorAddSongsFailed => 'Failed to add selected songs.';

  @override
  String get errorUnknown => 'Something went wrong';

  @override
  String get errorOccurred => 'An error occurred';

  @override
  String get errorPlaybackFileDeleted => 'Song file not found';

  @override
  String get errorPlaybackUnknown => 'Something went wrong';

  @override
  String get appTitle => 'Music';

  @override
  String get startPlaying => 'Start playing...';

  @override
  String get artist => 'Artist';

  @override
  String get playingNext => 'Playing next';

  @override
  String get allTracks => 'All Tracks';

  @override
  String get playlist => 'Playlist';

  @override
  String get playNext => 'Play next';

  @override
  String get addToQueue => 'Add to queue';

  @override
  String get editQueue => 'Edit queue';

  @override
  String get doneEditing => 'Done';

  @override
  String get removeFromQueue => 'Remove from queue';

  @override
  String get alreadyInQueue => 'This song is already in queue';

  @override
  String get alreadyInPlaylist => 'This song is already in the playlist';

  @override
  String get sortBy => 'Sort by';

  @override
  String get sortTitle => 'Title';

  @override
  String get sortArtist => 'Artist';

  @override
  String get sortDateAdded => 'Date added';

  @override
  String get sortDuration => 'Duration';

  @override
  String get addToPlaylist => 'Add to playlist';

  @override
  String get addToFavourite => 'Add to favourite';

  @override
  String get removeFromFavourite => 'Remove from favourite';

  @override
  String get share => 'Share';

  @override
  String get setSleepTimer => 'Set sleep timer';

  @override
  String get cancel => 'Cancel';

  @override
  String get save => 'Save';

  @override
  String get newPlaylist => 'New playlist';

  @override
  String get playlistName => 'Playlist name';

  @override
  String get noPlaylists => 'Tap + to create a playlist';

  @override
  String get allTracksEmpty =>
      'Copy songs into ~/Music and they’ll appear here';

  @override
  String searchNoResults(String query) {
    return 'No results for “$query”';
  }

  @override
  String scanningProgress(int done, int total) {
    return 'Scanning music… $done of $total';
  }

  @override
  String get endOfTrack => 'End of track';

  @override
  String get filePathCopied => 'File path copied';

  @override
  String get playlistsUpdated => 'Playlists updated';

  @override
  String get sleepTimerOff => 'Sleep timer off';

  @override
  String tracksCount(String count) {
    return '$count tracks';
  }

  @override
  String minutesCount(int count) {
    return '$count minutes';
  }

  @override
  String playingNextSong(String title) {
    return 'Playing next: $title';
  }

  @override
  String addedToQueue(String title) {
    return 'Added to queue: $title';
  }

  @override
  String sleepTimerSet(String option) {
    return 'Sleep timer: $option';
  }

  @override
  String get playlists => 'Playlists';

  @override
  String get createPlaylist => 'Create playlist';

  @override
  String get renamePlaylist => 'Rename playlist';

  @override
  String get remove => 'Remove';

  @override
  String addTracksTo(String name) {
    return 'Add tracks to $name';
  }

  @override
  String playlistNameTaken(String name) {
    return 'A playlist named $name already exists';
  }

  @override
  String get delete => 'Delete';

  @override
  String deletePlaylistQuestion(String name) {
    return 'Delete $name?';
  }

  @override
  String deletePlaylistFailed(String name) {
    return 'Failed to delete $name';
  }

  @override
  String get searchHint => 'Search tracks, artists or playlist';

  @override
  String get noTracksFound => 'No tracks available';

  @override
  String get recent => 'Recent';

  @override
  String get audioOutputDevice => 'Audio output device';

  @override
  String get thisDeviceOutput => 'Comet';

  @override
  String get noAudioOutputs => 'No audio output devices found';

  @override
  String get audioOutputFailed => 'Could not switch the audio output';

  @override
  String get errorLibraryOpenFailed => 'Could not open the music library';

  @override
  String get favouriteFailed => 'Could not update Favourites';

  @override
  String get playlistsLoadFailed => 'Could not load playlists';

  @override
  String get playlistSaveFailed => 'Could not save the playlist';

  @override
  String get playlistCreateFailed => 'Could not create a playlist';

  @override
  String get audioServiceUnavailable => 'Could not reach the sound service';
}
