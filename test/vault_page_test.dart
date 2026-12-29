import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:redv/core/l10n.dart';
import 'package:redv/core/theme.dart';
import 'package:redv/data/media_store.dart';
import 'package:redv/data/models.dart';
import 'package:redv/data/settings.dart';
import 'package:redv/features/vault_page.dart';
import 'package:redv/services/vault_service.dart';

import 'support/fakes.dart';

Future<void> _enterPin(WidgetTester tester, String pin) async {
  for (final digit in pin.split('')) {
    await tester.tap(find.text(digit));
    await tester.pump();
  }
  await tester.tap(find.text('Unlock'));
  await tester.pumpAndSettle();
}

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('redv_vault_page_');
  });

  tearDown(() {
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  testWidgets('vault flow creates a PIN, unlocks and locks again', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final settings = (await tester.runAsync(() => loadTestSettings(tempDir)))!;
    final semantics = tester.ensureSemantics();
    addTearDown(semantics.dispose);
    final store = FakeMediaStore(const [
      MediaItem(
        id: 10,
        path: '/private/vault.rvlt',
        title: 'Private clip',
        kind: MediaKind.video,
        createdAt: 10,
        sizeBytes: 1024,
        vaulted: true,
      ),
    ]);
    final vault = FakeVaultService();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<Settings>.value(value: settings),
          ChangeNotifierProvider<MediaStore>.value(value: store),
          ChangeNotifierProvider<VaultService>.value(value: vault),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          locale: const Locale('en'),
          supportedLocales: L10n.supportedLocales,
          localizationsDelegates: appLocalizationsDelegates,
          home: const VaultPage(),
        ),
      ),
    );

    await tester.pumpAndSettle();
    expect(find.text('Create a Vault PIN'), findsOneWidget);
    await _enterPin(tester, '1234');
    expect(find.text('Confirm your PIN'), findsOneWidget);
    await _enterPin(tester, '1234');

    expect(vault.hasPin, isTrue);
    expect(find.text('Vault is locked'), findsOneWidget);

    // Let the confirmation snackbar dismiss before tapping the unlock button.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    await _enterPin(tester, '1234');
    expect(vault.unlocked, isTrue);
    expect(find.text('Private clip'), findsOneWidget);
    expect(
      find.bySemanticsLabel('Private clip, Video, 0.0 MB'),
      findsOneWidget,
    );

    await tester.tap(find.byTooltip('Lock'));
    await tester.pumpAndSettle();
    expect(vault.unlocked, isFalse);
    expect(find.text('Vault is locked'), findsOneWidget);
  });
}
