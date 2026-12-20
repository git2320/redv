import 'dart:convert';

/// A queue entry that asks yt-dlp to resolve a page (and optionally one of its
/// formats) when the download worker picks it up.
///
/// Direct CDN URLs expire, so the browser never stores them: it stores the
/// page URL plus the chosen format id in this compact `ytdlp:` link, and the
/// worker probes again right before downloading.
class YtdlpLink {
  const YtdlpLink({
    required this.pageUrl,
    this.formatId,
    this.title,
    this.fallbacks = const [],
  });

  final String pageUrl;
  final String? formatId;
  final String? title;

  /// Reddit-hosted copies of the same clip (for example
  /// `preview.reddit_video_preview`), tried when the source page is gone.
  final List<String> fallbacks;

  static const String scheme = 'ytdlp';

  static bool isLink(String value) => value.trim().startsWith('$scheme:');

  String encode() {
    final payload = jsonEncode({
      'u': pageUrl,
      if (formatId != null && formatId!.isNotEmpty) 'f': formatId,
      if (title != null && title!.isNotEmpty) 't': title,
      if (fallbacks.isNotEmpty) 'b': fallbacks,
    });
    final encoded = base64Url.encode(utf8.encode(payload)).replaceAll('=', '');
    return '$scheme:$encoded';
  }

  static YtdlpLink? tryParse(String value) {
    final raw = value.trim();
    if (!isLink(raw)) return null;
    var body = raw.substring(scheme.length + 1);
    if (body.isEmpty) return null;
    final padding = body.length % 4;
    if (padding != 0) body += '=' * (4 - padding);
    try {
      final decoded = jsonDecode(utf8.decode(base64Url.decode(body)));
      if (decoded is! Map) return null;
      final url = decoded['u'];
      if (url is! String || !url.startsWith('http')) return null;
      final format = decoded['f'];
      final title = decoded['t'];
      final fallbacks = <String>[];
      final rawFallbacks = decoded['b'];
      if (rawFallbacks is List) {
        for (final fallback in rawFallbacks) {
          if (fallback is! String) continue;
          final cleaned = fallback.trim();
          if (!cleaned.startsWith('http') || fallbacks.contains(cleaned)) {
            continue;
          }
          fallbacks.add(cleaned);
        }
      }
      return YtdlpLink(
        pageUrl: url,
        formatId: format is String && format.isNotEmpty ? format : null,
        title: title is String && title.isNotEmpty ? title : null,
        fallbacks: fallbacks,
      );
    } catch (_) {
      return null;
    }
  }
}
