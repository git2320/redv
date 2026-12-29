import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/l10n.dart';
import '../data/models.dart';
import '../data/queue_store.dart';
import '../services/download_service.dart';
import '../ui/add_link_sheet.dart';
import '../ui/common.dart';

class QueuePage extends StatelessWidget {
  const QueuePage({super.key});

  @override
  Widget build(BuildContext context) {
    final l = L10n.of(context);
    final queue = context.watch<QueueStore>();
    final items = queue.items.reversed.toList();
    final failedCount = queue.items
        .where((item) => item.status == QueueStatus.failed)
        .length;

    return Scaffold(
      appBar: AppBar(
        title: Text(l.t('queue')),
        actions: [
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
      body: items.isEmpty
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
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 120),
              itemCount: items.length,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (context, index) => _QueueTile(item: items[index]),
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
        ? 'Retrying automatically (${item.attempts}/'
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
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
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
                tooltip: 'Cancel',
                onPressed: () => downloads.cancel(item),
                icon: const Icon(Icons.close_rounded),
              )
            else if (item.status == QueueStatus.failed ||
                item.status == QueueStatus.canceled)
              IconButton(
                tooltip: 'Retry',
                onPressed: () => downloads.retry(item),
                icon: const Icon(Icons.refresh_rounded),
              )
            else
              IconButton(
                tooltip: 'Remove',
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
        'Queued',
      ),
      QueueStatus.resolving => (
        Icons.travel_explore_rounded,
        theme.colorScheme.primary,
        'Resolving link',
      ),
      QueueStatus.downloading => (
        Icons.downloading_rounded,
        theme.colorScheme.primary,
        'Downloading',
      ),
      QueueStatus.processing => (
        Icons.movie_filter_outlined,
        theme.colorScheme.tertiary,
        'Processing',
      ),
      QueueStatus.done => (
        Icons.check_circle_outline_rounded,
        Colors.green,
        'Saved to library',
      ),
      QueueStatus.failed => (
        Icons.error_outline_rounded,
        theme.colorScheme.error,
        'Failed',
      ),
      QueueStatus.canceled => (
        Icons.block_rounded,
        theme.colorScheme.onSurfaceVariant,
        'Canceled',
      ),
      QueueStatus.unavailable => (
        Icons.link_off_rounded,
        theme.colorScheme.onSurfaceVariant,
        l.t('unavailable'),
      ),
    };
  }
}
