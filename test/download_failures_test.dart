import 'dart:async';
import 'dart:io';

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

DioException _dioError({required DioExceptionType type}) {
  return DioException(
    requestOptions: RequestOptions(path: 'https://example.com/media'),
    type: type,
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
  test('temporary failures are retryable while permanent ones are not', () {
    expect(DownloadService.isRetryableFailure(_httpError(408)), isTrue);
    expect(DownloadService.isRetryableFailure(_httpError(425)), isTrue);
    expect(DownloadService.isRetryableFailure(_httpError(429)), isTrue);
    expect(DownloadService.isRetryableFailure(_httpError(500)), isTrue);
    expect(DownloadService.isRetryableFailure(_httpError(503)), isTrue);
    expect(DownloadService.isRetryableFailure(_httpError(404)), isFalse);
    expect(DownloadService.isRetryableFailure(_httpError(410)), isFalse);
    expect(DownloadService.isRetryableFailure(_httpError(401)), isFalse);
    expect(
      DownloadService.isRetryableFailure(
        _dioError(type: DioExceptionType.connectionTimeout),
      ),
      isTrue,
    );
    expect(
      DownloadService.isRetryableFailure(
        _dioError(type: DioExceptionType.connectionError),
      ),
      isTrue,
    );
    expect(
      DownloadService.isRetryableFailure(
        DioException(
          requestOptions: RequestOptions(path: 'https://example.com/a'),
          type: DioExceptionType.cancel,
        ),
      ),
      isFalse,
    );
    expect(
      DownloadService.isRetryableFailure(
        const SocketException('Network is unreachable'),
      ),
      isTrue,
    );
    expect(
      DownloadService.isRetryableFailure(TimeoutException('timed out')),
      isTrue,
    );
    expect(
      DownloadService.isRetryableFailure(
        RedditException('Could not reach Reddit for this link.'),
      ),
      isTrue,
    );
    expect(
      DownloadService.isRetryableFailure(
        RedditException(
          'Wi-Fi only is on. Connect to Wi-Fi or turn the setting off.',
        ),
      ),
      isFalse,
    );
    expect(
      DownloadService.isRetryableFailure(
        RedditException('No downloadable media was found at this link.'),
      ),
      isFalse,
    );
    expect(
      DownloadService.isRetryableFailure(
        const MediaUnavailableException('gone'),
      ),
      isFalse,
    );
    expect(DownloadService.isRetryableFailure(StateError('busy')), isFalse);
  });

  test('automatic retries use exponential backoff and Retry-After', () {
    expect(
      DownloadService.retryDelayFor(_httpError(503), 1),
      const Duration(seconds: 30),
    );
    expect(
      DownloadService.retryDelayFor(_httpError(503), 2),
      const Duration(seconds: 60),
    );
    expect(
      DownloadService.retryDelayFor(_httpError(503), 3),
      const Duration(seconds: 120),
    );
    expect(
      DownloadService.retryDelayFor(_httpError(503), 4),
      const Duration(seconds: 240),
    );
    expect(
      DownloadService.retryDelayFor(_httpError(503), 20),
      const Duration(seconds: 900),
    );
    final limited = DioException(
      requestOptions: RequestOptions(path: 'https://example.com/a'),
      response: Response(
        requestOptions: RequestOptions(path: 'https://example.com/a'),
        statusCode: 429,
        headers: Headers.fromMap({
          'retry-after': ['120'],
        }),
      ),
      type: DioExceptionType.badResponse,
    );
    expect(
      DownloadService.retryDelayFor(limited, 1),
      const Duration(seconds: 120),
    );
  });
}
