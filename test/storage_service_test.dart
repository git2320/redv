import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:redv/data/models.dart';
import 'package:redv/services/storage_service.dart';

import 'support/fakes.dart';

Future<File> _writeFile(String path, int bytes) async {
  final file = File(path);
  await file.parent.create(recursive: true);
  await file.writeAsBytes(List<int>.filled(bytes, 1));
  return file;
}

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('redv_storage_service_');
  });

  tearDown(() {
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('measures storage breakdown and clears only disposable files', () async {
    final downloads = Directory(p.join(tempDir.path, 'downloads'));
    final support = Directory(p.join(tempDir.path, 'support'));
    final tempRoot = Directory(p.join(tempDir.path, 'tmp'));
    await downloads.create(recursive: true);
    await support.create(recursive: true);
    await tempRoot.create(recursive: true);
    final settings = await loadTestSettings(downloads);

    final libraryFile = await _writeFile(
      p.join(downloads.path, 'library.mp4'),
      5000,
    );
    final trashFile = await _writeFile(
      p.join(downloads.path, 'trash.mp4'),
      3000,
    );
    final vaultFile = await _writeFile(
      p.join(support.path, 'vault', 'secret.rvlt'),
      4000,
    );
    final thumbFile = await _writeFile(
      p.join(downloads.path, '.thumbs', 'thumb.jpg'),
      2000,
    );
    final backupFile = await _writeFile(
      p.join(support.path, 'backups', 'backup.zip'),
      2500,
    );
    final logFile = await _writeFile(
      p.join(support.path, 'redv_debug.log'),
      1500,
    );
    await _writeFile(
      p.join(tempRoot.path, 'redv_vault_cache', 'cache.bin'),
      1000,
    );
    await _writeFile(p.join(tempRoot.path, 'redv_ytdlp', 'cookies.txt'), 500);
    final oldTemp = await _writeFile(
      p.join(tempRoot.path, 'redv_old.mp4'),
      700,
    );
    await oldTemp.setLastModified(
      DateTime.now().subtract(const Duration(days: 2)),
    );
    final recentTemp = await _writeFile(
      p.join(tempRoot.path, 'redv_recent.mp4'),
      600,
    );
    final otherTemp = await _writeFile(p.join(tempRoot.path, 'other.tmp'), 999);

    final store = FakeMediaStore([
      MediaItem(
        id: 1,
        path: libraryFile.path,
        title: 'Library clip',
        kind: MediaKind.video,
        sizeBytes: 5000,
        createdAt: 3,
      ),
      MediaItem(
        id: 2,
        path: trashFile.path,
        title: 'Trashed clip',
        kind: MediaKind.video,
        sizeBytes: 3000,
        createdAt: 2,
        deletedAt: 10,
      ),
      MediaItem(
        id: 3,
        path: vaultFile.path,
        title: 'Vault clip',
        kind: MediaKind.video,
        sizeBytes: 4000,
        createdAt: 1,
        vaulted: true,
      ),
    ]);
    final service = StorageService(
      settings: settings,
      library: store,
      supportDir: support,
      tempRoot: tempRoot,
    );

    final before = await service.measure();
    expect(before.libraryBytes, 5000);
    expect(before.libraryItems, 1);
    expect(before.trashBytes, 3000);
    expect(before.trashItems, 1);
    expect(before.vaultBytes, 4000);
    expect(before.vaultItems, 1);
    expect(before.thumbnailBytes, 2000);
    expect(before.backupBytes, 2500);
    expect(before.logBytes, 1500);
    expect(before.cacheBytes, 2800);
    expect(before.totalBytes, 20800);
    expect(before.cleanableBytes, 8800);

    expect(await service.clearThumbnails(), 2000);
    expect(await thumbFile.exists(), isFalse);
    expect(await service.clearLog(), 1500);
    expect(await logFile.exists(), isFalse);
    expect(await service.clearBackups(), 2500);
    expect(await backupFile.exists(), isFalse);
    expect(await service.clearCache(), 2200);

    expect(
      await Directory(p.join(tempRoot.path, 'redv_vault_cache')).exists(),
      isFalse,
    );
    expect(
      await Directory(p.join(tempRoot.path, 'redv_ytdlp')).exists(),
      isFalse,
    );
    expect(await oldTemp.exists(), isFalse);
    expect(await recentTemp.exists(), isTrue);
    expect(await otherTemp.exists(), isTrue);

    expect(await libraryFile.exists(), isTrue);
    expect(await trashFile.exists(), isTrue);
    expect(await vaultFile.exists(), isTrue);

    final after = await service.measure();
    expect(after.mediaBytes, 12000);
    expect(after.thumbnailBytes, 0);
    expect(after.backupBytes, 0);
    expect(after.logBytes, 0);
    expect(after.cacheBytes, 600);
  });
}
