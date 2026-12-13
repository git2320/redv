import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;

import '../core/config.dart';
import '../data/models.dart';
import '../reddit/link_parser.dart';
import '../reddit/reddit_client.dart';

enum XSyncSource { media, likes, bookmarks }

extension XSyncSourceX on XSyncSource {
  String get label => switch (this) {
    XSyncSource.media => 'My media',
    XSyncSource.likes => 'Likes',
    XSyncSource.bookmarks => 'Bookmarks',
  };

  String get description => switch (this) {
    XSyncSource.media => 'Photos, GIFs and videos from your own posts.',
    XSyncSource.likes => 'Media from posts you have liked.',
    XSyncSource.bookmarks => 'Media from posts you have bookmarked.',
  };

  String get path => switch (this) {
    XSyncSource.media => 'media',
    XSyncSource.likes => 'likes',
    XSyncSource.bookmarks => 'bookmarks',
  };

  bool get needsUsername => this != XSyncSource.bookmarks;
}

class XException implements Exception {
  XException(this.message, {this.code});
  final String message;
  final int? code;

  @override
  String toString() => message;
}

class XMediaItem {
  const XMediaItem({
    required this.url,
    required this.kind,
    this.thumbUrl,
    this.durationMs = 0,
    this.width = 0,
    this.height = 0,
  });

  final String url;
  final MediaKind kind;
  final String? thumbUrl;
  final int durationMs;
  final int width;
  final int height;
}

class XPost {
  const XPost({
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
  final List<XMediaItem> media;
  final DateTime? createdAt;
}

/// Resolves X/Twitter posts through the same public syndication endpoint used
/// by embedded tweets. It does not need the account session; the in-app login
/// is used to open the media/likes/bookmarks pages that contain the post IDs.
class XClient {
  XClient() {
    _dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 20),
        receiveTimeout: const Duration(seconds: 40),
        followRedirects: true,
        maxRedirects: 5,
        headers: {
          'User-Agent': AppConfig.userAgent,
          'Accept': 'application/json, text/plain, */*',
        },
      ),
    );
  }

  late final Dio _dio;

  static final _statusPattern = RegExp(r'/(?:status|statuses)/(\d+)');

  static bool isXHost(String url) {
    final value = url.trim();
    final host =
        Uri.tryParse(value.contains('://') ? value : 'https://$value')?.host
            .toLowerCase() ??
        '';
    return host == 'x.com' ||
        host.endsWith('.x.com') ||
        host == 'twitter.com' ||
        host.endsWith('.twitter.com') ||
        host == 't.co';
  }

  static bool isTwimgHost(String url) {
    final value = url.trim();
    final host =
        Uri.tryParse(value.contains('://') ? value : 'https://$value')?.host
            .toLowerCase() ??
        '';
    return host == 'pbs.twimg.com' ||
        host == 'video.twimg.com' ||
        host == 'abs.twimg.com';
  }

  static String? extractTweetId(String url) {
    final match = _statusPattern.firstMatch(url);
    return match?.group(1);
  }

  static String tweetUrl(String author, String id) =>
      'https://x.com/${author.isEmpty ? 'i' : author}/status/$id';

  /// Stable key for a post, so x.com, twitter.com, mobile and `/i/status`
  /// links to the same tweet compare as equal.
  static String postKey(String url) {
    final id = extractTweetId(url.trim());
    return id == null ? url.trim() : 'x:$id';
  }

  static bool isSamePost(String a, String b) {
    final left = postKey(a);
    return left.isNotEmpty && left == postKey(b);
  }

  /// Stable key for a direct media file.
  ///
  /// Photos on pbs.twimg.com are the same file regardless of the `name`
  /// size suffix, so they are normalised to the original size. Video URLs are
  /// already unique per variant and are kept as-is minus the fragment.
  static String mediaKey(String url) {
    final value = url.trim();
    if (value.isEmpty) return '';
    final uri = Uri.tryParse(value);
    if (uri == null) return value;
    final host = uri.host.toLowerCase();
    if (host == 'pbs.twimg.com') {
      final format = uri.queryParameters['format'];
      final hasImageExtension = RegExp(
        r'\.(?:jpe?g|png|gif|webp)$',
        caseSensitive: false,
      ).hasMatch(uri.path);
      return uri
          .replace(
            queryParameters: {
              // When the path already ends in an image extension, the format
              // query is only a duplicate hint and is dropped. Otherwise it
              // identifies the real file type.
              if (!hasImageExtension && format != null && format.isNotEmpty)
                'format': format,
              'name': 'orig',
            },
            fragment: '',
          )
          .toString();
    }
    if (host == 'video.twimg.com' || host == 'abs.twimg.com') {
      return uri.replace(fragment: '').toString();
    }
    return uri.replace(fragment: '').toString();
  }

  /// Resolves an X post or a direct twimg file into the generic download model.
  Future<ResolvedMedia> resolve(String rawInput) async {
    final input = LinkParser.extractUrl(rawInput) ?? rawInput.trim();
    var uri = Uri.tryParse(input);
    if (uri == null) {
      throw XException('That does not look like an X link.');
    }
    var target = input;
    if (!uri.hasScheme) {
      target = 'https://${input.replaceFirst(RegExp(r'^/+'), '')}';
      uri = Uri.tryParse(target) ?? uri;
    }

    if (uri.host.toLowerCase() == 't.co') {
      try {
        final response = await _dio.get<dynamic>(
          target,
          options: Options(
            responseType: ResponseType.plain,
            validateStatus: (_) => true,
          ),
        );
        target = response.realUri.toString();
      } catch (_) {
        // Fall through and show the normal link error.
      }
    }

    final id = extractTweetId(target);
    if (id == null) {
      if (isTwimgHost(target) && LinkParser.isMediaFile(target)) {
        return _direct(target);
      }
      throw XException(
        'Paste an X post link, for example https://x.com/user/status/123.',
      );
    }

    final post = await fetchTweet(id);
    if (post.media.isEmpty) {
      throw XException('This X post has no media redv can download.');
    }

    final images = post.media
        .where((e) => e.kind == MediaKind.image)
        .map((e) => e.url)
        .toList(growable: false);
    if (images.isNotEmpty && images.length == post.media.length) {
      return ResolvedMedia(
        title: post.title,
        kind: MediaKind.image,
        author: post.author,
        subreddit: 'X',
        images: images,
      );
    }

    final video = post.media.firstWhere(
      (e) => e.kind != MediaKind.image,
      orElse: () => post.media.first,
    );
    return ResolvedMedia(
      title: post.title,
      kind: video.kind,
      author: post.author,
      subreddit: 'X',
      videoUrl: video.url,
      durationMs: video.durationMs,
      width: video.width,
      height: video.height,
    );
  }

  /// Fetches one public post and returns all photos/videos/GIFs attached to it.
  Future<XPost> fetchTweet(String id) async {
    if (!RegExp(r'^\d{5,25}$').hasMatch(id)) {
      throw XException('That is not a valid X post id.');
    }

    Object? lastError;
    int? lastCode;
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        final response = await _dio.get<dynamic>(
          'https://cdn.syndication.twimg.com/tweet-result',
          queryParameters: {'id': id, 'lang': 'en', 'token': '1'},
        );
        final raw = response.data;
        final decoded = raw is String ? jsonDecode(raw) : raw;
        if (decoded is Map && decoded.isNotEmpty) {
          final post = parseSyndication(
            Map<String, dynamic>.from(decoded),
            fallbackId: id,
          );
          if (post != null) return post;
        }
        lastError = 'empty response';
      } on DioException catch (e) {
        lastCode = e.response?.statusCode;
        lastError = lastCode ?? e.type.name;
        if (lastCode == 404) break;
      } catch (e) {
        lastError = e;
      }
      final wait = lastCode == 429
          ? Duration(milliseconds: 1600 * (attempt + 1))
          : const Duration(milliseconds: 450);
      await Future<void>.delayed(wait);
    }

    throw XException(
      'X did not return this post ($lastError). It may be private, deleted, '
      'or the link may be wrong.',
      code: lastCode,
    );
  }

  static XPost? parseSyndication(
    Map<String, dynamic> json, {
    String? fallbackId,
  }) {
    final typename = (json['__typename'] as String?)?.toLowerCase() ?? '';
    if (typename.contains('tombstone') || json['tombstone'] != null) {
      // Age-restricted or unavailable post. Let the caller surface an error
      // instead of marking the post as processed and skipping it forever.
      return null;
    }
    final id = (json['id_str'] ?? fallbackId)?.toString() ?? '';
    if (id.isEmpty) return null;

    final user = json['user'] is Map
        ? Map<String, dynamic>.from(json['user'] as Map)
        : const <String, dynamic>{};
    final author = (user['screen_name'] as String?)?.trim() ?? '';
    final createdAt = DateTime.tryParse((json['created_at'] as String?) ?? '');
    final rawText = (json['text'] as String?)?.trim() ?? '';
    final title = _cleanTitle(rawText, author);

    final media = <XMediaItem>[];
    final details = json['mediaDetails'];
    if (details is List) {
      for (final raw in details) {
        if (raw is! Map) continue;
        final item = _parseMedia(Map<String, dynamic>.from(raw));
        if (item != null) media.add(item);
      }
    }

    if (media.isEmpty && json['photos'] is List) {
      for (final raw in json['photos'] as List) {
        if (raw is! Map) continue;
        final photo = Map<String, dynamic>.from(raw);
        final url = photo['url']?.toString();
        if (url != null && url.isNotEmpty) {
          final originalUrl = _originalImageUrl(url);
          media.add(
            XMediaItem(
              url: originalUrl,
              kind: MediaKind.image,
              thumbUrl: originalUrl,
            ),
          );
        }
      }
    }

    return XPost(
      id: id,
      author: author,
      title: title,
      url: tweetUrl(author, id),
      media: media,
      createdAt: createdAt,
    );
  }

  static XMediaItem? _parseMedia(Map<String, dynamic> raw) {
    final type = (raw['type'] as String?)?.toLowerCase() ?? '';
    final thumb = raw['media_url_https']?.toString();
    final videoInfo = raw['video_info'];
    final original = raw['original_info'] is Map
        ? Map<String, dynamic>.from(raw['original_info'] as Map)
        : const <String, dynamic>{};

    if (videoInfo is Map) {
      final variants = videoInfo['variants'];
      String? bestUrl;
      var bestBitrate = -1;
      if (variants is List) {
        for (final variant in variants) {
          if (variant is! Map) continue;
          final contentType = variant['content_type']?.toString() ?? '';
          final url = variant['url']?.toString();
          if (url == null || url.isEmpty) continue;
          if (contentType != 'video/mp4' && !url.contains('.mp4')) continue;
          final bitrate = (variant['bitrate'] as num?)?.toInt() ?? 0;
          if (bitrate > bestBitrate) {
            bestBitrate = bitrate;
            bestUrl = url;
          }
        }
      }
      if (bestUrl == null) return null;
      final duration = (videoInfo['duration_millis'] as num?)?.toInt() ?? 0;
      return XMediaItem(
        url: bestUrl,
        kind: type == 'animated_gif' ? MediaKind.gif : MediaKind.video,
        thumbUrl: thumb,
        durationMs: duration,
        width: (original['width'] as num?)?.toInt() ?? 0,
        height: (original['height'] as num?)?.toInt() ?? 0,
      );
    }

    final imageUrl = raw['media_url_https']?.toString();
    if (imageUrl == null || imageUrl.isEmpty) return null;
    final originalUrl = _originalImageUrl(imageUrl);
    return XMediaItem(
      url: originalUrl,
      kind: MediaKind.image,
      thumbUrl: originalUrl,
      width: (original['width'] as num?)?.toInt() ?? 0,
      height: (original['height'] as num?)?.toInt() ?? 0,
    );
  }

  /// Asks pbs.twimg.com for the full-size file instead of the timeline-sized
  /// default. Keeping the existing query (format, etc.) intact matters for PNGs.
  static String _originalImageUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host != 'pbs.twimg.com') return url;
    return uri
        .replace(queryParameters: {...uri.queryParameters, 'name': 'orig'})
        .toString();
  }

  static String _cleanTitle(String text, String author) {
    var value = text;
    // Remove the trailing t.co link that usually points at the attached media.
    value = value.replaceFirst(RegExp(r'\s*https?://\S+\s*$'), '').trim();
    value = value.replaceAll(RegExp(r'\s+'), ' ');
    if (value.isEmpty) {
      return author.isEmpty ? 'X media' : 'X media by @$author';
    }
    return value.length > 160 ? '${value.substring(0, 157)}...' : value;
  }

  ResolvedMedia _direct(String url) {
    final path = Uri.tryParse(url)?.path ?? '';
    final name = p.basenameWithoutExtension(path);
    final title = name.isEmpty
        ? 'X media'
        : name.replaceAll(RegExp(r'[_+]'), ' ');
    final kind = LinkParser.isGifFile(url)
        ? MediaKind.gif
        : LinkParser.isImageFile(url)
        ? MediaKind.image
        : MediaKind.video;
    final target = kind == MediaKind.image ? _originalImageUrl(url) : url;
    return ResolvedMedia(
      title: title,
      kind: kind,
      subreddit: 'X',
      videoUrl: kind == MediaKind.image ? null : target,
      images: kind == MediaKind.image ? [target] : const [],
    );
  }
}
