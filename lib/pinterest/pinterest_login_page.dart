import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../app.dart';
import '../core/config.dart';
import 'pinterest_account.dart';
import 'pinterest_cookies.dart';

/// Pinterest's own login flow inside a WebView.
///
/// Android does not let apps read Chrome's cookie jar, so the session has to be
/// captured here once. redv stores the cookie jar encrypted on the device and
/// uses it only to open the account's saved-pins page.
class PinterestLoginPage extends StatefulWidget {
  const PinterestLoginPage({super.key});

  @override
  State<PinterestLoginPage> createState() => _PinterestLoginPageState();
}

class _PinterestLoginPageState extends State<PinterestLoginPage> {
  late final WebViewController _controller;
  bool _checking = false;
  int _progress = 0;

  static const _usernameJs = r'''
    (() => {
      const links = document.querySelectorAll('a[href*="/_saved"]');
      for (const link of links) {
        const href = link.getAttribute('href') || '';
        const match = /^\/([A-Za-z0-9_.]+)\/_saved/.exec(href);
        if (match) return match[1];
      }
      const profile = document.querySelector('a[href^="/"][aria-label*="profile" i]');
      if (profile) {
        const name = (profile.getAttribute('href') || '').replace(/^\//, '').split('/')[0];
        if (name) return name;
      }
      const path = /^\/([A-Za-z0-9_.]+)\/?$/.exec(location.pathname);
      return path ? path[1] : '';
    })()
  ''';

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(AppConfig.userAgent)
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (value) {
            if (mounted) setState(() => _progress = value);
          },
        ),
      )
      ..loadRequest(Uri.parse(PinterestCookies.loginUrl));
  }

  Future<String?> _readUsername() async {
    try {
      final value = await _controller.runJavaScriptReturningResult(_usernameJs);
      var name = value.toString();
      if (name.startsWith('"') && name.endsWith('"')) {
        try {
          final decoded = jsonDecode(name);
          if (decoded is String) name = decoded;
        } catch (_) {}
      }
      final cleaned = PinterestAccount.normalizeUsername(name);
      return cleaned.isEmpty ? null : cleaned;
    } catch (_) {
      return null;
    }
  }

  Future<void> _finish() async {
    if (_checking) return;
    setState(() => _checking = true);
    final account = context.read<PinterestAccount>();
    try {
      final cookies = await PinterestCookies.readFromWebView();
      if (!PinterestCookies.hasAuthCookie(cookies)) {
        if (mounted) {
          showSnack(
            context,
            'Log in to Pinterest first, then tap "I have logged in".',
          );
        }
        return;
      }
      final username = await _readUsername();
      await account.connect(
        PinterestCookies.encode(cookies),
        username: username,
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted)
        showSnack(context, 'Could not read the Pinterest session: $e');
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Connect Pinterest'),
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
                    'Log in to Pinterest here. redv keeps the session encrypted '
                    'on this device and only reads the saved pins you choose to '
                    'import.',
                    style: TextStyle(
                      fontSize: 11,
                      height: 1.4,
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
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
