import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:redv/core/l10n.dart';
import 'package:redv/core/theme.dart';
import 'package:redv/data/media_store.dart';
import 'package:redv/data/settings.dart';
import 'package:redv/features/settings_page.dart';
import 'package:redv/pinterest/pinterest_account.dart';
import 'package:redv/reddit/reddit_account.dart';
import 'package:redv/x/x_account.dart';

import 'support/fakes.dart';

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('redv_settings_page_');
  });

  tearDown(() {
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  testWidgets('settings changes persist across a new settings instance', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final settings = (await tester.runAsync(() => loadTestSettings(tempDir)))!;
    final store = FakeMediaStore(const []);
    final reddit = RedditAccount();
    final x = XAccount();
    final pinterest = PinterestAccount();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<Settings>.value(value: settings),
          ChangeNotifierProvider<MediaStore>.value(value: store),
          ChangeNotifierProvider<RedditAccount>.value(value: reddit),
          ChangeNotifierProvider<XAccount>.value(value: x),
          ChangeNotifierProvider<PinterestAccount>.value(value: pinterest),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          locale: const Locale('en'),
          supportedLocales: L10n.supportedLocales,
          localizationsDelegates: appLocalizationsDelegates,
          home: const SettingsPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Wi-Fi only'));
    await tester.pumpAndSettle();
    expect(settings.wifiOnly, isTrue);

    await tester.tap(find.text('Theme'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();
    expect(settings.themeMode, ThemeMode.dark);

    final reloaded = (await tester.runAsync(reloadSettings))!;
    expect(reloaded.wifiOnly, isTrue);
    expect(reloaded.themeMode, ThemeMode.dark);
  });

  testWidgets('settings shows background sync status and battery help', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 6000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final settings = (await tester.runAsync(
      () => loadTestSettings(tempDir, extra: {'backgroundSavedSync': true}),
    ))!;
    await settings.recordBackgroundSync(
      result: BackgroundSyncResult.success,
      at: DateTime(2026, 12, 29, 10, 30),
      scanned: 3,
      queued: 1,
      skipped: 2,
      unavailable: 1,
    );
    final store = FakeMediaStore(const []);
    final reddit = RedditAccount();
    final x = XAccount();
    final pinterest = PinterestAccount();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<Settings>.value(value: settings),
          ChangeNotifierProvider<MediaStore>.value(value: store),
          ChangeNotifierProvider<RedditAccount>.value(value: reddit),
          ChangeNotifierProvider<XAccount>.value(value: x),
          ChangeNotifierProvider<PinterestAccount>.value(value: pinterest),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          locale: const Locale('en'),
          supportedLocales: L10n.supportedLocales,
          localizationsDelegates: appLocalizationsDelegates,
          home: const SettingsPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Last background check'), findsOneWidget);
    expect(
      find.textContaining('3 scanned, 1 queued, 2 skipped, 1 unavailable'),
      findsOneWidget,
    );
    expect(find.text('Keep background sync reliable'), findsOneWidget);

    await tester.tap(find.text('Keep background sync reliable'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Apps → redv → Battery'), findsOneWidget);
  });
}
