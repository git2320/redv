import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../app.dart';
import '../core/config.dart';
import '../data/settings.dart';
import '../pinterest/pinterest_account.dart';
import '../pinterest/pinterest_cookies.dart';
import '../reddit/reddit_account.dart';
import '../services/download_service.dart';
import '../services/memory_monitor.dart';
import '../x/x_account.dart';
import '../x/x_cookies.dart';
import 'browser_library_page.dart';
import 'browser_store.dart';
import 'browser_urls.dart';
import 'media_link.dart';
import 'ytdlp_info.dart';
import 'ytdlp_link.dart';
import 'ytdlp_service.dart';

/// In-app browser with the app's own sessions and a media scanner.
///
/// The WebView shares Android's WebView cookie store with the Reddit, X and
/// Pinterest login screens, so the accounts connected in redv are already
/// signed in here. Every page is scanned for media, and yt-dlp is asked about
/// pages that carry video, so one sheet offers everything that can be saved.
/// Tabs, bookmarks, history and an ad/pop-up blocker make it a daily browser.
class BrowserPage extends StatefulWidget {
  const BrowserPage({super.key});

  @override
  State<BrowserPage> createState() => _BrowserPageState();
}

/// One open tab. Each tab owns its WebView, URL, media findings and timers, so
/// switching tabs never mixes their pages or probes.
class _BrowserTab {
  _BrowserTab({required this.id});

  final int id;
  late final WebViewController controller;
  bool canGoBack = false;
  bool canGoForward = false;
  bool loading = false;
  bool desktop = false;
  int progress = 0;
  String url = '';
  String title = '';
  String? pageError;
  final Map<String, String> media = {};
  YtdlpInfo? info;
  bool probing = false;
  String? probeError;
  Timer? probeTimer;
  bool closed = false;
}

/// A tab close request coming back from the tab switcher sheet.
class _CloseTabRequest {
  const _CloseTabRequest(this.tab);
  final _BrowserTab tab;
}

class _BrowserPageState extends State<BrowserPage> {
  static const _desktopUserAgent =
      'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36';
  static const int _maxTabs = 8;

  final TextEditingController _address = TextEditingController();
  final FocusNode _addressFocus = FocusNode();

  final List<_BrowserTab> _tabs = [];
  int _active = 0;
  int _nextTabId = 0;
  bool _restoredSessions = false;

  _BrowserTab get _tab => _tabs[_active];

  @override
  void initState() {
    super.initState();
    _tabs.add(_createTab());
    MemoryMonitor.instance.setOpenTabs(_tabs.length);
    _address.addListener(() {
      if (mounted) setState(() {});
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _restoreSessions());
  }

  @override
  void dispose() {
    for (final tab in _tabs) {
      tab.probeTimer?.cancel();
      tab.closed = true;
    }
    MemoryMonitor.instance.setOpenTabs(0);
    _address.dispose();
    _addressFocus.dispose();
    super.dispose();
  }

  String _userAgentFor(_BrowserTab tab) =>
      tab.desktop ? _desktopUserAgent : AppConfig.userAgent;

  _BrowserTab _createTab() {
    final tab = _BrowserTab(id: _nextTabId++);
    tab.controller = _buildController(tab);
    return tab;
  }

  WebViewController _buildController(_BrowserTab tab) {
    return WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(_userAgentFor(tab))
      ..addJavaScriptChannel(
        'RedvMedia',
        onMessageReceived: (message) => _onMediaMessage(tab, message),
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (value) {
            if (!mounted || tab.closed) return;
            setState(() {
              tab.progress = value;
              tab.loading = value > 0 && value < 100;
            });
          },
          onPageStarted: (url) {
            if (tab.closed) return;
            tab.probeTimer?.cancel();
            tab.url = url.startsWith('http') ? url : '';
            tab.title = '';
            tab.pageError = null;
            tab.info = null;
            tab.probeError = null;
            tab.media.clear();
            if (mounted) setState(() {});
            if (identical(tab, _tab) && url.startsWith('http')) {
              _setAddress(url);
            }
          },
          onPageFinished: (url) async {
            if (!mounted) return;
            await _refreshNavigation(tab);
            if (!mounted || tab.closed) return;
            if (!url.startsWith('http')) return;
            try {
              final title = await tab.controller.getTitle();
              if (title != null && title.trim().isNotEmpty) {
                tab.title = title.trim();
                if (mounted) setState(() {});
              }
            } catch (_) {}
            if (!mounted || tab.closed) return;
            await _injectScanner(tab);
            if (!mounted || tab.closed) return;
            _scheduleProbe(tab, url);
            if (tab.url.isEmpty) tab.url = url;
            if (url == tab.url) {
              unawaited(context.read<BrowserStore>().visit(url, tab.title));
            }
          },
          onUrlChange: (change) {
            if (tab.closed) return;
            final url = change.url;
            if (url == null || !url.startsWith('http')) return;
            if (url == tab.url) return;
            tab.url = url;
            if (mounted) setState(() {});
            if (identical(tab, _tab)) _setAddress(url);
            _scheduleProbe(tab, url);
            if (mounted) {
              // SPA navigations (X, YouTube, Reddit) change the URL without a
              // page load, so record them too. The title arrives later; keep
              // it empty here so it does not overwrite a known page title.
              unawaited(context.read<BrowserStore>().visit(url, ''));
            }
          },
          onNavigationRequest: (request) => _onNavigationRequest(tab, request),
          onWebResourceError: (error) {
            if (tab.closed || error.isForMainFrame != true) return;
            tab.pageError = error.description;
            if (mounted) setState(() {});
          },
        ),
      );
  }

  /// Applies the jars saved by the login screens, so the browser starts signed
  /// in even if Android cleared the WebView cookie store since then.
  Future<void> _restoreSessions() async {
    if (_restoredSessions || !mounted) return;
    _restoredSessions = true;
    try {
      final pinterest = context.read<PinterestAccount>();
      final cookie = pinterest.cookie;
      if (pinterest.connected && cookie != null) {
        await PinterestCookies.apply(cookie);
      }
    } catch (_) {}
    try {
      final x = context.read<XAccount>();
      final cookie = x.cookie;
      if (x.connected && cookie != null) await XCookies.apply(cookie);
    } catch (_) {}
    try {
      final reddit = context.read<RedditAccount>();
      final cookie = reddit.cookie;
      if (reddit.connected && cookie != null) {
        await _applyCookieJar(cookie, const ['.reddit.com', 'reddit.com']);
      }
    } catch (_) {}
  }

  Future<void> _applyCookieJar(String jar, List<String> domains) async {
    final manager = WebViewCookieManager();
    for (final part in jar.split(';')) {
      final raw = part.trim();
      final eq = raw.indexOf('=');
      if (eq <= 0) continue;
      final name = raw.substring(0, eq).trim();
      final value = raw.substring(eq + 1).trim();
      if (name.isEmpty || value.isEmpty) continue;
      for (final domain in domains) {
        try {
          await manager.setCookie(
            WebViewCookie(name: name, value: value, domain: domain, path: '/'),
          );
        } catch (_) {}
      }
    }
  }

  Future<void> _refreshNavigation(_BrowserTab tab) async {
    if (tab.closed) return;
    try {
      final back = await tab.controller.canGoBack();
      final forward = await tab.controller.canGoForward();
      if (!mounted || tab.closed) return;
      setState(() {
        tab.canGoBack = back;
        tab.canGoForward = forward;
      });
    } catch (_) {}
  }

  void _setAddress(String url, {bool force = false}) {
    if (!force && _addressFocus.hasFocus) return;
    if (_address.text == url) return;
    _address.text = url;
  }

  Future<NavigationDecision> _onNavigationRequest(
    _BrowserTab tab,
    NavigationRequest request,
  ) async {
    if (!mounted) return NavigationDecision.navigate;
    if (tab.closed) return NavigationDecision.prevent;
    final url = request.url;
    if (url.startsWith('http') || url.startsWith('about:')) {
      final settings = context.read<Settings>();
      if (settings.blockAds && isAdUrl(url)) {
        return NavigationDecision.prevent;
      }
      if (request.isMainFrame && isDirectMediaUrl(url)) {
        await _queueDirectMedia(tab, url);
        return NavigationDecision.prevent;
      }
      return NavigationDecision.navigate;
    }
    try {
      final uri = Uri.tryParse(url);
      if (uri != null) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
    } catch (_) {}
    return NavigationDecision.prevent;
  }

  /// A link that points straight at a media file is sent to the queue with
  /// the page as its referer, instead of opening a blank page in the WebView.
  Future<void> _queueDirectMedia(_BrowserTab tab, String url) async {
    final link = MediaLink(
      url: url,
      kind: mediaKindOf(url),
      referer: tab.url.isEmpty ? null : tab.url,
      title: tab.title.trim().isEmpty
          ? (Uri.tryParse(url)?.host ?? 'Web media')
          : tab.title.trim(),
    );
    final added = await context.read<DownloadService>().enqueue(
          link.encode(),
          title: link.title,
        );
    if (!mounted) return;
    if (identical(tab, _tab)) {
      showSnack(
        context,
        added == 0
            ? 'This media link is already saved or queued.'
            : 'Media link added to queue',
      );
    }
  }

  Future<void> _submitAddress() async {
    final target = normalizeAddress(_address.text);
    if (target.isEmpty) return;
    _addressFocus.unfocus();
    await _restoreSessions();
    await _tab.controller.loadRequest(Uri.parse(target));
  }

  Future<void> _openUrl(String url) async {
    _addressFocus.unfocus();
    await _restoreSessions();
    await _tab.controller.loadRequest(Uri.parse(url));
  }

  Future<void> _injectScanner(_BrowserTab tab) async {
    try {
      await tab.controller.runJavaScript(_scannerJs);
    } catch (_) {}
    if (!mounted || tab.closed) return;
    if (!context.read<Settings>().blockAds) return;
    try {
      await tab.controller.runJavaScript(_blockerJs);
    } catch (_) {}
  }

  void _onMediaMessage(_BrowserTab tab, JavaScriptMessage message) {
    try {
      final decoded = jsonDecode(message.message);
      if (decoded is! List) return;
      var changed = false;
      for (final raw in decoded) {
        if (raw is! Map) continue;
        final url = raw['url'];
        final kind = raw['kind'];
        if (url is! String || !url.startsWith('http')) continue;
        if (url.length > 2048) continue;
        final value = kind is String && kind.isNotEmpty ? kind : 'video';
        if (tab.media[url] == value) continue;
        if (tab.media.length >= 80) break;
        tab.media[url] = value;
        changed = true;
      }
      if (changed && mounted) setState(() {});
    } catch (_) {}
  }

  void _scheduleProbe(_BrowserTab tab, String url) {
    if (!url.startsWith('http')) return;
    tab.probeTimer?.cancel();
    if (!mounted) return;
    final settings = context.read<Settings>();
    if (!settings.autoDetectVideos) return;
    tab.probeTimer = Timer(const Duration(milliseconds: 1600), () {
      if (!mounted || tab.closed) return;
      if (tab.url != url) return;
      final hasMedia = tab.media.values
          .any((kind) => kind == 'video' || kind == 'audio');
      if (!_looksLikeVideoPage(url) && !hasMedia) return;
      unawaited(_probe(tab: tab, url: url, silent: true));
    });
  }

  /// Pages that usually hold one video, so yt-dlp is worth starting by itself.
  static bool _looksLikeVideoPage(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return false;
    final host = uri.host.replaceFirst('www.', '');
    final path = uri.path;
    if (host.contains('youtube.com') || host == 'youtu.be') {
      return path.startsWith('/watch') ||
          path.startsWith('/shorts') ||
          path.startsWith('/live') ||
          host == 'youtu.be';
    }
    if (host == 'x.com' || host == 'twitter.com') {
      return path.contains('/status/');
    }
    if (host == 'reddit.com' || host.endsWith('.reddit.com')) {
      return path.contains('/comments/');
    }
    if (host.contains('pinterest.')) return path.startsWith('/pin/');
    const videoSites = [
      'tiktok.com',
      'instagram.com',
      'facebook.com',
      'fb.watch',
      'vimeo.com',
      'dailymotion.com',
      'twitch.tv',
      'streamable.com',
      'soundcloud.com',
      'bilibili.com',
      'rumble.com',
      'vk.com',
      'ok.ru',
      'imdb.com',
      'bbc.co.uk',
      'cnn.com',
      'redgifs.com',
      'gfycat.com',
    ];
    return videoSites.any((site) => host == site || host.endsWith('.$site'));
  }

  Future<void> _probe({_BrowserTab? tab, String? url, bool silent = false}) async {
    final owner = tab ?? _tab;
    final target = url ?? owner.url;
    if (!target.startsWith('http')) {
      if (!silent) showSnack(context, 'Open a web page first.');
      return;
    }
    if (owner.probing) return;
    setState(() {
      owner.probing = true;
      owner.probeError = null;
    });
    try {
      final info =
          await YtdlpService.instance.probe(target, refresh: !silent);
      if (!mounted || owner.closed || owner.url != target) return;
      setState(() => owner.info = info);
    } catch (e) {
      if (!mounted || owner.closed) return;
      final message = e is YtdlpException ? e.message : '$e';
      setState(() => owner.probeError = message);
      if (!silent) showSnack(context, message);
    } finally {
      if (mounted && !owner.closed) setState(() => owner.probing = false);
    }
  }

  Future<void> _downloadYtdlp(
    _BrowserTab tab,
    YtdlpInfo info,
    YtdlpChoice choice,
  ) async {
    final link = YtdlpLink(
      pageUrl: info.pageUrl.isEmpty ? tab.url : info.pageUrl,
      formatId: choice.formatId,
      title: info.title,
    );
    final title = [
      if (info.title.isNotEmpty) info.title else 'Video',
      choice.label,
    ].join(' · ');
    final added = await context.read<DownloadService>().enqueue(
          link.encode(),
          title: title,
        );
    if (!mounted) return;
    showSnack(
      context,
      added == 0 ? 'Already in your library or queue.' : 'Added to queue',
    );
  }

  Future<void> _downloadMedia(
    _BrowserTab tab,
    String url,
    String kind,
  ) async {
    final link = MediaLink(
      url: url,
      kind: kind,
      referer: tab.url,
      title: tab.title.isEmpty ? _hostOf(tab.url) : tab.title,
    );
    final added = await context.read<DownloadService>().enqueue(
          link.encode(),
          title: link.title,
        );
    if (!mounted) return;
    showSnack(
      context,
      added == 0 ? 'Already in your library or queue.' : 'Added to queue',
    );
  }

  Future<void> _openMediaSheet() async {
    final tab = _tab;
    final url = tab.url;
    // Give the page one last scan so media added by a player that just started
    // shows up in the sheet.
    try {
      await tab.controller.runJavaScript(
        'window.__redvRescan && window.__redvRescan();',
      );
      await Future<void>.delayed(const Duration(milliseconds: 250));
    } catch (_) {}
    if (!mounted) return;
    if (url.startsWith('http') && tab.info == null && !tab.probing) {
      unawaited(_probe(tab: tab, url: url, silent: true));
    }
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _MediaSheet(
        pageUrl: url,
        pageTitle: tab.title,
        media: Map.of(tab.media),
        info: tab.info,
        probeError: tab.probeError,
        onInfo: (info) {
          if (mounted) setState(() => tab.info = info);
        },
        onDownloadYtdlp: (info, choice) => _downloadYtdlp(tab, info, choice),
        onDownloadMedia: (url, kind) => _downloadMedia(tab, url, kind),
      ),
    );
  }

  Future<void> _toggleDesktop() async {
    final tab = _tab;
    setState(() => tab.desktop = !tab.desktop);
    await tab.controller.setUserAgent(_userAgentFor(tab));
    await tab.controller.reload();
  }

  Future<void> _toggleBookmark() async {
    final tab = _tab;
    if (!tab.url.startsWith('http')) return;
    final title = tab.title.trim().isEmpty ? _hostOf(tab.url) : tab.title.trim();
    final added = await context.read<BrowserStore>().toggleBookmark(
          tab.url,
          title,
        );
    if (!mounted) return;
    showSnack(context, added ? 'Bookmark saved' : 'Bookmark removed');
  }

  Future<void> _openLibrary({int initialIndex = 0}) async {
    final url = await pushPage<String>(
      context,
      BrowserLibraryPage(initialIndex: initialIndex),
    );
    if (!mounted || url == null || url.isEmpty) return;
    await _openUrl(url);
  }

  Future<void> _toggleBlockAds() async {
    final settings = context.read<Settings>();
    await settings.setBlockAds(!settings.blockAds);
    if (!mounted) return;
    showSnack(
      context,
      settings.blockAds
          ? 'Ad and pop-up blocking on'
          : 'Ad and pop-up blocking off',
    );
  }

  Future<void> _clearBrowsingData() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear browsing data?'),
        content: const Text(
          'This clears the browsing history, page cache and local storage of '
          'the Browser tab. Bookmarks and your Reddit, X and Pinterest logins '
          'stay.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await context.read<BrowserStore>().clearHistory();
    for (final tab in List.of(_tabs)) {
      try {
        await tab.controller.clearCache();
      } catch (_) {}
      try {
        await tab.controller.clearLocalStorage();
      } catch (_) {}
    }
    if (mounted) {
      showSnack(context, 'Browsing data cleared. Logins are kept.');
    }
  }

  Future<void> _addTab({String? url}) async {
    if (_tabs.length >= _maxTabs) {
      showSnack(
        context,
        'Close a tab first (up to $_maxTabs open at once).',
      );
      return;
    }
    final tab = _createTab();
    setState(() {
      _tabs.add(tab);
      _active = _tabs.length - 1;
    });
    MemoryMonitor.instance.setOpenTabs(_tabs.length);
    MemoryMonitor.instance.event('browser tab opened');
    _address.clear();
    if (url != null && url.isNotEmpty) {
      await _restoreSessions();
      try {
        await tab.controller.loadRequest(Uri.parse(url));
      } catch (_) {}
    }
  }

  void _selectTab(int index) {
    if (index < 0 || index >= _tabs.length || index == _active) return;
    _addressFocus.unfocus();
    setState(() => _active = index);
    _setAddress(_tab.url, force: true);
  }

  void _closeTab(_BrowserTab tab) {
    final index = _tabs.indexOf(tab);
    if (index < 0) return;
    tab.closed = true;
    tab.probeTimer?.cancel();
    if (_tabs.length == 1) {
      final fresh = _createTab();
      setState(() {
        _tabs[0] = fresh;
        _active = 0;
      });
      MemoryMonitor.instance.setOpenTabs(_tabs.length);
      _setAddress('', force: true);
      return;
    }
    final wasActive = identical(tab, _tab);
    setState(() {
      _tabs.removeAt(index);
      if (wasActive) {
        _active = index >= _tabs.length ? _tabs.length - 1 : index;
      } else if (index < _active) {
        _active -= 1;
      }
    });
    if (wasActive) {
      _setAddress(_tab.url, force: true);
    }
    MemoryMonitor.instance.setOpenTabs(_tabs.length);
    MemoryMonitor.instance.event('browser tab closed');
    MemoryMonitor.instance.sampleSoon('browser tab closed');
  }

  Future<void> _showTabs() async {
    final result = await showModalBottomSheet<Object>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        return SafeArea(
          child: SizedBox(
            height: MediaQuery.of(sheetContext).size.height * 0.6,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 16, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Tabs (${_tabs.length}/$_maxTabs)',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      FilledButton.tonalIcon(
                        onPressed: () => Navigator.of(sheetContext).pop('new'),
                        icon: const Icon(Icons.add_rounded, size: 18),
                        label: const Text('New tab'),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    itemCount: _tabs.length,
                    itemBuilder: (context, index) {
                      final tab = _tabs[index];
                      final active = index == _active;
                      final title = tab.title.trim().isEmpty
                          ? (tab.url.isEmpty ? 'Start page' : _hostOf(tab.url))
                          : tab.title.trim();
                      return ListTile(
                        selected: active,
                        leading: Icon(
                          active
                              ? Icons.radio_button_checked_rounded
                              : Icons.radio_button_unchecked_rounded,
                        ),
                        title: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          tab.url.isEmpty ? 'New tab' : prettyUrl(tab.url),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12),
                        ),
                        onTap: () => Navigator.of(sheetContext).pop(index),
                        trailing: IconButton(
                          tooltip: 'Close tab',
                          onPressed: _tabs.length == 1
                              ? null
                              : () => Navigator.of(sheetContext)
                                  .pop(_CloseTabRequest(tab)),
                          icon: const Icon(Icons.close_rounded),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (!mounted || result == null) return;
    if (result == 'new') {
      await _addTab();
    } else if (result is int) {
      _selectTab(result);
    } else if (result is _CloseTabRequest) {
      _closeTab(result.tab);
    }
  }

  Future<void> _openMenu(String value) async {
    switch (value) {
      case 'newtab':
        await _addTab();
        return;
      case 'tabs':
        await _showTabs();
        return;
      case 'bookmarks':
        await _openLibrary(initialIndex: 0);
        return;
      case 'history':
        await _openLibrary(initialIndex: 1);
        return;
      case 'desktop':
        await _toggleDesktop();
        return;
      case 'auto':
        final settings = context.read<Settings>();
        await settings.setAutoDetectVideos(!settings.autoDetectVideos);
        return;
      case 'blockads':
        await _toggleBlockAds();
        return;
      case 'external':
        final uri = Uri.tryParse(_tab.url);
        if (uri != null && _tab.url.isNotEmpty) {
          await launchUrl(uri, mode: LaunchMode.externalApplication);
        }
        return;
      case 'share':
        if (_tab.url.isNotEmpty) {
          await SharePlus.instance.share(
            ShareParams(text: _tab.url),
          );
        }
        return;
      case 'copy':
        if (_tab.url.isNotEmpty) {
          await Clipboard.setData(ClipboardData(text: _tab.url));
          if (mounted) showSnack(context, 'Link copied');
        }
        return;
      case 'queue':
        if (_tab.url.isEmpty) return;
        final added = await context.read<DownloadService>().enqueue(_tab.url);
        if (!mounted) return;
        showSnack(
          context,
          added == 0
              ? 'This page is already saved or queued.'
              : 'Added this page to the queue',
        );
        return;
      case 'clear':
        await _clearBrowsingData();
        return;
      case 'update':
        if (!mounted) return;
        showSnack(context, 'Updating yt-dlp…');
        try {
          final version = await YtdlpService.instance.update();
          if (mounted) showSnack(context, 'yt-dlp updated to $version');
        } catch (e) {
          final message = e is YtdlpException ? e.message : '$e';
          if (mounted) showSnack(context, 'Update failed: $message');
        }
        return;
    }
  }

  static String _hostOf(String url) => Uri.tryParse(url)?.host ?? '';

  int _videoCount(_BrowserTab tab) {
    final mediaVideos = tab.media.values
        .where((kind) => kind == 'video' || kind == 'audio')
        .length;
    final ytdlpVideos =
        tab.info?.choices().where((c) => c.kind == 'video').length ?? 0;
    return mediaVideos + ytdlpVideos;
  }

  void _goHome() {
    final tab = _tab;
    tab.probeTimer?.cancel();
    setState(() {
      tab.url = '';
      tab.title = '';
      tab.media.clear();
      tab.info = null;
      tab.probeError = null;
      tab.pageError = null;
      tab.canGoBack = false;
      tab.canGoForward = false;
      tab.loading = false;
    });
    _address.clear();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final settings = context.watch<Settings>();
    final store = context.watch<BrowserStore>();
    final tab = _tab;
    final showStart = tab.url.isEmpty;
    final bookmarked =
        tab.url.startsWith('http') && store.isBookmarked(tab.url);

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 4,
        title: Row(
          children: [
            IconButton(
              tooltip: 'Back',
              onPressed:
                  tab.canGoBack ? () => tab.controller.goBack() : null,
              icon: const Icon(Icons.arrow_back_rounded),
            ),
            IconButton(
              tooltip: 'Forward',
              onPressed:
                  tab.canGoForward ? () => tab.controller.goForward() : null,
              icon: const Icon(Icons.arrow_forward_rounded),
            ),
            Expanded(
              child: TextField(
                controller: _address,
                focusNode: _addressFocus,
                textInputAction: TextInputAction.go,
                keyboardType: TextInputType.url,
                onSubmitted: (_) => _submitAddress(),
                decoration: InputDecoration(
                  hintText: 'Search or enter address',
                  isDense: true,
                  prefixIcon: const Icon(Icons.search_rounded, size: 20),
                  suffixIconConstraints:
                      const BoxConstraints(minHeight: 36),
                  suffixIcon: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_address.text.isNotEmpty)
                        IconButton(
                          tooltip: 'Clear address',
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.close_rounded, size: 18),
                          onPressed: _address.clear,
                        ),
                      IconButton(
                        tooltip: bookmarked
                            ? 'Remove bookmark'
                            : 'Bookmark this page',
                        visualDensity: VisualDensity.compact,
                        onPressed: tab.url.startsWith('http')
                            ? _toggleBookmark
                            : null,
                        icon: Icon(
                          bookmarked
                              ? Icons.bookmark_rounded
                              : Icons.bookmark_border_rounded,
                          size: 20,
                          color: bookmarked ? theme.colorScheme.primary : null,
                        ),
                      ),
                    ],
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(24),
                    borderSide: BorderSide.none,
                  ),
                  filled: true,
                  fillColor: theme.colorScheme.surfaceContainerHighest,
                ),
                style: const TextStyle(fontSize: 14),
              ),
            ),
            IconButton(
              tooltip: 'Reload',
              onPressed: () => tab.controller.reload(),
              icon: const Icon(Icons.refresh_rounded),
            ),
            PopupMenuButton<String>(
              onSelected: _openMenu,
              itemBuilder: (context) => [
                const PopupMenuItem(
                  value: 'newtab',
                  child: Text('New tab'),
                ),
                PopupMenuItem(
                  value: 'tabs',
                  child: Text('Tabs (${_tabs.length})'),
                ),
                const PopupMenuItem(
                  value: 'bookmarks',
                  child: Text('Bookmarks'),
                ),
                const PopupMenuItem(
                  value: 'history',
                  child: Text('Browsing history'),
                ),
                const PopupMenuItem(
                  value: 'queue',
                  child: Text('Add this page to queue'),
                ),
                PopupMenuItem(
                  value: 'desktop',
                  child: Text(tab.desktop ? 'Mobile site' : 'Desktop site'),
                ),
                CheckedPopupMenuItem(
                  value: 'auto',
                  checked: settings.autoDetectVideos,
                  child: const Text('Auto-detect videos'),
                ),
                CheckedPopupMenuItem(
                  value: 'blockads',
                  checked: settings.blockAds,
                  child: const Text('Block ads & pop-ups'),
                ),
                const PopupMenuItem(
                  value: 'share',
                  child: Text('Share link'),
                ),
                const PopupMenuItem(
                  value: 'copy',
                  child: Text('Copy link'),
                ),
                const PopupMenuItem(
                  value: 'external',
                  child: Text('Open in external browser'),
                ),
                const PopupMenuItem(
                  value: 'clear',
                  child: Text('Clear browsing data'),
                ),
                const PopupMenuItem(
                  value: 'update',
                  child: Text('Update yt-dlp engine'),
                ),
              ],
            ),
          ],
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(3),
          child: tab.loading
              ? LinearProgressIndicator(
                  value: tab.progress <= 0 ? null : tab.progress / 100,
                  minHeight: 2,
                )
              : const SizedBox(height: 2),
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: Stack(
              children: [
                IndexedStack(
                  index: _active,
                  children: [
                    for (final item in _tabs)
                      item.url.isEmpty
                          ? SizedBox.expand(key: ValueKey('tab-${item.id}'))
                          : WebViewWidget(
                              key: ValueKey('tab-${item.id}'),
                              controller: item.controller,
                            ),
                  ],
                ),
                if (showStart)
                  Positioned.fill(
                    child: ColoredBox(
                      color: theme.colorScheme.surface,
                      child: _StartPanel(
                        onOpen: _openUrl,
                        onSearch: (query) {
                          _address.text = query;
                          _submitAddress();
                        },
                        bookmarks: store.bookmarks,
                        history: store.history,
                        onOpenLibrary: _openLibrary,
                      ),
                    ),
                  ),
                if (!showStart && tab.pageError != null)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: Material(
                      color: theme.colorScheme.errorContainer,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(
                          tab.pageError!,
                          style: TextStyle(
                            color: theme.colorScheme.onErrorContainer,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          _BrowserBar(
            url: tab.url,
            videoCount: _videoCount(tab),
            probing: tab.probing,
            tabCount: _tabs.length,
            onOpenMedia: _openMediaSheet,
            onScan: _probe,
            onHome: _goHome,
            onTabs: _showTabs,
          ),
        ],
      ),
    );
  }
}

class _BrowserBar extends StatelessWidget {
  const _BrowserBar({
    required this.url,
    required this.videoCount,
    required this.probing,
    required this.tabCount,
    required this.onOpenMedia,
    required this.onScan,
    required this.onHome,
    required this.onTabs,
  });

  final String url;
  final int videoCount;
  final bool probing;
  final int tabCount;
  final VoidCallback onOpenMedia;
  final Future<void> Function() onScan;
  final VoidCallback onHome;
  final VoidCallback onTabs;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final host = Uri.tryParse(url)?.host ?? '';
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(4, 8, 8, 8),
        decoration: BoxDecoration(
          color: theme.colorScheme.surface,
          border: Border(
            top: BorderSide(color: theme.dividerColor.withValues(alpha: 0.4)),
          ),
        ),
        child: Row(
          children: [
            IconButton(
              tooltip: 'Start page',
              visualDensity: VisualDensity.compact,
              onPressed: onHome,
              icon: const Icon(Icons.home_outlined),
            ),
            IconButton(
              tooltip: 'Tabs',
              visualDensity: VisualDensity.compact,
              onPressed: onTabs,
              icon: Badge(
                isLabelVisible: tabCount > 1,
                label: Text('$tabCount'),
                child: const Icon(Icons.tab_rounded),
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    host.isEmpty ? 'No page open' : host,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.75),
                    ),
                  ),
                  Text(
                    probing
                        ? 'yt-dlp is reading this page…'
                        : videoCount > 0
                            ? '$videoCount videos or tracks found'
                            : 'Tap Videos to find media',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Scan with yt-dlp',
              visualDensity: VisualDensity.compact,
              onPressed: probing ? null : onScan,
              icon: probing
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.radar_rounded),
            ),
            const SizedBox(width: 4),
            FilledButton.tonalIcon(
              onPressed: onOpenMedia,
              icon: Badge(
                isLabelVisible: videoCount > 0,
                label: Text('$videoCount'),
                child: const Icon(Icons.video_settings_outlined, size: 18),
              ),
              label: const Text('Videos'),
            ),
          ],
        ),
      ),
    );
  }
}

class _StartPanel extends StatelessWidget {
  const _StartPanel({
    required this.onOpen,
    required this.onSearch,
    required this.bookmarks,
    required this.history,
    required this.onOpenLibrary,
  });

  final Future<void> Function(String url) onOpen;
  final void Function(String query) onSearch;
  final List<BrowserBookmark> bookmarks;
  final List<BrowserVisit> history;
  final Future<void> Function({int initialIndex}) onOpenLibrary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    const sites = [
      ('Reddit', 'https://www.reddit.com/', Icons.forum_outlined),
      ('X', 'https://x.com/', Icons.tag_rounded),
      ('Pinterest', 'https://www.pinterest.com/', Icons.push_pin_outlined),
      ('YouTube', 'https://m.youtube.com/', Icons.play_circle_outline_rounded),
    ];
    final headerStyle = theme.textTheme.titleSmall?.copyWith(
      fontWeight: FontWeight.w700,
    );
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 28, 20, 24),
      children: [
        Text(
          'Browse with your accounts',
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Reddit, X and Pinterest stay signed in. Every page is scanned for '
          'videos and images you can save.',
          style: TextStyle(
            fontSize: 13,
            height: 1.45,
            color: theme.colorScheme.onSurface.withValues(alpha: 0.65),
          ),
        ),
        const SizedBox(height: 22),
        GridView.count(
          crossAxisCount: 2,
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          mainAxisExtent: 62,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          children: [
            for (final site in sites)
              _SiteTile(
                label: site.$1,
                icon: site.$3,
                onTap: () => onOpen(site.$2),
              ),
          ],
        ),
        if (bookmarks.isNotEmpty) ...[
          const SizedBox(height: 22),
          Row(
            children: [
              Expanded(child: Text('Bookmarks', style: headerStyle)),
              TextButton(
                onPressed: () => onOpenLibrary(initialIndex: 0),
                child: const Text('See all'),
              ),
            ],
          ),
          for (final bookmark in bookmarks.take(5))
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading: Icon(
                Icons.bookmark_rounded,
                color: theme.colorScheme.primary,
                size: 20,
              ),
              title: Text(
                bookmark.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                prettyUrl(bookmark.url),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12),
              ),
              onTap: () => onOpen(bookmark.url),
            ),
        ],
        if (history.isNotEmpty) ...[
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(child: Text('Recent', style: headerStyle)),
              TextButton(
                onPressed: () => onOpenLibrary(initialIndex: 1),
                child: const Text('History'),
              ),
            ],
          ),
          for (final visit in history.take(5))
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading: Icon(
                Icons.history_rounded,
                color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
                size: 20,
              ),
              title: Text(
                visit.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                prettyUrl(visit.url),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12),
              ),
              onTap: () => onOpen(visit.url),
            ),
        ],
        const SizedBox(height: 26),
        Text('Quick search', style: headerStyle),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final term in const [
              'funny videos',
              'movie trailers',
              'music videos',
              'cats',
            ])
              ActionChip(
                label: Text(term),
                onPressed: () => onSearch(term),
              ),
          ],
        ),
        const SizedBox(height: 28),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            children: [
              Icon(
                Icons.download_for_offline_outlined,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Text(
                  'Open a video page and tap Videos. redv lists every format '
                  'yt-dlp found, including ones that only keep video and '
                  'audio in separate streams.',
                  style: TextStyle(fontSize: 12, height: 1.4),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
class _SiteTile extends StatelessWidget {
  const _SiteTile({
    required this.label,
    required this.icon,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: [
              Icon(icon, size: 20, color: theme.colorScheme.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: theme.colorScheme.onSurface.withValues(alpha: 0.4),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MediaSheet extends StatefulWidget {
  const _MediaSheet({
    required this.pageUrl,
    required this.pageTitle,
    required this.media,
    required this.info,
    required this.probeError,
    required this.onInfo,
    required this.onDownloadYtdlp,
    required this.onDownloadMedia,
  });

  final String pageUrl;
  final String pageTitle;
  final Map<String, String> media;
  final YtdlpInfo? info;
  final String? probeError;
  final void Function(YtdlpInfo? info) onInfo;
  final Future<void> Function(YtdlpInfo info, YtdlpChoice choice)
      onDownloadYtdlp;
  final Future<void> Function(String url, String kind) onDownloadMedia;

  @override
  State<_MediaSheet> createState() => _MediaSheetState();
}

class _MediaSheetState extends State<_MediaSheet> {
  late final Map<String, String> _media = Map.of(widget.media);
  late YtdlpInfo? _info = widget.info;
  bool _probing = false;
  late String? _error = widget.probeError;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (_info == null && widget.pageUrl.startsWith('http')) {
      _scan();
    }
  }

  Future<void> _scan() async {
    if (_probing) return;
    setState(() {
      _probing = true;
      _error = null;
    });
    try {
      final info = await YtdlpService.instance
          .probe(widget.pageUrl, refresh: _info != null);
      if (!mounted) return;
      setState(() => _info = info);
      widget.onInfo(info);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e is YtdlpException ? e.message : '$e';
      });
    } finally {
      if (mounted) setState(() => _probing = false);
    }
  }

  Future<void> _download(YtdlpInfo info, YtdlpChoice choice) async {
    if (_busy) return;
    setState(() => _busy = true);
    await widget.onDownloadYtdlp(info, choice);
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _save(String url, String kind) async {
    if (_busy) return;
    setState(() => _busy = true);
    await widget.onDownloadMedia(url, kind);
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final choices = _info?.choices() ?? const <YtdlpChoice>[];
    final videos = _media.entries
        .where((entry) => entry.value == 'video' || entry.value == 'audio')
        .toList(growable: false);
    final images = _media.entries
        .where((entry) => entry.value == 'image')
        .toList(growable: false);
    final empty = choices.isEmpty && videos.isEmpty && images.isEmpty;
    final info = _info;

    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.78,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 8, 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Videos & media',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        info != null && info.title.isNotEmpty
                            ? info.title
                            : (widget.pageTitle.isEmpty
                                ? (Uri.tryParse(widget.pageUrl)?.host ?? '')
                                : widget.pageTitle),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: theme.colorScheme.onSurface
                              .withValues(alpha: 0.6),
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Scan again',
                  onPressed: _probing ? null : _scan,
                  icon: const Icon(Icons.refresh_rounded),
                ),
              ],
            ),
          ),
          if (_probing)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 20, vertical: 8),
              child: LinearProgressIndicator(minHeight: 2),
            ),
          if (_error != null && choices.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                _error!,
                style: TextStyle(
                  fontSize: 12,
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
                ),
              ),
            ),
          Expanded(
            child: empty && !_probing
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(28),
                      child: Text(
                        'No playable media found on this page yet. '
                        'Start the video, then scan again.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.5,
                          color:
                              theme.colorScheme.onSurface.withValues(alpha: 0.6),
                        ),
                      ),
                    ),
                  )
                : ListView(
                    padding: const EdgeInsets.only(bottom: 24),
                    children: [
                      if (choices.isNotEmpty) ...[
                        _sectionTitle(context, 'yt-dlp formats'),
                        for (var i = 0; i < choices.length; i++)
                          _choiceTile(context, info!, choices[i], i == 0),
                      ],
                      if (videos.isNotEmpty) ...[
                        _sectionTitle(context, 'Found on the page'),
                        for (final entry in videos)
                          _mediaTile(context, entry.key, entry.value),
                      ],
                      if (images.isNotEmpty) ...[
                        _sectionTitle(context, 'Images'),
                        for (final entry in images.take(24))
                          _mediaTile(context, entry.key, entry.value),
                      ],
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _choiceTile(
    BuildContext context,
    YtdlpInfo info,
    YtdlpChoice choice,
    bool best,
  ) {
    final theme = Theme.of(context);
    return ListTile(
      dense: true,
      leading: Icon(
        choice.kind == 'audio'
            ? Icons.audiotrack_rounded
            : Icons.play_circle_outline_rounded,
      ),
      title: Row(
        children: [
          Flexible(
            child: Text(
              choice.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          if (best) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: theme.colorScheme.primaryContainer,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                'Best',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: theme.colorScheme.onPrimaryContainer,
                ),
              ),
            ),
          ],
        ],
      ),
      subtitle: Text(
        choice.detail,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: IconButton(
        tooltip: 'Download',
        onPressed: _busy ? null : () => _download(info, choice),
        icon: const Icon(Icons.download_rounded),
      ),
    );
  }

  Widget _sectionTitle(BuildContext context, String title) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 4),
      child: Text(
        title.toUpperCase(),
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.6,
          color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
        ),
      ),
    );
  }

  Widget _mediaTile(BuildContext context, String url, String kind) {
    final uri = Uri.tryParse(url);
    final host = uri?.host ?? '';
    final name = uri != null && uri.pathSegments.isNotEmpty
        ? Uri.decodeComponent(uri.pathSegments.last)
        : url;
    return ListTile(
      dense: true,
      leading: Icon(
        switch (kind) {
          'image' => Icons.image_outlined,
          'audio' => Icons.audiotrack_rounded,
          _ => Icons.movie_outlined,
        },
      ),
      title: Text(
        name.isEmpty ? host : name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(host, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: IconButton(
        tooltip: 'Download',
        onPressed: _busy ? null : () => _save(url, kind),
        icon: const Icon(Icons.download_rounded),
      ),
    );
  }
}

/// Scans the DOM, JSON-LD, meta tags and resource timings for media URLs and
/// keeps watching for lazy-loaded players.
const String _scannerJs = r'''
(function () {
  if (window.__redvScanner) { try { window.__redvRescan(); } catch (e) {} return; }
  window.__redvScanner = true;
  var seen = {};
  var mediaRe = /\.(mp4|m4v|webm|mov|m3u8|mp3|m4a|aac|ogg|wav|jpg|jpeg|png|webp|gif)(\?|#|$)/i;
  function kindOf(u) {
    var s = u.split('?')[0].split('#')[0].toLowerCase();
    if (/\.(mp4|m4v|webm|mov|m3u8)$/.test(s)) return 'video';
    if (/\.(mp3|m4a|aac|ogg|wav)$/.test(s)) return 'audio';
    if (/\.(jpg|jpeg|png|webp|gif)$/.test(s)) return 'image';
    return '';
  }
  function post(items) {
    if (!items.length) return;
    try { RedvMedia.postMessage(JSON.stringify(items)); } catch (e) {}
  }
  function add(url, kind) {
    if (!url) return;
    var abs;
    try { abs = new URL(url, location.href).href; } catch (e) { return; }
    if (!/^https?:/i.test(abs)) return;
    if (abs.length > 2000) return;
    var k = kind || kindOf(abs);
    if (!k) return;
    if (seen[abs]) return;
    seen[abs] = true;
    post([{ url: abs, kind: k }]);
  }
  function walk(node, depth) {
    if (!node || depth > 6) return;
    if (Array.isArray(node)) { for (var i = 0; i < node.length; i++) walk(node[i], depth + 1); return; }
    if (typeof node === 'object') {
      for (var key in node) {
        var value = node[key];
        if (typeof value === 'string') {
          if (/^(contentUrl|embedUrl|videoUrl|url)$/i.test(key) && mediaRe.test(value)) add(value);
        } else if (typeof value === 'object') {
          walk(value, depth + 1);
        }
      }
    }
  }
  function scan() {
    try {
      document.querySelectorAll('video').forEach(function (v) {
        if (v.src) add(v.src, 'video');
        if (v.currentSrc) add(v.currentSrc, 'video');
        v.querySelectorAll('source').forEach(function (s) { if (s.src) add(s.src, 'video'); });
      });
      document.querySelectorAll('audio').forEach(function (a) {
        if (a.src) add(a.src, 'audio');
        if (a.currentSrc) add(a.currentSrc, 'audio');
      });
      document.querySelectorAll('meta[property="og:video"],meta[property="og:video:url"],meta[property="og:video:secure_url"],meta[property="og:audio"]')
        .forEach(function (m) { add(m.content, 'video'); });
      document.querySelectorAll('a[href],img[src]').forEach(function (el) {
        var u = el.href || el.src || '';
        if (mediaRe.test(u)) add(u);
      });
      document.querySelectorAll('script[type="application/ld+json"]').forEach(function (s) {
        try { walk(JSON.parse(s.textContent), 0); } catch (e) {}
      });
      try {
        performance.getEntriesByType('resource').forEach(function (e) {
          if (mediaRe.test(e.name)) add(e.name);
        });
      } catch (e) {}
    } catch (e) {}
  }
  window.__redvRescan = scan;
  scan();
  try {
    var pending = null;
    new MutationObserver(function () {
      if (pending) return;
      pending = setTimeout(function () { pending = null; scan(); }, 1200);
    }).observe(document.documentElement, { childList: true, subtree: true, attributes: true, attributeFilter: ['src'] });
  } catch (e) {}
})();
''';

/// Hides common ad containers and stops pages from opening pop-up windows.
/// Runs after the scanner on every finished page while the ad blocker is on.
const String _blockerJs = r"""
(function () {
  if (window.__redvBlocker && typeof window.__redvBlocker === 'function') {
    try { window.__redvBlocker(); } catch (e) {}
    return;
  }
  window.__redvBlocker = true;
  try {
    window.open = function () { return null; };
  } catch (e) {}
  var selectors = [
    'iframe[src*="doubleclick"]',
    'iframe[src*="googlesyndication"]',
    'iframe[src*="adservice"]',
    'iframe[src*="amazon-adsystem"]',
    'iframe[src*="taboola"]',
    'iframe[src*="outbrain"]',
    'ins.adsbygoogle',
    '[id^="google_ads_"]',
    '[id^="div-gpt-ad"]',
    '[data-ad-slot]',
    '.adsbygoogle'
  ].join(',');
  var css = selectors + '{display:none!important;visibility:hidden!important;height:0!important;width:0!important;}';
  function inject() {
    try {
      if (document.getElementById('__redv_adblock')) return;
      var style = document.createElement('style');
      style.id = '__redv_adblock';
      style.textContent = css;
      (document.head || document.documentElement).appendChild(style);
    } catch (e) {}
  }
  window.__redvBlocker = inject;
  inject();
  try {
    new MutationObserver(function () {
      if (!document.getElementById('__redv_adblock')) inject();
    }).observe(document.documentElement, { childList: true, subtree: true });
  } catch (e) {}
})();
""";
