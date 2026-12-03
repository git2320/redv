import 'link_parser.dart';

/// Reddit returns HTML-escaped URLs in JSON (`&amp;`, `&lt;`, ...).
String unescapeRedditUrl(String url) => url
    .replaceAll('&amp;', '&')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&#39;', "'")
    .replaceAll('&quot;', '"');

/// Pulls every direct media URL out of one saved-post payload.
///
/// Saved listings carry enough detail to download without a second request:
/// galleries expose `media_metadata`, videos expose `secure_media.reddit_video`
/// and images expose `url_overridden_by_dest` or a preview.
List<String> savedMediaUrls(Map<String, dynamic> data) {
  final urls = <String>[];

  void addMedia(Object? raw) {
    if (raw is! String) return;
    final url = unescapeRedditUrl(raw).trim();
    if (!url.startsWith('http')) return;
    if (!LinkParser.isMediaFile(url) && !LinkParser.isGifFile(url)) return;
    if (!urls.contains(url)) urls.add(url);
  }

  // Galleries: one entry per image, preferring the animated version.
  if (data['is_gallery'] == true) {
    final meta = data['media_metadata'];
    if (meta is Map) {
      for (final entry in meta.values) {
        if (entry is! Map) continue;
        final status = entry['status'];
        if (status != null && status != 'valid') continue;
        final sizes = entry['s'];
        if (sizes is Map) addMedia(sizes['gif'] ?? sizes['u']);
      }
    }
  }

  // Reddit-hosted video: fallback_url is a single muxed MP4.
  for (final key in ['secure_media', 'media']) {
    final media = data[key];
    if (media is Map && media['reddit_video'] is Map) {
      final video = media['reddit_video'] as Map;
      addMedia(video['fallback_url']);
    }
  }

  // Direct image or file link.
  addMedia(data['url_overridden_by_dest']);
  addMedia(data['url']);

  // Image posts that only expose a preview.
  if (urls.isEmpty) {
    final preview = data['preview'];
    if (preview is Map) {
      final images = preview['images'];
      if (images is List && images.isNotEmpty) {
        final first = images.first;
        if (first is Map) {
          final source = first['source'];
          if (source is Map) addMedia(source['url']);
        }
      }
    }
  }

  // Crossposts keep the media on the parent post.
  if (urls.isEmpty) {
    final parents = data['crosspost_parent_list'];
    if (parents is List && parents.isNotEmpty) {
      final parent = parents.first;
      if (parent is Map) {
        urls.addAll(savedMediaUrls(Map<String, dynamic>.from(parent)));
      }
    }
  }

  return urls;
}
