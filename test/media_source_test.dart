import 'package:flutter_test/flutter_test.dart';
import 'package:redv/data/media_source.dart';
import 'package:redv/data/models.dart';

MediaItem _item({
  String? sourceUrl,
  String? mediaUrl,
  String? subreddit,
  MediaKind kind = MediaKind.video,
}) {
  return MediaItem(
    path: '/tmp/item',
    title: 'item',
    sourceUrl: sourceUrl,
    mediaUrl: mediaUrl,
    subreddit: subreddit,
    kind: kind,
    createdAt: 0,
  );
}

void main() {
  test('classifies Reddit posts and CDN files', () {
    expect(
      mediaSourceOf(
        _item(sourceUrl: 'https://www.reddit.com/r/aww/comments/1/x/'),
      ),
      MediaSource.reddit,
    );
    expect(
      mediaSourceOf(_item(sourceUrl: 'https://v.redd.it/abc123')),
      MediaSource.reddit,
    );
    expect(
      mediaSourceOf(_item(mediaUrl: 'https://i.redd.it/abc.jpg')),
      MediaSource.reddit,
    );
    expect(mediaSourceOf(_item(subreddit: 'aww')), MediaSource.reddit);
  });

  test('classifies X and Twitter hosts', () {
    expect(
      mediaSourceOf(_item(sourceUrl: 'https://x.com/user/status/1')),
      MediaSource.x,
    );
    expect(
      mediaSourceOf(_item(sourceUrl: 'https://twitter.com/user/status/1')),
      MediaSource.x,
    );
    expect(
      mediaSourceOf(_item(mediaUrl: 'https://pbs.twimg.com/media/abc.mp4')),
      MediaSource.x,
    );
  });

  test('classifies Pinterest pins and CDN files', () {
    expect(
      mediaSourceOf(_item(sourceUrl: 'https://www.pinterest.com/pin/123/')),
      MediaSource.pinterest,
    );
    expect(
      mediaSourceOf(_item(sourceUrl: 'https://pin.it/abc')),
      MediaSource.pinterest,
    );
    expect(
      mediaSourceOf(_item(mediaUrl: 'https://i.pinimg.com/736x/ab/cd/ef.jpg')),
      MediaSource.pinterest,
    );
  });

  test('other sites and imports fall outside the source tabs', () {
    final item = _item(sourceUrl: 'https://example.com/page');
    expect(mediaSourceOf(item), MediaSource.other);
    expect(matchesLibraryTab(item, 'all'), isTrue);
    expect(matchesLibraryTab(item, 'video'), isTrue);
    expect(matchesLibraryTab(item, 'reddit'), isFalse);
    expect(matchesLibraryTab(item, 'x'), isFalse);
    expect(matchesLibraryTab(item, 'pinterest'), isFalse);
  });

  test('video tab only includes video downloads', () {
    expect(
      matchesLibraryTab(
        _item(kind: MediaKind.video, sourceUrl: 'https://x.com/a/status/1'),
        'video',
      ),
      isTrue,
    );
    expect(
      matchesLibraryTab(
        _item(kind: MediaKind.image, sourceUrl: 'https://x.com/a/status/1'),
        'video',
      ),
      isFalse,
    );
    expect(
      matchesLibraryTab(
        _item(kind: MediaKind.image, sourceUrl: 'https://x.com/a/status/1'),
        'x',
      ),
      isTrue,
    );
  });

  test('source tabs include both images and videos from that source', () {
    expect(
      matchesLibraryTab(
        _item(
          kind: MediaKind.image,
          mediaUrl: 'https://i.pinimg.com/736x/a.jpg',
        ),
        'pinterest',
      ),
      isTrue,
    );
    expect(
      matchesLibraryTab(
        _item(kind: MediaKind.video, mediaUrl: 'https://v.redd.it/abc'),
        'reddit',
      ),
      isTrue,
    );
    expect(matchesLibraryTab(_item(kind: MediaKind.audio), 'x'), isFalse);
  });
}
