/// HLS master playlist parsing and rendition selection.
///
/// Pinterest exposes many video pins as HLS playlists (`.m3u8`) instead of a
/// direct MP4. The playlist itself is small text, so it is fetched first; the
/// best video variant and its optional audio track are then remuxed into one
/// MP4 by FFmpeg. This mirrors the behaviour of PinDL's HLS pipeline.
library;

class HlsVariant {
  const HlsVariant({
    required this.url,
    this.width = 0,
    this.height = 0,
    this.bandwidth = 0,
    this.audioGroup,
  });

  final String url;
  final int width;
  final int height;
  final int bandwidth;
  final String? audioGroup;
}

class HlsAudioTrack {
  const HlsAudioTrack({
    required this.url,
    this.groupId,
    this.name,
    this.language,
    this.isDefault = false,
  });

  final String url;
  final String? groupId;
  final String? name;
  final String? language;
  final bool isDefault;
}

class HlsMaster {
  const HlsMaster({
    required this.variants,
    required this.audioTracks,
    required this.isMediaPlaylist,
  });

  final List<HlsVariant> variants;
  final List<HlsAudioTrack> audioTracks;

  /// True when the fetched playlist is already a media playlist (no variants).
  final bool isMediaPlaylist;
}

class HlsSelection {
  const HlsSelection({
    required this.videoUrl,
    this.audioUrl,
    this.width = 0,
    this.height = 0,
  });

  final String videoUrl;
  final String? audioUrl;
  final int width;
  final int height;
}

/// Parses a master playlist. [baseUri] is the playlist's own address, used to
/// resolve relative segment/rendition paths. Returns null for empty input.
HlsMaster? parseHlsMaster(String content, Uri baseUri) {
  if (content.trim().isEmpty) return null;
  final lines = content
      .split('\n')
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty)
      .toList(growable: false);
  final variants = <HlsVariant>[];
  final audio = <HlsAudioTrack>[];
  var mediaPlaylist = false;

  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (line.startsWith('#EXT-X-STREAM-INF:')) {
      final attributes = _attributes(
        line.substring('#EXT-X-STREAM-INF:'.length),
      );
      String? uri;
      for (var j = i + 1; j < lines.length; j++) {
        if (!lines[j].startsWith('#')) {
          uri = lines[j];
          break;
        }
      }
      if (uri == null) continue;
      var width = 0;
      var height = 0;
      final resolution = attributes['RESOLUTION'] ?? '';
      final size = RegExp(r'^(\d+)x(\d+)$').firstMatch(resolution);
      if (size != null) {
        width = int.tryParse(size.group(1)!) ?? 0;
        height = int.tryParse(size.group(2)!) ?? 0;
      }
      variants.add(
        HlsVariant(
          url: baseUri.resolve(uri).toString(),
          width: width,
          height: height,
          bandwidth: int.tryParse(attributes['BANDWIDTH'] ?? '') ?? 0,
          audioGroup: attributes['AUDIO'],
        ),
      );
    } else if (line.startsWith('#EXT-X-MEDIA:')) {
      final attributes = _attributes(
        line.substring('#EXT-X-MEDIA:'.length),
      );
      if ((attributes['TYPE'] ?? '').toUpperCase() != 'AUDIO') continue;
      final uri = attributes['URI'];
      if (uri == null || uri.isEmpty) continue;
      audio.add(
        HlsAudioTrack(
          url: baseUri.resolve(uri).toString(),
          groupId: attributes['GROUP-ID'],
          name: attributes['NAME'],
          language: attributes['LANGUAGE'],
          isDefault: (attributes['DEFAULT'] ?? '').toUpperCase() == 'YES',
        ),
      );
    } else if (line.startsWith('#EXT-X-TARGETDURATION') ||
        line.startsWith('#EXTINF')) {
      mediaPlaylist = true;
    }
  }

  return HlsMaster(
    variants: variants,
    audioTracks: audio,
    isMediaPlaylist: mediaPlaylist && variants.isEmpty,
  );
}

/// Picks the highest-resolution variant (then highest bandwidth) and the audio
/// track belonging to it. When [master] is already a media playlist, its URL is
/// returned unchanged.
HlsSelection? selectHlsVariant(HlsMaster master, Uri playlistUri) {
  if (master.variants.isEmpty) {
    if (master.isMediaPlaylist) {
      return HlsSelection(videoUrl: playlistUri.toString());
    }
    return null;
  }
  final variants = [...master.variants]
    ..sort((a, b) {
      final pixels = (b.width * b.height).compareTo(a.width * a.height);
      if (pixels != 0) return pixels;
      return b.bandwidth.compareTo(a.bandwidth);
    });
  final best = variants.first;
  HlsAudioTrack? bestAudio;
  final group = best.audioGroup;
  if (group != null && group.isNotEmpty) {
    final matching =
        master.audioTracks.where((track) => track.groupId == group).toList();
    if (matching.isNotEmpty) {
      bestAudio = matching.firstWhere(
        (track) => track.isDefault,
        orElse: () => matching.first,
      );
    }
  }
  bestAudio ??= master.audioTracks.isEmpty ? null : master.audioTracks.first;
  return HlsSelection(
    videoUrl: best.url,
    audioUrl: bestAudio?.url,
    width: best.width,
    height: best.height,
  );
}

Map<String, String> _attributes(String value) {
  final out = <String, String>{};
  final pattern = RegExp(r'([A-Z0-9-]+)=("[^"]*"|[^,]*)');
  for (final match in pattern.allMatches(value)) {
    var attribute = match.group(2) ?? '';
    if (attribute.length >= 2 &&
        attribute.startsWith('"') &&
        attribute.endsWith('"')) {
      attribute = attribute.substring(1, attribute.length - 1);
    }
    out[match.group(1)!] = attribute;
  }
  return out;
}
