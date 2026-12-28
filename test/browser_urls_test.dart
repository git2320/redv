import 'package:flutter_test/flutter_test.dart';
import 'package:redv/browser/browser_urls.dart';

void main() {
  group('normalizeAddress', () {
    test('keeps full links', () {
      expect(
        normalizeAddress('https://example.com/a?b=1'),
        'https://example.com/a?b=1',
      );
      expect(normalizeAddress('http://example.com'), 'http://example.com');
    });

    test('adds https to bare domains', () {
      expect(
        normalizeAddress('reddit.com/r/videos'),
        'https://reddit.com/r/videos',
      );
      expect(normalizeAddress('  x.com  '), 'https://x.com');
    });

    test('falls back to search for words', () {
      expect(
        normalizeAddress('funny cats'),
        'https://duckduckgo.com/?q=funny+cats',
      );
    });

    test('empty input stays empty', () {
      expect(normalizeAddress('   '), '');
    });
  });

  group('direct media links', () {
    test('recognises video and audio files', () {
      expect(isDirectMediaUrl('https://cdn.example.com/a/clip.mp4'), isTrue);
      expect(
        isDirectMediaUrl('https://cdn.example.com/a/song.MP3?x=1'),
        isTrue,
      );
      expect(
        isDirectMediaUrl('https://cdn.example.com/live/index.m3u8'),
        isTrue,
      );
      expect(mediaKindOf('https://cdn.example.com/song.m4a'), 'audio');
      expect(mediaKindOf('https://cdn.example.com/clip.mp4'), 'video');
      expect(mediaKindOf('https://cdn.example.com/live/index.m3u8'), 'video');
    });

    test('leaves pages and images alone', () {
      expect(isDirectMediaUrl('https://example.com/watch?v=abc'), isFalse);
      expect(isDirectMediaUrl('https://example.com/photo.jpg'), isFalse);
      expect(isDirectMediaUrl('https://example.com/'), isFalse);
    });
  });

  group('ad hosts', () {
    test('matches ad networks and their subdomains', () {
      expect(isAdUrl('https://doubleclick.net/pixel'), isTrue);
      expect(isAdUrl('https://ad.doubleclick.net/redirect'), isTrue);
      expect(isAdUrl('https://www.googlesyndication.com/pagead'), isTrue);
    });

    test('does not match ordinary sites', () {
      expect(isAdUrl('https://www.reddit.com/'), isFalse);
      expect(isAdUrl('https://example.com/ad'), isFalse);
      expect(isAdUrl('not a url'), isFalse);
    });
  });

  test('prettyUrl trims www and root slash', () {
    expect(
      prettyUrl('https://www.reddit.com/r/videos/'),
      'reddit.com/r/videos/',
    );
    expect(prettyUrl('https://x.com/'), 'x.com');
  });
}
