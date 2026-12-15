import 'dart:convert';

/// A queue entry for a media file that was found inside a web page.
///
/// The browser stores the file URL together with the page it was found on, so
/// the download worker can send the right `Referer` (many CDNs reject hotlinks)
/// and the library can still show the page the file came from.
class MediaLink {
  const MediaLink({
    required this.url,
    required this.kind,
    this.referer,
    this.title,
  });

  final String url;
  final String kind; // video, audio, image, gif
  final String? referer;
  final String? title;

  static const String scheme = 'media';

  static bool isLink(String value) => value.trim().startsWith('$scheme:');

  String encode() {
    final payload = jsonEncode({
      'u': url,
      'k': kind,
      if (referer != null && referer!.isNotEmpty) 'r': referer,
      if (title != null && title!.isNotEmpty) 't': title,
    });
    final encoded = base64Url.encode(utf8.encode(payload)).replaceAll('=', '');
    return '$scheme:$encoded';
  }

  static MediaLink? tryParse(String value) {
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
      final kind = decoded['k'];
      final referer = decoded['r'];
      final title = decoded['t'];
      return MediaLink(
        url: url,
        kind: kind is String && kind.isNotEmpty ? kind : 'video',
        referer: referer is String && referer.isNotEmpty ? referer : null,
        title: title is String && title.isNotEmpty ? title : null,
      );
    } catch (_) {
      return null;
    }
  }
}
