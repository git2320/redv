import 'package:path/path.dart' as p;

class LinkParser {
  const LinkParser._();

  static final RegExp _urlPattern = RegExp(
    r'https?://[^\s<>"]+',
    caseSensitive: false,
  );

  static const _mediaExtensions = {
    '.mp4',
    '.m4v',
    '.webm',
    '.mov',
    '.mkv',
    '.gif',
    '.gifv',
    '.jpg',
    '.jpeg',
    '.png',
    '.webp',
    '.mp3',
    '.m4a',
    '.aac',
    '.wav',
  };

  /// Pulls the first http(s) URL out of pasted text.
  static String? extractUrl(String text) {
    final urls = extractUrls(text);
    return urls.isEmpty ? null : urls.first;
  }

  /// Pulls every distinct http(s) URL out of pasted text, in order.
  static List<String> extractUrls(String text) {
    final seen = <String>{};
    final urls = <String>[];
    for (final match in _urlPattern.allMatches(text.trim())) {
      final url = match.group(0)!.replaceAll(RegExp(r'[)\].,;]+$'), '');
      if (url.length > 8 && seen.add(url)) urls.add(url);
    }
    return urls;
  }

  static bool isRedditHost(String url) {
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    return host == 'reddit.com' ||
        host.endsWith('.reddit.com') ||
        host == 'redd.it' ||
        host.endsWith('.redd.it');
  }

  static bool isRedditPost(String url) {
    if (!isRedditHost(url)) return false;
    final uri = Uri.tryParse(url);
    if (uri == null) return false;
    final host = uri.host.toLowerCase();
    // Media CDNs are direct files, not post pages.
    if (host == 'i.redd.it' ||
        host == 'v.redd.it' ||
        host == 'preview.redd.it' ||
        host == 'external-preview.redd.it' ||
        host.endsWith('.redd.it')) {
      return false;
    }
    // redd.it/<id> is a post short link.
    if (host == 'redd.it') return true;
    final segments = uri.pathSegments;
    return segments.contains('comments') ||
        segments.contains('gallery') ||
        uri.path.toLowerCase().contains('/s/');
  }

  static bool isPinterestHost(String url) {
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    return host == 'pin.it' ||
        host.endsWith('.pin.it') ||
        RegExp(r'(^|\.)pinterest\.[a-z.]+$').hasMatch(host);
  }

  static bool isVreddit(String url) {
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    return host == 'v.redd.it' || host.endsWith('.v.redd.it');
  }

  static bool isMediaFile(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return false;
    final ext = p.extension(uri.path).toLowerCase();
    return _mediaExtensions.contains(ext);
  }

  static bool isImageFile(String url) {
    final ext = p.extension(Uri.tryParse(url)?.path ?? '').toLowerCase();
    return {'.jpg', '.jpeg', '.png', '.webp'}.contains(ext);
  }

  static bool isGifFile(String url) {
    final ext = p.extension(Uri.tryParse(url)?.path ?? '').toLowerCase();
    return ext == '.gif' || ext == '.gifv';
  }

  /// Strips query, fragments and trailing slash, then appends `/` if needed.
  static String cleanPostUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return url;
    var path = uri.path;
    while (path.endsWith('/')) {
      path = path.substring(0, path.length - 1);
    }
    return '${uri.scheme}://${uri.host}$path';
  }

  static bool looksLikeRedditMediaId(String url) {
    final segments = Uri.tryParse(url)?.pathSegments ?? const [];
    return segments.isNotEmpty &&
        RegExp(r'^[a-z0-9]{5,10}$').hasMatch(segments.first);
  }
}
