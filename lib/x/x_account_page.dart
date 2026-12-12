import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app.dart';
import 'x_account.dart';
import 'x_client.dart';
import 'x_cookies.dart';
import 'x_history.dart';
import 'x_history_page.dart';
import 'x_login_page.dart';
import 'x_sync_page.dart';

class XAccountPage extends StatelessWidget {
  const XAccountPage({super.key});

  Future<void> _connect(BuildContext context) async {
    final ok = await pushPage<bool>(context, const XLoginPage());
    if (ok == true && context.mounted) {
      showSnack(context, 'X connected');
    }
  }

  Future<void> _editUsername(BuildContext context) async {
    final account = context.read<XAccount>();
    final controller = TextEditingController(text: account.username ?? '');
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Your X username'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            prefixText: '@',
            hintText: 'username',
          ),
          textInputAction: TextInputAction.done,
          onSubmitted: (value) => Navigator.pop(context, value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (value == null || !context.mounted) return;
    final cleaned = XAccount.normalizeUsername(value);
    if (cleaned.isEmpty) {
      showSnack(context, 'Enter a valid X username.');
      return;
    }
    await account.setUsername(cleaned);
    if (context.mounted) showSnack(context, 'Username saved');
  }

  Future<void> _openSource(BuildContext context, XSyncSource source) async {
    final account = context.read<XAccount>();
    if (!account.connected) {
      await _connect(context);
      return;
    }
    if (source.needsUsername &&
        XAccount.normalizeUsername(account.username).isEmpty) {
      await _editUsername(context);
      return;
    }
    if (!context.mounted) return;
    await pushPage(context, XSyncPage(source: source));
  }

  Future<void> _disconnect(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Disconnect X?'),
        content: const Text(
          'The saved X session is removed from this device. Downloaded files '
          'and the X import history stay in redv.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Disconnect'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    await context.read<XAccount>().disconnect();
    await XCookies.clearWebView();
    if (context.mounted) showSnack(context, 'X disconnected');
  }

  @override
  Widget build(BuildContext context) {
    final account = context.watch<XAccount>();
    final history = context.watch<XHistoryStore>();
    final theme = Theme.of(context);
    final name = XAccount.normalizeUsername(account.username);

    return Scaffold(
      appBar: AppBar(title: const Text('X account')),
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
                    Icons.alternate_email_rounded,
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
                            ? (name.isEmpty ? 'X connected' : '@$name')
                            : 'Not connected',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        account.connected
                            ? 'Session stored on this device'
                            : 'Connect to import media from X',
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
                if (account.connected)
                  IconButton(
                    tooltip: 'Change username',
                    onPressed: () => _editUsername(context),
                    icon: const Icon(Icons.edit_rounded),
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
                    onPressed: () => _connect(context),
                    icon: const Icon(Icons.login_rounded),
                    label: const Text('Connect X'),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'X opens inside redv so you can sign in with your normal '
                    'account. Android blocks apps from reading Chrome\'s cookies, '
                    'so this one-time login is how redv reads the media pages you '
                    'choose.\n\n'
                    'The session is encrypted on this device. redv only reads your '
                    'posts, likes and bookmarks. It never posts, likes or changes '
                    'anything on your account.',
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.5,
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
                    ),
                  ),
                  const Divider(height: 30),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.history_rounded),
                    title: const Text('X import history'),
                    subtitle: Text(
                      history.count == 0
                          ? 'No imports yet'
                          : '${history.count} media from ${history.tweetCount} posts',
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => pushPage(context, const XHistoryPage()),
                  ),
                ],
              ),
            )
          else ...[
            if (name.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.tertiaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.info_outline_rounded,
                        color: theme.colorScheme.onTertiaryContainer,
                      ),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Text(
                          'Add your X username to import your own media and likes.',
                          style: TextStyle(fontSize: 12, height: 1.4),
                        ),
                      ),
                      TextButton(
                        onPressed: () => _editUsername(context),
                        child: const Text('Add'),
                      ),
                    ],
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
              child: Text(
                'Import media',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            _SourceTile(
              icon: Icons.perm_media_rounded,
              source: XSyncSource.media,
              enabled: name.isNotEmpty,
              onTap: () => _openSource(context, XSyncSource.media),
            ),
            _SourceTile(
              icon: Icons.favorite_border_rounded,
              source: XSyncSource.likes,
              enabled: name.isNotEmpty,
              onTap: () => _openSource(context, XSyncSource.likes),
            ),
            _SourceTile(
              icon: Icons.bookmark_border_rounded,
              source: XSyncSource.bookmarks,
              enabled: true,
              onTap: () => _openSource(context, XSyncSource.bookmarks),
            ),
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                'Each import opens the page in a private WebView, scrolls to the '
                'end and queues every photo, GIF and video it finds. Posts already '
                'in your X history are skipped, so you can run it again later. '
                'Media from protected accounts, or posts deleted from X, may not '
                'be available to the resolver.',
                style: TextStyle(
                  fontSize: 12,
                  height: 1.5,
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.65),
                ),
              ),
            ),
            const Divider(height: 30),
            ListTile(
              leading: const Icon(Icons.history_rounded),
              title: const Text('X import history'),
              subtitle: Text(
                history.count == 0
                    ? 'No imports yet'
                    : '${history.count} media from ${history.tweetCount} posts',
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => pushPage(context, const XHistoryPage()),
            ),
            const Divider(height: 30),
            ListTile(
              leading: const Icon(Icons.logout_rounded),
              title: const Text('Disconnect X'),
              subtitle: const Text(
                'Removes the saved X session from this device',
              ),
              onTap: () => _disconnect(context),
            ),
          ],
        ],
      ),
    );
  }
}

class _SourceTile extends StatelessWidget {
  const _SourceTile({
    required this.icon,
    required this.source,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final XSyncSource source;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ListTile(
      enabled: enabled,
      leading: Icon(icon, color: enabled ? colors.primary : colors.outline),
      title: Text(source.label),
      subtitle: Text(
        enabled ? source.description : 'Add your X username first',
        style: const TextStyle(fontSize: 12),
      ),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: onTap,
    );
  }
}
