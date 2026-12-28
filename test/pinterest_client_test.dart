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
        PinterestClient.extractPinId(
          'https://www.pinterest.com/pin/1234567890/',
        ),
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
        PinterestClient.extractPinId(
          'https://www.pinterest.com/everywheretrip/',
        ),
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
        PinterestClient.extractPinId(
          'https://www.pinterest.com/someone/12345/',
        ),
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
        PinterestClient.isSamePin(
          a,
          'https://www.pinterest.com/pin/999999999/',
        ),
        isFalse,
      );
    });

    test('turns a bare pin id into a canonical pin URL', () {
      expect(
        PinterestClient.pinUrlFromId('123456789012345678'),
        'https://www.pinterest.com/pin/123456789012345678/',
      );
      expect(PinterestClient.pinUrlFromId('12345'), isNull);
      expect(
        PinterestClient.pinUrlFromId('https://www.pinterest.com/pin/1/'),
        isNull,
      );
    });

    test('recognises Pinterest and pinimg hosts', () {
      expect(
        PinterestClient.isPinterestHost('https://www.pinterest.com/pin/1/'),
        isTrue,
      );
      expect(PinterestClient.isPinterestHost('pin.it/abc'), isTrue);
      expect(
        PinterestClient.isPinterestHost('https://example.com/pinterest.com'),
        isFalse,
      );
      expect(
        PinterestClient.isPinimgHost(
          'https://i.pinimg.com/originals/a/b/c.jpg',
        ),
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

    test(
      'falls back to the canonical page when the board link is missing',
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
        expect(seen.last, 'https://www.pinterest.com/pin/123456789012345678/');
      },
    );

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
      var calls = 0;
      final client = PinterestClient(
        pageLoader: (id, cookie) async {
          calls++;
          throw PinterestException('login required', code: 401);
        },
      );
      await expectLater(
        client.fetchPin(
          '123456789012345678',
          pageUrl:
              'https://www.pinterest.com/someone/private-board/123456789012345678/',
        ),
        throwsA(
          isA<PinterestException>()
              .having((e) => e.code, 'code', 401)
              .having((e) => e.message, 'message', contains('Reconnect')),
        ),
      );
      // An expired session applies everywhere, so the canonical address is
      // not fetched after the first login redirect.
      expect(calls, 1);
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
          'image': 'https://i.pinimg.com/736x/bd/22/ba/bd22baf79c76b7ae.jpg',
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
          extra:
              '"video_list":{}'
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

    test('keeps an HLS playlist when the pin has no MP4', () {
      final pin = PinterestClient.parsePinPage(
        _page(
          {
            'headline': 'HLS only video',
            'image': 'https://i.pinimg.com/originals/11/22/33/poster.jpg',
          },
          extra:
              '"video_list":{}'
              'https://v1.pinimg.com/videos/iht/hls/54/3a/2d/abc.m3u8',
        ),
        '255016397643256616',
      );

      expect(pin, isNotNull);
      final media = pin!.media.single;
      expect(media.kind, MediaKind.video);
      expect(media.url, endsWith('.m3u8'));
      expect(media.needsConversion, isTrue);
    });

    test('reads videoDataV2 renditions from an older pin record', () {
      final body = jsonEncode({
        'data': {
          'id': '123456789012345678',
          'videos': {
            'videoDataV2': {
              'videoList720P': {
                'v720P': {
                  'url': 'https://v1.pinimg.com/videos/mc/720p/aa/bb/old.mp4',
                  'width': 720,
                  'height': 1280,
                },
              },
            },
          },
        },
      });
      final pin = PinterestClient.parsePinJson(body, '123456789012345678');

      expect(pin, isNotNull);
      expect(pin!.media.single.kind, MediaKind.video);
      expect(
        pin.media.single.url,
        'https://v1.pinimg.com/videos/mc/720p/aa/bb/old.mp4',
      );
      expect(pin.media.single.needsConversion, isFalse);
    });

    test('reads a story pin video when the videos field is null', () {
      final body = jsonEncode({
        'data': {
          'id': '123456789012345678',
          'videos': null,
          'story_pin_data': {
            'pages': [
              {
                'blocks': [
                  {
                    'video': {
                      'video_list': {
                        'V_720P': {
                          'url':
                              'https://v1.pinimg.com/videos/mc/720p/aa/bb/story.mp4',
                          'width': 720,
                          'height': 1280,
                        },
                      },
                    },
                  },
                ],
              },
            ],
          },
        },
      });
      final pin = PinterestClient.parsePinJson(body, '123456789012345678');

      expect(pin, isNotNull);
      expect(pin!.media.single.kind, MediaKind.video);
      expect(
        pin.media.single.url,
        'https://v1.pinimg.com/videos/mc/720p/aa/bb/story.mp4',
      );
    });

    test('treats an image pin without video_list as an image', () {
      final pin = PinterestClient.parsePinPage(
        _page({
          'author': {'alternateName': 'someone'},
          'headline': 'A photo',
          'image':
              'https://i.pinimg.com/originals/bd/22/ba/bd22baf79c76b7ae.jpg',
        }, extra: 'https://v1.pinimg.com/videos/iht/720p/11/22/33/no.mp4'),
        '1234567890',
      );

      expect(pin, isNotNull);
      expect(pin!.media.single.kind, MediaKind.image);
    });

    test('returns null when the page has no media', () {
      expect(
        PinterestClient.parsePinPage(
          '<html><body>Not found</body></html>',
          '1',
        ),
        isNull,
      );
    });

    test('reads a secret pin from the server-rendered Redux state', () {
      final state = {
        'initialReduxState': {
          'adminUser': null,
          'pins': {
            '123456789012345678': {
              'id': '123456789012345678',
              'grid_title': 'Saved from a secret board',
              'pinner': {'username': 'secret_saver'},
              'created_at': 'Tue, 02 Aug 2022 02:27:50 +0000',
              'images': {
                '236x': {
                  'url': 'https://i.pinimg.com/236x/aa/bb/cc/secret.jpg',
                  'width': 236,
                  'height': 354,
                },
                'orig': {
                  'url': 'https://i.pinimg.com/originals/aa/bb/cc/secret.jpg',
                  'width': 1080,
                  'height': 1920,
                },
              },
            },
          },
        },
      };
      final html =
          '<html><body><script id="__PWS_INITIAL_PROPS__" '
          'type="application/json">${jsonEncode(state)}</script>'
          '</body></html>';

      final pin = PinterestClient.parsePinPage(html, '123456789012345678');

      expect(pin, isNotNull);
      expect(pin!.id, '123456789012345678');
      expect(pin.author, 'secret_saver');
      expect(pin.title, 'Saved from a secret board');
      expect(pin.media, hasLength(1));
      expect(pin.media.single.kind, MediaKind.image);
      expect(
        pin.media.single.url,
        'https://i.pinimg.com/originals/aa/bb/cc/secret.jpg',
      );
      expect(pin.createdAt, DateTime.utc(2022, 8, 2, 2, 27, 50));
    });

    test('reads a video pin from the streamed GraphQL result', () {
      final result = {
        'data': {
          'v3GetPinQueryv2': {
            '__typename': 'PinResponse',
            'data': {
              'entityId': '32088216094788535',
              'gridTitle': 'Skillet Chicken and Ravioli',
              'pinner': {'username': 'foodnetwork'},
              'images_orig': {
                'url': 'https://i.pinimg.com/originals/11/22/33/poster.jpg',
                'width': 720,
                'height': 1280,
              },
              'videos': {
                'signature': 'abc123',
                'videoList': {
                  'v480P': {
                    'url':
                        'https://v1.pinimg.com/videos/mc/480p/aa/bb/abc123.mp4',
                    'width': 480,
                    'height': 854,
                    'duration': 5000,
                  },
                  'v720P': {
                    'url':
                        'https://v1.pinimg.com/videos/mc/720p/aa/bb/abc123.mp4',
                    'width': 720,
                    'height': 1280,
                    'duration': 5000,
                  },
                  'vHLSV4': {
                    'url':
                        'https://v1.pinimg.com/videos/mc/hls/aa/bb/abc123.m3u8',
                    'width': 720,
                    'height': 1280,
                  },
                },
              },
            },
          },
        },
      };
      final html =
          '<html><body><script>window.__PWS_RELAY_REGISTER_COMPLETED_REQUEST__'
          '("%7B%22queryID%22%3A%22abc%22%7D", ${jsonEncode(result)})'
          '</script></body></html>';

      final pin = PinterestClient.parsePinPage(html, '32088216094788535');

      expect(pin, isNotNull);
      expect(pin!.id, '32088216094788535');
      expect(pin.author, 'foodnetwork');
      expect(pin.title, 'Skillet Chicken and Ravioli');
      expect(pin.media, hasLength(1));
      final media = pin.media.single;
      expect(media.kind, MediaKind.video);
      expect(
        media.url,
        'https://v1.pinimg.com/videos/mc/720p/aa/bb/abc123.mp4',
      );
      expect(media.width, 720);
      expect(media.height, 1280);
      expect(media.durationMs, 5000);
      expect(
        media.thumbUrl,
        'https://i.pinimg.com/originals/11/22/33/poster.jpg',
      );
    });

    test('ignores a streamed PinNotFound result', () {
      final result = {
        'data': {
          'v3GetPinQueryv2': {'__typename': 'PinNotFound'},
        },
      };
      final html =
          '<html><body><script>window.__PWS_RELAY_REGISTER_COMPLETED_REQUEST__'
          '("%7B%22queryID%22%3A%22abc%22%7D", ${jsonEncode(result)})'
          '</script></body></html>';

      expect(PinterestClient.parsePinPage(html, '3408101711493312732'), isNull);
    });

    test('keeps every image of a carousel pin', () {
      final state = {
        'initialReduxState': {
          'pins': {
            '555555555555555555': {
              'id': '555555555555555555',
              'grid_title': 'Three looks',
              'pinner': {'username': 'stylist'},
              'carousel_data': {
                'carousel_slots': [
                  {
                    'images': {
                      'orig': {
                        'url':
                            'https://i.pinimg.com/originals/aa/bb/cc/one.jpg',
                      },
                    },
                  },
                  {
                    'images': {
                      'orig': {
                        'url':
                            'https://i.pinimg.com/originals/aa/bb/cc/two.jpg',
                      },
                    },
                  },
                ],
              },
            },
          },
        },
      };
      final html =
          '<html><body><script id="__PWS_INITIAL_PROPS__" '
          'type="application/json">${jsonEncode(state)}</script>'
          '</body></html>';

      final pin = PinterestClient.parsePinPage(html, '555555555555555555');

      expect(pin, isNotNull);
      expect(pin!.media, hasLength(2));
      expect(pin.media.map((e) => e.url), [
        'https://i.pinimg.com/originals/aa/bb/cc/one.jpg',
        'https://i.pinimg.com/originals/aa/bb/cc/two.jpg',
      ]);
    });

    test('ignores related pins in the page state', () {
      const asked = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
      const other = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
      final state = {
        'initialReduxState': {
          'pins': {
            '111111111111111111': {
              'id': '111111111111111111',
              'grid_title': 'The saved pin',
              'image_signature': asked,
              'images_orig': {
                'url': 'https://i.pinimg.com/originals/aa/bb/cc/$asked.jpg',
              },
            },
            '222222222222222222': {
              'id': '222222222222222222',
              'grid_title': 'A related pin',
              'image_signature': other,
              'images_orig': {
                'url': 'https://i.pinimg.com/originals/aa/bb/cc/$other.jpg',
              },
            },
          },
        },
      };
      final html =
          '<html><body><script id="__PWS_INITIAL_PROPS__" '
          'type="application/json">${jsonEncode(state)}</script>'
          '</body></html>';

      final pin = PinterestClient.parsePinPage(html, '111111111111111111');

      expect(pin, isNotNull);
      expect(pin!.title, 'The saved pin');
      expect(pin.media, hasLength(1));
      expect(
        pin.media.single.url,
        'https://i.pinimg.com/originals/aa/bb/cc/$asked.jpg',
      );
    });

    test('reads a secret pin from a PinResource JSON answer', () {
      final body = jsonEncode({
        'resource_response': {
          'status': 'success',
          'data': {
            'id': '998877665544332211',
            'type': 'pin',
            'grid_title': 'Private recipe',
            'pinner': {'username': 'private_cook'},
            'images': {
              '236x': {'url': 'https://i.pinimg.com/236x/12/34/56/private.jpg'},
              'orig': {
                'url': 'https://i.pinimg.com/originals/12/34/56/private.jpg',
              },
            },
            'videos': null,
          },
        },
      });

      final pin = PinterestClient.parsePinJson(body, '998877665544332211');

      expect(pin, isNotNull);
      expect(pin!.id, '998877665544332211');
      expect(pin.title, 'Private recipe');
      expect(pin.author, 'private_cook');
      expect(pin.media.single.kind, MediaKind.image);
      expect(
        pin.media.single.url,
        'https://i.pinimg.com/originals/12/34/56/private.jpg',
      );
    });

    test('reads a video pin from a GraphQL JSON answer', () {
      final body = jsonEncode({
        'data': {
          'v3GetPinQueryv2': {
            '__typename': 'PinResponse',
            'data': {
              'entityId': '123456789012345678',
              'type': 'pin',
              'gridTitle': 'Saved video',
              'pinner': {'username': 'clipper'},
              'images_orig': {
                'url': 'https://i.pinimg.com/originals/44/55/66/poster.jpg',
              },
              'videos': {
                'videoList': {
                  'v720P': {
                    'url':
                        'https://v1.pinimg.com/videos/mc/720p/aa/bb/clip.mp4',
                    'width': 720,
                    'height': 1280,
                    'duration': 9000,
                  },
                },
              },
            },
          },
        },
      });

      final pin = PinterestClient.parsePinJson(body, '123456789012345678');

      expect(pin, isNotNull);
      expect(pin!.media, hasLength(1));
      expect(pin.media.single.kind, MediaKind.video);
      expect(
        pin.media.single.url,
        'https://v1.pinimg.com/videos/mc/720p/aa/bb/clip.mp4',
      );
      expect(pin.media.single.width, 720);
      expect(pin.media.single.durationMs, 9000);
    });

    test('ignores board objects inside JSON answers', () {
      final body = jsonEncode({
        'data': {
          'boards': {
            '1': {
              'id': '1',
              'type': 'board',
              'name': 'A board',
              'images': {
                'orig': {
                  'url': 'https://i.pinimg.com/originals/aa/bb/cc/cover.jpg',
                },
              },
            },
          },
          'pin': {
            'id': '222222222222222222',
            'type': 'pin',
            'grid_title': 'The pin',
            'images_orig': {
              'url': 'https://i.pinimg.com/originals/aa/bb/cc/thepin.jpg',
            },
          },
        },
      });

      final pin = PinterestClient.parsePinJson(body, '222222222222222222');

      expect(pin, isNotNull);
      expect(pin!.title, 'The pin');
      expect(
        pin.media.single.url,
        'https://i.pinimg.com/originals/aa/bb/cc/thepin.jpg',
      );
    });
  });
}
