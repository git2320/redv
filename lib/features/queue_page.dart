import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app.dart';
import '../core/l10n.dart';
import '../data/models.dart';
import '../data/queue_store.dart';
import '../services/download_service.dart';
import '../ui/add_link_sheet.dart';
import '../ui/common.dart';
import 'download_history_page.dart';

class QueuePage extends StatefulWidget {
  const QueuePage({super.key});

  @override
  State<QueuePage> createState() => _QueuePageState();
}

class _QueuePageState extends State<QueuePage> {
  String _filter = 'all';

  @override
  Widget build(BuildContext context) {
    final l = L10n.of(context);
    final queue = context.watch<QueueStore>();
    final allItems = queue.items.reversed.toList(growable: false);
    final items = switch (_filter) {
      'active' => allItems.where((item) => item.isActive).toList(),
      'finished' => allItems.where((item) => !item.isActive).toList(),
      _ => allItems,
    };
    final failedCount = queue.items
        .where((item) => item.status == QueueStatus.failed)
        .length;

    return Scaffold(
      appBar: AppBar(
        title: Text(l.t('queue')),
        actions: [
          IconButton(
            tooltip: l.t('download_history'),
            onPressed: () => pushPage(context, const DownloadHistoryPage()),
            icon: const Icon(Icons.history_rounded),
          ),
          if (failedCount > 0)
            IconButton(
              tooltip: l.t('retry_all_failed'),
              onPressed: () => context.read<DownloadService>().retryFailed(),
              icon: const Icon(Icons.restart_alt_rounded),
            ),
          IconButton(
            tooltip: l.t('clear_finished'),
            onPressed: () => context.read<QueueStore>().clearFinished(),
            icon: const Icon(Icons.cleaning_services_outlined),
          ),
        ],
      ),
      body: Column(
        children: [
          if (allItems.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: SizedBox(
                width: double.infinity,
                child: SegmentedButton<String>(
                  showSelectedIcon: false,
                  segments: [
                    ButtonSegment(value: 'all', label: Text(l.t('all'))),
                    ButtonSegment(value: 'active', label: Text(l.t('active'))),
                    ButtonSegment(
                      value: 'finished',
                      label: Text(l.t('settled')),
                    ),
                  ],
                  selected: {_filter},
                  onSelectionChanged: (selection) =>
                      setState(() => _filter = selection.first),
                ),
              ),
            ),
          Expanded(
            child: allItems.isEmpty
                ? EmptyState(
                    title: l.t('empty_queue'),
                    message: l.t('empty_queue_hint'),
                    asset: 'assets/svg/no_data.svg',
                    action: FilledButton.icon(
                      onPressed: () => showAddLinkSheet(context),
                      icon: const Icon(Icons.add_link_rounded),
                      label: Text(l.t('add')),
                    ),
                  )
                : items.isEmpty
                ? EmptyState(
                    title: l.t('empty_queue'),
                    message: l.t('empty_queue_hint'),
                    asset: 'assets/svg/no_data.svg',
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 120),
                    itemCount: items.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (context, index) =>
                        _QueueTile(item: items[index]),
                  ),
          ),
        ],
      ),
    );
  }
}

class _QueueTile extends StatelessWidget {
  const _QueueTile({required this.item});
  final QueueItem item;

  @override
  Widget build(BuildContext context) {
    final l = L10n.of(context);
    final theme = Theme.of(context);
    final downloads = context.read<DownloadService>();
    final (icon, color, label) = _status(theme, l);
    final base = item.status == QueueStatus.done && item.usedFallback
        ? l.t('saved_via_reddit_preview')
        : (item.error ?? label);
    final subtitle = item.isWaitingRetry
        ? '${l.t('retrying_automatically')} (${item.attempts}/'
              '${DownloadService.maxAutomaticRetries}) — $base'
        : base;

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, color: color, size: 21),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.title.isEmpty ? item.url : item.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color:
                          item.status == QueueStatus.failed ||
                              item.status == QueueStatus.unavailable
                          ? theme.colorScheme.error
                          : theme.colorScheme.onSurface.withValues(alpha: 0.5),
                    ),
                  ),
                  if (item.status == QueueStatus.downloading ||
                      item.status == QueueStatus.processing)
                    Padding(
                      padding: const EdgeInsets.only(top: 8, right: 12),
                      child: ProgressPill(
                        progress: item.progress,
                        label: '${(item.progress * 100).round()}%',
                      ),
                    ),
                ],
              ),
            ),
            if (item.isActive)
              IconButton(
                tooltip: l.t('cancel'),
                onPressed: () => downloads.cancel(item),
                icon: const Icon(Icons.close_rounded),
              )
            else if (item.status == QueueStatus.failed ||
                item.status == QueueStatus.canceled)
              IconButton(
                tooltip: l.t('retry'),
                onPressed: () => downloads.retry(item),
                icon: const Icon(Icons.refresh_rounded),
              )
            else
              IconButton(
                tooltip: l.t('remove'),
                onPressed: () => context.read<QueueStore>().remove(item),
                icon: const Icon(Icons.delete_outline_rounded),
              ),
          ],
        ),
      ),
    );
  }

  (IconData, Color, String) _status(ThemeData theme, L10n l) {
    return switch (item.status) {
      QueueStatus.queued => (
        Icons.schedule_rounded,
        theme.colorScheme.primary,
        l.t('queued'),
      ),
      QueueStatus.resolving => (
        Icons.travel_explore_rounded,
        theme.colorScheme.primary,
        l.t('resolving'),
      ),
      QueueStatus.downloading => (
        Icons.downloading_rounded,
        theme.colorScheme.primary,
        l.t('downloading'),
      ),
      QueueStatus.processing => (
        Icons.movie_filter_outlined,
        theme.colorScheme.tertiary,
        l.t('processing'),
      ),
      QueueStatus.done => (
        Icons.check_circle_outline_rounded,
        Colors.green,
        l.t('saved_to_library'),
      ),
      QueueStatus.failed => (
        Icons.error_outline_rounded,
        theme.colorScheme.error,
        l.t('failed'),
      ),
      QueueStatus.canceled => (
        Icons.block_rounded,
        theme.colorScheme.onSurfaceVariant,
        l.t('canceled'),
      ),
      QueueStatus.unavailable => (
        Icons.link_off_rounded,
        theme.colorScheme.onSurfaceVariant,
        l.t('unavailable'),
      ),
    };
  }
}
