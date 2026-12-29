import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../app.dart';
import '../data/settings.dart';
import '../reddit/reddit_account.dart';
import '../reddit/saved_auto_sync.dart';
import '../services/download_service.dart';
import 'reddit_login_page.dart';

class RedditAccountPage extends StatefulWidget {
  const RedditAccountPage({super.key});

  @override
  State<RedditAccountPage> createState() => _RedditAccountPageState();
}

class _RedditAccountPageState extends State<RedditAccountPage> {
  Future<void> _sync() async {
    final account = context.read<RedditAccount>();
    if (account.syncing) return;
    final downloads = context.read<DownloadService>();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Fetch saved posts?'),
        content: const Text(
          'redv will read every saved post on your Reddit account and queue the '
          'media it finds (images, galleries and videos). Posts without media are '
          'skipped, and anything already downloaded is not queued again.\n\n'
          'Large accounts can take a while and use a lot of data.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Start'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final progress = ValueNotifier<String>('Reading saved posts…');
    BuildContext? dialogContext;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        dialogContext = context;
        return PopScope(
          canPop: false,
          child: AlertDialog(
            title: const Text('Syncing saved posts'),
            content: ValueListenableBuilder<String>(
              valueListenable: progress,
              builder: (context, value, _) => Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const LinearProgressIndicator(),
                  const SizedBox(height: 16),
                  Text(value, style: const TextStyle(fontSize: 13)),
                ],
              ),
            ),
          ),
        );
      },
    );

    try {
      final report = await account.syncSaved(
        enqueue: (url, title) async {
          await downloads.enqueue(url, title: title);
        },
        isKnown: downloads.isKnown,
        onProgress: (scanned, queued) {
          progress.value =
              'Scanned $scanned saved posts\nQueued $queued media downloads';
        },
      );
      if (dialogContext != null && dialogContext!.mounted) {
        Navigator.of(dialogContext!).pop();
      }
      if (!mounted) return;
      showSnack(
        context,
        'Saved posts: ${report.scanned} scanned, ${report.queued} queued, '
        '${report.skipped} skipped, ${report.unavailable} unavailable',
      );
    } catch (e) {
      if (dialogContext != null && dialogContext!.mounted) {
        Navigator.of(dialogContext!).pop();
      }
      if (!mounted) return;
      showSnack(context, 'Could not sync saved posts: $e');
    }
  }

  Future<void> _disconnect() async {
    await context.read<RedditAccount>().disconnect();
    try {
      await WebViewCookieManager().clearCookies();
    } catch (_) {}
    if (mounted) showSnack(context, 'Reddit disconnected');
  }

  String _autoStatus(BuildContext context, SavedAutoSync auto) {
    if (auto.checking) return 'Checking your saved posts…';
    final error = auto.lastError;
    if (error != null) return 'Last check failed: $error';
    final last = auto.lastCheck;
    if (last == null) return 'Waiting for the first automatic check.';
    final time = TimeOfDay.fromDateTime(last).format(context);
    return 'Last check $time: ${auto.lastScanned} scanned, '
        '${auto.lastQueued} queued, ${auto.lastSkipped} skipped, '
        '${auto.lastUnavailable} unavailable.';
  }

  @override
  Widget build(BuildContext context) {
    final account = context.watch<RedditAccount>();
    final settings = context.watch<Settings>();
    final auto = context.watch<SavedAutoSync>();
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(title: const Text('Reddit account')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 40),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 26,
                  backgroundColor: theme.colorScheme.primaryContainer,
                  child: Icon(
                    Icons.reddit_rounded,
                    color: theme.colorScheme.onPrimaryContainer,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        account.connected
                            ? (account.username == null ||
                                      account.username!.isEmpty
                                  ? 'Reddit connected'
                                  : 'u/${account.username}')
                            : 'Not connected',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        account.connected
                            ? 'Session stored on this device'
                            : 'Connect to fetch your saved posts',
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
              ],
            ),
          ),
          if (!account.connected)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  FilledButton.icon(
                    onPressed: () async {
                      await pushPage(context, const RedditLoginPage());
                    },
                    icon: const Icon(Icons.login_rounded),
                    label: const Text('Connect Reddit'),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Reddit is opened inside redv so you can sign in with your normal '
                    'account. Android blocks apps from reading Chrome\'s cookies, so '
                    'this one-time login is the only way to use your session.\n\n'
                    'redv stores the session cookie encrypted on this device and only '
                    'uses it to read your saved posts. It never posts, votes or changes '
                    'anything on your account.',
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.5,
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
                    ),
                  ),
                ],
              ),
            )
          else ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  FilledButton.icon(
                    onPressed: account.syncing ? null : _sync,
                    icon: account.syncing
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.sync_rounded),
                    label: Text(
                      account.syncing ? 'Syncing…' : 'Fetch all saved posts',
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Every saved image, gallery and video is added to the download '
                    'queue and then to your library. Media you already have is skipped, '
                    'so you can run this again whenever you save something new.',
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.5,
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 32),
            SwitchListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 20),
              secondary: const Icon(Icons.autorenew_rounded),
              title: const Text('Auto-download new saved media'),
              subtitle: const Text(
                'Checks your newest saved posts when redv opens and every 30 '
                'minutes while it is open, then catches up older saved pages '
                'until your whole history is covered. Media already downloaded '
                'or queued is skipped, so files are never overwritten.',
                style: TextStyle(fontSize: 12),
              ),
              value: settings.autoDownloadSaved,
              onChanged: settings.setAutoDownloadSaved,
            ),
            if (settings.autoDownloadSaved)
              Padding(
                padding: const EdgeInsets.fromLTRB(72, 0, 20, 8),
                child: Text(
                  _autoStatus(context, auto),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: auto.lastError == null
                        ? theme.colorScheme.onSurface.withValues(alpha: 0.6)
                        : theme.colorScheme.error,
                  ),
                ),
              ),
            const Divider(height: 32),
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 8, 20, 8),
              child: Text(
                'Connected accounts',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            for (final info in account.accounts)
              ListTile(
                leading: CircleAvatar(
                  radius: 16,
                  child: Icon(
                    info.active
                        ? Icons.check_rounded
                        : Icons.person_outline_rounded,
                    size: 16,
                  ),
                ),
                title: Text(
                  info.username == null || info.username!.isEmpty
                      ? info.id
                      : 'u/${info.username}',
                ),
                subtitle: Text(
                  info.active ? 'Active account' : 'Tap to switch',
                ),
                selected: info.active,
                onTap: info.active
                    ? null
                    : () => account.switchAccount(info.id),
                trailing: IconButton(
                  icon: const Icon(Icons.close_rounded),
                  tooltip: 'Remove account',
                  onPressed: () => account.removeAccount(info.id),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
              child: OutlinedButton.icon(
                onPressed: () async {
                  await pushPage(context, const RedditLoginPage());
                },
                icon: const Icon(Icons.add_rounded),
                label: const Text('Add another account'),
              ),
            ),
            const Divider(height: 32),
            ListTile(
              leading: const Icon(Icons.logout_rounded),
              title: const Text('Disconnect Reddit'),
              subtitle: const Text(
                'Removes the active saved session from this device',
              ),
              onTap: _disconnect,
            ),
          ],
        ],
      ),
    );
  }
}
