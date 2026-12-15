import 'package:flutter_test/flutter_test.dart';
import 'package:redv/pinterest/hls.dart';

const _master = '''
#EXTM3U
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",NAME="English",LANGUAGE="en",DEFAULT=YES,URI="audio/en.m3u8"
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",NAME="Other",LANGUAGE="es",DEFAULT=NO,URI="audio/es.m3u8"
#EXT-X-STREAM-INF:BANDWIDTH=900000,RESOLUTION=640x360,CODECS="avc1.4d401e,mp4a.40.2",AUDIO="aud"
video/360p.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=2800000,RESOLUTION=1280x720,CODECS="avc1.4d401f,mp4a.40.2",AUDIO="aud"
https://cdn.example.test/video/720p.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080,AUDIO="aud"
video/1080p.m3u8
''';

void main() {
  group('HLS playlists', () {
    test('picks the largest variant and its default audio track', () {
      final uri = Uri.parse(
        'https://v1.pinimg.com/videos/iht/hls/aa/bb/abc.m3u8?token=1',
      );
      final master = parseHlsMaster(_master, uri);
      expect(master, isNotNull);
      expect(master!.variants, hasLength(3));
      expect(master.audioTracks, hasLength(2));

      final selection = selectHlsVariant(master, uri);
      expect(selection, isNotNull);
      expect(
        selection!.videoUrl,
        'https://v1.pinimg.com/videos/iht/hls/aa/bb/video/1080p.m3u8',
      );
      expect(
        selection.audioUrl,
        'https://v1.pinimg.com/videos/iht/hls/aa/bb/audio/en.m3u8',
      );
      expect(selection.width, 1920);
      expect(selection.height, 1080);
    });

    test('keeps an absolute variant URL unchanged', () {
      final uri = Uri.parse('https://cdn.test/master.m3u8');
      final master = parseHlsMaster(_master, uri)!;
      expect(
        master.variants.any(
          (variant) =>
              variant.url == 'https://cdn.example.test/video/720p.m3u8',
        ),
        isTrue,
      );
    });

    test('accepts a media playlist as its own stream', () {
      const media = '''
#EXTM3U
#EXT-X-VERSION:3
#EXT-X-TARGETDURATION:6
#EXTINF:5.0,
segment1.cmfv
''';
      final uri = Uri.parse('https://cdn.test/video/index.m3u8');
      final master = parseHlsMaster(media, uri);
      expect(master, isNotNull);
      expect(master!.isMediaPlaylist, isTrue);
      final selection = selectHlsVariant(master, uri);
      expect(selection!.videoUrl, uri.toString());
      expect(selection.audioUrl, isNull);
    });

    test('has no result for empty input', () {
      expect(parseHlsMaster('', Uri.parse('https://cdn.test/a.m3u8')), isNull);
    });
  });
}
