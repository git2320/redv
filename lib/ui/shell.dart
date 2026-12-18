import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../app.dart';
import '../browser/browser_page.dart';
import '../core/app_logger.dart';
import '../core/l10n.dart';
import '../data/queue_store.dart';
import '../services/download_service.dart';
import '../services/memory_monitor.dart';
import '../features/library_page.dart';
import '../features/queue_page.dart';
import '../features/settings_page.dart';
import '../features/tools_page.dart';
import '../features/vault_page.dart';
import 'add_link_sheet.dart';

class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> with WidgetsBindingObserver {
  int _index = 0;
  DateTime? _lastExitBack;
  static const _intents = MethodChannel('com.redv/intents');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _intents.setMethodCallHandler((call) async {
      if (call.method == 'newLink' && call.arguments is String) {
        await _enqueueLink(call.arguments as String);
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkIncomingIntent());
  }

  @override
  void dispose() {
    _intents.setMethodCallHandler(null);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      MemoryMonitor.instance.setForeground(true);
      _checkIncomingIntent();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      MemoryMonitor.instance.setForeground(false);
    }
  }

  @override
  void didHaveMemoryPressure() {
    AppLogger.log('memory', 'system memory pressure signal');
    MemoryMonitor.instance.releaseImageCache(reason: 'memory pressure');
    unawaited(MemoryMonitor.instance.sample(reason: 'memory-pressure'));
  }

  Future<void> _checkIncomingIntent() async {
    try {
      final link = await _intents.invokeMethod<String>('getPendingLink');
      if (link == null || link.trim().isEmpty || !mounted) return;
      await _enqueueLink(link);
    } catch (_) {
      // No native intent handler (desktop/web) — nothing to do.
    }
  }

  Future<void> _enqueueLink(String link) async {
    if (!mounted) return;
    final count = await context.read<DownloadService>().enqueue(link);
    if (!mounted) return;
    showSnack(
      context,
      count == 0
          ? 'Already in your library or queue.'
          : count == 1
              ? 'Added to queue'
              : '$count links added to queue',
    );
  }

  static const _pages = [
    LibraryPage(),
    BrowserPage(),
    QueuePage(),
    ToolsPage(),
    VaultPage(),
    SettingsPage(),
  ];

  @override
  Widget build(BuildContext context) {
    final l = L10n.of(context);
    final queue = context.watch<QueueStore>();
    final activeCount = queue.active.length;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_index != 0) {
          setState(() => _index = 0);
          return;
        }
        final now = DateTime.now();
        final last = _lastExitBack;
        if (last != null && now.difference(last) < const Duration(seconds: 2)) {
          SystemNavigator.pop();
          return;
        }
        _lastExitBack = now;
        showSnack(context, 'Press back again to exit');
      },
      child: Scaffold(
        body: IndexedStack(index: _index, children: _pages),
        floatingActionButton: (_index == 0 || _index == 2)
            ? FloatingActionButton.extended(
                onPressed: () => showAddLinkSheet(context),
                icon: const Icon(Icons.add_link_rounded),
                label: Text(l.t('add')),
              )
            : null,
        bottomNavigationBar: NavigationBar(
          selectedIndex: _index,
          onDestinationSelected: (value) => setState(() => _index = value),
          destinations: [
            NavigationDestination(
              icon: const Icon(Icons.video_library_outlined),
              selectedIcon: const Icon(Icons.video_library_rounded),
              label: l.t('library'),
            ),
            NavigationDestination(
              icon: const Icon(Icons.travel_explore_outlined),
              selectedIcon: const Icon(Icons.travel_explore_rounded),
              label: l.t('browser'),
            ),
            NavigationDestination(
              icon: Badge(
                isLabelVisible: activeCount > 0,
                label: Text('$activeCount'),
                child: const Icon(Icons.download_outlined),
              ),
              selectedIcon: const Icon(Icons.download_rounded),
              label: l.t('queue'),
            ),
            NavigationDestination(
              icon: const Icon(Icons.auto_fix_high_outlined),
              selectedIcon: const Icon(Icons.auto_fix_high_rounded),
              label: l.t('tools'),
            ),
            NavigationDestination(
              icon: const Icon(Icons.lock_outline_rounded),
              selectedIcon: const Icon(Icons.lock_rounded),
              label: l.t('vault'),
            ),
            NavigationDestination(
              icon: const Icon(Icons.settings_outlined),
              selectedIcon: const Icon(Icons.settings_rounded),
              label: l.t('settings'),
            ),
          ],
        ),
      ),
    );
  }
}
