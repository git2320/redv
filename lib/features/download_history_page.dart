import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app.dart';
import '../core/l10n.dart';
import '../core/utils.dart';
import '../data/download_history.dart';
import '../data/models.dart';
import '../services/download_service.dart';
import '../ui/common.dart';

class DownloadHistoryPage extends StatelessWidget {
  const DownloadHistoryPage({super.key});

  Future<void> _clear(BuildContext context) async {
    final l = L10n.of(context);
    final history = context.read<DownloadHistoryStore>();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l.t('clear_history_confirm')),
        content: Text(l.t('clear_history_body')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l.t('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l.t('clear_history')),
          ),
        ],
      ),
    );
    if (confirmed == true) await history.clear();
  }

  @override
  Widget build(BuildContext context) {
    final l = L10n.of(context);
    final history = context.watch<DownloadHistoryStore>();
    final items = history.items;
    return Scaffold(
      appBar: AppBar(
        title: Text(l.t('download_history')),
        actions: [
          if (items.isNotEmpty)
            IconButton(
              tooltip: l.t('clear_history'),
              onPressed: () => _clear(context),
              icon: const Icon(Icons.delete_sweep_outlined),
            ),
        ],
      ),
      body: items.isEmpty
          ? EmptyState(
              title: l.t('empty_history'),
              message: l.t('empty_history_hint'),
              asset: 'assets/svg/no_data.svg',
            )
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              itemCount: items.length,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (context, index) => _HistoryTile(item: items[index]),
            ),
    );
  }
}

class _HistoryTile extends StatelessWidget {
  const _HistoryTile({required this.item});
  final DownloadHistoryItem item;

  @override
  Widget build(BuildContext context) {
    final l = L10n.of(context);
    final theme = Theme.of(context);
    final history = context.read<DownloadHistoryStore>();
    final downloads = context.read<DownloadService>();
    final (icon, color, label) = _status(theme, l);
    final detail = item.status == QueueStatus.done
        ? (item.usedFallback ? l.t('saved_via_reddit_preview') : null)
        : (item.error?.trim().isNotEmpty == true ? item.error : null);
    final canRetry =
        item.status == QueueStatus.failed ||
        item.status == QueueStatus.canceled;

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
                    '${label} · ${formatDate(item.finishedAt)}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      color:
                          item.status == QueueStatus.failed ||
                              item.status == QueueStatus.unavailable
                          ? theme.colorScheme.error
                          : theme.colorScheme.onSurface.withValues(alpha: 0.55),
                    ),
                  ),
                  if (detail != null && detail.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(
                        detail,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          color: theme.colorScheme.onSurface.withValues(
                            alpha: 0.55,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (canRetry)
                  IconButton(
                    tooltip: l.t('retry_download'),
                    onPressed: () async {
                      final count = await downloads.enqueue(
                        item.url,
                        title: item.title,
                      );
                      if (!context.mounted) return;
                      showSnack(
                        context,
                        count > 0
                            ? l.t('download_started')
                            : l.t('already_saved'),
                      );
                    },
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                IconButton(
                  tooltip: l.t('remove_from_history'),
                  onPressed: () => history.remove(item),
                  icon: const Icon(Icons.delete_outline_rounded),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  (IconData, Color, String) _status(ThemeData theme, L10n l) {
    return switch (item.status) {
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
      _ => (Icons.schedule_rounded, theme.colorScheme.primary, l.t('queued')),
    };
  }
}
