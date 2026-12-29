import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../app.dart';
import '../core/config.dart';
import '../data/media_store.dart';
import '../services/download_service.dart';
import 'x_account.dart';
import 'x_client.dart';
import 'x_cookies.dart';
import 'x_history.dart';
import 'x_history_page.dart';
import 'x_login_page.dart';

/// Opens one X page inside a cookie-backed WebView, scrolls through it and
/// imports the media from every post it finds.
///
/// X renders its timelines with JavaScript and virtualises long lists, so the
/// page is scrolled in small steps while new post links are collected. Each
/// post is then resolved through X's public syndication endpoint, which gives
/// the direct photo, GIF and MP4 URLs that the normal download queue uses.
class XSyncPage extends StatefulWidget {
  const XSyncPage({super.key, required this.source});

  final XSyncSource source;

  @override
  State<XSyncPage> createState() => _XSyncPageState();
}

class _XSyncPageState extends State<XSyncPage> {
  late final WebViewController _controller;

  final Map<String, String> _tweets = {};
  bool _started = false;
  bool _collecting = false;
  bool _importing = false;
  bool _done = false;
  bool _stopCollecting = false;
  bool _stopImporting = false;

  String _status = 'Opening X…';
  String? _fatal;
  double? _progress;
  int _found = 0;
  int _queuedPosts = 0;
  int _queuedMedia = 0;
  int _skipped = 0;
  int _failed = 0;

  static const _collectJs = r'''
    (() => {
      const out = {};
      const add = (href) => {
        const match = /^\/([A-Za-z0-9_]{1,15})\/status\/(\d+)/.exec(href || '');
        if (!match) return;
        if (!out[match[2]]) out[match[2]] = match[1];
      };
      const articles = document.querySelectorAll('article[data-testid="tweet"]');
      const scope = articles.length ? articles : document.querySelectorAll('article');
      if (scope.length) {
        for (const article of scope) {
          for (const link of article.querySelectorAll('a[href*="/status/"]')) {
            if (link.closest('[data-testid="quoteTweet"]')) continue;
            add(link.getAttribute('href'));
            break;
          }
        }
      } else {
        for (const link of document.querySelectorAll('a[href*="/status/"]')) {
          add(link.getAttribute('href'));
        }
      }
      const profile = document.querySelector('a[data-testid="AppTabBar_Profile_Link"]');
      const body = (document.body && document.body.innerText) || '';
      return JSON.stringify({
        path: location.pathname || '',
        user: profile ? (profile.getAttribute('href') || '').replace(/^\//, '') : '',
        ids: out,
        text: body.slice(0, 500),
        atBottom: Math.ceil(window.scrollY + window.innerHeight) >=
          (document.documentElement.scrollHeight - 2)
      });
    })()
  ''';

  static const _scrollJs = r'''
    (() => {
      const step = Math.max(window.innerHeight * 0.82, 480);
      const before = window.scrollY || 0;
      window.scrollBy(0, step);
      if (Math.abs((window.scrollY || 0) - before) < 2) {
        const scroller = document.scrollingElement || document.documentElement;
        scroller.scrollTop = scroller.scrollTop + step;
      }
    })()
  ''';

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(AppConfig.userAgent)
      ..setNavigationDelegate(
        NavigationDelegate(onPageFinished: (_) => unawaited(_maybeStart())),
      );

    final account = context.read<XAccount>();
    if (!account.connected) {
      _fatal = 'Connect an X account in Settings first.';
    } else if (_urlFor(account.username) == null) {
      _fatal = 'Add your X username first, then try again.';
    } else {
      unawaited(_load(account.cookie ?? ''));
    }
  }

  String? _urlFor(String? username) {
    final name = XAccount.normalizeUsername(username);
    return switch (widget.source) {
      XSyncSource.media => name.isEmpty ? null : 'https://x.com/$name/media',
      XSyncSource.likes => name.isEmpty ? null : 'https://x.com/$name/likes',
      XSyncSource.bookmarks => 'https://x.com/i/bookmarks',
    };
  }

  Future<void> _load(String cookie) async {
    final url = _urlFor(context.read<XAccount>().username);
    if (url == null) {
      if (mounted) {
        setState(() {
          _fatal = 'Add your X username first, then try again.';
        });
      }
      return;
    }
    final hasSession = await XCookies.hasSession();
    if (!hasSession) {
      await XCookies.apply(cookie);
    }
    if (!mounted) return;
    await _controller.loadRequest(Uri.parse(url));
  }

  Future<void> _maybeStart() async {
    if (_started || !mounted) return;
    try {
      final current = await _controller.currentUrl() ?? '';
      final path = Uri.tryParse(current)?.path ?? '';
      if (_isLoginPath(path)) {
        _fail(
          'Your X session expired. Reconnect your X account and try again.',
        );
        return;
      }
    } catch (_) {}
    _started = true;
    await Future<void>.delayed(const Duration(milliseconds: 1400));
    if (!mounted) return;
    unawaited(_collect());
  }

  static bool _isLoginPath(String path) =>
      path.contains('/i/flow/login') || path == '/login';

  void _fail(String message) {
    if (!mounted) return;
    setState(() {
      _fatal = message;
      _collecting = false;
      _importing = false;
    });
  }

  Future<Map<String, dynamic>?> _readDom() async {
    Object? value = await _controller.runJavaScriptReturningResult(_collectJs);
    for (var i = 0; i < 3; i++) {
      if (value is! String) break;
      final text = value.trim();
      if (text.isEmpty) return null;
      try {
        value = jsonDecode(text);
      } catch (_) {
        return null;
      }
    }
    if (value is Map) return Map<String, dynamic>.from(value);
    return null;
  }

  Future<void> _collect() async {
    if (!mounted) return;
    setState(() {
      _collecting = true;
      _status = 'Reading posts…';
    });

    var idle = 0;
    const maxRounds = 900;
    for (var round = 0; round < maxRounds; round++) {
      if (!mounted || _stopCollecting) break;

      Map<String, dynamic>? data;
      try {
        data = await _readDom();
      } catch (_) {
        data = null;
      }

      if (data != null) {
        final path = data['path']?.toString() ?? '';
        if (_isLoginPath(path)) {
          _fail(
            'Your X session expired. Reconnect your X account and try again.',
          );
          return;
        }

        var added = 0;
        final ids = data['ids'];
        if (ids is Map) {
          for (final entry in ids.entries) {
            final id = entry.key.toString();
            if (!RegExp(r'^\d{5,25}$').hasMatch(id)) continue;
            if (_tweets.containsKey(id)) continue;
            _tweets[id] = entry.value.toString();
            added++;
          }
        }
        if (added > 0) {
          idle = 0;
        } else {
          idle++;
        }
        _found = _tweets.length;
        final atBottom = data['atBottom'] == true;
        if (mounted) {
          setState(() {
            _status = _found == 0
                ? 'Reading posts…'
                : 'Collected $_found post${_found == 1 ? '' : 's'} · scrolling…';
          });
        }
        if (atBottom && idle >= 6) break;
      } else {
        idle++;
      }

      if (!mounted || _stopCollecting) break;
      try {
        await _controller.runJavaScript(_scrollJs);
      } catch (_) {}
      await Future<void>.delayed(const Duration(milliseconds: 780));
    }

    if (!mounted) return;
    setState(() => _collecting = false);
    if (_tweets.isEmpty) {
      setState(() {
        _done = true;
        _status = _stopCollecting
            ? 'Stopped before any posts were found.'
            : 'No posts were found on this page.';
      });
      return;
    }
    await _import();
  }

  Future<void> _import() async {
    setState(() {
      _importing = true;
      _progress = 0;
      _status = 'Resolving ${_tweets.length} posts…';
    });

    final client = context.read<XClient>();
    final history = context.read<XHistoryStore>();
    final downloads = context.read<DownloadService>();
    final library = context.read<MediaStore>();
    final account = context.read<XAccount>();
    final accountName = account.username;
    final ids = _tweets.keys.toList(growable: false);

    for (var i = 0; i < ids.length; i++) {
      if (!mounted || _stopImporting) break;
      final id = ids[i];
      if (history.hasSeen(id) || history.hasTweet(id)) {
        _skipped++;
      } else {
        try {
          final post = await client.fetchTweet(id);
          if (post.media.isEmpty) {
            await history.markSeen(
              id,
              source: widget.source.path,
              account: accountName,
            );
            _skipped++;
          } else {
            final inLibrary = library.all.any(
              (item) => XClient.isSamePost(item.sourceUrl ?? '', post.url),
            );
            final known = inLibrary || downloads.isKnown(post.url);
            var allKnown = post.media.isNotEmpty;
            final mediaSaved = <String, bool>{};
            for (final media in post.media) {
              final saved =
                  downloads.knowsMedia(media.url) ||
                  history.hasMediaUrl(media.url);
              mediaSaved[media.url] = saved;
              if (!saved) allKnown = false;
            }
            // A post whose media is already saved under another post does not
            // need a second queue entry.
            if (!known && !allKnown) {
              await downloads.enqueue(post.url, title: post.title);
              _queuedPosts++;
            }
            final stamp = DateTime.now().millisecondsSinceEpoch;
            final rows = <XHistoryItem>[];
            for (var index = 0; index < post.media.length; index++) {
              final media = post.media[index];
              rows.add(
                XHistoryItem(
                  tweetId: id,
                  source: widget.source.path,
                  author: post.author,
                  title: post.title,
                  tweetUrl: post.url,
                  mediaUrl: media.url,
                  thumbUrl: media.thumbUrl,
                  kind: media.kind,
                  status: (known || mediaSaved[media.url] == true)
                      ? 'saved'
                      : 'queued',
                  account: accountName,
                  createdAt: stamp + index,
                ),
              );
            }
            _queuedMedia += await history.addAll(
              rows,
              tweetId: id,
              source: widget.source.path,
              account: accountName,
            );
          }
        } on XException catch (e) {
          _failed++;
          if (e.code == 404) {
            await history.markSeen(
              id,
              source: widget.source.path,
              account: accountName,
            );
          }
        } catch (_) {
          _failed++;
        }
      }

      if (mounted) {
        setState(() {
          _progress = (i + 1) / ids.length;
          _status =
              'Checked ${i + 1} of ${ids.length} posts · '
              '$_queuedMedia media';
        });
      }
      await Future<void>.delayed(const Duration(milliseconds: 220));
    }

    if (!mounted) return;
    setState(() {
      _importing = false;
      _done = true;
      _progress = 1;
      _status = _stopImporting
          ? 'Stopped after checking ${_skipped + _queuedPosts + _failed} posts.'
          : 'Finished.';
    });
  }

  void _stop() {
    if (_collecting) {
      setState(() {
        _stopCollecting = true;
        _status = 'Finishing the scan…';
      });
    } else if (_importing) {
      setState(() {
        _stopImporting = true;
        _status = 'Stopping the import…';
      });
    }
  }

  Future<void> _reconnect() async {
    final ok = await pushPage<bool>(context, const XLoginPage());
    if (ok != true || !mounted) return;
    _resetForReload();
    await _load(context.read<XAccount>().cookie ?? '');
  }

  Future<void> _setUsername() async {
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
    if (value == null || !mounted) return;
    final cleaned = XAccount.normalizeUsername(value);
    if (cleaned.isEmpty) {
      if (mounted) showSnack(context, 'Enter a valid X username.');
      return;
    }
    await account.setUsername(cleaned);
    if (!mounted) return;
    _resetForReload();
    await _load(account.cookie ?? '');
  }

  void _resetForReload() {
    setState(() {
      _fatal = null;
      _done = false;
      _started = false;
      _collecting = false;
      _importing = false;
      _stopCollecting = false;
      _stopImporting = false;
      _progress = null;
      _tweets.clear();
      _found = 0;
      _queuedPosts = 0;
      _queuedMedia = 0;
      _skipped = 0;
      _failed = 0;
      _status = 'Opening X…';
    });
  }

  Widget _summary(ColorScheme colors) {
    final body = _tweets.isEmpty
        ? _status
        : '${_tweets.length} posts scanned\n'
              '$_queuedMedia media found from $_queuedPosts new posts\n'
              '$_skipped already imported or without media\n'
              '$_failed could not be resolved';
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 36, 24, 24),
      children: [
        Icon(
          _failed == 0 ? Icons.check_circle_rounded : Icons.info_rounded,
          size: 56,
          color: _failed == 0 ? colors.primary : colors.tertiary,
        ),
        const SizedBox(height: 16),
        Text(
          _failed == 0 ? 'X import finished' : 'X import finished with errors',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 12),
        Text(
          body,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 13,
            height: 1.5,
            color: colors.onSurface.withValues(alpha: 0.7),
          ),
        ),
        const SizedBox(height: 28),
        FilledButton.icon(
          onPressed: () => pushPage(context, const XHistoryPage()),
          icon: const Icon(Icons.history_rounded),
          label: const Text('View X import history'),
        ),
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Done'),
        ),
      ],
    );
  }

  Widget _errorView(ColorScheme colors) {
    final account = context.read<XAccount>();
    final needsUsername =
        account.connected && _urlFor(account.username) == null;
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 48, 24, 24),
      children: [
        Icon(Icons.link_off_rounded, size: 56, color: colors.error),
        const SizedBox(height: 16),
        Text(
          _fatal ?? 'Something went wrong.',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 15, height: 1.5),
        ),
        const SizedBox(height: 24),
        if (needsUsername)
          FilledButton.icon(
            onPressed: _setUsername,
            icon: const Icon(Icons.alternate_email_rounded),
            label: const Text('Add X username'),
          )
        else
          FilledButton.icon(
            onPressed: _reconnect,
            icon: const Icon(Icons.login_rounded),
            label: const Text('Reconnect X'),
          ),
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final busy = _collecting || _importing;
    return Scaffold(
      appBar: AppBar(
        title: Text('Import ${widget.source.label.toLowerCase()}'),
        actions: [
          if (busy) TextButton(onPressed: _stop, child: const Text('Stop')),
        ],
      ),
      body: Column(
        children: [
          if (busy)
            LinearProgressIndicator(value: _importing ? _progress : null),
          Expanded(
            child: _fatal != null
                ? _errorView(colors)
                : _done
                ? _summary(colors)
                : WebViewWidget(controller: _controller),
          ),
          if (!_done && _fatal == null)
            SafeArea(
              top: false,
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 14),
                decoration: BoxDecoration(
                  color: colors.surfaceContainerHighest,
                  border: Border(
                    top: BorderSide(
                      color: colors.outlineVariant.withValues(alpha: 0.4),
                    ),
                  ),
                ),
                child: Row(
                  children: [
                    if (busy)
                      const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    else
                      Icon(
                        Icons.open_in_browser_rounded,
                        size: 18,
                        color: colors.onSurfaceVariant,
                      ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _status,
                        style: const TextStyle(fontSize: 12, height: 1.4),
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
