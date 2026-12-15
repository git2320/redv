import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:redv/browser/ytdlp_info.dart';

void main() {
  group('YtdlpInfo.fromJson', () {
    test('reads formats, title and duration', () {
      final info = YtdlpInfo.fromJson(jsonEncode(_youtubeDump));
      expect(info, isNotNull);
      expect(info!.title, 'A clip');
      expect(info.pageUrl, 'https://www.youtube.com/watch?v=abc');
      expect(info.durationMs, 12500);
      expect(info.formats.length, 3);
    });

    test('ignores warnings printed before the JSON object', () {
      final body = 'WARNING: falling back\n[debug] something\n'
          '${jsonEncode(_youtubeDump)}';
      final info = YtdlpInfo.fromJson(body);
      expect(info, isNotNull);
      expect(info!.formats, isNotEmpty);
    });

    test('uses the first playlist entry', () {
      final body = jsonEncode({
        '_type': 'playlist',
        'title': 'Playlist',
        'entries': [
          _youtubeDump,
          {'title': 'Second'},
        ],
      });
      final info = YtdlpInfo.fromJson(body);
      expect(info, isNotNull);
      expect(info!.title, 'A clip');
    });

    test('returns null when nothing can be downloaded', () {
      expect(YtdlpInfo.fromJson('ERROR: nope'), isNull);
      expect(
        YtdlpInfo.fromJson(
          jsonEncode({
            'title': 'storyboard only',
            'formats': [
              {'format_id': 'sb', 'ext': 'mhtml', 'url': 'https://x/y'},
            ],
          }),
        ),
        isNull,
      );
    });
  });

  group('YtdlpInfo.choices', () {
    final info = YtdlpInfo.fromJson(jsonEncode(_youtubeDump))!;

    test('orders renditions best first', () {
      final choices = info.choices();
      final videos = choices.where((c) => c.kind == 'video').toList();
      expect(videos.first.label, '1080p');
      expect(videos.last.label, '720p');
    });

    test('merges the best audio into a video-only stream', () {
      final best = info.choices().first;
      expect(best.format.id, '137');
      expect(best.needsMerge, isTrue);
      expect(best.audio?.id, '140');
    });

    test('keeps a muxed stream without an extra audio file', () {
      final muxed = info
          .choices()
          .firstWhere((choice) => choice.format.id == '22');
      expect(muxed.needsMerge, isFalse);
    });

    test('offers an audio-only rendition', () {
      final audio = info
          .choices()
          .firstWhere((choice) => choice.kind == 'audio');
      expect(audio.format.id, '140');
      expect(audio.detail, contains('audio only'));
    });

    test('choiceFor finds a format id and falls back to best', () {
      expect(info.choiceFor('22')?.format.id, '22');
      expect(info.choiceFor(null)?.format.id, '137');
      expect(info.choiceFor('missing')?.format.id, '137');
    });

    test('HLS formats are muxed and need conversion', () {
      final hls = YtdlpInfo.fromJson(
        jsonEncode({
          'title': 'Live',
          'webpage_url': 'https://example.com/live',
          'formats': [
            {
              'format_id': 'hls-720',
              'ext': 'mp4',
              'height': 720,
              'vcodec': 'avc1',
              'acodec': 'mp4a',
              'protocol': 'm3u8_native',
              'url': 'https://cdn.example.com/live/index.m3u8',
            },
          ],
        }),
      )!;
      final choice = hls.choices().first;
      expect(choice.format.isHls, isTrue);
      expect(choice.needsMerge, isFalse);
      expect(choice.detail, contains('HLS'));
    });
  });
}

const _youtubeDump = {
  'title': 'A clip',
  'webpage_url': 'https://www.youtube.com/watch?v=abc',
  'duration': 12.5,
  'formats': [
    {
      'format_id': '137',
      'ext': 'mp4',
      'width': 1920,
      'height': 1080,
      'vcodec': 'avc1.640028',
      'acodec': 'none',
      'protocol': 'https',
      'url': 'https://cdn.example.com/v137.mp4',
      'tbr': 4000.0,
      'filesize': 10 * 1024 * 1024,
    },
    {
      'format_id': '22',
      'ext': 'mp4',
      'width': 1280,
      'height': 720,
      'vcodec': 'avc1.64001F',
      'acodec': 'mp4a.40.2',
      'protocol': 'https',
      'url': 'https://cdn.example.com/v22.mp4',
      'tbr': 2000.0,
      'filesize': 5 * 1024 * 1024,
    },
    {
      'format_id': '140',
      'ext': 'm4a',
      'vcodec': 'none',
      'acodec': 'mp4a.40.2',
      'protocol': 'https',
      'url': 'https://cdn.example.com/a140.m4a',
      'abr': 128.0,
      'filesize': 300 * 1024,
    },
    {
      'format_id': 'sb0',
      'ext': 'mhtml',
      'vcodec': 'none',
      'acodec': 'none',
      'url': 'https://cdn.example.com/storyboard',
    },
  ],
};
