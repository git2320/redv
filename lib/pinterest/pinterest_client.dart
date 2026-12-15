import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../core/app_logger.dart';
import '../core/config.dart';
import '../data/models.dart';
import '../reddit/link_parser.dart';
import '../reddit/reddit_client.dart';

class PinterestException implements Exception {
  PinterestException(this.message, {this.code});
  final String message;
  final int? code;

  @override
  String toString() => message;
}

class PinterestMedia {
  const PinterestMedia({
    required this.url,
    required this.kind,
    this.thumbUrl,
    this.width = 0,
    this.height = 0,
    this.durationMs = 0,
    this.needsConversion = false,
  });

  final String url;
  final MediaKind kind;
  final String? thumbUrl;
  final int width;
  final int height;
  final int durationMs;

  /// True when [url] is an HLS playlist that must be remuxed to MP4.
  final bool needsConversion;
}

class PinterestPin {
  const PinterestPin({
    required this.id,
    required this.author,
    required this.title,
    required this.url,
    required this.media,
    this.createdAt,
  });

  final String id;
  final String author;
  final String title;
  final String url;
  final List<PinterestMedia> media;
  final DateTime? createdAt;
}

/// Resolves Pinterest pins into direct files.
///
/// Pinterest used to embed a JSON-LD `SocialMediaPosting` block in every pin
/// page. That block is now missing on many pins, especially secret-board and
/// video pins, but the same data is still server-rendered into the page: the
/// `__PWS_INITIAL_PROPS__` Redux state and the streamed `v3GetPinQuery` result
/// blobs both carry the pin's images, videos and author. All three sources are
/// read here. The in-app login is only used to open the saved pins page (and to
/// reach pins that are not public).
class PinterestClient {
  PinterestClient({this.cookie, this.pageLoader});

  late final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 20),
      receiveTimeout: const Duration(seconds: 40),
      followRedirects: true,
      maxRedirects: 5,
      headers: {
        'User-Agent': AppConfig.userAgent,
        'Accept':
            'text/html,application/xhtml+xml,application/json;q=0.9,*/*;q=0.8',
        'Accept-Language': 'en-US,en;q=0.9',
        'Referer': 'https://www.pinterest.com/',
      },
    ),
  );

  /// Supplies the saved Pinterest cookie jar, so private or secret pins can be
  /// read as well as public ones.
  final String? Function()? cookie;

  /// Loads one pin page. Tests replace this to exercise the cache and retry
  /// rules without touching the network.
  @visibleForTesting
  final Future<String> Function(String url, String? cookie)? pageLoader;

  /// Pin pages already parsed in this session. The saved-pin import fetches a
  /// pin once and then queues it; the download worker resolves the same pin
  /// again, so this saves a second full page fetch per pin.
  final Map<String, _CachedPin> _cache = {};
  static const _cacheTtl = Duration(minutes: 30);
  static const _cacheLimit = 400;

  static final _pinPath = RegExp(r'/pin/(?:[^/]*?--)?(\d{5,30})');
  static final _pinQuery = RegExp(r'[?&]pin_id=(\d{5,30})');
  static final _trailingId = RegExp(r'/(\d{15,30})/?$');
  static final _videoFile = RegExp(
    r'https://v[0-9]*\.pinimg\.com/videos/[A-Za-z0-9/._-]+\.(?:mp4|m3u8)',
  );
  static final _ogImage = RegExp(
    r'<meta[^>]+(?:property|name)="og:image"[^>]+content="([^"]+)"'
    r'|<meta[^>]+content="([^"]+)"[^>]+(?:property|name)="og:image"',
    caseSensitive: false,
  );
  static final _ogTitle = RegExp(
    r'<meta[^>]+(?:property|name)="og:title"[^>]+content="([^"]+)"'
    r'|<meta[^>]+content="([^"]+)"[^>]+(?:property|name)="og:title"',
    caseSensitive: false,
  );
  static final _titleTag = RegExp(
    r'<title[^>]*>(.*?)</title>',
    caseSensitive: false,
    dotAll: true,
  );

  static bool isPinterestHost(String url) {
    final host = _host(url);
    return host == 'pin.it' ||
        host.endsWith('.pin.it') ||
        RegExp(r'(^|\.)pinterest\.[a-z.]+$').hasMatch(host);
  }

  static bool isPinimgHost(String url) {
    final host = _host(url);
    return host == 'pinimg.com' || host.endsWith('.pinimg.com');
  }

  static String _host(String url) {
    final value = url.trim();
    if (value.isEmpty) return '';
    final parsed = Uri.tryParse(
      value.contains('://') ? value : 'https://$value',
    );
    return parsed?.host.toLowerCase() ?? '';
  }

  static String? extractPinId(String url) {
    final value = url.trim();
    if (value.isEmpty) return null;
    final path = _pinPath.firstMatch(value);
    if (path != null) return path.group(1);
    final query = _pinQuery.firstMatch(value);
    if (query != null) return query.group(1);
    // Secret and private boards often link a pin as
    // `/<user>/<board>/<pin-id>/` instead of `/pin/<pin-id>/`.
    final parsed = Uri.tryParse(
      value.contains('://')
          ? value
          : 'https://${value.replaceFirst(RegExp(r'^/+'), '')}',
    );
    final pathOnly = parsed?.path ?? value.split('?').first;
    return _trailingId.firstMatch(pathOnly)?.group(1);
  }

  static String pinUrl(String id) => 'https://www.pinterest.com/pin/$id/';

  /// Turns a bare numeric pin id into its canonical page URL. Returns null for
  /// anything that is not a pin id, so callers can keep their original input.
  static String? pinUrlFromId(String value) {
    final id = value.trim();
    if (!RegExp(r'^\d{15,30}$').hasMatch(id)) return null;
    return pinUrl(id);
  }

  /// Stable key for a pin, so the many link forms of one pin compare as equal.
  static String pinKey(String url) {
    final id = extractPinId(url.trim());
    return id == null ? _withoutFragment(url.trim()) : 'pin:$id';
  }

  static bool isSamePin(String a, String b) {
    final key = pinKey(a);
    return key.isNotEmpty && key == pinKey(b);
  }

  /// Profile path for a username.
  static String? savedUrlFor(String? username) {
    var name = (username ?? '').trim();
    while (name.startsWith('@')) {
      name = name.substring(1);
    }
    if (name.isEmpty) return null;
    return 'https://www.pinterest.com/$name/_saved/';
  }

  /// Profile board tab, used by the import to find every saved board when the
  /// saved tab does not render its board grid.
  static String? boardsUrlFor(String? username) {
    var name = (username ?? '').trim();
    while (name.startsWith('@')) {
      name = name.substring(1);
    }
    if (name.isEmpty) return null;
    return 'https://www.pinterest.com/$name/boards/';
  }

  /// Stable key for a direct media file.
  ///
  /// Pinterest mirrors every image under several size folders (`236x`, `474x`,
  /// `736x`, `originals`), so those are all mapped to the original file. Videos
  /// keep their resolution path because each variant is a different file.
  static String mediaKey(String url) {
    final value = url.trim();
    if (value.isEmpty) return '';
    final parsed = Uri.tryParse(value);
    if (parsed == null) return value;
    final uri = parsed.removeFragment();
    if (uri.host.toLowerCase() == 'i.pinimg.com') {
      final path = uri.path.replaceFirst(RegExp(r'^/\d+x[^/]*/'), '/originals/');
      return 'https://i.pinimg.com$path';
    }
    return uri.toString();
  }

  static String _withoutFragment(String value) {
    final uri = Uri.tryParse(value);
    return uri?.removeFragment().toString() ?? value;
  }

  /// Resolves a pin link or a direct pinimg file into the generic model.
  Future<ResolvedMedia> resolve(String rawInput) async {
    final input = LinkParser.extractUrl(rawInput) ?? rawInput.trim();
    var target = input;
    if (!target.contains('://')) {
      target = 'https://${target.replaceFirst(RegExp(r'^/+'), '')}';
    }

    if (_host(target) == 'pin.it') {
      try {
        final jar = cookie?.call();
        final response = await _dio.get<dynamic>(
          target,
          options: Options(
            responseType: ResponseType.plain,
            validateStatus: (_) => true,
            headers: {
              if (jar != null && jar.trim().isNotEmpty) 'Cookie': jar.trim(),
            },
          ),
        );
        target = response.realUri.toString();
      } catch (_) {
        // The id check below reports the usual link error.
      }
    }

    final id = extractPinId(target);
    if (id == null) {
      if (isPinimgHost(target) &&
          (LinkParser.isMediaFile(target) || _isHls(target))) {
        return _direct(target);
      }
      throw PinterestException(
        'Paste a Pinterest pin link, for example '
        'https://www.pinterest.com/pin/1234567890/.',
      );
    }

    final pin = await fetchPin(id, pageUrl: target);
    if (pin.media.isEmpty) {
      throw PinterestException('This pin has no media redv can download.');
    }

    final videos = pin.media.where((e) => e.kind != MediaKind.image);
    if (videos.isNotEmpty) {
      final video = videos.first;
      return ResolvedMedia(
        title: pin.title,
        kind: video.kind,
        author: pin.author,
        subreddit: 'Pinterest',
        videoUrl: video.url,
        durationMs: video.durationMs,
        width: video.width,
        height: video.height,
        needsConversion: video.needsConversion,
      );
    }

    return ResolvedMedia(
      title: pin.title,
      kind: MediaKind.image,
      author: pin.author,
      subreddit: 'Pinterest',
      images: pin.media.map((e) => e.url).toList(growable: false),
    );
  }

  /// Reads one pin page and returns the media attached to it.
  ///
  /// [pageUrl] is the link the pin was found under. Secret-board pins are
  /// sometimes only served at that board path, so it is tried before the
  /// canonical `/pin/<id>/` address. The page is cached for the session, so the
  /// import and the download worker share one fetch per pin. Pass [refresh] to
  /// ask Pinterest again, for example after a stale session cookie.
  Future<PinterestPin> fetchPin(
    String id, {
    String? pageUrl,
    bool refresh = false,
  }) async {
    if (!RegExp(r'^\d{5,30}$').hasMatch(id)) {
      throw PinterestException('That is not a valid Pinterest pin id.');
    }

    final cached = _cache[id];
    if (!refresh && cached != null && cached.isFresh) return cached.pin;
    if (cached != null) _cache.remove(id);

    final urls = <String>[];
    final preferred = _preferredPageUrl(id, pageUrl);
    if (preferred != null) urls.add(preferred);
    final canonical = pinUrl(id);
    if (!urls.contains(canonical)) urls.add(canonical);

    Object? lastError;
    int? lastCode;
    for (var index = 0; index < urls.length; index++) {
      final target = urls[index];
      // Status from a previous address must not stop retries on this one.
      lastCode = null;
      var sessionExpired = false;
      for (var retry = 0; retry < 2; retry++) {
        final jar = cookie?.call();
        try {
          final html = await (pageLoader ?? _loadPinPage)(target, jar);
          final pin = parsePinPage(html, id);
          if (pin != null && pin.media.isNotEmpty) {
            _remember(id, pin);
            return pin;
          }
          AppLogger.log(
            'pinterest',
            'pin $id page failed: ${describePage(html)} ($target)',
          );
          lastError = 'no media in page';
        } on PinterestException catch (e) {
          lastError = e.message;
          lastCode = e.code;
          if (lastCode == 401) sessionExpired = true;
          AppLogger.log(
            'pinterest',
            'pin $id fetch failed (${e.code ?? '-'}): ${e.message}',
          );
        } on DioException catch (e) {
          lastCode = e.response?.statusCode;
          lastError = lastCode ?? e.type.name;
          AppLogger.log(
            'pinterest',
            'pin $id network failed: $lastError ($target)',
          );
        } catch (e) {
          lastError = e;
          AppLogger.log('pinterest', 'pin $id unexpected error: $e');
        }
        // A missing or forbidden page will not improve by asking again; move
        // to the next address (for example the canonical /pin/<id>/ page).
        if (lastCode == 401 || lastCode == 403 || lastCode == 404) break;
        if (retry == 0) {
          await Future<void>.delayed(
            lastCode == 429
                ? const Duration(milliseconds: 1200)
                : const Duration(milliseconds: 200),
          );
        }
      }
      // An expired login will not answer differently at another address.
      if (sessionExpired) break;
    }

    throw PinterestException(
      lastCode == 401
          ? 'Pinterest asked you to log in again. Reconnect your Pinterest '
                'account to download private or secret pins.'
          : 'Pinterest did not return this pin ($lastError). It may be '
                'deleted, secret, or the link may be wrong.',
      code: lastCode,
    );
  }

  /// Returns [pageUrl] only when it is a Pinterest address for [id], so a
  /// malformed link cannot send the session cookie to another site.
  static String? _preferredPageUrl(String id, String? pageUrl) {
    final value = (pageUrl ?? '').trim();
    if (value.isEmpty) return null;
    if (!isPinterestHost(value)) return null;
    if (extractPinId(value) != id) return null;
    return value;
  }

  /// Fetches one pin page with the saved session attached.
  Future<String> _loadPinPage(String url, String? jar) async {
    final response = await _dio.get<String>(
      url,
      options: Options(
        responseType: ResponseType.plain,
        headers: {
          if (jar != null && jar.trim().isNotEmpty) 'Cookie': jar.trim(),
        },
        validateStatus: (_) => true,
      ),
    );
    final code = response.statusCode ?? 0;
    // A private or secret pin redirects to the login page when the session is
    // missing or expired, even though the status is 200.
    if (response.realUri.path.startsWith('/login')) {
      throw PinterestException(
        'Pinterest asked you to log in again.',
        code: 401,
      );
    }
    if (code == 429) {
      throw PinterestException(
        'Pinterest is rate limiting the import. Try again in a minute.',
        code: 429,
      );
    }
    if (code >= 400) {
      throw PinterestException('Pinterest answered $code.', code: code);
    }
    return response.data ?? '';
  }

  void _remember(String id, PinterestPin pin) {
    _cache.remove(id);
    if (_cache.length >= _cacheLimit) _cache.remove(_cache.keys.first);
    _cache[id] = _CachedPin(pin, DateTime.now().add(_cacheTtl));
  }

  /// Drops one cached pin, so the next retry asks Pinterest again.
  void forget(String id) => _cache.remove(id);

  /// Stores a pin resolved outside the page fetch (by the import WebView, with
  /// the live session), so the download worker reuses it instead of asking
  /// Pinterest again.
  void rememberPin(PinterestPin pin) => _remember(pin.id, pin);

  /// Parses the JSON-LD block, the visible metadata and the server-rendered
  /// pin state embedded in a pin page.
  static PinterestPin? parsePinPage(String html, String fallbackId) {
    if (html.isEmpty) return null;

    final data = _leafSnippet(html);
    final pins = _embeddedPins(html, fallbackId);
    return _buildPin(fallbackId, data: data, pins: pins, html: html);
  }

  /// Parses a pin returned by Pinterest's own `PinResource` or `/_/graphql/`
  /// endpoints, which the import WebView requests with the live session. These
  /// answers stay reachable for secret pins whose HTML page renders no data.
  static PinterestPin? parsePinJson(String body, String id) {
    if (body.trim().isEmpty) return null;
    final decoded = _jsonDecode(body);
    if (decoded == null) return null;
    final found = <Map<String, dynamic>>[];
    _collectPins(decoded, found);
    if (found.isEmpty) return null;
    final matching = found.where((pin) => _pinId(pin) == id).toList();
    final pins = matching.isNotEmpty ? matching : found;
    return _buildPin(id, data: null, pins: pins);
  }

  /// Short description of a fetched pin page for the debug log.
  static String describePage(String html) {
    if (html.trim().isEmpty) return 'empty page';
    return [
      '${html.length} bytes',
      if (html.contains('__PWS_INITIAL_PROPS__')) 'props',
      if (html.contains('v3GetPinQuery')) 'v3',
      if (html.contains('leaf-snippet')) 'leaf',
      if (RegExp(r'"isAppShell"\s*:\s*true').hasMatch(html)) 'app-shell',
      if (!html.contains('og:image')) 'no-og',
    ].join(', ');
  }

  static PinterestPin? _buildPin(
    String fallbackId, {
    required Map<String, dynamic>? data,
    required List<Map<String, dynamic>> pins,
    String html = '',
  }) {
    var title = _text(data?['headline']);
    if (title.isEmpty) title = _firstText(pins.map(_pinTitle));
    if (title.isEmpty) title = _meta(_ogTitle, html);
    if (title.isEmpty) {
      final tag = _titleTag.firstMatch(html)?.group(1) ?? '';
      title = _unescape(tag).split(' | ').first.trim();
    }

    var author = _jsonLdAuthor(data?['author']);
    if (author.isEmpty) author = _firstText(pins.map(_pinAuthor));

    final images = <String>[];
    void addImage(String value) {
      final url = _originalImageUrl(_unescape(value.trim()));
      if (url.isEmpty) return;
      if (!isPinimgHost(url)) return;
      if (!images.any((e) => mediaKey(e) == mediaKey(url))) images.add(url);
    }

    final image = data?['image'];
    if (image is String) {
      addImage(image);
    } else if (image is List) {
      for (final entry in image) {
        if (entry is String) {
          addImage(entry);
        } else if (entry is Map) {
          addImage(_text(entry['url']));
        }
      }
    } else if (image is Map) {
      addImage(_text(image['url']));
    }
    for (final pin in pins) {
      _addPinImages(pin, addImage);
    }
    addImage(_meta(_ogImage, html));

    final videos = <_PinVideo>[];
    for (final pin in pins) {
      _addPinVideos(pin, videos);
    }

    final media = <PinterestMedia>[];
    // Video pins say so in the page data. Older pages only list the MP4 files
    // inline; newer ones put them in the pin state, without always setting the
    // isVideo flag.
    final hasVideoHint =
        videos.isNotEmpty ||
        pins.any((pin) => pin['videos'] is Map) ||
        html.contains('"video_list"') ||
        html.contains('VideoObject');
    if (hasVideoHint) {
      videos.sort(_compareVideos);
      final thumb = images.isEmpty ? null : images.first;
      if (videos.isNotEmpty) {
        final best = videos.first;
        media.add(
          PinterestMedia(
            url: best.url,
            kind: MediaKind.video,
            thumbUrl: thumb,
            width: best.width,
            height: best.height,
            durationMs: best.durationMs,
            needsConversion: best.needsConversion,
          ),
        );
      } else {
        // Only keep inline files that belong to this pin, not to the
        // recommendations rendered underneath it.
        final signatures = <String>{};
        for (final pin in pins) {
          final container = pin['videos'];
          if (container is! Map) continue;
          final signature = _text(container['signature']);
          if (signature.isNotEmpty) signatures.add(signature);
        }
        final inline = <_PinVideo>[];
        for (final match in _videoFile.allMatches(html)) {
          final url = _unescape(match.group(0)!);
          if (signatures.isNotEmpty && !signatures.any(url.contains)) continue;
          if (inline.any((video) => video.url == url)) continue;
          inline.add(
            _PinVideo(
              url,
              width: _quality(url),
              needsConversion: _isHls(url),
            ),
          );
        }
        inline.sort(_compareVideos);
        if (inline.isNotEmpty) {
          final best = inline.first;
          media.add(
            PinterestMedia(
              url: best.url,
              kind: MediaKind.video,
              thumbUrl: thumb,
              needsConversion: best.needsConversion,
            ),
          );
        }
      }
    }

    if (media.isEmpty) {
      for (final url in images) {
        media.add(
          PinterestMedia(
            url: url,
            kind: LinkParser.isGifFile(url) ? MediaKind.gif : MediaKind.image,
            thumbUrl: url,
          ),
        );
      }
    }

    if (media.isEmpty) return null;

    final canonicalId =
        extractPinId(
          _text(
            data?['mainEntityOfPage'] is Map
                ? (data!['mainEntityOfPage'] as Map)['@id']
                : '',
          ),
        ) ??
        _firstPinId(pins) ??
        fallbackId;

    final cleanTitle = title.isEmpty
        ? (author.isEmpty ? 'Pinterest pin' : 'Pinterest media by $author')
        : title;
    return PinterestPin(
      id: canonicalId,
      author: author,
      title: cleanTitle.length > 160
          ? '${cleanTitle.substring(0, 157)}...'
          : cleanTitle,
      url: pinUrl(canonicalId),
      media: media,
      createdAt:
          _pinDate(pins) ?? DateTime.tryParse(_text(data?['datePublished'])),
    );
  }

  static Map<String, dynamic>? _leafSnippet(String html) {
    final match = RegExp(
      r'<script[^>]*id="leaf-snippet"[^>]*>(.*?)</script>',
      dotAll: true,
    ).firstMatch(html);
    if (match == null) return null;
    final decoded = _jsonDecode(match.group(1)!.trim());
    return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
  }

  /// Every server-rendered copy of the pin in the page: the Redux state behind
  /// `__PWS_INITIAL_PROPS__` (snake_case, secret-board pins included) and the
  /// streamed `v3GetPinQuery` results (camelCase, also present for video pins,
  /// whose Redux pin map is usually empty).
  ///
  /// The pin matching [id] is placed first, so its title and author win when a
  /// page embeds more than one pin.
  static List<Map<String, dynamic>> _embeddedPins(String html, String id) {
    final pins = <Map<String, dynamic>>[];
    void add(Object? value) {
      if (value is! Map) return;
      final pin = Map<String, dynamic>.from(value);
      if (_looksLikePin(pin)) pins.add(pin);
    }

    final props = RegExp(
      r'<script[^>]*id="__PWS_INITIAL_PROPS__"[^>]*>(.*?)</script>',
      dotAll: true,
    ).firstMatch(html);
    if (props != null) {
      final decoded = _jsonDecode(props.group(1)!.trim());
      if (decoded is Map) {
        final redux = decoded['initialReduxState'];
        final stored = redux is Map ? redux['pins'] : null;
        if (stored is Map) {
          final others = <Map<String, dynamic>>[];
          Map<String, dynamic>? preferred;
          for (final entry in stored.entries) {
            final value = entry.value;
            if (value is! Map) continue;
            final pin = Map<String, dynamic>.from(value);
            if (entry.key.toString() == id) {
              preferred = pin;
            } else {
              others.add(pin);
            }
          }
          if (preferred != null) add(preferred);
          for (final pin in others) {
            add(pin);
          }
        } else if (stored is List) {
          for (final value in stored) {
            add(value);
          }
        }
      }
    }

    for (final pin in _streamedPins(html)) {
      add(pin);
    }

    // A pin page can carry related pins as well. When one of them is the pin
    // that was asked for, keep that pin and the partial copies of it (same
    // image signature, no numeric id of their own) and drop the rest.
    final matching = pins
        .where((pin) => _pinId(pin) == id)
        .toList(growable: false);
    if (matching.isEmpty) return pins;
    final signature = _pinSignature(matching.first);
    return [
      ...matching,
      ...pins.where(
        (pin) =>
            _pinId(pin) == null &&
            (signature == null || _pinSignature(pin) == signature),
      ),
    ];
  }

  static String? _pinSignature(Map<String, dynamic> pin) {
    for (final key in const ['imageSignature', 'image_signature']) {
      final value = _text(pin[key]);
      if (value.isNotEmpty) return value;
    }
    final sizes = pin['images'];
    if (sizes is Map) {
      for (final entry in sizes.entries) {
        final value = entry.value;
        if (value is! Map) continue;
        final signature = _signatureFromUrl(_text(value['url']));
        if (signature != null) return signature;
      }
    }
    for (final entry in pin.entries) {
      if (entry.value is! Map) continue;
      if (!RegExp(r'^(images|imageSpec)_').hasMatch(entry.key)) continue;
      final signature = _signatureFromUrl(_text((entry.value as Map)['url']));
      if (signature != null) return signature;
    }
    return null;
  }

  static String? _signatureFromUrl(String url) {
    if (url.isEmpty) return null;
    return RegExp(
      r'/([0-9a-f]{32})\.[a-z0-9]+$',
      caseSensitive: false,
    ).firstMatch(Uri.tryParse(url)?.path ?? url)?.group(1);
  }

  /// Reads the `v3GetPinQuery` results Pinterest streams into the page as
  /// `__PWS_RELAY_REGISTER_COMPLETED_REQUEST__("<query>", {...})` calls, and
  /// the same shape returned by the GraphQL endpoint.
  static Iterable<Map<String, dynamic>> _streamedPins(String html) sync* {
    final key = RegExp(r'"v3GetPinQuery[A-Za-z0-9_]*"\s*:');
    var offset = 0;
    while (offset < html.length) {
      final match = key.firstMatch(html.substring(offset));
      if (match == null) return;
      final from = offset + match.end;
      offset = from;
      final brace = html.indexOf('{', from);
      if (brace < 0) return;
      final end = _objectEnd(html, brace);
      if (end < 0) return;
      offset = end;
      final decoded = _jsonDecode(html.substring(brace, end));
      if (decoded is! Map) continue;
      var value = Map<String, dynamic>.from(decoded);
      if (value['data'] is Map) {
        value = Map<String, dynamic>.from(value['data'] as Map);
      }
      if (value['__typename'] == 'PinNotFound') continue;
      yield value;
    }
  }

  /// Index just past the JSON object that starts at [start], skipping braces
  /// inside strings, or -1 when the object is not closed.
  static int _objectEnd(String value, int start) {
    var depth = 0;
    var inString = false;
    var escaped = false;
    for (var i = start; i < value.length; i++) {
      final char = value[i];
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (char == '\\') {
          escaped = true;
        } else if (char == '"') {
          inString = false;
        }
        continue;
      }
      if (char == '"') {
        inString = true;
      } else if (char == '{') {
        depth++;
      } else if (char == '}') {
        depth--;
        if (depth == 0) return i + 1;
      }
    }
    return -1;
  }

  /// Collects every pin-shaped map in a decoded Pinterest JSON response.
  static void _collectPins(Object? node, List<Map<String, dynamic>> out) {
    if (node is Map) {
      final pin = Map<String, dynamic>.from(node);
      if (_looksLikePin(pin)) out.add(pin);
      for (final value in node.values) {
        _collectPins(value, out);
      }
    } else if (node is List) {
      for (final value in node) {
        _collectPins(value, out);
      }
    }
  }

  static bool _looksLikePin(Map<String, dynamic> pin) {
    final type = _text(pin['type']);
    if (type == 'board' || type == 'user') return false;
    for (final key in const [
      'images',
      'videos',
      'carouselData',
      'carousel_data',
      'storyPinData',
      'story_pin_data',
      'isVideo',
      'is_video',
    ]) {
      if (pin.containsKey(key)) return true;
    }
    return pin.keys.any(
      (key) => RegExp(r'^(images|imageSpec)_').hasMatch(key) ||
          RegExp(r'^image\d+x').hasMatch(key),
    );
  }

  static void _addPinImages(
    Map<String, dynamic> pin,
    void Function(String) addImage,
  ) {
    final sizes = pin['images'];
    if (sizes is Map) {
      final entries = sizes.entries.where((e) => e.value is Map).toList();
      entries.sort((a, b) {
        final byOriginal =
            (_isOriginalSize(b.key.toString()) ? 1 : 0) -
            (_isOriginalSize(a.key.toString()) ? 1 : 0);
        if (byOriginal != 0) return byOriginal;
        return _imageWidth(b.value).compareTo(_imageWidth(a.value));
      });
      for (final entry in entries) {
        addImage(_text((entry.value as Map)['url']));
      }
    }

    final keys = pin.keys
        .where(
          (key) =>
              key != 'images' &&
              (RegExp(r'^(images|imageSpec)_').hasMatch(key) ||
                  RegExp(r'^image\d+x').hasMatch(key)),
        )
        .toList();
    keys.sort((a, b) {
      final byOriginal =
          (_isOriginalSize(b) ? 1 : 0) - (_isOriginalSize(a) ? 1 : 0);
      if (byOriginal != 0) return byOriginal;
      return _imageWidth(pin[b]).compareTo(_imageWidth(pin[a]));
    });
    for (final key in keys) {
      final value = pin[key];
      if (value is Map) addImage(_text(value['url']));
    }

    for (final key in const ['carouselData', 'carousel_data']) {
      final carousel = pin[key];
      if (carousel is! Map) continue;
      final slots = carousel['carouselSlots'] ?? carousel['carousel_slots'];
      if (slots is! List) continue;
      for (final slot in slots) {
        if (slot is Map) {
          _addPinImages(Map<String, dynamic>.from(slot), addImage);
        }
      }
    }
  }

  static void _addPinVideos(Map<String, dynamic> pin, List<_PinVideo> videos) {
    final container = pin['videos'];
    Map<String, dynamic>? list;
    if (container is Map) {
      final raw = container['videoList'] ?? container['video_list'];
      if (raw is Map) list = Map<String, dynamic>.from(raw);
      final urls = container['videoUrls'] ?? container['video_urls'];
      if (urls is List) {
        for (final rawUrl in urls) {
          final url = _text(rawUrl);
          // HEVC files do not play on every Android device.
          if (!_isPlayableVideo(url) || url.contains('hevcMp4')) continue;
          videos.add(
            _PinVideo(
              url,
              width: _quality(url),
              needsConversion: _isHls(url),
            ),
          );
        }
      }
      // Older single-pin records group renditions under videoDataV2 instead
      // of a flat video_list.
      final v2 = container['videoDataV2'] ?? container['video_data_v2'];
      if (v2 is Map) _addVideoDataV2(v2, videos);
    }

    // Story pins keep their video under pages[0].blocks[0].video.
    list ??= _storyVideoList(pin);

    if (list != null) {
      for (final entry in list.entries) {
        final value = entry.value;
        if (value is! Map) continue;
        final url = _text(value['url']);
        if (!_isPlayableVideo(url) || url.contains('hevcMp4')) continue;
        videos.add(
          _PinVideo(
            url,
            width: _int(value['width']),
            height: _int(value['height']),
            durationMs: _int(value['duration']),
            needsConversion: _isHls(url),
          ),
        );
      }
    }

    for (final key in const ['carouselData', 'carousel_data']) {
      final carousel = pin[key];
      if (carousel is! Map) continue;
      final slots = carousel['carouselSlots'] ?? carousel['carousel_slots'];
      if (slots is! List) continue;
      for (final slot in slots) {
        if (slot is Map) {
          _addPinVideos(Map<String, dynamic>.from(slot), videos);
        }
      }
    }
  }

  /// Collects rendition maps nested under Pinterest's `videoDataV2` groups
  /// (`videoList720P.v720P`, `videoListMobile.vMobile`, …).
  static void _addVideoDataV2(Object? node, List<_PinVideo> videos) {
    if (node is! Map) return;
    final url = _text(node['url']);
    if (_isPlayableVideo(url)) {
      if (!videos.any((video) => video.url == url)) {
        videos.add(
          _PinVideo(
            url,
            width: _int(node['width']),
            height: _int(node['height']),
            durationMs: _int(node['duration']),
            needsConversion: _isHls(url),
          ),
        );
      }
      return;
    }
    for (final value in node.values) {
      _addVideoDataV2(value, videos);
    }
  }

  static Map<String, dynamic>? _storyVideoList(Map<String, dynamic> pin) {
    final story = pin['storyPinData'] ?? pin['story_pin_data'];
    if (story is! Map) return null;
    final pages = story['pages'];
    if (pages is! List || pages.isEmpty) return null;
    final page = pages.first;
    if (page is! Map) return null;
    final blocks = page['blocks'];
    if (blocks is! List || blocks.isEmpty) return null;
    final block = blocks.first;
    if (block is! Map) return null;
    final video = block['video'];
    if (video is! Map) return null;
    final list = video['videoList'] ?? video['video_list'];
    return list is Map ? Map<String, dynamic>.from(list) : null;
  }

  static bool _isHls(String url) =>
      (Uri.tryParse(url)?.path ?? url).endsWith('.m3u8');

  static bool _isPlayableVideo(String url) {
    final path = Uri.tryParse(url)?.path ?? url;
    return path.endsWith('.mp4') || path.endsWith('.m3u8');
  }

  /// Direct MP4 files win over HLS playlists, because they need no FFmpeg
  /// remux; within each group the largest rendition wins.
  static int _compareVideos(_PinVideo a, _PinVideo b) {
    if (a.needsConversion != b.needsConversion) {
      return a.needsConversion ? 1 : -1;
    }
    return b.score.compareTo(a.score);
  }

  static bool _isOriginalSize(String key) =>
      key == 'orig' || key.endsWith('_orig');

  static int _imageWidth(Object? value) {
    if (value is Map) return _int(value['width']);
    return 0;
  }

  static int _int(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value) ?? 0;
    return 0;
  }

  static String _pinTitle(Map<String, dynamic> pin) {
    for (final key in const [
      'title',
      'gridTitle',
      'grid_title',
      'closeupUnifiedTitle',
      'closeup_unified_title',
      'closeupDescription',
      'closeup_description',
      'description',
      'gridDescription',
      'grid_description',
    ]) {
      final value = _text(pin[key]);
      if (value.isNotEmpty) return value;
    }
    return '';
  }

  static String _pinAuthor(Map<String, dynamic> pin) {
    final domain = pin['linkDomain'] ?? pin['link_domain'];
    if (domain is Map) {
      final user = domain['officialUser'] ?? domain['official_user'];
      final name = _text(user is Map ? user['username'] : '');
      if (name.isNotEmpty) return name;
    }
    for (final key in const [
      'pinner',
      'originPinner',
      'origin_pinner',
      'nativeCreator',
      'native_creator',
      'viaPinner',
      'via_pinner',
    ]) {
      final user = pin[key];
      if (user is Map) {
        final name = _text(user['username']);
        if (name.isNotEmpty) return name;
      }
    }
    return '';
  }

  static String _jsonLdAuthor(Object? who) {
    if (who is Map) {
      final alternate = _text(who['alternateName']);
      if (alternate.isNotEmpty) return alternate;
      return _text(who['name']);
    }
    return _text(who);
  }

  static String _firstText(Iterable<String> values) {
    for (final value in values) {
      if (value.isNotEmpty) return value;
    }
    return '';
  }

  static String? _firstPinId(List<Map<String, dynamic>> pins) {
    for (final pin in pins) {
      final id = _pinId(pin);
      if (id != null) return id;
    }
    return null;
  }

  static String? _pinId(Map<String, dynamic> pin) {
    for (final key in const ['id', 'entityId', 'entity_id']) {
      final value = _text(pin[key]);
      if (RegExp(r'^\d{5,30}$').hasMatch(value)) return value;
    }
    return null;
  }

  static DateTime? _pinDate(List<Map<String, dynamic>> pins) {
    for (final pin in pins) {
      for (final key in const [
        'createdAt',
        'created_at',
        'datePublished',
        'date_published',
      ]) {
        final raw = _text(pin[key]);
        if (raw.isEmpty) continue;
        final parsed = DateTime.tryParse(raw) ?? _rfc2822Date(raw);
        if (parsed != null) return parsed;
      }
    }
    return null;
  }

  /// Parses the `Tue, 02 Aug 2022 02:27:50 +0000` form Pinterest uses in its
  /// Redux state.
  static DateTime? _rfc2822Date(String value) {
    final match = RegExp(
      r'(\d{1,2}) (\w{3}) (\d{4}) (\d{2}):(\d{2}):(\d{2}) ([+-])(\d{2})(\d{2})',
    ).firstMatch(value);
    if (match == null) return null;
    const months = {
      'Jan': 1,
      'Feb': 2,
      'Mar': 3,
      'Apr': 4,
      'May': 5,
      'Jun': 6,
      'Jul': 7,
      'Aug': 8,
      'Sep': 9,
      'Oct': 10,
      'Nov': 11,
      'Dec': 12,
    };
    final month = months[match.group(2)];
    if (month == null) return null;
    final offsetHours = int.parse(match.group(8)!);
    final offsetMinutes = int.parse(match.group(9)!);
    final offset = Duration(
      hours: offsetHours,
      minutes: offsetMinutes,
    );
    final local = DateTime.utc(
      int.parse(match.group(3)!),
      month,
      int.parse(match.group(1)!),
      int.parse(match.group(4)!),
      int.parse(match.group(5)!),
      int.parse(match.group(6)!),
    );
    return match.group(7) == '-' ? local.add(offset) : local.subtract(offset);
  }

  static Object? _jsonDecode(String value) {
    try {
      return jsonDecode(value);
    } catch (_) {
      return null;
    }
  }

  static String _meta(RegExp pattern, String html) {
    final match = pattern.firstMatch(html);
    if (match == null) return '';
    return _unescape((match.group(1) ?? match.group(2) ?? '').trim());
  }

  /// Alternative CDN sizes for pins whose `originals` file is missing, which
  /// happens on some private and older pins.
  static List<String> sizedFallbacks(String url) {
    if (!isPinimgHost(url)) return const [];
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.path.startsWith('/originals/')) return const [];
    return ['736x', '474x', '236x']
        .map(
          (size) => uri
              .replace(
                path: uri.path.replaceFirst('/originals/', '/$size/'),
              )
              .toString(),
        )
        .toList(growable: false);
  }

  /// Pinterest size folders all point at the same original file.
  static String _originalImageUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.toLowerCase() != 'i.pinimg.com') return url;
    final path = uri.path.replaceFirst(RegExp(r'^/\d+x[^/]*/'), '/originals/');
    if (!path.startsWith('/originals/')) return url;
    return uri.replace(path: path).toString();
  }

  /// Ranks MP4 variants so the largest one wins.
  static int _quality(String url) {
    final match = RegExp(r'/(\d{3,4})p/').firstMatch(url);
    if (match != null) return int.tryParse(match.group(1)!) ?? 0;
    return 0;
  }

  static String _text(Object? value) {
    if (value is String) return _unescape(value.trim());
    if (value is num) return value.toString();
    return '';
  }

  static String _unescape(String value) {
    return value
        .replaceAll('&amp;', '&')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&apos;', "'")
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&nbsp;', ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  ResolvedMedia _direct(String url) {
    final path = Uri.tryParse(url)?.path ?? '';
    final name = p.basenameWithoutExtension(path);
    final kind = LinkParser.isGifFile(url)
        ? MediaKind.gif
        : url.contains('.mp4') || url.contains('/videos/') || _isHls(url)
        ? MediaKind.video
        : MediaKind.image;
    final target = kind == MediaKind.image ? _originalImageUrl(url) : url;
    return ResolvedMedia(
      title: name.isEmpty
          ? 'Pinterest media'
          : name.replaceAll(RegExp(r'[_+]'), ' '),
      kind: kind,
      subreddit: 'Pinterest',
      videoUrl: kind == MediaKind.image ? null : target,
      images: kind == MediaKind.image ? [target] : const [],
      needsConversion: kind == MediaKind.video && _isHls(target),
    );
  }
}

class _CachedPin {
  const _CachedPin(this.pin, this.expires);

  final PinterestPin pin;
  final DateTime expires;

  bool get isFresh => DateTime.now().isBefore(expires);
}

/// One video variant found in the pin state, ranked by its resolution.
class _PinVideo {
  const _PinVideo(
    this.url, {
    this.width = 0,
    this.height = 0,
    this.durationMs = 0,
    this.needsConversion = false,
  });

  final String url;
  final int width;
  final int height;
  final int durationMs;

  /// True when [url] is an HLS playlist rather than a direct MP4.
  final bool needsConversion;

  int get score => width <= 0 ? 0 : (height > 0 ? width * height : width * width);
}
