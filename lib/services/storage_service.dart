import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/app_logger.dart';
import '../data/media_store.dart';
import '../data/models.dart';
import '../data/settings.dart';

/// A snapshot of how much space redv uses on this device.
class StorageBreakdown {
  const StorageBreakdown({
    required this.libraryBytes,
    required this.libraryItems,
    required this.trashBytes,
    required this.trashItems,
    required this.vaultBytes,
    required this.vaultItems,
    required this.thumbnailBytes,
    required this.backupBytes,
    required this.logBytes,
    required this.cacheBytes,
  });

  final int libraryBytes;
  final int libraryItems;
  final int trashBytes;
  final int trashItems;
  final int vaultBytes;
  final int vaultItems;
  final int thumbnailBytes;
  final int backupBytes;
  final int logBytes;
  final int cacheBytes;

  int get mediaBytes => libraryBytes + trashBytes + vaultBytes;
  int get cleanableBytes =>
      thumbnailBytes + backupBytes + logBytes + cacheBytes;
  int get totalBytes => mediaBytes + cleanableBytes;
}

/// Measures storage used by redv and clears disposable files safely.
///
/// Library, trash and vault media are never removed here. Cleanup only touches
/// generated thumbnails, local backups, the diagnostic log and temporary files.
class StorageService {
  StorageService({
    required this.settings,
    required this.library,
    Directory? supportDir,
    Directory? tempRoot,
  }) : _supportDir = supportDir,
       _tempRoot = tempRoot;

  final Settings settings;
  final MediaStore library;
  final Directory? _supportDir;
  final Directory? _tempRoot;

  static const staleTempAge = Duration(hours: 24);

  Future<Directory> _support() async =>
      _supportDir ?? await getApplicationSupportDirectory();

  Future<Directory> _temp() async => _tempRoot ?? Directory.systemTemp;

  Directory _thumbsDir() => Directory(p.join(settings.downloadDir, '.thumbs'));

  Future<StorageBreakdown> measure() async {
    final support = await _support();
    final libraryItems = library.library;
    final trashItems = library.trashed;
    final vaultItems = library.vaulted;
    final logFile = File(p.join(support.path, AppLogger.fileName));
    return StorageBreakdown(
      libraryBytes: await _itemsBytes(libraryItems),
      libraryItems: libraryItems.length,
      trashBytes: await _itemsBytes(trashItems),
      trashItems: trashItems.length,
      vaultBytes: await _itemsBytes(vaultItems),
      vaultItems: vaultItems.length,
      thumbnailBytes: await _directoryBytes(_thumbsDir()),
      backupBytes: await _directoryBytes(
        Directory(p.join(support.path, 'backups')),
      ),
      logBytes: await _fileBytes(logFile),
      cacheBytes: await _cacheBytes(await _temp()),
    );
  }

  /// Deletes generated video/GIF thumbnails. They are rebuilt when needed.
  Future<int> clearThumbnails() async {
    return _deleteDirectoryContents(_thumbsDir());
  }

  /// Deletes local backup zips from app-private storage.
  Future<int> clearBackups() async {
    final support = await _support();
    return _deleteDirectoryContents(Directory(p.join(support.path, 'backups')));
  }

  /// Deletes the diagnostic log after pending writes finish.
  Future<int> clearLog() async {
    await AppLogger.flush();
    final support = await _support();
    final file = File(p.join(support.path, AppLogger.fileName));
    final bytes = await _fileBytes(file);
    if (bytes <= 0) return 0;
    try {
      if (await file.exists()) await file.delete();
      return bytes;
    } catch (_) {
      return 0;
    }
  }

  /// Clears disposable temporary files.
  ///
  /// Vault playback copies, yt-dlp cookie jars and temporary files older than
  /// [staleTempAge] are removed. Recent download/import temp files are kept so
  /// cleanup cannot break an active download.
  Future<int> clearCache() async {
    final root = await _temp();
    var freed = 0;
    for (final entry in await _cacheEntries(root)) {
      final name = p.basename(entry.path);
      if (name == 'redv_vault_cache' || name == 'redv_ytdlp') {
        freed += await _deleteEntity(entry);
        continue;
      }
      DateTime modified;
      try {
        modified = (await entry.stat()).modified;
      } catch (_) {
        continue;
      }
      if (DateTime.now().difference(modified) >= staleTempAge) {
        freed += await _deleteEntity(entry);
      }
    }
    return freed;
  }

  Future<int> _itemsBytes(List<MediaItem> items) async {
    var total = 0;
    for (final item in items) {
      final file = File(item.path);
      if (await file.exists()) {
        total += await _fileBytes(file);
      } else {
        total += item.sizeBytes;
      }
    }
    return total;
  }

  Future<int> _fileBytes(File file) async {
    try {
      if (await file.exists()) return await file.length();
    } catch (_) {}
    return 0;
  }

  Future<int> _directoryBytes(Directory dir) async {
    try {
      if (!await dir.exists()) return 0;
      var total = 0;
      await for (final entity in dir.list(
        recursive: true,
        followLinks: false,
      )) {
        if (entity is File) total += await _fileBytes(entity);
      }
      return total;
    } catch (_) {
      return 0;
    }
  }

  Future<List<FileSystemEntity>> _cacheEntries(Directory dir) async {
    final entries = <FileSystemEntity>[];
    try {
      if (!await dir.exists()) return entries;
      await for (final entity in dir.list(followLinks: false)) {
        if (p.basename(entity.path).startsWith('redv_')) entries.add(entity);
      }
    } catch (_) {}
    return entries;
  }

  Future<int> _cacheBytes(Directory dir) async {
    var total = 0;
    for (final entry in await _cacheEntries(dir)) {
      if (entry is File) {
        total += await _fileBytes(entry);
      } else if (entry is Directory) {
        total += await _directoryBytes(entry);
      }
    }
    return total;
  }

  Future<int> _entityBytes(FileSystemEntity entity) async {
    if (entity is File) return _fileBytes(entity);
    if (entity is Directory) return _directoryBytes(entity);
    return 0;
  }

  Future<int> _deleteEntity(FileSystemEntity entity) async {
    final bytes = await _entityBytes(entity);
    try {
      await entity.delete(recursive: true);
      return bytes;
    } catch (_) {
      return 0;
    }
  }

  Future<int> _deleteDirectoryContents(Directory dir) async {
    try {
      if (!await dir.exists()) return 0;
      var freed = 0;
      final entries = await dir.list(followLinks: false).toList();
      for (final entry in entries) {
        freed += await _deleteEntity(entry);
      }
      return freed;
    } catch (_) {
      return 0;
    }
  }
}
