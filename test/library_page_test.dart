import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:redv/core/l10n.dart';
import 'package:redv/core/theme.dart';
import 'package:redv/data/media_store.dart';
import 'package:redv/data/models.dart';
import 'package:redv/data/settings.dart';
import 'package:redv/features/library_page.dart';

import 'support/fakes.dart';

const _items = [
  MediaItem(
    id: 1,
    path: '/missing/reddit.mp4',
    title: 'Reddit clip',
    kind: MediaKind.video,
    sourceUrl: 'https://www.reddit.com/r/aww/comments/1/test/',
    sizeBytes: 5000,
    createdAt: 3000,
  ),
  MediaItem(
    id: 2,
    path: '/missing/x.jpg',
    title: 'X photo',
    kind: MediaKind.image,
    sourceUrl: 'https://x.com/user/status/2',
    sizeBytes: 3000,
    createdAt: 2000,
  ),
  MediaItem(
    id: 3,
    path: '/missing/pin.jpg',
    title: 'Pin photo',
    kind: MediaKind.image,
    sourceUrl: 'https://www.pinterest.com/pin/3/',
    sizeBytes: 1000,
    createdAt: 1000,
  ),
  MediaItem(
    id: 4,
    path: '/missing/old.jpg',
    title: 'Old trash',
    kind: MediaKind.image,
    sourceUrl: 'https://x.com/user/status/4',
    sizeBytes: 1000,
    createdAt: 500,
    deletedAt: 900,
  ),
];

Widget _app(Settings settings, FakeMediaStore store) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<Settings>.value(value: settings),
      ChangeNotifierProvider<MediaStore>.value(value: store),
    ],
    child: MaterialApp(
      theme: AppTheme.light(),
      locale: const Locale('en'),
      supportedLocales: L10n.supportedLocales,
      localizationsDelegates: appLocalizationsDelegates,
      home: const LibraryPage(),
    ),
  );
}

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('redv_library_page_');
  });

  tearDown(() {
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  testWidgets('library tabs and search filter items', (tester) async {
    tester.view.physicalSize = const Size(1080, 2200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final settings = (await tester.runAsync(() => loadTestSettings(tempDir)))!;
    final store = FakeMediaStore(_items);

    await tester.pumpWidget(_app(settings, store));
    await tester.pumpAndSettle();

    expect(find.text('Reddit clip'), findsOneWidget);
    expect(find.text('X photo'), findsOneWidget);
    expect(find.text('Pin photo'), findsOneWidget);
    expect(find.text('Old trash'), findsNothing);

    final searchButton = find.ancestor(
      of: find.byIcon(Icons.search_rounded),
      matching: find.byType(IconButton),
    );
    expect(tester.getSize(searchButton).width, greaterThanOrEqualTo(48));
    expect(tester.getSize(searchButton).height, greaterThanOrEqualTo(48));

    await tester.tap(find.text('Videos'));
    await tester.pumpAndSettle();
    expect(find.text('Reddit clip'), findsOneWidget);
    expect(find.text('X photo'), findsNothing);
    expect(find.text('Pin photo'), findsNothing);

    await tester.tap(find.text('X'));
    await tester.pumpAndSettle();
    expect(find.text('X photo'), findsOneWidget);
    expect(find.text('Reddit clip'), findsNothing);

    await tester.tap(find.text('Pinterest'));
    await tester.pumpAndSettle();
    expect(find.text('Pin photo'), findsOneWidget);
    expect(find.text('X photo'), findsNothing);

    await tester.tap(find.text('All'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.search_rounded));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'reddit');
    await tester.pumpAndSettle();

    expect(find.text('Reddit clip'), findsOneWidget);
    expect(find.text('X photo'), findsNothing);
    expect(find.text('Pin photo'), findsNothing);
  });

  testWidgets('deleting moves to trash and trash can restore', (tester) async {
    tester.view.physicalSize = const Size(1080, 2200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final settings = (await tester.runAsync(() => loadTestSettings(tempDir)))!;
    final store = FakeMediaStore(_items);

    await tester.pumpWidget(_app(settings, store));
    await tester.pumpAndSettle();

    await tester.longPress(find.text('X photo'));
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);

    await tester.tap(find.byTooltip('Delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Move to Trash'));
    await tester.pumpAndSettle();

    expect(store.trashed.map((e) => e.title), contains('X photo'));
    expect(find.text('X photo'), findsNothing);

    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Trash'));
    await tester.pumpAndSettle();

    expect(find.text('X photo'), findsOneWidget);
    expect(find.text('Old trash'), findsOneWidget);

    final restoreButton = find.descendant(
      of: find.ancestor(
        of: find.text('X photo'),
        matching: find.byType(ListTile),
      ),
      matching: find.byIcon(Icons.restore_rounded),
    );
    await tester.tap(restoreButton);
    await tester.pumpAndSettle();

    expect(store.library.map((e) => e.title), contains('X photo'));
    expect(find.text('X photo'), findsNothing);
    expect(find.text('Old trash'), findsOneWidget);
  });
  testWidgets('library grid items expose accessible labels', (tester) async {
    tester.view.physicalSize = const Size(1080, 2200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final semantics = tester.ensureSemantics();
    addTearDown(semantics.dispose);

    final settings = (await tester.runAsync(() => loadTestSettings(tempDir)))!;
    final store = FakeMediaStore(_items);

    await tester.pumpWidget(_app(settings, store));
    await tester.pumpAndSettle();

    expect(find.bySemanticsLabel('Reddit clip, Video, 4.9 KB'), findsOneWidget);
    expect(find.bySemanticsLabel('X photo, Image, 2.9 KB'), findsOneWidget);
    expect(find.bySemanticsLabel('Pin photo, Image, 1.0 KB'), findsOneWidget);
    expect(find.byTooltip('Filters'), findsOneWidget);
    expect(find.byTooltip('Search library'), findsOneWidget);
  });
}
