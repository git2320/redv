import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app.dart';
import '../core/utils.dart';
import '../data/media_store.dart';
import '../data/models.dart';
import '../data/queue_store.dart';
import '../services/download_service.dart';
import 'x_history.dart';

/// Persistent list of everything imported from X, including items still in the
/// queue and items whose download failed.
class XHistoryPage extends StatefulWidget {
  const XHistoryPage({super.key});

  @override
  State<XHistoryPage> createState() => _XHistoryPageState();
}

class _XHistoryPageState extends State<XHistoryPage> {
  MediaKind? _filter;

  bool _matches(XHistoryItem item) => _filter == null || item.kind == _filter;

  String _statusFor(
    XHistoryItem item,
    Set<String> savedUrls,
    Map<String, QueueItem> latestQueue,
  ) {
    final tweetUrl = item.tweetUrl;
    if (tweetUrl == null || tweetUrl.isEmpty) {
      return item.status == 'saved' ? 'Saved' : 'Queued';
    }
    final entry = latestQueue[tweetUrl];
    if (entry != null) {
      final status = entry.status;
      return switch (status) {
        QueueStatus.queued => 'Queued',
        QueueStatus.resolving => 'Resolving',
        QueueStatus.downloading => 'Downloading',
        QueueStatus.processing => 'Processing',
        QueueStatus.done => 'Saved',
        QueueStatus.failed => 'Failed',
        QueueStatus.canceled => 'Canceled',
        QueueStatus.unavailable => 'Unavailable',
      };
    }
    if (savedUrls.contains(tweetUrl)) return 'Saved';
    if (item.status == 'saved') return 'Saved';
    return 'Queued';
  }

  Color _statusColor(String status, ColorScheme colors) => switch (status) {
    'Saved' => colors.primary,
    'Failed' => colors.error,
    'Canceled' => colors.outline,
    'Unavailable' => colors.outline,
    _ => colors.tertiary,
  };

  Future<void> _openTweet(XHistoryItem item) async {
    if (item.tweetId.isEmpty && (item.tweetUrl ?? '').isEmpty) return;
    final url = (item.tweetUrl ?? '').isNotEmpty
        ? item.tweetUrl!
        : 'https://x.com/i/status/${item.tweetId}';
    try {
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (_) {
      if (mounted) showSnack(context, 'Could not open this post.');
    }
  }

  Future<void> _retry(XHistoryItem item) async {
    final tweetUrl = item.tweetUrl;
    if (tweetUrl == null || tweetUrl.isEmpty) return;
    final queue = context.read<QueueStore>();
    final downloads = context.read<DownloadService>();
    final matches = queue.items
        .where((entry) => entry.url == tweetUrl)
        .toList();
    try {
      if (matches.isNotEmpty) {
        matches.sort((a, b) => b.createdAt.compareTo(a.createdAt));
        await downloads.retry(matches.first);
      } else {
        await downloads.enqueue(tweetUrl, title: item.title);
      }
      if (mounted) showSnack(context, 'Added to the download queue.');
    } catch (e) {
      if (mounted) showSnack(context, 'Could not retry: $e');
    }
  }

  Future<void> _remove(XHistoryItem item) async {
    await context.read<XHistoryStore>().remove(item);
    if (mounted) showSnack(context, 'Removed from X history.');
  }

  Future<void> _clear() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear X import history?'),
        content: const Text(
          'This only clears the X import list. Downloaded files stay in your '
          'library. A later import will scan the same posts again.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await context.read<XHistoryStore>().clear();
    if (mounted) showSnack(context, 'X import history cleared.');
  }

  @override
  Widget build(BuildContext context) {
    final history = context.watch<XHistoryStore>();
    final queue = context.watch<QueueStore>();
    final library = context.watch<MediaStore>();
    final colors = Theme.of(context).colorScheme;
    final items = history.items.where(_matches).toList(growable: false);
    final savedUrls = <String>{
      for (final media in library.all)
        if (!media.isTrashed && media.sourceUrl != null) media.sourceUrl!,
    };
    final latestQueue = <String, QueueItem>{};
    for (final entry in queue.items) {
      if (entry.url.isEmpty) continue;
      final current = latestQueue[entry.url];
      if (current == null || entry.createdAt > current.createdAt) {
        latestQueue[entry.url] = entry;
      }
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('X import history'),
        actions: [
          if (history.count > 0)
            IconButton(
              tooltip: 'Clear history',
              onPressed: _clear,
              icon: const Icon(Icons.delete_sweep_outlined),
            ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
            child: Row(
              children: [
                Icon(Icons.history_rounded, color: colors.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '${history.count} media from ${history.tweetCount} posts',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
          SizedBox(
            height: 44,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                _FilterChip(
                  label: 'All',
                  selected: _filter == null,
                  onTap: () => setState(() => _filter = null),
                ),
                _FilterChip(
                  label: 'Images',
                  selected: _filter == MediaKind.image,
                  onTap: () => setState(() => _filter = MediaKind.image),
                ),
                _FilterChip(
                  label: 'GIFs',
                  selected: _filter == MediaKind.gif,
                  onTap: () => setState(() => _filter = MediaKind.gif),
                ),
                _FilterChip(
                  label: 'Videos',
                  selected: _filter == MediaKind.video,
                  onTap: () => setState(() => _filter = MediaKind.video),
                ),
              ],
            ),
          ),
          const Divider(height: 12),
          Expanded(
            child: items.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.cloud_download_outlined,
                            size: 56,
                            color: colors.onSurface.withValues(alpha: 0.3),
                          ),
                          const SizedBox(height: 14),
                          Text(
                            history.count == 0
                                ? 'Nothing imported from X yet.\n'
                                      'Connect an account and choose a page to import.'
                                : 'No items match this filter.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 13,
                              height: 1.5,
                              color: colors.onSurface.withValues(alpha: 0.6),
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.only(bottom: 32),
                    itemCount: items.length,
                    itemBuilder: (context, index) {
                      final item = items[index];
                      final status = _statusFor(item, savedUrls, latestQueue);
                      return ListTile(
                        onTap: () => _openTweet(item),
                        leading: CircleAvatar(
                          radius: 20,
                          backgroundColor: colors.surfaceContainerHighest,
                          child: Icon(
                            _iconFor(item.kind),
                            size: 20,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                        title: Text(
                          (item.title ?? '').trim().isEmpty
                              ? '${item.kind.label} from X'
                              : item.title!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 14),
                        ),
                        subtitle: Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            '${item.kind.label}'
                            ' · ${item.source}'
                            '${item.author == null || item.author!.isEmpty ? '' : ' · @${item.author}'}'
                            ' · ${formatDate(item.createdAt)}\n$status',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              height: 1.4,
                              color: _statusColor(status, colors),
                            ),
                          ),
                        ),
                        trailing: PopupMenuButton<String>(
                          tooltip: 'Actions',
                          onSelected: (value) {
                            switch (value) {
                              case 'open':
                                _openTweet(item);
                              case 'retry':
                                _retry(item);
                              case 'remove':
                                _remove(item);
                            }
                          },
                          itemBuilder: (context) => [
                            const PopupMenuItem(
                              value: 'open',
                              child: Text('Open post on X'),
                            ),
                            if (status != 'Saved')
                              const PopupMenuItem(
                                value: 'retry',
                                child: Text('Retry download'),
                              ),
                            const PopupMenuItem(
                              value: 'remove',
                              child: Text('Remove from history'),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  IconData _iconFor(MediaKind kind) => switch (kind) {
    MediaKind.image => Icons.image_rounded,
    MediaKind.gif => Icons.gif_box_rounded,
    MediaKind.audio => Icons.audiotrack_rounded,
    MediaKind.video => Icons.play_circle_fill_rounded,
  };
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        label: Text(label),
        selected: selected,
        onSelected: (_) => onTap(),
      ),
    );
  }
}
