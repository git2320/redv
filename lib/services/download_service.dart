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
import '../data/media_store.dart';
import '../data/models.dart';
import '../data/queue_store.dart';
import '../data/settings.dart';
import '../pinterest/hls.dart';
import '../pinterest/pinterest_client.dart';
import '../reddit/link_parser.dart';
import '../reddit/reddit_client.dart';
import '../x/x_client.dart';
import 'thumbnail_service.dart';
import 'vault_service.dart';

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
  }) {
    _dio = Dio(BaseOptions(
      headers: {'User-Agent': AppConfig.userAgent},
      connectTimeout: const Duration(seconds: 20),
      receiveTimeout: const Duration(minutes: 10),
      followRedirects: true,
    ));
  }

  final QueueStore queue;
  final MediaStore library;
  final Settings settings;
  final RedditClient reddit;
  final XClient x;
  final PinterestClient pinterest;
  final VaultService vault;

  late final Dio _dio;
  final Map<int, CancelToken> _tokens = {};
  final Set<int> _runningIds = {};

  /// Media URLs claimed by a running download, so two queued posts that share
  /// the same photo or clip cannot save it twice at the same time.
  final Set<String> _claimedMedia = {};
  bool _pumping = false;
  int _lastProgressTick = 0;

  /// Queue entries processed at once. An image pin can additionally download
  /// several of its photos at the same time, see [_parallelImages].
  static const int _parallelItems = 4;
  static const int _parallelImages = 3;

  bool get isBusy => _runningIds.isNotEmpty || _pumping;

  static String _postKey(String url) {
    final value = url.trim();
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
    if (PinterestClient.isPinimgHost(value)) {
      return PinterestClient.mediaKey(value);
    }
    return XClient.mediaKey(value);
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
    return queue.items.any((item) => _postKey(item.url) == key) ||
        library.all.any(
          (item) => _postKey(item.sourceUrl ?? '') == key,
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
      await queue.add(value, title ?? 'Queued download');
      queued++;
    }
    notifyListeners();
    unawaited(pump());
    return queued;
  }

  Future<void> retry(QueueItem item) async {
    await queue.update(item.copyWith(status: QueueStatus.queued, progress: 0, clearError: true));
    unawaited(pump());
  }

  Future<void> cancel(QueueItem item) async {
    final id = item.id;
    if (id != null) _tokens[id]?.cancel('canceled');
    await queue.update(item.copyWith(status: QueueStatus.canceled));
    notifyListeners();
  }

  Future<void> pump() async {
    if (_pumping) return;
    _pumping = true;
    notifyListeners();
    try {
      while (true) {
        const limit = _parallelItems;
        final pending = queue.items.where((e) => e.status == QueueStatus.queued).toList();
        final running = _runningIds.length;
        if (pending.isEmpty) {
          if (running == 0) break;
          await Future<void>.delayed(const Duration(milliseconds: 300));
          continue;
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
          unawaited(_process(item).whenComplete(() {
            _runningIds.remove(id);
            _tokens.remove(id);
            notifyListeners();
          }));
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
    try {
      final session = await FFmpegKit.execute('-i "$path"');
      final text = await session.getAllLogsAsString() ?? '';
      final line = text
          .split('\n')
          .firstWhere((e) => e.contains('Video:'), orElse: () => '');
      if (line.isEmpty) return false;
      final size = RegExp(r'(\d{2,5})x(\d{2,5})').firstMatch(line);
      final odd = size != null &&
          (int.parse(size.group(1)!) % 2 != 0 ||
              int.parse(size.group(2)!) % 2 != 0);
      return !line.contains('Video: h264') ||
          !line.contains('yuv420p') ||
          odd;
    } catch (_) {
      return false;
    }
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
    final claimedMedia = <String>{};
    try {
      await queue.update(current.copyWith(
        status: QueueStatus.resolving,
        progress: 0.02,
        clearError: true,
      ));

      if (settings.wifiOnly && await _isMetered()) {
        throw RedditException('Wi-Fi only is on. Connect to Wi-Fi or turn the setting off.');
      }

      final resolved = XClient.isXHost(item.url) ||
              XClient.isTwimgHost(item.url)
          ? await x.resolve(item.url)
          : PinterestClient.isPinterestHost(item.url) ||
                PinterestClient.isPinimgHost(item.url)
          ? await pinterest.resolve(item.url)
          : await reddit.resolve(item.url);
      final displayTitle = (item.title.trim().isEmpty || item.title == 'Queued download')
          ? resolved.title
          : item.title;
      current = current.copyWith(title: displayTitle);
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
              await queue.update(current.copyWith(
                progress: 0.2 + 0.8 * index / count,
              ));
            }
            continue;
          }
          if (mediaKey.isNotEmpty) {
            _claimedMedia.add(mediaKey);
            claimedMedia.add(mediaKey);
          }
          final ext = _extensionFor(imageUrl, '.jpg');
          // Paths are reserved in order, before the parallel downloads start,
          // so two photos of one pin cannot pick the same file name.
          final target = uniquePath(
            settings.downloadDir,
            count > 1 ? '$baseName ($index)' : baseName,
            ext,
          );
          jobs.add((
            index: index,
            url: imageUrl,
            target: target,
            mediaKey: mediaKey,
          ));
        }

        var finished = 0;
        await _forEachLimited(jobs, _parallelImages, (job, _) async {
          await _downloadImage(job.url, job.target, token);
          final file = File(job.target);
          // Images are their own thumbnail; no extra file is generated or
          // downloaded for them. GIFs and videos still get a still frame.
          await _addToLibrary(MediaItem(
            path: job.target,
            thumbPath: null,
            title: count > 1 ? '$displayTitle (${job.index})' : displayTitle,
            subreddit: resolved.subreddit,
            author: resolved.author,
            sourceUrl: item.url,
            mediaUrl: job.mediaKey.isEmpty ? null : job.mediaKey,
            kind: MediaKind.image,
            sizeBytes: await file.length(),
            createdAt: stamp + job.index,
          ));
          finished++;
          await queue.update(current.copyWith(
            progress: 0.2 + 0.8 * finished / (jobs.isEmpty ? 1 : jobs.length),
          ));
        });

        await queue.update(current.copyWith(
          status: QueueStatus.done,
          progress: 1,
          title: displayTitle,
          clearError: true,
        ));
        return;
      }

      final videoUrl = resolved.videoUrl;
      if (videoUrl == null) {
        throw RedditException('No downloadable media was found at this link.');
      }

      final videoKey = _mediaKey(videoUrl);
      if (videoKey.isNotEmpty && knowsMedia(videoUrl)) {
        // Already saved from another post; do not download the same clip again.
        await queue.update(current.copyWith(
          status: QueueStatus.done,
          progress: 1,
          title: displayTitle,
          clearError: true,
        ));
        return;
      }
      if (videoKey.isNotEmpty) {
        _claimedMedia.add(videoKey);
        claimedMedia.add(videoKey);
      }

      final videoExt = resolved.kind == MediaKind.audio ? _extensionFor(videoUrl, '.mp3') : '.mp4';
      final hls = resolved.needsConversion;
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
      await queue.update(current.copyWith(status: QueueStatus.downloading, progress: 0.05));
      if (hls) {
        final selection = await _resolveHls(videoUrl, token);
        if (token.isCancelled) throw _canceled(videoUrl);
        await queue.update(current.copyWith(
          status: QueueStatus.processing,
          progress: 0.15,
        ));
        await _convertHls(
          selection: selection,
          output: tempVideo,
          token: token,
        );
        await queue.update(current.copyWith(
          status: QueueStatus.processing,
          progress: 0.85,
        ));
      } else {
        await _dio.download(
          videoUrl,
          tempVideo,
          cancelToken: token,
          options: Options(headers: _headersFor(videoUrl)),
          onReceiveProgress: (received, total) {
            if (total <= 0) return;
            final now = DateTime.now().millisecondsSinceEpoch;
            if (now - _lastProgressTick < 400) return;
            _lastProgressTick = now;
            final share = resolved.audioUrl != null ? 0.75 : 0.9;
            queue.update(current.copyWith(
              status: QueueStatus.downloading,
              progress: 0.05 + share * (received / total),
            ));
          },
        );

        if (tempAudio != null && resolved.audioUrl != null) {
          await queue.update(current.copyWith(status: QueueStatus.downloading, progress: 0.82));
          await _dio.download(
            resolved.audioUrl!,
            tempAudio,
            cancelToken: token,
            options: Options(headers: _headersFor(resolved.audioUrl!)),
          );
        }
      }

      await queue.update(current.copyWith(status: QueueStatus.processing, progress: 0.9));
      final ext = resolved.kind == MediaKind.audio
          ? videoExt
          : resolved.kind == MediaKind.gif
              ? _extensionFor(videoUrl, '.gif')
              : '.mp4';
      var target = uniquePath(settings.downloadDir, baseName, ext);

      if (tempAudio != null) {
        final session = await FFmpegKit.execute(
          '-y -i "$tempVideo" -i "$tempAudio" -c copy -map 0:v:0 -map 1:a:0 -shortest "$target"',
        );
        final code = await session.getReturnCode();
        if (!ReturnCode.isSuccess(code)) {
          // Some streams cannot be copied; try a conservative re-encode.
          final retry = await FFmpegKit.execute(
            '-y -i "$tempVideo" -i "$tempAudio" -c:v libx264 -preset veryfast -crf 20 '
            '-c:a aac -b:a 160k -shortest "$target"',
          );
          final retryCode = await retry.getReturnCode();
          if (!ReturnCode.isSuccess(retryCode)) {
            throw RedditException('Could not merge the audio and video streams.');
          }
        }
      } else {
        await File(tempVideo).copy(target);
      }

      if (resolved.kind == MediaKind.video && await _needsCompatibilityTranscode(target)) {
        final fixed = p.join(settings.downloadDir, '${p.basenameWithoutExtension(target)}_fixed.mp4');
        final session = await FFmpegKit.execute(
          '-y -i "$target" -c:v libx264 -preset veryfast -crf 20 -pix_fmt yuv420p '
          '-c:a aac -b:a 160k -movflags +faststart "$fixed"',
        );
        final code = await session.getReturnCode();
        if (ReturnCode.isSuccess(code) && File(fixed).existsSync()) {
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
      await _addToLibrary(MediaItem(
        path: target,
        thumbPath: thumb,
        title: displayTitle,
        subreddit: resolved.subreddit,
        author: resolved.author,
        sourceUrl: item.url,
        mediaUrl: videoKey.isEmpty ? null : videoKey,
        kind: resolved.kind,
        sizeBytes: await file.length(),
        durationMs: resolved.durationMs,
        width: resolved.width,
        height: resolved.height,
        createdAt: stamp,
      ));

      await queue.update(current.copyWith(
        status: QueueStatus.done,
        progress: 1,
        title: displayTitle,
        clearError: true,
      ));
    } catch (e) {
      AppLogger.log('download', '${item.url}: $e');
      final message = e is RedditException
          ? e.message
          : e is XException
              ? e.message
              : e is PinterestException
                  ? e.message
                  : e is DioException && CancelToken.isCancel(e)
                      ? 'Canceled'
                      : 'Download failed';
      final canceled = e is DioException && CancelToken.isCancel(e);
      await queue.update(current.copyWith(
        status: canceled ? QueueStatus.canceled : QueueStatus.failed,
        error: message,
      ));
    } finally {
      _claimedMedia.removeAll(claimedMedia);
      for (final file in tempFiles) {
        try {
          if (await file.exists()) await file.delete();
        } catch (_) {}
      }
    }
  }

  /// Downloads a Pinterest image, falling back to a smaller CDN size when the
  /// `originals` file does not exist (some private and older pins only keep a
  /// resized copy).
  Future<void> _downloadImage(
    String url,
    String target,
    CancelToken token,
  ) async {
    try {
      await _dio.download(
        url,
        target,
        cancelToken: token,
        options: Options(headers: _headersFor(url)),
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
            options: Options(headers: _headersFor(fallback)),
          );
          return;
        } on DioException catch (fallbackError) {
          if (fallbackError.response?.statusCode != 404) rethrow;
        }
      }
      rethrow;
    }
  }

  /// Runs [action] for every value with at most [limit] calls in flight.
  Future<void> _forEachLimited<T>(
    List<T> values,
    int limit,
    Future<void> Function(T value, int index) action,
  ) async {
    if (values.isEmpty) return;
    final workers =
        limit < 1 ? 1 : (limit > values.length ? values.length : limit);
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

  static DioException _canceled(String url) => DioException(
        requestOptions: RequestOptions(path: url),
        type: DioExceptionType.cancel,
      );

  /// Fetches an HLS master playlist and chooses the best video (and optional
  /// audio) rendition. Pinterest HLS playlists are small, so the playlist text
  /// is read with the same headers as the media itself.
  Future<HlsSelection> _resolveHls(String url, CancelToken token) async {
    final response = await _dio.get<String>(
      url,
      cancelToken: token,
      options: Options(
        responseType: ResponseType.plain,
        headers: _headersFor(url),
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
  }) async {
    if (token.isCancelled) throw _canceled(selection.videoUrl);
    final outputFile = File(output);
    if (await outputFile.exists()) await outputFile.delete();
    final args = <String>[
      '-y',
      '-protocol_whitelist', 'file,http,https,tcp,tls,crypto',
      '-user_agent', AppConfig.userAgent,
      '-headers',
      'Referer: https://www.pinterest.com/\r\n'
          'Origin: https://www.pinterest.com\r\n',
      '-allowed_extensions', 'm3u8,mp4,m4a,m4s,ts,cmfv,cmfa,key',
      '-extension_picky', '0',
      '-i', selection.videoUrl,
      if (selection.audioUrl != null) ...[
        '-allowed_extensions', 'm3u8,mp4,m4a,m4s,ts,cmfv,cmfa,key',
        '-extension_picky', '0',
        '-i', selection.audioUrl!,
      ],
      '-map', '0:v:0',
      if (selection.audioUrl != null)
        ...['-map', '1:a:0']
      else
        ...['-map', '0:a?'],
      '-c', 'copy',
      '-bsf:a', 'aac_adtstoasc',
      '-movflags', '+faststart',
      output,
    ];
    final session = await FFmpegKit.executeWithArgumentsAsync(args);
    final sessionId = session.getSessionId();
    // Queue cancel stops the running FFmpeg session instead of waiting for the
    // whole playlist to download first.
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
      throw RedditException(
        'Pinterest returned an HLS video that could not be converted.',
      );
    }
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
      return {
        'User-Agent': AppConfig.userAgent,
        'Referer': 'https://x.com/',
      };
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

  String _extOr(String url, String fallback) => _extensionFor(url, fallback);

  String _extensionFor(String url, String fallback) {
    final ext = p.extension(Uri.tryParse(url)?.path ?? '').toLowerCase();
    if (ext.length > 1 && ext.length <= 5 && RegExp(r'^\.[a-z0-9]+$').hasMatch(ext)) return ext;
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
