import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../app.dart';
import '../reddit/reddit_account.dart';

/// Reddit's own login page inside a WebView.
///
/// Android sandboxes browser cookies, so an app cannot borrow Chrome's
/// session. Logging in here once gives redv a session cookie that it stores
/// encrypted on the device and uses only to read your saved posts.
class RedditLoginPage extends StatefulWidget {
  const RedditLoginPage({super.key});

  @override
  State<RedditLoginPage> createState() => _RedditLoginPageState();
}

class _RedditLoginPageState extends State<RedditLoginPage> {
  late final WebViewController _controller;
  bool _checking = false;
  int _progress = 0;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(
        'Mozilla/5.0 (Linux; Android 13; Pixel 7) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/122.0.0.0 Mobile Safari/537.36',
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (value) {
            if (mounted) setState(() => _progress = value);
          },
        ),
      )
      ..loadRequest(Uri.parse('https://www.reddit.com/login/'));
  }

  Future<void> _finish() async {
    if (_checking) return;
    setState(() => _checking = true);
    try {
      final cookies = await WebViewCookieManager().getCookies(
        domain: Uri.parse('https://www.reddit.com'),
      );
      final session = cookies.where((c) => c.name == 'reddit_session').toList();
      if (session.isEmpty) {
        if (mounted) {
          showSnack(
            context,
            'Log in to Reddit first, then tap "I have logged in".',
          );
        }
        return;
      }
      final jar = cookies.map((c) => '${c.name}=${c.value}').join('; ');
      await context.read<RedditAccount>().connect(jar);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) showSnack(context, 'Could not read the Reddit session: $e');
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Connect Reddit'),
        actions: [
          TextButton(
            onPressed: _checking ? null : _finish,
            child: const Text('Done'),
          ),
        ],
      ),
      body: Column(
        children: [
          if (_progress > 0 && _progress < 100)
            LinearProgressIndicator(value: _progress / 100),
          Expanded(child: WebViewWidget(controller: _controller)),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Android does not let apps read Chrome\'s cookies. '
                    'Log in here once and redv keeps the session encrypted on this device.',
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.4,
                      color: Theme.of(
                        context,
                      ).colorScheme.onSurface.withValues(alpha: 0.6),
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _checking ? null : _finish,
                      icon: _checking
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.check_rounded),
                      label: Text(_checking ? 'Checking…' : 'I have logged in'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
