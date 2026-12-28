import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/utils.dart';
import '../data/media_store.dart';
import '../data/models.dart';
import '../data/settings.dart';

/// Portable backup: a zip with a manifest, settings and every library file.
class BackupService {
  BackupService({required this.settings, required this.library});

  final Settings settings;
  final MediaStore library;

  Future<File> backupTo(
    String targetDir, {
    void Function(double progress)? onProgress,
  }) async {
    await ensureDir(targetDir);
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final outPath = uniquePath(targetDir, 'redv_backup_$stamp', '.zip');
    final encoder = ZipFileEncoder();
    encoder.create(outPath);

    final settingsFile = await settings.exportSettings(targetDir);
    encoder.addFile(settingsFile, 'settings.json');

    final items = library.library.where((e) => !e.vaulted).toList();
    final manifest = <Map<String, Object?>>[];
    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      final file = File(item.path);
      if (!await file.exists()) continue;
      final name = 'media/${item.id}_${p.basename(item.path)}';
      encoder.addFile(file, name);
      manifest.add({
        ...item.toMap()..remove('id'),
        'path': name,
        'thumb': null,
      });
      onProgress?.call((i + 1) / (items.length + 1));
    }

    final manifestFile = File(p.join(targetDir, 'manifest.json'));
    await manifestFile.writeAsString(
      jsonEncode({
        'app': 'redv',
        'version': 1,
        'exportedAt': DateTime.now().toIso8601String(),
        'items': manifest,
      }),
    );
    encoder.addFile(manifestFile, 'manifest.json');
    await encoder.close();
    try {
      await File(settingsFile.path).delete();
      await manifestFile.delete();
    } catch (_) {}
    onProgress?.call(1);
    return File(outPath);
  }

  /// Writes a backup to the app's private storage and keeps the newest three.
  Future<File> autoBackup() async {
    final support = await getApplicationSupportDirectory();
    final dir = Directory(p.join(support.path, 'backups'));
    if (!await dir.exists()) await dir.create(recursive: true);
    final file = await backupTo(dir.path);
    final backups =
        dir
            .listSync()
            .whereType<File>()
            .where((f) => p.basename(f.path).startsWith('redv_backup_'))
            .toList()
          ..sort((a, b) => b.path.compareTo(a.path));
    for (final old in backups.skip(3)) {
      try {
        await old.delete();
      } catch (_) {}
    }
    return file;
  }

  /// Imports media and metadata from a redv backup zip into the library.
  Future<int> restoreFrom(String zipPath) async {
    final input = InputFileStream(zipPath);
    final archive = ZipDecoder().decodeStream(input);
    final manifestEntry = archive.findFile('manifest.json');
    if (manifestEntry == null) {
      input.close();
      throw Exception('Not a redv backup (missing manifest).');
    }
    final decoded =
        jsonDecode(utf8.decode(manifestEntry.content as List<int>))
            as Map<String, dynamic>;
    final items = (decoded['items'] as List? ?? const []);
    await ensureDir(settings.downloadDir);
    var restored = 0;
    for (final raw in items) {
      final map = Map<String, Object?>.from(raw as Map);
      final archiveName = map['path'] as String?;
      if (archiveName == null) continue;
      final entry = archive.findFile(archiveName);
      if (entry == null) continue;
      final target = uniquePath(
        settings.downloadDir,
        sanitizeFileName((map['title'] as String?) ?? 'redv'),
        p.extension(archiveName),
      );
      final file = File(target);
      await file.writeAsBytes(entry.content as List<int>, flush: true);
      final item = MediaItem.fromMap({
        ...map,
        'path': target,
        'created': map['created'] ?? DateTime.now().millisecondsSinceEpoch,
      });
      await library.add(item);
      restored++;
    }
    input.close();
    return restored;
  }
}
