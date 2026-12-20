import 'dart:io';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:mechanix_music/core/services/artwork_store.dart';
import 'package:mechanix_music/core/utils/app_logger.dart';
import 'package:mechanix_music/core/utils/constants.dart';
import 'package:mechanix_music/features/music/data/models/song_model.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

/// Reads the tags of [file]; embedded pictures only if [getImage].
typedef TagReader = AudioMetadata Function(File file, bool getImage);

AudioMetadata _readTagsFromFile(File file, bool getImage) =>
    readMetadata(file, getImage: getImage);

class FileScannerService {
  FileScannerService({ArtworkStore? artwork, TagReader? readTags})
    : _artwork = artwork ?? ArtworkStore.instance,
      _readTags = readTags ?? _readTagsFromFile;

  /// Where embedded covers are saved; songs keep only the key.
  final ArtworkStore _artwork;

  final TagReader _readTags;

  /// Cover keys by `artist|album`, so an album's pictures are read and
  /// hashed once, for its first track.
  final Map<String, String> _albumCovers = {};

  /// Scans [dirPath] and its subfolders for audio files. Hidden files and
  /// folders (name starting with `.`) are skipped.
  Future<Map<String, SongModel>> scanDirectory(String dirPath) async {
    final result = <String, SongModel>{};

    try {
      final dir = Directory(dirPath);
      final exists = await dir.exists();
      if (!exists) return result;

      await for (final entity in dir.list(
        recursive: true,
        followLinks: false,
      )) {
        try {
          if (entity is! File) continue;
          final relative = p.relative(entity.path, from: dirPath);
          if (p.split(relative).any((part) => part.startsWith('.'))) continue;

          final ext = p.extension(entity.path).toLowerCase();
          if (!Constants.audioExt.contains(ext)) continue;

          final song = await buildSongModel(entity.path);
          if (song == null) continue;

          result[song.id] = song;
        } catch (fileError) {
          AppLogger.e(
            '[FileScannerService] Skipping file: '
            '${entity.path} — $fileError',
          );
          continue;
        }
      }
    } on FileSystemException catch (e) {
      AppLogger.e(
        '[FileScannerService] FileSystem error scanning "$dirPath": $e',
      );
      return result;
    } catch (e) {
      AppLogger.e(
        '[FileScannerService] Unexpected error scanning "$dirPath": $e',
      );
      return result;
    }

    return result;
  }

  Future<SongModel?> buildSongModel(String filePath) async {
    try {
      const uuid = Uuid();
      final id = uuid.v4();
      final fileName = p.basenameWithoutExtension(filePath);

      // Read metadata
      AudioMetadata? meta;

      try {
        final file = File(filePath);
        if (!await file.exists()) return null;
        // Tags only: the picture is read below if the album needs one.
        meta = _readTags(file, false);
      } catch (metaError) {
        AppLogger.i(
          '[FileScannerService] No metadata for "$filePath": $metaError',
        );
      }

      // Fields
      final title = meta?.title?.trim().isNotEmpty == true
          ? meta!.title!.trim()
          : fileName;

      final artist = meta?.artist?.trim().isNotEmpty == true
          ? meta!.artist!.trim()
          : 'Unknown Artist';

      final album = meta?.album?.trim().isNotEmpty == true
          ? meta!.album!.trim()
          : null;

      final duration = meta?.duration != null
          ? _formatDuration(meta!.duration!.inSeconds)
          : null;

      // The embedded cover, saved to the cover cache. No tags, no cover.
      final artworkKey = meta == null
          ? null
          : await _coverFor(File(filePath), artist, album);

      return SongModel(
        id: id,
        path: filePath,
        title: title,
        artist: artist,
        album: album,
        duration: duration,
        artworkKey: artworkKey,
      );
    } on FileSystemException catch (e) {
      AppLogger.i('[FileScannerService] Cannot read file "$filePath": $e');
      return null;
    } catch (e) {
      AppLogger.e(
        '[FileScannerService] Failed to build model for "$filePath": $e',
      );
      return null;
    }
  }

  /// Key of the cover of [file], whose album is [album] by [artist]. An
  /// album's saved cover is reused without reading the file's pictures;
  /// songs without an album read their own.
  Future<String?> _coverFor(File file, String artist, String? album) async {
    final albumId = album == null ? null : '$artist|$album';
    if (albumId != null) {
      final known = _albumCovers[albumId];
      if (known != null && await _artwork.fileFor(known).exists()) {
        return known;
      }
    }

    final List<Picture> pictures;
    try {
      pictures = _readTags(file, true).pictures;
    } catch (e) {
      AppLogger.i('[FileScannerService] No cover for "${file.path}": $e');
      return null;
    }
    if (pictures.isEmpty) return null;

    final key = await _artwork.save(pictures.first.bytes);
    if (key != null && albumId != null) _albumCovers[albumId] = key;
    return key;
  }

  // Utils
  String _formatDuration(int seconds) {
    final m = seconds ~/ 60;
    final s = seconds % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }
}
