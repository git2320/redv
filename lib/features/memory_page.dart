import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../core/app_logger.dart';
import '../core/utils.dart';
import '../services/memory_monitor.dart';

/// Live memory and performance view for the Browser tab, downloads and log.
class MemoryPage extends StatelessWidget {
  const MemoryPage({super.key});

  @override
  Widget build(BuildContext context) {
    final monitor = MemoryMonitor.instance;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Memory & performance'),
        actions: [
          IconButton(
            tooltip: 'Share debug log',
            onPressed: () => _shareLog(context),
            icon: const Icon(Icons.ios_share_rounded),
          ),
        ],
      ),
      body: AnimatedBuilder(
        animation: monitor,
        builder: (context, _) {
          final latest = monitor.latest;
          final theme = Theme.of(context);
          final samples = monitor.history.reversed.take(30).toList();
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Current usage',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 12),
                      if (latest == null)
                        const Text('Collecting the first sample…')
                      else ...[
                        _MetricRow(
                          label: 'Process RSS (Dart)',
                          value: formatBytes(latest.rss),
                        ),
                        _MetricRow(
                          label: 'Total PSS (WebViews included)',
                          value: latest.pss > 0 ? formatBytes(latest.pss) : '—',
                        ),
                        _MetricRow(
                          label: 'Java heap',
                          value: latest.javaMax > 0
                              ? '${formatBytes(latest.javaUsed)} / ${formatBytes(latest.javaMax)}'
                              : '—',
                        ),
                        _MetricRow(
                          label: 'Native heap (PSS)',
                          value: latest.nativePss > 0
                              ? formatBytes(latest.nativePss)
                              : '—',
                        ),
                        _MetricRow(
                          label: 'Flutter image cache',
                          value: latest.imageCacheBytes > 0
                              ? formatBytes(latest.imageCacheBytes)
                              : '—',
                        ),
                        _MetricRow(
                          label: 'System memory available',
                          value: latest.systemTotal > 0
                              ? '${formatBytes(latest.systemAvailable)} / ${formatBytes(latest.systemTotal)}'
                              : '—',
                        ),
                        _MetricRow(
                          label: 'Low memory flag',
                          value: latest.lowMemory ? 'Yes' : 'No',
                          valueColor: latest.lowMemory
                              ? theme.colorScheme.error
                              : null,
                        ),
                        const Divider(height: 24),
                        _MetricRow(
                          label: 'Growth since baseline',
                          value:
                              '${monitor.growthBytes >= 0 ? '+' : ''}${formatBytes(monitor.growthBytes.abs())}',
                          valueColor: monitor.growthBytes > 80 * 1024 * 1024
                              ? theme.colorScheme.error
                              : null,
                        ),
                        _MetricRow(
                          label: 'Baseline / peak RSS',
                          value:
                              '${formatBytes(monitor.baselineRss)} / ${formatBytes(monitor.peakRss)}',
                        ),
                        _MetricRow(
                          label: 'Open browser tabs',
                          value: '${latest.openTabs}',
                        ),
                        _MetricRow(
                          label: 'Active downloads',
                          value: '${latest.activeDownloads}',
                        ),
                        _MetricRow(
                          label: 'Library / history / bookmarks',
                          value:
                              '${latest.libraryItems} / ${latest.historyItems} / ${latest.bookmarks}',
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Sampled ${latest.reason} at '
                          '${TimeOfDay.fromDateTime(latest.at).format(context)}',
                          style: TextStyle(
                            fontSize: 11,
                            color: theme.colorScheme.onSurface.withValues(
                              alpha: 0.55,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.tonalIcon(
                      onPressed: () => monitor.sample(reason: 'manual'),
                      icon: const Icon(Icons.speed_rounded),
                      label: const Text('Sample now'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: monitor.resetBaseline,
                      icon: const Icon(Icons.restart_alt_rounded),
                      label: const Text('Reset baseline'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () async {
                    monitor.releaseImageCache(reason: 'memory screen');
                    await monitor.sample(reason: 'manual');
                  },
                  icon: const Icon(Icons.cleaning_services_rounded),
                  label: const Text('Clear image cache & sample'),
                ),
              ),
              const SizedBox(height: 18),
              Text(
                'Every minute the monitor writes memory and screen counts to '
                'the debug log. If RSS stays 80 MB above the baseline for '
                'several quiet idle samples (not during downloads) it logs a '
                'possible leak so the log can be shared from Settings.',
                style: TextStyle(
                  fontSize: 12,
                  height: 1.45,
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.65),
                ),
              ),
              const SizedBox(height: 18),
              Text(
                'Recent samples',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              if (samples.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text('No samples yet.'),
                )
              else
                for (final sample in samples)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      sample.lowMemory
                          ? Icons.warning_amber_rounded
                          : Icons.memory_rounded,
                      size: 20,
                      color: sample.lowMemory
                          ? theme.colorScheme.error
                          : theme.colorScheme.primary,
                    ),
                    title: Text(
                      '${formatBytes(sample.rss)} RSS · ${sample.pss > 0 ? formatBytes(sample.pss) : '—'} PSS',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    subtitle: Text(
                      '${TimeOfDay.fromDateTime(sample.at).format(context)} · '
                      '${sample.reason} · ${sample.openTabs} tabs · '
                      '${sample.activeDownloads} downloads · '
                      'avail ${sample.systemAvailable > 0 ? formatBytes(sample.systemAvailable) : '—'}',
                      style: const TextStyle(fontSize: 11),
                    ),
                  ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _shareLog(BuildContext context) async {
    final file = await AppLogger.export();
    if (file == null) return;
    await SharePlus.instance.share(
      ShareParams(files: [XFile(file.path)], text: 'redv memory log'),
    );
  }
}

class _MetricRow extends StatelessWidget {
  const _MetricRow({required this.label, required this.value, this.valueColor});

  final String label;
  final String value;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Text(
            value,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: valueColor,
            ),
          ),
        ],
      ),
    );
  }
}
