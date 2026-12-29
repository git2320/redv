import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app.dart';
import '../core/utils.dart';
import '../services/storage_service.dart';
import '../ui/common.dart';
import 'library_page.dart';

class StoragePage extends StatefulWidget {
  const StoragePage({super.key, this.service});

  /// Test hook; the app provides [StorageService] through Provider.
  final StorageService? service;

  @override
  State<StoragePage> createState() => _StoragePageState();
}

class _StoragePageState extends State<StoragePage> {
  StorageBreakdown? _breakdown;
  String? _error;
  bool _loading = true;

  StorageService get _service =>
      widget.service ?? context.read<StorageService>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
  }

  Future<void> _refresh() async {
    try {
      final breakdown = await _service.measure();
      if (!mounted) return;
      setState(() {
        _breakdown = breakdown;
        _error = null;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _confirmAndClear({
    required String title,
    required String message,
    required String confirmLabel,
    required Future<int> Function(StorageService service) action,
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final freed = await action(_service);
    if (!mounted) return;
    await _refresh();
    if (!mounted) return;
    showSnack(
      context,
      freed > 0 ? 'Freed ${formatBytes(freed)}' : 'Nothing to clear',
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final breakdown = _breakdown;
    return Scaffold(
      appBar: AppBar(title: const Text('Storage used')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : breakdown == null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('Could not measure storage usage.'),
                    if (_error != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        _error!,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 12,
                          color: theme.colorScheme.onSurface.withValues(
                            alpha: 0.6,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: _refresh,
                      child: const Text('Try again'),
                    ),
                  ],
                ),
              ),
            )
          : ListView(
              padding: const EdgeInsets.only(bottom: 40),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Total used by redv',
                            style: TextStyle(
                              fontSize: 12,
                              color: theme.colorScheme.onSurface.withValues(
                                alpha: 0.6,
                              ),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            formatBytes(breakdown.totalBytes),
                            style: theme.textTheme.headlineMedium?.copyWith(
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '${breakdown.libraryItems + breakdown.trashItems + breakdown.vaultItems} media items · '
                            '${formatBytes(breakdown.cleanableBytes)} can be cleaned',
                            style: TextStyle(
                              fontSize: 12,
                              color: theme.colorScheme.onSurface.withValues(
                                alpha: 0.6,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SectionHeader('Breakdown'),
                _BreakdownRow(
                  icon: Icons.video_library_rounded,
                  label: 'Library media',
                  detail: '${breakdown.libraryItems} items',
                  value: formatBytes(breakdown.libraryBytes),
                ),
                _BreakdownRow(
                  icon: Icons.delete_rounded,
                  label: 'Trash',
                  detail:
                      '${breakdown.trashItems} items · empty Trash to reclaim',
                  value: formatBytes(breakdown.trashBytes),
                  onTap: () => pushPage(context, const TrashPage()),
                ),
                _BreakdownRow(
                  icon: Icons.lock_rounded,
                  label: 'Vault',
                  detail: '${breakdown.vaultItems} encrypted items',
                  value: formatBytes(breakdown.vaultBytes),
                ),
                _BreakdownRow(
                  icon: Icons.photo_library_rounded,
                  label: 'Thumbnails',
                  detail: 'Generated video and GIF previews',
                  value: formatBytes(breakdown.thumbnailBytes),
                ),
                _BreakdownRow(
                  icon: Icons.cloud_upload_rounded,
                  label: 'Local backups',
                  detail: 'Automatic backups in app storage',
                  value: formatBytes(breakdown.backupBytes),
                ),
                _BreakdownRow(
                  icon: Icons.bug_report_rounded,
                  label: 'Debug log',
                  detail: 'Diagnostics log',
                  value: formatBytes(breakdown.logBytes),
                ),
                _BreakdownRow(
                  icon: Icons.cleaning_services_rounded,
                  label: 'Temporary cache',
                  detail:
                      'Vault playback copies, yt-dlp cookies and old temp files',
                  value: formatBytes(breakdown.cacheBytes),
                ),
                const SectionHeader('Safe cleanup'),
                SectionTile(
                  icon: Icons.hide_image_rounded,
                  title: 'Clear thumbnails',
                  subtitle:
                      'Previews are rebuilt when needed; media is untouched',
                  trailing: Text(
                    formatBytes(breakdown.thumbnailBytes),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  onTap: () => _confirmAndClear(
                    title: 'Clear thumbnails',
                    message:
                        'Generated video and GIF previews will be removed and '
                        'rebuilt when needed. Your saved media is not touched.',
                    confirmLabel: 'Clear',
                    action: (service) => service.clearThumbnails(),
                  ),
                ),
                SectionTile(
                  icon: Icons.description_rounded,
                  title: 'Clear debug log',
                  subtitle: 'Removes the shared diagnostics log',
                  trailing: Text(
                    formatBytes(breakdown.logBytes),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  onTap: () => _confirmAndClear(
                    title: 'Clear debug log',
                    message:
                        'The diagnostic log will be deleted. You can share a '
                        'new log later if you need support.',
                    confirmLabel: 'Clear',
                    action: (service) => service.clearLog(),
                  ),
                ),
                SectionTile(
                  icon: Icons.backup_rounded,
                  title: 'Delete local backups',
                  subtitle: 'Removes backup zips in app storage',
                  trailing: Text(
                    formatBytes(breakdown.backupBytes),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  onTap: () => _confirmAndClear(
                    title: 'Delete local backups',
                    message:
                        'Local backup zips in app storage will be deleted. '
                        'Your library media and settings are not removed.',
                    confirmLabel: 'Delete',
                    action: (service) => service.clearBackups(),
                  ),
                ),
                SectionTile(
                  icon: Icons.cleaning_services_rounded,
                  title: 'Clear temporary cache',
                  subtitle:
                      'Vault playback copies, yt-dlp cookies and stale temp files',
                  trailing: Text(
                    formatBytes(breakdown.cacheBytes),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  onTap: () => _confirmAndClear(
                    title: 'Clear temporary cache',
                    message:
                        'Vault playback copies, yt-dlp cookies and temporary '
                        'files older than 24 hours will be removed. Active '
                        'download temp files are kept.',
                    confirmLabel: 'Clear',
                    action: (service) => service.clearCache(),
                  ),
                ),
              ],
            ),
    );
  }
}

class _BreakdownRow extends StatelessWidget {
  const _BreakdownRow({
    required this.icon,
    required this.label,
    required this.detail,
    required this.value,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final String detail;
  final String value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      leading: SectionIcon(icon),
      title: Text(
        label,
        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
      ),
      subtitle: Text(
        detail,
        style: TextStyle(
          fontSize: 12,
          color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
        ),
      ),
      trailing: Text(
        value,
        style: const TextStyle(fontWeight: FontWeight.w700),
      ),
      onTap: onTap,
    );
  }
}
