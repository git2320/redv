/// Parsing and ranking of the `yt-dlp --dump-single-json` answer.
///
/// Kept free of Flutter so the ranking rules can be unit tested. The browser
/// shows one row per playable rendition, and the download queue resolves the
/// same row again when it downloads, because direct CDN URLs expire.
library;

import 'dart:convert';

class YtdlpFormat {
  const YtdlpFormat({
    required this.id,
    required this.ext,
    this.width = 0,
    this.height = 0,
    this.vcodec = '',
    this.acodec = '',
    this.protocol = '',
    this.url = '',
    this.tbr = 0,
    this.abr = 0,
    this.bytes = 0,
    this.note = '',
    this.headers = const {},
  });

  final String id;
  final String ext;
  final int width;
  final int height;
  final String vcodec;
  final String acodec;
  final String protocol;
  final String url;
  final double tbr;
  final double abr;

  /// Size in bytes as reported by yt-dlp, 0 when unknown.
  final int bytes;
  final String note;
  final Map<String, String> headers;

  bool get hasVideo => (vcodec.isNotEmpty && vcodec != 'none') || height > 0;
  bool get hasAudio => acodec.isNotEmpty && acodec != 'none';

  bool get isHls {
    if (protocol.contains('m3u8')) return true;
    final path = Uri.tryParse(url)?.path ?? '';
    return path.endsWith('.m3u8');
  }

  /// DASH manifests need a full stream downloader; the queue only fetches
  /// files and HLS playlists, so these renditions are listed but not offered.
  bool get isDash {
    if (protocol.contains('dash')) return true;
    final path = Uri.tryParse(url)?.path ?? '';
    return path.endsWith('.mpd');
  }

  /// HLS carries its own audio track, so it needs no separate merge.
  bool get isMuxed => (hasVideo && hasAudio) || (isHls && hasVideo);

  int get pixels => width > 0 && height > 0 ? width * height : height * height;
}

/// One row the browser offers to download.
class YtdlpChoice {
  const YtdlpChoice({
    required this.format,
    this.audio,
    this.formatId,
    required this.label,
    required this.detail,
    required this.kind,
  });

  final YtdlpFormat format;

  /// Audio stream to mux with [format] when the video has no audio.
  final YtdlpFormat? audio;

  /// Null means "best available", re-selected at download time.
  final String? formatId;
  final String label;
  final String detail;
  final String kind; // 'video' or 'audio'

  bool get needsMerge => audio != null;

  int get bytes => format.bytes + (audio?.bytes ?? 0);

  String get ext => format.ext.toUpperCase();
}

class YtdlpInfo {
  const YtdlpInfo({
    required this.pageUrl,
    required this.title,
    required this.formats,
    this.thumbnail,
    this.durationMs = 0,
    this.extractor = '',
  });

  final String pageUrl;
  final String title;
  final List<YtdlpFormat> formats;
  final String? thumbnail;
  final int durationMs;
  final String extractor;

  /// Parses a `--dump-single-json` body. Playlists fall back to their first
  /// entry. Returns null when the answer carries no usable format.
  static YtdlpInfo? fromJson(String body) {
    final decoded = _decode(body);
    if (decoded == null) return null;
    var root = decoded;
    if (root['_type'] == 'playlist') {
      final entries = root['entries'];
      if (entries is List && entries.isNotEmpty && entries.first is Map) {
        root = _stringMap(entries.first)!;
      }
    }
    final title = _text(root['title']);
    final url = _text(root['webpage_url']);
    final formats = <YtdlpFormat>[];
    final rawFormats = root['formats'];
    if (rawFormats is List) {
      for (final raw in rawFormats) {
        final format = _format(raw);
        if (format != null && format.url.isNotEmpty) formats.add(format);
      }
    }
    if (formats.isEmpty) {
      final single = _format(root, fallbackId: 'best');
      if (single != null && single.url.isNotEmpty) formats.add(single);
    }
    if (formats.isEmpty) return null;
    // Storyboard images are not downloadable media.
    formats.removeWhere((format) => format.ext == 'mhtml');
    if (formats.isEmpty) return null;
    final duration = _number(root['duration']);
    return YtdlpInfo(
      pageUrl: url,
      title: title,
      formats: formats,
      thumbnail: _text(root['thumbnail']).isEmpty
          ? null
          : _text(root['thumbnail']),
      durationMs: (duration * 1000).round(),
      extractor: _text(root['extractor_key']),
    );
  }

  /// All playable renditions, best first, deduplicated by height.
  List<YtdlpChoice> choices() {
    final bestAudio = _bestAudio();
    final videoFormats = formats
        .where((format) => format.hasVideo && !format.isDash)
        .toList(growable: false);

    final byHeight = <int, YtdlpFormat>{};
    for (final format in videoFormats) {
      final height = format.height > 0 ? format.height : 0;
      final current = byHeight[height];
      if (current == null || _preferVideo(format, current)) {
        byHeight[height] = format;
      }
    }

    final sorted = byHeight.values.toList()
      ..sort((a, b) => b.pixels.compareTo(a.pixels));

    final choices = <YtdlpChoice>[];
    for (final format in sorted) {
      final audio = format.isMuxed ? null : bestAudio;
      final needsMerge = audio != null;
      final size = _sizeLabel(format.bytes + (audio?.bytes ?? 0));
      choices.add(
        YtdlpChoice(
          format: format,
          audio: audio,
          formatId: format.id,
          label: format.height > 0 ? '${format.height}p' : 'Video',
          detail: [
            format.ext.toUpperCase(),
            if (format.isHls) 'HLS',
            if (needsMerge) 'merges ${audio.ext.toUpperCase()} audio',
            if (!needsMerge && format.isMuxed) 'video + audio',
            if (!needsMerge && !format.isMuxed) 'video only',
            if (size.isNotEmpty) size,
            if (format.note.isNotEmpty) format.note,
          ].join(' · '),
          kind: 'video',
        ),
      );
    }

    if (bestAudio != null) {
      final size = _sizeLabel(bestAudio.bytes);
      choices.add(
        YtdlpChoice(
          format: bestAudio,
          formatId: bestAudio.id,
          label: bestAudio.abr > 0
              ? 'Audio · ${bestAudio.abr.round()} kbps'
              : 'Audio',
          detail: [
            bestAudio.ext.toUpperCase(),
            'audio only',
            if (size.isNotEmpty) size,
          ].join(' · '),
          kind: 'audio',
        ),
      );
    }

    // The order is already best first, so [choiceFor] with no format id picks
    // the highest rendition without a second "best" row that would download
    // the same file twice.
    return choices;
  }

  /// The choice matching [formatId], or the first (best) choice.
  YtdlpChoice? choiceFor(String? formatId) {
    final all = choices();
    if (all.isEmpty) return null;
    if (formatId == null || formatId.isEmpty) return all.first;
    for (final choice in all) {
      if (choice.formatId == formatId) return choice;
    }
    return all.first;
  }

  YtdlpFormat? _bestAudio() {
    final audio = formats
        .where(
          (format) => format.hasAudio && !format.hasVideo && !format.isDash,
        )
        .toList(growable: false);
    if (audio.isEmpty) return null;
    audio.sort((a, b) {
      final ext = _audioRank(b).compareTo(_audioRank(a));
      if (ext != 0) return ext;
      final rate = b.abr.compareTo(a.abr);
      if (rate != 0) return rate;
      return b.tbr.compareTo(a.tbr);
    });
    return audio.first;
  }

  /// `12 MB`-style size for the sheet; empty when yt-dlp did not report one.
  static String _sizeLabel(int bytes) {
    if (bytes <= 0) return '';
    const units = ['B', 'KB', 'MB', 'GB'];
    var value = bytes.toDouble();
    var unit = 0;
    while (value >= 1024 && unit < units.length - 1) {
      value /= 1024;
      unit++;
    }
    final digits = value >= 10 || unit == 0 ? 0 : 1;
    return '${value.toStringAsFixed(digits)} ${units[unit]}';
  }

  static int _audioRank(YtdlpFormat format) => switch (format.ext) {
    'm4a' => 3,
    'mp3' => 2,
    'webm' || 'opus' => 1,
    _ => 0,
  };

  /// Picks between two renditions of the same height: a direct file that
  /// already has audio first, then HLS, then a video-only stream. Within the
  /// same kind, a codec Android plays without re-encoding wins.
  static bool _preferVideo(YtdlpFormat candidate, YtdlpFormat current) {
    final container = _containerRank(
      candidate,
    ).compareTo(_containerRank(current));
    if (container != 0) return container > 0;
    final codec = _codecRank(candidate).compareTo(_codecRank(current));
    if (codec != 0) return codec > 0;
    if (candidate.tbr != current.tbr) return candidate.tbr > current.tbr;
    if (candidate.ext == 'mp4' && current.ext != 'mp4') return true;
    return candidate.bytes > current.bytes;
  }

  static int _containerRank(YtdlpFormat format) {
    if (!format.isHls && format.hasVideo && format.hasAudio) return 2;
    if (format.isHls) return 1;
    return 0;
  }

  /// H.264 plays everywhere; HEVC usually does; VP9 and AV1 often need a
  /// re-encode before the in-app player and gallery apps accept the file.
  static int _codecRank(YtdlpFormat format) {
    final codec = format.vcodec.toLowerCase();
    if (codec.startsWith('avc') || codec.startsWith('h264')) return 3;
    if (codec.startsWith('hev') ||
        codec.startsWith('hvc') ||
        codec.startsWith('h265')) {
      return 2;
    }
    if (codec.startsWith('vp9') || codec.startsWith('vp09')) return 1;
    return 0;
  }

  static Map<String, dynamic>? _decode(String body) {
    final trimmed = body.trim();
    if (trimmed.isEmpty) return null;
    // A probe can print warnings before the JSON object; take the last line
    // that parses as an object.
    Object? decoded;
    try {
      decoded = jsonDecode(trimmed);
    } catch (_) {
      decoded = null;
    }
    if (decoded == null) {
      for (final line in trimmed.split('\n').reversed) {
        final candidate = line.trim();
        if (!candidate.startsWith('{')) continue;
        try {
          decoded = jsonDecode(candidate);
          break;
        } catch (_) {}
      }
    }
    return decoded is Map ? _stringMap(decoded) : null;
  }

  static Map<String, dynamic>? _stringMap(Object? value) {
    if (value is! Map) return null;
    return value.map((key, item) => MapEntry(key.toString(), item));
  }

  static YtdlpFormat? _format(Object? raw, {String? fallbackId}) {
    final map = _stringMap(raw);
    if (map == null) return null;
    final url = _text(map['url']).isEmpty
        ? _text(map['manifest_url'])
        : _text(map['url']);
    final headers = <String, String>{};
    final httpHeaders = map['http_headers'];
    if (httpHeaders is Map) {
      for (final entry in httpHeaders.entries) {
        final value = entry.value;
        if (value is String && value.isNotEmpty) {
          headers[entry.key.toString()] = value;
        }
      }
    }
    final bytes = _int(map['filesize']) > 0
        ? _int(map['filesize'])
        : _int(map['filesize_approx']);
    return YtdlpFormat(
      id: _text(map['format_id']).isEmpty
          ? (fallbackId ?? '')
          : _text(map['format_id']),
      ext: _text(map['ext']).isEmpty ? 'mp4' : _text(map['ext']),
      width: _int(map['width']),
      height: _int(map['height']),
      vcodec: _text(map['vcodec']),
      acodec: _text(map['acodec']),
      protocol: _text(map['protocol']),
      url: url,
      tbr: _number(map['tbr']),
      abr: _number(map['abr']),
      bytes: bytes,
      note: _text(map['format_note']),
      headers: headers,
    );
  }

  static String _text(Object? value) {
    if (value == null) return '';
    if (value is String) return value.trim();
    return value.toString();
  }

  static int _int(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(_text(value)) ?? 0;
  }

  static double _number(Object? value) {
    if (value is num) return value.toDouble();
    return double.tryParse(_text(value)) ?? 0;
  }
}
