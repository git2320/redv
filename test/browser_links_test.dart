import 'package:flutter_test/flutter_test.dart';
import 'package:redv/browser/media_link.dart';
import 'package:redv/browser/ytdlp_link.dart';

void main() {
  group('MediaLink', () {
    test('round-trips url, kind and referer', () {
      const link = MediaLink(
        url: 'https://cdn.example.com/a.mp4?x=1',
        kind: 'video',
        referer: 'https://example.com/watch',
        title: 'Example',
      );
      final parsed = MediaLink.tryParse(link.encode());
      expect(parsed, isNotNull);
      expect(parsed!.url, link.url);
      expect(parsed.kind, 'video');
      expect(parsed.referer, link.referer);
      expect(parsed.title, link.title);
    });

    test('is not confused with a normal link', () {
      expect(MediaLink.isLink('https://example.com/a.mp4'), isFalse);
      expect(MediaLink.tryParse('https://example.com/a.mp4'), isNull);
      expect(MediaLink.tryParse('media:'), isNull);
    });
  });

  group('YtdlpLink', () {
    test('round-trips page and format', () {
      const link = YtdlpLink(
        pageUrl: 'https://www.youtube.com/watch?v=abc',
        formatId: '137',
        title: 'A clip',
      );
      final parsed = YtdlpLink.tryParse(link.encode());
      expect(parsed, isNotNull);
      expect(parsed!.pageUrl, link.pageUrl);
      expect(parsed.formatId, '137');
      expect(parsed.title, link.title);
    });

    test('keeps a null format as best', () {
      const link = YtdlpLink(pageUrl: 'https://example.com/video');
      final parsed = YtdlpLink.tryParse(link.encode());
      expect(parsed, isNotNull);
      expect(parsed!.formatId, isNull);
      expect(parsed.title, isNull);
    });

    test('rejects damaged payloads', () {
      expect(YtdlpLink.tryParse('ytdlp:'), isNull);
      expect(YtdlpLink.tryParse('ytdlp:!!!'), isNull);
      expect(YtdlpLink.isLink('https://example.com'), isFalse);
    });
  });
}
