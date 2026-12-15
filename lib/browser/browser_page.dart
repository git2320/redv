import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../app.dart';
import '../core/config.dart';
import '../data/settings.dart';
import '../pinterest/pinterest_account.dart';
import '../pinterest/pinterest_cookies.dart';
import '../reddit/reddit_account.dart';
import '../services/download_service.dart';
import '../x/x_account.dart';
import '../x/x_cookies.dart';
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
class BrowserPage extends StatefulWidget {
  const BrowserPage({super.key});

  @override
  State<BrowserPage> createState() => _BrowserPageState();
}

class _BrowserPageState extends State<BrowserPage> {
  static const _desktopUserAgent =
      'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36';

  late final WebViewController _controller;
  final _address = TextEditingController();
  final _addressFocus = FocusNode();

  bool _canGoBack = false;
  bool _canGoForward = false;
  bool _loading = false;
  bool _desktop = false;
  int _progress = 0;
  String _url = '';
  String _title = '';
  String? _pageError;

  final Map<String, String> _media = {};
  YtdlpInfo? _info;
  bool _probing = false;
  String? _probeError;
  Timer? _probeTimer;
  bool _restoredSessions = false;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(AppConfig.userAgent)
      ..addJavaScriptChannel(
        'RedvMedia',
        onMessageReceived: _onMediaMessage,
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (value) {
            if (!mounted) return;
            setState(() {
              _progress = value;
              _loading = value > 0 && value < 100;
            });
          },
          onPageStarted: (url) {
            if (!mounted) return;
            _probeTimer?.cancel();
            setState(() {
              _url = url.startsWith('http') ? url : '';
              _title = '';
              _pageError = null;
              _info = null;
              _probeError = null;
              _media.clear();
            });
            if (url.startsWith('http')) _setAddress(url);
          },
          onPageFinished: (url) async {
            if (!mounted) return;
            await _refreshNavigation();
            if (!url.startsWith('http')) return;
            try {
              final title = await _controller.getTitle();
              if (mounted && title != null && title.trim().isNotEmpty) {
                setState(() => _title = title.trim());
              }
            } catch (_) {}
            await _injectScanner();
            _scheduleProbe(url);
          },
          onUrlChange: (change) {
            final url = change.url;
            if (url == null || !url.startsWith('http')) return;
            if (url == _url) return;
            setState(() => _url = url);
            _setAddress(url);
            _scheduleProbe(url);
          },
          onNavigationRequest: _onNavigationRequest,
          onWebResourceError: (error) {
            if (error.isForMainFrame != true) return;
            if (!mounted) return;
            setState(() => _pageError = error.description);
          },
        ),
      );

    _address.addListener(() {
      if (mounted) setState(() {});
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _restoreSessions());
  }

  @override
  void dispose() {
    _probeTimer?.cancel();
    _address.dispose();
    _addressFocus.dispose();
    super.dispose();
  }

  String get _userAgent =>
      _desktop ? _desktopUserAgent : AppConfig.userAgent;

  void _goHome() {
    _probeTimer?.cancel();
    setState(() {
      _url = '';
      _title = '';
      _media.clear();
      _info = null;
      _probeError = null;
      _pageError = null;
      _address.clear();
    });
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

  Future<void> _refreshNavigation() async {
    try {
      final back = await _controller.canGoBack();
      final forward = await _controller.canGoForward();
      if (!mounted) return;
      setState(() {
        _canGoBack = back;
        _canGoForward = forward;
      });
    } catch (_) {}
  }

  void _setAddress(String url) {
    if (_addressFocus.hasFocus) return;
    if (_address.text == url) return;
    _address.text = url;
  }

  Future<NavigationDecision> _onNavigationRequest(
    NavigationRequest request,
  ) async {
    final url = request.url;
    if (url.startsWith('http') || url.startsWith('about:')) {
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

  Future<void> _submitAddress() async {
    var text = _address.text.trim();
    if (text.isEmpty) return;
    if (text.startsWith('http')) {
      // Already a full link.
    } else if (RegExp(r'^[\w-]+(\.[\w-]+)+([/?#].*)?$').hasMatch(text)) {
      text = 'https://$text';
    } else {
      text = 'https://duckduckgo.com/?q=${Uri.encodeQueryComponent(text)}';
    }
    _addressFocus.unfocus();
    await _restoreSessions();
    await _controller.loadRequest(Uri.parse(text));
  }

  Future<void> _openUrl(String url) async {
    _addressFocus.unfocus();
    await _restoreSessions();
    await _controller.loadRequest(Uri.parse(url));
  }

  Future<void> _injectScanner() async {
    try {
      await _controller.runJavaScript(_scannerJs);
    } catch (_) {}
  }

  void _onMediaMessage(JavaScriptMessage message) {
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
        if (_media[url] == value) continue;
        if (_media.length >= 80) break;
        _media[url] = value;
        changed = true;
      }
      if (changed && mounted) setState(() {});
    } catch (_) {}
  }

  bool get _hasVideoMedia =>
      _media.values.any((kind) => kind == 'video' || kind == 'audio');

  void _scheduleProbe(String url) {
    if (!url.startsWith('http')) return;
    _probeTimer?.cancel();
    final settings = context.read<Settings>();
    if (!settings.autoDetectVideos) return;
    _probeTimer = Timer(const Duration(milliseconds: 1600), () {
      if (!mounted || _url != url) return;
      if (!_looksLikeVideoPage(url) && !_hasVideoMedia) return;
      unawaited(_probe(url: url, silent: true));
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

  Future<void> _probe({String? url, bool silent = false}) async {
    final target = url ?? _url;
    if (!target.startsWith('http')) {
      if (!silent) showSnack(context, 'Open a web page first.');
      return;
    }
    if (_probing) return;
    setState(() {
      _probing = true;
      _probeError = null;
    });
    try {
      final info =
          await YtdlpService.instance.probe(target, refresh: !silent);
      if (!mounted || _url != target) return;
      setState(() => _info = info);
    } catch (e) {
      if (!mounted) return;
      final message = e is YtdlpException ? e.message : '$e';
      setState(() => _probeError = message);
      if (!silent) showSnack(context, message);
    } finally {
      if (mounted) setState(() => _probing = false);
    }
  }

  Future<void> _downloadYtdlp(YtdlpInfo info, YtdlpChoice choice) async {
    final link = YtdlpLink(
      pageUrl: info.pageUrl.isEmpty ? _url : info.pageUrl,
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

  Future<void> _downloadMedia(String url, String kind) async {
    final link = MediaLink(
      url: url,
      kind: kind,
      referer: _url,
      title: _title.isEmpty ? _hostOf(_url) : _title,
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
    final url = _url;
    // Give the page one last scan so media added by a player that just started
    // shows up in the sheet.
    try {
      await _controller.runJavaScript(
        'window.__redvRescan && window.__redvRescan();',
      );
      await Future<void>.delayed(const Duration(milliseconds: 250));
    } catch (_) {}
    if (!mounted) return;
    if (url.startsWith('http') && _info == null && !_probing) {
      unawaited(_probe(url: url, silent: true));
    }
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _MediaSheet(
        pageUrl: url,
        pageTitle: _title,
        media: Map.of(_media),
        info: _info,
        probeError: _probeError,
        onInfo: (info) {
          if (mounted) setState(() => _info = info);
        },
        onDownloadYtdlp: _downloadYtdlp,
        onDownloadMedia: _downloadMedia,
      ),
    );
  }

  Future<void> _toggleDesktop() async {
    setState(() => _desktop = !_desktop);
    await _controller.setUserAgent(_userAgent);
    await _controller.reload();
  }

  Future<void> _openMenu(String value) async {
    switch (value) {
      case 'scan':
        await _probe();
        return;
      case 'media':
        await _openMediaSheet();
        return;
      case 'desktop':
        await _toggleDesktop();
        return;
      case 'auto':
        final settings = context.read<Settings>();
        await settings.setAutoDetectVideos(!settings.autoDetectVideos);
        return;
      case 'external':
        final uri = Uri.tryParse(_url);
        if (uri != null && _url.isNotEmpty) {
          await launchUrl(uri, mode: LaunchMode.externalApplication);
        }
        return;
      case 'copy':
        if (_url.isNotEmpty) {
          await Clipboard.setData(ClipboardData(text: _url));
          if (mounted) showSnack(context, 'Link copied');
        }
        return;
      case 'queue':
        if (_url.isEmpty) return;
        final added = await context.read<DownloadService>().enqueue(_url);
        if (!mounted) return;
        showSnack(
          context,
          added == 0
              ? 'This page is already saved or queued.'
              : 'Added this page to the queue',
        );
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

  int get _videoCount {
    final mediaVideos = _media.values
        .where((kind) => kind == 'video' || kind == 'audio')
        .length;
    final ytdlpVideos =
        _info?.choices().where((c) => c.kind == 'video').length ?? 0;
    return mediaVideos + ytdlpVideos;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final settings = context.watch<Settings>();
    final showStart = _url.isEmpty;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 4,
        title: Row(
          children: [
            IconButton(
              tooltip: 'Back',
              onPressed: _canGoBack ? () => _controller.goBack() : null,
              icon: const Icon(Icons.arrow_back_rounded),
            ),
            IconButton(
              tooltip: 'Forward',
              onPressed: _canGoForward ? () => _controller.goForward() : null,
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
                  suffixIcon: _address.text.isEmpty
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.close_rounded, size: 18),
                          onPressed: _address.clear,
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
              onPressed: () => _controller.reload(),
              icon: const Icon(Icons.refresh_rounded),
            ),
            PopupMenuButton<String>(
              onSelected: _openMenu,
              itemBuilder: (context) => [
                const PopupMenuItem(
                  value: 'scan',
                  child: Text('Scan with yt-dlp'),
                ),
                const PopupMenuItem(
                  value: 'media',
                  child: Text('Media on this page'),
                ),
                const PopupMenuItem(
                  value: 'queue',
                  child: Text('Add this page to queue'),
                ),
                PopupMenuItem(
                  value: 'desktop',
                  child: Text(_desktop ? 'Mobile site' : 'Desktop site'),
                ),
                CheckedPopupMenuItem(
                  value: 'auto',
                  checked: settings.autoDetectVideos,
                  child: const Text('Auto-detect videos'),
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
                  value: 'update',
                  child: Text('Update yt-dlp engine'),
                ),
              ],
            ),
          ],
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(3),
          child: _loading
              ? LinearProgressIndicator(
                  value: _progress <= 0 ? null : _progress / 100,
                  minHeight: 2,
                )
              : const SizedBox(height: 2),
        ),
      ),
      body: Column(
        children: [
          if (showStart)
            Expanded(
              child: _StartPanel(
                onOpen: _openUrl,
                onSearch: (query) {
                  _address.text = query;
                  _submitAddress();
                },
              ),
            )
          else
            Expanded(
              child: Stack(
                children: [
                  WebViewWidget(controller: _controller),
                  if (_pageError != null)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: Material(
                        color: theme.colorScheme.errorContainer,
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Text(
                            _pageError!,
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
            url: _url,
            videoCount: _videoCount,
            probing: _probing,
            onOpenMedia: _openMediaSheet,
            onScan: _probe,
            onHome: _goHome,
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
    required this.onOpenMedia,
    required this.onScan,
    required this.onHome,
  });

  final String url;
  final int videoCount;
  final bool probing;
  final VoidCallback onOpenMedia;
  final Future<void> Function() onScan;
  final VoidCallback onHome;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final host = Uri.tryParse(url)?.host ?? '';
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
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
              onPressed: onHome,
              icon: const Icon(Icons.home_outlined),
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
  const _StartPanel({required this.onOpen, required this.onSearch});

  final Future<void> Function(String url) onOpen;
  final void Function(String query) onSearch;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    const sites = [
      ('Reddit', 'https://www.reddit.com/', Icons.forum_outlined),
      ('X', 'https://x.com/', Icons.tag_rounded),
      ('Pinterest', 'https://www.pinterest.com/', Icons.push_pin_outlined),
      ('YouTube', 'https://m.youtube.com/', Icons.play_circle_outline_rounded),
    ];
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
        const SizedBox(height: 26),
        Text(
          'Quick search',
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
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
