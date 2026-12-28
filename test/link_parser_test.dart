import 'package:flutter_test/flutter_test.dart';
import 'package:redv/reddit/link_parser.dart';

void main() {
  group('LinkParser.extractUrl', () {
    test('finds a link inside shared text', () {
      expect(
        LinkParser.extractUrl('look at this https://v.redd.it/abc123 cool'),
        'https://v.redd.it/abc123',
      );
    });

    test('strips trailing punctuation', () {
      expect(
        LinkParser.extractUrl('(https://i.redd.it/x.jpg).'),
        'https://i.redd.it/x.jpg',
      );
    });

    test('returns null when there is no link', () {
      expect(LinkParser.extractUrl('just words'), isNull);
    });
  });

  group('LinkParser classification', () {
    test('recognises post URLs', () {
      expect(
        LinkParser.isRedditPost(
          'https://www.reddit.com/r/aww/comments/abc123/title/',
        ),
        isTrue,
      );
      expect(LinkParser.isRedditPost('https://redd.it/abc123'), isTrue);
      expect(LinkParser.isRedditPost('https://example.com/video.mp4'), isFalse);
      expect(
        LinkParser.isRedditPost('https://www.reddit.com/gallery/abc123'),
        isTrue,
      );
    });

    test('does not treat media CDNs as posts', () {
      expect(LinkParser.isRedditPost('https://i.redd.it/x.jpg'), isFalse);
      expect(LinkParser.isRedditPost('https://preview.redd.it/x.jpg'), isFalse);
      expect(LinkParser.isRedditPost('https://v.redd.it/abc123'), isFalse);
      expect(
        LinkParser.isRedditPost('https://external-preview.redd.it/x.jpg'),
        isFalse,
      );
    });

    test('recognises v.redd.it', () {
      expect(LinkParser.isVreddit('https://v.redd.it/abc123'), isTrue);
      expect(LinkParser.isVreddit('https://www.reddit.com/r/x'), isFalse);
    });

    test('detects media extensions case-insensitively', () {
      expect(LinkParser.isMediaFile('https://x.test/a.MP4'), isTrue);
      expect(LinkParser.isMediaFile('https://x.test/a.gifv'), isTrue);
      expect(LinkParser.isMediaFile('https://x.test/page'), isFalse);
      expect(LinkParser.isImageFile('https://x.test/a.webp'), isTrue);
      expect(LinkParser.isGifFile('https://x.test/a.gif'), isTrue);
    });

    test('cleans post URLs', () {
      expect(
        LinkParser.cleanPostUrl(
          'https://www.reddit.com/r/x/comments/abc/?utm=1#top',
        ),
        'https://www.reddit.com/r/x/comments/abc',
      );
    });
  });
}
