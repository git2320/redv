import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:redv/core/l10n.dart';
import 'package:redv/core/theme.dart';
import 'package:redv/data/media_store.dart';
import 'package:redv/data/queue_store.dart';
import 'package:redv/data/settings.dart';
import 'package:redv/services/download_service.dart';
import 'package:redv/ui/add_link_sheet.dart';

import 'support/fakes.dart';

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('redv_add_link_');
  });

  tearDown(() {
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  testWidgets('add link sheet rejects text and queues a valid post link', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 1920);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final settings = (await tester.runAsync(() => loadTestSettings(tempDir)))!;
    final store = FakeMediaStore(const []);
    final queue = FakeQueueStore(const []);
    final downloads = FakeDownloadService(
      queue: queue,
      library: store,
      settings: settings,
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<Settings>.value(value: settings),
          ChangeNotifierProvider<MediaStore>.value(value: store),
          ChangeNotifierProvider<QueueStore>.value(value: queue),
          ChangeNotifierProvider<DownloadService>.value(value: downloads),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          locale: const Locale('en'),
          supportedLocales: L10n.supportedLocales,
          localizationsDelegates: appLocalizationsDelegates,
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: FilledButton(
                  onPressed: () => showAddLinkSheet(context),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('Add media'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'not a link');
    await tester.tap(find.text('Download'));
    await tester.pump();

    expect(downloads.enqueued, isEmpty);
    expect(
      find.text('Paste a Reddit, X or Pinterest post, or a direct media link.'),
      findsOneWidget,
    );

    const link = 'https://www.reddit.com/r/aww/comments/abc/test/';
    await tester.enterText(find.byType(TextField), link);
    await tester.tap(find.text('Download'));
    await tester.pumpAndSettle();

    expect(downloads.enqueued, [link]);
    expect(find.text('Add media'), findsNothing);
    expect(find.text('Added to queue'), findsOneWidget);
  });
}
