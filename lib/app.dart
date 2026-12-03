import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'core/l10n.dart';
import 'core/theme.dart';
import 'data/settings.dart';
import 'ui/onboarding_page.dart';
import 'ui/shell.dart';

class RedvApp extends StatelessWidget {
  const RedvApp({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<Settings>();
    return MaterialApp(
      title: 'redv',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: settings.themeMode,
      locale: Locale(settings.locale),
      supportedLocales: L10n.supportedLocales,
      localizationsDelegates: appLocalizationsDelegates,
      home: settings.onboarded ? const Shell() : const OnboardingPage(),
    );
  }
}

/// One-shot snackbar helper that survives route changes.
void showSnack(BuildContext context, String message, {SnackBarAction? action}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message), action: action));
}

Future<T?> pushPage<T>(BuildContext context, Widget page) {
  return Navigator.of(context).push<T>(MaterialPageRoute(builder: (_) => page));
}

void debounce(Future<void> Function() action) {
  Timer(const Duration(milliseconds: 250), () {
    unawaited(action());
  });
}
