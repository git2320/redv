import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app.dart';
import 'pinterest_account.dart';
import 'pinterest_client.dart';
import 'pinterest_cookies.dart';
import 'pinterest_history.dart';
import 'pinterest_history_page.dart';
import 'pinterest_login_page.dart';
import 'pinterest_sync_page.dart';

class PinterestAccountPage extends StatelessWidget {
  const PinterestAccountPage({super.key});

  Future<void> _connect(BuildContext context) async {
    final ok = await pushPage<bool>(context, const PinterestLoginPage());
    if (ok == true && context.mounted) {
      showSnack(context, 'Pinterest connected');
    }
  }

  Future<void> _editUsername(BuildContext context) async {
    final account = context.read<PinterestAccount>();
    final controller = TextEditingController(text: account.username ?? '');
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Your Pinterest username'),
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
    final cleaned = PinterestAccount.normalizeUsername(value);
    if (cleaned.isEmpty) {
      showSnack(context, 'Enter a valid Pinterest username.');
      return;
    }
    await account.setUsername(cleaned);
    if (context.mounted) showSnack(context, 'Username saved');
  }

  Future<void> _openSaved(BuildContext context) async {
    final account = context.read<PinterestAccount>();
    if (!account.connected) {
      await _connect(context);
      return;
    }
    if (PinterestClient.savedUrlFor(account.username) == null) {
      await _editUsername(context);
      return;
    }
    if (!context.mounted) return;
    await pushPage(context, const PinterestSyncPage());
  }

  /// Opens the import page and immediately walks every saved board, so a
  /// single tap downloads all saved pins, including private and secret ones.
  Future<void> _downloadAllSaved(BuildContext context) async {
    final account = context.read<PinterestAccount>();
    if (!account.connected) {
      await _connect(context);
      return;
    }
    if (PinterestClient.savedUrlFor(account.username) == null) {
      await _editUsername(context);
      return;
    }
    if (!context.mounted) return;
    await pushPage(context, const PinterestSyncPage(autoStartAll: true));
  }

  Future<void> _disconnect(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Disconnect Pinterest?'),
        content: const Text(
          'The saved Pinterest session is removed from this device. Downloaded '
          'files and the Pinterest import history stay in redv.',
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
    await context.read<PinterestAccount>().disconnect();
    await PinterestCookies.clearWebView();
    if (context.mounted) showSnack(context, 'Pinterest disconnected');
  }

  @override
  Widget build(BuildContext context) {
    final account = context.watch<PinterestAccount>();
    final history = context.watch<PinterestHistoryStore>();
    final theme = Theme.of(context);
    final name = PinterestAccount.normalizeUsername(account.username);

    return Scaffold(
      appBar: AppBar(title: const Text('Pinterest account')),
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
                    Icons.push_pin_rounded,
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
                            ? (name.isEmpty ? 'Pinterest connected' : '@$name')
                            : 'Not connected',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        account.connected
                            ? 'Session stored on this device'
                            : 'Connect to import your saved pins',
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
                    label: const Text('Connect Pinterest'),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Pinterest opens inside redv so you can sign in with your '
                    'normal account. Android blocks apps from reading Chrome\'s '
                    'cookies, so this one-time login is how redv reads your '
                    'saved pins.\n\n'
                    'The session is encrypted on this device. redv only reads '
                    'your saved pins. It never saves, edits or removes anything '
                    'on your account.',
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
                    title: const Text('Pinterest import history'),
                    subtitle: Text(
                      history.count == 0
                          ? 'No imports yet'
                          : '${history.count} media from ${history.pinCount} pins',
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () =>
                        pushPage(context, const PinterestHistoryPage()),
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
                          'Add your Pinterest username to import your saved pins.',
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
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
              child: FilledButton.icon(
                onPressed: () => _downloadAllSaved(context),
                icon: const Icon(Icons.download_for_offline_rounded),
                label: const Text('Download all saved pins'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
              child: Text(
                'One tap: imports every pin on all of your saved boards, '
                'including private and secret boards.',
                style: TextStyle(
                  fontSize: 12,
                  height: 1.4,
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.65),
                ),
              ),
            ),
            ListTile(
              enabled: name.isNotEmpty,
              leading: Icon(
                Icons.push_pin_rounded,
                color: name.isEmpty
                    ? theme.colorScheme.outline
                    : theme.colorScheme.primary,
              ),
              title: const Text('Saved pins'),
              subtitle: Text(
                name.isEmpty
                    ? 'Add your Pinterest username first'
                    : 'Open the saved-pins page and pick one board.',
                style: const TextStyle(fontSize: 12),
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => _openSaved(context),
            ),
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                'The import opens your saved-pins page in a private WebView, '
                'scrolls to the end and queues every image and video it finds. '
                'Pins already in your Pinterest history are skipped, so you can '
                'run it again later without downloading anything twice.',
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
              title: const Text('Pinterest import history'),
              subtitle: Text(
                history.count == 0
                    ? 'No imports yet'
                    : '${history.count} media from ${history.pinCount} pins',
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => pushPage(context, const PinterestHistoryPage()),
            ),
            const Divider(height: 30),
            ListTile(
              leading: const Icon(Icons.logout_rounded),
              title: const Text('Disconnect Pinterest'),
              subtitle: const Text(
                'Removes the saved Pinterest session from this device',
              ),
              onTap: () => _disconnect(context),
            ),
          ],
        ],
      ),
    );
  }
}
