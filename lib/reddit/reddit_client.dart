import 'dart:convert';

import 'package:dio/dio.dart';

import '../core/config.dart';
import '../data/models.dart';
import 'link_parser.dart';
import 'reddit_account.dart';

class RedditException implements Exception {
  RedditException(this.message, {this.code});
  final String message;
  final int? code;
  @override
  String toString() => message;
}

/// A single downloadable target resolved from a link.
class ResolvedMedia {
  const ResolvedMedia({
    required this.title,
    required this.kind,
    this.author,
    this.subreddit,
    this.videoUrl,
    this.audioUrl,
    this.images = const [],
    this.durationMs = 0,
    this.width = 0,
    this.height = 0,
    this.headers = const {},
    this.needsConversion = false,
  });

  final String title;
  final MediaKind kind;
  final String? author;
  final String? subreddit;
  final String? videoUrl;
  final String? audioUrl;
  final List<String> images;
  final int durationMs;
  final int width;
  final int height;
  final Map<String, String> headers;

  /// True when [videoUrl] is an HLS playlist that must be remuxed to MP4.
  final bool needsConversion;

  bool get needsMux => videoUrl != null && audioUrl != null;
}

class RedditClient {
  RedditClient({this.account}) {
    _dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 20),
        receiveTimeout: const Duration(minutes: 5),
        followRedirects: true,
        maxRedirects: 5,
        headers: {
          'User-Agent': AppConfig.userAgent,
          'Accept': 'application/json, text/plain, */*',
        },
      ),
    );
    _dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          final cookie = account?.cookie;
          if (cookie != null &&
              cookie.isNotEmpty &&
              LinkParser.isRedditHost(options.uri.toString())) {
            options.headers['Cookie'] = cookie;
          }
          handler.next(options);
        },
      ),
    );
  }

  final RedditAccount? account;
  late final Dio _dio;

  Future<ResolvedMedia> resolve(String rawInput) async {
    final url = LinkParser.extractUrl(rawInput) ?? rawInput.trim();
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) {
      throw RedditException('That does not look like a link.');
    }

    if (LinkParser.isRedditPost(url) && !LinkParser.isVreddit(url)) {
      return _resolvePost(_normalizePostUrl(url));
    }
    if (url.contains('DASHPlaylist.mpd')) {
      return _resolveDashOnly(url);
    }
    // Saved-post sync queues Reddit's HLS manifest directly when a video has
    // no DASH manifest; hand it to the HLS converter instead of treating the
    // playlist as a v.redd.it page.
    if (url.toLowerCase().contains('.m3u8')) {
      return ResolvedMedia(
        title: 'Reddit video',
        kind: MediaKind.video,
        videoUrl: url,
      );
    }
    if (LinkParser.isMediaFile(url)) {
      return _direct(url);
    }
    if (LinkParser.isVreddit(url)) {
      return _resolveVredditPage(url);
    }
    if (LinkParser.isRedditHost(url)) {
      throw RedditException(
        'That Reddit link is not a post. Paste a post link or a direct media link.',
      );
    }
    // Unknown host: try as a direct file, then give up with a clear message.
    return _direct(url);
  }

  String _normalizePostUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return url;
    final host = uri.host.toLowerCase();
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    // Short links and gallery URLs both carry the post id.
    if (host == 'redd.it' && segments.isNotEmpty) {
      return 'https://www.reddit.com/comments/${segments.first}';
    }
    if (segments.length >= 2 && segments.first == 'gallery') {
      return 'https://www.reddit.com/comments/${segments[1]}';
    }
    var path = uri.path;
    while (path.endsWith('/')) {
      path = path.substring(0, path.length - 1);
    }
    return 'https://$host$path';
  }

  ResolvedMedia _direct(String url) {
    final segments = Uri.tryParse(url)?.pathSegments ?? const <String>[];
    final name = segments.isEmpty ? 'download' : segments.last;
    final title = name
        .replaceAll(RegExp(r'\.[a-zA-Z0-9]+$'), '')
        .replaceAll(RegExp(r'[_+]'), ' ');
    final kind = LinkParser.isGifFile(url)
        ? MediaKind.gif
        : LinkParser.isImageFile(url)
        ? MediaKind.image
        : (pIsAudio(url) ? MediaKind.audio : MediaKind.video);
    return ResolvedMedia(
      title: title.isEmpty ? 'Download' : title,
      kind: kind,
      videoUrl: kind == MediaKind.image ? null : url,
      images: kind == MediaKind.image ? [url] : const [],
    );
  }

  bool pIsAudio(String url) {
    final path = Uri.tryParse(url)?.path.toLowerCase() ?? '';
    return path.endsWith('.mp3') ||
        path.endsWith('.m4a') ||
        path.endsWith('.aac') ||
        path.endsWith('.wav');
  }

  Future<ResolvedMedia> _resolvePost(String postUrl) async {
    final jsonUrl = '$postUrl.json?raw_json=1&limit=1';
    Response<dynamic> response;
    try {
      response = await _dio.get<dynamic>(jsonUrl);
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      if (status == 403 || status == 401 || status == 429) {
        throw RedditException(
          'Reddit refused this request. Connect Reddit in Settings, or paste a '
          'direct media link instead.',
          code: status,
        );
      }
      throw RedditException(
        'Could not reach Reddit for this link. Check your connection and try again.',
        code: status,
      );
    }

    final data = response.data;
    Map<String, dynamic>? post;
    try {
      final decoded = data is String ? jsonDecode(data) : data;
      final listing = (decoded as List).first;
      final children =
          (listing as Map<String, dynamic>)['data']['children'] as List;
      post =
          (children.first as Map<String, dynamic>)['data']
              as Map<String, dynamic>;
    } catch (_) {
      throw RedditException(
        'Reddit returned an unexpected response for this link.',
      );
    }

    final title = (post['title'] as String?)?.trim();
    final author = post['author'] as String?;
    final subreddit = post['subreddit'] as String?;

    // Gallery posts.
    if (post['is_gallery'] == true) {
      final images = <String>[];
      final metadata = post['media_metadata'] as Map<String, dynamic>? ?? {};
      final items =
          (post['gallery_data'] as Map<String, dynamic>?)?['items'] as List? ??
          [];
      for (final rawItem in items) {
        final id = (rawItem as Map<String, dynamic>)['media_id'] as String?;
        if (id == null) continue;
        final meta = metadata[id] as Map<String, dynamic>?;
        if (meta == null) continue;
        final status = meta['status'];
        if (status != null && status != 'valid') continue;
        final sizes = meta['s'];
        final type = meta['e']?.toString();
        final mime = (meta['m']?.toString() ?? '').toLowerCase();
        final isGif =
            type == 'AnimatedImage' ||
            meta['isGif'] == true ||
            mime == 'image/gif';
        final dashRaw = meta['dashUrl'] ?? meta['dash_url'];
        final hlsRaw = meta['hlsUrl'] ?? meta['hls_url'];
        final dash = dashRaw is String ? dashRaw : null;
        final hls = hlsRaw is String ? hlsRaw : null;
        if (type == 'RedditVideo') {
          if (dash != null) {
            final streams = await _resolveDash(_unescape(dash), highest: true);
            if (streams != null) {
              return ResolvedMedia(
                title: title ?? 'Reddit gallery',
                kind: MediaKind.video,
                author: author,
                subreddit: subreddit,
                videoUrl: streams.video,
                audioUrl: streams.audio,
              );
            }
          }
          final mp4 = sizes is Map ? sizes['mp4'] : null;
          final fallback = hls ?? (mp4 is String ? mp4 : null);
          if (fallback != null) {
            return ResolvedMedia(
              title: title ?? 'Reddit gallery',
              kind: MediaKind.video,
              author: author,
              subreddit: subreddit,
              videoUrl: _unescape(fallback),
            );
          }
          continue;
        }
        String? source;
        if (sizes is Map) {
          final gif = sizes['gif'];
          final mp4 = sizes['mp4'];
          final sourceValue = sizes['u'];
          if (isGif) {
            if (gif is String) source = gif;
            if (source == null && mp4 is String) source = mp4;
            if (source == null && mime == 'image/gif') {
              source = 'https://i.redd.it/$id.gif';
            }
          }
          if (source == null && sourceValue is String) source = sourceValue;
        }
        if (source != null) images.add(_unescape(source));
      }
      if (images.isNotEmpty) {
        final allGifs = images.every(LinkParser.isGifFile);
        return ResolvedMedia(
          title: title ?? 'Reddit gallery',
          kind: allGifs ? MediaKind.gif : MediaKind.image,
          author: author,
          subreddit: subreddit,
          images: allGifs ? const [] : images,
          videoUrl: allGifs ? images.first : null,
        );
      }
    }

    // Hosted Reddit video.
    final video =
        (post['secure_media'] as Map<String, dynamic>?)?['reddit_video'] ??
        (post['media'] as Map<String, dynamic>?)?['reddit_video'];
    if (video is Map<String, dynamic>) {
      final dashUrl = (video['dash_url'] as String?) == null
          ? null
          : _unescape(video['dash_url'] as String);
      final hlsUrl = (video['hls_url'] as String?) == null
          ? null
          : _unescape(video['hls_url'] as String);
      final fallback = (video['fallback_url'] as String?) == null
          ? null
          : _unescape(video['fallback_url'] as String);
      final width = (video['width'] as num?)?.toInt() ?? 0;
      final height = (video['height'] as num?)?.toInt() ?? 0;
      final duration = (((video['duration'] as num?)?.toDouble() ?? 0) * 1000)
          .round();
      if (dashUrl != null) {
        final streams = await _resolveDash(dashUrl, highest: true);
        if (streams != null) {
          return ResolvedMedia(
            title: title ?? 'Reddit video',
            kind: MediaKind.video,
            author: author,
            subreddit: subreddit,
            videoUrl: streams.video,
            audioUrl: streams.audio,
            durationMs: duration,
            width: width,
            height: height,
          );
        }
      }
      if (hlsUrl != null) {
        return ResolvedMedia(
          title: title ?? 'Reddit video',
          kind: MediaKind.video,
          author: author,
          subreddit: subreddit,
          videoUrl: hlsUrl,
          needsConversion: true,
          durationMs: duration,
          width: width,
          height: height,
        );
      }
      if (fallback != null) {
        return ResolvedMedia(
          title: title ?? 'Reddit video',
          kind: MediaKind.video,
          author: author,
          subreddit: subreddit,
          videoUrl: fallback,
          durationMs: duration,
          width: width,
          height: height,
        );
      }
    }

    // Direct media in the post body.
    String? previewUrl;
    final preview = post['preview'];
    if (preview is Map<String, dynamic>) {
      final previewImages = preview['images'];
      if (previewImages is List && previewImages.isNotEmpty) {
        final first = previewImages.first;
        if (first is Map<String, dynamic>) {
          final source = first['source'];
          if (source is Map<String, dynamic>) {
            previewUrl = source['url'] as String?;
          }
        }
      }
    }

    final isVideoOrGifPost =
        post['is_video'] == true ||
        (post['post_hint']?.toString() ?? '').toLowerCase() == 'hosted:video' ||
        video != null;
    final candidates = <String?>[
      post['url_overridden_by_dest'] as String?,
      post['url'] as String?,
      if (!isVideoOrGifPost) previewUrl,
    ].whereType<String>().map(_unescape).toList();

    for (final candidate in candidates) {
      if (LinkParser.isMediaFile(candidate)) {
        final resolved = _direct(candidate);
        return ResolvedMedia(
          title: title ?? resolved.title,
          kind: resolved.kind,
          author: author,
          subreddit: subreddit,
          videoUrl: resolved.videoUrl,
          images: resolved.images,
        );
      }
    }

    throw RedditException('This post has no media redv can download.');
  }

  Future<ResolvedMedia> _resolveVredditPage(String url) async {
    try {
      final response = await _dio.get<String>(
        url,
        options: Options(responseType: ResponseType.plain),
      );
      final html = response.data ?? '';
      final mpd = RegExp(
        r'https://(?:[a-z0-9-]+\.)?v\.redd\.it/[a-z0-9]+/DASHPlaylist\.mpd[^"\\\s]*',
      ).firstMatch(html)?.group(0);
      if (mpd != null) {
        final streams = await _resolveDash(_unescape(mpd), highest: true);
        if (streams != null) {
          return ResolvedMedia(
            title: 'Reddit video',
            kind: MediaKind.video,
            videoUrl: streams.video,
            audioUrl: streams.audio,
          );
        }
      }
      throw RedditException('Could not find a video stream at that link.');
    } on DioException {
      throw RedditException('Could not reach Reddit for this link.');
    }
  }

  Future<ResolvedMedia> _resolveDashOnly(String url) async {
    final streams = await _resolveDash(url, highest: true);
    if (streams == null)
      throw RedditException('Could not read the DASH manifest.');
    return ResolvedMedia(
      title: 'Reddit video',
      kind: MediaKind.video,
      videoUrl: streams.video,
      audioUrl: streams.audio,
    );
  }

  Future<_DashStreams?> _resolveDash(
    String dashUrl, {
    required bool highest,
  }) async {
    try {
      final response = await _dio.get<String>(
        dashUrl,
        options: Options(responseType: ResponseType.plain),
      );
      final xml = response.data ?? '';
      final base = Uri.parse(dashUrl);
      final representations = RegExp(
        r'<Representation\b([^>]*)>(.*?)</Representation>',
        dotAll: true,
        caseSensitive: false,
      ).allMatches(xml);

      String? video;
      String? audio;
      var bestVideo = -1;
      var bestAudio = -1;

      for (final rep in representations) {
        final attrs = rep.group(1) ?? '';
        final body = rep.group(2) ?? '';
        final bandwidth =
            int.tryParse(
              RegExp(r'bandwidth="(\d+)"').firstMatch(attrs)?.group(1) ?? '',
            ) ??
            0;
        final mime =
            RegExp(r'mimeType="([^"]+)"').firstMatch(attrs)?.group(1) ?? '';
        final codecs =
            RegExp(r'codecs="([^"]+)"').firstMatch(attrs)?.group(1) ?? '';
        final baseUrl = RegExp(
          r'<BaseURL>([^<]+)</BaseURL>',
          caseSensitive: false,
        ).firstMatch(body)?.group(1)?.trim();
        if (baseUrl == null) continue;
        final resolved = base.resolve(_unescape(baseUrl)).toString();
        final hasDimensions = RegExp(r'(height|width)="').hasMatch(attrs);
        final hasAudioChannels = RegExp(
          r'<AudioChannelConfiguration',
          caseSensitive: false,
        ).hasMatch(body);
        final isAudio =
            mime.startsWith('audio') ||
            hasAudioChannels ||
            codecs.contains('mp4a') ||
            codecs.contains('opus') ||
            codecs.contains('ac-3') ||
            codecs.contains('ec-3');
        final isVideo =
            !isAudio &&
            (mime.startsWith('video') ||
                hasDimensions ||
                codecs.contains('avc') ||
                codecs.contains('hvc') ||
                codecs.contains('hev') ||
                codecs.contains('vp9') ||
                codecs.contains('vp09') ||
                codecs.contains('av01'));
        if (isAudio) {
          if (highest
              ? bandwidth > bestAudio
              : (bestAudio == -1 || bandwidth < bestAudio)) {
            bestAudio = bandwidth;
            audio = resolved;
          }
        } else if (isVideo) {
          if (highest
              ? bandwidth > bestVideo
              : (bestVideo == -1 || bandwidth < bestVideo)) {
            bestVideo = bandwidth;
            video = resolved;
          }
        }
      }
      if (video == null) return null;
      return _DashStreams(video: video, audio: audio);
    } catch (_) {
      return null;
    }
  }

  String _unescape(String value) => value
      .replaceAll('&amp;', '&')
      .replaceAll('\\u0026', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>');
}

class _DashStreams {
  const _DashStreams({required this.video, this.audio});
  final String video;
  final String? audio;
}
