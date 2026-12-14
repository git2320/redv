import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app.dart';
import '../core/app_logger.dart';
import '../core/config.dart';
import '../core/l10n.dart';
import '../core/theme.dart';
import '../core/utils.dart';
import '../data/media_store.dart';
import '../data/settings.dart';
import '../pinterest/pinterest_account.dart';
import '../pinterest/pinterest_account_page.dart';
import '../reddit/reddit_account.dart';
import '../services/background_sync.dart';
import '../services/backup_service.dart';
import '../services/vault_service.dart';
import '../ui/common.dart';
import '../x/x_account.dart';
import '../x/x_account_page.dart';
import 'library_page.dart';
import 'reddit_account_page.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final l = L10n.of(context);
    final settings = context.watch<Settings>();
    final store = context.watch<MediaStore>();
    final account = context.watch<RedditAccount>();
    final xAccount = context.watch<XAccount>();
    final pinterestAccount = context.watch<PinterestAccount>();
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(title: Text(l.t('settings'))),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 40),
        children: [
          SectionHeader(l.t('settings_appearance')),
          SectionTile(
            icon: Icons.palette_outlined,
            title: l.t('theme'),
            subtitle: switch (settings.themeMode) {
              ThemeMode.light => l.t('theme_light'),
              ThemeMode.dark => l.t('theme_dark'),
              ThemeMode.system => l.t('theme_system'),
            },
            onTap: () => _pickTheme(context),
          ),
          SectionTile(
            icon: Icons.translate_rounded,
            title: l.t('language'),
            subtitle: L10n.languageNames[settings.locale] ?? 'English',
            onTap: () => _pickLanguage(context),
          ),
          SectionHeader(l.t('settings_downloads')),
          SectionTile(
            icon: Icons.folder_outlined,
            title: l.t('download_folder'),
            subtitle: settings.downloadDir,
            onTap: () => _pickFolder(context),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.wifi_rounded),
            title: Text(l.t('wifi_only')),
            subtitle: Text(l.t('wifi_only_sub'), style: const TextStyle(fontSize: 12)),
            value: settings.wifiOnly,
            onChanged: settings.setWifiOnly,
          ),
          SwitchListTile(
            secondary: const Icon(Icons.high_quality_rounded),
            title: Text(l.t('highest_quality')),
            subtitle: Text(l.t('highest_quality_sub'), style: const TextStyle(fontSize: 12)),
            value: settings.highestQuality,
            onChanged: settings.setHighestQuality,
          ),
          SwitchListTile(
            secondary: const Icon(Icons.smart_display_outlined),
            title: const Text('System video surface'),
            subtitle: const Text(
              'Fixes green or blurred video on some phones. Turn off if video '
              'does not appear.',
              style: TextStyle(fontSize: 12),
            ),
            value: settings.useSurfaceView,
            onChanged: settings.setUseSurfaceView,
          ),
          SwitchListTile(
            secondary: const Icon(Icons.headphones_rounded),
            title: const Text('Background audio'),
            subtitle: const Text(
              'Keep playing audio when the screen is off',
              style: TextStyle(fontSize: 12),
            ),
            value: settings.backgroundAudio,
            onChanged: settings.setBackgroundAudio,
          ),
          SectionHeader(l.t('settings_library')),
          SectionTile(
            icon: Icons.storage_rounded,
            title: 'Storage used',
            subtitle: '${formatBytes(store.totalBytes)} · ${store.library.length} items',
          ),
          SectionTile(
            icon: Icons.delete_outline_rounded,
            title: l.t('trash'),
            subtitle: '${store.trashed.length} items',
            onTap: () => pushPage(context, const TrashPage()),
          ),
          SectionHeader('Reddit account'),
          SectionTile(
            icon: Icons.reddit_rounded,
            title: 'Reddit account',
            subtitle: account.connected
                ? (account.username == null || account.username!.isEmpty
                    ? 'Connected'
                    : 'u/${account.username}')
                : 'Connect to fetch your saved posts',
            onTap: () => pushPage(context, const RedditAccountPage()),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.autorenew_rounded),
            title: const Text('Auto-download saved media'),
            subtitle: Text(
              account.connected
                  ? 'Fetch new saved images and videos when redv opens'
                  : 'Connect Reddit first; this applies after you connect',
              style: const TextStyle(fontSize: 12),
            ),
            value: settings.autoDownloadSaved,
            onChanged: settings.setAutoDownloadSaved,
          ),
          SwitchListTile(
            secondary: const Icon(Icons.sync_rounded),
            title: const Text('Background saved sync'),
            subtitle: const Text(
              'Also sync new saved posts every 6 hours while redv is closed',
              style: TextStyle(fontSize: 12),
            ),
            value: settings.backgroundSavedSync,
            onChanged: (value) async {
              await settings.setBackgroundSavedSync(value);
              await configureBackgroundSavedSync(value);
            },
          ),
          SectionHeader('X (Twitter) account'),
          SectionTile(
            icon: Icons.alternate_email_rounded,
            title: 'X account',
            subtitle: xAccount.connected
                ? (xAccount.username == null || xAccount.username!.isEmpty
                    ? 'Connected'
                    : '@${xAccount.username}')
                : 'Connect to import media from your account',
            onTap: () => pushPage(context, const XAccountPage()),
          ),
          SectionHeader('Pinterest account'),
          SectionTile(
            icon: Icons.push_pin_rounded,
            title: 'Pinterest account',
            subtitle: pinterestAccount.connected
                ? (pinterestAccount.username == null ||
                          pinterestAccount.username!.isEmpty
                      ? 'Connected'
                      : '@${pinterestAccount.username}')
                : 'Connect to import your saved pins',
            onTap: () => pushPage(context, const PinterestAccountPage()),
          ),
          SectionHeader(l.t('settings_backup')),
          SwitchListTile(
            secondary: const Icon(Icons.cloud_upload_outlined),
            title: Text(l.t('auto_backup')),
            subtitle: Text(l.t('auto_backup_sub'), style: const TextStyle(fontSize: 12)),
            value: settings.autoBackup,
            onChanged: settings.setAutoBackup,
          ),
          SectionTile(
            icon: Icons.save_alt_rounded,
            title: l.t('backup_now'),
            subtitle: 'Export a zip with settings and media',
            onTap: () => _backup(context),
          ),
          SectionTile(
            icon: Icons.restore_rounded,
            title: l.t('restore_backup'),
            subtitle: 'Import a redv backup zip',
            onTap: () => _restore(context),
          ),
          SectionHeader(l.t('settings_privacy')),
          SectionTile(
            icon: Icons.lock_outline_rounded,
            title: 'Vault',
            subtitle: 'PIN, decoy PIN, biometrics',
            color: AppTheme.vault,
            onTap: () => showSnack(context, 'Open the Vault tab to manage it'),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.move_to_inbox_rounded),
            title: const Text('Auto-vault new media'),
            subtitle: const Text(
              'New images, GIFs and videos go straight to the Vault',
              style: TextStyle(fontSize: 12),
            ),
            value: settings.autoVaultNewMedia,
            onChanged: (value) async {
              if (value && !context.read<VaultService>().hasPin) {
                showSnack(context, 'Set a Vault PIN first, in the Vault tab.');
                return;
              }
              await settings.setAutoVaultNewMedia(value);
            },
          ),
          SectionHeader(l.t('settings_about')),
          SectionTile(
            icon: Icons.info_outline_rounded,
            title: l.t('about'),
            subtitle: '${AppConfig.appName} ${AppConfig.version} · ${AppConfig.packageId}',
            onTap: () => _about(context),
          ),
          SectionTile(
            icon: Icons.code_rounded,
            title: l.t('licenses'),
            onTap: () => showLicensePage(
              context: context,
              applicationName: AppConfig.appName,
              applicationVersion: AppConfig.version,
            ),
          ),
          SectionTile(
            icon: Icons.bug_report_outlined,
            title: 'Share diagnostics',
            subtitle: 'Export the debug log to help fix a problem',
            onTap: () => _shareDiagnostics(context),
          ),
          const SizedBox(height: 24),
          Center(
            child: Text(
              AppConfig.tagline,
              style: TextStyle(fontSize: 11, color: theme.colorScheme.onSurface.withValues(alpha: 0.35)),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _pickTheme(BuildContext context) async {
    final settings = context.read<Settings>();
    final l = L10n.of(context);
    final choice = await showModalBottomSheet<ThemeMode>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final entry in {
              ThemeMode.system: l.t('theme_system'),
              ThemeMode.light: l.t('theme_light'),
              ThemeMode.dark: l.t('theme_dark'),
            }.entries)
              ListTile(
                leading: Icon(switch (entry.key) {
                  ThemeMode.light => Icons.light_mode_outlined,
                  ThemeMode.dark => Icons.dark_mode_outlined,
                  ThemeMode.system => Icons.brightness_auto_outlined,
                }),
                title: Text(entry.value),
                trailing: settings.themeMode == entry.key ? const Icon(Icons.check_rounded) : null,
                onTap: () => Navigator.pop(context, entry.key),
              ),
          ],
        ),
      ),
    );
    if (choice != null) await settings.setTheme(choice);
  }

  Future<void> _pickLanguage(BuildContext context) async {
    final settings = context.read<Settings>();
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final entry in L10n.languageNames.entries)
              ListTile(
                title: Text(entry.value),
                trailing: settings.locale == entry.key ? const Icon(Icons.check_rounded) : null,
                onTap: () => Navigator.pop(context, entry.key),
              ),
          ],
        ),
      ),
    );
    if (choice != null) await settings.setLocale(choice);
  }

  Future<void> _pickFolder(BuildContext context) async {
    final settings = context.read<Settings>();
    final dir = await FilePicker.getDirectoryPath(dialogTitle: 'Choose download folder');
    if (dir == null || !context.mounted) return;
    try {
      await ensureDir(dir);
      final probe = File('$dir/.redv_write_test');
      await probe.writeAsString('ok');
      await probe.delete();
    } catch (_) {
      if (context.mounted) {
        showSnack(context, 'That folder is not writable. Pick a folder inside this app or use the default.');
      }
      return;
    }
    await settings.setDownloadDir(dir);
    if (context.mounted) showSnack(context, 'Download folder updated');
  }

  Future<void> _backup(BuildContext context) async {
    final dir = await FilePicker.getDirectoryPath(dialogTitle: 'Where should the backup go?');
    if (dir == null || !context.mounted) return;
    final backup = context.read<BackupService>();
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => const Center(
        child: Card(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator())),
      ),
    );
    try {
      final file = await backup.backupTo(dir);
      if (!context.mounted) return;
      Navigator.of(context).pop();
      showSnack(context, 'Backup saved: ${file.path}');
    } catch (e) {
      if (!context.mounted) return;
      Navigator.of(context).pop();
      showSnack(context, 'Backup failed: $e');
    }
  }

  Future<void> _restore(BuildContext context) async {
    final picked = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['zip']);
    final path = picked.isEmpty ? null : picked.first.path;
    if (path == null || !context.mounted) return;
    final backup = context.read<BackupService>();
    try {
      final count = await backup.restoreFrom(path);
      if (context.mounted) showSnack(context, 'Restored $count items');
    } catch (e) {
      if (context.mounted) showSnack(context, 'Restore failed: $e');
    }
  }

  Future<void> _shareDiagnostics(BuildContext context) async {
    final file = await AppLogger.export();
    if (file == null) {
      if (context.mounted) showSnack(context, 'No diagnostic log is available yet');
      return;
    }
    await SharePlus.instance.share(
      ShareParams(files: [XFile(file.path)], text: 'redv diagnostics'),
    );
  }

  Future<void> _about(BuildContext context) async {
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('redv'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Your Reddit, X and Pinterest media library.',
                style: TextStyle(fontSize: 13)),
            const SizedBox(height: 12),
            Text('Version ${AppConfig.version} · ${AppConfig.packageId}',
                style: const TextStyle(fontSize: 12)),
            const SizedBox(height: 16),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.privacy_tip_outlined),
              title: const Text('Privacy policy'),
              onTap: () => launchUrl(Uri.parse(AppConfig.privacyUrl), mode: LaunchMode.externalApplication),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.description_outlined),
              title: const Text('Terms of use'),
              onTap: () => launchUrl(Uri.parse(AppConfig.termsUrl), mode: LaunchMode.externalApplication),
            ),
            const Text(
              'redv is an independent, from-scratch client. It is not affiliated with Reddit, X or Pinterest.',
              style: TextStyle(fontSize: 11, height: 1.4),
            ),
          ],
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))],
      ),
    );
  }
}
