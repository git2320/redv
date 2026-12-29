import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'browser_store.dart';
import 'browser_urls.dart';

/// Bookmarks and browsing history of the in-app browser.
///
/// Tapping a row pops the page with its URL, so the browser can open it.
class BrowserLibraryPage extends StatefulWidget {
  const BrowserLibraryPage({super.key, this.initialIndex = 0});

  final int initialIndex;

  @override
  State<BrowserLibraryPage> createState() => _BrowserLibraryPageState();
}

class _BrowserLibraryPageState extends State<BrowserLibraryPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(
    length: 2,
    vsync: this,
    initialIndex: widget.initialIndex,
  );
  final TextEditingController _search = TextEditingController();
  String _query = '';

  @override
  void initState() {
    super.initState();
    _search.addListener(() {
      final next = _search.text.trim();
      if (next == _query) return;
      setState(() => _query = next);
    });
  }

  @override
  void dispose() {
    _tabs.dispose();
    _search.dispose();
    super.dispose();
  }

  void _open(String url) => Navigator.of(context).pop(url);

  Future<void> _clearHistory() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear browsing history?'),
        content: const Text(
          'This removes every page from the history list. Bookmarks and your '
          'Reddit, X and Pinterest logins stay.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await context.read<BrowserStore>().clearHistory();
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Browsing history cleared')));
    }
  }

  bool _matches(String label, String url) {
    if (_query.isEmpty) return true;
    final needle = _query.toLowerCase();
    return label.toLowerCase().contains(needle) ||
        url.toLowerCase().contains(needle);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final store = context.watch<BrowserStore>();
    final bookmarks = store.bookmarks
        .where((b) => _matches(b.label, b.url))
        .toList();
    final history = store.history
        .where((v) => _matches(v.label, v.url))
        .toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Bookmarks & history'),
        actions: [
          IconButton(
            tooltip: 'Clear browsing history',
            onPressed: store.history.isEmpty ? null : _clearHistory,
            icon: const Icon(Icons.delete_sweep_outlined),
          ),
        ],
        bottom: TabBar(
          controller: _tabs,
          tabs: [
            Tab(
              icon: const Icon(Icons.bookmarks_outlined),
              text: 'Bookmarks (${store.bookmarks.length})',
            ),
            Tab(
              icon: const Icon(Icons.history_rounded),
              text: 'History (${store.history.length})',
            ),
          ],
        ),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: TextField(
              controller: _search,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                isDense: true,
                hintText: 'Search bookmarks and history',
                prefixIcon: const Icon(Icons.search_rounded, size: 20),
                suffixIcon: _search.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear search',
                        icon: const Icon(Icons.close_rounded, size: 18),
                        onPressed: _search.clear,
                      ),
                filled: true,
                fillColor: theme.colorScheme.surfaceContainerHighest,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(24),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
          Expanded(
            child: TabBarView(
              controller: _tabs,
              children: [
                if (bookmarks.isEmpty)
                  _LibraryEmpty(
                    icon: Icons.bookmarks_outlined,
                    title: store.bookmarks.isEmpty
                        ? 'No bookmarks yet'
                        : 'No bookmarks found',
                    message: store.bookmarks.isEmpty
                        ? 'Tap the bookmark button in the Browser tab to keep '
                              'a page here.'
                        : 'Try another search.',
                  )
                else
                  ListView.separated(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 32),
                    itemCount: bookmarks.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 2),
                    itemBuilder: (context, index) {
                      final bookmark = bookmarks[index];
                      return ListTile(
                        leading: Icon(
                          Icons.bookmark_rounded,
                          color: theme.colorScheme.primary,
                        ),
                        title: Text(
                          bookmark.label,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          prettyUrl(bookmark.url),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: theme.colorScheme.onSurface.withValues(
                              alpha: 0.55,
                            ),
                          ),
                        ),
                        onTap: () => _open(bookmark.url),
                        trailing: IconButton(
                          tooltip: 'Delete bookmark',
                          onPressed: () => context
                              .read<BrowserStore>()
                              .removeBookmark(bookmark),
                          icon: const Icon(Icons.delete_outline_rounded),
                        ),
                      );
                    },
                  ),
                if (history.isEmpty)
                  _LibraryEmpty(
                    icon: Icons.history_rounded,
                    title: store.history.isEmpty
                        ? 'No history yet'
                        : 'No history found',
                    message: store.history.isEmpty
                        ? 'Pages you open in the Browser tab appear here.'
                        : 'Try another search.',
                  )
                else
                  ListView.separated(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 32),
                    itemCount: history.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 2),
                    itemBuilder: (context, index) {
                      final visit = history[index];
                      final meta = [
                        prettyUrl(visit.url),
                        _when(visit.visited),
                        if (visit.visits > 1) '${visit.visits}×',
                      ].join(' · ');
                      return ListTile(
                        leading: Icon(
                          Icons.history_rounded,
                          color: theme.colorScheme.onSurface.withValues(
                            alpha: 0.55,
                          ),
                        ),
                        title: Text(
                          visit.label,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          meta,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: theme.colorScheme.onSurface.withValues(
                              alpha: 0.55,
                            ),
                          ),
                        ),
                        onTap: () => _open(visit.url),
                        trailing: IconButton(
                          tooltip: 'Delete from history',
                          onPressed: () =>
                              context.read<BrowserStore>().removeVisit(visit),
                          icon: const Icon(Icons.delete_outline_rounded),
                        ),
                      );
                    },
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static String _when(int millis) {
    if (millis <= 0) return '';
    final date = DateTime.fromMillisecondsSinceEpoch(millis);
    final now = DateTime.now();
    String two(int value) => value.toString().padLeft(2, '0');
    final time = '${two(date.hour)}:${two(date.minute)}';
    final sameDay =
        date.year == now.year && date.month == now.month && date.day == now.day;
    if (sameDay) return 'Today $time';
    final yesterday = now.subtract(const Duration(days: 1));
    final isYesterday =
        date.year == yesterday.year &&
        date.month == yesterday.month &&
        date.day == yesterday.day;
    if (isYesterday) return 'Yesterday $time';
    return '${date.year}-${two(date.month)}-${two(date.day)}';
  }
}

class _LibraryEmpty extends StatelessWidget {
  const _LibraryEmpty({
    required this.icon,
    required this.title,
    required this.message,
  });

  final IconData icon;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(36),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 40,
              color: theme.colorScheme.onSurface.withValues(alpha: 0.35),
            ),
            const SizedBox(height: 12),
            Text(
              title,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                height: 1.45,
                color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
