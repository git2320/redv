import 'package:flutter_test/flutter_test.dart';
import 'package:redv/reddit/saved_posts.dart';

void main() {
  group('savedMediaUrls', () {
    test('finds a Reddit video fallback', () {
      final urls = savedMediaUrls({
        'secure_media': {
          'reddit_video': {
            'fallback_url': 'https://v.redd.it/abc/DASH_720.mp4?source=fallback',
            'hls_url': 'https://v.redd.it/abc/HLSPlaylist.m3u8',
          },
        },
      });
      expect(urls, ['https://v.redd.it/abc/DASH_720.mp4?source=fallback']);
    });

    test('expands galleries and skips failed entries', () {
      final urls = savedMediaUrls({
        'is_gallery': true,
        'media_metadata': {
          'one': {
            'status': 'valid',
            's': {'u': 'https://i.redd.it/one.jpg?width=1080&amp;format=pjpg'},
          },
          'two': {
            'status': 'failed',
            's': {'u': 'https://i.redd.it/two.jpg'},
          },
          'three': {
            'status': 'valid',
            's': {'gif': 'https://i.redd.it/three.gif', 'u': 'https://i.redd.it/three.jpg'},
          },
        },
      });
      expect(urls, [
        'https://i.redd.it/one.jpg?width=1080&format=pjpg',
        'https://i.redd.it/three.gif',
      ]);
    });

    test('uses a direct image link', () {
      final urls = savedMediaUrls({
        'url_overridden_by_dest': 'https://i.redd.it/picture.png',
        'url': 'https://www.reddit.com/gallery/abc',
      });
      expect(urls, ['https://i.redd.it/picture.png']);
    });

    test('falls back to a preview image', () {
      final urls = savedMediaUrls({
        'preview': {
          'images': [
            {
              'source': {'url': 'https://preview.redd.it/x.jpg?width=640&amp;s=abc'},
            },
          ],
        },
      });
      expect(urls, ['https://preview.redd.it/x.jpg?width=640&s=abc']);
    });

    test('follows a crosspost parent', () {
      final urls = savedMediaUrls({
        'crosspost_parent_list': [
          {
            'secure_media': {
              'reddit_video': {'fallback_url': 'https://v.redd.it/xyz/DASH_480.mp4'},
            },
          },
        ],
      });
      expect(urls, ['https://v.redd.it/xyz/DASH_480.mp4']);
    });

    test('ignores text posts and duplicates', () {
      expect(
        savedMediaUrls({
          'title': 'a discussion',
          'url': 'https://example.com/an-article',
          'selftext': 'hello',
        }),
        isEmpty,
      );
      final urls = savedMediaUrls({
        'url_overridden_by_dest': 'https://i.redd.it/same.jpg',
        'url': 'https://i.redd.it/same.jpg',
      });
      expect(urls, ['https://i.redd.it/same.jpg']);
    });
  });
}
