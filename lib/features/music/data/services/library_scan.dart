import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:mechanix_music/core/services/file_scanner_service.dart';
import 'package:mechanix_music/core/utils/app_logger.dart';
import 'package:mechanix_music/core/utils/constants.dart';
import 'package:mechanix_music/features/music/data/models/song_model.dart';
import 'package:path/path.dart' as p;

/// A message of a library scan (see [scanLibrary]).
sealed class ScanMessage {
  const ScanMessage();
}

/// What the walk of the music folder found, sent first.
final class ScanFound extends ScanMessage {
  const ScanFound({
    required this.folders,
    required this.files,
    required this.changed,
  });

  /// Every folder, to watch.
  final List<String> folders;

  /// Every audio file.
  final Set<String> files;

  /// New or changed files; their songs follow in [ScanBatch]es.
  final List<String> changed;
}

/// Songs of some [ScanFound.changed] files, with mtime and size set.
final class ScanBatch extends ScanMessage {
  const ScanBatch({required this.read, required this.songs});

  /// Files read, unreadable ones included.
  final int read;
  final List<SongModel> songs;
}

/// Whether [path] is an audio file the library picks up.
bool isAudioFile(String path) {
  final lower = path.toLowerCase();
  return Constants.audioExt.any((ext) => lower.endsWith(ext));
}

bool _isHidden(String name) => name.startsWith('.');

/// Folders and audio files under [root], without hidden, symlinked or
/// unreadable folders. Each folder comes before its contents.
Stream<FileSystemEntity> walkMusicFolder(String root) async* {
  final pending = [Directory(root)];
  while (pending.isNotEmpty) {
    final dir = pending.removeLast();
    yield dir;

    final List<FileSystemEntity> entities;
    try {
      entities = await dir.list(followLinks: false).toList();
    } on FileSystemException catch (e) {
      AppLogger.e('[LibraryScan] Skipping unreadable folder: $e');
      continue;
    }
    for (final entity in entities) {
      if (_isHidden(p.basename(entity.path))) continue;
      if (entity is Directory) {
        pending.add(entity);
      } else if (isAudioFile(entity.path)) {
        if (entity is File) {
          yield entity;
        } else if (await FileSystemEntity.isFile(entity.path)) {
          yield File(entity.path); // a symlink to an audio file
        }
      }
    }
  }
}

/// Compares [musicDir] with [stored] (path → mtime, size), statting each
/// file once: a [ScanFound], then the changed files' songs in
/// [ScanBatch]es.
Stream<ScanMessage> scanLibrary(
  String musicDir,
  Map<String, (int, int)> stored, {
  required FileScannerService scanner,
  int batchSize = Constants.scanBatchSize,
}) async* {
  final folders = <String>[];
  final files = <String>{};
  final changed = <String, FileStat>{};
  if (await Directory(musicDir).exists()) {
    await for (final entity in walkMusicFolder(musicDir)) {
      if (entity is Directory) {
        folders.add(entity.path);
        continue;
      }
      final path = entity.path;
      files.add(path);
      final FileStat stat;
      try {
        stat = await entity.stat();
      } on FileSystemException {
        continue; // gone meanwhile: the watcher sees it
      }
      final mtime = stat.modified.millisecondsSinceEpoch;
      if (stored[path] != (mtime, stat.size)) changed[path] = stat;
    }
  }
  yield ScanFound(
    folders: folders,
    files: files,
    changed: changed.keys.toList(),
  );

  final paths = changed.keys.toList();
  for (var start = 0; start < paths.length; start += batchSize) {
    final batch = paths.sublist(start, min(start + batchSize, paths.length));
    final songs = <SongModel>[];
    for (final path in batch) {
      final song = await scanner.buildSongModel(path);
      if (song == null) continue;
      final stat = changed[path]!;
      songs.add(
        song
          ..mtime = stat.modified.millisecondsSinceEpoch
          ..size = stat.size,
      );
    }
    yield ScanBatch(read: batch.length, songs: songs);
  }
}

/// [scanLibrary] on one isolate for the whole scan. Cancelling stops it.
Stream<ScanMessage> scanLibraryInIsolate(
  String musicDir,
  Map<String, (int, int)> stored, {
  int batchSize = Constants.scanBatchSize,
}) async* {
  // One port for messages, errors and exit (null), so they stay in order.
  final port = ReceivePort();
  Isolate? isolate;
  try {
    isolate = await Isolate.spawn(
      _scanInIsolate,
      (port.sendPort, musicDir, stored, batchSize),
      onError: port.sendPort,
      onExit: port.sendPort,
      errorsAreFatal: true,
      debugName: 'library scan',
    );
    await for (final message in port) {
      switch (message) {
        case ScanMessage():
          yield message;
        case [final error, final stack]:
          throw RemoteError('$error', '$stack');
        default: // the isolate exited
          return;
      }
    }
  } finally {
    isolate?.kill(priority: Isolate.immediate);
    port.close();
  }
}

/// The scan isolate: runs [scanLibrary] and sends each message.
Future<void> _scanInIsolate(
  (SendPort, String, Map<String, (int, int)>, int) args,
) async {
  final (port, musicDir, stored, batchSize) = args;
  await for (final message in scanLibrary(
    musicDir,
    stored,
    scanner: FileScannerService(),
    batchSize: batchSize,
  )) {
    port.send(message);
  }
}
