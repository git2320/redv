import 'package:flutter_test/flutter_test.dart';
import 'package:redv/data/models.dart';
import 'package:redv/x/x_account.dart';
import 'package:redv/x/x_client.dart';

void main() {
  group('X links', () {
    test('extracts post ids from X and Twitter links', () {
      expect(
        XClient.extractTweetId(
          'https://x.com/NASA/status/2130037478379663637?s=20',
        ),
        '2130037478379663637',
      );
      expect(
        XClient.extractTweetId(
          'https://twitter.com/i/web/status/1234567890123456789',
        ),
        '1234567890123456789',
      );
      expect(XClient.extractTweetId('https://x.com/NASA'), isNull);
    });

    test('normalizes usernames', () {
      expect(XAccount.normalizeUsername('@NASA'), 'NASA');
      expect(XAccount.normalizeUsername('  @some_user  '), 'some_user');
      expect(XAccount.normalizeUsername('https://x.com/NASA/media'), 'NASA');
      expect(XAccount.normalizeUsername('x.com/NASA'), 'NASA');
      expect(XAccount.normalizeUsername('x.com/'), isEmpty);
      expect(XAccount.normalizeUsername('not a username!'), 'notausername');
      expect(
        XAccount.normalizeUsername('a_very_long_username_here'),
        'a_very_long_use',
      );
    });

    test('recognises X and twimg hosts', () {
      expect(XClient.isXHost('https://x.com/NASA/status/1'), isTrue);
      expect(XClient.isXHost('x.com/NASA'), isTrue);
      expect(XClient.isXHost('mobile.twitter.com/NASA'), isTrue);
      expect(XClient.isXHost('https://example.com/x.com'), isFalse);
      expect(XClient.isTwimgHost('https://video.twimg.com/a.mp4'), isTrue);
      expect(XClient.isTwimgHost('https://pbs.twimg.com/media/a.jpg'), isTrue);
      expect(XClient.isTwimgHost('https://x.com/NASA'), isFalse);
    });

    test('treats different link forms of one post as the same', () {
      const x = 'https://x.com/NASA/status/2130037478379663637?s=20';
      const twitter =
          'https://twitter.com/i/web/status/2130037478379663637';
      const app = 'https://x.com/i/status/2130037478379663637';
      expect(XClient.postKey(x), 'x:2130037478379663637');
      expect(XClient.isSamePost(x, twitter), isTrue);
      expect(XClient.isSamePost(x, app), isTrue);
      expect(
        XClient.isSamePost(
          x,
          'https://x.com/NASA/status/9999999999999999999',
        ),
        isFalse,
      );
    });

    test('normalizes photo sizes to one media key', () {
      expect(
        XClient.mediaKey(
          'https://pbs.twimg.com/media/HY9oPZjW8AA6ZJJ?format=jpg&name=small',
        ),
        'https://pbs.twimg.com/media/HY9oPZjW8AA6ZJJ?format=jpg&name=orig',
      );
      expect(
        XClient.mediaKey('https://pbs.twimg.com/media/abc.jpg'),
        'https://pbs.twimg.com/media/abc.jpg?name=orig',
      );
      expect(
        XClient.mediaKey('https://pbs.twimg.com/media/abc.jpg#frag'),
        'https://pbs.twimg.com/media/abc.jpg?name=orig',
      );
      expect(
        XClient.mediaKey('https://pbs.twimg.com/media/one.png?name=orig'),
        'https://pbs.twimg.com/media/one.png?name=orig',
      );
      expect(
        XClient.mediaKey('https://video.twimg.com/tweet_video/abc.mp4'),
        'https://video.twimg.com/tweet_video/abc.mp4',
      );
      expect(XClient.mediaKey(''), isEmpty);
    });
  });

  group('X syndication', () {
    test('parses original photo URLs and cleans the title', () {
      final post = XClient.parseSyndication({
        'id_str': '2130037478379663637',
        'created_at': '2026-12-07T20:31:23.000Z',
        'text': 'Seven images. Take it all in. https://t.co/i3R23NIXEv',
        'user': {'screen_name': 'NASA'},
        'mediaDetails': [
          {
            'type': 'photo',
            'media_url_https':
                'https://pbs.twimg.com/media/HY9oPZjW8AA6ZJJ.jpg',
            'original_info': {'width': 4096, 'height': 2731},
            'video_info': null,
          },
        ],
      });

      expect(post, isNotNull);
      final tweet = post!;
      expect(tweet.author, 'NASA');
      expect(tweet.title, 'Seven images. Take it all in.');
      expect(tweet.url, 'https://x.com/NASA/status/2130037478379663637');
      expect(tweet.media, hasLength(1));
      expect(tweet.media.first.kind, MediaKind.image);
      expect(
        tweet.media.first.url,
        'https://pbs.twimg.com/media/HY9oPZjW8AA6ZJJ.jpg?name=orig',
      );
      expect(tweet.media.first.width, 4096);
    });

    test('chooses the highest bitrate MP4 for a video', () {
      final post = XClient.parseSyndication({
        'id_str': '2116541638860526072',
        'text': 'A video',
        'user': {'screen_name': 'NASA'},
        'mediaDetails': [
          {
            'type': 'video',
            'media_url_https': 'https://pbs.twimg.com/thumb.jpg',
            'original_info': {'width': 1920, 'height': 1080},
            'video_info': {
              'duration_millis': 47828,
              'variants': [
                {
                  'content_type': 'application/x-mpegURL',
                  'url': 'https://video.twimg.com/playlist.m3u8',
                },
                {
                  'bitrate': 256000,
                  'content_type': 'video/mp4',
                  'url': 'https://video.twimg.com/low.mp4',
                },
                {
                  'bitrate': 2176000,
                  'content_type': 'video/mp4',
                  'url': 'https://video.twimg.com/high.mp4',
                },
              ],
            },
          },
        ],
      });

      expect(post, isNotNull);
      final tweet = post!;
      expect(tweet.media, hasLength(1));
      expect(tweet.media.first.kind, MediaKind.video);
      expect(tweet.media.first.url, 'https://video.twimg.com/high.mp4');
      expect(tweet.media.first.durationMs, 47828);
    });

    test('marks animated GIFs as GIF media', () {
      final post = XClient.parseSyndication({
        'id_str': '1',
        'text': 'A GIF',
        'user': {'screen_name': 'someone'},
        'mediaDetails': [
          {
            'type': 'animated_gif',
            'media_url_https':
                'https://pbs.twimg.com/tweet_video_thumb/abc.jpg',
            'original_info': {'width': 480, 'height': 270},
            'video_info': {
              'variants': [
                {
                  'bitrate': 0,
                  'content_type': 'video/mp4',
                  'url': 'https://video.twimg.com/tweet_video/abc.mp4',
                },
              ],
            },
          },
        ],
      });

      expect(post, isNotNull);
      final tweet = post!;
      expect(tweet.media.first.kind, MediaKind.gif);
      expect(
        tweet.media.first.url,
        'https://video.twimg.com/tweet_video/abc.mp4',
      );
    });

    test('does not pretend a tombstone post has media', () {
      final post = XClient.parseSyndication({
        '__typename': 'TweetTombstone',
        'tombstone': {'text': 'Age-restricted content'},
      });
      expect(post, isNull);
    });

    test('falls back to the photos list and tolerates text posts', () {
      final photos = XClient.parseSyndication({
        'id_str': '2',
        'text': 'photos',
        'user': {'screen_name': 'someone'},
        'photos': [
          {'url': 'https://pbs.twimg.com/media/one.png'},
        ],
      });
      expect(photos, isNotNull);
      expect(
        photos!.media.single.url,
        'https://pbs.twimg.com/media/one.png?name=orig',
      );

      final text = XClient.parseSyndication({
        'id_str': '3',
        'text': 'just a post',
        'user': {'screen_name': 'someone'},
      });
      expect(text, isNotNull);
      expect(text!.media, isEmpty);
    });
  });
}
