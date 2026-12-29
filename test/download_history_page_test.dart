import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:redv/core/l10n.dart';
import 'package:redv/core/theme.dart';
import 'package:redv/data/download_history.dart';
import 'package:redv/data/models.dart';
import 'package:redv/data/queue_store.dart';
import 'package:redv/data/settings.dart';
import 'package:redv/features/download_history_page.dart';
import 'package:redv/pinterest/pinterest_client.dart';
import 'package:redv/reddit/reddit_account.dart';
import 'package:redv/reddit/reddit_client.dart';
import 'package:redv/services/download_service.dart';
import 'package:redv/services/vault_service.dart';
import 'package:redv/x/x_client.dart';

import 'support/fakes.dart';

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('redv_history_page_');
  });

  tearDown(() {
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  testWidgets('history lists finished downloads and supports actions', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final settings = (await tester.runAsync(() => loadTestSettings(tempDir)))!;
    final queue = FakeQueueStore(const []);
    final store = FakeMediaStore(const []);
    final downloads = FakeDownloadService(
      queue: queue,
      library: store,
      settings: settings,
    );
    final history = FakeDownloadHistoryStore([
      const DownloadHistoryItem(
        id: 1,
        queueId: 11,
        url: 'https://example.com/failed',
        title: 'Failed clip',
        status: QueueStatus.failed,
        error: 'Network timed out',
        createdAt: 100,
        finishedAt: 500,
      ),
      const DownloadHistoryItem(
        id: 2,
        queueId: 12,
        url: 'https://example.com/saved',
        title: 'Saved clip',
        status: QueueStatus.done,
        usedFallback: true,
        createdAt: 200,
        finishedAt: 400,
      ),
      const DownloadHistoryItem(
        id: 3,
        queueId: 13,
        url: 'https://example.com/canceled',
        title: 'Canceled clip',
        status: QueueStatus.canceled,
        createdAt: 300,
        finishedAt: 300,
      ),
      const DownloadHistoryItem(
        id: 4,
        queueId: 14,
        url: 'https://example.com/gone',
        title: 'Gone clip',
        status: QueueStatus.unavailable,
        error: 'This video is gone',
        createdAt: 50,
        finishedAt: 250,
      ),
    ]);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<Settings>.value(value: settings),
          ChangeNotifierProvider<QueueStore>.value(value: queue),
          ChangeNotifierProvider<DownloadService>.value(value: downloads),
          ChangeNotifierProvider<DownloadHistoryStore>.value(value: history),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          locale: const Locale('en'),
          supportedLocales: L10n.supportedLocales,
          localizationsDelegates: appLocalizationsDelegates,
          home: const DownloadHistoryPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Failed clip'), findsOneWidget);
    expect(find.text('Saved clip'), findsOneWidget);
    expect(find.text('Canceled clip'), findsOneWidget);
    expect(find.text('Gone clip'), findsOneWidget);
    expect(find.text('Saved via Reddit preview'), findsOneWidget);
    expect(find.text('Network timed out'), findsOneWidget);
    expect(find.text('This video is gone'), findsOneWidget);

    await tester.tap(find.byTooltip('Retry download').first);
    await tester.pump();
    expect(downloads.enqueued, ['https://example.com/failed']);

    await tester.tap(find.byTooltip('Remove from history').first);
    await tester.pump();
    expect(find.text('Failed clip'), findsNothing);

    await tester.tap(find.byTooltip('Clear history'));
    await tester.pumpAndSettle();
    expect(find.text('Clear download history?'), findsOneWidget);
    await tester.tap(find.text('Clear history'));
    await tester.pumpAndSettle();
    expect(history.cleared, isTrue);
    expect(find.text('No download history yet'), findsOneWidget);
  });
  test('canceling a queue item records it in download history', () async {
    final settings = await loadTestSettings(tempDir);
    final queue = FakeQueueStore([
      const QueueItem(
        id: 5,
        url: 'https://example.com/cancel-me',
        title: 'Cancel me',
        status: QueueStatus.processing,
        createdAt: 1,
      ),
    ]);
    final history = FakeDownloadHistoryStore(const []);
    final service = DownloadService(
      queue: queue,
      library: FakeMediaStore(const []),
      settings: settings,
      reddit: RedditClient(account: RedditAccount()),
      x: XClient(),
      pinterest: PinterestClient(cookie: () => ''),
      vault: VaultService(),
      history: history,
    );

    await service.cancel(queue.items.single);

    expect(queue.items.single.status, QueueStatus.canceled);
    expect(history.items, hasLength(1));
    expect(history.items.single.queueId, 5);
    expect(history.items.single.status, QueueStatus.canceled);
  });
}
