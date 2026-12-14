import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../app.dart';
import '../core/config.dart';
import '../data/media_store.dart';
import '../services/download_service.dart';
import 'pinterest_account.dart';
import 'pinterest_client.dart';
import 'pinterest_cookies.dart';
import 'pinterest_history.dart';
import 'pinterest_history_page.dart';
import 'pinterest_login_page.dart';

/// Opens the account's saved-pins page inside a cookie-backed WebView, scrolls
/// through the grid and imports the media from every pin it finds.
///
/// The grid is rendered by JavaScript, so the pin ids are read from the DOM
/// while the page scrolls. Pinterest's saved tab can open on an ideas feed, so
/// the import waits for you to open the board or pin you want and then tap
/// Import. Pins are resolved with the saved session attached, several at a
/// time, so private and secret board pins download as well as public ones.
class PinterestSyncPage extends StatefulWidget {
  const PinterestSyncPage({super.key});

  @override
  State<PinterestSyncPage> createState() => _PinterestSyncPageState();
}

class _PinterestSyncPageState extends State<PinterestSyncPage> {
  late final WebViewController _controller;

  final Set<String> _pins = {};
  final Map<String, String> _pinLinks = {};
  bool _ready = false;
  bool _onSavedTab = false;
  bool _collecting = false;
  bool _importing = false;
  bool _done = false;
  bool _stopCollecting = false;
  bool _stopImporting = false;

  String _status = 'Opening Pinterest…';
  String? _fatal;
  double? _progress;
  int _found = 0;
  int _queuedPins = 0;
  int _queuedMedia = 0;
  int _skipped = 0;
  int _failed = 0;

  static const _collectJs = r'''
    (() => {
      const out = {};
      const add = (href) => {
        const value = href || '';
        let id = '';
        const direct = /\/pin\/(?:[^/]*?--)?(\d{5,30})/.exec(value);
        if (direct) {
          id = direct[1];
        } else {
          const query = /[?&]pin_id=(\d{5,30})/.exec(value);
          if (query) {
            id = query[1];
          } else {
            // Secret and private boards link pins as /user/board/<pin-id>/.
            const board = /\/(\d{15,30})\/?$/.exec(value);
            if (board) id = board[1];
          }
        }
        if (!id) return;
        if (!out[id]) out[id] = value;
      };

      // Everything after a "More ideas" heading is a recommendation, not a
      // saved pin, so those cards are ignored.
      const heading = [...document.querySelectorAll('h1,h2,h3,[role="heading"]')]
        .find((el) => /^(more ideas|more like this|ideas you might like|more to explore)/i
          .test((el.textContent || '').trim()));
      const allowed = (el) => {
        if (!heading) return true;
        return (heading.compareDocumentPosition(el) & Node.DOCUMENT_POSITION_PRECEDING) !== 0;
      };

      const cards = document.querySelectorAll(
        "div[data-test-id='pinWrapper'], div[data-test-id='pin'], div[data-grid-item='true']"
      );
      // Secret boards link their pins as /<user>/<board>/<pin-id>/ rather than
      // /pin/<id>/, so every anchor is offered to add() and filtered there.
      if (cards.length) {
        for (const card of cards) {
          if (!allowed(card)) continue;
          for (const link of card.querySelectorAll('a[href]')) {
            add(link.getAttribute('href'));
          }
        }
      } else {
        for (const link of document.querySelectorAll('a[href]')) {
          if (allowed(link)) add(link.getAttribute('href'));
        }
      }

      return JSON.stringify({
        path: location.pathname || '',
        ids: Object.keys(out),
        links: out,
        atBottom: Math.ceil(window.scrollY + window.innerHeight) >=
          (document.documentElement.scrollHeight - 2)
      });
    })()
  ''';

  static const _scrollJs = r'''
    (() => {
      const step = Math.max(window.innerHeight * 0.85, 600);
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
        NavigationDelegate(onPageFinished: (_) => unawaited(_onPageLoaded())),
      );

    final account = context.read<PinterestAccount>();
    if (!account.connected) {
      _fatal = 'Connect a Pinterest account in Settings first.';
    } else if (PinterestClient.savedUrlFor(account.username) == null) {
      _fatal = 'Add your Pinterest username first, then try again.';
    } else {
      unawaited(_load(account.cookie ?? ''));
    }
  }

  Future<void> _load(String cookie) async {
    final account = context.read<PinterestAccount>();
    final url = _startUrl(account);
    if (url == null) {
      if (mounted) {
        setState(() {
          _fatal = 'Add your Pinterest username first, then try again.';
        });
      }
      return;
    }
    final hasSession = await PinterestCookies.hasSession();
    if (!hasSession) {
      await PinterestCookies.apply(cookie);
    }
    if (!mounted) return;
    await _controller.loadRequest(Uri.parse(url));
  }

  /// The board imported last time, when it still belongs to this username,
  /// otherwise the saved-pins page. Reopening the board avoids Pinterest's
  /// saved tab, which can show an ideas feed instead of the saved pins.
  String? _startUrl(PinterestAccount account) {
    final name = PinterestAccount.normalizeUsername(account.username);
    final saved = PinterestClient.savedUrlFor(name);
    if (saved == null) return null;
    final board = account.lastBoardUrl;
    if (board == null ||
        !PinterestAccount.isBoardUrlFor(board, account.username)) {
      return saved;
    }
    return board;
  }

  /// Called whenever the WebView finishes a page. The import does not start by
  /// itself: Pinterest's saved tab can show an ideas feed, so the user opens
  /// the board or pin they want first and then taps Import.
  Future<void> _onPageLoaded() async {
    if (!mounted || _collecting || _importing || _done) return;
    var path = '';
    var current = '';
    try {
      current = await _controller.currentUrl() ?? '';
      path = Uri.tryParse(current)?.path ?? '';
      if (_isLoginPath(path)) {
        _fail(
          'Your Pinterest session expired. Reconnect your Pinterest account '
          'and try again.',
        );
        return;
      }
    } catch (_) {}
    // The WebView may have refreshed the session while the page loaded, so
    // keep the stored jar current before resolving private pins with it.
    await _refreshSession();
    if (!mounted) return;
    final defaultTab = path.isEmpty ||
        path == '/' ||
        path.endsWith('_saved') ||
        path.endsWith('_saved/');
    setState(() {
      _ready = true;
      _onSavedTab = defaultTab;
      _done = false;
      _status = defaultTab
          ? 'Open a private board or pin in the page above, then tap Import.'
          : 'Tap Import to download the pins on this page.';
    });
  }

  /// Starts a fresh scan of whatever page the WebView is showing.
  void _startImport() {
    if (_collecting || _importing) return;
    setState(() {
      _ready = false;
      _onSavedTab = false;
      _done = false;
      _fatal = null;
      _pins.clear();
      _pinLinks.clear();
      _found = 0;
      _queuedPins = 0;
      _queuedMedia = 0;
      _skipped = 0;
      _failed = 0;
      _progress = null;
      _stopCollecting = false;
      _stopImporting = false;
      _status = 'Reading saved pins…';
    });
    unawaited(_rememberBoard());
    unawaited(_collect());
  }

  /// Stores the board that is being imported, so the next import opens it
  /// directly instead of the saved tab with its ideas feed.
  Future<void> _rememberBoard() async {
    if (!mounted) return;
    try {
      final current = await _controller.currentUrl() ?? '';
      if (!mounted) return;
      final uri = Uri.tryParse(current);
      if (uri == null || !uri.hasScheme) return;
      final account = context.read<PinterestAccount>();
      final clean = uri.replace(query: '', fragment: '').toString();
      if (!PinterestAccount.isBoardUrlFor(clean, account.username)) return;
      await account.setLastBoardUrl(clean);
    } catch (_) {
      // Remembering the board is a convenience; the import works without it.
    }
  }

  /// Returns to the account's saved-pins page, for when the remembered board
  /// was deleted or renamed.
  Future<void> _openSavedTab() async {
    final account = context.read<PinterestAccount>();
    final url = PinterestClient.savedUrlFor(account.username);
    if (url == null) return;
    await account.clearLastBoard();
    if (!mounted) return;
    _resetForReload();
    await _controller.loadRequest(Uri.parse(url));
  }

  /// Leaves the summary and returns to the WebView for another board.
  void _importAnother() {
    setState(() {
      _ready = true;
      _done = false;
      _fatal = null;
      _pins.clear();
      _pinLinks.clear();
      _found = 0;
      _queuedPins = 0;
      _queuedMedia = 0;
      _skipped = 0;
      _failed = 0;
      _progress = null;
      _stopCollecting = false;
      _stopImporting = false;
      _status = 'Open another board or pin, then tap Import.';
    });
  }

  /// Absolute page address captured for a pin in the grid. Secret pins are
  /// fetched from this exact address, which is the one the session can open.
  String? _pageUrlFor(String id) {
    final raw = _pinLinks[id];
    if (raw == null || raw.trim().isEmpty) return null;
    final parsed = Uri.tryParse(raw.trim());
    if (parsed == null) return null;
    final absolute = parsed.hasScheme
        ? parsed
        : Uri.parse('https://www.pinterest.com').resolveUri(parsed);
    return absolute.toString();
  }

  /// Copies the live WebView cookies back to the encrypted account store, so
  /// pin pages use the same session as the saved-pins page. A secret or private
  /// pin is invisible to an outdated jar.
  Future<void> _refreshSession() async {
    if (!mounted) return;
    try {
      final cookies = await PinterestCookies.readFromWebView();
      if (!mounted) return;
      if (!PinterestCookies.hasAuthCookie(cookies)) return;
      final jar = PinterestCookies.encode(cookies);
      if (jar.isEmpty) return;
      final account = context.read<PinterestAccount>();
      if (jar == (account.cookie ?? '')) return;
      await account.connect(jar, username: account.username);
    } catch (_) {
      // The stored jar is still used when the WebView cannot be read.
    }
  }

  static bool _isLoginPath(String path) =>
      path == '/login' || path.startsWith('/login/');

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
      _status = 'Reading saved pins…';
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
            'Your Pinterest session expired. Reconnect your Pinterest account '
            'and try again.',
          );
          return;
        }

        var added = 0;
        final links = data['links'];
        // A single pin page should import only that pin, never the
        // recommendation cards underneath it.
        final selfId = PinterestClient.extractPinId(path);
        if (selfId != null) {
          if (_pins.add(selfId)) added++;
          _pinLinks.putIfAbsent(
            selfId,
            () => links is Map ? (links[selfId]?.toString() ?? path) : path,
          );
        } else {
          final ids = data['ids'];
          if (ids is List) {
            for (final raw in ids) {
              final id = raw.toString();
              if (!RegExp(r'^\d{5,30}$').hasMatch(id)) continue;
              if (_pins.add(id)) added++;
              if (links is Map) {
                final href = links[id]?.toString() ?? '';
                if (href.isNotEmpty) _pinLinks.putIfAbsent(id, () => href);
              }
            }
          }
        }
        if (added > 0) {
          idle = 0;
        } else {
          idle++;
        }
        _found = _pins.length;
        final atBottom = data['atBottom'] == true;
        if (mounted) {
          setState(() {
            _status = _found == 0
                ? 'Reading saved pins…'
                : 'Collected $_found pin${_found == 1 ? '' : 's'} · scrolling…';
          });
        }
        // One pin needs no scrolling; a grid stops after the page is exhausted.
        if (selfId != null || (atBottom && idle >= 6)) break;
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
    if (_pins.isEmpty) {
      setState(() {
        _done = true;
        _status = _stopCollecting
            ? 'Stopped before any pins were found.'
            : 'No pins were found on this page.';
      });
      return;
    }
    await _import();
  }

  /// How many pin pages are fetched at once. Four keeps a long board moving
  /// without hammering Pinterest or the phone's radio.
  static const _pinWorkers = 4;

  Future<void> _import() async {
    if (!mounted) return;
    setState(() {
      _importing = true;
      _progress = 0;
      _status = 'Resolving ${_pins.length} pins…';
    });

    // Pull any cookie Pinterest refreshed while the grid was loading.
    await _refreshSession();
    if (!mounted) return;

    final client = context.read<PinterestClient>();
    final history = context.read<PinterestHistoryStore>();
    final downloads = context.read<DownloadService>();
    final library = context.read<MediaStore>();
    final account = context.read<PinterestAccount>();
    final accountName = account.username;
    final ids = _pins.toList(growable: false);
    final total = ids.length;
    var next = 0;
    var checked = 0;

    // Fetches run in parallel, but history and queue writes stay in order so
    // two workers cannot claim the same media at the same moment.
    var commit = Future<void>.value();
    Future<void> serial(Future<void> Function() action) {
      final run = commit.then((_) => action());
      commit = run.catchError((_) {});
      return run;
    }

    Future<void> commitPin(PinterestPin pin, String id) async {
      final inLibrary = library.all.any(
        (item) => PinterestClient.isSamePin(item.sourceUrl ?? '', pin.url),
      );
      final known = inLibrary || downloads.isKnown(pin.url);
      var allKnown = pin.media.isNotEmpty;
      final mediaSaved = <String, bool>{};
      for (final media in pin.media) {
        final saved =
            downloads.knowsMedia(media.url) || history.hasMediaUrl(media.url);
        mediaSaved[media.url] = saved;
        if (!saved) allKnown = false;
      }
      // A pin whose media is already saved under another pin does not need a
      // second queue entry.
      if (!known && !allKnown) {
        await downloads.enqueue(pin.url, title: pin.title);
        _queuedPins++;
      }
      final stamp = DateTime.now().millisecondsSinceEpoch;
      final rows = <PinterestHistoryItem>[];
      for (var index = 0; index < pin.media.length; index++) {
        final media = pin.media[index];
        rows.add(
          PinterestHistoryItem(
            pinId: id,
            author: pin.author,
            title: pin.title,
            pinUrl: pin.url,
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
        pinId: id,
        source: 'saved',
        account: accountName,
      );
    }

    Future<void> worker() async {
      while (true) {
        if (!mounted || _stopImporting) return;
        final index = next;
        if (index >= total) return;
        next++;
        final id = ids[index];

        PinterestPin? pin;
        if (history.hasSeen(id) || history.hasPin(id)) {
          _skipped++;
        } else {
          try {
            pin = await client.fetchPin(id, pageUrl: _pageUrlFor(id));
          } on PinterestException {
            // Leave the pin unseen so the next import can retry it; a private
            // pin often fails once and then works with a refreshed session.
            _failed++;
          } catch (_) {
            _failed++;
          }
        }

        if (pin != null) {
          if (pin.media.isEmpty) {
            try {
              await serial(
                () => history.markSeen(
                  id,
                  source: 'saved',
                  account: accountName,
                ),
              );
            } catch (_) {}
            _skipped++;
          } else {
            try {
              await serial(() => commitPin(pin!, id));
            } catch (_) {
              _failed++;
            }
          }
        }

        checked++;
        if (mounted) {
          setState(() {
            _progress = checked / total;
            _status =
                'Checked $checked of $total pins · $_queuedMedia media';
          });
        }
      }
    }

    await Future.wait(List.generate(_pinWorkers, (_) => worker()));

    if (!mounted) return;
    setState(() {
      _importing = false;
      _done = true;
      _progress = 1;
      _status = _stopImporting
          ? 'Stopped after checking ${_skipped + _queuedPins + _failed} pins.'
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
    final ok = await pushPage<bool>(context, const PinterestLoginPage());
    if (ok != true || !mounted) return;
    _resetForReload();
    await _load(context.read<PinterestAccount>().cookie ?? '');
  }

  Future<void> _setUsername() async {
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
    if (value == null || !mounted) return;
    final cleaned = PinterestAccount.normalizeUsername(value);
    if (cleaned.isEmpty) {
      if (mounted) showSnack(context, 'Enter a valid Pinterest username.');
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
      _ready = false;
      _onSavedTab = false;
      _done = false;
      _collecting = false;
      _importing = false;
      _stopCollecting = false;
      _stopImporting = false;
      _progress = null;
      _pins.clear();
      _pinLinks.clear();
      _found = 0;
      _queuedPins = 0;
      _queuedMedia = 0;
      _skipped = 0;
      _failed = 0;
      _status = 'Opening Pinterest…';
    });
  }

  Widget _summary(ColorScheme colors) {
    final body = _pins.isEmpty
        ? _status
        : '${_pins.length} pins scanned\n'
              '$_queuedMedia media found from $_queuedPins new pins\n'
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
          _failed == 0
              ? 'Pinterest import finished'
              : 'Pinterest import finished with errors',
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
          onPressed: () => pushPage(context, const PinterestHistoryPage()),
          icon: const Icon(Icons.history_rounded),
          label: const Text('View Pinterest import history'),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: _importAnother,
          icon: const Icon(Icons.add_rounded),
          label: const Text('Import another board'),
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
    final account = context.read<PinterestAccount>();
    final needsUsername = account.connected &&
        PinterestClient.savedUrlFor(account.username) == null;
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
            label: const Text('Add Pinterest username'),
          )
        else
          FilledButton.icon(
            onPressed: _reconnect,
            icon: const Icon(Icons.login_rounded),
            label: const Text('Reconnect Pinterest'),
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
        title: const Text('Import saved pins'),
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
                    if (_ready && !busy && !_onSavedTab) ...[
                      const SizedBox(width: 4),
                      Tooltip(
                        message: 'Open the saved pins tab',
                        child: IconButton(
                          onPressed: _openSavedTab,
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.bookmarks_rounded, size: 20),
                        ),
                      ),
                      FilledButton(
                        onPressed: _startImport,
                        child: const Text('Import'),
                      ),
                    ],
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
