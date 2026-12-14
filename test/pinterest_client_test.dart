import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:redv/data/models.dart';
import 'package:redv/pinterest/pinterest_account.dart';
import 'package:redv/pinterest/pinterest_client.dart';
import 'package:redv/pinterest/pinterest_cookies.dart';

String _page(Map<String, Object?> snippet, {String extra = ''}) {
  return '<!DOCTYPE html><html><head>'
      '<meta content="https://i.pinimg.com/736x/bd/22/ba/bd22baf79c76b7ae.jpg" '
      'property="og:image"/>'
      '</head><body>'
      '<script id="leaf-snippet" type="application/ld+json">'
      '${jsonEncode(snippet)}'
      '</script>'
      '$extra'
      '</body></html>';
}

void main() {
  group('Pinterest links', () {
    test('extracts pin ids from the common link forms', () {
      expect(
        PinterestClient.extractPinId('https://www.pinterest.com/pin/1234567890/'),
        '1234567890',
      );
      expect(
        PinterestClient.extractPinId(
          'https://www.pinterest.com/pin/some-slug-here--987654321/',
        ),
        '987654321',
      );
      expect(
        PinterestClient.extractPinId(
          'https://www.pinterest.co.uk/pin/1234567890/?nic=1',
        ),
        '1234567890',
      );
      expect(
        PinterestClient.extractPinId(
          'https://www.pinterest.com/?pin_id=555555555',
        ),
        '555555555',
      );
      expect(
        PinterestClient.extractPinId('https://www.pinterest.com/everywheretrip/'),
        isNull,
      );
      expect(PinterestClient.extractPinId(''), isNull);
    });

    test('reads pins linked through a secret board path', () {
      expect(
        PinterestClient.extractPinId(
          'https://www.pinterest.com/someone/secret-board/123456789012345678/',
        ),
        '123456789012345678',
      );
      expect(
        PinterestClient.extractPinId(
          '/someone/secret-board/123456789012345678/',
        ),
        '123456789012345678',
      );
      expect(
        PinterestClient.extractPinId('https://www.pinterest.com/someone/12345/'),
        isNull,
      );
    });

    test('recognizes a board address for the account', () {
      expect(
        PinterestAccount.isBoardUrlFor(
          'https://www.pinterest.com/someone/secret-board/',
          'someone',
        ),
        isTrue,
      );
      expect(
        PinterestAccount.isBoardUrlFor(
          'https://www.pinterest.com/Someone/Secret-Board/ideas/',
          '@someone',
        ),
        isTrue,
      );
      expect(
        PinterestAccount.isBoardUrlFor(
          'https://www.pinterest.com/someone/_saved/',
          'someone',
        ),
        isFalse,
      );
      expect(
        PinterestAccount.isBoardUrlFor(
          'https://www.pinterest.com/pin/123456789012345678/',
          'someone',
        ),
        isFalse,
      );
      expect(
        PinterestAccount.isBoardUrlFor(
          'https://www.pinterest.com/other/secret-board/',
          'someone',
        ),
        isFalse,
      );
      expect(
        PinterestAccount.isBoardUrlFor(
          'https://www.pinterest.com/someone/',
          'someone',
        ),
        isFalse,
      );
      expect(
        PinterestAccount.isBoardUrlFor('/someone/secret-board/', 'someone'),
        isFalse,
      );
    });

    test('treats different link forms of one pin as the same', () {
      const a = 'https://www.pinterest.com/pin/1234567890/';
      const b = 'https://uk.pinterest.com/pin/a-slug--1234567890/?nic=1';
      expect(PinterestClient.pinKey(a), 'pin:1234567890');
      expect(PinterestClient.isSamePin(a, b), isTrue);
      expect(
        PinterestClient.isSamePin(a, 'https://www.pinterest.com/pin/999999999/'),
        isFalse,
      );
    });

    test('recognises Pinterest and pinimg hosts', () {
      expect(
        PinterestClient.isPinterestHost('https://www.pinterest.com/pin/1/'),
        isTrue,
      );
      expect(PinterestClient.isPinterestHost('pin.it/abc'), isTrue);
      expect(PinterestClient.isPinterestHost('https://example.com/pinterest.com'),
          isFalse);
      expect(
        PinterestClient.isPinimgHost('https://i.pinimg.com/originals/a/b/c.jpg'),
        isTrue,
      );
      expect(
        PinterestClient.isPinimgHost('https://v1.pinimg.com/videos/a.mp4'),
        isTrue,
      );
      expect(PinterestClient.isPinimgHost('https://pinterest.com'), isFalse);
    });

    test('normalizes every image size to one media key', () {
      const original =
          'https://i.pinimg.com/originals/bd/22/ba/bd22baf79c76b7ae.jpg';
      expect(
        PinterestClient.mediaKey(
          'https://i.pinimg.com/236x/bd/22/ba/bd22baf79c76b7ae.jpg',
        ),
        original,
      );
      expect(
        PinterestClient.mediaKey(
          'https://i.pinimg.com/736x/bd/22/ba/bd22baf79c76b7ae.jpg#frag',
        ),
        original,
      );
      expect(
        PinterestClient.mediaKey(
          'https://i.pinimg.com/75x75_RS/bd/22/ba/bd22baf79c76b7ae.jpg',
        ),
        original,
      );
      expect(
        PinterestClient.mediaKey(
          'https://v1.pinimg.com/videos/iht/720p/54/3a/2d/abc.mp4',
        ),
        'https://v1.pinimg.com/videos/iht/720p/54/3a/2d/abc.mp4',
      );
      expect(PinterestClient.mediaKey(''), isEmpty);
    });

    test('builds the saved-pins page for a username', () {
      expect(
        PinterestClient.savedUrlFor('@someone'),
        'https://www.pinterest.com/someone/_saved/',
      );
      expect(PinterestClient.savedUrlFor(''), isNull);
    });

    test('normalizes usernames', () {
      expect(PinterestAccount.normalizeUsername('@someone'), 'someone');
      expect(
        PinterestAccount.normalizeUsername(
          'https://www.pinterest.com/someone/_saved/',
        ),
        'someone',
      );
      expect(
        PinterestAccount.normalizeUsername('pinterest.com/someone'),
        'someone',
      );
      expect(PinterestAccount.normalizeUsername(''), isEmpty);
    });
  });

  group('Pinterest page fetching', () {
    String page() => _page({
          'author': {'alternateName': 'someone'},
          'headline': 'A private pin',
          'image': 'https://i.pinimg.com/736x/bd/22/ba/bd22baf79c76b7ae.jpg',
        });

    test('fetches a pin once and reuses it from the session cache', () async {
      var calls = 0;
      final client = PinterestClient(
        pageLoader: (id, cookie) async {
          calls++;
          return page();
        },
      );
      final first = await client.fetchPin('1234567890');
      final second = await client.fetchPin('1234567890');
      expect(calls, 1);
      expect(second.title, first.title);
      await client.fetchPin('1234567890', refresh: true);
      expect(calls, 2);
    });

    test('sends the saved session with every pin fetch', () async {
      String? seen;
      final client = PinterestClient(
        cookie: () => 'auth=1; _auth=1',
        pageLoader: (id, cookie) async {
          seen = cookie;
          return page();
        },
      );
      await client.fetchPin('1234567890');
      expect(seen, contains('_auth=1'));
    });

    test('fetches the exact board link a private pin was saved under', () async {
      final seen = <String>[];
      final client = PinterestClient(
        pageLoader: (url, cookie) async {
          seen.add(url);
          return page();
        },
      );
      await client.fetchPin(
        '123456789012345678',
        pageUrl:
            'https://www.pinterest.com/someone/private-board/123456789012345678/',
      );
      expect(
        seen.single,
        'https://www.pinterest.com/someone/private-board/123456789012345678/',
      );
    });

    test('falls back to the canonical page when the board link is missing',
        () async {
      final seen = <String>[];
      final client = PinterestClient(
        pageLoader: (url, cookie) async {
          seen.add(url);
          if (seen.length == 1) {
            throw PinterestException('missing', code: 404);
          }
          return page();
        },
      );
      await client.fetchPin(
        '123456789012345678',
        pageUrl:
            'https://www.pinterest.com/someone/private-board/123456789012345678/',
      );
      expect(seen, hasLength(2));
      expect(
        seen.last,
        'https://www.pinterest.com/pin/123456789012345678/',
      );
    });

    test('offers smaller CDN sizes for a missing original', () {
      final fallbacks = PinterestClient.sizedFallbacks(
        'https://i.pinimg.com/originals/bd/22/ba/bd22baf79c76b7ae.jpg',
      );
      expect(fallbacks, hasLength(3));
      expect(
        fallbacks.first,
        'https://i.pinimg.com/736x/bd/22/ba/bd22baf79c76b7ae.jpg',
      );
      expect(
        PinterestClient.sizedFallbacks(
          'https://i.pinimg.com/736x/bd/22/ba/bd22baf79c76b7ae.jpg',
        ),
        isEmpty,
      );
    });

    test('asks the user to reconnect when Pinterest requires a login', () async {
      final client = PinterestClient(
        pageLoader: (id, cookie) async {
          throw PinterestException('login required', code: 401);
        },
      );
      await expectLater(
        client.fetchPin('1234567890'),
        throwsA(
          isA<PinterestException>()
              .having((e) => e.code, 'code', 401)
              .having((e) => e.message, 'message', contains('Reconnect')),
        ),
      );
    });
  });

  group('Pinterest session cookies', () {
    test('round-trips a jar and finds the auth marker', () {
      final jar = PinterestCookies.parse('auth=1; _auth=1; csrftoken=abc');
      expect(PinterestCookies.hasAuthCookie(jar), isTrue);
      expect(PinterestCookies.encode(jar), contains('_auth=1'));
      expect(
        PinterestCookies.hasAuthCookie(PinterestCookies.parse('auth=1')),
        isTrue,
      );
      expect(
        PinterestCookies.hasAuthCookie(PinterestCookies.parse('csrftoken=abc')),
        isFalse,
      );
    });
  });

  group('Pinterest page parsing', () {
    test('parses the JSON-LD image, title and author', () {
      final pin = PinterestClient.parsePinPage(
        _page({
          '@type': 'SocialMediaPosting',
          'author': {
            '@type': 'Person',
            'name': 'Gary Arndt',
            'alternateName': 'everywheretrip',
          },
          'headline': 'The History of Photography',
          'image':
              'https://i.pinimg.com/736x/bd/22/ba/bd22baf79c76b7ae.jpg',
          'datePublished': '2022-04-22T20:24:57.000Z',
          'mainEntityOfPage': {
            '@type': 'WebPage',
            '@id':
                'https://www.pinterest.com/pin/the-history--133982157656627758/',
          },
        }),
        '133982157656627758',
      );

      expect(pin, isNotNull);
      final result = pin!;
      expect(result.id, '133982157656627758');
      expect(result.author, 'everywheretrip');
      expect(result.title, 'The History of Photography');
      expect(result.url, 'https://www.pinterest.com/pin/133982157656627758/');
      expect(result.media, hasLength(1));
      expect(result.media.single.kind, MediaKind.image);
      expect(
        result.media.single.url,
        'https://i.pinimg.com/originals/bd/22/ba/bd22baf79c76b7ae.jpg',
      );
      expect(result.createdAt, isNotNull);
    });

    test('prefers the MP4 for a video pin and keeps the poster', () {
      final pin = PinterestClient.parsePinPage(
        _page(
          {
            '@type': 'SocialMediaPosting',
            'author': {'alternateName': 'foodnetwork'},
            'headline': 'Skillet Chicken and Ravioli',
            'image': 'https://i.pinimg.com/originals/79/a1/59/79a159.jpg',
          },
          extra: '"video_list":{}'
              'https://v1.pinimg.com/videos/iht/hls/54/3a/2d/abc.m3u8'
              'https://v1.pinimg.com/videos/iht/480p/54/3a/2d/abc.mp4'
              'https://v1.pinimg.com/videos/iht/720p/54/3a/2d/abc.mp4',
        ),
        '255016397643256616',
      );

      expect(pin, isNotNull);
      final result = pin!;
      expect(result.media, hasLength(1));
      expect(result.media.single.kind, MediaKind.video);
      expect(
        result.media.single.url,
        'https://v1.pinimg.com/videos/iht/720p/54/3a/2d/abc.mp4',
      );
      expect(
        result.media.single.thumbUrl,
        'https://i.pinimg.com/originals/79/a1/59/79a159.jpg',
      );
    });

    test('treats an image pin without video_list as an image', () {
      final pin = PinterestClient.parsePinPage(
        _page({
          'author': {'alternateName': 'someone'},
          'headline': 'A photo',
          'image': 'https://i.pinimg.com/originals/bd/22/ba/bd22baf79c76b7ae.jpg',
        }, extra: 'https://v1.pinimg.com/videos/iht/720p/11/22/33/no.mp4'),
        '1234567890',
      );

      expect(pin, isNotNull);
      expect(pin!.media.single.kind, MediaKind.image);
    });

    test('returns null when the page has no media', () {
      expect(
        PinterestClient.parsePinPage('<html><body>Not found</body></html>', '1'),
        isNull,
      );
    });
  });
}
