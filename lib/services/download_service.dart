import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:ffmpeg_kit_flutter_new_converter_gpl/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_converter_gpl/return_code.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../core/app_logger.dart';
import '../core/config.dart';
import '../core/utils.dart';
import '../browser/media_link.dart';
import '../browser/ytdlp_link.dart';
import '../browser/ytdlp_service.dart';
import '../data/download_history.dart';
import '../data/media_store.dart';
import '../data/models.dart';
import '../data/queue_store.dart';
import '../data/settings.dart';
import '../pinterest/hls.dart';
import '../pinterest/pinterest_client.dart';
import '../reddit/link_parser.dart';
import '../reddit/reddit_client.dart';
import '../x/x_client.dart';
import 'ffmpeg_task.dart';
import 'memory_monitor.dart';
import 'thumbnail_service.dart';
import 'vault_service.dart';

/// A link whose source page or media has clearly been removed and has no
/// usable fallback, so automatic retries cannot bring it back.
class MediaUnavailableException implements Exception {
  const MediaUnavailableException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Resolves links, downloads streams, muxes DASH audio+video and files the
/// result into the library.
class DownloadService extends ChangeNotifier {
  DownloadService({
    required this.queue,
    required this.library,
    required this.settings,
    required this.reddit,
    required this.x,
    required this.pinterest,
    required this.vault,
    this.history,
  }) {
    _dio = Dio(
      BaseOptions(
        headers: {'User-Agent': AppConfig.userAgent},
        connectTimeout: const Duration(seconds: 20),
        receiveTimeout: const Duration(minutes: 10),
        followRedirects: true,
      ),
    );
  }

  final QueueStore queue;
  final MediaStore library;
  final Settings settings;
  final RedditClient reddit;
  final XClient x;
  final PinterestClient pinterest;
  final VaultService vault;
  final DownloadHistoryStore? history;

  late final Dio _dio;
  final Map<int, CancelToken> _tokens = {};
  final Set<int> _runningIds = {};

  /// Media URLs claimed by a running download, so two queued posts that share
  /// the same photo or clip cannot save it twice at the same time.
  final Set<String> _claimedMedia = {};
  bool _pumping = false;
  bool _disposed = false;
  int _lastProgressTick = 0;
  Timer? _retryTimer;

  /// Queue entries processed at once. An image pin can additionally download
  /// several of its photos at the same time, see [_parallelImages].
  static const int _parallelItems = 4;
  static const int _parallelImages = 3;

  /// Automatic retries scheduled for one temporarily failing queue item.
  static const int maxAutomaticRetries = 4;

  @override
  void dispose() {
    _disposed = true;
    _retryTimer?.cancel();
    _retryTimer = null;
    super.dispose();
  }

  bool get isBusy => _runningIds.isNotEmpty || _pumping;

  /// Reddit media URLs carry changing signed queries and several v.redd.it
  /// stream paths for the same video. Collapse them to one stable key so a
  /// saved post is never queued twice after its queue entry is cleared.
  static String? _redditCanonical(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return null;
    final host = uri.host.toLowerCase();
    if (host == 'v.redd.it' || host.endsWith('.v.redd.it')) {
      final segments = uri.pathSegments.where((e) => e.isNotEmpty).toList();
      if (segments.isEmpty) return null;
      return 'reddit_video:${segments.first}';
    }
    if (host == 'i.redd.it' ||
        host == 'preview.redd.it' ||
        host == 'external-preview.redd.it') {
      return '${uri.scheme}://$host${uri.path}';
    }
    return null;
  }

  static String _postKey(String url) {
    final value = url.trim();
    final media = MediaLink.tryParse(value);
    if (media != null) return media.url;
    final ytdlp = YtdlpLink.tryParse(value);
    if (ytdlp != null) {
      return 'ytdlp:${ytdlp.pageUrl}#${ytdlp.formatId ?? 'best'}';
    }
    final reddit = _redditCanonical(value);
    if (reddit != null) return reddit;
    if (XClient.isXHost(value)) return XClient.postKey(value);
    if (PinterestClient.isPinterestHost(value)) {
      return PinterestClient.pinKey(value);
    }
    return Uri.tryParse(value)?.removeFragment().toString() ?? value;
  }

  /// Canonical key for a direct file, so the same image is recognised no matter
  /// which post or pin linked to it.
  static String _mediaKey(String url) {
    final value = url.trim();
    if (value.isEmpty) return '';
    final ytdlp = YtdlpLink.tryParse(value);
    if (ytdlp != null) {
      // The direct media URL behind a yt-dlp link expires, so the page and
      // format id are the stable identity of the file.
      return 'ytdlp:${ytdlp.pageUrl}#${ytdlp.formatId ?? 'best'}';
    }
    final media = MediaLink.tryParse(value);
    if (media != null) return _mediaKey(media.url);
    final reddit = _redditCanonical(value);
    if (reddit != null) return reddit;
    if (PinterestClient.isPinimgHost(value)) {
      return PinterestClient.mediaKey(value);
    }
    return XClient.mediaKey(value);
  }

  /// True for the internal links the browser queues (`ytdlp:`/`media:`).
  static bool _isBrowserLink(String url) =>
      YtdlpLink.isLink(url) || MediaLink.isLink(url);

  /// The page a queued item came from, so the library shows a real link for
  /// browser and yt-dlp downloads instead of the internal queue link.
  static String _sourceUrlFor(String url) {
    final ytdlp = YtdlpLink.tryParse(url);
    if (ytdlp != null) return ytdlp.pageUrl;
    final media = MediaLink.tryParse(url);
    if (media != null) return media.referer ?? media.url;
    return url;
  }

  /// True when [url] is already queued, downloaded or kept in the vault/trash.
  ///
  /// Saved-post sync uses this to avoid downloading the same media twice and
  /// to avoid creating a second file beside an existing one. X links are
  /// compared by tweet id, so x.com, twitter.com and `/i/status` forms of the
  /// same post count as one.
  bool isKnown(String url) {
    final value = url.trim();
    if (value.isEmpty) return false;
    final key = _postKey(value);
    return queue.items.any(
          (item) =>
              item.status != QueueStatus.failed &&
              item.status != QueueStatus.canceled &&
              _postKey(item.url) == key,
        ) ||
        library.all.any(
          (item) =>
              _postKey(item.sourceUrl ?? '') == key ||
              _postKey(item.mediaUrl ?? '') == key,
        );
  }

  /// True when the direct media file at [url] is already saved or downloading.
  bool knowsMedia(String url) {
    final key = _mediaKey(url);
    if (key.isEmpty) return false;
    return _claimedMedia.contains(key) || library.knowsMedia(key);
  }

  /// Queues every link found in [input]. Returns how many were queued.
  Future<int> enqueue(String input, {String? title}) async {
    final urls = LinkParser.extractUrls(input);
    final candidates = urls.isEmpty ? [input.trim()] : urls;
    var queued = 0;
    for (final url in candidates) {
      var value = url.trim();
      if (value.isEmpty) continue;
      // A bare Pinterest pin id is a valid input, just like a pin URL.
      value = PinterestClient.pinUrlFromId(value) ?? value;
      final key = _postKey(value);
      final inLibrary = library.all.any(
        (item) => _postKey(item.sourceUrl ?? '') == key,
      );
      final pending = queue.items.any(
        (item) =>
            _postKey(item.url) == key &&
            item.status != QueueStatus.failed &&
            item.status != QueueStatus.canceled,
      );
      // A failed or canceled entry may be retried, but a saved file, an
      // active download or an already finished queue entry is not queued
      // again. This is what stopped repeated X imports from stacking copies.
      if (inLibrary || pending) continue;
      if ((XClient.isTwimgHost(value) || PinterestClient.isPinimgHost(value)) &&
          library.knowsMedia(_mediaKey(value))) {
        continue;
      }
      final stale = queue.items
          .where(
            (item) =>
                _postKey(item.url) == key &&
                (item.status == QueueStatus.failed ||
                    item.status == QueueStatus.canceled),
          )
          .toList();
      if (stale.isNotEmpty) {
        // Requeue the failed entry in place with the freshly extracted link,
        // so repairs (for example a Reddit fallback for a dead external page)
        // replace the old broken URL without leaving a duplicate failure.
        final target = stale.first;
        final keepTitle =
            title == null || title.trim().isEmpty || title == 'Queued download';
        await queue.update(
          target.copyWith(
            url: value,
            title: keepTitle ? target.title : title,
            status: QueueStatus.queued,
            progress: 0,
            clearError: true,
            usedFallback: false,
            attempts: 0,
            clearNextRetryAt: true,
          ),
        );
        for (final extra in stale.skip(1)) {
          await queue.remove(extra);
        }
      } else {
        await queue.add(value, title ?? 'Queued download');
      }
      queued++;
    }
    notifyListeners();
    unawaited(pump());
    return queued;
  }

  Future<void> retry(QueueItem item) async {
    await queue.update(
      item.copyWith(
        status: QueueStatus.queued,
        progress: 0,
        clearError: true,
        attempts: 0,
        clearNextRetryAt: true,
      ),
    );
    unawaited(pump());
  }

  /// Requeues every failed download. Canceled and unavailable entries are left
  /// alone so they can be handled individually.
  Future<int> retryFailed() async {
    final failed = queue.items
        .where((item) => item.status == QueueStatus.failed)
        .toList(growable: false);
    for (final item in failed) {
      await queue.update(
        item.copyWith(
          status: QueueStatus.queued,
          progress: 0,
          clearError: true,
          attempts: 0,
          clearNextRetryAt: true,
        ),
      );
    }
    if (failed.isNotEmpty) unawaited(pump());
    return failed.length;
  }

  Future<void> cancel(QueueItem item) async {
    final id = item.id;
    if (id != null) _tokens[id]?.cancel('canceled');
    final updated = item.copyWith(
      status: QueueStatus.canceled,
      attempts: 0,
      clearNextRetryAt: true,
    );
    await queue.update(updated);
    await _recordHistory(updated);
    notifyListeners();
  }

  Future<void> _recordHistory(QueueItem item) async {
    final store = history;
    if (store == null) return;
    try {
      await store.record(item);
    } catch (_) {
      // History is best-effort; never fail a download over it.
    }
  }

  Future<void> pump({bool scheduleRetries = true}) async {
    if (_pumping) return;
    _pumping = true;
    _retryTimer?.cancel();
    _retryTimer = null;
    notifyListeners();
    try {
      while (true) {
        const limit = _parallelItems;
        final now = DateTime.now().millisecondsSinceEpoch;
        final queued = queue.items
            .where((e) => e.status == QueueStatus.queued)
            .toList(growable: false);
        final pending = queued
            .where((e) => e.nextRetryAt == null || e.nextRetryAt! <= now)
            .toList(growable: false);
        final running = _runningIds.length;
        if (pending.isEmpty) {
          if (running > 0) {
            await Future<void>.delayed(const Duration(milliseconds: 300));
            continue;
          }
          if (scheduleRetries) {
            int? earliest;
            for (final item in queued) {
              final at = item.nextRetryAt;
              if (at != null && (earliest == null || at < earliest)) {
                earliest = at;
              }
            }
            if (earliest != null) {
              final delay = earliest - DateTime.now().millisecondsSinceEpoch;
              if (delay > 0) {
                _retryTimer = Timer(Duration(milliseconds: delay), () {
                  _retryTimer = null;
                  if (!_disposed) unawaited(pump());
                });
              }
            }
          }
          break;
        }
        if (running >= limit) {
          await Future<void>.delayed(const Duration(milliseconds: 300));
          continue;
        }
        final batch = pending.take(limit - running).toList();
        for (final item in batch) {
          final id = item.id;
          if (id == null) continue;
          _runningIds.add(id);
          unawaited(
            _process(item).whenComplete(() {
              _runningIds.remove(id);
              _tokens.remove(id);
              notifyListeners();
            }),
          );
        }
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    } finally {
      _pumping = false;
      notifyListeners();
    }
  }

  Future<bool> _isMetered() async {
    // Implemented natively in MainActivity (no extra plugin needed).
    try {
      final channel = MethodChannelBridge.instance;
      return await channel.isMetered();
    } catch (_) {
      return false;
    }
  }

  /// Lets automatic saved-post sync respect the Wi-Fi-only setting before it
  /// queues anything.
  Future<bool> isMeteredNow() => _isMetered();

  /// Some Reddit/Telegram-style clips use codecs or odd dimensions that make
  /// Android's hardware decoder draw green or blurred frames. Re-encode those
  /// to plain H.264/yuv420p with even dimensions so the in-app player is safe.
  Future<bool> _needsCompatibilityTranscode(String path) async {
    return runFfmpegExclusive(() async {
      try {
        final session = await FFmpegKit.execute('-i "$path"');
        final text = await session.getAllLogsAsString() ?? '';
        final line = text
            .split('\n')
            .firstWhere((e) => e.contains('Video:'), orElse: () => '');
        if (line.isEmpty) return false;
        final size = RegExp(r'(\d{2,5})x(\d{2,5})').firstMatch(line);
        final odd =
            size != null &&
            (int.parse(size.group(1)!) % 2 != 0 ||
                int.parse(size.group(2)!) % 2 != 0);
        return !line.contains('Video: h264') ||
            !line.contains('yuv420p') ||
            odd;
      } catch (_) {
        return false;
      }
    });
  }

  /// Files a finished download, moving it straight into the Vault when the
  /// user enabled that option. Audio is never auto-vaulted.
  Future<MediaItem> _addToLibrary(MediaItem item) async {
    final saved = await library.add(item);
    if (!settings.autoVaultNewMedia ||
        saved.vaulted ||
        saved.kind == MediaKind.audio ||
        !vault.hasPin ||
        vault.decoySession) {
      return saved;
    }
    try {
      final secured = await vault.encryptIntoVault(saved);
      await library.update(secured);
      return secured;
    } catch (_) {
      // A vault failure must not lose the downloaded file.
      return saved;
    }
  }

  Future<void> _process(QueueItem item) async {
    final id = item.id!;
    var current = item;
    final token = CancelToken();
    _tokens[id] = token;
    final tempFiles = <File>[];
    final reservedPaths = <String>[];
    final claimedMedia = <String>{};
    try {
      await queue.update(
        current.copyWith(
          status: QueueStatus.resolving,
          progress: 0.02,
          clearError: true,
          usedFallback: false,
          clearNextRetryAt: true,
        ),
      );

      if (settings.wifiOnly && await _isMetered()) {
        throw RedditException(
          'Wi-Fi only is on. Connect to Wi-Fi or turn the setting off.',
        );
      }

      final ResolvedMedia resolved;
      var usedFallback = false;
      if (YtdlpLink.isLink(item.url)) {
        final result = await _resolveYtdlp(item.url);
        resolved = result.media;
        usedFallback = result.usedFallback;
      } else if (MediaLink.isLink(item.url)) {
        final link = MediaLink.tryParse(item.url);
        if (link == null) {
          throw RedditException('This browser download link is damaged.');
        }
        resolved = await YtdlpService.instance.resolveMedia(
          link.url,
          link.kind,
          referer: link.referer,
        );
      } else if (XClient.isXHost(item.url) || XClient.isTwimgHost(item.url)) {
        resolved = await x.resolve(item.url);
      } else if (PinterestClient.isPinterestHost(item.url) ||
          PinterestClient.isPinimgHost(item.url)) {
        resolved = await pinterest.resolve(item.url);
      } else {
        resolved = await reddit.resolve(item.url);
      }
      final displayTitle =
          (item.title.trim().isEmpty || item.title == 'Queued download')
          ? resolved.title
          : item.title;
      current = current.copyWith(
        title: displayTitle,
        usedFallback: usedFallback,
      );
      await ensureDir(settings.downloadDir);

      final stamp = DateTime.now().millisecondsSinceEpoch;
      final baseName = sanitizeFileName(
        displayTitle.isEmpty ? 'redv' : displayTitle,
        max: 60,
      );

      if (resolved.kind == MediaKind.image && resolved.images.isNotEmpty) {
        final count = resolved.images.length;
        final jobs =
            <({int index, String url, String target, String mediaKey})>[];
        var index = 0;
        for (final imageUrl in resolved.images) {
          index++;
          final mediaKey = _mediaKey(imageUrl);
          if (mediaKey.isNotEmpty && knowsMedia(imageUrl)) {
            // The same photo was already saved from another post or tweet.
            if (count > 1) {
              await queue.update(
                current.copyWith(progress: 0.2 + 0.8 * index / count),
              );
            }
            continue;
          }
          if (mediaKey.isNotEmpty) {
            _claimedMedia.add(mediaKey);
            claimedMedia.add(mediaKey);
          }
          final ext = _extensionFor(imageUrl, '.jpg');
          // Paths are reserved in order, before the parallel downloads start,
          // and checked against library rows too, so two photos or queued
          // posts with the same title cannot target the same file.
          final target = reserveUniquePath(
            settings.downloadDir,
            count > 1 ? '$baseName ($index)' : baseName,
            ext,
            isTaken: library.knowsPath,
          );
          reservedPaths.add(target);
          jobs.add((
            index: index,
            url: imageUrl,
            target: target,
            mediaKey: mediaKey,
          ));
        }

        var finished = 0;
        await _forEachLimited(jobs, _parallelImages, (job, _) async {
          await _downloadImage(job.url, job.target, token, resolved.headers);
          final file = File(job.target);
          // Images are their own thumbnail; no extra file is generated or
          // downloaded for them. GIFs and videos still get a still frame.
          await _addToLibrary(
            MediaItem(
              path: job.target,
              thumbPath: null,
              title: count > 1 ? '$displayTitle (${job.index})' : displayTitle,
              subreddit: resolved.subreddit,
              author: resolved.author,
              sourceUrl: _sourceUrlFor(item.url),
              mediaUrl: job.mediaKey.isEmpty ? null : job.mediaKey,
              kind: MediaKind.image,
              sizeBytes: await file.length(),
              createdAt: stamp + job.index,
            ),
          );
          finished++;
          await queue.update(
            current.copyWith(
              progress: 0.2 + 0.8 * finished / (jobs.isEmpty ? 1 : jobs.length),
            ),
          );
        });

        final completed = current.copyWith(
          status: QueueStatus.done,
          progress: 1,
          title: displayTitle,
          clearError: true,
          attempts: 0,
          clearNextRetryAt: true,
        );
        await queue.update(completed);
        await _recordHistory(completed);
        return;
      }

      final videoUrl = resolved.videoUrl;
      if (videoUrl == null) {
        throw RedditException('No downloadable media was found at this link.');
      }

      final browserLink = _isBrowserLink(item.url);
      final videoKey = browserLink ? _mediaKey(item.url) : _mediaKey(videoUrl);
      final knownUrl = browserLink ? item.url : videoUrl;
      if (videoKey.isNotEmpty && knowsMedia(knownUrl)) {
        // Already saved from another post; do not download the same clip again.
        final completed = current.copyWith(
          status: QueueStatus.done,
          progress: 1,
          title: displayTitle,
          clearError: true,
          attempts: 0,
          clearNextRetryAt: true,
        );
        await queue.update(completed);
        await _recordHistory(completed);
        return;
      }
      if (videoKey.isNotEmpty) {
        _claimedMedia.add(videoKey);
        claimedMedia.add(videoKey);
      }

      final videoExt = resolved.kind == MediaKind.audio
          ? (_isHlsUrl(videoUrl) ? '.m4a' : _extensionFor(videoUrl, '.mp3'))
          : '.mp4';
      final hls = resolved.needsConversion || _isHlsUrl(videoUrl);
      final mediaHeaders = _mergeHeaders(videoUrl, resolved.headers);
      final tempVideo = p.join(
        Directory.systemTemp.path,
        hls
            ? 'redv_${stamp}_v.mp4'
            : 'redv_${stamp}_v${_extOr(videoUrl, videoExt)}',
      );
      final tempAudio = !hls && resolved.audioUrl != null
          ? p.join(Directory.systemTemp.path, 'redv_${stamp}_a.m4a')
          : null;
      tempFiles.add(File(tempVideo));
      if (tempAudio != null) tempFiles.add(File(tempAudio));

      current = current.copyWith(title: displayTitle);
      await queue.update(
        current.copyWith(status: QueueStatus.downloading, progress: 0.05),
      );
      if (hls) {
        final selection = await _resolveHls(videoUrl, token, mediaHeaders);
        if (token.isCancelled) throw _canceled(videoUrl);
        await queue.update(
          current.copyWith(status: QueueStatus.processing, progress: 0.15),
        );
        await _convertHls(
          selection: selection,
          output: tempVideo,
          token: token,
          headers: mediaHeaders,
        );
        await queue.update(
          current.copyWith(status: QueueStatus.processing, progress: 0.85),
        );
      } else {
        await _dio.download(
          videoUrl,
          tempVideo,
          cancelToken: token,
          options: Options(headers: mediaHeaders),
          onReceiveProgress: (received, total) {
            if (total <= 0) return;
            final now = DateTime.now().millisecondsSinceEpoch;
            if (now - _lastProgressTick < 400) return;
            _lastProgressTick = now;
            final share = resolved.audioUrl != null ? 0.75 : 0.9;
            queue.update(
              current.copyWith(
                status: QueueStatus.downloading,
                progress: 0.05 + share * (received / total),
              ),
            );
          },
        );

        if (tempAudio != null && resolved.audioUrl != null) {
          await queue.update(
            current.copyWith(status: QueueStatus.downloading, progress: 0.82),
          );
          await _dio.download(
            resolved.audioUrl!,
            tempAudio,
            cancelToken: token,
            options: Options(
              headers: _mergeHeaders(resolved.audioUrl!, resolved.headers),
            ),
          );
        }
      }

      await queue.update(
        current.copyWith(status: QueueStatus.processing, progress: 0.9),
      );
      final ext = resolved.kind == MediaKind.audio
          ? videoExt
          : resolved.kind == MediaKind.gif
          ? _extensionFor(videoUrl, '.gif')
          : '.mp4';
      final target = reserveUniquePath(
        settings.downloadDir,
        baseName,
        ext,
        isTaken: library.knowsPath,
      );
      reservedPaths.add(target);

      if (tempAudio != null) {
        final merged = await runFfmpegExclusive(() async {
          final session = await FFmpegKit.execute(
            '-y -i "$tempVideo" -i "$tempAudio" -c copy -map 0:v:0 -map 1:a:0 -shortest "$target"',
          );
          final code = await session.getReturnCode();
          if (ReturnCode.isSuccess(code)) return true;
          // Some streams cannot be copied; try a conservative re-encode.
          final retry = await FFmpegKit.execute(
            '-y -i "$tempVideo" -i "$tempAudio" -c:v libx264 -preset veryfast -crf 20 '
            '-c:a aac -b:a 160k -shortest "$target"',
          );
          final retryCode = await retry.getReturnCode();
          return ReturnCode.isSuccess(retryCode);
        });
        if (!merged) {
          throw RedditException('Could not merge the audio and video streams.');
        }
      } else {
        await File(tempVideo).copy(target);
      }

      if (resolved.kind == MediaKind.video &&
          await _needsCompatibilityTranscode(target)) {
        final fixed = p.join(
          settings.downloadDir,
          '${p.basenameWithoutExtension(target)}_fixed.mp4',
        );
        final fixedOk = await runFfmpegExclusive(() async {
          final session = await FFmpegKit.execute(
            '-y -i "$target" -c:v libx264 -preset veryfast -crf 20 -pix_fmt yuv420p '
            '-c:a aac -b:a 160k -movflags +faststart "$fixed"',
          );
          final code = await session.getReturnCode();
          return ReturnCode.isSuccess(code) && File(fixed).existsSync();
        });
        if (fixedOk) {
          try {
            await File(target).delete();
          } catch (_) {}
          await File(fixed).rename(target);
        } else {
          try {
            if (await File(fixed).exists()) await File(fixed).delete();
          } catch (_) {}
        }
      }

      final file = File(target);
      final thumb = await makeThumbnail(target, stamp, settings.downloadDir);
      await _addToLibrary(
        MediaItem(
          path: target,
          thumbPath: thumb,
          title: displayTitle,
          subreddit: resolved.subreddit,
          author: resolved.author,
          sourceUrl: _sourceUrlFor(item.url),
          mediaUrl: videoKey.isEmpty ? null : videoKey,
          kind: resolved.kind,
          sizeBytes: await file.length(),
          durationMs: resolved.durationMs,
          width: resolved.width,
          height: resolved.height,
          createdAt: stamp,
        ),
      );

      final completed = current.copyWith(
        status: QueueStatus.done,
        progress: 1,
        title: displayTitle,
        clearError: true,
        attempts: 0,
        clearNextRetryAt: true,
      );
      await queue.update(completed);
      await _recordHistory(completed);
    } catch (e) {
      AppLogger.log('download', '${item.url}: ${_shortError(e)}');
      final canceled = e is DioException && CancelToken.isCancel(e);
      final permanent = !canceled && isPermanentFailure(e);
      final failedAttempts = current.attempts + 1;
      final shouldRetry =
          !canceled &&
          !permanent &&
          failedAttempts <= maxAutomaticRetries &&
          isRetryableFailure(e);
      final retryIn = shouldRetry ? retryDelayFor(e, failedAttempts) : null;
      final nextRetryAt = retryIn == null
          ? null
          : DateTime.now().add(retryIn).millisecondsSinceEpoch;
      final status = canceled
          ? QueueStatus.canceled
          : permanent
          ? QueueStatus.unavailable
          : shouldRetry
          ? QueueStatus.queued
          : QueueStatus.failed;
      final updated = current.copyWith(
        status: status,
        progress: shouldRetry ? 0 : current.progress,
        error: failureMessageFor(e),
        attempts: status == QueueStatus.queued || status == QueueStatus.failed
            ? failedAttempts
            : 0,
        nextRetryAt: nextRetryAt,
        clearNextRetryAt: nextRetryAt == null,
      );
      await queue.update(updated);
      if (status != QueueStatus.queued) await _recordHistory(updated);
    } finally {
      _claimedMedia.removeAll(claimedMedia);
      for (final path in reservedPaths) {
        releaseReservedPath(path);
      }
      for (final file in tempFiles) {
        try {
          if (await file.exists()) await file.delete();
        } catch (_) {}
      }
      MemoryMonitor.instance.noteHeavyWork();
      MemoryMonitor.instance.sampleSoon('download finished');
    }
  }

  /// One-line error text for the diagnostics log.
  static String _shortError(Object error) {
    String clean(Object? value) =>
        (value ?? '').toString().replaceAll(RegExp(r'\s+'), ' ').trim();
    if (error is DioException) {
      final status = error.response?.statusCode;
      final raw = clean(error.error ?? error.message);
      final text = raw.length > 240 ? '${raw.substring(0, 240)}…' : raw;
      return 'DioException ${error.type.name}'
          '${status != null ? ' HTTP $status' : ''}'
          '${text.isEmpty ? '' : ': $text'}';
    }
    return clean(error);
  }

  static const _gonePatterns = <String>[
    'http 404',
    'http 410',
    '404:',
    '410:',
    'not found',
    'no longer available',
    'has been removed',
    'has been deleted',
    'video unavailable',
    'does not exist',
    'does not look like a link',
    'no downloadable media',
    'no downloadable video',
    'no media redv can download',
  ];

  static bool _looksPermanentlyGone(String message) {
    final lower = message.toLowerCase();
    return _gonePatterns.any(lower.contains);
  }

  /// True when the source or media is gone rather than temporarily failing.
  /// Automatic saved-post sync will not keep retrying these entries forever.
  static bool isPermanentFailure(Object error) {
    if (error is MediaUnavailableException) return true;
    if (error is DioException) {
      final status = error.response?.statusCode;
      return status == 404 || status == 410;
    }
    if (error is RedditException) {
      // A yt-dlp failure with Reddit fallbacks attached is kept retryable
      // unless [_resolveYtdlp] confirmed that no fallback could work.
      if (error.message.startsWith('yt-dlp:')) return false;
      return _looksPermanentlyGone(error.message);
    }
    if (error is XException) return _looksPermanentlyGone(error.message);
    if (error is PinterestException) {
      return _looksPermanentlyGone(error.message);
    }
    if (error is YtdlpException) return _looksPermanentlyGone(error.message);
    return false;
  }

  /// True for temporary failures that are worth retrying automatically.
  static bool isRetryableFailure(Object error) {
    if (error is MediaUnavailableException) return false;
    if (isPermanentFailure(error)) return false;
    if (error is DioException) {
      if (CancelToken.isCancel(error)) return false;
      final status = error.response?.statusCode;
      if (status != null) {
        return status == 408 ||
            status == 425 ||
            status == 429 ||
            (status >= 500 && status <= 599);
      }
      return switch (error.type) {
        DioExceptionType.connectionTimeout ||
        DioExceptionType.sendTimeout ||
        DioExceptionType.receiveTimeout ||
        DioExceptionType.connectionError ||
        DioExceptionType.unknown => true,
        _ => false,
      };
    }
    if (error is SocketException ||
        error is HandshakeException ||
        error is TimeoutException) {
      return true;
    }
    if (error is FileSystemException ||
        error is StateError ||
        error is FormatException) {
      return false;
    }
    final message = switch (error) {
      RedditException e => e.message,
      XException e => e.message,
      PinterestException e => e.message,
      YtdlpException e => e.message,
      _ => error.toString(),
    };
    final lower = message.toLowerCase();
    if (lower.contains('wi-fi only') ||
        lower.contains('link is damaged') ||
        lower.contains('no downloadable') ||
        lower.contains('no media redv can download') ||
        lower.contains('could not merge')) {
      return false;
    }
    if (RegExp(r'http error 5\d\d').hasMatch(lower)) return true;
    const transient = [
      'http error 408',
      'http error 425',
      'http error 429',
      'rate-limit',
      'too many requests',
      'timed out',
      'timeout',
      'temporarily unavailable',
      'service unavailable',
      'bad gateway',
      'could not reach',
      'check your connection',
      'network',
      'connection reset',
      'connection refused',
      'failed host lookup',
      'name or service not known',
      'urlopen error',
      'unable to download webpage',
      'socket',
    ];
    return transient.any(lower.contains);
  }

  /// Exponential backoff for automatic retries, with Retry-After support for
  /// rate-limited responses. Attempt starts at 1 for the first retry.
  static Duration retryDelayFor(Object error, int attempt) {
    if (error is DioException) {
      final status = error.response?.statusCode;
      if (status == 429 || status == 503) {
        final header = error.response?.headers.value('retry-after');
        final parsed = int.tryParse((header ?? '').trim());
        if (parsed != null && parsed > 0) {
          return Duration(seconds: parsed > 3600 ? 3600 : parsed);
        }
      }
    }
    final exponent = (attempt - 1).clamp(0, 8);
    final seconds = 30 * (1 << exponent);
    return Duration(seconds: seconds > 900 ? 900 : seconds);
  }

  static bool _looksLikeExtractorError(String message) {
    final lower = message.toLowerCase();
    return lower.contains('yt-dlp') ||
        lower.startsWith('error:') ||
        lower.contains('http error ') ||
        lower.contains('unable to extract') ||
        lower.contains('unsupported url') ||
        lower.contains('requested format is not available') ||
        lower.contains('[debug]');
  }

  /// Turns technical yt-dlp output into a short action the user can take.
  static String _friendlyExtractorMessage(String message) {
    final cleaned = message
        .replaceFirst(RegExp(r'^\s*yt-dlp:\s*', caseSensitive: false), '')
        .replaceFirst(RegExp(r'^\s*ERROR:\s*', caseSensitive: false), '')
        .trim();
    final lower = cleaned.toLowerCase();
    bool has(String pattern) => RegExp(pattern).hasMatch(lower);

    if (has(r'http error 401|http error 403') ||
        has(r'sign in|login required|authentication|cookies')) {
      return 'This site needs you to sign in. Open the page in Browser, '
          'sign in, then retry.';
    }
    if (has(r'private video|this video is private|is private')) {
      return 'This video is private. Sign in with an account that can view it, '
          'then retry.';
    }
    if (has(r'not available in your country|geo.?restrict|region.?lock')) {
      return 'This video is not available in your region.';
    }
    if (has(
      r'http error 404|http error 410|not found|video unavailable|'
      r'has been removed|has been deleted|does not exist',
    )) {
      return 'This video is no longer available at that link.';
    }
    if (has(r'http error 429|rate.?limit|too many requests')) {
      return 'The site is rate-limiting downloads. '
          'Wait a few minutes and try again.';
    }
    if (has(
      r'http error 5\d\d|service unavailable|bad gateway|'
      r'temporarily unavailable',
    )) {
      return 'The site is having trouble right now. Try again later.';
    }
    if (has(r'timed out|timeout')) {
      return 'The site did not respond in time. '
          'Check your connection and try again.';
    }
    if (has(
      r'failed host lookup|name or service not known|'
      r'network is unreachable|connection refused|urlopen error',
    )) {
      return 'Could not reach the site. '
          'Check your internet connection and try again.';
    }
    if (has(r'drm|protected content')) {
      return 'This video is protected and cannot be downloaded.';
    }
    if (has(r'requested format is not available|format is not available')) {
      return 'That quality is no longer available. '
          'Pick another quality in Browser and try again.';
    }
    if (has(r'unsupported url|no video formats|no downloadable|no media')) {
      return 'redv could not find a downloadable video on that page. '
          'Check that the page has a video and try again.';
    }
    return 'The site could not be downloaded. '
        'Open the page in Browser and try again.';
  }

  /// User-facing explanation for a failed download.
  static String failureMessageFor(Object error) {
    if (error is MediaUnavailableException) {
      return _looksLikeExtractorError(error.message)
          ? _friendlyExtractorMessage(error.message)
          : error.message;
    }
    if (error is RedditException) {
      return _looksLikeExtractorError(error.message)
          ? _friendlyExtractorMessage(error.message)
          : error.message;
    }
    if (error is XException) return error.message;
    if (error is PinterestException) return error.message;
    if (error is YtdlpException) {
      return _friendlyExtractorMessage(error.message);
    }
    if (error is DioException) {
      if (CancelToken.isCancel(error)) return 'Canceled';
      final status = error.response?.statusCode;
      if (status == 401) {
        return 'This site needs you to sign in. Open the page in Browser, '
            'sign in, then retry (HTTP 401).';
      }
      if (status == 403) return 'The site refused the download (HTTP 403).';
      if (status == 404 || status == 410) {
        return 'This media is no longer available (HTTP $status).';
      }
      if (status == 408) {
        return 'The server did not respond in time. Try again.';
      }
      if (status == 429) {
        return 'The site is rate-limiting downloads. Try again later (HTTP 429).';
      }
      if (status != null && status >= 500) {
        return 'The site is having trouble right now (HTTP $status). '
            'Try again later.';
      }
      if (status != null && status >= 400) {
        return 'The site rejected the download request (HTTP $status).';
      }
      final inner = error.error;
      if (inner is HandshakeException) {
        return 'Could not establish a secure connection to the server.';
      }
      if (inner is SocketException) {
        if (inner.osError?.errorCode == 7 ||
            inner.message.contains('Failed host lookup')) {
          return 'Cannot reach the server (DNS lookup failed). '
              'Check your internet connection.';
        }
        return 'Could not connect to the server. '
            'Check your internet connection.';
      }
      if (error.type == DioExceptionType.connectionTimeout ||
          error.type == DioExceptionType.receiveTimeout ||
          error.type == DioExceptionType.sendTimeout) {
        return 'Connection timed out. Check your internet connection.';
      }
      if (error.type == DioExceptionType.connectionError) {
        return 'No internet connection.';
      }
      return 'The download was interrupted or the server could not be reached.';
    }
    if (error is FileSystemException) {
      return 'Could not save the file on this device. '
          'Check free storage and try again.';
    }
    if (error is StateError) return error.message;
    final detail = _shortError(error);
    return detail.isEmpty ? 'Download failed.' : 'Download failed: $detail';
  }

  /// Downloads an image. Pinterest `originals` files can be missing on private
  /// and older pins, so a smaller CDN size is tried before giving up.
  Future<void> _downloadImage(
    String url,
    String target,
    CancelToken token,
    Map<String, String> headers,
  ) async {
    final merged = _mergeHeaders(url, headers);
    try {
      await _dio.download(
        url,
        target,
        cancelToken: token,
        options: Options(headers: merged),
      );
      return;
    } on DioException catch (e) {
      if (e.response?.statusCode != 404) rethrow;
      for (final fallback in PinterestClient.sizedFallbacks(url)) {
        try {
          await _dio.download(
            fallback,
            target,
            cancelToken: token,
            options: Options(headers: _mergeHeaders(fallback, headers)),
          );
          return;
        } on DioException catch (fallbackError) {
          if (fallbackError.response?.statusCode != 404) rethrow;
        }
      }
      final redditFallback = _redditDirectFallback(url);
      if (redditFallback != null) {
        try {
          await _dio.download(
            redditFallback,
            target,
            cancelToken: token,
            options: Options(headers: _mergeHeaders(redditFallback, headers)),
          );
          return;
        } on DioException catch (fallbackError) {
          if (fallbackError.response?.statusCode != 404) rethrow;
        }
      }
      rethrow;
    }
  }

  /// Reddit preview URLs expire, while the original file keeps the same name
  /// on i.redd.it. Trying it rescues older queued gallery photos.
  static String? _redditDirectFallback(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.toLowerCase() != 'preview.redd.it') {
      return null;
    }
    if (uri.pathSegments.isEmpty) return null;
    final name = uri.pathSegments.last;
    if (name.isEmpty) return null;
    return 'https://i.redd.it/$name';
  }

  /// Runs [action] for every value with at most [limit] calls in flight.
  Future<void> _forEachLimited<T>(
    List<T> values,
    int limit,
    Future<void> Function(T value, int index) action,
  ) async {
    if (values.isEmpty) return;
    final workers = limit < 1
        ? 1
        : (limit > values.length ? values.length : limit);
    var next = 0;
    Future<void> worker() async {
      while (true) {
        final index = next++;
        if (index >= values.length) return;
        await action(values[index], index);
      }
    }

    await Future.wait(List.generate(workers, (_) => worker()));
  }

  static bool _isHlsUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return false;
    if (uri.path.endsWith('.m3u8')) return true;
    return uri.query.contains('m3u8');
  }

  static String _origin(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) return url;
    return '${uri.scheme}://${uri.host}';
  }

  /// Resolves a queued yt-dlp link by probing the page again: the direct CDN
  /// URLs yt-dlp returned when the user tapped Download may have expired.
  Future<({ResolvedMedia media, bool usedFallback})> _resolveYtdlp(
    String raw,
  ) async {
    final link = YtdlpLink.tryParse(raw);
    if (link == null) throw RedditException('This download link is damaged.');
    Object? failure;
    try {
      final media = await YtdlpService.instance.resolve(link);
      if (media != null) return (media: media, usedFallback: false);
      failure = YtdlpException(
        'yt-dlp found no downloadable video on that page.',
      );
    } catch (e) {
      failure = e;
    }
    // The source page may have been deleted (common for RedGIFs/Gfycat).
    // Reddit often keeps an animated preview or a hosted copy of the clip,
    // so try those before reporting the item as failed.
    for (final fallback in link.fallbacks) {
      try {
        final media = await _resolveYtdlpFallback(fallback, link.title);
        if (media != null) {
          AppLogger.log(
            'download',
            'Using Reddit preview fallback for ${link.pageUrl}',
          );
          return (media: media, usedFallback: true);
        }
      } catch (_) {
        // Try the next Reddit-hosted copy.
      }
    }
    if (failure is YtdlpException) {
      AppLogger.log(
        'download',
        'yt-dlp failed for ${link.pageUrl}: ${failure.message}',
      );
      if (link.fallbacks.isEmpty && _looksPermanentlyGone(failure.message)) {
        throw const MediaUnavailableException(
          'This video is gone from its source page and Reddit has no preview.',
        );
      }
      throw RedditException('yt-dlp: ${failure.message}');
    }
    throw failure!;
  }

  /// Resolves one Reddit-hosted fallback attached to a yt-dlp link.
  ///
  /// DASH/HLS manifests are handed to the Reddit resolver so audio is muxed,
  /// `?format=mp4` preview variants keep the video kind and `.gif` previews
  /// keep the GIF kind (the download worker picks the matching extension).
  Future<ResolvedMedia?> _resolveYtdlpFallback(
    String url,
    String? title,
  ) async {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) return null;
    final host = uri.host.toLowerCase();
    final path = uri.path.toLowerCase();
    final format = (uri.queryParameters['format'] ?? '').toLowerCase();
    final label = title != null && title.trim().isNotEmpty
        ? title.trim()
        : 'Reddit video';
    if (path.endsWith('.mpd') || path.endsWith('.m3u8')) {
      return reddit.resolve(url);
    }
    if (host == 'v.redd.it' || host.endsWith('.v.redd.it')) {
      return ResolvedMedia(title: label, kind: MediaKind.video, videoUrl: url);
    }
    if (format == 'mp4' || path.endsWith('.mp4')) {
      return ResolvedMedia(title: label, kind: MediaKind.video, videoUrl: url);
    }
    if (path.endsWith('.gif')) {
      return ResolvedMedia(title: label, kind: MediaKind.gif, videoUrl: url);
    }
    return reddit.resolve(url);
  }

  static DioException _canceled(String url) => DioException(
    requestOptions: RequestOptions(path: url),
    type: DioExceptionType.cancel,
  );

  /// Fetches an HLS master playlist and chooses the best video (and optional
  /// audio) rendition. The playlist is read with the same headers as the media
  /// itself, so hotlink-protected CDNs and logged-in sessions keep working.
  Future<HlsSelection> _resolveHls(
    String url,
    CancelToken token,
    Map<String, String> headers,
  ) async {
    final response = await _dio.get<String>(
      url,
      cancelToken: token,
      options: Options(
        responseType: ResponseType.plain,
        headers: _mergeHeaders(url, headers),
      ),
    );
    final uri = Uri.parse(url);
    final master = parseHlsMaster(response.data ?? '', uri);
    final selection = master == null ? null : selectHlsVariant(master, uri);
    if (selection == null) {
      throw RedditException('Could not read the HLS video playlist.');
    }
    return selection;
  }

  /// Remuxes an HLS stream into a plain MP4 with FFmpeg. Stream copy keeps the
  /// original quality; Pinterest's `.cmfv`/`.cmfa` segment names need the
  /// extension overrides below.
  Future<void> _convertHls({
    required HlsSelection selection,
    required String output,
    required CancelToken token,
    Map<String, String> headers = const {},
  }) async {
    if (token.isCancelled) throw _canceled(selection.videoUrl);
    final outputFile = File(output);
    final userAgent = headers['User-Agent'] ?? AppConfig.userAgent;
    final referer = headers['Referer'] ?? _origin(selection.videoUrl);
    final cookie = headers['Cookie'] ?? '';
    final headerLines = StringBuffer()
      ..write('Referer: $referer\r\n')
      ..write('Origin: ${_origin(referer)}\r\n');
    if (cookie.isNotEmpty) headerLines.write('Cookie: $cookie\r\n');
    final args = <String>[
      '-y',
      '-protocol_whitelist',
      'file,http,https,tcp,tls,crypto',
      '-user_agent',
      userAgent,
      '-headers',
      headerLines.toString(),
      '-allowed_extensions',
      'm3u8,mp4,m4a,m4s,ts,cmfv,cmfa,key',
      '-extension_picky',
      '0',
      '-i',
      selection.videoUrl,
      if (selection.audioUrl != null) ...[
        '-allowed_extensions',
        'm3u8,mp4,m4a,m4s,ts,cmfv,cmfa,key',
        '-extension_picky',
        '0',
        '-i',
        selection.audioUrl!,
      ],
      '-map',
      '0:v:0',
      if (selection.audioUrl != null) ...[
        '-map',
        '1:a:0',
      ] else ...[
        '-map',
        '0:a?',
      ],
      '-c',
      'copy',
      '-bsf:a',
      'aac_adtstoasc',
      '-movflags',
      '+faststart',
      output,
    ];
    await runFfmpegExclusive(() async {
      if (token.isCancelled) throw _canceled(selection.videoUrl);
      if (await outputFile.exists()) await outputFile.delete();
      final session = await FFmpegKit.executeWithArgumentsAsync(args);
      final sessionId = session.getSessionId();
      // Queue cancel stops the running FFmpeg session instead of waiting for
      // the whole playlist to download first.
      unawaited(token.whenCancel.then((_) => FFmpegKit.cancel(sessionId)));
      final code = await session.getReturnCode();
      final exists = await outputFile.exists();
      final size = exists ? await outputFile.length() : 0;
      final valid = exists && await _looksLikeMp4(outputFile);
      if (token.isCancelled) {
        await _deleteQuietly(outputFile);
        throw _canceled(selection.videoUrl);
      }
      if (!ReturnCode.isSuccess(code) || size < 1024 || !valid) {
        await _deleteQuietly(outputFile);
        final logs = await session.getAllLogsAsString() ?? '';
        AppLogger.log(
          'download',
          'HLS conversion failed (${code?.getValue()}): '
              '${logs.length > 800 ? logs.substring(logs.length - 800) : logs}',
        );
        throw RedditException('This HLS video could not be converted to MP4.');
      }
    });
  }

  static Future<void> _deleteQuietly(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  /// Checks the ISO-BMFF brand at bytes 4–8, so a truncated or HTML error page
  /// saved by FFmpeg is never treated as a finished video.
  static Future<bool> _looksLikeMp4(File file) async {
    RandomAccessFile? handle;
    try {
      handle = await file.open();
      final header = await handle.read(12);
      if (header.length < 8) return false;
      final brand = String.fromCharCodes(header.sublist(4, 8));
      return const {'ftyp', 'moov', 'wide', 'free', 'skip'}.contains(brand);
    } catch (_) {
      return false;
    } finally {
      try {
        await handle?.close();
      } catch (_) {}
    }
  }

  Map<String, String> _headersFor(String url) {
    if (LinkParser.isRedditHost(url) || LinkParser.isVreddit(url)) {
      return {'User-Agent': AppConfig.userAgent};
    }
    if (XClient.isXHost(url) || XClient.isTwimgHost(url)) {
      return {'User-Agent': AppConfig.userAgent, 'Referer': 'https://x.com/'};
    }
    if (PinterestClient.isPinterestHost(url) ||
        PinterestClient.isPinimgHost(url)) {
      return {
        'User-Agent': AppConfig.userAgent,
        'Referer': 'https://www.pinterest.com/',
      };
    }
    return const {};
  }

  /// Site headers plus the headers the resolver supplied (yt-dlp `http_headers`,
  /// the page that linked the file, cookies for the same site).
  Map<String, String> _mergeHeaders(String url, Map<String, String> extra) {
    if (extra.isEmpty) return _headersFor(url);
    final headers = <String, String>{..._headersFor(url), ...extra};
    headers.removeWhere((key, value) => value.isEmpty);
    return headers;
  }

  String _extOr(String url, String fallback) => _extensionFor(url, fallback);

  String _extensionFor(String url, String fallback) {
    final ext = p.extension(Uri.tryParse(url)?.path ?? '').toLowerCase();
    if (ext.length > 1 &&
        ext.length <= 5 &&
        RegExp(r'^\.[a-z0-9]+$').hasMatch(ext))
      return ext;
    return fallback;
  }
}

/// Native connectivity check implemented in MainActivity.
class MethodChannelBridge {
  MethodChannelBridge._();
  static final MethodChannelBridge instance = MethodChannelBridge._();
  static const _channel = MethodChannel('com.redv/network');

  Future<bool> isMetered() async {
    final value = await _channel.invokeMethod<bool>('isMetered');
    return value ?? false;
  }
}
