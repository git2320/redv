import 'package:flutter_test/flutter_test.dart';
import 'package:redv/browser/ytdlp_link.dart';
import 'package:redv/reddit/saved_posts.dart';

void main() {
  group('savedMediaUrls', () {
    test('finds a Reddit video fallback', () {
      final urls = savedMediaUrls({
        'secure_media': {
          'reddit_video': {
            'fallback_url':
                'https://v.redd.it/abc/DASH_720.mp4?source=fallback',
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
            's': {
              'gif': 'https://i.redd.it/three.gif',
              'u': 'https://i.redd.it/three.jpg',
            },
          },
          'four': {
            'status': 'valid',
            's': {'u': 'https://i.redd.it/four.gif'},
            'p': [
              {'u': 'https://preview.redd.it/four-small.jpg'},
            ],
          },
        },
      });
      expect(urls, [
        'https://i.redd.it/one.jpg?width=1080&format=pjpg',
        'https://i.redd.it/three.gif',
        'https://i.redd.it/four.gif',
      ]);
    });

    test('uses a direct image link', () {
      final urls = savedMediaUrls({
        'url_overridden_by_dest': 'https://i.redd.it/picture.png',
        'url': 'https://www.reddit.com/gallery/abc',
      });
      expect(urls, ['https://i.redd.it/picture.png']);
    });

    test('prefers the DASH manifest so Reddit videos keep audio', () {
      final urls = savedMediaUrls({
        'secure_media': {
          'reddit_video': {
            'dash_url': 'https://v.redd.it/abc/DASHPlaylist.mpd?a=1&amp;b=2',
            'hls_url': 'https://v.redd.it/abc/HLSPlaylist.m3u8?a=1&amp;b=2',
            'fallback_url':
                'https://v.redd.it/abc/DASH_720.mp4?source=fallback',
          },
        },
      });
      expect(urls, ['https://v.redd.it/abc/DASHPlaylist.mpd?a=1&b=2']);
    });

    test('falls back to HLS when a video has no DASH manifest', () {
      final urls = savedMediaUrls({
        'media': {
          'reddit_video': {
            'hls_url': 'https://v.redd.it/abc/HLSPlaylist.m3u8',
            'fallback_url':
                'https://v.redd.it/abc/DASH_480.mp4?source=fallback',
          },
        },
      });
      expect(urls, ['https://v.redd.it/abc/HLSPlaylist.m3u8']);
    });

    test(
      'falls back to the largest gallery preview when sources are missing',
      () {
        final urls = savedMediaUrls({
          'media_metadata': {
            'a': {
              'status': 'valid',
              'p': [
                {'u': 'https://preview.redd.it/a-small.jpg'},
                {'u': 'https://preview.redd.it/a-large.jpg'},
              ],
            },
            'b': {
              'status': 'valid',
              's': {'u': 'https://preview.redd.it/b.jpg'},
            },
          },
        });
        expect(urls, [
          'https://preview.redd.it/a-large.jpg',
          'https://preview.redd.it/b.jpg',
        ]);
      },
    );

    test('prefers a crossposted parent gallery over the child preview', () {
      final urls = savedMediaUrls({
        'preview': {
          'images': [
            {
              'source': {'url': 'https://preview.redd.it/child-preview.jpg'},
            },
          ],
        },
        'crosspost_parent_list': [
          {
            'is_gallery': true,
            'media_metadata': {
              'one': {
                'status': 'valid',
                's': {'u': 'https://preview.redd.it/one.jpg'},
              },
              'two': {
                'status': 'valid',
                's': {'u': 'https://preview.redd.it/two.jpg'},
              },
            },
          },
        ],
      });
      expect(urls, [
        'https://preview.redd.it/one.jpg',
        'https://preview.redd.it/two.jpg',
      ]);
    });

    test('falls back to a preview image', () {
      final urls = savedMediaUrls({
        'preview': {
          'images': [
            {
              'source': {
                'url': 'https://preview.redd.it/x.jpg?width=640&amp;s=abc',
              },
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
              'reddit_video': {
                'fallback_url': 'https://v.redd.it/xyz/DASH_480.mp4',
              },
            },
          },
        ],
      });
      expect(urls, ['https://v.redd.it/xyz/DASH_480.mp4']);
    });

    test('keeps a Reddit video and ignores its preview image', () {
      final urls = savedMediaUrls({
        'is_video': true,
        'post_hint': 'hosted:video',
        'url_overridden_by_dest': 'https://v.redd.it/abc123',
        'secure_media': {
          'reddit_video': {
            'dash_url': 'https://v.redd.it/abc123/DASHPlaylist.mpd?f=hd',
            'hls_url': 'https://v.redd.it/abc123/HLSPlaylist.m3u8',
            'fallback_url': 'https://v.redd.it/abc123/CMAF_720.mp4',
          },
        },
        'preview': {
          'images': [
            {
              'source': {'url': 'https://external-preview.redd.it/thumb.jpeg'},
            },
          ],
        },
      });
      expect(urls, ['https://v.redd.it/abc123/DASHPlaylist.mpd?f=hd']);
    });

    test('resolves an external video page instead of its Reddit preview', () {
      final urls = savedMediaUrls({
        'post_hint': 'rich:video',
        'domain': 'youtube.com',
        'url_overridden_by_dest': 'https://youtube.com/shorts/MVdG6kSa_-A',
        'secure_media': {
          'type': 'youtube.com',
          'oembed': {
            'provider_name': 'YouTube',
            'html':
                '<iframe src="https://www.youtube.com/embed/MVdG6kSa_-A"></iframe>',
          },
        },
        'preview': {
          'images': [
            {
              'source': {'url': 'https://external-preview.redd.it/thumb.jpeg'},
            },
          ],
        },
      });
      expect(urls, hasLength(1));
      final link = YtdlpLink.tryParse(urls.single);
      expect(link, isNotNull);
      expect(link!.pageUrl, 'https://youtube.com/shorts/MVdG6kSa_-A');
      expect(link.formatId, isNull);
    });

    test('queues an external GIF page for yt-dlp even as a link post', () {
      final urls = savedMediaUrls({
        'post_hint': 'link',
        'domain': 'giphy.com',
        'url_overridden_by_dest': 'https://giphy.com/gifs/funny-cat-abc123',
        'preview': {
          'images': [
            {
              'source': {'url': 'https://external-preview.redd.it/cat.jpg'},
            },
          ],
        },
      });
      expect(urls, hasLength(1));
      expect(
        YtdlpLink.tryParse(urls.single)?.pageUrl,
        'https://giphy.com/gifs/funny-cat-abc123',
      );
    });

    test('keeps Reddit-hosted preview fallbacks on a dead external page', () {
      final urls = savedMediaUrls({
        'post_hint': 'rich:video',
        'domain': 'redgifs.com',
        'url_overridden_by_dest':
            'https://www.redgifs.com/watch/farflungcleaneastsiberianlaika',
        'media': {
          'type': 'redgifs.com',
          'oembed': {'type': 'video'},
        },
        'preview': {
          'reddit_video_preview': {
            'dash_url': 'https://v.redd.it/abc/DASHPlaylist.mpd?a=1&amp;b=2',
            'hls_url': 'https://v.redd.it/abc/HLSPlaylist.m3u8',
            'fallback_url': 'https://v.redd.it/abc/DASH_1080',
            'is_gif': true,
          },
          'images': [
            {
              'source': {'url': 'https://external-preview.redd.it/thumb.jpeg'},
              'variants': {
                'gif': {
                  'source': {
                    'url': 'https://external-preview.redd.it/abc.gif?s=1',
                  },
                },
                'mp4': {
                  'source': {
                    'url':
                        'https://external-preview.redd.it/abc.gif?format=mp4&s=1',
                  },
                },
              },
            },
          ],
        },
      });
      expect(urls, hasLength(1));
      final link = YtdlpLink.tryParse(urls.single);
      expect(link, isNotNull);
      expect(
        link!.pageUrl,
        'https://www.redgifs.com/watch/farflungcleaneastsiberianlaika',
      );
      expect(link.fallbacks, [
        'https://v.redd.it/abc/DASHPlaylist.mpd?a=1&b=2',
        'https://v.redd.it/abc/HLSPlaylist.m3u8',
        'https://v.redd.it/abc/DASH_1080',
        'https://external-preview.redd.it/abc.gif?format=mp4&s=1',
        'https://external-preview.redd.it/abc.gif?s=1',
      ]);
    });

    test('takes preview fallbacks from a crosspost parent', () {
      final urls = savedMediaUrls({
        'post_hint': 'rich:video',
        'url_overridden_by_dest':
            'https://redgifs.com/watch/compassionateadventuroushamadryad',
        'secure_media': {'type': 'redgifs.com'},
        'crosspost_parent_list': [
          {
            'preview': {
              'reddit_video_preview': {
                'dash_url': 'https://v.redd.it/parent/DASHPlaylist.mpd',
              },
            },
          },
        ],
      });
      expect(urls, hasLength(1));
      expect(YtdlpLink.tryParse(urls.single)!.fallbacks, [
        'https://v.redd.it/parent/DASHPlaylist.mpd',
      ]);
    });

    test('does not treat a still external preview as a fallback', () {
      final urls = savedMediaUrls({
        'post_hint': 'rich:video',
        'url_overridden_by_dest': 'https://www.redgifs.com/watch/deleted',
        'media': {'type': 'redgifs.com'},
        'preview': {
          'images': [
            {
              'source': {
                'url':
                    'https://external-preview.redd.it/still.jpeg?auto=webp&s=1',
              },
              'resolutions': [
                {
                  'url':
                      'https://external-preview.redd.it/still.jpeg?width=108',
                },
              ],
            },
          ],
        },
      });
      expect(urls, hasLength(1));
      expect(YtdlpLink.tryParse(urls.single)!.fallbacks, isEmpty);
    });

    test('handles gallery image, animated GIF and RedditVideo metadata', () {
      final urls = savedMediaUrls({
        'is_gallery': true,
        'media_metadata': {
          'pic': {
            'status': 'valid',
            'e': 'Image',
            'm': 'image/jpeg',
            's': {'u': 'https://i.redd.it/pic.jpg'},
          },
          'anim': {
            'status': 'valid',
            'e': 'AnimatedImage',
            'm': 'image/gif',
            's': {
              'gif': 'https://i.redd.it/anim.gif',
              'u': 'https://preview.redd.it/anim.jpg',
            },
            'p': [
              {'u': 'https://preview.redd.it/anim-small.jpg'},
              {'u': 'https://preview.redd.it/anim-large.jpg'},
            ],
          },
          'clip': {
            'status': 'valid',
            'e': 'RedditVideo',
            'id': 'clipid',
            'dashUrl': 'https://v.redd.it/clipid/DASHPlaylist.mpd?a=1&amp;b=2',
            'hlsUrl': 'https://v.redd.it/clipid/HLSPlaylist.m3u8',
            's': {'u': 'https://preview.redd.it/clip.jpg'},
            'p': [
              {'u': 'https://preview.redd.it/clip-small.jpg'},
            ],
          },
        },
      });
      expect(urls, [
        'https://i.redd.it/pic.jpg',
        'https://i.redd.it/anim.gif',
        'https://v.redd.it/clipid/DASHPlaylist.mpd?a=1&b=2',
      ]);
    });

    test('recovers a gallery GIF from its metadata id instead of using p', () {
      final urls = savedMediaUrls({
        'is_gallery': true,
        'media_metadata': {
          'abc123': {
            'status': 'valid',
            'e': 'AnimatedImage',
            'id': 'abc123',
            'm': 'image/gif',
            'p': [
              {'u': 'https://preview.redd.it/abc123-small.jpg'},
              {'u': 'https://preview.redd.it/abc123-large.jpg'},
            ],
          },
        },
      });
      expect(urls, ['https://i.redd.it/abc123.gif']);
    });

    test('keeps a direct GIF post as the GIF, not the png preview', () {
      final urls = savedMediaUrls({
        'is_video': true,
        'post_hint': 'image',
        'url_overridden_by_dest': 'https://i.redd.it/ojtnn8hys58i1.gif',
        'url': 'https://i.redd.it/ojtnn8hys58i1.gif',
        'preview': {
          'images': [
            {
              'source': {
                'url':
                    'https://preview.redd.it/ojtnn8hys58i1.gif?format=png8&s=abc',
              },
            },
          ],
        },
      });
      expect(urls, ['https://i.redd.it/ojtnn8hys58i1.gif']);
    });

    test('keeps a v.redd.it link when secure media metadata is missing', () {
      final urls = savedMediaUrls({
        'is_video': true,
        'post_hint': 'hosted:video',
        'url_overridden_by_dest': 'https://v.redd.it/missingmeta',
        'preview': {
          'images': [
            {
              'source': {'url': 'https://external-preview.redd.it/thumb.jpeg'},
            },
          ],
        },
      });
      expect(urls, ['https://v.redd.it/missingmeta']);
    });

    test('downloads a crossposted video instead of its preview image', () {
      final urls = savedMediaUrls({
        'url_overridden_by_dest':
            'https://www.reddit.com/r/videos/comments/abc/clip/',
        'preview': {
          'images': [
            {
              'source': {'url': 'https://external-preview.redd.it/thumb.jpeg'},
            },
          ],
        },
        'crosspost_parent_list': [
          {
            'post_hint': 'rich:video',
            'url_overridden_by_dest': 'https://streamable.com/abc123',
            'media': {'type': 'streamable.com'},
          },
        ],
      });
      expect(urls, hasLength(1));
      expect(
        YtdlpLink.tryParse(urls.single)?.pageUrl,
        'https://streamable.com/abc123',
      );
    });

    test('does not queue a plain Reddit link post', () {
      final urls = savedMediaUrls({
        'post_hint': 'link',
        'url_overridden_by_dest': 'https://www.reddit.com/r/flutterdev/',
        'preview': {
          'images': [
            {
              'source': {
                'url': 'https://external-preview.redd.it/subreddit.jpg',
              },
            },
          ],
        },
      });
      expect(urls, isEmpty);
    });

    test('does not download an article preview as an image', () {
      final urls = savedMediaUrls({
        'post_hint': 'link',
        'url_overridden_by_dest': 'https://example.com/an-article',
        'preview': {
          'images': [
            {
              'source': {'url': 'https://external-preview.redd.it/article.jpg'},
            },
          ],
        },
      });
      expect(urls, isEmpty);
    });

    test('turns an imgur gifv link into the direct mp4 file', () {
      final urls = savedMediaUrls({
        'is_video': true,
        'post_hint': 'link',
        'url_overridden_by_dest': 'https://i.imgur.com/A61SaA1.gifv',
        'preview': {
          'images': [
            {
              'source': {'url': 'https://external-preview.redd.it/imgur.jpg'},
            },
          ],
        },
      });
      expect(urls, ['https://i.imgur.com/A61SaA1.mp4']);
    });

    test('recovers the original GIF from a Reddit preview URL', () {
      final urls = savedMediaUrls({
        'post_hint': 'image',
        'is_video': true,
        'preview': {
          'images': [
            {
              'source': {
                'url':
                    'https://preview.redd.it/ojtnn8hys58i1.gif?format=png8&s=abc',
              },
            },
          ],
        },
      });
      expect(urls, ['https://i.redd.it/ojtnn8hys58i1.gif']);
    });

    test('prefers an animated preview variant over the still preview', () {
      final urls = savedMediaUrls({
        'post_hint': 'image',
        'preview': {
          'images': [
            {
              'source': {'url': 'https://preview.redd.it/still.jpg'},
              'variants': {
                'gif': {
                  'source': {
                    'url': 'https://preview.redd.it/anim.gif?format=png8&s=abc',
                  },
                },
                'mp4': {
                  'source': {'url': 'https://preview.redd.it/anim.mp4?s=def'},
                },
              },
            },
          ],
        },
      });
      expect(urls, ['https://i.redd.it/anim.gif']);
    });

    test('does not download an article preview when the hint is missing', () {
      final urls = savedMediaUrls({
        'url_overridden_by_dest': 'https://example.com/an-article',
        'preview': {
          'images': [
            {
              'source': {'url': 'https://external-preview.redd.it/article.jpg'},
            },
          ],
        },
      });
      expect(urls, isEmpty);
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
  group('savedPostUnavailable', () {
    test('recognises removed and deleted posts', () {
      expect(
        savedPostUnavailable({
          'removed_by_category': 'deleted',
          'title': 'A post',
        }),
        isTrue,
      );
      expect(
        savedPostUnavailable({'removed_by': 'moderator', 'title': 'x'}),
        isTrue,
      );
      expect(savedPostUnavailable({'title': '[removed]'}), isTrue);
      expect(savedPostUnavailable({'selftext': '[deleted]'}), isTrue);
    });

    test('recognises a gallery whose media entries all failed', () {
      expect(
        savedPostUnavailable({
          'is_gallery': true,
          'media_metadata': {
            'a': {'status': 'failed'},
            'b': {'status': 'failed'},
          },
        }),
        isTrue,
      );
      expect(
        savedPostUnavailable({
          'is_gallery': true,
          'media_metadata': {
            'a': {'status': 'failed'},
            'b': {'status': 'valid'},
          },
        }),
        isFalse,
      );
    });

    test('leaves normal media and text posts available', () {
      expect(
        savedPostUnavailable({
          'url_overridden_by_dest': 'https://i.redd.it/picture.jpg',
          'title': 'A picture',
        }),
        isFalse,
      );
      expect(
        savedPostUnavailable({'title': 'A text post', 'selftext': 'hello'}),
        isFalse,
      );
    });
  });
}
