import '../browser/ytdlp_link.dart';
import 'link_parser.dart';

/// Reddit returns HTML-escaped URLs in JSON (`&amp;`, `&lt;`, ...).
String unescapeRedditUrl(String url) => url
    .replaceAll('&amp;', '&')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&#39;', "'")
    .replaceAll('&quot;', '"');

/// True when a saved Reddit post is gone or none of its gallery media is
/// still valid, so there is nothing left to download for it.
bool savedPostUnavailable(Map<String, dynamic> data) {
  String text(Object? value) => (value ?? '').toString().trim().toLowerCase();
  final removedCategory = text(data['removed_by_category']);
  if (removedCategory.isNotEmpty) return true;
  if (text(data['removed_by']).isNotEmpty) return true;
  final title = text(data['title']);
  final selftext = text(data['selftext']);
  for (final value in [title, selftext]) {
    if (value == '[removed]' || value == '[deleted]') return true;
  }
  final metadata = data['media_metadata'];
  if (data['is_gallery'] == true || (metadata is Map && metadata.length > 1)) {
    if (metadata is Map && metadata.isNotEmpty) {
      final entries = metadata.values.whereType<Map>().toList();
      if (entries.isNotEmpty &&
          entries.every((entry) {
            final status = entry['status'];
            return status != null && status != 'valid';
          })) {
        return true;
      }
    }
  }
  return false;
}

/// Pulls every downloadable media entry out of one saved-post payload.
///
/// Saved listings carry enough detail to download without a second request:
/// galleries expose `media_metadata` (images, animated GIFs and gallery
/// videos), hosted videos expose `secure_media.reddit_video`, and direct
/// files expose `url_overridden_by_dest` or `url`.
///
/// Posts that link to an external video/GIF page (YouTube, RedGIFs, Giphy,
/// Imgur, Streamable, ...) are queued as compact yt-dlp links, because their
/// Reddit preview is only a thumbnail image. A preview image is used only for
/// genuine image posts.
List<String> savedMediaUrls(Map<String, dynamic> data) {
  final urls = <String>[];
  final added = <String>{};
  var metadataHasVisualMedia = false;

  String? cleanUrl(Object? raw) {
    if (raw is! String) return null;
    final url = unescapeRedditUrl(raw).trim();
    if (!url.startsWith('http')) return null;
    return _normalizeImgurGifv(url);
  }

  bool addValue(String value) {
    if (value.isEmpty || !added.add(value)) return false;
    urls.add(value);
    return true;
  }

  bool isImageUrl(String url) =>
      LinkParser.isImageFile(url) && !LinkParser.isGifFile(url);

  bool isVideoOrGifUrl(String url) {
    if (LinkParser.isGifFile(url)) return true;
    final path = Uri.tryParse(url)?.path.toLowerCase() ?? '';
    if (path.endsWith('.mpd') || path.endsWith('.m3u8')) return true;
    if (path.endsWith('.mp4') ||
        path.endsWith('.m4v') ||
        path.endsWith('.webm') ||
        path.endsWith('.mov') ||
        path.endsWith('.mkv')) {
      return true;
    }
    return false;
  }

  bool isDirectMedia(String url) =>
      LinkParser.isMediaFile(url) || isVideoOrGifUrl(url);

  bool addVisualMedia(Object? raw) {
    final url = cleanUrl(raw);
    if (url == null || !isDirectMedia(url) || isImageUrl(url)) return false;
    return addValue(url);
  }

  bool addImage(Object? raw) {
    final url = cleanUrl(raw);
    if (url == null) return false;
    if (!isDirectMedia(url) || !isImageUrl(url)) return false;
    return addValue(url);
  }

  bool addLargestPreview(Object? previews) {
    if (previews is! List) return false;
    for (final size in previews.reversed) {
      if (size is Map && addImage(size['u'])) return true;
    }
    return false;
  }

  // Galleries: one entry per image, preferring the animated version. A few
  // posts expose media_metadata without the is_gallery flag, so multi-entry
  // metadata is treated the same way.
  final metadata = data['media_metadata'];
  if (data['is_gallery'] == true || (metadata is Map && metadata.length > 1)) {
    if (metadata is Map) {
      for (final entry in metadata.values) {
        if (entry is! Map) continue;
        final status = entry['status'];
        if (status != null && status != 'valid') continue;
        final sizes = entry['s'];
        final type = entry['e']?.toString();
        final mime = (entry['m']?.toString() ?? '').toLowerCase();
        final hasGifSize = sizes is Map && cleanUrl(sizes['gif']) != null;
        final hasMp4Size = sizes is Map && cleanUrl(sizes['mp4']) != null;
        final sourceUrl = sizes is Map ? cleanUrl(sizes['u']) : null;
        final hasGifSource =
            sourceUrl != null && LinkParser.isGifFile(sourceUrl);
        final hasVisualSource =
            sourceUrl != null && isVideoOrGifUrl(sourceUrl) && !hasGifSource;
        final isGalleryVideo = type == 'RedditVideo';
        final isGif =
            type == 'AnimatedImage' ||
            entry['isGif'] == true ||
            mime == 'image/gif' ||
            hasGifSize ||
            hasGifSource;
        final isVisual =
            isGalleryVideo || isGif || hasMp4Size || hasVisualSource;

        if (isVisual) {
          metadataHasVisualMedia = true;
          var entryAdded = false;
          if (isGalleryVideo) {
            final dash =
                cleanUrl(entry['dashUrl']) ?? cleanUrl(entry['dash_url']);
            final hls = cleanUrl(entry['hlsUrl']) ?? cleanUrl(entry['hls_url']);
            if (dash != null) {
              entryAdded = addValue(dash);
            } else if (hls != null) {
              entryAdded = addValue(hls);
            } else if (sizes is Map) {
              // Some clients expose a direct MP4 or GIF on the metadata entry.
              entryAdded =
                  addVisualMedia(sizes['mp4']) || addVisualMedia(sizes['gif']);
              if (!entryAdded) {
                final u = sizes['u'];
                entryAdded = addVisualMedia(
                  u is String ? (_redditOriginalFromPreview(u) ?? u) : u,
                );
              }
            }
          } else {
            if (sizes is Map) {
              // Animated entries keep their GIF when available, then MP4, and
              // only use `u` when it is itself a GIF/video rather than a still.
              entryAdded = addVisualMedia(sizes['gif']);
              if (!entryAdded && mime == 'image/gif') {
                final id = entry['id']?.toString() ?? '';
                if (id.isNotEmpty) {
                  entryAdded = addVisualMedia('https://i.redd.it/$id.gif');
                }
              }
              if (!entryAdded) entryAdded = addVisualMedia(sizes['mp4']);
              if (!entryAdded) {
                final u = sizes['u'];
                entryAdded = addVisualMedia(
                  u is String ? (_redditOriginalFromPreview(u) ?? u) : u,
                );
              }
            }
            if (!entryAdded && isGif) {
              final id = entry['id']?.toString() ?? '';
              if (id.isNotEmpty) {
                entryAdded = addVisualMedia('https://i.redd.it/$id.gif');
              }
            }
          }
          // Never replace a gallery video/GIF with a still preview.
          continue;
        }

        final imageAdded = sizes is Map && addImage(sizes['u']);
        if (!imageAdded) addLargestPreview(entry['p']);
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
    metadataHasVisualMedia = true;
    final dash = cleanUrl(redditVideo['dash_url']);
    final hls = cleanUrl(redditVideo['hls_url']);
    if (dash != null) {
      addValue(dash);
    } else if (hls != null) {
      addValue(hls);
    } else {
      addVisualMedia(redditVideo['fallback_url']);
    }
  }

  // Direct file links. Look at every destination first so a still preview
  // never gets queued next to a video/GIF from the same post.
  final destinations = <String>[];
  for (final raw in [data['url_overridden_by_dest'], data['url']]) {
    final url = cleanUrl(raw);
    if (url == null || destinations.contains(url)) continue;
    destinations.add(url);
  }

  final imageDestinations = <String>[];
  final externalDestinations = <String>[];
  for (final url in destinations) {
    if (isVideoOrGifUrl(url)) {
      addValue(url);
    } else if (LinkParser.isMediaFile(url)) {
      if (isImageUrl(url)) {
        imageDestinations.add(url);
      } else {
        addValue(url);
      }
    } else {
      externalDestinations.add(url);
    }
  }

  // Crossposts keep the full media on the parent post. Check this before the
  // single preview fallback, otherwise a crossposted gallery only yields its
  // first image.
  if (urls.isEmpty) {
    final parents = data['crosspost_parent_list'];
    if (parents is List && parents.isNotEmpty) {
      final parent = parents.first;
      if (parent is Map) {
        for (final url in savedMediaUrls(Map<String, dynamic>.from(parent))) {
          addValue(url);
        }
      }
    }
  }

  final postHint = (data['post_hint']?.toString() ?? '').toLowerCase();
  final metadataHasVideoEntry =
      metadata is Map &&
      metadata.values.any(
        (entry) =>
            entry is Map &&
            (entry['e'] == 'RedditVideo' ||
                entry['e'] == 'AnimatedImage' ||
                entry['isGif'] == true ||
                (entry['s'] is Map && entry['s']['mp4'] != null)),
      );
  final hostedVisualPost =
      data['is_video'] == true ||
      postHint == 'hosted:video' ||
      postHint == 'rich:video' ||
      redditVideo != null ||
      metadataHasVisualMedia ||
      metadataHasVideoEntry;

  bool isExternalMediaDestination(String url) {
    if (LinkParser.isRedditHost(url)) return false;
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    if (_isXHost(host) || _isPinterestHost(host)) return true;
    return hostedVisualPost || _hasExternalMediaHint(data, host);
  }

  final hasExternalMedia = externalDestinations.any(isExternalMediaDestination);

  // Direct images are only used when this is not a video/GIF post and the
  // post is not pointing at an external media page.
  if (urls.isEmpty &&
      imageDestinations.isNotEmpty &&
      !hostedVisualPost &&
      !hasExternalMedia) {
    for (final url in imageDestinations) {
      addValue(url);
    }
  }

  // External video/GIF pages are resolved by yt-dlp instead of downloading
  // Reddit's thumbnail preview. X/Twitter and Pinterest posts keep their own
  // resolvers, and Reddit links stay plain Reddit links.
  if (urls.isEmpty && externalDestinations.isNotEmpty) {
    final fallbacks = _externalPreviewFallbacks(data, cleanUrl);
    for (final url in externalDestinations) {
      final queued = _pageOrYtdlpLink(data, url, hostedVisualPost, fallbacks);
      if (queued != null) addValue(queued);
    }
  }

  // Image posts that only expose a preview. Never use a still preview when
  // the post itself is a video, GIF or explicit link page, but still recover
  // an animated/original media URL hidden in the preview if present.
  if (urls.isEmpty) {
    final hasExternalArticle =
        externalDestinations.any((url) => !LinkParser.isRedditHost(url)) &&
        !hasExternalMedia;
    final allowStillPreview =
        !hostedVisualPost && postHint != 'link' && !hasExternalArticle;
    final preview = data['preview'];
    if (preview is Map) {
      final images = preview['images'];
      if (images is List && images.isNotEmpty) {
        final first = images.first;
        if (first is Map) {
          if (!_addPreviewAnimation(first, addVisualMedia)) {
            final source = first['source'];
            if (source is Map) {
              final raw = cleanUrl(source['url']);
              final original = raw == null
                  ? null
                  : _redditOriginalFromPreview(raw);
              if (original != null) {
                addVisualMedia(original);
              } else if (allowStillPreview) {
                addImage(raw);
              }
            }
            if (urls.isEmpty && first['resolutions'] is List) {
              for (final resolution
                  in (first['resolutions'] as List).reversed) {
                if (resolution is Map) {
                  final raw = cleanUrl(resolution['url']);
                  final original = raw == null
                      ? null
                      : _redditOriginalFromPreview(raw);
                  if (original != null) {
                    if (addVisualMedia(original)) break;
                  } else if (allowStillPreview && addImage(raw)) {
                    break;
                  }
                }
              }
            }
          }
        }
      }
    }
  }

  return urls;
}

/// Adds an animated preview variant (MP4/GIF) when the preview itself carries
/// one, so a GIF/video post never falls back to its still thumbnail.
bool _addPreviewAnimation(
  Map first,
  bool Function(Object? raw) addVisualMedia,
) {
  final variants = first['variants'];
  if (variants is! Map) return false;
  for (final name in ['gif', 'mp4']) {
    final variant = variants[name];
    if (variant is! Map) continue;
    final source = variant['source'];
    if (source is! Map) continue;
    final raw = source['url'];
    if (raw is! String) continue;
    final recovered = _redditOriginalFromPreview(raw) ?? raw;
    if (addVisualMedia(recovered)) return true;
  }
  return false;
}

/// Returns the queue entry for a post destination URL: a plain URL for Reddit,
/// X/Twitter and Pinterest links, a compact `ytdlp:` link for external
/// video/GIF pages, or null when the destination is just an article link.
String? _pageOrYtdlpLink(
  Map<String, dynamic> data,
  String url,
  bool hostedVisualPost,
  List<String> fallbacks,
) {
  final uri = Uri.tryParse(url);
  if (uri == null) return null;
  final host = uri.host.toLowerCase();
  if (LinkParser.isRedditHost(url)) {
    // A Reddit link is only a download target when it is the v.redd.it page
    // of a hosted video/gallery. Ordinary Reddit links are skipped.
    return LinkParser.isVreddit(url) && hostedVisualPost ? url : null;
  }
  if (_isXHost(host) || _isPinterestHost(host)) return url;

  final isMediaPage = hostedVisualPost || _hasExternalMediaHint(data, host);
  if (!isMediaPage) return null;
  return YtdlpLink(pageUrl: url, fallbacks: fallbacks).encode();
}

/// Reddit-hosted copies of an external clip that can stand in when the source
/// page has been deleted or the provider is gone.
///
/// `preview.reddit_video_preview` carries a Reddit DASH/HLS video for many
/// GIF/video links (including crossposts and Gfycat links whose site is dead),
/// while the preview's animated `mp4`/`gif` variants are direct fallbacks.
/// Still thumbnails and normal JPEG/PNG preview sources are never included.
List<String> _externalPreviewFallbacks(
  Map<String, dynamic> data,
  String? Function(Object? raw) cleanUrl,
) {
  final fallbacks = <String>[];
  final seen = <String>{};

  bool playable(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return false;
    final path = uri.path.toLowerCase();
    if (path.endsWith('.mp4') ||
        path.endsWith('.webm') ||
        path.endsWith('.mov') ||
        path.endsWith('.m3u8') ||
        path.endsWith('.mpd') ||
        path.endsWith('.gif')) {
      return true;
    }
    // `v.redd.it/<id>/DASH_720` and `HLS_...` fallbacks have no extension.
    return (uri.host == 'v.redd.it' || uri.host.endsWith('.v.redd.it')) &&
        (path.contains('dash_') || path.contains('hls_'));
  }

  void add(Object? raw) {
    final url = cleanUrl(raw);
    if (url == null || !playable(url) || !seen.add(url)) return;
    fallbacks.add(url);
  }

  void collect(Map<String, dynamic> post) {
    final preview = post['preview'];
    if (preview is! Map) return;
    final rvp = preview['reddit_video_preview'];
    if (rvp is Map) {
      for (final key in ['dash_url', 'hls_url', 'fallback_url']) {
        add(rvp[key]);
      }
    }
    final images = preview['images'];
    if (images is List && images.isNotEmpty && images.first is Map) {
      final variants = (images.first as Map)['variants'];
      if (variants is Map) {
        for (final name in ['mp4', 'gif']) {
          final variant = variants[name];
          if (variant is Map) {
            final source = variant['source'];
            if (source is Map) add(source['url']);
          }
        }
      }
    }
  }

  collect(data);
  final parents = data['crosspost_parent_list'];
  if (parents is List) {
    for (final parent in parents) {
      if (parent is Map) collect(Map<String, dynamic>.from(parent));
    }
  }
  return fallbacks;
}

bool _isXHost(String host) =>
    host == 'x.com' ||
    host.endsWith('.x.com') ||
    host == 'twitter.com' ||
    host.endsWith('.twitter.com') ||
    host == 't.co';

bool _isPinterestHost(String host) =>
    host == 'pin.it' ||
    host.endsWith('.pin.it') ||
    RegExp(r'(^|\.)pinterest\.[a-z.]+$').hasMatch(host);

const _videoOrGifHosts = {
  'youtube.com',
  'youtu.be',
  'vimeo.com',
  'streamable.com',
  'gfycat.com',
  'redgifs.com',
  'giphy.com',
  'imgur.com',
  'tenor.com',
  'imgflip.com',
  'twitch.tv',
  'tiktok.com',
  'dailymotion.com',
  'dai.ly',
  'facebook.com',
  'fb.watch',
  'instagram.com',
  'gifs.com',
  'makeagif.com',
  'gifbin.com',
  'coub.com',
  'rumble.com',
  'bitchute.com',
  'videodelivery.net',
  'streamja.com',
};

bool _hasExternalMediaHint(Map<String, dynamic> data, String host) {
  if (_videoOrGifHosts.any((base) => host == base || host.endsWith('.$base'))) {
    return true;
  }
  for (final key in ['media', 'secure_media']) {
    final media = data[key];
    if (media is! Map) continue;
    if (media['oembed'] is Map) return true;
    final type = (media['type']?.toString() ?? '').toLowerCase();
    if (type.isNotEmpty && type != 'reddit.com') return true;
  }
  for (final key in ['media_embed', 'secure_media_embed']) {
    final embed = data[key];
    if (embed is Map && (embed['content']?.toString() ?? '').isNotEmpty) {
      return true;
    }
  }
  final preview = data['preview'];
  if (preview is Map) {
    final images = preview['images'];
    if (images is List && images.isNotEmpty && images.first is Map) {
      final variants = (images.first as Map)['variants'];
      if (variants is Map &&
          (variants['mp4'] != null || variants['gif'] != null)) {
        return true;
      }
    }
  }
  return false;
}

/// Reddit previews of a GIF/video can point at the original i.redd.it path
/// with a still-image query (`?format=png8`). Recover the untouched file.
String? _redditOriginalFromPreview(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null) return null;
  final host = uri.host.toLowerCase();
  if (host != 'preview.redd.it') return null;
  final path = uri.path.toLowerCase();
  if (path.endsWith('.gif') ||
      path.endsWith('.mp4') ||
      path.endsWith('.webm')) {
    return 'https://i.redd.it${uri.path}';
  }
  return null;
}

/// Imgur's `i.imgur.com/<id>.gifv` URL serves an HTML player, while the same
/// id with `.mp4` is the direct video file. Saved Reddit GIF posts often use
/// the `.gifv` form, so queue the MP4 instead of downloading HTML as a GIF.
String _normalizeImgurGifv(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null) return url;
  final host = uri.host.toLowerCase();
  if (host != 'i.imgur.com' &&
      host != 'imgur.com' &&
      host != 'www.imgur.com' &&
      host != 'm.imgur.com') {
    return url;
  }
  final path = uri.path;
  if (!path.toLowerCase().endsWith('.gifv')) return url;
  final mp4Path = '${path.substring(0, path.length - 5)}.mp4';
  if (host == 'i.imgur.com') {
    return uri.replace(path: mp4Path).toString();
  }
  return uri.replace(host: 'i.imgur.com', path: mp4Path).toString();
}
