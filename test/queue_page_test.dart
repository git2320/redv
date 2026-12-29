import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:redv/core/l10n.dart';
import 'package:redv/core/theme.dart';
import 'package:redv/data/models.dart';
import 'package:redv/data/queue_store.dart';
import 'package:redv/data/settings.dart';
import 'package:redv/features/queue_page.dart';
import 'package:redv/services/download_service.dart';

import 'support/fakes.dart';

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('redv_queue_page_');
  });

  tearDown(() {
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  testWidgets('queue page shows states and retries, cancels and clears', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final settings = (await tester.runAsync(() => loadTestSettings(tempDir)))!;
    final store = FakeMediaStore(const []);
    final queue = FakeQueueStore([
      QueueItem(
        id: 1,
        url: 'https://example.com/active',
        title: 'Active clip',
        status: QueueStatus.queued,
        error: 'Connection reset by peer',
        attempts: 1,
        nextRetryAt: DateTime.now().millisecondsSinceEpoch + 60000,
        createdAt: 1,
      ),
      QueueItem(
        id: 2,
        url: 'https://example.com/failed',
        title: 'Broken clip',
        status: QueueStatus.failed,
        error: 'Network timed out',
        createdAt: 2,
      ),
      QueueItem(
        id: 3,
        url: 'https://example.com/gone',
        title: 'Gone clip',
        status: QueueStatus.unavailable,
        error: 'This video is gone from its source page',
        createdAt: 3,
      ),
      QueueItem(
        id: 4,
        url: 'https://example.com/rescued',
        title: 'Rescued clip',
        status: QueueStatus.done,
        progress: 1,
        createdAt: 4,
        usedFallback: true,
      ),
    ]);
    final downloads = FakeDownloadService(
      queue: queue,
      library: store,
      settings: settings,
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<Settings>.value(value: settings),
          ChangeNotifierProvider<QueueStore>.value(value: queue),
          ChangeNotifierProvider<DownloadService>.value(value: downloads),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          locale: const Locale('en'),
          supportedLocales: L10n.supportedLocales,
          localizationsDelegates: appLocalizationsDelegates,
          home: const QueuePage(),
        ),
      ),
    );

    await tester.pumpAndSettle();
    expect(find.text('Network timed out'), findsOneWidget);
    expect(
      find.text('This video is gone from its source page'),
      findsOneWidget,
    );
    expect(find.text('Saved via Reddit preview'), findsOneWidget);
    expect(
      find.text('Retrying automatically (1/4) — Connection reset by peer'),
      findsOneWidget,
    );
    expect(find.byTooltip('Download history'), findsOneWidget);

    await tester.tap(find.text('Active'));
    await tester.pumpAndSettle();
    expect(find.text('Active clip'), findsOneWidget);
    expect(find.text('Broken clip'), findsNothing);
    expect(find.text('Rescued clip'), findsNothing);

    await tester.tap(find.text('Finished'));
    await tester.pumpAndSettle();
    expect(find.text('Active clip'), findsNothing);
    expect(find.text('Broken clip'), findsOneWidget);
    expect(find.text('Gone clip'), findsOneWidget);
    expect(find.text('Rescued clip'), findsOneWidget);

    await tester.tap(find.text('All'));
    await tester.pumpAndSettle();
    expect(find.text('Active clip'), findsOneWidget);

    await tester.tap(find.byTooltip('Retry all failed'));
    await tester.pump();
    expect(downloads.retryFailedCalls, 1);

    await tester.tap(find.byTooltip('Retry'));
    await tester.pump();
    expect(downloads.retried.single.id, 2);

    await tester.tap(find.byTooltip('Cancel'));
    await tester.pump();
    expect(downloads.canceled.single.id, 1);

    await tester.tap(find.byTooltip('Clear finished'));
    await tester.pump();
    expect(queue.cleared, isTrue);
    expect(find.text('Broken clip'), findsNothing);
    expect(find.text('Active clip'), findsOneWidget);
  });
}
