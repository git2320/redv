import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:redv/core/l10n.dart';
import 'package:redv/core/theme.dart';
import 'package:redv/data/media_store.dart';
import 'package:redv/data/models.dart';
import 'package:redv/data/settings.dart';
import 'package:redv/features/storage_page.dart';
import 'package:redv/services/storage_service.dart';

import 'support/fakes.dart';

class _FakeStorageService extends StorageService {
  _FakeStorageService({required super.settings, required super.library})
    : current = const StorageBreakdown(
        libraryBytes: 5000,
        libraryItems: 1,
        trashBytes: 3000,
        trashItems: 1,
        vaultBytes: 4000,
        vaultItems: 1,
        thumbnailBytes: 2048,
        backupBytes: 1024,
        logBytes: 1500,
        cacheBytes: 700,
      );

  StorageBreakdown current;
  bool clearedThumbnails = false;
  bool clearedLog = false;
  bool clearedBackups = false;
  bool clearedCache = false;

  StorageBreakdown _copyWith({
    int? thumbnailBytes,
    int? backupBytes,
    int? logBytes,
    int? cacheBytes,
  }) {
    return StorageBreakdown(
      libraryBytes: current.libraryBytes,
      libraryItems: current.libraryItems,
      trashBytes: current.trashBytes,
      trashItems: current.trashItems,
      vaultBytes: current.vaultBytes,
      vaultItems: current.vaultItems,
      thumbnailBytes: thumbnailBytes ?? current.thumbnailBytes,
      backupBytes: backupBytes ?? current.backupBytes,
      logBytes: logBytes ?? current.logBytes,
      cacheBytes: cacheBytes ?? current.cacheBytes,
    );
  }

  @override
  Future<StorageBreakdown> measure() async => current;

  @override
  Future<int> clearThumbnails() async {
    clearedThumbnails = true;
    final freed = current.thumbnailBytes;
    current = _copyWith(thumbnailBytes: 0);
    return freed;
  }

  @override
  Future<int> clearLog() async {
    clearedLog = true;
    final freed = current.logBytes;
    current = _copyWith(logBytes: 0);
    return freed;
  }

  @override
  Future<int> clearBackups() async {
    clearedBackups = true;
    final freed = current.backupBytes;
    current = _copyWith(backupBytes: 0);
    return freed;
  }

  @override
  Future<int> clearCache() async {
    clearedCache = true;
    final freed = current.cacheBytes;
    current = _copyWith(cacheBytes: 0);
    return freed;
  }
}

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('redv_storage_page_');
  });

  tearDown(() {
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  testWidgets('storage page shows breakdown and runs safe cleanups', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 6000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final settings = (await tester.runAsync(() => loadTestSettings(tempDir)))!;
    final store = FakeMediaStore([
      MediaItem(
        id: 1,
        path: '${tempDir.path}/library.mp4',
        title: 'Library clip',
        kind: MediaKind.video,
        sizeBytes: 5000,
        createdAt: 1,
      ),
    ]);
    final service = _FakeStorageService(settings: settings, library: store);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<Settings>.value(value: settings),
          ChangeNotifierProvider<MediaStore>.value(value: store),
          Provider<StorageService>.value(value: service),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          locale: const Locale('en'),
          supportedLocales: L10n.supportedLocales,
          localizationsDelegates: appLocalizationsDelegates,
          home: const StoragePage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Total used by redv'), findsOneWidget);
    expect(find.text('Library media'), findsOneWidget);
    expect(find.text('Trash'), findsOneWidget);
    expect(find.text('Vault'), findsOneWidget);
    expect(find.text('Thumbnails'), findsOneWidget);
    expect(find.text('Clear thumbnails'), findsOneWidget);
    expect(find.textContaining('can be cleaned'), findsOneWidget);

    await tester.tap(find.text('Clear thumbnails'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Clear'));
    await tester.pumpAndSettle();
    expect(service.clearedThumbnails, isTrue);
    expect(find.textContaining('Freed 2.0 KB'), findsOneWidget);

    await tester.tap(find.text('Clear debug log'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Clear'));
    await tester.pumpAndSettle();
    expect(service.clearedLog, isTrue);
    expect(find.textContaining('Freed 1.5 KB'), findsOneWidget);

    await tester.tap(find.text('Delete local backups'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(service.clearedBackups, isTrue);
    expect(find.textContaining('Freed 1.0 KB'), findsOneWidget);

    await tester.tap(find.text('Clear temporary cache'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Clear'));
    await tester.pumpAndSettle();
    expect(service.clearedCache, isTrue);
    expect(find.textContaining('Freed 700 B'), findsOneWidget);
  });
}
