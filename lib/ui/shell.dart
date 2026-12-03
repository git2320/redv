import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/l10n.dart';
import '../data/queue_store.dart';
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

class _ShellState extends State<Shell> {
  int _index = 0;

  static const _pages = [
    LibraryPage(),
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

    return Scaffold(
      body: IndexedStack(index: _index, children: _pages),
      floatingActionButton: (_index == 0 || _index == 1)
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
    );
  }
}
