import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:workmanager/workmanager.dart';

import '../core/app_logger.dart';
import '../data/db.dart';
import '../data/download_history.dart';
import '../data/media_store.dart';
import '../data/queue_store.dart';
import '../data/settings.dart';
import '../pinterest/pinterest_account.dart';
import '../pinterest/pinterest_client.dart';
import '../reddit/reddit_account.dart';
import '../reddit/reddit_client.dart';
import '../x/x_client.dart';
import 'download_service.dart';
import 'vault_service.dart';

/// Unique WorkManager task name.
const String backgroundSavedSyncTask = 'redvSavedSync';
const String _backgroundSavedSyncName = 'redv_saved_sync';

@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    if (task != backgroundSavedSyncTask) return true;
    try {
      await runSavedSync();
      return true;
    } catch (e) {
      AppLogger.log('bg_sync', e.toString());
      return false;
    }
  });
}

/// Runs one saved-posts sync in a background isolate.
Future<void> runSavedSync() async {
  WidgetsFlutterBinding.ensureInitialized();

  final settings = Settings();
  await settings.load();
  if (!settings.backgroundSavedSync) {
    await settings.recordBackgroundSync(
      result: BackgroundSyncResult.skipped,
      message: 'Background sync is off',
    );
    return;
  }

  final account = RedditAccount();
  await account.load();
  if (!account.connected) {
    await settings.recordBackgroundSync(
      result: BackgroundSyncResult.skipped,
      message: 'Reddit is not connected',
    );
    return;
  }

  try {
    final db = AppDb.instance;
    final media = MediaStore(db);
    await media.load();
    final queue = QueueStore(db);
    await queue.load();
    final history = DownloadHistoryStore(db);
    await history.load();

    final reddit = RedditClient(account: account);
    final pinterestAccount = PinterestAccount();
    await pinterestAccount.load();
    final vault = VaultService();
    await vault.init();
    final downloads = DownloadService(
      queue: queue,
      library: media,
      settings: settings,
      reddit: reddit,
      x: XClient(),
      pinterest: PinterestClient(cookie: () => pinterestAccount.cookie),
      vault: vault,
      history: history,
    );

    final report = await account.syncSaved(
      enqueue: (url, title) async {
        await downloads.enqueue(url, title: title);
      },
      isKnown: downloads.isKnown,
      maxPages: 2,
      stopWhenNoNew: true,
      backfillPages: 1,
    );
    await downloads.pump(scheduleRetries: false);
    await settings.recordBackgroundSync(
      result: BackgroundSyncResult.success,
      scanned: report.scanned,
      queued: report.queued,
      skipped: report.skipped,
      unavailable: report.unavailable,
    );
  } catch (e) {
    await settings.recordBackgroundSync(
      result: BackgroundSyncResult.failed,
      message: e.toString(),
    );
    rethrow;
  }
}

/// Registers or cancels the periodic background task.
Future<void> configureBackgroundSavedSync(bool enabled) async {
  if (enabled) {
    await Workmanager().registerPeriodicTask(
      _backgroundSavedSyncName,
      backgroundSavedSyncTask,
      frequency: const Duration(hours: 6),
      constraints: Constraints(networkType: NetworkType.connected),
    );
  } else {
    await Workmanager().cancelByUniqueName(_backgroundSavedSyncName);
  }
}
