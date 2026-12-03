import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'app.dart';
import 'data/db.dart';
import 'data/media_store.dart';
import 'data/queue_store.dart';
import 'data/settings.dart';
import 'reddit/reddit_client.dart';
import 'services/backup_service.dart';
import 'services/download_service.dart';
import 'services/pro_service.dart';
import 'services/tools_service.dart';
import 'services/vault_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final settings = Settings();
  await settings.load();

  final db = AppDb.instance;
  final media = MediaStore(db);
  await media.load();
  final queue = QueueStore(db);
  await queue.load();

  final reddit = RedditClient();
  final downloads = DownloadService(
    queue: queue,
    library: media,
    settings: settings,
    reddit: reddit,
  );
  final vault = VaultService();
  await vault.init();
  final tools = ToolsService(settings);
  final backup = BackupService(settings: settings, library: media);
  final pro = ProService(settings);

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: settings),
        ChangeNotifierProvider.value(value: media),
        ChangeNotifierProvider.value(value: queue),
        ChangeNotifierProvider.value(value: downloads),
        ChangeNotifierProvider.value(value: vault),
        Provider.value(value: tools),
        Provider.value(value: backup),
        ChangeNotifierProvider.value(value: pro),
        Provider.value(value: reddit),
      ],
      child: const RedvApp(),
    ),
  );

  // Resume anything left queued from a previous session.
  await downloads.pump();
}
