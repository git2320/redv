import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:redv/browser/ytdlp_service.dart';
import 'package:redv/reddit/reddit_client.dart';
import 'package:redv/services/download_service.dart';

DioException _httpError(int status) {
  final options = RequestOptions(path: 'https://example.com/media');
  return DioException(
    requestOptions: options,
    response: Response(requestOptions: options, statusCode: status),
    type: DioExceptionType.badResponse,
  );
}

void main() {
  test('permanent failures are separated from retryable ones', () {
    expect(DownloadService.isPermanentFailure(_httpError(404)), isTrue);
    expect(DownloadService.isPermanentFailure(_httpError(410)), isTrue);
    expect(DownloadService.isPermanentFailure(_httpError(500)), isFalse);
    expect(
      DownloadService.isPermanentFailure(
        const MediaUnavailableException('gone'),
      ),
      isTrue,
    );
    expect(
      DownloadService.isPermanentFailure(
        RedditException('This post has no media redv can download.'),
      ),
      isTrue,
    );
    expect(
      DownloadService.isPermanentFailure(
        RedditException('Could not reach Reddit for this link.'),
      ),
      isFalse,
    );
    expect(
      DownloadService.isPermanentFailure(
        RedditException('yt-dlp: HTTP Error 404: Not Found'),
      ),
      isFalse,
    );
  });

  test('failure messages explain common download errors', () {
    expect(
      DownloadService.failureMessageFor(_httpError(401)),
      contains('sign in'),
    );
    expect(
      DownloadService.failureMessageFor(_httpError(403)),
      contains('HTTP 403'),
    );
    expect(
      DownloadService.failureMessageFor(_httpError(404)),
      contains('no longer available'),
    );
    expect(
      DownloadService.failureMessageFor(_httpError(429)),
      contains('rate-limiting'),
    );
    expect(
      DownloadService.failureMessageFor(_httpError(503)),
      contains('HTTP 503'),
    );
    expect(
      DownloadService.failureMessageFor(
        RedditException('No downloadable media was found at this link.'),
      ),
      'No downloadable media was found at this link.',
    );
    expect(
      DownloadService.failureMessageFor(StateError('Queue is busy')),
      'Queue is busy',
    );
  });

  test('raw yt-dlp errors become clear actions without the prefix', () {
    final notFound = DownloadService.failureMessageFor(
      RedditException('yt-dlp: ERROR: HTTP Error 404: Not Found'),
    );
    expect(notFound, isNot(contains('yt-dlp')));
    expect(notFound, contains('no longer available'));

    final signIn = DownloadService.failureMessageFor(
      YtdlpException('ERROR: Sign in to confirm your age. Use --cookies'),
    );
    expect(signIn, isNot(contains('ERROR:')));
    expect(signIn, contains('sign in'));

    final rateLimit = DownloadService.failureMessageFor(
      YtdlpException('ERROR: HTTP Error 429: Too Many Requests'),
    );
    expect(rateLimit, contains('rate-limiting'));

    final unsupported = DownloadService.failureMessageFor(
      RedditException('yt-dlp: ERROR: Unsupported URL: https://example.com'),
    );
    expect(unsupported, isNot(contains('yt-dlp')));
    expect(unsupported, contains('could not find a downloadable video'));

    final fallback = DownloadService.failureMessageFor(
      const MediaUnavailableException(
        'This video is gone from its source page and Reddit has no preview.',
      ),
    );
    expect(fallback, isNot(contains('yt-dlp')));
    expect(fallback, contains('gone from its source page'));
  });
}
