import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:mechanix_music/core/utils/app_logger.dart';
import 'package:path/path.dart' as p;

/// Cover files in `$XDG_CACHE_HOME/mechanix-music/art/<sha1>.<ext>`
/// (`~/.cache` by default), one per cover. Songs keep only the file name
/// (the key).
class ArtworkStore {
  ArtworkStore({Directory? directory})
    : directory = directory ?? defaultDirectory();

  /// The store of the app.
  static final instance = ArtworkStore();

  final Directory directory;

  static final _random = Random();

  static Directory defaultDirectory() {
    final env = Platform.environment;
    final cacheHome = env['XDG_CACHE_HOME'];
    final base = cacheHome != null && cacheHome.isNotEmpty
        ? cacheHome
        : p.join(env['HOME'] ?? Directory.systemTemp.path, '.cache');
    return Directory(p.join(base, 'mechanix-music', 'art'));
  }

  /// Saves [bytes] (an encoded image) once and returns its key; null when
  /// empty or not writable.
  Future<String?> save(List<int> bytes) async {
    if (bytes.isEmpty) return null;
    final key = '${sha1.convert(bytes)}${extensionOf(bytes)}';
    final file = fileFor(key);
    try {
      if (await file.exists()) {
        await _markUsed(file);
        return key;
      }
      await directory.create(recursive: true);
      // A temp file of its own, then renamed: no half-written cover, and
      // concurrent saves of one cover don't clash.
      final temp = File(
        '${file.path}.$pid-${_random.nextInt(1 << 32).toRadixString(16)}.tmp',
      );
      try {
        await temp.writeAsBytes(bytes, flush: true);
        await temp.rename(file.path);
      } finally {
        if (await temp.exists()) await temp.delete();
      }
      return key;
    } on FileSystemException catch (e) {
      // Another writer may have saved the same cover meanwhile.
      if (await file.exists()) return key;
      AppLogger.e('[ArtworkStore] Could not write cover $key: $e');
      return null;
    }
  }

  /// Deletes files not in [inUse] (the library's keys) and not saved for
  /// [grace], which keeps covers of browsed songs in use. Returns the count.
  Future<int> removeUnused(
    Set<String> inUse, {
    Duration grace = const Duration(days: 1),
  }) async {
    if (!await directory.exists()) return 0;
    final cutoff = DateTime.now().subtract(grace);
    var removed = 0;
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is! File || inUse.contains(p.basename(entity.path))) {
        continue;
      }
      try {
        if ((await entity.lastModified()).isAfter(cutoff)) continue;
        await entity.delete();
        removed++;
      } on FileSystemException {
        // Tried again next time.
      }
    }
    return removed;
  }

  /// Marks [file] used now, for [removeUnused].
  static Future<void> _markUsed(File file) async {
    try {
      await file.setLastModified(DateTime.now());
    } on FileSystemException {
      // Best effort.
    }
  }

  /// The cover file of [key] (may be gone: it's a cache).
  File fileFor(String key) => File(p.join(directory.path, p.basename(key)));

  /// File extension from the image's magic bytes.
  static String extensionOf(List<int> bytes) {
    bool startsWith(List<int> magic) {
      if (bytes.length < magic.length) return false;
      for (var i = 0; i < magic.length; i++) {
        if (bytes[i] != magic[i]) return false;
      }
      return true;
    }

    if (startsWith(const [0x89, 0x50, 0x4E, 0x47])) return '.png';
    if (startsWith(const [0xFF, 0xD8, 0xFF])) return '.jpg';
    return '.img';
  }
}
