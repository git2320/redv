import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:workmanager/workmanager.dart';

import 'app.dart';
import 'browser/browser_store.dart';
import 'core/app_logger.dart';
import 'data/db.dart';
import 'data/download_history.dart';
import 'data/media_store.dart';
import 'data/playback_store.dart';
import 'data/queue_store.dart';
import 'data/settings.dart';
import 'pinterest/pinterest_account.dart';
import 'pinterest/pinterest_client.dart';
import 'pinterest/pinterest_history.dart';
import 'reddit/reddit_account.dart';
import 'reddit/reddit_client.dart';
import 'reddit/saved_auto_sync.dart';
import 'services/background_sync.dart';
import 'services/backup_service.dart';
import 'services/download_service.dart';
import 'services/memory_monitor.dart';
import 'services/storage_service.dart';
import 'services/thumbnail_service.dart';
import 'services/tools_service.dart';
import 'services/vault_service.dart';
import 'x/x_account.dart';
import 'x/x_client.dart';
import 'x/x_history.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppLogger.init();
  await Workmanager().initialize(callbackDispatcher);

  final settings = Settings();
  await settings.load();

  final db = AppDb.instance;
  final media = MediaStore(db);
  await media.load();
  final queue = QueueStore(db);
  await queue.load();
  final history = DownloadHistoryStore(db);
  await history.load();
  final browser = BrowserStore(db);
  await browser.load();

  final account = RedditAccount();
  await account.load();
  final reddit = RedditClient(account: account);
  final xAccount = XAccount();
  await xAccount.load();
  final xClient = XClient();
  final xHistory = XHistoryStore(db);
  await xHistory.load();
  final pinterestAccount = PinterestAccount();
  await pinterestAccount.load();
  final pinterestClient = PinterestClient(
    cookie: () => pinterestAccount.cookie,
  );
  final pinterestHistory = PinterestHistoryStore(db);
  await pinterestHistory.load();
  final vault = VaultService();
  await vault.init();
  final downloads = DownloadService(
    queue: queue,
    library: media,
    settings: settings,
    reddit: reddit,
    x: xClient,
    pinterest: pinterestClient,
    vault: vault,
    history: history,
  );
  final tools = ToolsService(settings);
  final playback = PlaybackStore();
  final backup = BackupService(settings: settings, library: media);
  final storage = StorageService(settings: settings, library: media);
  final autoSync = SavedAutoSync(
    settings: settings,
    account: account,
    downloads: downloads,
  );

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: settings),
        ChangeNotifierProvider.value(value: media),
        ChangeNotifierProvider.value(value: queue),
        ChangeNotifierProvider.value(value: history),
        ChangeNotifierProvider.value(value: browser),
        ChangeNotifierProvider.value(value: downloads),
        ChangeNotifierProvider.value(value: vault),
        Provider.value(value: tools),
        Provider.value(value: playback),
        Provider.value(value: backup),
        Provider.value(value: storage),
        ChangeNotifierProvider.value(value: account),
        ChangeNotifierProvider.value(value: autoSync),
        Provider.value(value: reddit),
        ChangeNotifierProvider.value(value: xAccount),
        ChangeNotifierProvider.value(value: xHistory),
        Provider.value(value: xClient),
        ChangeNotifierProvider.value(value: pinterestAccount),
        ChangeNotifierProvider.value(value: pinterestHistory),
        Provider.value(value: pinterestClient),
      ],
      child: const RedvApp(),
    ),
  );

  // Periodic memory samples and leak hints go to the debug log.
  final monitor = MemoryMonitor.instance;
  monitor.setCounts(
    () => {
      'downloads': queue.active.length,
      'library': media.library.length,
      'history': browser.history.length,
      'bookmarks': browser.bookmarks.length,
    },
  );
  unawaited(monitor.start());

  // Auto-backup: debounce library changes, then write a local backup.
  Timer? autoBackupTimer;
  media.addListener(() {
    if (!settings.autoBackup) return;
    autoBackupTimer?.cancel();
    autoBackupTimer = Timer(const Duration(seconds: 45), () async {
      try {
        await backup.autoBackup();
      } catch (_) {
        // Backups must never break downloads.
      }
    });
  });

  autoSync.start();

  // Older builds sometimes failed to make video/GIF thumbnails.
  unawaited(ThumbnailRepair(library: media, settings: settings).run());

  // Resume anything left queued from a previous session.
  await downloads.pump();

  unawaited(configureBackgroundSavedSync(settings.backgroundSavedSync));
}
