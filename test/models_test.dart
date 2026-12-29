import 'package:flutter_test/flutter_test.dart';
import 'package:redv/data/download_history.dart';
import 'package:redv/data/models.dart';

void main() {
  test('MediaItem survives a database round-trip', () {
    final item = MediaItem(
      id: 7,
      path: '/data/media/clip.mp4',
      thumbPath: '/data/media/clip.jpg',
      title: 'A clip',
      subreddit: 'aww',
      author: 'someone',
      sourceUrl: 'https://reddit.com/r/aww/comments/abc',
      kind: MediaKind.video,
      sizeBytes: 1234,
      durationMs: 65000,
      width: 1080,
      height: 1920,
      createdAt: 1700000000000,
      collectionId: 2,
      tags: 'cats, funny',
      vaulted: true,
    );

    final restored = MediaItem.fromMap(item.toMap());
    expect(restored.id, 7);
    expect(restored.path, item.path);
    expect(restored.title, item.title);
    expect(restored.kind, MediaKind.video);
    expect(restored.sizeBytes, 1234);
    expect(restored.durationMs, 65000);
    expect(restored.collectionId, 2);
    expect(restored.vaulted, isTrue);
    expect(restored.tagList, ['cats', 'funny']);
    expect(restored.isTrashed, isFalse);
  });

  test('tagList trims blanks and duplicates spacing', () {
    const item = MediaItem(
      path: '/x.mp4',
      title: 'x',
      kind: MediaKind.video,
      createdAt: 0,
      tags: ' one ,, two ',
    );
    expect(item.tagList, ['one', 'two']);
  });

  test('copyWith can clear optional fields', () {
    final item = MediaItem(
      path: '/x.mp4',
      title: 'x',
      kind: MediaKind.video,
      createdAt: 0,
      collectionId: 3,
      deletedAt: 10,
    );
    final cleared = item.copyWith(clearCollection: true, clearDeletedAt: true);
    expect(cleared.collectionId, isNull);
    expect(cleared.deletedAt, isNull);
    expect(cleared.isTrashed, isFalse);
  });

  test('QueueItem round-trip and status helpers', () {
    const queued = QueueItem(
      id: 1,
      url: 'https://example.com/a.mp4',
      title: 'a',
      createdAt: 5,
    );
    final restored = QueueItem.fromMap(queued.toMap());
    expect(restored.status, QueueStatus.queued);
    expect(restored.isActive, isTrue);
    expect(restored.progress, 0);

    final failed = restored.copyWith(status: QueueStatus.failed, error: 'boom');
    expect(failed.isActive, isFalse);
    expect(failed.error, 'boom');
    expect(failed.copyWith(clearError: true).error, isNull);
  });

  test('unavailable queue items are finished and survive a round-trip', () {
    const gone = QueueItem(
      id: 9,
      url: 'https://example.com/deleted',
      title: 'gone',
      status: QueueStatus.unavailable,
      error: 'This media is no longer available.',
      createdAt: 10,
    );
    final restored = QueueItem.fromMap(gone.toMap());
    expect(restored.status, QueueStatus.unavailable);
    expect(restored.isActive, isFalse);
    expect(restored.error, gone.error);
  });

  test('QueueItem remembers a Reddit preview fallback', () {
    const done = QueueItem(
      id: 12,
      url: 'ytdlp:https://example.com/page#best',
      title: 'clip',
      status: QueueStatus.done,
      progress: 1,
      createdAt: 20,
      usedFallback: true,
    );
    final restored = QueueItem.fromMap(done.toMap());
    expect(restored.usedFallback, isTrue);
    expect(restored.copyWith(usedFallback: false).usedFallback, isFalse);

    final oldRow = QueueItem.fromMap(const {
      'url': 'https://example.com/a.mp4',
      'title': 'old row',
      'status': 'queued',
      'created': 1,
    });
    expect(oldRow.usedFallback, isFalse);
  });

  test('unknown enum values fall back safely', () {
    expect(mediaKindFromDb('nope'), MediaKind.video);
    expect(mediaKindFromDb(null), MediaKind.video);
    expect(queueStatusFromDb('nope'), QueueStatus.queued);
  });
  test('QueueItem stores retry attempts and due time', () {
    const waiting = QueueItem(
      id: 3,
      url: 'https://example.com/a.mp4',
      title: 'a',
      status: QueueStatus.queued,
      attempts: 2,
      nextRetryAt: 5000,
      createdAt: 1,
    );
    expect(waiting.isWaitingRetryAt(4000), isTrue);
    expect(waiting.isWaitingRetryAt(5000), isFalse);

    final restored = QueueItem.fromMap(waiting.toMap());
    expect(restored.attempts, 2);
    expect(restored.nextRetryAt, 5000);
    expect(restored.copyWith(attempts: 3, nextRetryAt: 9000).nextRetryAt, 9000);
    expect(restored.copyWith(clearNextRetryAt: true).nextRetryAt, isNull);
    expect(restored.copyWith(attempts: 0).attempts, 0);
  });
  test('DownloadHistoryItem survives a database round-trip', () {
    const item = DownloadHistoryItem(
      id: 4,
      queueId: 9,
      url: 'https://example.com/clip.mp4',
      title: 'Clip',
      status: QueueStatus.failed,
      error: 'Timed out',
      kind: 'video',
      usedFallback: true,
      createdAt: 100,
      finishedAt: 200,
    );
    final restored = DownloadHistoryItem.fromMap(item.toMap());
    expect(restored.id, 4);
    expect(restored.queueId, 9);
    expect(restored.url, item.url);
    expect(restored.title, 'Clip');
    expect(restored.status, QueueStatus.failed);
    expect(restored.error, 'Timed out');
    expect(restored.usedFallback, isTrue);
    expect(restored.createdAt, 100);
    expect(restored.finishedAt, 200);
  });
}
