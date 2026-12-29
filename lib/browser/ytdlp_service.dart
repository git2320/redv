import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:webview_flutter/webview_flutter.dart';

import '../data/models.dart';
import '../reddit/reddit_client.dart';
import 'ytdlp_info.dart';
import 'ytdlp_link.dart';

class YtdlpException implements Exception {
  YtdlpException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Dart side of the bundled yt-dlp probe (see `YtdlpBridge.kt`).
///
/// The browser asks yt-dlp what a page offers, then queues a [YtdlpLink] for
/// the chosen rendition. The queue probes again right before downloading,
/// because the direct media URLs yt-dlp returns expire quickly.
class YtdlpService {
  YtdlpService._();

  static final YtdlpService instance = YtdlpService._();

  static const MethodChannel _channel = MethodChannel('com.redv/ytdlp');
  static const Duration _cacheTtl = Duration(minutes: 3);

  final Map<String, _Probe> _cache = {};
  final Map<String, Future<YtdlpInfo>> _inflight = {};

  /// Cookies read from the shared WebView store, per site host. They are sent
  /// as a `Cookie` header to same-site media hosts and written to a Netscape
  /// cookie file for yt-dlp, so logged-in pages resolve privately.
  final Map<String, Map<String, String>> _cookies = {};

  String? _version;
  Future<String>? _initializing;

  /// The yt-dlp version string, or null before [init] finished.
  String? get version => _version;

  bool get ready => _version != null;

  /// Starts the bundled yt-dlp build. The first call unpacks Python into the
  /// app's private storage, which can take a while on a cold install.
  Future<String> init() {
    final version = _version;
    if (version != null) return Future.value(version);
    final running = _initializing;
    if (running != null) return running;
    final future = _start();
    _initializing = future;
    return future;
  }

  Future<String> _start() async {
    try {
      final value = await _channel.invokeMethod<String>('init');
      final version = (value ?? '').trim();
      _version = version.isEmpty ? 'yt-dlp' : version;
      return _version!;
    } catch (error) {
      throw _translate(error);
    } finally {
      _initializing = null;
    }
  }

  /// Updates the bundled yt-dlp script from the internet (the Python runtime
  /// stays). Useful when a site changes and extraction starts failing.
  Future<String> update() async {
    await init();
    try {
      final value = await _channel.invokeMethod<String>('update');
      final version = (value ?? '').trim();
      if (version.isNotEmpty) _version = version;
      _cache.clear();
      return _version ?? 'yt-dlp';
    } catch (error) {
      throw _translate(error);
    }
  }

  /// Probes [pageUrl] and caches the answer briefly, so opening the media sheet
  /// several times does not start yt-dlp again. A probe already running for the
  /// same page is shared instead of started twice.
  Future<YtdlpInfo> probe(String pageUrl, {bool refresh = false}) async {
    final url = pageUrl.trim();
    if (!url.startsWith('http')) {
      throw YtdlpException('Open a web page first.');
    }
    final cached = _cache[url];
    if (!refresh && cached != null && cached.isFresh) return cached.info;
    final running = _inflight[url];
    if (!refresh && running != null) return running;
    final future = _load(url);
    _inflight[url] = future;
    try {
      return await future;
    } finally {
      if (identical(_inflight[url], future)) _inflight.remove(url);
    }
  }

  Future<YtdlpInfo> _load(String url) async {
    await init();
    final cookieFile = await _exportCookies(url);
    final payload = <String, Object?>{'url': url};
    if (cookieFile != null) payload['cookies'] = cookieFile;
    String body;
    try {
      body = await _channel.invokeMethod<String>('probe', payload) ?? '';
    } catch (error) {
      throw _translate(error);
    }
    final info = YtdlpInfo.fromJson(body);
    if (info == null) {
      throw YtdlpException('yt-dlp found no downloadable media on this page.');
    }
    if (info.choices().isEmpty) {
      throw YtdlpException(
        'This page only offers a stream format that redv cannot download.',
      );
    }
    _cache[url] = _Probe(info, DateTime.now().add(_cacheTtl));
    return info;
  }

  /// Turns a queued [YtdlpLink] into concrete media URLs, refreshing the probe
  /// so expired CDN links are replaced.
  Future<ResolvedMedia?> resolve(YtdlpLink link) async {
    final info = await probe(link.pageUrl, refresh: true);
    final choice = info.choiceFor(link.formatId);
    if (choice == null) return null;
    final headers = <String, String>{...choice.format.headers};
    final cookie = _cookieHeader(link.pageUrl, choice.format.url);
    if (cookie.isNotEmpty) headers.putIfAbsent('Cookie', () => cookie);
    if (_sameSite(link.pageUrl, choice.format.url)) {
      headers.putIfAbsent('Referer', () => link.pageUrl);
    }
    final title = info.title.isNotEmpty ? info.title : (link.title ?? 'Video');
    final audio = choice.audio;
    if (choice.kind == 'audio') {
      return ResolvedMedia(
        title: title,
        kind: MediaKind.audio,
        videoUrl: choice.format.url,
        durationMs: info.durationMs,
        headers: headers,
      );
    }
    final audioUrl = audio == null ? null : audio.url;
    final isGif = choice.format.ext.toLowerCase() == 'gif';
    return ResolvedMedia(
      title: title,
      kind: isGif ? MediaKind.gif : MediaKind.video,
      videoUrl: choice.format.url,
      audioUrl: audioUrl,
      durationMs: info.durationMs,
      width: choice.format.width,
      height: choice.format.height,
      headers: headers,
      needsConversion: !isGif && choice.format.isHls,
    );
  }

  /// Turns a [MediaLink] entry into a downloadable file.
  ///
  /// Cookies are read fresh, because the HTTP cache is empty after a restart
  /// and many logged-in CDNs reject a hotlink without the page session.
  Future<ResolvedMedia> resolveMedia(
    String url,
    String kind, {
    String? referer,
  }) async {
    final headers = <String, String>{};
    if (referer != null && referer.isNotEmpty) {
      if (!_cookies.containsKey(_hostKey(referer))) {
        await _exportCookies(referer);
      }
      headers['Referer'] = referer;
      final cookie = _cookieHeader(referer, url);
      if (cookie.isNotEmpty) headers['Cookie'] = cookie;
    }
    final path = Uri.tryParse(url)?.path ?? url;
    final isHls = path.endsWith('.m3u8');
    final mediaKind = switch (kind) {
      'audio' => MediaKind.audio,
      'image' => MediaKind.image,
      'gif' => MediaKind.gif,
      _ => MediaKind.video,
    };
    final name = p.basenameWithoutExtension(path);
    final title = name.isEmpty ? 'Web media' : _decode(name);
    return ResolvedMedia(
      title: title,
      kind: mediaKind,
      videoUrl: mediaKind == MediaKind.image ? null : url,
      images: mediaKind == MediaKind.image ? [url] : const [],
      headers: headers,
      needsConversion: mediaKind == MediaKind.video && isHls,
    );
  }

  /// Reads the WebView cookies for [pageUrl] into a Netscape cookie file so
  /// yt-dlp sees the same logged-in session as the in-app browser.
  Future<String?> _exportCookies(String pageUrl) async {
    final uri = Uri.tryParse(pageUrl);
    if (uri == null || uri.host.isEmpty) return null;
    try {
      final domain = Uri(
        scheme: uri.scheme.isEmpty ? 'https' : uri.scheme,
        host: uri.host,
      );
      final cookies = await WebViewCookieManager().getCookies(domain: domain);
      if (cookies.isEmpty) return null;
      final jar = <String, String>{
        for (final cookie in cookies) cookie.name: cookie.value,
      };
      if (jar.isEmpty) return null;
      _cookies[uri.host] = jar;
      final buffer = StringBuffer('# Netscape HTTP Cookie File\n');
      for (final cookie in cookies) {
        final host = cookie.domain.isNotEmpty
            ? cookie.domain
            : (uri.host.startsWith('www.')
                  ? '.${uri.host.substring(4)}'
                  : uri.host);
        final path = cookie.path.isEmpty ? '/' : cookie.path;
        buffer.writeln(
          [
            host,
            host.startsWith('.') ? 'TRUE' : 'FALSE',
            path,
            'FALSE',
            '4102444800',
            cookie.name,
            cookie.value,
          ].join('\t'),
        );
      }
      final dir = Directory(p.join(Directory.systemTemp.path, 'redv_ytdlp'));
      await dir.create(recursive: true);
      final file = File(p.join(dir.path, 'cookies_${uri.host}.txt'));
      await file.writeAsString(buffer.toString());
      return file.path;
    } catch (_) {
      // No WebView session (or no WebView plugin yet) is not fatal: public
      // pages resolve without cookies.
      return null;
    }
  }

  /// A `Cookie` header for [mediaUrl] when it shares a site with [pageUrl].
  String _cookieHeader(String pageUrl, String mediaUrl) {
    if (!_sameSite(pageUrl, mediaUrl)) return '';
    final jar = _cookies[_hostKey(pageUrl)] ?? const <String, String>{};
    if (jar.isEmpty) return '';
    return jar.entries.map((entry) => '${entry.key}=${entry.value}').join('; ');
  }

  static String _hostKey(String url) => Uri.tryParse(url)?.host ?? '';

  /// True when both URLs belong to the same registrable domain, where sending
  /// the page's cookies to the media host is expected.
  static bool _sameSite(String pageUrl, String mediaUrl) {
    final pageHost = _hostKey(pageUrl);
    final mediaHost = _hostKey(mediaUrl);
    if (pageHost.isEmpty || mediaHost.isEmpty) return false;
    if (pageHost == mediaHost) return true;
    final base = _baseDomain(pageHost);
    return base == _baseDomain(mediaHost);
  }

  static String _baseDomain(String host) {
    final parts = host.split('.');
    if (parts.length <= 2) return host;
    // Country-code second levels such as co.uk keep three labels.
    const second = {'co', 'com', 'org', 'net', 'gov', 'ac'};
    if (second.contains(parts[parts.length - 2])) {
      return parts.sublist(parts.length - 3).join('.');
    }
    return parts.sublist(parts.length - 2).join('.');
  }

  static String _decode(String value) {
    try {
      return Uri.decodeComponent(value);
    } catch (_) {
      return value;
    }
  }

  static YtdlpException _translate(Object error) {
    if (error is YtdlpException) return error;
    if (error is PlatformException) {
      final message = (error.message ?? '').trim();
      return YtdlpException(
        message.isEmpty ? 'yt-dlp failed.' : _firstLines(message),
      );
    }
    if (error is MissingPluginException) {
      return YtdlpException('The yt-dlp engine is only available on Android.');
    }
    return YtdlpException('yt-dlp failed: $error');
  }

  static String _firstLines(String message) {
    final lines = message
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList(growable: false);
    if (lines.isEmpty) return 'yt-dlp failed.';
    final text = lines.last.startsWith('ERROR:') ? lines.last : lines.first;
    return text.length > 300 ? '${text.substring(0, 300)}…' : text;
  }
}

class _Probe {
  const _Probe(this.info, this.expires);

  final YtdlpInfo info;
  final DateTime expires;

  bool get isFresh => DateTime.now().isBefore(expires);
}
