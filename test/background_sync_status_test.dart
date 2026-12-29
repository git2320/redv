import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:redv/data/settings.dart';
import 'package:redv/services/background_sync.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('redv_bg_sync_');
  });

  tearDown(() {
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('background sync results persist and reload', () async {
    final settings = await loadTestSettings(tempDir);
    final at = DateTime(2026, 12, 29, 10, 30);

    await settings.recordBackgroundSync(
      result: BackgroundSyncResult.success,
      at: at,
      scanned: 7,
      queued: 2,
      skipped: 5,
      unavailable: 1,
    );

    final reloaded = await reloadSettings();
    expect(reloaded.backgroundSyncLastRunAt, at.millisecondsSinceEpoch);
    expect(reloaded.backgroundSyncLastResult, BackgroundSyncResult.success);
    expect(reloaded.backgroundSyncLastScanned, 7);
    expect(reloaded.backgroundSyncLastQueued, 2);
    expect(reloaded.backgroundSyncLastSkipped, 5);
    expect(reloaded.backgroundSyncLastUnavailable, 1);
    expect(reloaded.backgroundSyncLastMessage, isNull);

    await reloaded.recordBackgroundSync(
      result: BackgroundSyncResult.failed,
      message: 'Network unavailable',
    );
    final failed = await reloadSettings();
    expect(failed.backgroundSyncLastResult, BackgroundSyncResult.failed);
    expect(failed.backgroundSyncLastMessage, 'Network unavailable');
    expect(failed.backgroundSyncLastScanned, 0);
    expect(failed.backgroundSyncLastUnavailable, 0);

    await failed.recordBackgroundSync(
      result: BackgroundSyncResult.skipped,
      message: 'Reddit is not connected',
    );
    final skipped = await reloadSettings();
    expect(skipped.backgroundSyncLastResult, BackgroundSyncResult.skipped);
    expect(skipped.backgroundSyncLastMessage, 'Reddit is not connected');
  });

  test(
    'reloadBackgroundSyncStatus reads updates from the background task',
    () async {
      final settings = await loadTestSettings(tempDir);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(
        'backgroundSyncLastRunAt',
        DateTime(2026, 12, 29, 12).millisecondsSinceEpoch,
      );
      await prefs.setString('backgroundSyncLastResult', 'success');
      await prefs.setInt('backgroundSyncLastScanned', 4);
      await prefs.setInt('backgroundSyncLastQueued', 1);
      await prefs.setInt('backgroundSyncLastSkipped', 3);
      await prefs.setInt('backgroundSyncLastUnavailable', 2);

      await settings.reloadBackgroundSyncStatus();
      expect(settings.backgroundSyncLastResult, BackgroundSyncResult.success);
      expect(settings.backgroundSyncLastScanned, 4);
      expect(settings.backgroundSyncLastQueued, 1);
      expect(settings.backgroundSyncLastSkipped, 3);
      expect(settings.backgroundSyncLastUnavailable, 2);
    },
  );

  test('disabled background sync records that it was skipped', () async {
    await loadTestSettings(tempDir, extra: {'backgroundSavedSync': false});
    await runSavedSync();

    final reloaded = await reloadSettings();
    expect(reloaded.backgroundSyncLastResult, BackgroundSyncResult.skipped);
    expect(reloaded.backgroundSyncLastMessage, 'Background sync is off');
  });
}
