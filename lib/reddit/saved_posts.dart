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
/// galleries expose `media_metadata`, videos expose
/// `secure_media.reddit_video` and images expose `url_overridden_by_dest` or a
/// preview.
List<String> savedMediaUrls(Map<String, dynamic> data) {
  final urls = <String>[];

  String? cleanUrl(Object? raw) {
    if (raw is! String) return null;
    final url = unescapeRedditUrl(raw).trim();
    if (!url.startsWith('http')) return null;
    return url;
  }

  void addUrl(Object? raw) {
    final url = cleanUrl(raw);
    if (url == null || urls.contains(url)) return;
    urls.add(url);
  }

  void addMedia(Object? raw) {
    final url = cleanUrl(raw);
    if (url == null) return;
    if (!LinkParser.isMediaFile(url) && !LinkParser.isGifFile(url)) return;
    if (!urls.contains(url)) urls.add(url);
  }

  // Galleries: one entry per image, preferring the animated version. A few
  // posts expose media_metadata without the is_gallery flag, so multi-entry
  // metadata is treated the same way.
  final metadata = data['media_metadata'];
  if (data['is_gallery'] == true ||
      (metadata is Map && metadata.length > 1)) {
    if (metadata is Map) {
      for (final entry in metadata.values) {
        if (entry is! Map) continue;
        final status = entry['status'];
        if (status != null && status != 'valid') continue;
        final sizes = entry['s'];
        String? candidate;
        if (sizes is Map) {
          candidate = cleanUrl(sizes['gif']) ?? cleanUrl(sizes['u']);
        }
        if (candidate == null && entry['p'] is List) {
          // Fallback to the largest preview if the source sizes are missing.
          for (final size in (entry['p'] as List).reversed) {
            if (size is Map) {
              candidate = cleanUrl(size['u']);
              if (candidate != null) break;
            }
          }
        }
        if (candidate != null) addMedia(candidate);
      }
    }
  }

  // Reddit-hosted video: prefer the DASH or HLS manifest because fallback_url
  // is a video-only stream without the audio track. The download worker
  // resolves the manifest and muxes audio back in.
  Map? redditVideo;
  for (final key in ['secure_media', 'media']) {
    final media = data[key];
    if (media is Map && media['reddit_video'] is Map) {
      redditVideo = media['reddit_video'] as Map;
      break;
    }
  }
  if (redditVideo != null) {
    final dash = cleanUrl(redditVideo['dash_url']);
    final hls = cleanUrl(redditVideo['hls_url']);
    if (dash != null) {
      addUrl(dash);
    } else if (hls != null) {
      addUrl(hls);
    } else {
      addMedia(redditVideo['fallback_url']);
    }
  }

  // Direct image or file link.
  addMedia(data['url_overridden_by_dest']);
  addMedia(data['url']);

  // Crossposts keep the full media on the parent post. Check this before the
  // single preview fallback, otherwise a crossposted gallery only yields its
  // first image.
  if (urls.isEmpty) {
    final parents = data['crosspost_parent_list'];
    if (parents is List && parents.isNotEmpty) {
      final parent = parents.first;
      if (parent is Map) {
        urls.addAll(savedMediaUrls(Map<String, dynamic>.from(parent)));
      }
    }
  }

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
          if (urls.isEmpty && first['resolutions'] is List) {
            for (final resolution in (first['resolutions'] as List).reversed) {
              if (resolution is Map) {
                addMedia(resolution['url']);
                if (urls.isNotEmpty) break;
              }
            }
          }
        }
      }
    }
  }

  return urls;
}
